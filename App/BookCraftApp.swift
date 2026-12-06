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
        restoreFont()
        log("应用启动")
    }
    func work<T: Sendable>(_ operation: @escaping @Sendable (ProjectStore) throws -> T) async -> T? {
        guard !busy else { error="正在处理其他操作，请稍后重试。";return nil }; busy=true; defer { busy=false }
        let store=self.store
        do { return try await Task.detached(priority:.userInitiated) { try operation(store) }.value }
        catch { self.error=String(describing:error); return nil }
    }
    func refresh() async { if let result=await work({try $0.inventory()}) { projects=result.projects;unreadableProjects=result.unreadable } }
    func upsert(_ d:ProjectDraft) { projects.removeAll{$0.id==d.id}; projects.insert(d,at:0) }
    func importFile(_ url:URL) async -> ProjectDraft? {
        let selected=encoding
        log("开始导入 \(url.pathExtension.lowercased())")
        // Do not silently discard file selection if the startup refresh is still running.
        for _ in 0..<100 {if !busy{break};try? await Task.sleep(for:.milliseconds(100))}
        let result=await work { store in try store.importFile(url,encoding:selected) }
        if let result { upsert(result);log("导入成功，\(result.format)，\(result.wordCount ?? 0) 字符") }
        else {log("导入未完成");if error==nil{error="导入未完成，请在设置－日志查看原因。"}}
        return result
    }
    func log(_ message:String) {
        let fm=FileManager.default
        do{try fm.createDirectory(at:logsURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            var existing=(try? Data(contentsOf:logsURL)) ?? Data()
            if existing.count>256*1024 {existing=Data(existing.suffix(128*1024));if let newline=existing.firstIndex(of:10){existing=Data(existing.suffix(from:existing.index(after:newline)))}}
            let clean=String(message.prefix(1500)).replacingOccurrences(of:"\n",with:" ")
            existing.append(Data(("\(Date().formatted(.iso8601)) \(clean)\n").utf8));try existing.write(to:logsURL,options:.atomic)
        }catch{}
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

enum DesignSystem {
    static let accent=Color(red:0.26,green:0.43,blue:0.34)
    static let corner:CGFloat=16
}
struct MenuRow: View {
    let title:String, icon:String, detail:String
    init(_ title:String,_ icon:String,_ detail:String="") { self.title=title;self.icon=icon;self.detail=detail }
    var body:some View { Label { VStack(alignment:.leading,spacing:4) { Text(title); if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) } } } icon: { Image(systemName:icon).foregroundStyle(.tint).frame(width:26) } }
}
enum LibrarySort:String,CaseIterable {case modified="最近编辑",imported="导入时间",title="书名 A–Z",author="作者 A–Z",filename="文件名 A–Z",words="字数",rating="评分"}
struct RootView:View {
    @Bindable var model:Workspace
    @State private var tab=0
    @State private var path:[UUID]=[]
    @State private var importing=false
    @State private var query=""
    @AppStorage("BookCraft.librarySort") private var sort=LibrarySort.modified
    @AppStorage("BookCraft.libraryReverse") private var reverse=false
    var filteredProjects:[ProjectDraft] {
        let result=model.projects.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) || $0.filename.localizedCaseInsensitiveContains(query) || ($0.details?.tags ?? "").localizedCaseInsensitiveContains(query)}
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
    func selectFile(){if model.unsavedProject != nil{model.error="请先保存或放弃当前草稿。"}else{importing=true}}
    var body:some View {
        ZStack {
        TabView(selection:Binding(get:{tab},set:{next in if model.unsavedProject != nil && next != tab {model.error="请先保存或放弃当前草稿，再切换栏目。"}else{tab=next}})) {
            NavigationStack {
                List {
                    Section {Button(action:selectFile){HStack(spacing:16){Image(systemName:"plus.circle.fill").font(.system(size:35,weight:.light)).foregroundStyle(.tint);Text("导入电子书").font(.headline).foregroundStyle(.primary);Spacer();Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)}.padding(.vertical,8)}.disabled(model.busy)}
                    Section("快捷入口") {
                        NavigationLink{AutomationSetup(model:model,single:false)}label:{MenuRow("批量转换","square.stack")}
                        NavigationLink{AutomationSetup(model:model,single:true)}label:{MenuRow("一键排版","wand.and.stars")}
                        NavigationLink{AutomationSchemesView(model:model)}label:{MenuRow("自动化方案","slider.horizontal.3")}
                        NavigationLink{TaskHistoryView(model:model)}label:{MenuRow("历史任务","clock.arrow.circlepath")}
                    }
                    Section{NavigationLink{List(model.projects.sorted{$0.modified>$1.modified}){d in Button{open(d)}label:{MenuRow(d.title,"book.closed")}}.navigationTitle("最近项目")}label:{MenuRow("最近项目","clock")}}
                }.navigationTitle("工作台").navigationBarTitleDisplayMode(.inline)
            }.tabItem{Label("工作台",systemImage:"house")}.tag(0)
            NavigationStack(path:$path) {
                List {if !model.unreadableProjects.isEmpty{Section{NavigationLink("异常项目"){List{ForEach(model.unreadableProjects,id:\.self){id in Text(id.uuidString).font(.caption)}}.navigationTitle("异常项目")}}}
                    ForEach(filteredProjects) { d in NavigationLink(value:d.id){HStack(spacing:12){Image(systemName:"book.closed.fill").foregroundStyle(.tint).frame(width:28);VStack(alignment:.leading,spacing:4){Text(d.title).foregroundStyle(.primary);Text([d.author,d.format.uppercased(),d.wordCount.map{"\($0) 字"} ?? ""].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption).foregroundStyle(.secondary)};Spacer()}} }
                }.overlay{if filteredProjects.isEmpty{ContentUnavailableView(model.projects.isEmpty ? "暂无书籍":"没有匹配书籍",systemImage:"books.vertical").allowsHitTesting(false)}}
                .navigationTitle("书库").navigationBarTitleDisplayMode(.inline).searchable(text:$query,prompt:"书名、作者、标签")
                .toolbar{ToolbarItemGroup(placement:.topBarTrailing){Menu{Picker("排序",selection:$sort){ForEach(LibrarySort.allCases,id:\.self){Text($0.rawValue).tag($0)}};Toggle("逆序",isOn:$reverse)}label:{Image(systemName:"arrow.up.arrow.down")}.accessibilityLabel("排序");Button("导入",systemImage:"plus",action:selectFile).disabled(model.busy)}}
                .navigationDestination(for:UUID.self){id in if let d=model.projects.first(where:{$0.id==id}){ProjectView(model:model,initial:d)}else{ContentUnavailableView("项目不存在",systemImage:"book")}}
            }.tabItem{Label("书库",systemImage:"books.vertical")}.tag(1)
            NavigationStack{TemplateHome(model:model)}.tabItem{Label("模板",systemImage:"rectangle.on.rectangle")}.tag(2)
            NavigationStack{SettingsHome(model:model)}.tabItem{Label("设置",systemImage:"gearshape")}.tag(3)
        }
        }.task {await model.refresh();await model.queue.initialize()}
        .fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:false){result in
            switch result{
            case .success(let urls):if let url=urls.first{
                guard ["txt","epub"].contains(url.pathExtension.lowercased()) else{model.error="请选择 TXT 或 EPUB 文件。";return}
                let access=url.startAccessingSecurityScopedResource()
                Task{defer{if access{url.stopAccessingSecurityScopedResource()}};if let d=await model.importFile(url){open(d)}}
            }
            case .failure(let e):model.error="文件选择失败：\(e.localizedDescription)"
            }
        }.alert("操作未完成",isPresented:Binding(get:{model.error != nil || model.queue.error != nil},set:{if !$0{model.error=nil;model.queue.error=nil}})){Button("好",role:.cancel){model.error=nil;model.queue.error=nil}}message:{Text(model.error ?? model.queue.error ?? "")}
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
