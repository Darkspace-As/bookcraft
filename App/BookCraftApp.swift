import SwiftUI
import Observation
import UniformTypeIdentifiers
import BookCore

@main struct BookCraftApp: App {
    @State private var model = Workspace()
    var body: some Scene { WindowGroup { RootView(model:model).tint(DesignSystem.accent) } }
}

@MainActor @Observable final class Workspace {
    let store: ProjectStore
    let templates: TemplateStore
    let queue: QueueWorkspace
    var projects: [ProjectDraft] = []
    var unreadableProjects:[UUID]=[]
    var unsavedProject:UUID?
    var busy = false
    var error: String?
    var encoding: TextEncoding? = nil {didSet{UserDefaults.standard.set(encoding?.rawValue,forKey:"BookCraft.importEncoding")}}
    init() {
        let base=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        let projectStore=ProjectStore(root:base.appendingPathComponent("BookCraft",isDirectory:true))
        store=projectStore
        queue=QueueWorkspace(engine:AutomationQueue(root:base.appendingPathComponent("BookCraftQueue",isDirectory:true),projects:projectStore))
        templates=TemplateStore(root:base.appendingPathComponent("BookCraftTemplates",isDirectory:true))
        encoding=UserDefaults.standard.string(forKey:"BookCraft.importEncoding").flatMap(TextEncoding.init(rawValue:))
    }
    func work<T: Sendable>(_ operation: @escaping @Sendable (ProjectStore) throws -> T) async -> T? {
        guard !busy else { return nil }; busy=true; defer { busy=false }
        let store=self.store
        do { return try await Task.detached(priority:.userInitiated) { try operation(store) }.value }
        catch { self.error=String(describing:error); return nil }
    }
    func refresh() async { if let result=await work({try $0.inventory()}) { projects=result.projects;unreadableProjects=result.unreadable } }
    func upsert(_ d:ProjectDraft) { projects.removeAll{$0.id==d.id}; projects.insert(d,at:0) }
    func importFile(_ url:URL) async -> ProjectDraft? {
        let selected=encoding
        let result=await work { store in
            let access=url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            return try store.importFile(url,encoding:selected)
        }
        if let result { upsert(result) }; return result
    }
}

enum DesignSystem {
    static let accent=Color(red:0.26,green:0.43,blue:0.34)
    static let corner:CGFloat=16
}
struct MenuRow: View {
    let title:String, icon:String, detail:String
    init(_ title:String,_ icon:String,_ detail:String="") { self.title=title;self.icon=icon;self.detail=detail }
    var body:some View { Label { VStack(alignment:.leading,spacing:4) { Text(title); if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) } } } icon: { Image(systemName:icon).foregroundStyle(DesignSystem.accent).frame(width:26) } }
}
struct RootView:View {
    @Bindable var model:Workspace
    @State private var tab=0
    @State private var path:[UUID]=[]
    @State private var importing=false
    @State private var query=""
    var filteredProjects:[ProjectDraft] {model.projects.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query) || $0.filename.localizedCaseInsensitiveContains(query)}}
    var body:some View {
        TabView(selection:Binding(get:{tab},set:{next in if model.unsavedProject != nil && next != tab {model.error="请先保存或放弃当前草稿，再切换栏目。"}else{tab=next}})) {
            NavigationStack {
                List {
                    Section { VStack(alignment:.leading,spacing:12) { Image(systemName:"books.vertical").font(.largeTitle).foregroundStyle(DesignSystem.accent); Text("制作你的下一本书").font(.title2.bold()); Text("导入 TXT 或 EPUB，整理内容、设计排版并导出。 ").foregroundStyle(.secondary); Button("导入文件",systemImage:"plus") { if model.unsavedProject != nil {model.error="请先保存或放弃当前草稿。"}else{importing=true} }.buttonStyle(.borderedProminent).disabled(model.busy) }.padding(.vertical,12) }
                    Section("快捷入口") {
                        NavigationLink { AutomationSetup(model:model,single:true) } label:{ MenuRow("一键排版","wand.and.stars","默认模板与成品输出") }
                        NavigationLink { AutomationHome(model:model) } label:{ MenuRow("批量转换","square.stack","多文件任务与历史记录") }
                    }
                    Section("最近项目") { ForEach(model.projects.prefix(4)) { d in Button { if model.unsavedProject != nil {model.error="请先返回书库保存或放弃当前草稿。"}else{tab=1;path=[d.id]} } label:{ MenuRow(d.title,"book",d.format.uppercased()) } } }
                }.navigationTitle("工作台")
            }.tabItem{Label("工作台",systemImage:"house")}.tag(0)
            NavigationStack(path:$path) {
                List { if !model.unreadableProjects.isEmpty {Section("项目异常"){Text("有 \(model.unreadableProjects.count) 个项目暂时无法读取，原始快照未删除。").foregroundStyle(.secondary)}};if model.projects.isEmpty { ContentUnavailableView("还没有书籍",systemImage:"books.vertical",description:Text("从工作台或右上角导入文件。")) }
                    ForEach(filteredProjects) { d in NavigationLink(value:d.id) { MenuRow(d.title,"book.closed",d.author.isEmpty ? d.format.uppercased() : d.author) } }
                }.navigationTitle("书库").searchable(text:$query,prompt:"书名、作者、文件名").toolbar { Button("导入",systemImage:"plus") { if model.unsavedProject != nil {model.error="请先保存或放弃当前草稿。"}else{importing=true} }.disabled(model.busy) }
                .navigationDestination(for:UUID.self) { id in if let d=model.projects.first(where:{$0.id==id}) { ProjectView(model:model,initial:d) } else { ContentUnavailableView("项目不存在",systemImage:"book") } }
            }.tabItem{Label("书库",systemImage:"books.vertical")}.tag(1)
            NavigationStack { TemplateHome(model:model) }.tabItem{Label("模板",systemImage:"rectangle.on.rectangle")}.tag(2)
            NavigationStack { List { Section("导入") { Picker("TXT 编码",selection:$model.encoding) { Text("自动识别").tag(nil as TextEncoding?); ForEach(TextEncoding.allCases,id:\.rawValue) { Text($0.rawValue).tag(Optional($0)) } } }; Section("关于") { LabeledContent("版本",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0.0"); LabeledContent("构建",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "100"); Text("所有项目保存在本机，默认不修改源文件。"); Text("支持受控 EPUB 编辑与本地排版；复杂版式可能需要保留原书。").font(.caption).foregroundStyle(.secondary); Link("使用说明与已知限制",destination:URL(string:"https://github.com/Darkspace-As/bookcraft/blob/main/docs/USER_GUIDE.md")!) } }.navigationTitle("设置") }.tabItem{Label("设置",systemImage:"gearshape")}.tag(3)
        }.disabled(model.busy).task { await model.refresh();await model.queue.initialize() }
        .fileImporter(isPresented:$importing,allowedContentTypes:[.plainText,UTType(filenameExtension:"epub") ?? .data],allowsMultipleSelection:false) { result in
            switch result { case .success(let urls): if let url=urls.first { Task { if let d=await model.importFile(url) { tab=1;path=[d.id] } } }; case .failure(let e):model.error=e.localizedDescription }
        }.alert("操作未完成",isPresented:Binding(get:{model.error != nil || model.queue.error != nil},set:{if !$0 {model.error=nil;model.queue.error=nil}})) { Button("好",role:.cancel){model.error=nil;model.queue.error=nil} } message:{ Text(model.error ?? model.queue.error ?? "") }
        .overlay(alignment:.top) { if model.busy { ProgressView("正在处理…").padding(12).background(.regularMaterial,in:Capsule()).allowsHitTesting(false) } }
    }
}
extension PageTheme { var label:String { switch self { case .classic:"古典典藏";case .modern:"现代深色";case .paper:"清新纸质";case .minimal:"极简出版" } } }
struct FutureFeature:View { let title:String,detail:String; var body:some View { ContentUnavailableView(title,systemImage:"hammer",description:Text(detail)).navigationTitle(title) } }
struct ThemePreview:View {
    let theme:PageTheme
    var colors:(Color,Color) {switch theme {case .classic:(Color(red:0.96,green:0.94,blue:0.89),Color(red:0.36,green:0.28,blue:0.20));case .modern:(Color(red:0.15,green:0.20,blue:0.22),.white);case .paper:(Color(red:0.91,green:0.93,blue:0.90),Color(red:0.22,green:0.30,blue:0.24));case .minimal:(.white,.black)}}
    var body:some View { VStack(spacing:22) { Text("私人典藏").font(.caption); Divider(); Text("山海之间").font(.largeTitle.bold()); Text("作者"); Spacer(minLength:20); Text("BOOKCRAFT").font(.caption) }.padding(36).frame(maxWidth:.infinity).foregroundStyle(colors.1).background(colors.0,in:RoundedRectangle(cornerRadius:DesignSystem.corner)).padding().navigationTitle(theme.label) }
}
