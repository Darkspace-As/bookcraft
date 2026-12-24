import SwiftUI
import UIKit
import ImageIO
import UniformTypeIdentifiers
import BookCore

@MainActor struct EditContext {
    let model:Workspace;let draft:Binding<ProjectDraft>;let dirty:Binding<Bool>
    let changeToken: Binding<UInt64>
    var generation: UInt64 { changeToken.wrappedValue }

    func accept(_ next: ProjectDraft, generation expected: UInt64) -> Bool {
        guard generation == expected else {
            model.error = "草稿已变化，请重新检查后再应用。"
            return false
        }
        draft.wrappedValue = next
        dirty.wrappedValue = true
        return true
    }

    func apply(_ op:EditorOperation) async -> Bool {
        let d=draft.wrappedValue
        guard let next=await model.work({store in let next=try store.edit(d,operation:op);try store.checkpoint(next);return next}) else {return false}
        draft.wrappedValue=next;dirty.wrappedValue=true;return true
    }
    func undo(_ redo:Bool) async {
        let d=draft.wrappedValue
        if let next=await model.work({store in let next=try store.undoEdit(d,redo:redo);try store.checkpoint(next);return next}) {draft.wrappedValue=next;dirty.wrappedValue=true}
    }
}
struct EditHistoryView:View {
    let context:EditContext
    @State private var clearing=false
    var body:some View{List{
        LabeledContent("已应用操作",value:"\(context.draft.wrappedValue.editorHistory?.cursor ?? 0) / \(context.draft.wrappedValue.editorHistory?.operations.count ?? 0)")
        Button("撤销",systemImage:"arrow.uturn.backward"){Task{await context.undo(false)}}.disabled((context.draft.wrappedValue.editorHistory?.cursor ?? 0)==0)
        Button("重做",systemImage:"arrow.uturn.forward"){Task{await context.undo(true)}}.disabled((context.draft.wrappedValue.editorHistory?.cursor ?? 0)>=(context.draft.wrappedValue.editorHistory?.operations.count ?? 0))
        if let history=context.draft.wrappedValue.editorHistory{Section("操作记录"){ForEach(history.operations.indices,id:\.self){i in LabeledContent(history.operations[i].label,value:i<history.cursor ? "已应用":"已撤销")}}}
        NavigationLink{ProjectVersionsView(context:context)}label:{MenuRow("项目版本","clock.badge.checkmark","命名保存点、恢复和管理")}
        Button("清除未应用历史",role:.destructive){clearing=true}.disabled((context.draft.wrappedValue.editorHistory?.cursor ?? 0) != 0 || context.draft.wrappedValue.editorHistory?.operations.isEmpty != false)
    }.bookPage("编辑历史").confirmationDialog("清除已撤销记录？",isPresented:$clearing){Button("清除",role:.destructive){context.draft.wrappedValue.editorHistory=nil;context.dirty.wrappedValue=true}}}
}
struct QualityCenter:View {
    let context:EditContext
    var body:some View{List{
        if context.draft.wrappedValue.format=="epub"{NavigationLink{GraphQualityView(context:context)}label:{PrimaryMenuRow("出版关系与质量报告","checkmark.shield","定位锚点、脚注、CSS、无障碍及重复资源",expanded:true)}}
        NavigationLink{StructureCheckView(context:context)}label:{MenuRow("基础结构检查","checkmark.shield","目录、锚点与正文结构")}
        NavigationLink{ResourceAuditView(model:context.model,draft:context.draft.wrappedValue)}label:{MenuRow("成品资源报告","doc.text.magnifyingglass","图片、字体及 CSS 依赖")}
    }.bookPage("质量检查")}
}
struct AddChapterView:View {
    let context:EditContext
    @State private var title="新章节"
    @State private var text=""
    @State private var selected:UUID?
    @State private var chapters:[Chapter]=[]
    @State private var index=0
    @Environment(\.dismiss) private var dismiss
    var body:some View{Form{
        Section("从其他项目复制纯文本"){Picker("来源书籍",selection:$selected){Text("不选择").tag(nil as UUID?);ForEach(context.model.projects.filter{$0.id != context.draft.wrappedValue.id}){d in Text(d.title).tag(Optional(d.id))}}
            if !chapters.isEmpty{Picker("来源章节",selection:$index){ForEach(chapters.indices,id:\.self){i in Text(chapters[i].title).tag(i)}};Button("复制章节文字"){title=chapters[index].title;text=chapters[index].text}}
        }
        Section("新章节"){TextField("标题",text:$title);TextEditor(text:$text).frame(minHeight:180)}
        Button("添加章节"){let t=title,v=text;Task{if await context.apply(.appendChapter(title:t,text:v)){dismiss()}}}.disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || text.utf8.count>500_000 || context.model.busy)
    }.bookPage("新增或导入章节").task(id:selected){chapters=[];index=0;if let id=selected,let d=context.model.projects.first(where:{$0.id==id}),let b=await context.model.work({store in try store.book(store.read(d.id))}){chapters=b.chapters}}}
}
struct ProfessionalChapters:View {
    let context:EditContext;@State private var book:Book?;@State private var identities:[ChapterIdentity]=[]
    var body:some View {List {if let book {ForEach(identities){row in
        let i=row.index
        if book.chapters.indices.contains(i){NavigationLink{ChapterOperations(context:context,chapter:book.chapters[i],index:i,canMerge:i+1<book.chapters.count && book.chapters[i].volume==book.chapters[i+1].volume,canMoveUp:i>0 && book.chapters[i].volume==book.chapters[i-1].volume)}label:{MenuRow(book.chapters[i].title,"doc.text",book.chapters[i].volume ?? "第 \(i+1) 个文档")}}
    }}else{ProgressView()}}.bookPage("章节编辑").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue
        if let result=await context.model.work({store in (try store.book(d),try store.chapterIdentities(d))}){book=result.0;identities=result.1}
    }}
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
    }.bookPage(chapter.title).onAppear{title=chapter.title}.confirmationDialog("合并相邻同卷章节？正文顺序不变。",isPresented:$merging,titleVisibility:.visible){Button("合并"){run(.merge(chapter:index))}} }
    func run(_ op:EditorOperation){Task{if await context.apply(op){dismiss()}}}
}
struct ChapterBlockEditor:View {
    let context:EditContext;let chapter:Chapter;let index:Int
    @State private var page=0;@State private var text="";@State private var initial="";@State private var loaded=false
    @Environment(\.dismiss) private var dismiss
    let lines:[String]
    init(context:EditContext,chapter:Chapter,index:Int){self.context=context;self.chapter=chapter;self.index=index;self.lines=chapter.text.components(separatedBy:"\n")}
    var pages:Int {max(1,(lines.count+99)/100)}
    var body:some View {VStack {HStack{Button("上一块"){page-=1;load()}.disabled(page==0 || text != initial);Spacer();Text("\(page+1) / \(pages)").font(.caption);Spacer();Button("下一块"){page+=1;load()}.disabled(page+1>=pages || text != initial)}.padding();if text != initial {Button("放弃本块未应用修改"){text=initial}};if text.utf8.count<=500_000 {TextEditor(text:$text).padding(8)}else{ContentUnavailableView("当前文本块过大",systemImage:"doc.text",description:Text("请先拆分原始长行或章节。"))}}.bookPage("分块正文").guardUnapplied(loaded && text != initial).toolbar{Button("应用本块"){let start=page*100,count=min(100,lines.count-start),value=text;Task{if await context.apply(.replaceLines(chapter:index,start:start,count:count,text:value)){dismiss()}}}.disabled(!loaded || text.utf8.count>500_000)}.onAppear{if !loaded {load();loaded=true}} }
    func load(){text=lines.dropFirst(page*100).prefix(100).joined(separator:"\n");initial=text}
}
struct EPUBMetadataEditor:View {
    let context:EditContext;@State private var title="";@State private var author="";@Environment(\.dismiss) private var dismiss
    var body:some View {Form{Section("书籍资料"){TextField("书名",text:$title);TextField("作者",text:$author)};Button("应用元数据"){let t=title,a=author;Task{if await context.apply(.metadata(title:t,author:a)){dismiss()}}}}.bookPage("EPUB 书籍资料").onAppear{title=context.draft.wrappedValue.title;author=context.draft.wrappedValue.author} }
}
enum ResourceEditKind {case paragraph,css,image}
struct ProfessionalResources:View {
    let context:EditContext;let kind:ResourceEditKind;@State private var book:Book?;@State private var query=""
    var body:some View {List {if let book {ForEach(book.resourcePaths.filter{matches($0) && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))},id:\.self){path in NavigationLink{switch kind {case .paragraph:ParagraphList(context:context,book:book,path:path);case .css:CSSResourceEditor(context:context,book:book,path:path);case .image:ImageResourceEditor(context:context,path:path)}}label:{Text(path).font(.subheadline)}}}else{ProgressView()}}.searchable(text:$query).bookPage(kind == .paragraph ? "XHTML 文档":kind == .css ? "样式表":"图片资源").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}} }
    func matches(_ path:String)->Bool {let p=path.lowercased();switch kind{case .paragraph:return p.hasSuffix(".xhtml");case .css:return p.hasSuffix(".css");case .image:return p.hasSuffix(".png") || p.hasSuffix(".jpg") || p.hasSuffix(".jpeg")}}
}
struct ParagraphList:View {
    let context:EditContext;let book:Book;let path:String;@State private var paragraphs:[EditableParagraph]=[]
    var body:some View {List {Section{Text("仅编辑没有嵌套标签的段落及标题；含图片、脚注或链接的段落不会被整体覆盖。").font(.caption).foregroundStyle(.secondary)};ForEach(paragraphs){p in NavigationLink{ParagraphEditor(context:context,path:path,paragraph:p)}label:{Text(p.text).lineLimit(3)}}}.bookPage("可编辑段落").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue,p=path;if let values=await context.model.work({try ProfessionalEditor.paragraphs($0.book(d),path:p)}){paragraphs=values}} }
}
struct ParagraphEditor:View {
    let context:EditContext;let path:String;let paragraph:EditableParagraph;@State private var text="";@Environment(\.dismiss) private var dismiss
    var body:some View {TextEditor(text:$text).padding(8).bookPage("编辑段落").guardUnapplied(text != paragraph.text).toolbar{Button("应用"){let v=text;Task{if await context.apply(.paragraph(path:path,index:paragraph.id,text:v)){dismiss()}}}.disabled(text.utf8.count>500_000)}.onAppear{text=paragraph.text} }
}
struct CSSResourceEditor:View {
    let context:EditContext;let book:Book;let path:String;@State private var css="";@State private var originalCSS="";@State private var loaded=false;@Environment(\.dismiss) private var dismiss
    var body:some View {VStack(alignment:.leading){TextEditor(text:$css).font(.system(.body,design:.monospaced)).padding(8)}.bookPage("CSS 编辑").guardUnapplied(loaded && css != originalCSS).toolbar{Button("应用"){let v=css;Task{if await context.apply(.stylesheet(path:path,css:v)){dismiss()}}}.disabled(!loaded)}.task{let d=context.draft.wrappedValue,p=path;if let value=await context.model.work({try ProfessionalEditor.stylesheet($0.book(d),path:p)}){css=value;originalCSS=value;loaded=true}} }
}
struct ImageResourceEditor:View {
    let context:EditContext;let path:String;@State private var importing=false;@Environment(\.dismiss) private var dismiss
    var body:some View {List {Text((path as NSString).lastPathComponent);Button("选择替换图片",systemImage:"photo"){importing=true}}.bookPage("图片替换").fileImporter(isPresented:$importing,allowedContentTypes:[.png,.jpeg]){result in Task{do{let url=try result.get();let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};let d=context.draft.wrappedValue,p=path;if let next=await context.model.work({store in let h=try FileHandle(forReadingFrom:url);defer{try? h.close()};var bytes=Data();while let part=try h.read(upToCount:65536),!part.isEmpty {guard bytes.count+part.count<=16*1024*1024 else{throw BookError.limit("image size")};bytes.append(part)};return try store.edit(d,operation:.image(path:p,data:bytes))}){context.draft.wrappedValue=next;context.dirty.wrappedValue=true;dismiss()}}catch{context.model.log("技术详情："+String(describing:error));context.model.error=UserFacingError.message(error)}}} }
}
struct ProfessionalSearch: View {
    let context: EditContext
    @State private var query = ""
    @State private var replacement = ""
    @State private var regex = false
    @State private var hits: [EditorHit] = []
    @State private var candidate: ProfessionalReplacementPreview?
    @State private var resultGeneration: UInt64?
    @State private var searched = false

    var body: some View {
        List {
            Section("搜索（普通文字）") {
                TextField("搜索文字", text: $query)
                    .submitLabel(.search)
                    .onSubmit { if !query.isEmpty { Task { await search() } } }
                Button("查找") { Task { await search() } }.disabled(query.isEmpty)
                Text("最多显示 500 条匹配。").font(.caption)
            }
            Section("替换") {
                TextField("替换为（可留空）", text: $replacement)
                DisclosureGroup("高级匹配") { Toggle("使用匹配规则（正则表达式）", isOn: $regex) }
                Text("全文替换可能修改评论和注释。要保留这些文字，请使用智能精修。")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("生成替换预览") { Task { await preview() } }.disabled(query.isEmpty)
                if let candidate, resultGeneration == context.generation {
                    LabeledContent("变化文档", value: "\(candidate.changes.changedUnits)")
                    LabeledContent("字符数", value: "\(candidate.before) → \(candidate.after)")
                    if candidate.changes.canApply {
                        NavigationLink { RefinementComparisonView(preview: candidate.changes) }
                            label: { MenuRow("修改前后", "rectangle.split.2x1") }
                        Button("确认应用替换") { Task { await apply() } }
                    } else {
                        Text("没有可应用的文字变化。")
                    }
                }
            }
            if context.draft.wrappedValue.format == "epub" {
                Text("EPUB 只替换纯文本段落和标题，搜索也可能找到无法直接编辑的段落。").font(.caption)
            }
            if searched, resultGeneration == context.generation {
                Section("搜索结果") {
                    if hits.isEmpty { Text("未找到匹配文字。") }
                    ForEach(hits) { hit in
                        NavigationLink { SearchChapterView(context: context, chapter: hit.chapter, title: hit.title) }
                            label: {
                                VStack(alignment: .leading) {
                                    Text(hit.title).font(.caption).foregroundStyle(.secondary)
                                    Text(hit.excerpt)
                                }
                            }
                    }
                }
            }
        }
        .bookPage("全文搜索与替换")
        .disabled(context.model.busy)
        .onChange(of: query) { invalidate() }
        .onChange(of: replacement) { candidate = nil }
        .onChange(of: regex) { candidate = nil }
        .onChange(of: context.generation) { invalidate() }
        .onAppear { if resultGeneration != context.generation { invalidate() } }
    }

    private func invalidate() {
        hits = []
        searched = false
        candidate = nil
        resultGeneration = nil
    }

    private func search() async {
        let draft = context.draft.wrappedValue, value = query, token = context.generation
        guard let found = await context.model.work({ try ProfessionalEditor.search($0.book(draft), query: value) }),
              !Task.isCancelled, query == value, context.generation == token else { return }
        hits = found
        searched = true
        resultGeneration = token
    }

    private func preview() async {
        let draft = context.draft.wrappedValue, token = context.generation
        let rule = ReplaceRule(query, replacement, regex: regex)
        candidate = nil
        let result = await context.model.work { try $0.previewReplacement(draft, rule: rule) }
        guard !Task.isCancelled, query == rule.pattern, replacement == rule.replacement,
              regex == rule.regex, context.generation == token else { return }
        candidate = result
        resultGeneration = token
    }

    private func apply() async {
        guard let candidate, let token = resultGeneration, token == context.generation else { return }
        let draft = context.draft.wrappedValue
        if let next = await context.model.work({ try $0.applyRefinement(candidate.changes, to: draft) }) {
            _ = context.accept(next, generation: token)
        }
        invalidate()
    }
}
struct StructureCheckView:View {
    let context:EditContext;@State private var report:StructureReport?
    var body:some View {List {Button("检查当前成品结构",systemImage:"checkmark.shield"){let d=context.draft.wrappedValue;Task{report=await context.model.work{store in let b=try store.book(d),output=try BookEngine.export(b,as:.epub,design:d.effectiveDesign);return try ProfessionalEditor.validate(BookEngine.parse(output,format:.epub))}}};if let report {Section("统计"){LabeledContent("文档",value:"\(report.documents)");LabeledContent("资源",value:"\(report.resources)");LabeledContent("链接",value:"\(report.links)");LabeledContent("错误",value:"\(report.errors.count)")};Section("错误"){if report.errors.isEmpty{Text("未发现已检查范围内的结构错误。")};ForEach(report.errors,id:\.self){Text($0).font(.caption)}};Section("警告"){ForEach(report.warnings,id:\.self){Text($0).font(.caption)}}}}.bookPage("结构校验") }
}

struct EPUBChapterStructureView:View {
    let context:EditContext;@State private var book:Book?;@State private var identities:[ChapterIdentity]=[];@State private var query=""
    var body:some View {List {
        if let book {
            ForEach(identities.filter{row in book.chapters.indices.contains(row.index) && (query.isEmpty || book.chapters[row.index].title.localizedCaseInsensitiveContains(query))}){row in
                let i=row.index
                NavigationLink{EPUBChapterStructureDetail(context:context,chapter:i,title:book.chapters[i].title,canMerge:i+1<book.chapters.count)}label:{MenuRow(book.chapters[i].title,"doc.text","第 \(i+1) 章")}
            }
            if identities.isEmpty{Text("没有可编辑章节").foregroundStyle(.secondary)}
        }else{ProgressView("读取章节")}
    }.bookPage("章节管理").searchable(text:$query,prompt:"搜索章节名称").task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue
        if let result=await context.model.work({store in (try store.book(d),try store.chapterIdentities(d))}){book=result.0;identities=result.1}
    }}
}
struct EPUBChapterStructureDetail:View {
    let context:EditContext;let chapter:Int;let title:String;let canMerge:Bool
    @State private var book:Book?
    @State private var choices:[EPUBStructure.SplitChoice]=[];@State private var split=1;@State private var name="新章节";@State private var confirm=false
    @State private var loaded=false;@State private var newTitle="";@State private var splitQuery=""
    @Environment(\.dismiss) private var dismiss
    func move(_ j:Int){let i=chapter;Task{if await context.apply(.move(chapter:i,to:j)){dismiss()}}}
    var body:some View {Form {
        if let book,book.chapters.indices.contains(chapter),book.documentPaths.indices.contains(chapter){
            Section("正文"){
                NavigationLink{ScrollView{Text(book.chapters[chapter].text).frame(maxWidth:.infinity,alignment:.leading).padding().textSelection(.enabled)}.bookPage(title)}label:{MenuRow("阅读本章","book","查看当前正文")}
                NavigationLink{ParagraphList(context:context,book:book,path:book.documentPaths[chapter])}label:{MenuRow("编辑本章文字","pencil","选择段落并修改")}
            }
        }
        Section("章节名称"){TextField("章节名称",text:$newTitle);Button("保存名称"){let t=newTitle,i=chapter;Task{if await context.apply(.rename(chapter:i,title:t)){dismiss()}}}.disabled(newTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || newTitle==title || context.model.busy)}
        Section("拆分章节"){
            if !choices.isEmpty{
                NavigationLink{List{
                    ForEach(choices.filter{splitQuery.isEmpty || ($0.before+" "+$0.after).localizedCaseInsensitiveContains(splitQuery)}){choice in
                        Button{split=choice.id}label:{VStack(alignment:.leading,spacing:6){HStack{Text("从这里开始新章节").font(.caption);Spacer();if split==choice.id{Image(systemName:"checkmark.circle.fill")}};Text(choice.before).font(.caption).foregroundStyle(.secondary);Divider();Text(choice.after).foregroundStyle(.primary)}}
                    }
                }.bookPage("选择拆分位置").searchable(text:$splitQuery,prompt:"搜索正文")}label:{MenuRow("选择拆分位置","scissors")}
                if let choice=choices.first(where:{$0.id==split}){LabeledContent("新章节开头",value:choice.after)}
                TextField("新章节名称",text:$name)
                Button("确认拆分"){let i=chapter,b=split,n=name;Task{if await context.apply(.epubSplit(chapter:i,block:b,title:n)){dismiss()}}}.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || context.model.busy)
            }else{Text(loaded ? "本章暂不能安全拆分。":"正在读取可拆分位置…").font(.caption).foregroundStyle(.secondary)}
        }
        Section("调整顺序"){Button("上移一章"){move(chapter-1)}.disabled(chapter==0 || context.model.busy);Button("下移一章"){move(chapter+1)}.disabled(!canMerge || context.model.busy);Button("合并下一章"){confirm=true}.disabled(!canMerge || context.model.busy)}
    }.bookPage(title).task(id:context.draft.wrappedValue.editorHistory?.cursor){newTitle=title;let d=context.draft.wrappedValue,i=chapter
        if let result=await context.model.work({store in let b=try store.book(d);return (b,(try? EPUBStructure.splitChoices(b,chapter:i)) ?? [])}){book=result.0;choices=result.1;loaded=true}
    }.confirmationDialog("将下一章正文接到本章末尾？",isPresented:$confirm){Button("确认合并"){let i=chapter;Task{if await context.apply(.epubMerge(chapter:i)){dismiss()}}};Button("取消",role:.cancel){}}}
}

struct ManagedImageList:View {
    let context:EditContext
    @State private var book:Book?
    @State private var query=""
    var body:some View {List {
        Section {NavigationLink{InsertImageView(context:context)}label:{MenuRow("插入图片","plus","添加资源并插入指定章节")}}
        if let book {Section("现有图片") {ForEach(book.resourcePaths.filter{p in ResourceCategory.classify(p) == .image && (query.isEmpty || p.localizedCaseInsensitiveContains(query))},id:\.self){path in NavigationLink{ManagedImageDetail(context:context,path:path)}label:{ImageResourceRow(book:book,path:path)}}}}else{ProgressView()}
    }.bookPage("图片资源管理").searchable(text:$query).onAppear{let d=context.draft.wrappedValue;Task{book=await context.model.work{try $0.book(d)}}}}
}
private struct ImageResourceRow:View{
    let book:Book,path:String
    @State private var thumbnail:Data?
    var body:some View{HStack(spacing:12){
        Group{if let thumbnail,let image=UIImage(data:thumbnail){Image(uiImage:image).resizable().scaledToFit()}else{Image(systemName:"photo").foregroundStyle(.secondary)}}.frame(width:56,height:56).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
        VStack(alignment:.leading,spacing:4){Text((path as NSString).lastPathComponent).lineLimit(2);Text(ByteCountFormatter.string(fromByteCount:Int64(book.resourceSize(at:path) ?? 0),countStyle:.file)).font(.caption).foregroundStyle(.secondary)}
    }.task(id:path){let b=book,p=path;thumbnail=await Task.detached{b.resourceData(at:p).flatMap{ResourceThumbnail.make($0)}}.value}}
}
struct ManagedImageDetail:View {
    let context:EditContext;let path:String
    @State private var name="";@State private var deleting=false
    @State private var preview:Data?
    @Environment(\.dismiss) private var dismiss
    var body:some View {Form {
        Section("预览"){if let preview,let image=UIImage(data:preview){Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:280).accessibilityLabel("图片预览")}else{Text("无可显示缩略图").foregroundStyle(.secondary)}}
        Section("图片文件"){Text((path as NSString).lastPathComponent);if [".png",".jpg",".jpeg"].contains(where:{path.lowercased().hasSuffix($0)}){NavigationLink("替换同格式图片"){ImageResourceEditor(context:context,path:path)}}}
        Section("重命名"){TextField("新文件名（含扩展名）",text:$name).textInputAutocapitalization(.never).autocorrectionDisabled();Button("重命名并迁移引用"){let p=path,n=name;Task{if await context.apply(.renameImage(path:p,name:n)){dismiss()}}}.disabled(name.isEmpty || name==(path as NSString).lastPathComponent)}
        Section {Button("删除未引用图片",role:.destructive){deleting=true}}
    }.bookPage("图片详情").task{let d=context.draft.wrappedValue,p=path;preview=await context.model.work{store in guard let data=try store.book(d).resourceData(at:p) else{return Data()};return ResourceThumbnail.make(data) ?? Data()}}.onAppear{if name.isEmpty{name=(path as NSString).lastPathComponent}}.confirmationDialog("删除此图片？有引用的图片将被保护。",isPresented:$deleting){Button("确认删除",role:.destructive){let p=path;Task{if await context.apply(.deleteImage(path:p)){dismiss()}}};Button("取消",role:.cancel){}}}
}
struct InsertImageView:View {
    let context:EditContext
    @State private var book:Book?;@State private var chapter=0;@State private var name="image.png";@State private var alt="";@State private var importing=false
    @Environment(\.dismiss) private var dismiss
    var body:some View {Form {
        if let book {Section("插入位置"){Picker("章节",selection:$chapter){ForEach(book.chapters.indices,id:\.self){i in Text(book.chapters[i].title).tag(i)}}}
            Section("图片资料"){TextField("文件名（含扩展名）",text:$name).textInputAutocapitalization(.never).autocorrectionDisabled();TextField("替代文字",text:$alt);Button("选择图片并插入",systemImage:"photo"){importing=true}.disabled(name.isEmpty || book.chapters.isEmpty)}}else{ProgressView()}
    }.bookPage("插入图片").task{let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}}.fileImporter(isPresented:$importing,allowedContentTypes:[.png,.jpeg]){result in
        Task{do{let url=try result.get(),d=context.draft.wrappedValue,c=chapter,n=name,a=alt
            if let next=await context.model.work({store in let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};let h=try FileHandle(forReadingFrom:url);defer{try? h.close()};var bytes=Data();while let part=try h.read(upToCount:65536),!part.isEmpty{guard bytes.count+part.count<=16*1024*1024 else{throw BookError.limit("image size")};bytes.append(part)};return try store.edit(d,operation:.addImage(chapter:c,name:n,data:bytes,alt:a))}){context.draft.wrappedValue=next;context.dirty.wrappedValue=true;dismiss()}
        }catch{context.model.log("技术详情："+String(describing:error));context.model.error=UserFacingError.message(error)}}
    }}
}

private enum ResourceCategory:String,CaseIterable {
    case document="正文与目录",image="图片",css="样式表",font="字体",metadata="书籍结构",other="其他资源"
    static func classify(_ path:String)->Self{
        let ext=(path as NSString).pathExtension.lowercased()
        if ["html","htm","xhtml","ncx"].contains(ext){return .document}
        if ["png","jpg","jpeg","gif","svg","webp","bmp","tiff"].contains(ext){return .image}
        if ext=="css"{return .css}
        if ["ttf","otf","woff","woff2","ttc"].contains(ext){return .font}
        if ["opf","xml"].contains(ext) || path=="mimetype"{return .metadata}
        return .other
    }
}
private enum ResourceThumbnail {
    static func make(_ bytes:Data)->Data?{
        guard bytes.count<=16*1024*1024,let src=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),let p=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],let w=p[kCGImagePropertyPixelWidth] as? NSNumber,let h=p[kCGImagePropertyPixelHeight] as? NSNumber,w.doubleValue>0,h.doubleValue>0,w.doubleValue*h.doubleValue<=80_000_000 else{return nil}
        let opts:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:900,kCGImageSourceShouldCacheImmediately:true]
        guard let cg=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary) else{return nil}
        let result=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(result as CFMutableData,UTType.png.identifier as CFString,1,nil) else{return nil}
        CGImageDestinationAddImage(dest,cg,nil);guard CGImageDestinationFinalize(dest),result.length<=8*1024*1024 else{return nil};return result as Data
    }
}
struct ResourceManagementView:View {
    let context:EditContext
    var body:some View{List{
        NavigationLink{ManagedImageList(context:context)}label:{PrimaryMenuRow("图片资源","photo","查看、插入、替换与管理")}
        NavigationLink{List{
            NavigationLink{ProfessionalResources(context:context,kind:.css)}label:{MenuRow("源样式编辑","curlybraces")}
            NavigationLink{ResourceInventoryView(context:context,otherOnly:true)}label:{MenuRow("字体与其他文件","doc")}
            NavigationLink{ResourceInventoryView(context:context)}label:{MenuRow("全部内部文件","folder")}
        }.bookPage("高级资源工具")}label:{MenuRow("高级资源工具","ellipsis.circle","仅用于特殊制作需求")}
    }.bookPage("资源管理")}
}
struct ResourceInventoryView:View {
    let context:EditContext;var otherOnly=false
    @State private var book:Book?;@State private var query=""
    var body:some View{List{if let book{
        ForEach(ResourceCategory.allCases.filter{!otherOnly || [.font,.metadata,.other].contains($0)},id:\.self){kind in
            let paths=book.resourcePaths.filter{ResourceCategory.classify($0)==kind && (query.isEmpty || $0.localizedCaseInsensitiveContains(query))}
            if !paths.isEmpty{Section(kind.rawValue){ForEach(paths,id:\.self){path in
                NavigationLink{destination(book:book,path:path,kind:kind)}label:{VStack(alignment:.leading,spacing:3){Text((path as NSString).lastPathComponent).font(.subheadline.weight(.medium));Text(path).font(.caption2).foregroundStyle(.secondary);Text(ByteCountFormatter.string(fromByteCount:Int64(book.resourceSize(at:path) ?? 0),countStyle:.file)).font(.caption).foregroundStyle(.secondary)}}
            }}}
        }
    }else{ProgressView()}}.bookPage(otherOnly ? "其他资源":"全部资源").searchable(text:$query).task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}}}
    @ViewBuilder private func destination(book:Book,path:String,kind:ResourceCategory)->some View{
        switch kind{
        case .image:ManagedImageDetail(context:context,path:path)
        case .css:CSSResourceEditor(context:context,book:book,path:path)
        case .document:
            if path.lowercased().hasSuffix(".xhtml"){ParagraphList(context:context,book:book,path:path)}else{RawResourceView(book:book,path:path)}
        default:RawResourceView(book:book,path:path)
        }
    }
}
struct RawResourceView:View {
    let book:Book,path:String
    var body:some View{List{
        LabeledContent("路径",value:path)
        LabeledContent("大小",value:ByteCountFormatter.string(fromByteCount:Int64(book.resourceSize(at:path) ?? 0),countStyle:.file))
        if let data=book.resourceData(at:path),data.count<=256*1024,let text=String(data:data,encoding:.utf8),!text.contains("\0"){Section("内容"){Text(text).font(.system(.caption,design:.monospaced)).textSelection(.enabled)}}
        else{Text("二进制资源或较大文件，仅查看资料。").foregroundStyle(.secondary)}
    }.bookPage("资源详情")}
}

struct ProjectVersionsView:View{
    let context:EditContext
    @State private var versions:[ProjectVersion]=[]
    @State private var name=""
    @State private var restoring:ProjectVersion?
    @State private var removing:ProjectVersion?
    @State private var storage:ProjectStorageReport?
    @State private var compacting=false
    var body:some View{List{
        Section("保存已提交版本"){
            TextField("版本名称",text:$name)
            Button("创建版本",systemImage:"plus.circle"){let id=context.draft.wrappedValue.id,n=name;Task{if await context.model.work({try $0.createVersion(id,name:n)}) != nil{name="";await refresh()}}}
                .disabled(context.dirty.wrappedValue || context.model.busy || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            if context.dirty.wrappedValue{Text("先保存当前项目，再创建或恢复版本。").font(.caption).foregroundStyle(.secondary)}
        }
        Section("资源存储"){
            if let storage{LabeledContent("去重资源数",value:String(storage.blobCount));LabeledContent("资源占用",value:ByteCountFormatter.string(fromByteCount:Int64(storage.storedBytes),countStyle:.file))}
            Button("清理未引用资源",systemImage:"externaldrive.badge.minus"){compacting=true}.disabled(context.dirty.wrappedValue || context.model.busy)
        }
        Section("已保存版本"){ForEach(versions){v in
            NavigationLink{VersionComparisonView(context:context,version:v)}label:{MenuRow(v.name,"clock",v.created.formatted(date:.abbreviated,time:.shortened))}
                .swipeActions{Button("删除",role:.destructive){removing=v};Button("恢复"){restoring=v}.tint(.blue).disabled(context.dirty.wrappedValue || context.model.busy)}
        }}
    }.bookPage("项目版本").task{await refresh()}
    .confirmationDialog("清理未引用的项目资源？",isPresented:$compacting,titleVisibility:.visible){Button("确认清理",role:.destructive){let id=context.draft.wrappedValue.id;Task{if let result=await context.model.work({try $0.projectStorage(id,compact:true)}){storage=result}}};Button("取消",role:.cancel){}}message:{Text("仅删除不被已保存项目、恢复草稿或命名版本引用的内部资源，不修改原书。")}
    .confirmationDialog("恢复此版本？",isPresented:Binding(get:{restoring != nil},set:{if !$0{restoring=nil}}),titleVisibility:.visible){
        Button("恢复",role:.destructive){if let v=restoring{let d=context.draft.wrappedValue;Task{if !context.dirty.wrappedValue,let restored=await context.model.work({try $0.restoreVersion(d.id,version:v.id,expectedModified:d.modified)}){context.draft.wrappedValue=restored;context.dirty.wrappedValue=false;context.model.upsert(restored);await refresh()}}};restoring=nil}
        Button("取消",role:.cancel){restoring=nil}
    }message:{Text("当前已保存配置将被替换，原书和其他命名版本保留。建议先创建当前版本。")}
    .confirmationDialog("删除此命名版本？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}})){
        Button("删除",role:.destructive){if let v=removing{let id=context.draft.wrappedValue.id;Task{if await context.model.work({try $0.deleteVersion(id,version:v.id);return true})==true{await refresh()}}};removing=nil}
        Button("取消",role:.cancel){removing=nil}
    }}
    func refresh()async{let id=context.draft.wrappedValue.id;if let result=await context.model.work({store in (try store.versions(id),try store.projectStorage(id))}){versions=result.0;storage=result.1}}
}


struct VersionComparisonView:View{
    let context:EditContext,version:ProjectVersion
    @State private var rows:[ProjectVersionDifference]?
    var body:some View{List{
        Section("比较已保存项目"){LabeledContent("历史版本",value:version.name);LabeledContent("创建时间",value:version.created.formatted(date:.abbreviated,time:.shortened))}
        if let rows{
            if rows.isEmpty{ContentUnavailableView("没有配置差异",systemImage:"checkmark.circle")}
            else{Section("变更范围"){ForEach(rows){row in VStack(alignment:.leading,spacing:5){Text(row.id).font(.headline);LabeledContent("当前",value:row.current);LabeledContent("历史",value:row.saved)}.font(.subheadline)}}}
        }else{ProgressView("比较版本")}
    }.bookPage("版本对比").task{
        let id=context.draft.wrappedValue.id,v=version.id
        rows=await context.model.work{try $0.compareVersion(id,version:v)}
    }}
}
struct GraphQualityView:View{
    let context:EditContext
    @State private var graph:PublicationGraph?
    @State private var indexed:IndexedPublication?
    @State private var book:Book?
    @State private var failed=false
    @State private var query=""
    var body:some View{List{
        Section{
            Button("检查当前书籍",systemImage:"checkmark.shield"){Task{await inspect()}}.disabled(context.model.busy)
            if failed{Text("未能完成检查，请重试。").foregroundStyle(.secondary)}
            if let graph{
                LabeledContent("错误",value:String(graph.errorCount))
                LabeledContent("警告",value:String(graph.warningCount))
                LabeledContent("锚点 / 关系",value:"\(graph.anchorCount) / \(graph.edges.count)")
                LabeledContent("重复资源组",value:String(graph.duplicates.count))
                LabeledContent("检查覆盖",value:graph.coverageLimited ? "存在未分析规则":"已检查支持的规则")
            }
        }
        if let graph{
            ForEach(DiagnosticSeverity.allCases,id:\.self){severity in
                let items=graph.diagnostics.filter{$0.severity==severity && (query.isEmpty || ($0.message+" "+$0.path+" "+$0.code.rawValue).localizedCaseInsensitiveContains(query))}
                if !items.isEmpty{Section(severity == .error ? "错误":severity == .warning ? "警告":"优化建议"){
                    ForEach(items){item in NavigationLink{detail(item)}label:{MenuRow(item.message,severity == .error ? "exclamationmark.triangle":"info.circle",(item.path as NSString).lastPathComponent)}}
                }}
            }
            if !graph.duplicates.isEmpty{Section("字节完全相同的资源"){
                ForEach(graph.duplicates){group in NavigationLink{List{
                    LabeledContent("重复占用",value:ByteCountFormatter.string(fromByteCount:Int64(group.repeatedBytes),countStyle:.file))
                    ForEach(group.paths,id:\.self){Text($0).textSelection(.enabled)}
                    Text("仅报告候选，不自动修改引用或删除资源。").font(.caption)
                }.bookPage("重复资源组")}label:{MenuRow("\(group.paths.count) 个相同资源","doc.on.doc",ByteCountFormatter.string(fromByteCount:Int64(group.repeatedBytes),countStyle:.file))}}
            }}
        }
    }.bookPage("出版质量报告").searchable(text:$query,prompt:"编号、问题或文件路径")}
    func inspect()async{
        graph=nil;indexed=nil;book=nil;failed=false
        let d=context.draft.wrappedValue
        if let result=await context.model.work({store -> (PublicationGraph,IndexedPublication?,Book?) in
            if let publication=try store.indexedPublication(d){return(try PublicationGraph.inspect(publication),publication,nil)}
            let book=try store.book(d);return(try PublicationGraph.inspect(book),nil,book)
        }){graph=result.0;indexed=result.1;book=result.2}else{failed=true}
    }
    func detail(_ item:PublicationDiagnostic)->some View{List{
        Section("问题"){Text(item.message);DisclosureGroup("技术详情"){LabeledContent("编号",value:item.code.rawValue)};Text(item.suggestion).foregroundStyle(.secondary)}
        Section("定位"){Text(item.path).textSelection(.enabled);if let anchor=item.anchor{LabeledContent("锚点",value:anchor)};if let target=item.targetPath{LabeledContent("目标文件",value:target)};if let fragment=item.targetFragment{LabeledContent("目标锚点",value:fragment)}
            if let indexed,let index=indexed.documentPaths.firstIndex(of:item.path){NavigationLink("打开来源文档"){OutputPreview(publication:indexed,draft:context.draft.wrappedValue,initialPage:index,initialAnchor:item.anchor)}}
            else if let book,book.resourceSize(at:item.path) != nil{NavigationLink("查看来源资源"){RawResourceView(book:book,path:item.path)}}
        }
        Section{Text("修改后请重新检查，并在阅读器中查看成品。").font(.caption).foregroundStyle(.secondary)}
    }.bookPage("诊断详情")}
}

private struct SearchChapterView:View{
    let context:EditContext,chapter:Int,title:String
    @State private var book:Book?
    var body:some View{List{
        if let book,book.chapters.indices.contains(chapter){
            if book.format == .epub,book.documentPaths.indices.contains(chapter){
                NavigationLink{ParagraphList(context:context,book:book,path:book.documentPaths[chapter])}label:{MenuRow("编辑本章文字","pencil")}
            }else if book.format == .txt{
                NavigationLink{ChapterBlockEditor(context:context,chapter:book.chapters[chapter],index:chapter)}label:{MenuRow("编辑本章正文","pencil")}
            }
            Section("章节正文"){Text(book.chapters[chapter].text).textSelection(.enabled)}
        }else{ProgressView("读取正文")}
    }.bookPage(title).task(id:context.draft.wrappedValue.editorHistory?.cursor){let d=context.draft.wrappedValue;book=await context.model.work{try $0.book(d)}}}
}

// MARK: - Smart refinement

struct SmartRefinementView: View {
    let context: EditContext
    @State private var report: RefinementReport?
    @State private var preview: RefinementPreview?
    @State private var selected: Set<RefinementPreset> = []
    @State private var find = ""
    @State private var replacement = ""
    @State private var initialized = false
    @State private var confirming = false
    @State private var applied = false

    private var model: Workspace { context.model }
    private var format: BookFormat { BookFormat(rawValue: context.draft.wrappedValue.format) ?? .txt }
    private var hasRules: Bool { !selected.isEmpty || (!find.isEmpty && find != replacement) }

    var body: some View {
        List {
            Section("书籍检查") {
                if let report {
                    if report.findings.isEmpty {
                        Label("未发现本工具覆盖的问题", systemImage: "checkmark.circle").foregroundStyle(.secondary)
                    }
                    ForEach(report.findings) { finding in
                        NavigationLink {
                            RefinementFindingView(finding: finding)
                        } label: {
                            HStack {
                                Text(finding.issue.title)
                                Spacer()
                                Text("\(finding.count) 处").foregroundStyle(.secondary)
                            }
                        }
                    }
                    if report.isEPUB {
                        Text("仅检查可安全编辑的纯文本段落；嵌套格式、图片和链接另见质量检查。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else if model.busy {
                    ProgressView("正在检查")
                }
                Button("重新检查", systemImage: "arrow.clockwise") { Task { await scan() } }
                    .disabled(model.busy)
            }

            Section("自动修复") {
                NavigationLink {
                    NoticeReviewView(context: context, didApply: {
                        applied = true; preview = nil; Task { await scan() }
                    })
                } label: {
                    PrimaryMenuRow("逐处审核网页残留", "list.bullet.clipboard", "只处理选中的位置", expanded: true)
                }
                if let report {
                    let suggested = RefinementScene.recommended(report)
                    Button("推荐 · " + suggested.recipe.name) {
                        selected = Set(suggested.recipe.presets)
                        find = ""; replacement = ""; preview = nil
                        Task { await prepare() }
                    }
                    Text(suggested.purpose).font(.footnote).foregroundStyle(.secondary)
                }
                NavigationLink {
                    RefinementRecipesView(format: format,
                        presets: RefinementPreset.allCases.filter { selected.contains($0) },
                        literal: find.isEmpty || find == replacement ? nil : ReplaceRule(find, replacement)) { recipe in
                            selected = Set(recipe.presets)
                            find = recipe.literal?.pattern ?? ""
                            replacement = recipe.literal?.replacement ?? ""
                            preview = nil
                        }
                } label: { MenuRow("精修方案", "square.stack", "保存和复用常用规则") }
                NavigationLink {
                    List {
                        Section("清洗规则") {
                            ForEach(RefinementPreset.allCases.filter { $0.supports(format) }, id: \.self) { preset in
                                Toggle(preset.title, isOn: Binding(
                                    get: { selected.contains(preset) },
                                    set: { value in
                                        if value {
                                            if preset == .simplify { selected.remove(.traditionalize) }
                                            if preset == .traditionalize { selected.remove(.simplify) }
                                            selected.insert(preset)
                                        } else { selected.remove(preset) }
                                        preview = nil
                                    }
                                ))
                            }
                            NavigationLink {
                                Form {
                                    Section("查找原文") { TextField("要替换的完整文字", text: $find, axis: .vertical) }
                                    Section("替换为") { TextField("留空表示删除匹配文字", text: $replacement, axis: .vertical) }
                                    Section { Button("清除规则", role: .destructive) { find = ""; replacement = "" } }
                                }.bookPage("自定义替换").disabled(model.busy)
                            } label: {
                                MenuRow("自定义文字替换", "text.magnifyingglass", find.isEmpty ? "未设置" : "已设置")
                            }
                        }
                        Section {
                            Text("精修会跳过明确标记的评论和注释。未标记的内容请在预览中核对。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }.bookPage("自动修复规则")
                } label: {
                    MenuRow("自动修复规则", "slider.horizontal.3", "\(selected.count + (find.isEmpty || find == replacement ? 0 : 1)) 项")
                }
                if !selected.isEmpty {
                    Text(RefinementPreset.allCases.filter { selected.contains($0) }.map(\.title).joined(separator:"、"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Button("生成精修预览", systemImage: "eye") { Task { await prepare() } }
                    .disabled(!hasRules || model.busy)
            }.disabled(model.busy)

            if let preview {
                Section("预览结果") {
                    ForEach(preview.rules) { rule in
                        LabeledContent(rule.title, value: "\(rule.matches) 次匹配")
                    }
                    LabeledContent(preview.isEPUB ? "变化的可编辑段落" : "变化的章节", value: "\(preview.changedUnits)")
                    if !preview.examples.isEmpty {
                        NavigationLink {
                            RefinementComparisonView(preview: preview)
                        } label: {
                            MenuRow("查看修改前后", "rectangle.split.2x1", "\(preview.examples.count) 个变化示例")
                        }
                    }
                    if preview.canApply {
                        NavigationLink {
                            RefinementPublicationReviewView(model: model, draft: context.draft.wrappedValue, preview: preview)
                        } label: { MenuRow("成品排版对照", "book.pages") }
                        .disabled(model.busy)
                    }
                    Button("应用到草稿", systemImage: "checkmark") { confirming = true }
                        .disabled(!preview.canApply || model.busy)
                }
            }

            if applied {
                Section {
                    Label("修复已应用，可在编辑历史中撤销", systemImage: "checkmark.circle")
                    NavigationLink { EditHistoryView(context: context) } label: { MenuRow("编辑历史", "clock.arrow.circlepath") }
                    NavigationLink {
                        PreviewExportView(model: model, draft: context.draft, dirty: context.dirty)
                    } label: { MenuRow("预览与导出", "eye") }
                }
            }

            Section("进一步精修") {
                NavigationLink { AnnotationStudio(context: context) } label: { MenuRow("评论与注释", "text.bubble") }
                NavigationLink { VisualBodyStudio(context: context) } label: { MenuRow("可视化正文", "text.alignleft") }
                NavigationLink { ProfessionalSearch(context: context) } label: { MenuRow("全文搜索与替换", "magnifyingglass") }
                NavigationLink {
                    if format == .txt { ProfessionalChapters(context: context) }
                    else { EPUBChapterStructureView(context: context) }
                } label: { MenuRow("章节管理", "list.number") }
                NavigationLink { QualityCenter(context: context) } label: { MenuRow("质量检查", "checkmark.shield") }
            }
        }
        .bookPage("智能精修")
        .task { if !initialized { await scan() } }
        .onChange(of: find) { preview = nil }
        .onChange(of: replacement) { preview = nil }
        .confirmationDialog("应用已预览的修复？", isPresented: $confirming, titleVisibility: .visible) {
            Button("应用修复") { Task { await apply() } }
            Button("取消", role: .cancel) {}
        }
    }

    private func scan() async {
        let draft = context.draft.wrappedValue
        preview = nil
        let token = context.generation
        if let result = await model.work(queueIfBusy: true, { try $0.inspectRefinement(draft) }),
           !Task.isCancelled, context.generation == token {
            report = result
            if !initialized {
                initialized = true
                if format == .txt {
                    if result.findings.contains(where: { $0.issue == .trailingWhitespace }) { selected.insert(.trailingWhitespace) }
                    if result.findings.contains(where: { $0.issue == .extraBlankLines }) { selected.insert(.extraBlankLines) }
                }
            }
        }
    }

    private func prepare() async {
        let draft = context.draft.wrappedValue
        let presets = RefinementPreset.allCases.filter { selected.contains($0) }
        let literal = find.isEmpty || find == replacement ? nil : ReplaceRule(find, replacement)
        preview = nil
        applied = false
        let token = context.generation, pattern = find, value = replacement
        let result = await model.work { try $0.previewRefinement(draft, presets: presets, literal: literal) }
        guard !Task.isCancelled, token == context.generation, selected == Set(presets),
              pattern == find, value == replacement else { return }
        preview = result
    }

    private func apply() async {
        guard let preview else { return }
        let draft = context.draft.wrappedValue
        let token = context.generation
        if let next = await model.work({ try $0.applyRefinement(preview, to: draft) }),
           context.accept(next, generation: token) {
            self.preview = nil
            applied = true
            await scan()
        }
    }
}

private struct RefinementFindingView: View {
    let finding: RefinementFinding
    var body: some View {
        List {
            Section { Text(finding.issue.guidance).foregroundStyle(.secondary) }
            Section("发现位置（最多五处示例）") {
                ForEach(finding.examples) { example in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(example.title).font(.headline)
                        Text(example.excerpt).textSelection(.enabled)
                    }.padding(.vertical, 4)
                }
            }
        }.bookPage(finding.issue.title)
    }
}

private struct RefinementComparisonView: View {
    let preview: RefinementPreview
    var body: some View {
        List {
            ForEach(preview.examples) { example in
                Section(example.title) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("修改前").font(.caption).foregroundStyle(.secondary)
                        Text(example.before).textSelection(.enabled)
                        Divider()
                        Text("修改后").font(.caption).foregroundStyle(.secondary)
                        Text(example.after).textSelection(.enabled)
                    }.padding(.vertical, 4)
                }
            }
            Section {
                Text("仅展示每个变化单元的首处差异，最多二十个示例。·、□、⇥、↵ 分别表示空格、全角空格、制表符和换行。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.bookPage("修改前后")
    }
}

private struct NoticeReviewView: View {
    let context: EditContext
    let didApply: () -> Void
    @State private var review: RefinementNoticeReview?
    @State private var selected: Set<RefinementNoticeTarget> = []
    @State private var preview: RefinementPreview?
    @State private var confirming = false
    @State private var completed = false
    private var model: Workspace { context.model }

    var body: some View {
        List {
            if let review {
                Section {
                    LabeledContent("可逐处审核", value: "\(review.eligibleCount) 处")
                    if review.eligibleCount > 0 {
                        LabeledContent("当前范围", value: "\(review.offset + 1)–\(review.offset + review.candidates.count)")
                    }
                    if review.eligibleCount > review.candidates.count {
                        BookActionRow {
                            Button("上一页", systemImage: "chevron.left") { Task { await scan(offset: max(0, review.offset - 200)) } }
                                .disabled(!review.hasPrevious || !selected.isEmpty || model.busy)
                            Spacer()
                            Button("下一页", systemImage: "chevron.right") { Task { await scan(offset: review.offset + 200) } }
                                .disabled(!review.hasNext || !selected.isEmpty || model.busy)
                        }
                        if !selected.isEmpty { Text("应用或取消本页选择后可翻页。").font(.caption).foregroundStyle(.secondary) }
                    }
                    if review.isEPUB {
                        Text("仅处理阅读顺序中的纯文字段落，清空文字但保留段落与锚点。").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if review.candidates.isEmpty {
                    ContentUnavailableView("没有可逐处处理的残留", systemImage: "checkmark.circle")
                } else {
                    Section("逐处确认") {
                        ForEach(review.candidates) { item in
                            Toggle(isOn: Binding(get: { selected.contains(item.id) }, set: { checked in
                                if checked { selected.insert(item.id) } else { selected.remove(item.id) }
                                preview = nil
                            })) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.title).font(.subheadline.weight(.semibold))
                                    Text(item.position).font(.caption).foregroundStyle(.secondary)
                                    if let preceding = item.preceding, !preceding.isEmpty { Text(preceding).font(.caption).foregroundStyle(.secondary) }
                                    Text(item.text).fixedSize(horizontal: false, vertical: true)
                                    if let following = item.following, !following.isEmpty { Text(following).font(.caption).foregroundStyle(.secondary) }
                                }.padding(.vertical, 3)
                            }
                        }
                    }.disabled(model.busy)
                    Section {
                        Button("预览已选 \(selected.count) 处", systemImage: "eye") { Task { await prepare() } }
                            .disabled(selected.isEmpty || model.busy)
                        Button("取消全部选择") { selected.removeAll(); preview = nil }.disabled(selected.isEmpty || model.busy)
                    }
                }
            } else if model.busy { ProgressView("正在检查") }
            if let preview {
                Section("确认结果") {
                    LabeledContent("处理位置", value: "\(preview.rules.first?.matches ?? 0) 处")
                    NavigationLink { RefinementComparisonView(preview: preview) } label: { MenuRow("修改前后", "rectangle.split.2x1") }
                    if preview.canApply {
                        NavigationLink {
                            RefinementPublicationReviewView(model: model, draft: context.draft.wrappedValue, preview: preview)
                        } label: { MenuRow("成品排版对照", "book.pages") }
                        .disabled(model.busy)
                    }
                    Button("应用已选修复", role: .destructive) { confirming = true }.disabled(model.busy || !preview.canApply)
                }
            }
            if completed { Section { Label("已应用，可从编辑历史撤销", systemImage: "checkmark.circle") } }
            Section { Button("重新检查", systemImage: "arrow.clockwise") { Task { await scan() } }.disabled(model.busy) }
        }.bookPage("逐处审核")
            .task { if review == nil { await scan() } }
            .confirmationDialog("仅处理已选位置？", isPresented: $confirming, titleVisibility: .visible) {
                Button("确认应用", role: .destructive) { Task { await apply() } }
                Button("取消", role: .cancel) {}
            }
    }

    private func scan(offset: Int = 0) async {
        let draft = context.draft.wrappedValue
        selected.removeAll(); preview = nil
        if let next = await model.work(queueIfBusy: true, { try $0.reviewNotices(draft, offset: offset) }) {
            review = next
        } else { review = nil }
    }

    private func prepare() async {
        guard let review else { return }
        let draft = context.draft.wrappedValue, targets = selected
        preview = nil
        let token = context.generation
        let result = await model.work { try $0.previewNoticeRemoval(draft, review: review, selected: targets) }
        guard !Task.isCancelled, token == context.generation, selected == targets else { return }
        preview = result
    }

    private func apply() async {
        guard let preview else { return }
        let draft = context.draft.wrappedValue
        let token = context.generation
        if let next = await model.work({ try $0.applyRefinement(preview, to: draft) }),
           context.accept(next, generation: token) {
            completed = true
            await scan()
            didApply()
        }
    }
}

private struct RefinementRecipesView: View {
    let format: BookFormat
    let presets: [RefinementPreset]
    let literal: ReplaceRule?
    let select: (RefinementRecipe) -> Void
    @AppStorage("BookCraft.refinementRecipes.v1") private var stored = Data()
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    private var catalog: [RefinementRecipe]? { try? RefinementRecipeCatalog.decode(stored) }

    var body: some View {
        List {
            SceneChoices(format:format) { recipe in select(recipe); dismiss() }
            if let catalog {
                Section("我的方案") {
                    if catalog.isEmpty { Text("暂无方案").foregroundStyle(.secondary) }
                    ForEach(catalog) { recipe in
                        Button {
                            select(recipe)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(recipe.name).foregroundStyle(.primary)
                                Text(recipe.presets.map(\.title).joined(separator: "、") +
                                     (recipe.literal == nil ? "" : (recipe.presets.isEmpty ? "自定义替换" : "、自定义替换")))
                                    .font(.caption).foregroundStyle(.secondary)
                                if !recipe.supports(format) { Text("不适用于当前格式").font(.caption).foregroundStyle(.secondary) }
                            }
                        }.disabled(!recipe.supports(format))
                    }.onDelete { offsets in
                        var values = catalog
                        values.remove(atOffsets: offsets)
                        write(values)
                    }
                }
                Section("保存当前规则") {
                    TextField("方案名称", text: $name)
                    Button("保存方案") { save(catalog) }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (presets.isEmpty && literal == nil))
                }
            } else {
                Section { Text("无法读取已保存方案，原有数据仍保留。").foregroundStyle(.secondary) }
            }
        }.bookPage("精修方案")
            .alert("无法保存方案", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
    }

    private func save(_ values: [RefinementRecipe]) {
        do {
            let recipe = try RefinementRecipe(name: name, presets: presets, literal: literal)
            guard !values.contains(where: { $0.name.lowercased() == recipe.name.lowercased() }) else {
                error = "已存在同名方案，请使用其他名称。"; return
            }
            guard values.count < 30 else { error = "最多保存 30 个精修方案。"; return }
            write(values + [recipe])
            if error == nil { name = "" }
        } catch { self.error = "请检查名称及替换规则是否有效。" }
    }

    private func write(_ values: [RefinementRecipe]) {
        do { stored = try RefinementRecipeCatalog.encode(values) }
        catch { self.error = "方案超出限制，原有方案未修改。" }
    }
}


// Render the original and candidate with the same safe local reader.
private struct RefinementPublicationReviewView: View {
    let model: Workspace
    let draft: ProjectDraft
    let preview: RefinementPreview
    @State private var comparison: RefinementPublicationComparison?
    @State private var failed = false

    var body: some View {
        Group {
            if let comparison {
                RefinementPublicationReader(comparison: comparison)
            } else if failed {
                ContentUnavailableView("暂时无法生成排版对照", systemImage: "exclamationmark.triangle")
            } else {
                ProgressView("生成修改前后的 EPUB")
            }
        }.bookPage("成品排版对照")
            .task {
                comparison = await model.work(queueIfBusy: true) { try $0.compareRefinementPublications(preview, to: draft) }
                if !Task.isCancelled { failed = comparison == nil }
            }
    }
}

private struct RefinementPublicationReader: View {
    let comparison: RefinementPublicationComparison
    @State private var revised = false
    @State private var page = 0
    @State private var anchor: String?
    @State private var revision = 0
    @State private var rendered: String?
    @State private var failed = false

    private var publication: IndexedPublication { revised ? comparison.after : comparison.before }

    var body: some View {
        if comparison.aligned {
            VStack(spacing: 0) {
                Picker("排版版本", selection: $revised) {
                    Text("修改前").tag(false)
                    Text("精修后").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal).padding(.top, 8)
                    .onChange(of: revised) { anchor = nil; rendered = nil; revision += 1 }
                HStack(spacing: 12) {
                    Button("上一章", systemImage: "chevron.left") {
                        page -= 1; anchor = nil; rendered = nil; revision += 1
                    }.disabled(page == 0).labelStyle(.iconOnly)
                    Spacer()
                    VStack(spacing: 3) {
                        Text(publication.chapterTitle(page)).lineLimit(1).font(.subheadline.weight(.medium))
                        Text("\(page + 1) / \(publication.documentCount)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("下一章", systemImage: "chevron.right") {
                        page += 1; anchor = nil; rendered = nil; revision += 1
                    }.disabled(page + 1 >= publication.documentCount).labelStyle(.iconOnly)
                }.padding()
                Divider()
                Group {
                    if let rendered {
                        SafePreview(html: rendered, navigate: { url in
                            if let target = publication.destination(url) {
                                page = target.page; anchor = target.fragment; self.rendered = nil; revision += 1
                            }
                        }).id(revision)
                    } else if failed {
                        ContentUnavailableView("此章暂时无法预览", systemImage: "exclamationmark.triangle")
                    } else {
                        ProgressView("读取章节").frame(maxHeight: .infinity)
                    }
                }
            }.task(id: revision) {
                rendered = nil; failed = false
                let p = publication, index = page, a = anchor, design = comparison.design
                let worker = Task.detached(priority: .userInitiated) { try p.previewHTML(page: index, design: design, anchor: a) }
                do {
                    let html = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                    if !Task.isCancelled { rendered = html }
                } catch { if !Task.isCancelled { failed = true } }
            }
        } else {
            List {
                Section {
                    Text("前后文档顺序不同，请分别检查。").font(.footnote).foregroundStyle(.secondary)
                }
                NavigationLink { OutputPreview(publication: comparison.before) } label: { MenuRow("修改前", "book") }
                NavigationLink { OutputPreview(publication: comparison.after) } label: { MenuRow("精修后", "book") }
            }
        }
    }
}


// MARK: - Visual body studio

struct VisualBodyStudio: View {
    let context: EditContext
    @State private var pending: VisualInput?
    @State private var removing = false
    @State private var chapters: [VisualChapter] = []
    @State private var query = ""
    @State private var loaded = false
    private var model: Workspace { context.model }

    var body: some View {
        List {
            if let pending {
                Section("上次未应用的文字") {
                    NavigationLink {
                        ResumeVisualInput(context: context, input: pending)
                    } label: {
                        Label("继续编辑", systemImage: "pencil.and.list.clipboard")
                    }
                    Text("输入已单独保留。恢复后需重新预览并确认，才会写入项目。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("丢弃这份输入", role: .destructive) { removing = true }
                }
            }
            if loaded && !chapters.isEmpty && !query.isEmpty &&
               !chapters.contains(where: { $0.title.localizedCaseInsensitiveContains(query) }) {
                ContentUnavailableView.search(text: query)
            }
            if loaded && chapters.isEmpty {
                ContentUnavailableView("没有可编辑章节", systemImage: "book.closed")
            }
            ForEach(chapters.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { chapter in
                NavigationLink {
                    VisualChapterScreen(context: context, chapter: chapter)
                } label: {
                    MenuRow(chapter.title, "doc.text", chapter.volume ?? "第 \(chapter.id + 1) 个文档")
                }
            }
            if !loaded && model.busy { ProgressView("读取章节") }
            if !loaded && !model.busy {
                Button("重新读取") { Task { await load() } }
            }
        }.bookPage("可视化正文").searchable(text: $query, prompt: "搜索章节")
            .task(id: context.generation) { await load() }
            .confirmationDialog("丢弃未应用的文字？", isPresented: $removing, titleVisibility: .visible) {
                Button("丢弃", role: .destructive) {
                    guard let input = pending else { return }
                    Task {
                        if await model.work({ try $0.discardVisualInput(input.project, session: input.id); return true }) == true {
                            pending = nil
                        }
                    }
                }
            }
    }

    private func load() async {
        let draft = context.draft.wrappedValue, token = context.generation
        do {
            let input = try await model.projectIO.run { try $0.visualInput(draft.id) }
            guard !Task.isCancelled, token == context.generation else { return }
            pending = input
        } catch is CancellationError { return }
        catch { model.error = "上次输入暂时无法读取，已保留文件。其他章节仍可打开。" }
        if let result = await model.work(queueIfBusy: true, { try $0.visualChapters(draft) }),
           !Task.isCancelled, token == context.generation {
            chapters = result; loaded = true
        }
    }
}

private struct ResumeVisualInput: View {
    let context: EditContext
    let input: VisualInput
    @State private var page: VisualChapterPage?
    @State private var checked = false

    var body: some View {
        Group {
            if let page, let block = page.blocks.first(where: { $0.id == input.block }),
               let original = block.editableText {
                VisualBlockEditor(context: context, page: page, block: block, original: original,
                                  restored: input, didApply: {})
            } else if checked {
                List {
                    Text("原位置已变化或无法读取。可复制下方文字，再返回正文核对位置。")
                    Text(input.text.isEmpty ? "（原输入为空）" : input.text).textSelection(.enabled)
                }.bookPage("上次输入")
            } else { ProgressView("核对原文") }
        }.task {
            let draft = context.draft.wrappedValue, token = context.generation, saved = input
            do {
                let result = try await context.model.projectIO.run { store -> VisualChapterPage? in
                    let page = try store.visualChapterPage(draft, chapter: saved.chapter, offset: saved.offset)
                    return saved.matches(page) ? page : nil
                }
                guard !Task.isCancelled else { return }
                if token == context.generation { page = result }
            } catch is CancellationError { return }
            catch { page = nil }
            checked = true
        }
    }
}

private struct VisualChapterScreen: View {
    let context: EditContext
    let chapter: VisualChapter
    @State private var page: VisualChapterPage?
    @State private var offset = 0
    @State private var revision = 0
    @State private var failed = false
    @State private var expanded = false
    private var model: Workspace { context.model }
    @State private var reader: VisualChapterReader?
    @State private var readerGeneration: UInt64?
    @State private var jump = false
    @State private var number = ""
    @State private var target: Int?
    @State private var jumpError = false
    private var taskKey: String { "\(context.generation):\(offset):\(revision)" }

    var body: some View {
        VStack(spacing: 0) {
            if let page, let html = page.html {
                SafePreview(html: html, navigate: { _ in }).id(html)
                    .modifier(BookProofHeight(regular: 210))
                    .accessibilityLabel(page.isEPUB ? "当前章节阅读预览" : "本组正文预览")
                Button("展开阅读预览", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
                    .font(.caption).padding(.vertical, 5)
            }
            ScrollViewReader { proxy in
                List {
                    if let page {
                        if !page.isEPUB {
                            Text("上方预览跟随当前组，超长行仅显示摘录。").font(.caption).foregroundStyle(.secondary)
                        }
                        Section(page.isEPUB ? "可编辑段落" : "正文行") {
                            if page.blocks.isEmpty { Text("此章没有可安全修改的文字").foregroundStyle(.secondary) }
                            ForEach(page.blocks) { block in
                                if let text = block.editableText {
                                    NavigationLink {
                                        VisualBlockEditor(context: context, page: page, block: block, original: text) {
                                            target = block.id; revision += 1
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(page.isEPUB ? "段落 \(block.id + 1)" : "第 \(block.id + 1) 行")
                                                .font(.caption).foregroundStyle(.secondary)
                                            Text(block.excerpt.isEmpty ? "（空白）" : block.excerpt).lineLimit(4)
                                        }.padding(.vertical, 3)
                                    }.disabled(model.busy).id(block.id)
                                } else {
                                    VStack(alignment: .leading) {
                                        Text(block.excerpt).lineLimit(3)
                                        Text("文字较长，请使用原有高级编辑器").font(.caption).foregroundStyle(.secondary)
                                    }.id(block.id)
                                }
                            }
                        }
                        if page.totalBlocks > 0 {
                            Section {
                                BookActionRow {
                                    Button("上一组", systemImage: "chevron.left") { offset = page.previousOffset }
                                        .disabled(!page.hasPrevious || model.busy)
                                    Spacer()
                                    Text("\(page.offset + 1)–\(page.offset + page.blocks.count) / \(page.totalBlocks)")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("下一组", systemImage: "chevron.right") { offset = page.nextOffset }
                                        .disabled(!page.hasNext || model.busy)
                                }
                            }
                        }
                        if page.isEPUB {
                            Text("含嵌套格式或链接的文字不在编辑列表中。").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if failed {
                        ContentUnavailableView("章节无法读取", systemImage: "exclamationmark.triangle")
                        Button("重新读取") { reader = nil; revision += 1 }
                        if offset > 0 { Button("返回开头") { target = nil; offset = 0 } }
                    } else { ProgressView("正在读取章节") }
                }
                .onChange(of: page?.offset) {
                    guard let page else { return }
                    proxy.scrollTo(target ?? page.offset, anchor: .top)
                    target = nil
                }
                .onChange(of: target) {
                    if let target, page?.blocks.contains(where: { $0.id == target }) == true {
                        proxy.scrollTo(target, anchor: .top)
                        self.target = nil
                    }
                }
            }
        }.bookPage(chapter.title)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("跳转", systemImage: "arrow.right.to.line") {
                        number = ""; jump = true
                    }.disabled((page?.totalBlocks ?? 0) == 0 || model.busy)
                }
            }
            .alert(page?.isEPUB == true ? "跳到段落" : "跳到正文行", isPresented: $jump) {
                TextField("输入序号", text: $number).keyboardType(.numberPad)
                Button("前往") {
                    guard let page, let n = Int(number), let start = try? page.pageOffset(containing: n) else {
                        jumpError = true; return
                    }
                    target = n - 1; offset = start
                }
                Button("取消", role: .cancel) {}
            } message: { Text("输入 1 到 \(page?.totalBlocks ?? 0) 之间的序号。") }
            .alert("序号超出范围，请重新输入", isPresented: $jumpError) {
                Button("重新输入") { jump = true }
                Button("取消", role: .cancel) {}
            }
            .task(id: taskKey) {
                page = nil; failed = false
                let draft = context.draft.wrappedValue, start = offset, index = chapter.id
                let token = context.generation, key = taskKey
                let cached = readerGeneration == token ? reader : nil
                if cached == nil { reader = nil }
                let result = await model.work(queueIfBusy: true) { store in
                    let source = try cached ?? store.visualReader(draft, chapter: index)
                    return (source, try source.page(offset: start))
                }
                guard !Task.isCancelled, token == context.generation, key == taskKey else { return }
                reader = result?.0; readerGeneration = token
                page = result?.1; failed = result == nil
            }
            .sheet(isPresented: $expanded) {
                if let page { VisualChapterProof(context: context, page: page) }
            }
    }
}

private struct VisualChapterProof: View {
    let context: EditContext
    let page: VisualChapterPage
    @Environment(\.dismiss) private var dismiss
    @State private var showOpening = false
    @State private var opening: String?
    @State private var failed = false

    var body: some View {
        NavigationStack {
            VStack {
                if !page.isEPUB {
                    Picker("预览范围", selection: $showOpening) {
                        Text("当前组").tag(false)
                        Text("章首").tag(true)
                    }.pickerStyle(.segmented).padding(.horizontal)
                }
                if let html = showOpening ? opening : page.html {
                    SafePreview(html: html, navigate: { _ in }).id(html)
                } else if failed {
                    ContentUnavailableView("无法生成章首预览", systemImage: "book.closed")
                } else { ProgressView("正在读取章首") }
            }
            .navigationTitle("章节预览").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task(id: showOpening) {
                guard showOpening, opening == nil else { return }
                failed = false
                let draft = context.draft.wrappedValue, index = page.chapter.id, token = context.generation
                let result = await context.model.work(queueIfBusy: true) { store in
                    let source = try store.visualTypographySource(draft, chapter: index)
                    return try source.render(design: draft.effectiveDesign ?? BookDesign())
                }
                guard !Task.isCancelled, token == context.generation else { return }
                opening = result
                failed = result == nil
            }
        }
    }
}

private struct VisualBlockEditor: View {
    let context: EditContext
    let page: VisualChapterPage
    let block: VisualTextBlock
    let original: String
    let didApply: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var preview: VisualBlockPreview?
    @FocusState private var editingText: Bool
    @State private var after = true
    @State private var applying = false
    @State private var confirming = false

    @Environment(\.scenePhase) private var scene
    @State private var session: UUID
    @State private var saveTask: Task<Void, Never>?
    @State private var inputStatus = ""
    @State private var leaving = false

    init(context: EditContext, page: VisualChapterPage, block: VisualTextBlock, original: String,
         restored: VisualInput? = nil, didApply: @escaping () -> Void) {
        self.context = context; self.page = page; self.block = block; self.original = original; self.didApply = didApply
        _text = State(initialValue: restored?.text ?? original)
        _session = State(initialValue: restored?.id ?? UUID())
    }

    private var changed: Bool { text != original }
    private var valid: Bool { changed && text.utf8.count <= 64 * 1024 && !text.contains("\0") }
    private var model: Workspace { context.model }

    var body: some View {
        VStack(spacing: 0) {
            if let preview, preview.proposedText == text, !editingText {
                Picker("样张", selection: $after) {
                    Text("修改前").tag(false); Text("修改后").tag(true)
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 6)
                let html = after ? preview.afterHTML : preview.beforeHTML
                SafePreview(html: html, navigate: { _ in }).id(html).modifier(BookProofHeight(regular: 180))
                Text("差异附近的文字样张 · 最多 3000 字符").font(.caption2).foregroundStyle(.secondary)
            }
            TextEditor(text: $text).padding(8).disabled(model.busy || applying)
                .focused($editingText)
                .scrollDismissesKeyboard(.interactively)
                .accessibilityLabel("编辑文字")
            if !inputStatus.isEmpty && changed {
                Text(inputStatus).font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
            Button("生成修改预览", systemImage: "eye") {
                editingText = false
                Task { await prepare() }
            }
                .buttonStyle(.borderedProminent).disabled(!valid || model.busy).padding()
        }.bookPage(page.isEPUB ? "编辑段落" : "编辑正文行")
            .navigationBarBackButtonHidden(changed || applying)
            .toolbar {
                if changed && !applying {
                    ToolbarItem(placement: .topBarLeading) { Button("返回") { leaving = true } }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成输入") { editingText = false }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") { confirming = true }
                        .disabled(editingText || preview?.proposedText != text || !valid || model.busy || applying)
                }
            }
            .onChange(of: text) { preview = nil; scheduleInput() }
            .onChange(of: scene) { if scene != .active && changed { scheduleInput(immediate: true) } }
            .confirmationDialog("尚未应用这次输入", isPresented: $leaving, titleVisibility: .visible) {
                Button("保留输入并返回") { Task { await leave(keeping: true) } }.disabled(!valid)
                Button("放弃输入", role: .destructive) { Task { await leave(keeping: false) } }
                Button("继续编辑", role: .cancel) {}
            }
            .confirmationDialog("应用已预览的文字修改？", isPresented: $confirming, titleVisibility: .visible) {
                Button("确认应用") { Task { await apply() } }
                Button("取消", role: .cancel) {}
            }
    }

    private func scheduleInput(immediate: Bool = false) {
        saveTask?.cancel()
        guard !applying else { return }
        guard valid || !changed else {
            inputStatus = "输入过长或含无效字符，请调整后再保留。"
            return
        }
        inputStatus = "正在保留输入…"
        saveTask = Task {
            do {
                if !immediate { try await Task.sleep(for: .milliseconds(650)) }
                try Task.checkCancellation()
                try await saveInput()
                if !Task.isCancelled { inputStatus = "输入已保留，尚未应用" }
            } catch is CancellationError {}
            catch {
                if !Task.isCancelled { inputStatus = "未能保留输入，请检查空间或先处理上次保留的文字。" }
            }
        }
    }

    private func saveInput() async throws {
        let draft = context.draft.wrappedValue, snapshot = page, item = block.id, value = text, id = session
        try await model.projectIO.run {
            try $0.storeVisualInput(draft, page: snapshot, block: item, text: value, session: id)
        }
    }

    private func leave(keeping: Bool) async {
        saveTask?.cancel()
        applying = true
        do {
            if keeping { try await saveInput() }
            else {
                let project = context.draft.wrappedValue.id, id = session
                try await model.projectIO.run { store in
                    if try store.visualInput(project)?.id == id {
                        try store.discardVisualInput(project, session: id)
                    }
                }
            }
            dismiss()
        } catch {
            applying = false
            model.error = "无法更新保留的文字。请检查可用空间，或先处理上次输入。"
        }
    }

    private func prepare() async {
        let token = context.generation
        let draft = context.draft.wrappedValue, value = text, item = block.id, snapshot = page
        preview = nil
        if let result = await model.work({ try $0.previewVisualBlock(draft, page: snapshot, block: item, replacement: value) }),
           !Task.isCancelled, token == context.generation, text == value { preview = result }
    }

    private func apply() async {
        guard let preview, preview.proposedText == text, !applying else { return }
        saveTask?.cancel()
        applying = true
        let draft = context.draft.wrappedValue, token = context.generation, id = session
        if let next = await model.work({ try $0.applyVisualBlock(preview, to: draft) }),
           context.accept(next, generation: token) {
            do {
                try await model.projectIO.run { store in
                    if try store.visualInput(draft.id)?.id == id {
                        try store.discardVisualInput(draft.id, session: id)
                    }
                }
            } catch { model.log("编辑已经应用，未能移除上次输入。") }
            didApply(); dismiss()
        } else { applying = false; self.preview = nil; scheduleInput(immediate: true) }
    }
}


private struct AnnotationStudio: View {
    let context: EditContext
    @State private var report: AnnotationReport?
    @State private var failed = false
    private var model: Workspace { context.model }

    var body: some View {
        List {
            if let report {
                Section("已识别内容") {
                    if report.groups.isEmpty {
                        ContentUnavailableView("未识别到明确标记", systemImage: "text.bubble")
                    }
                    ForEach(report.groups) { group in
                        NavigationLink {
                            List(group.samples) { sample in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(sample.title).font(.caption).foregroundStyle(.secondary)
                                    Text(sample.text.isEmpty ? "（空文字）" : sample.text).textSelection(.enabled)
                                }.padding(.vertical, 3)
                            }.bookPage(group.kind.title)
                        } label: {
                            MenuRow(group.kind.title, "text.bubble", "\(group.count) 处")
                        }
                    }
                }
                if report.isEPUB {
                    Section("整理") {
                        NavigationLink {
                            AnnotationStyleStudio(context: context, chapter: report.firstChapter ?? 0)
                        } label: { PrimaryMenuRow("统一显示样式", "textformat", "保留文字与链接", expanded: true) }
                        NavigationLink { GraphQualityView(context: context) } label: { MenuRow("脚注与链接检查", "link") }
                    }
                }
                Section {
                    if report.skippedDocuments > 0 { Text("\(report.skippedDocuments) 个文档超出检查范围。").font(.footnote).foregroundStyle(.secondary) }
                    Text("仅识别已有明确标记；未识别的评论和原始正文均保留。每类最多展示五处示例。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if model.busy { ProgressView("读取评论与注释") }
            else if failed { ContentUnavailableView("暂时无法读取", systemImage: "exclamationmark.triangle") }
            Section {
                Button("重新检查", systemImage: "arrow.clockwise") { Task { await scan() } }.disabled(model.busy)
            }
        }.bookPage("评论与注释").task { if report == nil { await scan() } }
    }

    private func scan() async {
        let draft = context.draft.wrappedValue
        failed = false
        let result = await model.work(queueIfBusy: true) { try $0.inspectAnnotations(draft) }
        guard !Task.isCancelled else { return }
        report = result; failed = result == nil
    }
}

private struct AnnotationStyleStudio: View {
    let context: EditContext
    let chapter: Int
    @Environment(\.dismiss) private var dismiss
    @State private var notes: NoteStyle
    @State private var comments: NoteStyle
    @State private var preview: AnnotationStylePreview?
    @State private var after = true
    @State private var applying = false
    @State private var confirming = false
    private let initialNotes: NoteStyle
    private let initialComments: NoteStyle
    private var model: Workspace { context.model }

    init(context: EditContext, chapter: Int) {
        self.context = context; self.chapter = chapter
        let style = context.draft.wrappedValue.design?.typography
        initialNotes = style?.notes ?? .preserve
        initialComments = style?.comments ?? .preserve
        _notes = State(initialValue: initialNotes); _comments = State(initialValue: initialComments)
    }
    private var changed: Bool { notes != initialNotes || comments != initialComments }
    var body: some View {
        VStack(spacing: 0) {
            if let preview {
                Picker("显示版本", selection: $after) { Text("调整前").tag(false); Text("调整后").tag(true) }
                    .pickerStyle(.segmented).padding(.horizontal).padding(.top, 8)
                let html = after ? preview.afterHTML : preview.beforeHTML
                SafePreview(html: html, navigate: { _ in }).id(html).frame(minHeight: 180, maxHeight: 280)
            }
            Form {
                Section("显示样式") {
                    Picker("脚注与尾注", selection: $notes) { Text("保留").tag(NoteStyle.preserve); Text("低调").tag(NoteStyle.subtle) }
                    Picker("明确标记的评论", selection: $comments) { Text("保留").tag(NoteStyle.preserve); Text("统一").tag(NoteStyle.subtle) }
                }.disabled(model.busy)
                Section {
                    Button("生成预览", systemImage: "eye") { Task { await prepare() } }.disabled(!changed || model.busy)
                    Button("撤回调整") { notes = initialNotes; comments = initialComments; preview = nil }.disabled(!changed || model.busy)
                }
                if preview != nil {
                    Text("安全预览 · 原书 CSS 未完全还原").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }.bookPage("注释排版").guardUnapplied(changed && !applying)
            .onChange(of: notes) { preview = nil }
            .onChange(of: comments) { preview = nil }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") { confirming = true }.disabled(preview == nil || model.busy || applying)
                }
            }
            .confirmationDialog("应用已预览的注释样式？", isPresented: $confirming, titleVisibility: .visible) {
                Button("应用") { Task { await apply() } }
                Button("取消", role: .cancel) {}
            }
    }

    private func prepare() async {
        let draft = context.draft.wrappedValue, n = notes, c = comments, page = chapter
        preview = nil
        let result = await model.work { try $0.previewAnnotationStyles(draft, chapter: page, notes: n, comments: c) }
        if !Task.isCancelled, n == notes, c == comments { preview = result }
    }
    private func apply() async {
        guard let preview else { return }
        let draft = context.draft.wrappedValue
        applying = true
        if let next = await model.work({ try $0.applyAnnotationStyles(preview, to: draft) }) {
            context.draft.wrappedValue = next; context.dirty.wrappedValue = true; dismiss()
        } else { applying = false; self.preview = nil }
    }
}

struct SceneChoices: View {
    var format: BookFormat? = nil
    var choose: ((RefinementRecipe) -> Void)? = nil
    @AppStorage("BookCraft.refinementRecipes.v1") private var stored = Data()
    @State private var notice: String?
    var body: some View {
        Section("内置方案") {
            ForEach(RefinementScene.all) { item in
                let recipe = item.recipe
                DisclosureGroup {
                    Text(item.purpose)
                    Text(recipe.presets.map(\.title).joined(separator:"、")).font(.subheadline)
                    Text(item.example).font(.callout).padding(.vertical,4)
                    Text(item.review + " · 第 \(item.version) 版").font(.footnote).foregroundStyle(.secondary)
                    if let choose {
                        if let format, !recipe.supports(format) { Text("不适用于当前格式").foregroundStyle(.secondary) }
                        else { Button("选用此方案") { choose(recipe) } }
                    }
                    Button("复制到我的方案") { copy(recipe) }
                } label: {
                    VStack(alignment:.leading,spacing:3) {
                        Text(recipe.name).foregroundStyle(.primary)
                        Text(recipe.formats).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }.alert("精修方案",isPresented:Binding(get:{notice != nil},set:{if !$0 { notice = nil }})) {
            Button("好") { notice = nil }
        } message: { Text(notice ?? "") }
    }
    private func copy(_ recipe: RefinementRecipe) {
        do {
            var list = try RefinementRecipeCatalog.decode(stored)
            var name = recipe.name + " 副本", n = 1
            while list.contains(where: { $0.name == name }) { n += 1; name = recipe.name + " 副本 \(n)" }
            list.append(try RefinementRecipe(name:name,presets:recipe.presets,literal:recipe.literal))
            stored = try RefinementRecipeCatalog.encode(list)
            notice = "已保存“\(name)”。在智能精修中选用后，可调整规则并另存为个人方案。"
        } catch { notice = "请检查已有方案和可用空间，最多可保存 30 个方案。" }
    }
}
