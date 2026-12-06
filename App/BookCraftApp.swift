import SwiftUI
import Observation
import UniformTypeIdentifiers
import BookCore
import UIKit
import CoreText

@main struct BookCraftApp: App {
    @State private var model = Workspace()
    var body: some Scene { WindowGroup { RootView(model:model).environment(model).modifier(AppAppearance(model:model)) } }
}

@MainActor @Observable final class Workspace {
    let store: ProjectStore
    let templates: TemplateStore
    let queue: QueueWorkspace
    let assets:LocalAssetStore
    let logsURL:URL
    var journal:[String]=[]
    var logStorageError:String?
    @ObservationIgnored private var pickerSession:NativeBookPicker?
    var pickerActive=false
    var preferences=AppPreferences.load(){didSet{preferences.save()}}
    var customFontName:String?
    var projects: [ProjectDraft] = []
    var unreadableProjects:[UUID]=[]
    var unsavedProject:UUID?
    var busy = false
    var error: String? {didSet{if let error{log("错误："+error)}}}
    var encoding: TextEncoding? = nil {didSet{UserDefaults.standard.set(encoding?.rawValue,forKey:"BookCraft.importEncoding")}}
    init() {
        let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let projectStore=ProjectStore(root:base.appendingPathComponent("BookCraft",isDirectory:true))
        store=projectStore
        assets=LocalAssetStore(root:base.appendingPathComponent("BookCraftAssets",isDirectory:true))
        logsURL=base.appendingPathComponent("BookCraftLogs",isDirectory:true).appendingPathComponent("activity.txt")
        queue=QueueWorkspace(engine:AutomationQueue(root:base.appendingPathComponent("BookCraftQueue",isDirectory:true),projects:projectStore))
        templates=TemplateStore(root:base.appendingPathComponent("BookCraftTemplates",isDirectory:true))
        encoding=UserDefaults.standard.string(forKey:"BookCraft.importEncoding").flatMap(TextEncoding.init(rawValue:))
        journal=UserDefaults.standard.stringArray(forKey:"BookCraft.activityJournal") ?? []
        if journal.isEmpty,let previous=try? String(contentsOf:logsURL,encoding:.utf8){journal=previous.components(separatedBy:"\n").filter{!$0.isEmpty}}
        journal=Array(journal.suffix(250))
        restoreFont()
        log("应用启动 · \(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?")")
        do{try FileManager.default.createDirectory(at:inboxURL,withIntermediateDirectories:true)}catch{log("本机导入目录创建失败：\((error as NSError).code)")}

    }
    func work<T: Sendable>(_ operation: @escaping @Sendable (ProjectStore) throws -> T) async -> T? {
        guard !busy else { error="正在处理其他操作，请稍后重试。";return nil }; busy=true; defer { busy=false }
        let store=self.store
        do { return try await Task.detached(priority:.userInitiated) { try operation(store) }.value }
        catch {
            let raw=String(describing:error);log("技术详情："+raw)
            if let e=error as? BookError {
                switch e {
                case .unsupported(let reason) where reason.contains("XML"):
                    self.error="电子书的 XML 声明或实体暂不支持。\n\(reason)\n原文件没有修改，详细原因可在设置 → 日志查看。"
                case .invalid(let reason) where reason.contains("XML") || reason.contains("XHTML"):
                    self.error="电子书内部文档格式有误。\n\(reason)\n原文件没有修改。"
                default:self.error=raw
                }
            }else{self.error=raw}
            return nil
        }
    }
    func refresh() async { if let result=await work({try $0.inventory()}) { projects=result.projects;unreadableProjects=result.unreadable } }
    func upsert(_ d:ProjectDraft) { projects.removeAll{$0.id==d.id}; projects.insert(d,at:0) }
    func importFile(_ url:URL) async -> ProjectDraft? {
        let selected=encoding
        log("开始读取 \(url.pathExtension.lowercased()) 文件")
        // Do not silently discard file selection if the startup refresh is still running.
        for _ in 0..<100 {if !busy{break};try? await Task.sleep(for:.milliseconds(100))}
        let result=await work { store in try store.importFile(url,encoding:selected) }
        if let result { upsert(result);log("导入成功，\(result.format)，\(result.wordCount ?? 0) 字符") }
        else {log("导入未完成");if error==nil{error="导入未完成，请在设置－日志查看原因。"}}
        return result
    }
    var inboxURL:URL{FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("Import",isDirectory:true)}
    var logText:String {journal.joined(separator:"\n")}
    func log(_ message:String) {
        let clean=String(message.prefix(1000)).replacingOccurrences(of:"\n",with:" ")
        journal.append("\(Date().formatted(.iso8601)) \(clean)")
        if journal.count>250{journal=Array(journal.suffix(250))}
        UserDefaults.standard.set(journal,forKey:"BookCraft.activityJournal")
        do{
            try FileManager.default.createDirectory(at:logsURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            try Data(logText.utf8).write(to:logsURL,options:.atomic)
            logStorageError=nil
        }catch{logStorageError="日志文件写入失败（内存与偏好设置副本仍保留）：\((error as NSError).code)"}
    }
    func clearLog(){journal=[];log("日志已清空")}
    func chooseBooks(multiple:Bool,origin:String,completion:@escaping ([URL])->Void) {
        chooseFiles(types:[.plainText,UTType(filenameExtension:"epub") ?? .data,.data],multiple:multiple,origin:origin,completion:completion)
    }
    func chooseFiles(types:[UTType],multiple:Bool,origin:String,completion:@escaping ([URL])->Void) {
        log("点击选择文件 · \(origin)")
        guard pickerSession==nil else{error="文件选择器已打开。";return}
        let scenes=UIApplication.shared.connectedScenes.compactMap{$0 as? UIWindowScene}.filter{$0.activationState == .foregroundActive}
        guard let window=scenes.flatMap(\.windows).first(where:{$0.isKeyWindow}),var host=window.rootViewController else{error="未找到活动窗口，无法打开文件选择器。";return}
        while let next=host.presentedViewController,!next.isBeingDismissed{host=next}
        guard host.viewIfLoaded?.window != nil,!host.isBeingDismissed,!host.isBeingPresented else{error="当前页面尚未准备好，请重试。";return}
        let picker=UIDocumentPickerViewController(forOpeningContentTypes:types,asCopy:true)
        picker.allowsMultipleSelection=multiple
        picker.shouldShowFileExtensions=true
        let session=NativeBookPicker{[weak self] urls in
            guard let self else{return}
            self.pickerSession=nil;self.pickerActive=false
            guard let urls else{self.log("文件选择已取消 · \(origin)");return}
            self.log("选择器返回 \(urls.count) 个文件 · \(origin)")
            completion(urls)
        }
        picker.delegate=session;pickerSession=session;pickerActive=true
        host.present(picker,animated:true){[weak self] in self?.log("原生文件选择器已显示 · \(origin)")}
        picker.presentationController?.delegate=session
    }
    func diagnosticImport() async -> Bool {
        log("开始内置样书自检")
        let result=await work{store in
            let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            defer{try? FileManager.default.removeItem(at:dir)}
            let url=dir.appendingPathComponent("BookCraft-diagnostic.txt")
            try Data("第一章\n书匠导入自检。".utf8).write(to:url)
            let d=try store.importFile(url,encoding:.utf8)
            defer{try? store.delete(d.id)}
            let out=try store.export(d,format:.epub)
            let book=try BookEngine.load(out)
            guard book.chapters.contains(where:{$0.text.contains("书匠导入自检")}) else{throw BookError.invalid("diagnostic round trip")}
            try? FileManager.default.removeItem(at:out.deletingLastPathComponent())
            return true
        }
        log(result==true ? "内置样书自检通过：TXT 导入、项目保存、EPUB 导出与回读":"内置样书自检失败")
        return result==true
    }
    func restoreFont(){
        customFontName=nil
        guard let id=preferences.fontAsset,let asset=(try? assets.list())?.first(where:{$0.id==id}),let url=try? assets.file(asset) else{return}
        customFontName=registerFont(url)
    }
    func registerFont(_ url:URL)->String? {
        guard let provider=CGDataProvider(url:url as CFURL),let font=CGFont(provider),let name=font.postScriptName as String? else{return nil}
        CTFontManagerRegisterFontsForURL(url as CFURL,.process,nil)
        return UIFont(name:name,size:17) != nil ? name:nil
    }

}

@MainActor final class NativeBookPicker:NSObject,UIDocumentPickerDelegate,UIAdaptivePresentationControllerDelegate {
    private var completion:(([URL]?)->Void)?
    init(completion:@escaping ([URL]?)->Void){self.completion=completion;super.init()}
    private func finish(_ urls:[URL]?){let done=completion;completion=nil;done?(urls)}
    func documentPicker(_ controller:UIDocumentPickerViewController,didPickDocumentsAt urls:[URL]){finish(urls)}
    func documentPickerWasCancelled(_ controller:UIDocumentPickerViewController){finish(nil)}
    func presentationControllerDidDismiss(_ presentationController:UIPresentationController){finish(nil)}
}

enum DesignSystem {
    static let accent=Color(red:0.26,green:0.43,blue:0.34)
    static let corner:CGFloat=16
}
struct MenuRow: View {
    let title:String, icon:String, detail:String
    init(_ title:String,_ icon:String,_ detail:String="") { self.title=title;self.icon=icon;self.detail=detail }
    var body:some View { Label { VStack(alignment:.leading,spacing:4) { Text(title); if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) } } } icon: { Image(systemName:icon).foregroundStyle(.tint).frame(width:26) } }
}

/// Large first-level menu rows. NavigationLink supplies its own disclosure indicator.
struct PrimaryMenuRow:View {
    let title:String,icon:String,subtitle:String
    var showsChevron=false
    @ScaledMetric(relativeTo:.title3) private var iconSize:CGFloat=42
    init(_ title:String,_ icon:String,_ subtitle:String,showsChevron:Bool=false){
        self.title=title;self.icon=icon;self.subtitle=subtitle;self.showsChevron=showsChevron
    }
    var body:some View {
        HStack(spacing:15) {
            Image(systemName:icon).font(.title2.weight(.medium)).foregroundStyle(.tint)
                .frame(width:iconSize,height:iconSize)
                .background(Color.secondary.opacity(0.08),in:RoundedRectangle(cornerRadius:12))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(.primary)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:4)
            if showsChevron {Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)}
        }.frame(maxWidth:.infinity,minHeight:74,alignment:.leading).padding(.vertical,5).contentShape(Rectangle())
        .accessibilityElement(children:.combine)
    }
}

enum LibrarySort:String,CaseIterable {case modified="最近编辑",imported="导入时间",title="书名 A–Z",author="作者 A–Z",filename="文件名 A–Z",words="字数",rating="评分"}
struct RootView:View {
    @Bindable var model:Workspace
    @State private var tab=0
    @State private var path:[UUID]=[]
    @State private var query=""
    @AppStorage("BookCraft.librarySort") private var sort=LibrarySort.modified
    @AppStorage("BookCraft.libraryReverse") private var reverse=false
    @AppStorage("BookCraft.libraryFormatFilter") private var formatFilter="all"
    @AppStorage("BookCraft.libraryStatusFilter") private var statusFilter="all"
    var filteredProjects:[ProjectDraft] {
        let result=model.projects.filter{d in
            guard formatFilter=="all" || d.format==formatFilter else{return false}
            guard statusFilter=="all" || (d.details?.status ?? "")==statusFilter else{return false}
            let fields=[d.title,d.author,d.filename,d.details?.tags ?? "",d.details?.series ?? "",d.details?.publisher ?? "",d.details?.translator ?? ""]
            return query.isEmpty || fields.contains(where:{$0.localizedCaseInsensitiveContains(query)})
        }
        return result.sorted{a,b in
            let order:ComparisonResult
            switch sort {
            case .modified:order=b.modified.compare(a.modified)
            case .imported:order=(b.imported ?? b.modified).compare(a.imported ?? a.modified)
            case .title:order=a.title.localizedStandardCompare(b.title)
            case .author:order=a.author.localizedStandardCompare(b.author)
            case .filename:order=a.filename.localizedStandardCompare(b.filename)
            case .words:order=compare(b.wordCount ?? -1,a.wordCount ?? -1)
            case .rating:order=compare(b.details?.rating ?? 0,a.details?.rating ?? 0)
            }
            if order == .orderedSame{return a.id.uuidString<b.id.uuidString}
            return reverse ? order == .orderedDescending:order == .orderedAscending
        }
    }
    func compare(_ a:Int,_ b:Int)->ComparisonResult{a==b ? .orderedSame:a<b ? .orderedAscending:.orderedDescending}
    func open(_ d:ProjectDraft){if model.unsavedProject != nil{model.error="请先保存或放弃当前草稿。"}else{tab=1;path=[d.id]}}
    func selectFile(){
        model.log("导入入口点击")
        if model.unsavedProject != nil{model.error="请先保存或放弃当前草稿。";return}
        model.chooseBooks(multiple:false,origin:tab==0 ? "工作台":"书库"){urls in if let url=urls.first{receive(url)}}
    }
    func receive(_ url:URL){
        model.log("收到文件 · \(url.pathExtension.lowercased())")
        guard url.isFileURL,["txt","epub"].contains(url.pathExtension.lowercased()) else{model.error="请选择 TXT 或 EPUB 文件。";return}
        guard model.unsavedProject==nil else{model.error="请先保存当前草稿，再导入。";return}
        let access=url.startAccessingSecurityScopedResource()
        Task{defer{if access{url.stopAccessingSecurityScopedResource()}};if let d=await model.importFile(url){open(d)}}
    }
    var body:some View {
        ZStack {
        TabView(selection:Binding(get:{tab},set:{next in if model.unsavedProject != nil && next != tab {model.error="请先保存或放弃当前草稿，再切换栏目。"}else{tab=next}})) {
            NavigationStack {
                List {
                    Section {Button(action:selectFile){PrimaryMenuRow("导入电子书","plus.circle.fill","导入 TXT 或 EPUB，创建制作项目",showsChevron:true)}.accessibilityIdentifier("import-book").contextMenu{NavigationLink{LocalInboxView(model:model)}label:{Label("本机导入目录",systemImage:"folder")}}}
                    Section("快捷入口") {
                        NavigationLink{AutomationSetup(model:model,single:false)}label:{PrimaryMenuRow("批量转换","square.stack","一次处理多本电子书")}
                        NavigationLink{AutomationSetup(model:model,single:true)}label:{PrimaryMenuRow("一键排版","wand.and.stars","使用模板快速生成成品")}
                        NavigationLink{AutomationSchemesView(model:model)}label:{PrimaryMenuRow("自动化方案","slider.horizontal.3","保存并复用常用制作流程")}
                        NavigationLink{TaskHistoryView(model:model)}label:{PrimaryMenuRow("历史任务","clock.arrow.circlepath","查看转换结果和任务记录")}
                    }
                    Section{NavigationLink{List(model.projects.sorted{$0.modified>$1.modified}){d in Button{open(d)}label:{MenuRow(d.title,"book.closed")}}.navigationTitle("最近项目")}label:{PrimaryMenuRow("最近项目","clock","继续编辑最近处理的书籍")}}
                }.navigationTitle("工作台").navigationBarTitleDisplayMode(.inline)
            }.tabItem{Label("工作台",systemImage:"house")}.tag(0)
            NavigationStack(path:$path) {
                List {if !model.unreadableProjects.isEmpty{Section{NavigationLink("异常项目"){List{ForEach(model.unreadableProjects,id:\.self){id in Text(id.uuidString).font(.caption)}}.navigationTitle("异常项目")}}}
                    ForEach(filteredProjects) { d in NavigationLink(value:d.id){HStack(spacing:12){Image(systemName:"book.closed.fill").foregroundStyle(.tint).frame(width:28);VStack(alignment:.leading,spacing:4){Text(d.title).foregroundStyle(.primary);Text([d.author,d.format.uppercased(),d.wordCount.map{"\($0) 字"} ?? ""].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)};Spacer()}} }
                }.overlay{if filteredProjects.isEmpty{ContentUnavailableView(model.projects.isEmpty ? "暂无书籍":"没有匹配书籍",systemImage:"books.vertical").allowsHitTesting(false)}}
                .navigationTitle("书库").navigationBarTitleDisplayMode(.inline).searchable(text:$query,prompt:"书名、作者、标签、系列")
                .toolbar{ToolbarItemGroup(placement:.topBarTrailing){Menu{Picker("排序",selection:$sort){ForEach(LibrarySort.allCases,id:\.self){Text($0.rawValue).tag($0)}};Toggle("逆序",isOn:$reverse);Divider();Picker("文件格式",selection:$formatFilter){Text("全部格式").tag("all");Text("EPUB").tag("epub");Text("TXT").tag("txt")};Picker("阅读状态",selection:$statusFilter){Text("全部状态").tag("all");Text("未设置").tag("");ForEach(["未读","阅读中","已读","搁置"],id:\.self){Text($0).tag($0)}};Button("清除筛选"){formatFilter="all";statusFilter="all"}}label:{Image(systemName:formatFilter=="all" && statusFilter=="all" ? "arrow.up.arrow.down":"line.3.horizontal.decrease.circle.fill")}.accessibilityLabel("排序");Button("导入",systemImage:"plus",action:selectFile).accessibilityIdentifier("library-import")}}
                .navigationDestination(for:UUID.self){id in if let d=model.projects.first(where:{$0.id==id}){ProjectView(model:model,initial:d)}else{ContentUnavailableView("项目不存在",systemImage:"book")}}
            }.tabItem{Label("书库",systemImage:"books.vertical")}.tag(1)
            NavigationStack{TemplateHome(model:model)}.tabItem{Label("模板",systemImage:"rectangle.on.rectangle")}.tag(2)
            NavigationStack{SettingsHome(model:model)}.tabItem{Label("设置",systemImage:"gearshape")}.tag(3)
        }
        }.task {
            await model.refresh();await model.queue.initialize()
            if ProcessInfo.processInfo.arguments.contains("--bookcraft-import-smoke") {
                let passed=await model.diagnosticImport()
                let marker=model.logsURL.deletingLastPathComponent().appendingPathComponent("import-smoke.txt")
                try? Data((passed ? "PASS":"FAIL").utf8).write(to:marker,options:.atomic)
            }
            if ProcessInfo.processInfo.arguments.contains("--bookcraft-picker-smoke"){try? await Task.sleep(for:.milliseconds(700));selectFile()}
        }
        .onOpenURL{url in model.log("从其他应用接收文件");receive(url)}
        .alert("操作未完成",isPresented:Binding(get:{model.error != nil || model.queue.error != nil},set:{if !$0{model.error=nil;model.queue.error=nil}})){Button("好",role:.cancel){model.error=nil;model.queue.error=nil}}message:{Text(model.error ?? model.queue.error ?? "")}
        .overlay(alignment:.top){if model.busy{ProgressView().padding(10).background(.regularMaterial,in:Capsule()).allowsHitTesting(false)}}
    }
}
struct TaskHistoryView:View {
    let model:Workspace
    var body:some View{List{ForEach(model.queue.batches){b in NavigationLink{BatchDetail(model:model,id:b.id)}label:{MenuRow(b.template?.name ?? "原配置转换","tray.full","\((b.completed))/\(b.jobs.count)")}}}.overlay{if model.queue.batches.isEmpty{ContentUnavailableView("暂无任务",systemImage:"clock")}}.navigationTitle("历史任务").task{await model.queue.initialize();await model.queue.refresh()}}
}
extension PageTheme { var label:String { switch self { case .classic:"古典典藏";case .modern:"现代深色";case .paper:"清新纸质";case .minimal:"极简出版" } } }
struct FutureFeature:View { let title:String,detail:String; var body:some View { ContentUnavailableView(title,systemImage:"hammer",description:Text(detail)).navigationTitle(title) } }
struct ThemePreview:View {
    let theme:PageTheme
    var colors:(Color,Color) {switch theme {case .classic:(Color(red:0.96,green:0.94,blue:0.89),Color(red:0.36,green:0.28,blue:0.20));case .modern:(Color(red:0.15,green:0.20,blue:0.22),.white);case .paper:(Color(red:0.91,green:0.93,blue:0.90),Color(red:0.22,green:0.30,blue:0.24));case .minimal:(.white,.black)}}
    var body:some View { VStack(spacing:22) { Text("私人典藏").font(.caption); Divider(); Text("山海之间").font(.largeTitle.bold()); Text("作者"); Spacer(minLength:20); Text("BOOKCRAFT").font(.caption) }.padding(36).frame(maxWidth:.infinity).foregroundStyle(colors.1).background(colors.0,in:RoundedRectangle(cornerRadius:DesignSystem.corner)).padding().navigationTitle(theme.label) }
}
