import SwiftUI
import UniformTypeIdentifiers
import BookCore

struct ProjectView:View {
    let model:Workspace
    @State private var draft:ProjectDraft
    @State private var book:Book?
    @State private var dirty=false
    @State private var deleting=false
    @State private var discarding=false
    @State private var recovery:ProjectDraft?
    @State private var recoveryChecked=false
    @State private var recovering=false
    @State private var checkpointTask:Task<Void,Never>?
    @State private var checkpointStatus=""
    @Environment(\.scenePhase) private var scenePhase
    // Sorted encoding ensures repeated view evaluations do not restart the debounce.
    var recoveryKey:Data? {guard dirty,recoveryChecked else{return nil};let e=JSONEncoder();e.outputFormatting=[.sortedKeys];return try? e.encode(draft)}
    @Environment(\.dismiss) private var dismiss
    init(model:Workspace,initial:ProjectDraft) { self.model=model;_draft=State(initialValue:initial) }
    var body:some View {
        List {
            Section { VStack(alignment:.leading,spacing:8) { Text(draft.title).font(.title2.bold()); Text("\(draft.format.uppercased()) · \(book?.chapters.count ?? 0) 个文档").font(.subheadline).foregroundStyle(.secondary); if dirty { Text("有未保存的修改").font(.caption).foregroundStyle(.orange);Text(checkpointStatus).font(.caption).foregroundStyle(.secondary) } }.padding(.vertical,8) }
            Section("模板") { NavigationLink { ApplyTemplateView(model:model,draft:$draft,dirty:$dirty) } label:{ MenuRow("应用模板","rectangle.stack","默认模板、组合与保存") };if draft.format=="epub"{NavigationLink{ExtractStyleView(model:model,draft:draft)}label:{MenuRow("提取原书排版","text.magnifyingglass","保存为排版子模板")}} }
            Section("编辑") {
                NavigationLink { MetadataView(model:model,draft:$draft,dirty:$dirty,book:book) } label:{ MenuRow("书籍资料","info.circle") }
                NavigationLink { ContentView(draft:$draft,dirty:$dirty,model:model,book:book) } label:{ MenuRow("内容管理","list.bullet.rectangle","章节、正文、智能整理") }
                NavigationLink { PageDesignView(draft:$draft,dirty:$dirty) } label:{ MenuRow("页面设计","doc.richtext","扉页、封面、信息页") }
                NavigationLink { TypographyView(draft:$draft,dirty:$dirty) } label:{ MenuRow("排版设计","textformat","字体、段落、标题、页面") }
                if draft.format=="epub" {NavigationLink{ResourceManagementView(context:EditContext(model:model,draft:$draft,dirty:$dirty))}label:{MenuRow("资源管理","folder","图片、CSS、全部资源")}}
            }
            Section("专业编辑") { NavigationLink { ProfessionalView(model:model,draft:$draft,dirty:$dirty) } label:{ MenuRow("高级工具","slider.horizontal.3","章节、搜索替换、资源与校验") } }
            Section("成品") { NavigationLink { PreviewExportView(model:model,draft:$draft,dirty:$dirty) } label:{ MenuRow("预览与导出","square.and.arrow.up","检查并生成 TXT / EPUB") } }
            Section { Button("删除本地项目",role:.destructive){deleting=true}.disabled(model.busy) }
        }.navigationTitle("电子书编辑").navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(dirty)
        .toolbar { if dirty { ToolbarItem(placement:.topBarLeading){Button("返回"){discarding=true}} };ToolbarItem(placement:.topBarTrailing){Button("保存") { Task { await save() } }.disabled(!dirty || model.busy)} }
        .confirmationDialog("放弃未保存的修改？",isPresented:$discarding,titleVisibility:.visible){Button("放弃",role:.destructive){discard()};Button("取消",role:.cancel){}}
        .task { if !recoveryChecked {let id=draft.id;do{recovery=try model.store.recovery(id);recovering=recovery != nil}catch{model.error="恢复草稿读取失败：\(error)"};recoveryChecked=true};await reload() }
        .confirmationDialog("发现未提交的恢复草稿",isPresented:$recovering,titleVisibility:.visible){Button("恢复编辑"){if let recovery{draft=recovery;dirty=true;checkpointStatus="已恢复草稿";Task{await reload()}}};Button("丢弃恢复稿",role:.destructive){do{try model.store.discardRecovery(draft.id);recovery=nil}catch{model.error=String(describing:error)}}}
        .onChange(of:recoveryKey){checkpointTask?.cancel();guard dirty else{return};checkpointTask=Task{try? await Task.sleep(for:.milliseconds(650));guard !Task.isCancelled,dirty else{return};writeCheckpoint()}}
        .onChange(of:model.busy){if !model.busy,dirty,recoveryChecked {writeCheckpoint()}}
        .onChange(of:scenePhase){if scenePhase != .active,dirty,!model.busy {checkpointTask?.cancel();writeCheckpoint()}}
        .onChange(of:dirty){model.unsavedProject=dirty ? draft.id:nil}
        .confirmationDialog("删除本地项目？原始外部文件不受影响。",isPresented:$deleting,titleVisibility:.visible) { Button("删除",role:.destructive) { let id=draft.id;Task { if await model.work({try $0.delete(id);return true}) == true { model.projects.removeAll{$0.id==id};model.unsavedProject=nil;dismiss() } } } }
    }
    func writeCheckpoint(){guard dirty,!model.busy else{return};do{try model.store.checkpoint(draft);checkpointStatus="恢复草稿已保存（尚未正式提交）"}catch{checkpointStatus="恢复草稿未保存：\(error)"}}
    func discard(){checkpointTask?.cancel();do{try model.store.discardRecovery(draft.id);model.unsavedProject=nil;dirty=false;dismiss()}catch{model.error=String(describing:error)}}
    func reload() async { let d=draft;if let b=await model.work({try $0.book(d)}) { book=b } }
    func save() async { checkpointTask?.cancel();let d=draft;if let saved=await model.work({try $0.save(d)}) { draft=saved;dirty=false;model.upsert(saved);await reload() }else{writeCheckpoint()} }
}
struct MetadataView:View {
    let model:Workspace
    @Binding var draft:ProjectDraft;@Binding var dirty:Bool
    let book:Book?
    var details:Binding<BookDetails>{Binding(get:{draft.details ?? BookDetails()},set:{draft.details=$0;dirty=true})}
    var body:some View{Form {
        Section("基本信息"){if draft.format=="txt"{TextField("书名",text:$draft.title);TextField("作者",text:$draft.author)}else{NavigationLink{EPUBMetadataEditor(context:EditContext(model:model,draft:$draft,dirty:$dirty))}label:{LabeledContent("书名与作者",value:draft.title)}}
            LabeledContent("字数",value:book.map{String($0.wordCount)} ?? draft.wordCount.map(String.init) ?? "尚未统计");LabeledContent("文件名",value:draft.filename)}
        Section("书籍资料"){TextField("标签（以逗号分隔）",text:details.tags);TextField("角色",text:details.characters);TextField("译者",text:details.translator);TextField("出版社",text:details.publisher);TextField("出版时间",text:details.published);TextField("系列",text:details.series);TextField("语言",text:details.language);NavigationLink{Form{TextEditor(text:details.synopsis).frame(minHeight:180)}.navigationTitle("简介")}label:{MenuRow("简介","text.alignleft")};NavigationLink{Form{TextEditor(text:details.review).frame(minHeight:180)}.navigationTitle("书评")}label:{MenuRow("书评","text.bubble")}}
        Section("阅读记录"){Picker("阅读状态",selection:details.status){ForEach(["","未读","阅读中","已读","搁置"],id:\.self){Text($0.isEmpty ? "未设置":$0).tag($0)}};Picker("评分",selection:details.rating){ForEach(0...5,id:\.self){Text($0==0 ? "未评分":"\($0) 星").tag($0)}}}
        Section("成品"){Toggle("在 EPUB 信息页显示书籍资料和字数",isOn:Binding(get:{draft.includeDetails==true},set:{draft.includeDetails=$0;dirty=true}));Text("扩展资料保存在项目中；打开此选项后会写入新生成的信息页。").font(.caption).foregroundStyle(.secondary)}
    }.navigationTitle("书籍资料").onChange(of:draft.title){dirty=true}.onChange(of:draft.author){dirty=true}}
}
struct ContentView:View {
    @Binding var draft:ProjectDraft; @Binding var dirty:Bool
    let model:Workspace;let book:Book?
    var body:some View { List {
        NavigationLink { ChapterList(model:model,draft:draft) } label:{MenuRow("章节与目录","list.number")}
        if draft.format=="txt" { NavigationLink { TextEditorPage(model:model,draft:$draft,dirty:$dirty) } label:{MenuRow("正文编辑","pencil")}.disabled(book==nil || draft.editorHistory?.operations.isEmpty == false); NavigationLink { TextPlanView(model:model,draft:$draft,dirty:$dirty) } label:{MenuRow("智能整理","wand.and.stars") }.disabled(draft.editorHistory?.operations.isEmpty == false) }
        else { Text("EPUB 正文请在高级工具中进行段落编辑。").foregroundStyle(.secondary) }
    }.navigationTitle("内容管理") }
}
struct ChapterList:View {
    let model:Workspace; let draft:ProjectDraft
    @State private var book:Book?
    var body:some View { List { if let book { ForEach(Array(book.chapters.enumerated()),id:\.offset) { _,c in NavigationLink { ScrollView { Text(c.text).frame(maxWidth:.infinity,alignment:.leading).padding().textSelection(.enabled) }.navigationTitle(c.title) } label:{ MenuRow(c.title,"doc.text",c.volume ?? "") } } } }.navigationTitle("章节与目录").task { let d=draft;book=await model.work{try $0.book(d)} } }
}
struct TextEditorPage:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var text:String?;@State private var edited="";@State private var resetPlan=false
    var body:some View {
        Group {if let text {if text.utf8.count>500_000 {ContentUnavailableView("文本较长",systemImage:"doc.text",description:Text("请在高级工具中使用章节分块编辑。"))}else{VStack(alignment:.leading){Text("编辑整理前的原始正文，保留章节标题。应用后需重新确认智能整理方案。").font(.caption).foregroundStyle(.secondary).padding(.horizontal);TextEditor(text:$edited).padding(8)}.toolbar{Button("应用"){if draft.plan != nil{resetPlan=true}else{apply()}}.disabled(edited==text || edited.utf8.count>500_000)}}}else{ContentUnavailableView("正文尚未载入",systemImage:"doc.text")}}
        .navigationTitle("原始正文编辑").task{if text==nil {let d=draft;if let value=await model.work({try $0.editableText(d)}){text=value;edited=value}}}
        .confirmationDialog("修改原始正文将清除已确认的整理方案，需重新生成变更预览。",isPresented:$resetPlan,titleVisibility:.visible){Button("应用并清除整理方案",role:.destructive){apply()};Button("取消",role:.cancel){}}
    }
    func apply(){draft.textOverride=edited;draft.plan=nil;dirty=true;text=edited}
}
struct TextPlanView:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var plan=TextPlan();@State private var report:TextReport?;@State private var ready=false
    var planKey:Data? {let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys];return try? encoder.encode(plan)}
    var body:some View { Form {
        Section("章节与分卷") { Toggle("识别章节",isOn:$plan.detectChapters);Toggle("自动分卷",isOn:Binding(get:{plan.chaptersPerVolume != nil},set:{plan.chaptersPerVolume=$0 ? 100:nil;if $0{plan.charactersPerVolume=nil}}));if plan.chaptersPerVolume != nil { Stepper("每卷 \(plan.chaptersPerVolume ?? 100) 章",value:Binding(get:{plan.chaptersPerVolume ?? 100},set:{plan.chaptersPerVolume=$0}),in:1...1000) };Toggle("按字符数分卷",isOn:Binding(get:{plan.charactersPerVolume != nil},set:{plan.charactersPerVolume=$0 ? 100_000:nil;if $0{plan.chaptersPerVolume=nil}}));if plan.charactersPerVolume != nil {Stepper("每卷约 \(plan.charactersPerVolume ?? 100_000) 字符",value:Binding(get:{plan.charactersPerVolume ?? 100_000},set:{plan.charactersPerVolume=$0}),in:10_000...1_000_000,step:10_000)} }
        Section("文本清洗") { Toggle("清除行尾空白",isOn:$plan.trimTrailingWhitespace);Toggle("合并连续空行",isOn:$plan.collapseBlankLines);Toggle("修复可能的断行",isOn:$plan.joinWrappedLines); Picker("简繁转换",selection:$plan.script){ Text("不转换").tag(ScriptConversion.none);Text("简体").tag(ScriptConversion.simplified);Text("繁体").tag(ScriptConversion.traditional) } }
        Button("生成变更预览") { let d=draft,p=plan;Task { if let r=await model.work({try $0.previewPlan(d,plan:p).report}) {report=r} } }.disabled(model.busy)
        if let report { Section("变更报告") { LabeledContent("字符数",value:"\(report.originalCharacters) → \(report.resultCharacters)"); LabeledContent("章节 / 卷",value:"\(report.chapterCount) / \(report.volumeCount)");ForEach(Array(report.changes.enumerated()),id:\.offset){_,c in LabeledContent(c.rule,value:"\(c.count)")};ForEach(Array(report.warnings.enumerated()),id:\.offset){_,w in Text(w).font(.caption)};Button("确认并保存整理方案") { let d=draft,p=plan;Task { if let saved=await model.work({try $0.confirmPlan(d,plan:p,confirm:true)}) {draft=saved;dirty=false;model.upsert(saved)} } }.disabled(model.busy) } }
    }.navigationTitle("智能整理").onAppear{if !ready {plan=draft.plan ?? model.preferences.plan;ready=true}}.onChange(of:planKey){report=nil} }
}
