import SwiftUI
import UniformTypeIdentifiers
import UIKit
import BookCore

struct ProjectView:View {
    let model:Workspace
    @State private var draft:ProjectDraft
    @State private var documentCount:Int?
    @State private var currentWordCount:Int?
    @State private var dirty=false
    @State private var deleting=false
    @State private var discarding=false
    @State private var recovery:ProjectDraft?
    @State private var recoveryChecked=false
    @State private var recovering=false
    @State private var checkpointTask:Task<Void,Never>?
    @State private var checkpointStatus=""
    @Environment(\.scenePhase) private var scenePhase
    @State private var changeToken:UInt64=0
    private var editContext: EditContext { EditContext(model: model, draft: trackedDraft, dirty: $dirty, changeToken: $changeToken) }
    var trackedDraft:Binding<ProjectDraft>{Binding(get:{draft},set:{draft=$0;changeToken &+= 1})}
    @Environment(\.dismiss) private var dismiss
    init(model:Workspace,initial:ProjectDraft) { self.model=model;_draft=State(initialValue:initial) }
    var body:some View {
        List {
            Section {HStack(alignment:.top,spacing:14){LibraryCover(draft:ProjectSummary(draft),store:model.store,width:64,height:92);VStack(alignment:.leading,spacing:6){Text(draft.title).font(.title3.weight(.semibold)).fixedSize(horizontal:false,vertical:true);if !draft.author.isEmpty{Text(draft.author).font(.subheadline).foregroundStyle(.secondary)};Text("\(draft.format.uppercased()) · \(documentCount ?? 0) 个章节/文档").font(.footnote).foregroundStyle(.secondary);if dirty{Label("有未保存的修改",systemImage:"pencil").font(.caption).foregroundStyle(.orange);Text(checkpointStatus).font(.caption).foregroundStyle(.secondary)}};Spacer(minLength:0)}.padding(.vertical,6)}
            Section("快速制作"){
                NavigationLink{SmartRefinementView(context:editContext)}label:{PrimaryMenuRow("智能精修","wand.and.stars","检查问题、自动修复并比较修改前后",expanded:true)}
                NavigationLink{AutomationSetup(model:model,single:true,refinementMode:true,initialProject:draft.id)}label:{MenuRow("一键精修成品","sparkles","按方案生成副本")}.disabled(dirty || model.busy)
                NavigationLink{BookLookupView(model:model,draft:trackedDraft,dirty:$dirty)}label:{MenuRow("在线补全书目","books.vertical")}
                NavigationLink{PreviewExportView(model:model,draft:trackedDraft,dirty:$dirty)}label:{PrimaryMenuRow("预览与导出","eye","查看实际排版、保存或分享成品")}
                NavigationLink{ApplyTemplateView(model:model,draft:trackedDraft,dirty:$dirty)}label:{MenuRow("应用模板","rectangle.stack","选择并应用已有模板")}
                NavigationLink{ProfessionalSearch(context:editContext)}label:{MenuRow("查找与替换","magnifyingglass","搜索文字并确认修改")}
            }
            Section("详细编辑"){
                NavigationLink{MetadataView(model:model,draft:trackedDraft,dirty:$dirty,wordCount:currentWordCount,chapterCount:documentCount)}label:{PrimaryMenuRow("书籍资料","info.circle","书名、作者、简介及出版资料",expanded:true)}
                NavigationLink{ContentView(draft:trackedDraft,dirty:$dirty,model:model,changeToken:$changeToken)}label:{PrimaryMenuRow("内容管理","list.bullet.rectangle","章节、目录、正文与搜索替换",expanded:true)}
                NavigationLink{PageDesignView(draft:trackedDraft,dirty:$dirty)}label:{PrimaryMenuRow("页面设计","doc.richtext","扉页、封面、书评与自定义页",expanded:true)}
                NavigationLink{TypographyView(draft:trackedDraft,dirty:$dirty)}label:{PrimaryMenuRow("排版设计","textformat","字体、段落、标题、边距及页面",expanded:true)}
                if draft.format=="epub"{NavigationLink{ResourceManagementView(context:editContext)}label:{PrimaryMenuRow("资源管理","folder","图片、样式、字体与其他资源",expanded:true)}}
                NavigationLink{QualityCenter(context:editContext)}label:{PrimaryMenuRow("质量检查","checkmark.shield","结构、链接与资源依赖",expanded:true)}
                NavigationLink{CaptureTemplateView(model:model,draft:draft)}label:{MenuRow("提取与保存模板","square.and.arrow.down")}
            }
            Section { Button("删除本地项目",role:.destructive){deleting=true}.disabled(model.busy) }
        }.bookPage("电子书编辑").toolbar(.hidden,for:.tabBar)
        .navigationBarBackButtonHidden(dirty)
        .toolbar { if dirty { ToolbarItem(placement:.topBarLeading){Button("返回"){discarding=true}} };ToolbarItemGroup(placement:.topBarTrailing){NavigationLink{EditHistoryView(context:editContext)}label:{Image(systemName:"clock.arrow.circlepath")}.accessibilityLabel("编辑历史");Button("保存") { Task { await save() } }.disabled(!dirty || model.busy)} }
        .confirmationDialog("放弃未保存的修改？",isPresented:$discarding,titleVisibility:.visible){Button("放弃",role:.destructive){Task{await discard()}};Button("取消",role:.cancel){}}
        .task { if !recoveryChecked {let id=draft.id;do{recovery=try await model.projectIO.run{try $0.recovery(id)};recovering=recovery != nil}catch{model.log("恢复草稿读取失败："+String(describing:error));model.error="暂时无法读取上次草稿，已保留原有项目。"};recoveryChecked=true};await reload() }
        .confirmationDialog("发现未提交的恢复草稿",isPresented:$recovering,titleVisibility:.visible){Button("恢复编辑"){if let recovery{draft=recovery;changeToken &+= 1;dirty=true;checkpointStatus="已恢复草稿";Task{await reload()}}};Button("丢弃恢复稿",role:.destructive){let id=draft.id;Task{do{try await model.projectIO.run{try $0.discardRecovery(id)};recovery=nil}catch{model.error="无法清除恢复草稿，请重试。"}}}}
        .onChange(of:changeToken){scheduleCheckpoint()}
        .onChange(of:scenePhase){if scenePhase != .active{scheduleCheckpoint(immediate:true)}}
        .onChange(of:dirty){model.unsavedProject=dirty ? draft.id:nil;if dirty{scheduleCheckpoint()}else{checkpointTask?.cancel()}}
        .confirmationDialog("删除本地项目？原始外部文件不受影响。",isPresented:$deleting,titleVisibility:.visible) { Button("删除",role:.destructive) { checkpointTask?.cancel();let id=draft.id;Task { if await model.work({try $0.delete(id);return true}) == true { model.projects.removeAll{$0.id==id};model.unsavedProject=nil;dismiss() } } } }
    }
    func scheduleCheckpoint(immediate:Bool=false){
        checkpointTask?.cancel();guard dirty,recoveryChecked else{return}
        let snapshot=draft,token=changeToken
        checkpointTask=Task{
            do{
                if !immediate{try await Task.sleep(for:.milliseconds(650))}
                try Task.checkCancellation()
                try await model.projectIO.run{try $0.checkpoint(snapshot)}
                if !Task.isCancelled,dirty,token==changeToken{checkpointStatus="恢复草稿已保存（尚未正式提交）"}
            }catch is CancellationError{}catch{
                if !Task.isCancelled,dirty,token==changeToken{checkpointStatus="恢复草稿未保存，请重新保存项目。"}
            }
        }
    }
    func discard()async{
        checkpointTask?.cancel();let id=draft.id
        if await model.work(queueIfBusy:true,{try $0.discardRecovery(id);return true})==true{
            model.unsavedProject=nil;dirty=false;dismiss()
        }
    }
    func reload()async{let d=draft;if let counts=await model.work(queueIfBusy:true,{store in
        try store.readingCounts(d)
    }){documentCount=counts.0;currentWordCount=counts.1}}
    func save()async{
        checkpointTask?.cancel();let d=draft
        if let saved=await model.work({try $0.save(d)}){draft=saved;dirty=false;model.upsert(saved);await reload()}
        else{scheduleCheckpoint(immediate:true)}
    }
}

struct MetadataView:View {
    let model:Workspace
    @Binding var draft:ProjectDraft;@Binding var dirty:Bool
    let wordCount:Int?
    var chapterCount:Int?=nil
    @State private var originalCover:Data?
    @State private var coverDesign=BookDesign()
    @State private var title=""
    @State private var author=""
    @State private var loaded=false
    @State private var localDetails=BookDetails()
    @State private var includeDetails=false
    var details:Binding<BookDetails>{$localDetails}
    var unapplied:Bool{loaded && (title != draft.title || author != draft.author || localDetails != (draft.details ?? BookDetails()) || includeDetails != (draft.includeDetails==true) || coverDesign.coverImage != draft.design?.coverImage)}
    var body:some View{Form {
        Section("封面"){
            NavigationLink{CoverView(design:$coverDesign,originalCover:originalCover)}label:{HStack{if let data=coverDesign.coverImage ?? originalCover,let image=UIImage(data:data){Image(uiImage:image).resizable().scaledToFit().frame(width:52,height:76)}else{Image(systemName:"book.closed").frame(width:52,height:76)};Text("编辑封面");Spacer()}}
        }
        Section("基本信息"){TextField("书名",text:$title);TextField("作者",text:$author)
            LabeledContent("字数",value:wordCount.map(String.init) ?? draft.wordCount.map(String.init) ?? "尚未统计");LabeledContent("章节数",value:chapterCount.map(String.init) ?? "尚未统计");LabeledContent("文件名",value:draft.filename)}
        Section("书籍资料"){TextField("原书评分",text:Binding(get:{localDetails.sourceRating ?? ""},set:{localDetails.sourceRating=$0.isEmpty ? nil:$0}));TextField("书籍 ID",text:Binding(get:{localDetails.bookID ?? ""},set:{localDetails.bookID=$0.isEmpty ? nil:$0}));TextField("评价人数",text:Binding(get:{localDetails.ratingCount ?? ""},set:{localDetails.ratingCount=$0.isEmpty ? nil:$0}));TextField("评价记录数",text:Binding(get:{localDetails.reviewCount ?? ""},set:{localDetails.reviewCount=$0.isEmpty ? nil:$0}));TextField("好评率",text:Binding(get:{localDetails.approvalRate ?? ""},set:{localDetails.approvalRate=$0.isEmpty ? nil:$0}));TextField("类型",text:Binding(get:{localDetails.category ?? ""},set:{localDetails.category=$0.isEmpty ? nil:$0}));TextField("上架日期",text:Binding(get:{localDetails.listedDate ?? ""},set:{localDetails.listedDate=$0.isEmpty ? nil:$0}));TextField("连载状态",text:Binding(get:{localDetails.serialStatus ?? ""},set:{localDetails.serialStatus=$0.isEmpty ? nil:$0}));TextField("来源",text:Binding(get:{localDetails.sourceName ?? ""},set:{localDetails.sourceName=$0.isEmpty ? nil:$0}));TextField("标签（以逗号分隔）",text:details.tags);TextField("角色",text:details.characters);TextField("译者",text:details.translator);TextField("出版社",text:details.publisher);TextField("出版时间",text:details.published);TextField("系列",text:details.series);TextField("语言",text:details.language);NavigationLink{Form{TextEditor(text:details.synopsis).frame(minHeight:180)}.bookPage("简介")}label:{MenuRow("简介","text.alignleft")};NavigationLink{Form{TextEditor(text:details.review).frame(minHeight:180)}.bookPage("书评")}label:{MenuRow("书评","text.bubble")}}
        Section("出版与来源"){
            TextField("副标题",text:optional($localDetails.subtitle))
            TextField("ISBN",text:optional($localDetails.isbn))
            TextField("平台 ID",text:optional($localDetails.platformID))
            TextField("ASIN",text:optional($localDetails.asin))
            TextField("来源链接",text:optional($localDetails.sourceURL)).textInputAutocapitalization(.never)
            TextField("内容更新时间",text:optional($localDetails.updated))
            TextField("来源字数",text:optional($localDetails.sourceWords))
            if let time=draft.localCreated{LabeledContent("导入文件创建",value:time.formatted())}
            if let time=draft.localModified{LabeledContent("导入文件修改",value:time.formatted())}
        }
        Section("阅读记录"){Picker("阅读状态",selection:details.status){ForEach(["","未读","阅读中","已读","搁置"],id:\.self){Text($0.isEmpty ? "未设置":$0).tag($0)}};Picker("评分",selection:details.rating){ForEach(0...5,id:\.self){Text($0==0 ? "未评分":"\($0) 星").tag($0)}}}
        Section("成品"){Toggle("在 EPUB 信息页显示书籍资料和字数",isOn:$includeDetails)}
        Section{Button("重新识别缺失资料",systemImage:"arrow.clockwise"){let d=draft;Task{if let found=await model.work(queueIfBusy:true,{try $0.recognizeMissingMetadata(d,force:true)}){if let info=found.details{localDetails.fillMissing(from:info)};if title.isEmpty || title==(d.filename as NSString).deletingPathExtension{title=found.title};if author.isEmpty{author=found.author}}}}}
    }.bookPage("书籍资料").guardUnapplied(unapplied).onAppear{if !loaded{title=draft.title;author=draft.author;localDetails=draft.details ?? BookDetails();includeDetails=draft.includeDetails==true;coverDesign=draft.design ?? BookDesign();loaded=true}}.task{let d=draft;originalCover=await model.work(queueIfBusy:true,{store in var original=d;original.design?.coverImage=nil;return try store.coverData(original)}) ?? nil}.toolbar{Button("保存项目"){saveMetadata()}.disabled(model.busy || title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}}
    func optional(_ value:Binding<String?>)->Binding<String>{
        Binding(get:{value.wrappedValue ?? ""},set:{value.wrappedValue=$0.isEmpty ? nil:$0})
    }
    func saveMetadata(){let t=title,a=author,d=draft,info=localDetails,include=includeDetails,cover=coverDesign.coverImage,composition=coverDesign.restorableCoverComposition;Task{if let saved=await model.work({store in var next=d;if d.format=="epub" && (d.title != t || d.author != a){next=try store.edit(d,operation:.metadata(title:t,author:a))}else{next.title=t;next.author=a};next.details=info;next.metadataRecognitionVersion=1;next.includeDetails=include;if next.design?.coverImage != cover{var design=next.design ?? BookDesign();design.coverImage=cover;design.savedCoverComposition=composition;next.design=design};next.recordManualChanges(from:d);return try store.save(next)}){draft=saved;dirty=false;model.upsert(saved)}}}
}
struct ContentView:View {
    @Binding var draft:ProjectDraft; @Binding var dirty:Bool
    let model:Workspace
    let changeToken: Binding<UInt64>
    var context:EditContext{EditContext(model:model,draft:$draft,dirty:$dirty,changeToken:changeToken)}
    var body:some View{List{
        NavigationLink{if draft.format=="txt"{ProfessionalChapters(context:context)}else{EPUBChapterStructureView(context:context)}}label:{PrimaryMenuRow("章节管理","list.number","新增、重命名、拆分、合并和调整顺序",expanded:true)}
        NavigationLink{VisualBodyStudio(context:context)}label:{PrimaryMenuRow("可视化正文","text.alignleft","阅读章节与精确编辑",expanded:true)}
        NavigationLink{ChapterList(model:model,draft:draft)}label:{PrimaryMenuRow("目录预览","list.bullet.indent","查看文档与章节内容",expanded:true)}
        NavigationLink{AddChapterView(context:context)}label:{PrimaryMenuRow("新增或导入章节","plus.square","新建正文或复制其他书籍的纯文本章节",expanded:true)}
        if draft.format=="txt"{NavigationLink{TextEditorPage(model:model,draft:$draft,dirty:$dirty)}label:{PrimaryMenuRow("原始正文","pencil","编辑整理前的文本",expanded:true)}.disabled(draft.editorHistory?.operations.isEmpty == false);NavigationLink{TextPlanView(model:model,draft:$draft,dirty:$dirty)}label:{PrimaryMenuRow("智能整理","wand.and.stars","识别章节、清洗及简繁转换",expanded:true)}.disabled(draft.editorHistory?.operations.isEmpty == false)}
        else{NavigationLink{ProfessionalResources(context:context,kind:.paragraph)}label:{PrimaryMenuRow("正文编辑","pencil","按文档修改可编辑段落",expanded:true)}}
        NavigationLink{ProfessionalSearch(context:context)}label:{PrimaryMenuRow("全文搜索与替换","magnifyingglass","查找并预览替换内容",expanded:true)}
    }.bookPage("内容管理")}
}

struct ChapterList:View {
    let model:Workspace;let draft:ProjectDraft
    @State private var book:Book?
    @State private var indexed:IndexedPublication?
    @State private var outline:PublicationOutline?
    var body:some View{List{
        if let outline{
            if !outline.toc.isEmpty{Section("目录树"){OutlineGroup(outline.toc,children:\.children){node in row(node)}}}
            if !outline.landmarks.isEmpty{Section("导航地标"){OutlineGroup(outline.landmarks,children:\.children){node in row(node)}}}
            if !outline.pageList.isEmpty{Section("页码目录"){OutlineGroup(outline.pageList,children:\.children){node in row(node)}}}
            Section("阅读顺序"){ForEach(outline.documents){doc in
                NavigationLink{chapter(doc.index,anchor:nil)}label:{MenuRow(doc.title,"doc.text",doc.linear ? "第 \(doc.index+1) 章":"附加内容")}
            }}
            if !outline.limitations.isEmpty{Section("检查说明"){ForEach(outline.limitations,id:\.self){Text($0).font(.caption)}}}
        }else if let book{Section("阅读顺序"){ForEach(Array(book.chapters.enumerated()),id:\.offset){i,c in NavigationLink{chapter(i,anchor:nil)}label:{MenuRow(c.title,"doc.text",c.volume ?? "")}}}}
        else if model.busy{ProgressView("读取目录")}else{Text("未取得目录").foregroundStyle(.secondary)}
    }.bookPage("章节与目录").task{
        let d=draft
        if let result=await model.work({store -> (Book?,IndexedPublication?,PublicationOutline?) in
            if let p=try store.indexedPublication(d){return (nil,p,try p.outline())}
            let b=try store.book(d);return(b,nil,try? PublicationOutline.build(b))
        }){book=result.0;indexed=result.1;outline=result.2}
    }}
    @ViewBuilder func row(_ node:PublicationNode)->some View{
        if let target=node.target,let i=(indexed?.documentPaths ?? book?.documentPaths ?? []).firstIndex(of:target.path){
            NavigationLink{chapter(i,anchor:target.fragment)}label:{MenuRow(node.title,"doc.text",target.fragment == nil ? "":"章节内位置")}
        }else{Text(node.title)}
    }
    @ViewBuilder func chapter(_ i:Int,anchor:String?)->some View{
        if let indexed{OutputPreview(publication:indexed,draft:draft,initialPage:i,initialAnchor:anchor)}
        else if let book,book.chapters.indices.contains(i){ScrollView{Text(book.chapters[i].text).frame(maxWidth:.infinity,alignment:.leading).padding().textSelection(.enabled)}.bookPage(book.chapters[i].title)}
    }
}

struct TextEditorPage:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var text:String?;@State private var edited="";@State private var resetPlan=false
    var body:some View {
        Group {if let text {if text.utf8.count>500_000 {ContentUnavailableView("文本较长",systemImage:"doc.text",description:Text("请在内容管理中使用章节分块编辑。"))}else{VStack(alignment:.leading){TextEditor(text:$edited).padding(8)}.toolbar{Button("应用"){if draft.plan != nil{resetPlan=true}else{apply()}}.disabled(edited==text || edited.utf8.count>500_000)}}}else{ContentUnavailableView("正文尚未载入",systemImage:"doc.text")}}
        .bookPage("原始正文编辑").guardUnapplied(text.map{$0 != edited} ?? false).task{if text==nil {let d=draft;if let value=await model.work({try $0.editableText(d)}){text=value;edited=value}}}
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
    }.bookPage("智能整理").onAppear{if !ready {plan=draft.plan ?? model.preferences.plan;ready=true}}.onChange(of:planKey){report=nil} }
}


/// Local form fields are not part of the project checkpoint until Apply is pressed.
private struct UnappliedEditorGuard:ViewModifier{
    let changed:Bool
    @State private var confirming=false
    @Environment(\.dismiss) private var dismiss
    func body(content:Content)->some View{
        content.navigationBarBackButtonHidden(changed)
            .toolbar{if changed{ToolbarItem(placement:.topBarLeading){Button("返回"){confirming=true}}}}
            .confirmationDialog("放弃尚未应用的修改？",isPresented:$confirming,titleVisibility:.visible){
                Button("放弃",role:.destructive){dismiss()}
                Button("继续编辑",role:.cancel){}
            }
    }
}
extension View{
    func guardUnapplied(_ changed:Bool)->some View{modifier(UnappliedEditorGuard(changed:changed))}
}

struct BookLookupView:View{
    let model:Workspace
    @Binding var draft:ProjectDraft
    @Binding var dirty:Bool
    @State private var source=BookSource.fanqie
    @State private var query=""
    @State private var candidate:BookCandidate?
    @State private var selected=Set<BibliographicField>()
    @State private var job:Task<Void,Never>?
    @State private var error=""
    @State private var proof:TemplateProof?
    @State private var snapshot:ProjectDraft?
    @State private var useAuthor=true
    @State private var previous:ProjectDraft?
    @State private var applied:ProjectDraft?
    @State private var seeded=false
    @State private var isbn=""
    @State private var searchTitle=""
    @State private var searchAuthor=""
    @State private var choices=[BookCandidate]()
    @AppStorage("qimaoArchiveLookup") private var includeArchive=true
    @State private var webWork:QimaoWork?
    @State private var copiedHeader=""
    @State private var coverFailure=false

    var body:some View{
        ScrollViewReader { proxy in
            lookupList.onChange(of:candidate?.id) {
                if candidate?.archiveDate != nil {proxy.scrollTo("archive-info",anchor:.top)}
            }.onChange(of:proof != nil) {
                if proof != nil {proxy.scrollTo("book-lookup-filename",anchor:.center)}
            }
        }
    }
    private var lookupList:some View{
        List{
            Section{
                Picker("来源",selection:$source){ForEach(BookSource.allCases,id:\.self){Text($0.title).tag($0)}}
                Text(source.status).font(.caption).foregroundStyle(.secondary)
                TextField("作品详情链接或 ID",text:$query).textInputAutocapitalization(.never).autocorrectionDisabled()
                if source == .qimao {
                    Button("在七猫页面自动识别"){
                        do{
                            let url=try BookSource.qimao.inputURL(query)
                            clear()
                            webWork=QimaoWork(id:url)
                        }catch{show(error)}
                    }.disabled(query.isEmpty)
                    NavigationLink {
                        QimaoSelectionView(input:query,header:$copiedHeader){item in
                            clear();candidate=item
                        }
                    }label:{MenuRow("从七猫作品页复制书目","doc.on.clipboard")}
                    .disabled(query.isEmpty)
                    NavigationLink {
                        QimaoIndexView {book in
                            clear()
                            query=book.id.absoluteString
                            candidate=book
                            selected=book.conflicts(with:draft).isEmpty ? book.missingFields(in:draft):[]
                        }
                    }label:{MenuRow("查找七猫书目索引","books.vertical")}
                    Toggle("未收录时查询公开网页存档",isOn:$includeArchive)
                        .onChange(of:includeArchive){clear()}
                    if includeArchive {
                        Text("必要时将七猫公开作品链接发给 Internet Archive。仅查询已有存档，不上传正文。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if source == .qidian || source == .qimao {
                    Button("仅核对链接与编号"){reference()}.disabled(query.isEmpty)
                }
                Button(source.identifierOnly ? "核对链接与编号":error.isEmpty ? "查询书目":"重试查询"){lookup()}.disabled(query.isEmpty)
            }footer:{Text(source == .qimao ? "书匠索引从 GitHub 或其分发服务获取，按编号在本机匹配。":"只向所选来源发送查询，不上传正文。查询失败仍可在书籍资料中手动填写。")}
            .disabled(job != nil)
            .onChange(of:query){
                copiedHeader=""
                if candidate?.indexChecked == nil || candidate?.id.absoluteString != query {clear()}
            }.onChange(of:source){clear();copiedHeader=""}
            Section{
                DisclosureGroup("出版物检索 · Open Library"){
                    TextField("优先使用 ISBN",text:$isbn).textInputAutocapitalization(.never)
                    if isbn.isEmpty {
                        TextField("书名",text:$searchTitle)
                        TextField("作者",text:$searchAuthor)
                    }
                    Button("查找版本候选"){search()}
                    Text("查询只发送 ISBN 或书名和作者。作品可能有多个版本，请逐一核对。").font(.caption)
                    ForEach(choices){item in
                        Button{
                            candidate=item;selected=item.suggested(for:draft);proof=nil;coverFailure=false;error=""
                        }label:{
                            VStack(alignment:.leading){
                                Text(item.name)
                                Text([item.values[.author],item.values[.publisher],item.values[.published],item.values[.isbn]].compactMap{$0}.joined(separator:" · ")).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }.disabled(job != nil).onChange(of:isbn){clear()}.onChange(of:searchTitle){clear()}.onChange(of:searchAuthor){clear()}
            if job != nil {ProgressView("正在处理");Button("取消"){job?.cancel();job=nil}}
            if !error.isEmpty{Text(error).foregroundStyle(.secondary)}
            if let candidate {
                if coverFailure {
                    Button("保留现有封面，继续预览"){
                        selected.remove(.cover)
                        prepare(candidate)
                    }.disabled(job != nil || selected.subtracting([.cover]).isEmpty)
                }
                details(candidate)
            }
            if let proof,let snapshot {
                Section("确认补全"){
                    if selected.contains(.cover),let bytes=proof.draft.design?.coverImage,let cover=UIImage(data:bytes){
                        Image(uiImage:cover).resizable().scaledToFit().frame(maxHeight:200)
                            .accessibilityLabel("准备使用的新封面").accessibilityIdentifier("book-lookup-cover")
                    }
                    Text(proof.draft.outputStem+".epub").id("book-lookup-filename")
                    NavigationLink("浏览扉页与成品"){OutputPreview(publication:proof.publication,draft:proof.draft)}
                    Button("确认应用到当前草稿"){
                        guard draft.matches(snapshot) else{error="草稿发生变化，请重新预览。";self.proof=nil;return}
                        previous=draft;applied=proof.draft;draft=proof.draft;dirty=true;clear()
                    }
                }
            }
            if let previous,let applied{
                Section("已补全，保存后可从版本记录恢复"){
                    Button("撤销本次补全"){
                        guard draft.matches(applied) else{error="当前草稿已变化。";return}
                        draft=previous;dirty=true;self.previous=nil;self.applied=nil;clear()
                    }
                }
            }
            if let origins=draft.origins,!origins.isEmpty {
                DisclosureGroup("字段来源"){
                    ForEach(BibliographicField.allCases,id:\.self){key in
                        if let origin=origins[key.rawValue]{
                            VStack(alignment:.leading){
                                Text(key.label)
                                if let date=origin.indexChecked{Text("书匠索引 · 核对日期 "+date).font(.caption)}
                                if let date=origin.archiveDate{Text("Internet Archive · 存档日期 "+date).font(.caption)}
                                if origin.manual{Text("手动确认").font(.caption)}
                                Text(origin.source).font(.caption)
                                Text(origin.fetched.formatted()).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }.bookPage("在线补全书目").sheet(item:$webWork){work in
            QimaoLookupView(work:work){item in
                guard webWork?.id==work.id,source == .qimao,
                      (try? source.inputURL(query))==work.id else{return}
                clear()
                webWork=nil
                candidate=item
                selected=item.suggested(for:draft)
            }
        }.onAppear{
            if !seeded {
                isbn=draft.details?.isbn ?? "";searchTitle=draft.title;searchAuthor=draft.author
                seeded=true;useAuthor=draft.useAuthorFilename ?? true
                query=draft.details?.sourceURL ?? draft.details?.platformID ?? ""
                if let u=URL(string:query),let pair=try? BookSource.resolve(u){source=pair.0}
                else if let existing=BookSource.allCases.first(where:{$0.title==draft.details?.sourceName}){source=existing}
                else if let asin=draft.details?.asin,!asin.isEmpty{source = .kindle;query=asin}
            }
        }.onDisappear{job?.cancel();job=nil}
    }
    @ViewBuilder func details(_ value:BookCandidate)->some View{
        let conflicts=value.conflicts(with:draft)
        Section(value.name){
            if let date=value.archiveDate {
                Text("公开网页存档 · "+date)
                    .font(.subheadline).accessibilityIdentifier("qimao-archive-result").id("archive-info")
                Text("来自 Internet Archive。书目与封面可能有变化，不采用存档中的连载进度。")
                    .font(.footnote).foregroundStyle(.secondary)
                Text(value.name+" · "+(value.values[.author] ?? ""))
                Link("核对七猫原页",destination:value.id)
            }else if let date=value.indexChecked {
                Text("来自书匠索引 · 核对日期 "+date).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("qimao-index-result")
                Link("核对七猫原页",destination:value.id)
            }else if !value.isCopied,value.values[.title] != nil,value.values[.sourceName]==BookSource.qimao.title {
                Text(value.values[.cover] == nil ? "已识别七猫书目，本页未找到可核对的封面。" : "已识别七猫书目和封面。勾选封面后可预览替换效果。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if value.isCopied {
                Text("来自你复制的七猫书目。请核对作品链接与书名，确认的字段将作为手填资料保留。").font(.footnote)
                Text(value.id.absoluteString).font(.caption).foregroundStyle(.secondary)
            }
            if !conflicts.isEmpty{
                Text("以下字段不一致，已阻止合并。请核对版本或更换链接。")
                ForEach(conflicts,id:\.self){k in Text("\(k.label)　\(draft.metadata(k)) → \(value.values[k] ?? "")")}
            }else{
                if value.values[.title] != nil && draft.title == (draft.filename as NSString).deletingPathExtension && !draft.locked(.title) {
                    Text("当前书名取自文件名，可在下方核对是否换成作品名。").font(.footnote)
                }
                if value.values[.cover] != nil,!draft.locked(.cover) {
                    Button("连同封面预览"){
                        selected.insert(.cover)
                        prepare(value)
                    }
                    if !draft.metadata(.cover).isEmpty {
                        Text("确认应用后将替换项目封面，原有封面图层会失效。").font(.footnote)
                    }
                }
                Button(value.isCopied ? "选择未填写字段":"选择缺失字段"){
                    selected=value.missingFields(in:draft);proof=nil;coverFailure=false
                }
                ForEach(BibliographicField.allCases,id:\.self){k in
                    if let incoming=value.values[k],incoming != draft.metadata(k) {
                        Toggle(isOn:Binding(get:{selected.contains(k)},set:{on in
                            if on{selected.insert(k)}else{selected.remove(k)};proof=nil
                            if k == .cover {coverFailure=false;error=""}
                        })){
                            VStack(alignment:.leading,spacing:4){
                                Text(k.label+(draft.locked(k) ? " · 已手填":""))
                                if !draft.metadata(k).isEmpty{Text("原值　"+draft.metadata(k)).foregroundStyle(.secondary).font(.caption)}
                                Text(k == .cover ? "获取并替换封面，原图层将失效":incoming).font(.subheadline)
                            }
                        }.disabled(draft.locked(k))
                    }
                }
                Toggle("文件名包含作者",isOn:$useAuthor).onChange(of:useAuthor){proof=nil}
                Button("预览所选补全"){prepare(value)}.disabled(selected.isEmpty)
            }
        }.disabled(job != nil)
    }
    func search(){
        let retry = !error.isEmpty
        clear()
        job=Task{
            defer{if !Task.isCancelled{job=nil}}
            do{
                let list=try await BookLookup.shared.search(isbn:isbn,title:searchTitle,author:searchAuthor,refresh:retry)
                try Task.checkCancellation()
                choices=list
                if list.isEmpty{error="没有找到可核对的版本，请检查 ISBN 或改用书名和作者。"}
            }catch{show(error)}
        }
    }
    func clear(){choices=[];candidate=nil;proof=nil;error="";selected=[];coverFailure=false}
    func reference(){
        clear()
        do{candidate=try source.reference(query)}catch{show(error)}
    }
    func lookup(){
        let refresh = !error.isEmpty
        clear()
        job=Task{
            defer{if !Task.isCancelled{job=nil}}
            do {
                let url=try source.inputURL(query)
                let item:BookCandidate
                do{
                    item=try await BookLookup.shared.lookupWithIndex(url,refresh:refresh,includeArchive:includeArchive)
                }catch let issue as ConfigurationIssue where source == .qimao && issue.path == BookSource.qimao.title {
                    try Task.checkCancellation()
                    webWork=QimaoWork(id:url)
                    return
                }
                try Task.checkCancellation()
                candidate=item
                if item.archiveDate != nil && item.conflicts(with:draft).isEmpty {
                    selected=item.missingFields(in:draft)
                }else{selected=item.suggested(for:draft)}
            }catch{show(error)}
        }
    }
    func prepare(_ item:BookCandidate){
        let base=draft,fields=selected,store=model.store,fileName=useAuthor
        error="";proof=nil;coverFailure=false
        job=Task{
            defer{if !Task.isCancelled{job=nil}}
            do{
                var bytes:Data?
                if fields.contains(.cover) {
                    do {
                        let data=try await BookLookup.shared.cover(item)
                        bytes=try CoverImageImport.normalized(data)
                    } catch {
                        guard !Task.isCancelled else{return}
                        coverFailure=true
                        self.error="封面暂时无法读取。可以重试，或保留现有封面并补全其他资料。"
                        model.log("书目封面获取或解码失败")
                        return
                    }
                }
                try Task.checkCancellation()
                let cover=bytes
                var next=try await Task.detached{try store.supplement(base,candidate:item,fields:fields,cover:cover)}.value
                try Task.checkCancellation()
                if var design=next.design,let saved=design.restorableCoverComposition {
                    var canvas=saved.canvas
                    for i in canvas.layers.indices {
                        if canvas.layers[i].binding == .title {canvas.layers[i].text=String(next.title.prefix(256))}
                        if canvas.layers[i].binding == .author {canvas.layers[i].text=String(next.author.prefix(256))}
                    }
                    if canvas != saved.canvas {
                        let image=try saved.backgroundImage.map{try CoverCompositionRenderer.thumbnail($0)}
                        let raster=try CoverCompositionRenderer.render(canvas,photo:image)
                        try design.setCoverComposition(canvas:canvas,background:saved.backgroundImage,raster:raster)
                        next.design=design
                    }
                }
                next.useAuthorFilename=fileName
                let completed=next
                let preview=try await Task.detached{try store.proof(nil,book:completed)}.value
                try Task.checkCancellation()
                guard draft.matches(base) else{throw BookError.conflict}
                snapshot=base;proof=preview
            }catch{show(error)}
        }
    }
    func show(_ failure:Error){
        if !Task.isCancelled {
            error=(failure as? ConfigurationIssue)?.errorDescription ?? (failure is URLError ? "无法连接该来源，请稍后重试。":UserFacingError.message(failure))
        }
    }
}

private struct QimaoSelectionView:View {
    let input:String
    @Binding var header:String
    let accept:(BookCandidate)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var message=""

    var body:some View {
        Form {
            if let url=try? BookSource.qimao.inputURL(input) {
                Section {
                    Link(destination:url) {
                        SettingsRow(name:"打开七猫作品页",image:"safari",external:true)
                    }
                    Text(url.absoluteString).font(.footnote).foregroundStyle(.secondary)
                } footer: {
                    Text("在浏览器中查看作品，按网站提示操作。复制从书名到作者、字数及更新时间的资料，不需要正文。")
                }
                Section {
                    TextEditor(text:$header)
                        .frame(minHeight:180)
                        .accessibilityLabel("从作品页复制的书目")
                        .onChange(of:header){message=""}
                    Button("识别并核对书目") {
                        do {
                            let item=try Bibliography.qimaoSelection(header,for:url)
                            accept(item)
                            dismiss()
                        } catch {
                            message=(error as? ConfigurationIssue)?.errorDescription ?? "暂时无法识别，请检查粘贴的内容。"
                        }
                    }.disabled(header.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                    if !message.isEmpty {Text(message).foregroundStyle(.secondary)}
                } header: {Text("在这里粘贴")} footer: {
                    Text("粘贴内容仅在本机识别，不会自动应用。返回后请核对书名、作者和链接。")
                }
            } else {
                Text("请返回填写七猫作品详情链接或作品编号。")
            }
        }.bookPage("复制七猫书目")
        .onAppear {
            #if targetEnvironment(simulator)
            if header.isEmpty,let fixture=ProcessInfo.processInfo.environment["BOOKCRAFT_TEST_BOOK_HEADER"] {
                header=fixture
            }
            #endif
        }
    }
}
