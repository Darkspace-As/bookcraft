import SwiftUI
import UniformTypeIdentifiers
import BookCore

@MainActor struct EditContext {
    let model:Workspace;let draft:Binding<ProjectDraft>;let dirty:Binding<Bool>
    func apply(_ op:EditorOperation) async -> Bool {
        let d=draft.wrappedValue
        guard let next=await model.work({try $0.edit(d,operation:op)}) else {return false}
        draft.wrappedValue=next;dirty.wrappedValue=true;return true
    }
    func undo(_ redo:Bool) async {
        let d=draft.wrappedValue
        if let next=await model.work({try $0.undoEdit(d,redo:redo)}) {draft.wrappedValue=next;dirty.wrappedValue=true}
    }
}
struct ProfessionalView:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var clearing=false
    var context:EditContext {EditContext(model:model,draft:$draft,dirty:$dirty)}
    var body:some View { List {
        Section("内容") {
            if draft.format=="txt" {NavigationLink{ProfessionalChapters(context:context)}label:{MenuRow("章节编辑","list.number","拆分、合并、重命名、分块编辑")}}
            else {NavigationLink{EPUBChapterStructureView(context:context)}label:{MenuRow("EPUB 章节重组","list.number","按正文块拆分、相邻章节合并")};NavigationLink{EPUBMetadataEditor(context:context)}label:{MenuRow("EPUB 书籍资料","info.circle","保留原 OPF 结构")};NavigationLink{ProfessionalResources(context:context,kind:.paragraph)}label:{MenuRow("EPUB 正文编辑","pencil","安全修改纯文本段落")}}
            NavigationLink{ProfessionalSearch(context:context)}label:{MenuRow("全文搜索与替换","magnifyingglass","先预览，再确认")}
        }
        if draft.format=="epub" {Section("资源") {NavigationLink{ProfessionalResources(context:context,kind:.css)}label:{MenuRow("CSS 编辑","curlybraces","本地受控样式")};NavigationLink{ManagedImageList(context:context)}label:{MenuRow("图片资源管理","photo","插入、替换、重命名与安全删除")}}}
        Section("编辑历史") {LabeledContent("已应用操作",value:"\(draft.editorHistory?.cursor ?? 0) / \(draft.editorHistory?.operations.count ?? 0)");Button("撤销",systemImage:"arrow.uturn.backward"){Task{await context.undo(false)}}.disabled((draft.editorHistory?.cursor ?? 0)==0);Button("重做",systemImage:"arrow.uturn.forward"){Task{await context.undo(true)}}.disabled((draft.editorHistory?.cursor ?? 0)>=(draft.editorHistory?.operations.count ?? 0));Button("清除未应用历史",role:.destructive){clearing=true}.disabled((draft.editorHistory?.cursor ?? 0) != 0 || draft.editorHistory?.operations.isEmpty != false)}
        Section("质量检查") {NavigationLink{StructureCheckView(context:context)}label:{MenuRow("结构与链接检查","checkmark.shield","目录、资源、锚点")};NavigationLink{ResourceAuditView(model:context.model,draft:context.draft.wrappedValue)}label:{MenuRow("成品资源报告","doc.text.magnifyingglass","CSS、图片、字体与依赖")}}
    }.navigationTitle("高级工具").confirmationDialog("清除已经撤销的操作记录？",isPresented:$clearing,titleVisibility:.visible){Button("清除",role:.destructive){draft.editorHistory=nil;dirty=true}} }
}
struct ProfessionalChapters:View {
    let context:EditContext;@State private var book:Book?
    var body:some View {List {if let book {ForEach(book.chapters.indices,id:\.self){i in NavigationLink{ChapterOperations(context:context,chapter:book.chapters[i],index:i,canMerge:i+1<book.chapters.count && book.chapters[i].volume==book.chapters[i+1].volume,canMoveUp:i>0 && book.chapters[i].volume==book.chapters[i-1].volume)}label:{MenuRow(book.chapters[i].title,"doc.text",book.chapters[i].volume ?? "第 \(i+1) 个文档")}}}else{ProgressView()}}.navigationTitle("章节编辑").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}} }
}
struct ChapterOperations:View {
    let context:EditContext;let chapter:Chapter;let index:Int;let canMerge:Bool;let canMoveUp:Bool
    @Environment(\.dismiss) private var dismiss
    @State private var title="";@State private var splitLine=1;@State private var splitTitle="新章节";@State private var merging=false
    var lineCount:Int {chapter.text.utf8.reduce(1){$0+($1==10 ? 1:0)}}
    var body:some View {List {
        Section("章节") {TextField("章节标题",text:$title);Button("应用标题"){run(.rename(chapter:index,title:title))};LabeledContent("行数",value:"\(lineCount)")}
        Section("正文") {NavigationLink{ChapterBlockEditor(context:context,chapter:chapter,index:index)}label:{MenuRow("分块编辑","square.split.2x1","每次最多 100 行")}}
        Section("拆分") {if lineCount>1 {Stepper("在第 \(splitLine) 行后拆分",value:$splitLine,in:1...max(1,lineCount-1));TextField("新章节标题",text:$splitTitle);Button("确认拆分"){run(.split(chapter:index,line:splitLine,title:splitTitle))}}else{Text("单行章节不能按行拆分。")}}
        Section("顺序") {Button("上移一章"){run(.move(chapter:index,to:index-1))}.disabled(!canMoveUp);Button("下移一章"){run(.move(chapter:index,to:index+1))}.disabled(!canMerge);Button("合并下一章"){merging=true}.disabled(!canMerge)}
    }.navigationTitle(chapter.title).onAppear{title=chapter.title}.confirmationDialog("合并相邻同卷章节？正文顺序不变。",isPresented:$merging,titleVisibility:.visible){Button("合并"){run(.merge(chapter:index))}} }
    func run(_ op:EditorOperation){Task{if await context.apply(op){dismiss()}}}
}
struct ChapterBlockEditor:View {
    let context:EditContext;let chapter:Chapter;let index:Int
    @State private var page=0;@State private var text="";@State private var initial="";@State private var loaded=false
    @Environment(\.dismiss) private var dismiss
    let lines:[String]
    init(context:EditContext,chapter:Chapter,index:Int){self.context=context;self.chapter=chapter;self.index=index;self.lines=chapter.text.components(separatedBy:"\n")}
    var pages:Int {max(1,(lines.count+99)/100)}
    var body:some View {VStack {HStack{Button("上一块"){page-=1;load()}.disabled(page==0 || text != initial);Spacer();Text("\(page+1) / \(pages)").font(.caption);Spacer();Button("下一块"){page+=1;load()}.disabled(page+1>=pages || text != initial)}.padding();if text != initial {Button("放弃本块未应用修改"){text=initial}};if text.utf8.count<=500_000 {TextEditor(text:$text).padding(8)}else{ContentUnavailableView("当前文本块过大",systemImage:"doc.text",description:Text("请先拆分原始长行或章节。"))}}.navigationTitle("分块正文").toolbar{Button("应用本块"){let start=page*100,count=min(100,lines.count-start),value=text;Task{if await context.apply(.replaceLines(chapter:index,start:start,count:count,text:value)){dismiss()}}}.disabled(!loaded || text.utf8.count>500_000)}.onAppear{if !loaded {load();loaded=true}} }
    func load(){text=lines.dropFirst(page*100).prefix(100).joined(separator:"\n");initial=text}
}
struct EPUBMetadataEditor:View {
    let context:EditContext;@State private var title="";@State private var author="";@Environment(\.dismiss) private var dismiss
    var body:some View {Form{Section("书籍资料"){TextField("书名",text:$title);TextField("作者",text:$author)};Button("应用元数据"){let t=title,a=author;Task{if await context.apply(.metadata(title:t,author:a)){dismiss()}}}}.navigationTitle("EPUB 书籍资料").onAppear{title=context.draft.wrappedValue.title;author=context.draft.wrappedValue.author} }
}
enum ResourceEditKind {case paragraph,css,image}
struct ProfessionalResources:View {
    let context:EditContext;let kind:ResourceEditKind;@State private var book:Book?;@State private var query=""
    var body:some View {List {if let book {ForEach(book.resourcePaths.filter{matches($0) && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))},id:\.self){path in NavigationLink{switch kind {case .paragraph:ParagraphList(context:context,book:book,path:path);case .css:CSSResourceEditor(context:context,book:book,path:path);case .image:ImageResourceEditor(context:context,path:path)}}label:{Text(path).font(.subheadline)}}}else{ProgressView()}}.searchable(text:$query).navigationTitle(kind == .paragraph ? "XHTML 文档":kind == .css ? "样式表":"图片资源").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}} }
    func matches(_ path:String)->Bool {let p=path.lowercased();switch kind{case .paragraph:return p.hasSuffix(".xhtml");case .css:return p.hasSuffix(".css");case .image:return p.hasSuffix(".png") || p.hasSuffix(".jpg") || p.hasSuffix(".jpeg")}}
}
struct ParagraphList:View {
    let context:EditContext;let book:Book;let path:String;@State private var paragraphs:[EditableParagraph]=[]
    var body:some View {List {Section{Text("仅编辑没有嵌套标签的段落及标题；含图片、脚注或链接的段落不会被整体覆盖。").font(.caption).foregroundStyle(.secondary)};ForEach(paragraphs){p in NavigationLink{ParagraphEditor(context:context,path:path,paragraph:p)}label:{Text(p.text).lineLimit(3)}}}.navigationTitle("可编辑段落").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue,p=path;if let values=await context.model.work({try ProfessionalEditor.paragraphs($0.book(d),path:p)}){paragraphs=values}} }
}
struct ParagraphEditor:View {
    let context:EditContext;let path:String;let paragraph:EditableParagraph;@State private var text="";@Environment(\.dismiss) private var dismiss
    var body:some View {TextEditor(text:$text).padding(8).navigationTitle("编辑段落").toolbar{Button("应用"){let v=text;Task{if await context.apply(.paragraph(path:path,index:paragraph.id,text:v)){dismiss()}}}.disabled(text.utf8.count>500_000)}.onAppear{text=paragraph.text} }
}
struct CSSResourceEditor:View {
    let context:EditContext;let book:Book;let path:String;@State private var css="";@State private var loaded=false;@Environment(\.dismiss) private var dismiss
    var body:some View {VStack(alignment:.leading){Text("只支持本地 CSS 安全子集。含 URL、@import、函数等的原样式不可直接应用；请保留原有资源依赖。").font(.caption).foregroundStyle(.secondary).padding();TextEditor(text:$css).font(.system(.body,design:.monospaced)).padding(8)}.navigationTitle("CSS 编辑").toolbar{Button("应用"){let v=css;Task{if await context.apply(.stylesheet(path:path,css:v)){dismiss()}}}.disabled(!loaded)}.task{let d=context.draft.wrappedValue,p=path;if let value=await context.model.work({try ProfessionalEditor.stylesheet($0.book(d),path:p)}){css=value;loaded=true}} }
}
struct ImageResourceEditor:View {
    let context:EditContext;let path:String;@State private var importing=false;@Environment(\.dismiss) private var dismiss
    var body:some View {List {Text(path);Text("替换相同媒体类型的原资源，保留文件路径与引用。最大 16 MiB。 ").font(.caption);Button("选择替换图片",systemImage:"photo"){importing=true}}.navigationTitle("图片替换").fileImporter(isPresented:$importing,allowedContentTypes:[.png,.jpeg]){result in Task{do{let url=try result.get();let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};let d=context.draft.wrappedValue,p=path;if let next=await context.model.work({store in let h=try FileHandle(forReadingFrom:url);defer{try? h.close()};var bytes=Data();while let part=try h.read(upToCount:65536),!part.isEmpty {guard bytes.count+part.count<=16*1024*1024 else{throw BookError.limit("image size")};bytes.append(part)};return try store.edit(d,operation:.image(path:p,data:bytes))}){context.draft.wrappedValue=next;context.dirty.wrappedValue=true;dismiss()}}catch{context.model.error=error.localizedDescription}}} }
}
private struct ReplacementCandidate:Sendable {let draft:ProjectDraft;let changed:Int;let before:Int;let after:Int}
struct ProfessionalSearch:View {
    let context:EditContext;@State private var query="";@State private var replacement="";@State private var regex=false;@State private var hits:[EditorHit]=[];@State private var candidate:ReplacementCandidate?
    var body:some View {List {Section("搜索（普通文字）"){TextField("搜索文字",text:$query);Button("查找"){let d=context.draft.wrappedValue,q=query;Task{if let found=await context.model.work({try ProfessionalEditor.search($0.book(d),query:q)}){hits=found}}}.disabled(query.isEmpty);Text("最多显示 500 条匹配。") .font(.caption)};Section("替换") {TextField("替换为（可留空）",text:$replacement);Toggle("受限正则替换",isOn:$regex);Button("生成替换预览"){preview()}.disabled(query.isEmpty);if let candidate {LabeledContent("变化文档",value:"\(candidate.changed)");LabeledContent("字符数",value:"\(candidate.before) → \(candidate.after)");Button("确认应用替换"){context.draft.wrappedValue=candidate.draft;context.dirty.wrappedValue=true;self.candidate=nil;hits=[]}.disabled(candidate.changed==0)}};if context.draft.wrappedValue.format=="epub"{Text("EPUB 只替换纯文本段落/标题；搜索可能命中不可编辑的复杂段落。") .font(.caption)};Section("搜索结果"){ForEach(hits){hit in VStack(alignment:.leading){Text(hit.title).font(.caption).foregroundStyle(.secondary);Text(hit.excerpt)}}}}.navigationTitle("全文搜索与替换").onChange(of:query){hits=[];candidate=nil}.onChange(of:replacement){candidate=nil}.onChange(of:regex){candidate=nil} }
    func preview(){let d=context.draft.wrappedValue,r=ReplaceRule(query,replacement,regex:regex);candidate=nil;Task{candidate=await context.model.work{store in let a=try store.book(d),next=try store.edit(d,operation:.replaceText(r)),b=try store.book(next);let n=zip(a.chapters,b.chapters).filter{$0.0.text != $0.1.text}.count;return ReplacementCandidate(draft:next,changed:n,before:a.chapters.reduce(0){$0+$1.text.count},after:b.chapters.reduce(0){$0+$1.text.count})}}}
}
struct StructureCheckView:View {
    let context:EditContext;@State private var report:StructureReport?
    var body:some View {List {Button("检查当前成品结构",systemImage:"checkmark.shield"){let d=context.draft.wrappedValue;Task{report=await context.model.work{store in let b=try store.book(d),output=try BookEngine.export(b,as:.epub,design:d.design);return try ProfessionalEditor.validate(BookEngine.parse(output,format:.epub))}}};if let report {Section("统计"){LabeledContent("文档",value:"\(report.documents)");LabeledContent("资源",value:"\(report.resources)");LabeledContent("链接",value:"\(report.links)");LabeledContent("错误",value:"\(report.errors.count)")};Section("错误"){if report.errors.isEmpty{Text("未发现已检查范围内的结构错误。")};ForEach(report.errors,id:\.self){Text($0).font(.caption)}};Section("警告"){ForEach(report.warnings,id:\.self){Text($0).font(.caption)}}}}.navigationTitle("结构校验") }
}

struct EPUBChapterStructureView:View {
    let context:EditContext;@State private var book:Book?
    var body:some View {List {
        Section {Text("仅支持通过结构检查的可重排 EPUB3。拆分会迁移脚注与目录链接；合并要求相邻章节目录、样式及锚点兼容。原文件不修改。 ").font(.caption).foregroundStyle(.secondary)}
        if let book {ForEach(book.chapters.indices,id:\.self){i in NavigationLink{EPUBChapterStructureDetail(context:context,chapter:i,title:book.chapters[i].title,canMerge:i+1<book.chapters.count)}label:{MenuRow(book.chapters[i].title,"doc.text","第 \(i+1) 个文档")}}}else{ProgressView()}
    }.navigationTitle("EPUB 章节重组").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}} }
}
struct EPUBChapterStructureDetail:View {
    let context:EditContext;let chapter:Int;let title:String;let canMerge:Bool
    @State private var blocks:Int?;@State private var split=1;@State private var name="新章节";@State private var confirm=false
    @Environment(\.dismiss) private var dismiss
    func move(_ j:Int){let i=chapter;Task{if await context.apply(.move(chapter:i,to:j)){dismiss()}}}
    var body:some View {Form {
        if let blocks {Section("拆分") {LabeledContent("正文顶层块",value:String(blocks));if blocks>1 {Stepper("在第 \(split) 块后拆分",value:$split,in:1...max(1,blocks-1));TextField("新章节目录标题",text:$name);Button("拆分章节"){let i=chapter,b=split,n=name;Task{if await context.apply(.epubSplit(chapter:i,block:b,title:n)){dismiss()}}}}};Section("顺序") {Button("上移一章"){move(chapter-1)}.disabled(chapter==0);Button("下移一章"){move(chapter+1)}.disabled(!canMerge);Button("合并下一章"){confirm=true}.disabled(!canMerge)}}else{Text("结构未通过检查，或正在检查。 ").foregroundStyle(.secondary)}
    }.navigationTitle(title).task{let d=context.draft.wrappedValue,i=chapter;blocks=await context.model.work{try EPUBStructure.blockCount($0.book(d),chapter:i)}}.confirmationDialog("合并相邻文档并迁移链接？",isPresented:$confirm){Button("确认合并"){let i=chapter;Task{if await context.apply(.epubMerge(chapter:i)){dismiss()}}}} }
}

struct ManagedImageList:View {
    let context:EditContext
    @State private var book:Book?
    @State private var query=""
    var body:some View {List {
        Section {NavigationLink{InsertImageView(context:context)}label:{MenuRow("插入图片","plus","添加资源并插入指定章节")};Text("只支持可安全迁移引用的 EPUB3。删除有引用或受保护的图片会被拒绝。").font(.caption).foregroundStyle(.secondary)}
        if let book {Section("现有图片") {ForEach(book.resourcePaths.filter{p in [".png",".jpg",".jpeg"].contains(where:{p.lowercased().hasSuffix($0)}) && (query.isEmpty || p.localizedCaseInsensitiveContains(query))},id:\.self){path in NavigationLink{ManagedImageDetail(context:context,path:path)}label:{Text(path).font(.subheadline)}}}}else{ProgressView()}
    }.navigationTitle("图片资源管理").searchable(text:$query).onAppear{let d=context.draft.wrappedValue;Task{book=await context.model.work{try $0.book(d)}}}}
}
struct ManagedImageDetail:View {
    let context:EditContext;let path:String
    @State private var name="";@State private var deleting=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {Form {
        Section("资源路径"){Text(path).textSelection(.enabled);NavigationLink("替换同格式图片"){ImageResourceEditor(context:context,path:path)}}
        Section("重命名"){TextField("新文件名（含扩展名）",text:$name).textInputAutocapitalization(.never).autocorrectionDisabled();Button("重命名并迁移引用"){let p=path,n=name;Task{if await context.apply(.renameImage(path:p,name:n)){dismiss()}}}.disabled(name.isEmpty || name==(path as NSString).lastPathComponent)}
        Section {Button("删除未引用图片",role:.destructive){deleting=true}}
    }.navigationTitle("图片详情").onAppear{if name.isEmpty{name=(path as NSString).lastPathComponent}}.confirmationDialog("删除此图片？有引用的图片将被保护。",isPresented:$deleting){Button("确认删除",role:.destructive){let p=path;Task{if await context.apply(.deleteImage(path:p)){dismiss()}}};Button("取消",role:.cancel){}}}
}
struct InsertImageView:View {
    let context:EditContext
    @State private var book:Book?;@State private var chapter=0;@State private var name="image.png";@State private var alt="";@State private var importing=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {Form {
        if let book {Section("插入位置"){Picker("章节",selection:$chapter){ForEach(book.chapters.indices,id:\.self){i in Text(book.chapters[i].title).tag(i)}};Text("图片将插入所选章节正文末尾。").font(.caption)}
            Section("图片资料"){TextField("文件名（含扩展名）",text:$name).textInputAutocapitalization(.never).autocorrectionDisabled();TextField("替代文字",text:$alt);Text("支持 PNG / JPEG，文件名需为英文字母、数字、点、横线或下划线，最大 16 MiB。").font(.caption);Button("选择图片并插入",systemImage:"photo"){importing=true}.disabled(name.isEmpty || book.chapters.isEmpty)}}else{ProgressView()}
    }.navigationTitle("插入图片").task{let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}}.fileImporter(isPresented:$importing,allowedContentTypes:[.png,.jpeg]){result in
        Task{do{let url=try result.get(),d=context.draft.wrappedValue,c=chapter,n=name,a=alt
            if let next=await context.model.work({store in let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};let h=try FileHandle(forReadingFrom:url);defer{try? h.close()};var bytes=Data();while let part=try h.read(upToCount:65536),!part.isEmpty{guard bytes.count+part.count<=16*1024*1024 else{throw BookError.limit("image size")};bytes.append(part)};return try store.edit(d,operation:.addImage(chapter:c,name:n,data:bytes,alt:a))}){context.draft.wrappedValue=next;context.dirty.wrappedValue=true;dismiss()}
        }catch{context.model.error=error.localizedDescription}}
    }}
}

struct ResourceManagementView:View {
    let context:EditContext
    var body:some View {List {
        NavigationLink{ManagedImageList(context:context)}label:{MenuRow("图片资源","photo","插入、替换、重命名与删除")}
        NavigationLink{ProfessionalResources(context:context,kind:.css)}label:{MenuRow("样式表","curlybraces","本地 CSS 编辑")}
        NavigationLink{ResourceInventoryView(context:context)}label:{MenuRow("全部资源","folder","查看文件路径及大小")}
    }.navigationTitle("资源管理")}
}
struct ResourceInventoryView:View {
    let context:EditContext
    @State private var book:Book?;@State private var query=""
    var body:some View {List {if let book{ForEach(book.resourcePaths.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)},id:\.self){path in VStack(alignment:.leading){Text(path).font(.subheadline).textSelection(.enabled);Text(ByteCountFormatter.string(fromByteCount:Int64(book.resourceSize(at:path) ?? 0),countStyle:.file)).font(.caption).foregroundStyle(.secondary)}}}else{ProgressView()}}.navigationTitle("全部资源").searchable(text:$query).task{let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}}}
}
