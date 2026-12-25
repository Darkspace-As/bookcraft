import SwiftUI
import Observation
import UniformTypeIdentifiers
import BookCore
import UIKit
import CoreText
import ImageIO

@main struct BookCraftApp: App {
    @State private var model = Workspace()
    var body: some Scene {
        WindowGroup {
            #if targetEnvironment(simulator)
            let args = ProcessInfo.processInfo.arguments
            RootView(model:model).environment(model).modifier(AppAppearance(model:model))
                .modifier(SimulatorDisplay(arguments:args))
            #else
            RootView(model:model).environment(model).modifier(AppAppearance(model:model))
            #endif
        }
    }
}
#if targetEnvironment(simulator)
private struct SimulatorDisplay: ViewModifier {
    let arguments:[String]
    @ViewBuilder func body(content:Content) -> some View {
        if arguments.contains("--test-large") {
            content.dynamicTypeSize(.accessibility3).preferredColorScheme(.light)
        } else if arguments.contains("--test-dark") { content.preferredColorScheme(.dark) }
        else if arguments.contains("--test-light") { content.preferredColorScheme(.light) }
        else { content }
    }
}
#endif

@MainActor @Observable final class Workspace {
    let store: ProjectStore
    let projectIO:ProjectIOCoordinator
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
    var projects: [ProjectSummary] = []
    var unreadableProjects:[UUID]=[]
    var unsavedProject:UUID?
    private var activeOperations=0
    var busy:Bool{activeOperations>0}
    var error: String? {didSet{if let error{log("错误："+error)}}}
    var encoding: TextEncoding? = nil {didSet{UserDefaults.standard.set(encoding?.rawValue,forKey:"BookCraft.importEncoding")}}
    init() {
        let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let projectStore=ProjectStore(root:base.appendingPathComponent("BookCraft",isDirectory:true))
        store=projectStore;projectIO=ProjectIOCoordinator(store:projectStore)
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
    func work<T: Sendable>(queueIfBusy:Bool=false,_ operation: @escaping @Sendable (ProjectStore) throws -> T) async -> T? {
        guard queueIfBusy || !busy else { error="正在处理其他操作，请稍后重试。";return nil };activeOperations+=1;defer{activeOperations-=1}
        do {return try await projectIO.run(operation)}
        catch is CancellationError{return nil}
        catch {
            let raw=(error as? BookError).map{String(describing:$0)} ?? "\((error as NSError).domain) / \((error as NSError).code)";log("技术详情："+raw)
            self.error=UserFacingError.message(error)
            return nil
        }
    }
    func refresh() async { if let result=await work({try $0.summaryInventory()}) { projects=result.projects;unreadableProjects=result.unreadable } }
    func upsert(_ d:ProjectDraft) { projects.removeAll{$0.id==d.id}; projects.insert(ProjectSummary(d),at:0) }
    func importFile(_ url:URL) async -> ProjectDraft? {
        let selected=encoding
        log("开始读取 \(url.pathExtension.lowercased()) 文件")
        // Do not silently discard file selection if the startup refresh is still running.
        let settings=preferences.defaultTypography
        let result=await work(queueIfBusy:true) { store in
            var book=try store.importFile(url,encoding:selected)
            if let settings {
                var design=book.design ?? BookDesign();design.typography=settings;book.design=design
                return try store.save(book)
            }
            return book
        }
        if let result { upsert(result);log("导入成功，\(result.format)，\(result.wordCount ?? 0) 字符") }
        else {log("导入未完成");if error==nil{error="未能导入书籍，请重新选择文件。"}}
        return result
    }
    var inboxURL:URL{FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("Import",isDirectory:true)}
    var logText:String {journal.joined(separator:"\n")}
    func log(_ message:String) {
        let clean=String(message.prefix(1000)).replacingOccurrences(of:NSHomeDirectory(),with:"[本地目录]").replacingOccurrences(of:#"(?:file://)?/(?:private/)?(?:var|Users|home|mnt|tmp)/[^\s\"']+"#,with:"[本地路径]",options:.regularExpression).replacingOccurrences(of:"\n",with:" ")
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

/// Semantic system styles; content remains opaque and readable.
enum DesignSystem {
    static let accent=Color(red:0.26,green:0.43,blue:0.34)
    static let corner:CGFloat=16
    static let spacing:CGFloat=12
    static let iconWidth:CGFloat=26
    static let rowHeight:CGFloat=44
}
private struct BookEditorActiveKey:EnvironmentKey {static let defaultValue=false}
extension EnvironmentValues {
    var bookEditorActive:Bool{get{self[BookEditorActiveKey.self]}set{self[BookEditorActiveKey.self]=newValue}}
}
/// Keep labels readable when navigation controls no longer fit in one row.
struct BookActionRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack { content() }.fixedSize(horizontal: true, vertical: false)
            VStack(alignment: .leading, spacing: 8) { content() }.fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.borderless)
    }
}

/// Reserve room for controls below an embedded proof on short screens.
struct BookProofHeight: ViewModifier {
    let regular: CGFloat
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        let height = vertical == .compact ? min(regular, 104) :
            typeSize.isAccessibilitySize ? min(regular, 150) : regular
        content.frame(height: height)
    }
}

struct BookPageStyle:ViewModifier {
    let title:String
    var root:Bool=false
    @Environment(Workspace.self) private var model
    @Environment(\.accessibilityReduceTransparency) private var reduced
    @Environment(\.bookEditorActive) private var editorActive
    @ViewBuilder func body(content:Content)->some View {
        let base=content.navigationTitle(title).navigationBarTitleDisplayMode(.inline).toolbar(root && !editorActive ? .automatic:.hidden,for:.tabBar).background{if root{NativeTabBehaviorSync(minimize:model.preferences.minimizeTabsOnScroll==true).frame(width:0,height:0).allowsHitTesting(false)}}
        if reduced || model.preferences.blurWorkbenchHeader==false {
            base.toolbarBackground(Color(uiColor:.systemBackground),for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
        }else{
            #if compiler(>=6.2)
            if #available(iOS 26.0,*) {
                base.scrollEdgeEffectStyle(.soft,for:.top)
            }else{
                base.toolbarBackground(.regularMaterial,for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
            }
            #else
            base.toolbarBackground(.regularMaterial,for:.navigationBar).toolbarBackground(.visible,for:.navigationBar)
            #endif
        }
    }
}
/// Keep the actual native controller in sync when the preference changes.
private struct NativeTabBehaviorSync:UIViewControllerRepresentable{
    let minimize:Bool
    func makeUIViewController(context:Context)->Controller{let controller=Controller();controller.minimize=minimize;return controller}
    func updateUIViewController(_ controller:Controller,context:Context){controller.minimize=minimize;controller.apply()}
    final class Controller:UIViewController{
        var minimize=false
        override func loadView(){let v=UIView();v.isUserInteractionEnabled=false;v.backgroundColor = .clear;view=v}
        override func viewDidAppear(_ animated:Bool){super.viewDidAppear(animated);apply()}
        override func didMove(toParent parent:UIViewController?){super.didMove(toParent:parent);apply()}
        func apply(){
            #if compiler(>=6.2)
            if #available(iOS 26.0,*),let tab=tabBarController{
                let value:UITabBarController.MinimizeBehavior=minimize ? .onScrollDown:.never
                if tab.tabBarMinimizeBehavior != value{tab.tabBarMinimizeBehavior=value}
            }
            #endif
        }
    }
}
extension View {
    func bookPage(_ title:String,root:Bool=false)->some View {modifier(BookPageStyle(title:title,root:root))}
    @ViewBuilder func bookTabBehavior(minimize:Bool)->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {self.tabBarMinimizeBehavior(minimize ? .onScrollDown : .never)}else{self}
        #else
        self
        #endif
    }
    @ViewBuilder func bookControlMaterial()->some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0,*) {self.glassEffect(.regular,in:Capsule())}else{self.background(.regularMaterial,in:Capsule())}
        #else
        self.background(.regularMaterial,in:Capsule())
        #endif
    }
}
struct BookBusyIndicator:View {
    @Environment(\.accessibilityReduceTransparency) private var reduced
    var body:some View{
        let label=HStack(spacing:8){ProgressView().controlSize(.small);Text("正在处理").font(.footnote.weight(.medium))}.padding(.horizontal,14).padding(.vertical,9)
        Group{if reduced{label.background(Color(uiColor:.secondarySystemBackground),in:Capsule())}else{label.bookControlMaterial()}}
            .accessibilityElement(children:.combine).allowsHitTesting(false)
    }
}
struct MenuRow:View {
    let title:String,icon:String,detail:String
    init(_ title:String,_ icon:String,_ detail:String=""){self.title=title;self.icon=icon;self.detail=detail}
    var body:some View{BookMenuLabel(title:title,icon:icon,detail:detail)}
}
struct PrimaryMenuRow:View {
    let title:String,icon:String,subtitle:String,showsChevron:Bool,expanded:Bool
    init(_ title:String,_ icon:String,_ subtitle:String="",showsChevron:Bool=false,expanded:Bool=false){self.title=title;self.icon=icon;self.subtitle=subtitle;self.showsChevron=showsChevron;self.expanded=expanded}
    var body:some View{BookMenuLabel(title:title,icon:icon,detail:subtitle,primary:true,expanded:expanded,showsChevron:showsChevron)}
}
private struct BookMenuLabel:View {
    let title:String,icon:String,detail:String
    var primary=false,expanded=false,showsChevron=false
    @ScaledMetric(relativeTo:.body) private var iconWidth:CGFloat=26
    @Environment(Workspace.self) private var model
    init(title:String,icon:String,detail:String,primary:Bool=false,expanded:Bool=false,showsChevron:Bool=false){self.title=title;self.icon=icon;self.detail=detail;self.primary=primary;self.expanded=expanded;self.showsChevron=showsChevron}
    var body:some View{
        HStack(spacing:DesignSystem.spacing){
            Image(systemName:icon).font(primary ? .title3:.body).foregroundStyle(.tint).frame(width:iconWidth+(expanded ? 4:0)).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3){
                Text(title).font(titleFont).foregroundStyle(.primary).fixedSize(horizontal:false,vertical:true)
                
            }
            Spacer(minLength:4)
            if showsChevron{Image(systemName:"chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)}
        }.frame(maxWidth:.infinity,minHeight:DesignSystem.rowHeight,alignment:.leading)
        .padding(.vertical,primary ? 2:0).contentShape(Rectangle()).accessibilityElement(children:.combine)
    }
    var titleFont:Font {
        let style:Font.TextStyle=expanded ? .title3:primary ? .headline:.body
        if model.preferences.fontStyle=="custom",let name=model.customFontName{return .custom(name,size:expanded ? 20:17,relativeTo:style).weight(primary ? .semibold:.regular)}
        let design:Font.Design=model.preferences.fontStyle=="serif" ? .serif:model.preferences.fontStyle=="rounded" ? .rounded:model.preferences.fontStyle=="mono" ? .monospaced:.default
        return .system(style,design:design).weight(primary ? .semibold:.regular)
    }
}

enum LibraryLayout:String,CaseIterable {case list="列表",grid="方格"}

// Serial background actor, with bounded memory and disposable disk thumbnails.
// A thumbnail miss may read one bounded archive; scrolling never decodes full covers on the main thread.
actor LibraryCoverCache {
    static let shared=LibraryCoverCache()
    private let memory=NSCache<NSString,NSData>()
    private let directory=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("BookCraftCoverCache-v1",isDirectory:true)
    init(){memory.countLimit=120;memory.totalCostLimit=16*1024*1024}
    nonisolated static func key(_ d:ProjectSummary)->String {
        d.id.uuidString+"-"+String(d.modified.timeIntervalSinceReferenceDate.bitPattern,radix:16)
    }
    func thumbnail(_ d:ProjectSummary,store:ProjectStore)->Data? {
        guard !Task.isCancelled else{return nil}
        let key=Self.key(d),ns=key as NSString
        if let cached=memory.object(forKey:ns){let bytes=cached as Data;return bytes.isEmpty ? nil:bytes}
        let url=directory.appendingPathComponent(key+".png")
        if let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=512*1024,let bytes=try? Data(contentsOf:url) {
            memory.setObject(bytes as NSData,forKey:ns,cost:bytes.count);return bytes.isEmpty ? nil:bytes
        }
        guard !Task.isCancelled else{return nil}
        let original:Data?
        do{original=try store.coverData(d)}catch{return nil}
        let thumb=original.flatMap(Self.downsample) ?? Data()
        guard !Task.isCancelled else{return nil}
        memory.setObject(thumb as NSData,forKey:ns,cost:thumb.count)
        let fm=FileManager.default
        if (try? fm.createDirectory(at:directory,withIntermediateDirectories:true)) != nil {
            try? thumb.write(to:url,options:.atomic)
            if let entries=try? fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.contentModificationDateKey]) {
                for old in entries where old != url && old.lastPathComponent.hasPrefix(d.id.uuidString+"-"){try? fm.removeItem(at:old)}
                if entries.count>200 {
                    let sorted=entries.sorted{a,b in ( (try? a.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast) > ((try? b.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? .distantPast)}
                    for old in sorted.dropFirst(200) where old != url{try? fm.removeItem(at:old)}
                }
            }
        }
        return thumb.isEmpty ? nil:thumb
    }
    private static func downsample(_ bytes:Data)->Data? {
        guard !bytes.isEmpty,bytes.count<=16*1024*1024,let source=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),
              let properties=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=properties[kCGImagePropertyPixelWidth] as? NSNumber,let h=properties[kCGImagePropertyPixelHeight] as? NSNumber,
              w.doubleValue>0,h.doubleValue>0,w.doubleValue*h.doubleValue<=80_000_000 else{return nil}
        let options:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:240,kCGImageSourceShouldCacheImmediately:true]
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,options as CFDictionary) else{return nil}
        let result=NSMutableData()
        guard let destination=CGImageDestinationCreateWithData(result as CFMutableData,UTType.png.identifier as CFString,1,nil) else{return nil}
        CGImageDestinationAddImage(destination,image,nil)
        guard CGImageDestinationFinalize(destination),result.length<=512*1024 else{return nil}
        return result as Data
    }
}
struct LibraryCover:View {
    let draft:ProjectSummary,store:ProjectStore
    let width:CGFloat,height:CGFloat
    @State private var image:UIImage?
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:5).fill(Color.secondary.opacity(0.10))
            if let image {Image(uiImage:image).resizable().scaledToFit()}
            else {VStack(spacing:3){Image(systemName:"book.closed").font(.title3).foregroundStyle(.tint);Text(draft.format.uppercased()).font(.system(size:9,weight:.medium)).foregroundStyle(.secondary)}}
        }.frame(width:width,height:height).clipShape(RoundedRectangle(cornerRadius:5))
        .accessibilityHidden(true)
        .task(id:LibraryCoverCache.key(draft)){
            image=nil
            let bytes=await LibraryCoverCache.shared.thumbnail(draft,store:store)
            if !Task.isCancelled,let bytes{image=UIImage(data:bytes)}
        }
    }
}
struct LibraryBookRow:View {
    let draft:ProjectSummary,store:ProjectStore
    var compact=false
    var body:some View {
        HStack(spacing:compact ? 8:12){
            LibraryCover(draft:draft,store:store,width:compact ? 43:52,height:compact ? 62:76)
            VStack(alignment:.leading,spacing:4){
                Text(draft.title).font(compact ? .subheadline.weight(.semibold):.body.weight(.medium)).foregroundStyle(.primary).lineLimit(compact ? 2:3)
                if !draft.author.isEmpty{Text(draft.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)}
                Text(draft.format.uppercased()+(draft.wordCount.map{compact ? "":" · \($0) 字"} ?? "")).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
        }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        .accessibilityElement(children:.combine)
    }
}
struct LibraryGridTile:View{
    let draft:ProjectSummary,store:ProjectStore
    let small:Bool
    var body:some View{HStack(alignment:.top,spacing:small ? 5:8){
        LibraryCover(draft:draft,store:store,width:small ? 33:54,height:small ? 48:77)
        VStack(alignment:.leading,spacing:4){
            Text(draft.title).font(small ? .caption.weight(.semibold):.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(3)
            if !draft.author.isEmpty{Text(draft.author).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
            Text(draft.format.uppercased()).font(.system(size:9,weight:.medium)).foregroundStyle(.tertiary)
        }
        Spacer(minLength:0)
    }.padding(small ? 6:10).frame(maxWidth:.infinity,minHeight:small ? 76:102,alignment:.topLeading).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:10)).contentShape(Rectangle())}
}
enum LibrarySort:String,CaseIterable {case modified="最近编辑",imported="导入时间",title="书名 A–Z",author="作者 A–Z",filename="文件名 A–Z",words="字数",rating="评分"}
struct RootView:View {
    @Bindable var model:Workspace
    @State private var tab=0
    @State private var path:[UUID]=[]
    @State private var query=""
    @AppStorage("BookCraft.libraryLayout") private var layout=LibraryLayout.list
    @AppStorage("BookCraft.libraryColumns") private var gridColumns=2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicSize
    @AppStorage("BookCraft.librarySort") private var sort=LibrarySort.modified
    @AppStorage("BookCraft.libraryReverse") private var reverse=false
    @AppStorage("BookCraft.libraryFormatFilter") private var formatFilter="all"
    @AppStorage("BookCraft.libraryStatusFilter") private var statusFilter="all"
    var filteredProjects:[ProjectSummary] {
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
    func chooseTab(_ next:Int){if model.unsavedProject != nil && next != tab {model.error="请先保存或放弃当前草稿，再切换栏目。"}else{tab=next}}
    func open(_ d:ProjectSummary){if model.unsavedProject != nil{model.error="请先保存或放弃当前草稿。"}else{tab=1;path=[d.id]}}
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
        Task{defer{if access{url.stopAccessingSecurityScopedResource()}};if let d=await model.importFile(url){open(ProjectSummary(d))}}
    }
    var body:some View {
        TabView(selection:Binding(get:{tab},set:chooseTab)) {
            NavigationStack {
                List {
                    Section("快捷入口"){
                        NavigationLink{AutomationSetup(model:model,single:true)}label:{PrimaryMenuRow("单本转换","book")}
                        NavigationLink{AutomationSetup(model:model,single:false)}label:{PrimaryMenuRow("批量转换","square.stack")}
                        NavigationLink{AutomationSetup(model:model,single:false,refinementMode:true)}label:{PrimaryMenuRow("批量智能精修","wand.and.stars")}
                        NavigationLink{TaskHistoryView(model:model)}label:{PrimaryMenuRow("历史任务","clock.arrow.circlepath")}
                        NavigationLink{List(model.projects.sorted{$0.modified>$1.modified}){d in Button{open(d)}label:{MenuRow(d.title,"book.closed")}}.bookPage("最近项目")}label:{PrimaryMenuRow("最近项目","clock")}
                    }
                }.bookPage("工作台",root:true)
                    
            }.tabItem{Label("工作台",systemImage:"house")}.tag(0)
            NavigationStack(path:$path) {
                libraryContent
                .bookPage("书库",root:true).searchable(text:$query,placement:.navigationBarDrawer(displayMode:.always),prompt:"书名、作者、标签、系列")
                .toolbar{ToolbarItemGroup(placement:.topBarTrailing){Menu{
                    Button{changeLayout(.list,columns:2)}label:{Label("列表",systemImage:layout == .list ? "checkmark":"list.bullet")}
                    Button{changeLayout(.grid,columns:2)}label:{Label("两列方格",systemImage:layout == .grid && gridColumns==2 ? "checkmark":"square.grid.2x2")}
                    Button{changeLayout(.grid,columns:3)}label:{Label("三列方格",systemImage:layout == .grid && gridColumns==3 ? "checkmark":"square.grid.3x3")}
                }label:{Image(systemName:layout == .list ? "list.bullet":gridColumns==3 ? "square.grid.3x3":"square.grid.2x2")}.accessibilityLabel("书库布局");Menu{Picker("排序",selection:$sort){ForEach(LibrarySort.allCases,id:\.self){Text($0.rawValue).tag($0)}};Toggle("逆序",isOn:$reverse);Divider();Picker("文件格式",selection:$formatFilter){Text("全部格式").tag("all");Text("EPUB").tag("epub");Text("TXT").tag("txt")};Picker("阅读状态",selection:$statusFilter){Text("全部状态").tag("all");Text("未设置").tag("");ForEach(["未读","阅读中","已读","搁置"],id:\.self){Text($0).tag($0)}};Button("清除筛选"){formatFilter="all";statusFilter="all"}}label:{Image(systemName:formatFilter=="all" && statusFilter=="all" ? "arrow.up.arrow.down":"line.3.horizontal.decrease.circle.fill")}.accessibilityLabel("排序");Button("导入",systemImage:"plus",action:selectFile).accessibilityIdentifier("library-import")}}
                .navigationDestination(for:UUID.self){id in ProjectLoader(model:model,id:id)}
                
            }.environment(\.bookEditorActive,!path.isEmpty).tabItem{Label("书库",systemImage:"books.vertical")}.tag(1)
            NavigationStack{TemplateHome(model:model)}.tabItem{Label("模板",systemImage:"rectangle.on.rectangle")}.tag(2)
            NavigationStack{SettingsHome(model:model)}.tabItem{Label("设置",systemImage:"gearshape")}.tag(3)
        }.bookTabBehavior(minimize:model.preferences.minimizeTabsOnScroll==true)
        .task {
            await model.refresh();await model.queue.initialize()
            #if targetEnvironment(simulator)
            let sourcePage=ProcessInfo.processInfo.environment["BOOKCRAFT_TEST_BOOK_URL"]
            if (ProcessInfo.processInfo.arguments.contains("--test-illustrated-project") || sourcePage != nil),path.isEmpty {
                do {
                    let file:URL
                    if let sourcePage {
                        file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".txt")
                        let text="来源链接："+sourcePage+"\n第一章 试排\n山顶亮起一盏灯。"
                        try Data(text.utf8).write(to:file,options:.withoutOverwriting)
                    }else{
                        file=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".epub")
                        try BookShowcase.sample().write(to:file,options:.withoutOverwriting)
                    }
                    defer{try? FileManager.default.removeItem(at:file)}
                    if let draft=await model.importFile(file){open(ProjectSummary(draft))}
                }catch{model.error=UserFacingError.message(error)}
            }
            #endif
            if ProcessInfo.processInfo.arguments.contains("--bookcraft-import-smoke") {
                let passed=await model.diagnosticImport()
                let marker=model.logsURL.deletingLastPathComponent().appendingPathComponent("import-smoke.txt")
                try? Data((passed ? "PASS":"FAIL").utf8).write(to:marker,options:.atomic)
            }
            if ProcessInfo.processInfo.arguments.contains("--bookcraft-picker-smoke"){tab=1;try? await Task.sleep(for:.milliseconds(700));selectFile()}
        }
        .onOpenURL{url in model.log("从其他应用接收文件");receive(url)}
        .alert("操作未完成",isPresented:Binding(get:{model.error != nil || model.queue.error != nil},set:{if !$0{model.error=nil;model.queue.error=nil}})){Button("好",role:.cancel){model.error=nil;model.queue.error=nil}}message:{Text(model.error ?? model.queue.error ?? "")}
        .overlay(alignment:.top){if model.busy{BookBusyIndicator().padding(.top,48)}}
    }
    func changeLayout(_ next:LibraryLayout,columns:Int){withAnimation(reduceMotion ? nil:.easeInOut(duration:0.25)){layout=next;gridColumns=columns}}
    @ViewBuilder var libraryContent:some View {
        let entries=filteredProjects
        Group {
            if layout == .list {
                List {
                    if !model.unreadableProjects.isEmpty{Section{unreadableLink}}
                    ForEach(entries){d in NavigationLink(value:d.id){LibraryBookRow(draft:d,store:model.store)}}
                }
            }else{
                ScrollView{
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:10),count:dynamicSize.isAccessibilitySize ? 1:(gridColumns==3 ? 3:2)),alignment:.leading,spacing:10){
                        ForEach(entries){d in
                            NavigationLink(value:d.id){LibraryGridTile(draft:d,store:model.store,small:gridColumns==3)}
                            .buttonStyle(.plain)
                        }
                    }.padding(12)
                    if !model.unreadableProjects.isEmpty{unreadableLink.padding()}
                }.background(Color(uiColor:.systemGroupedBackground))
            }
        }.animation(reduceMotion ? nil:.easeInOut(duration:0.25),value:layout).animation(reduceMotion ? nil:.easeInOut(duration:0.25),value:gridColumns).overlay{if entries.isEmpty && model.unreadableProjects.isEmpty{ContentUnavailableView(model.projects.isEmpty ? "暂无书籍":"没有匹配书籍",systemImage:"books.vertical").allowsHitTesting(false)}}
    }
    var unreadableLink:some View {
        NavigationLink("有 \(model.unreadableProjects.count) 个项目暂时无法打开"){List{
            Text("原有文件不会自动删除。请尝试重新打开应用或重新导入原书。")
            DisclosureGroup("技术详情"){ForEach(model.unreadableProjects,id:\.self){id in Text(id.uuidString).font(.caption).textSelection(.enabled)}}
        }.bookPage("无法打开的项目")}
    }

}
struct TaskHistoryView: View {
    let model: Workspace
    var body: some View {
        List {
            if !model.queue.unavailable.isEmpty {
                Section {
                    Label("有 \(model.queue.unavailable.count) 个任务暂时无法恢复", systemImage: "exclamationmark.triangle")
                    Text("已保留这些任务的文件。请检查可用空间，其他任务可以继续处理。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("重新检查") { Task { await model.queue.checkInterrupted() } }
                        .disabled(model.queue.checking || model.queue.runningID != nil)
                }
            }
            ForEach(model.queue.batches) { batch in
                NavigationLink { BatchDetail(model: model, id: batch.id) } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        MenuRow(batch.template?.name ?? "原配置转换", "tray.full", "\(batch.completed)/\(batch.jobs.count)")
                        if model.queue.interrupted[batch.id] != nil && !batch.cancelled {
                            Label("上次处理中断，等待继续", systemImage: "pause.circle")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }.overlay {
            if model.queue.unavailable.isEmpty && model.queue.batches.isEmpty {
                if model.queue.checking { ProgressView("检查任务") }
                else { ContentUnavailableView("暂无任务", systemImage: "clock") }
            }
        }.bookPage("历史任务").task { await model.queue.initialize(); await model.queue.refresh() }
    }
}
extension PageTheme { var label:String { switch self { case .classic:"古典典藏";case .modern:"现代深色";case .paper:"清新纸质";case .minimal:"极简出版" } } }
struct FutureFeature:View { let title:String,detail:String; var body:some View { ContentUnavailableView(title,systemImage:"hammer",description:Text(detail)).bookPage(title) } }
struct ProjectLoader:View{
    let model:Workspace,id:UUID
    @State private var draft:ProjectDraft?
    @State private var failed=false
    var body:some View{
        Group {
            if let draft, draft.id == id {
                ProjectView(model:model,initial:draft).id(id)
            } else if failed {
                ContentUnavailableView("项目无法打开",systemImage:"exclamationmark.triangle")
            } else {
                ProgressView("读取项目")
            }
        }
        .task(id:id) {
            // A navigation pop restarts this task. The live editor owns the unsaved state.
            guard draft?.id != id else { return }
            draft=nil
            failed=false
            let loaded=await model.work(queueIfBusy:true) { store in
                try store.recognizeMissingMetadata(store.read(id))
            }
            guard !Task.isCancelled else { return }
            draft=loaded
            failed=loaded == nil
        }
    }
}

/// Normal interface uses actionable messages; raw diagnostics stay in the journal.
enum UserFacingError {
    static func message(_ error:Error)->String {
        if let e=error as? BookError {
            switch e {
            case .conflict:return "当前内容已变化，或文件已存在。请重新打开当前项目后重试。"
            case .lossyConversion:return "此转换会丢失图片或排版，请确认后再继续。"
            case .unsupported(let reason) where reason.contains("font"):return "此字体不支持嵌入，请换用其他字体。"
            case .invalid(let reason) where reason.contains("font"):return "字体缺失或文件损坏，请重新选择可用的字体。"
            case .limit:return "文件或编辑内容过大，请减少本次处理的内容。"
            case .invalid(let reason):
                if reason.contains("referenced"){return "这张图片仍被书籍使用，不能删除。请先移除对应引用。"}
                if reason.contains("broken links") || reason.contains("anchor"){return "书中链接或脚注存在问题，暂不能安全完成此操作。"}
                return "文件内容或编辑位置有误，请检查后重试。"
            case .unsupported:return "这本书的部分内容不支持当前操作。为保留原书内容，已停止修改。"
            }
        }
        if error is CancellationError{return "操作已取消。"}
        return "未能完成文件操作，请检查文件访问权限及可用存储空间后重试。"
    }
}
