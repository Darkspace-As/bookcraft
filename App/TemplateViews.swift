import SwiftUI
import UniformTypeIdentifiers
import BookCore

extension TemplateKind {
    static var selectableChildren:[Self]{[.typography,.frontPages,.cleanup,.output]}
    var label:String { switch self {case .complete:"完整模板";case .typography:"正文排版";case .frontPages:"扉页";case .cover:"封面";case .info:"信息页";case .cleanup:"文本整理";case .output:"输出格式"} }
}
struct TemplateHome:View {
    let model:Workspace
    @State private var catalog=TemplateCatalog()
    var body:some View {List {
        Section{
            NavigationLink{EditionGallery(model:model)}label:{PrimaryMenuRow("整书风格库","books.vertical")}
            NavigationLink{DefaultTemplateView(model:model)}label:{PrimaryMenuRow("默认模板","checkmark.seal")}
            NavigationLink{TemplateList(model:model,kind:.complete)}label:{PrimaryMenuRow("我的完整模板","rectangle.stack")}
            NavigationLink{List{ForEach(TemplateKind.selectableChildren,id:\.self){kind in NavigationLink{TemplateList(model:model,kind:kind)}label:{MenuRow(kind.label,"square.stack")}}}.bookPage("子模板管理")}label:{PrimaryMenuRow("子模板管理","square.stack")}
            NavigationLink{TemplateImportView(model:model)}label:{PrimaryMenuRow("导入模板文件","square.and.arrow.down")}

        }
        Section {
            NavigationLink { List { SceneChoices() }.bookPage("内置精修方案") } label: { MenuRow("内置精修方案","wand.and.stars") }
        }
        Section{NavigationLink{AssetLibraryView(model:model)}label:{PrimaryMenuRow("导入文件管理","folder")}}
    }.bookPage("模板",root:true)}

}
struct TemplateImportView:View {
    let model:Workspace
    @State private var imported=""
    var body:some View{List{
        Button("选择模板文件",systemImage:"square.and.arrow.down"){model.chooseFiles(types:[.json,.data],multiple:false,origin:"模板导入"){urls in if let url=urls.first{receive(url)}}}.disabled(model.pickerActive)
        if !imported.isEmpty{Text(imported).foregroundStyle(.secondary)}
    }.bookPage("导入模板文件")}
    func receive(_ url:URL){
        let scope=url.startAccessingSecurityScopedResource(),store=model.templates
        Task{defer{if scope{url.stopAccessingSecurityScopedResource()}};if let item=await model.work(queueIfBusy:true,{_ in try store.importArchive(ImportFileAccess.read(url,limit:96*1024*1024))}){imported="已导入：\(item.name)"}}
    }
}
struct TemplateList:View {
    let model:Workspace;let kind:TemplateKind
    @State private var catalog=TemplateCatalog()
    var body:some View {List {ForEach(catalog.latest.filter{$0.kind==kind}){t in NavigationLink{TemplateEditor(model:model,initial:t.recipe,name:t.name,kind:t.kind,existing:t)}label:{MenuRow(t.name,"doc.richtext","版本 \(t.revision)")}};NavigationLink{TemplateEditor(model:model,initial:TemplateRecipe(),kind:kind)}label:{MenuRow("新建","plus")}}.bookPage(kind.label).onAppear{Task{let store=model.templates;if let c=await model.work(queueIfBusy:true,{_ in try store.load()}){catalog=c}}}}
}
struct DefaultTemplateView:View {
    let model:Workspace;@State private var catalog=TemplateCatalog()
    var body:some View {List {Button{select(nil)}label:{row("不使用默认模板",catalog.defaultID==nil)};ForEach(catalog.latest.filter{$0.kind == .complete}){t in Button{select(t.id)}label:{row(t.name,catalog.defaultID==t.id)}}}.bookPage("默认模板").task{await refresh()}}
    func row(_ name:String,_ selected:Bool)->some View{HStack{Text(name);Spacer();if selected{Image(systemName:"checkmark")}}}
    func refresh() async{let store=model.templates;if let c=await model.work(queueIfBusy:true,{_ in try store.load()}){catalog=c}}
    func select(_ id:UUID?){let store=model.templates;Task{if await model.work({_ in try store.setDefault(id);return true})==true{await refresh()}}}
}
struct TemplateEditor:View {
    let model:Workspace;let kind:TemplateKind
    @State private var recipe:TemplateRecipe;@State private var name:String;@State private var existing:TemplateRevision?
    @State private var exported:URL?;@State private var deleting=false;@State private var catalog=TemplateCatalog()
    @Environment(\.dismiss) private var dismiss
    init(model:Workspace,initial:TemplateRecipe,name:String="",kind:TemplateKind = .complete,existing:TemplateRevision?=nil){self.model=model;self.kind=kind;_recipe=State(initialValue:initial);_name=State(initialValue:name);_existing=State(initialValue:existing)}
    var design:Binding<BookDesign>{Binding(get:{recipe.design ?? BookDesign()},set:{recipe.design=$0})}
    var style:Binding<Typography>{Binding(get:{recipe.design?.typography ?? Typography()},set:{v in var d=recipe.design ?? BookDesign();d.typography=v;recipe.design=d})}
    var body:some View {List {
        Section("基本信息"){TextField("模板名称",text:$name);LabeledContent("类型",value:kind.label);if let existing{LabeledContent("版本",value:String(existing.revision))}}
        if kind == .complete {
            Section{
                NavigationLink{EditionBrowser(model:model,fixed:.preview(name:name,recipe:recipe))}label:{MenuRow("预览整书效果","eye")}
                NavigationLink{CompleteTemplateConfig(model:model,recipe:$recipe)}label:{MenuRow("配置与组合子模板","square.stack")}
            }
        }else{
            Section("配置"){
                if kind == .frontPages{NavigationLink{FrontPagesView(design:design)}label:{MenuRow("扉页","doc.richtext")}}
                if kind == .typography{NavigationLink{TemplateTypographyStudio(recipe:$recipe)}label:{MenuRow("正文排版","textformat")}}
                if kind == .cleanup{NavigationLink{TemplateCleanup(recipe:$recipe)}label:{MenuRow("文本整理","wand.and.stars")}}
                if kind == .output{Picker("输出格式",selection:$recipe.output){Text("不指定").tag(nil as BookFormat?);Text("EPUB").tag(Optional(BookFormat.epub));Text("TXT").tag(Optional(BookFormat.txt))}}
            }
        }
        Section {Button("保存模板",systemImage:"checkmark"){save(false)}.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty);if existing != nil{Button("另存为副本"){save(true)};Button("生成分享文件"){share()};if let exported{ShareLink(item:exported)};NavigationLink("历史版本"){List(catalog.revisions.filter{$0.id==existing?.id}.reversed()){t in Button("版本 \(t.revision)"){recipe=t.recipe;name=t.name}}.bookPage("历史版本")};Button("删除模板",role:.destructive){deleting=true}}}
    }.bookPage("模板编辑").task{await refresh()}.confirmationDialog("删除模板及其历史版本？",isPresented:$deleting){Button("删除",role:.destructive){guard let id=existing?.id else{return};let store=model.templates;Task{if await model.work({_ in try store.delete(id);return true})==true{dismiss()}}}}
    }
    func refresh() async{let store=model.templates;if let c=await model.work(queueIfBusy:true,{_ in try store.load()}){catalog=c}}
    func save(_ copy:Bool){let store=model.templates,n=name,r=recipe,k=kind,id=copy ? nil:existing?.id,revision=copy ? nil:existing?.revision;Task{if let t=await model.work({_ in try store.save(name:n,kind:k,recipe:r,id:id,expectedRevision:revision)}){existing=t;exported=nil;await refresh()}}}
    func share(){guard let t=existing else{return};let store=model.templates;Task{exported=await model.work{_ in let data=try store.export(t);let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true);try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);let url=dir.appendingPathComponent("BookCraft-template.json");try data.write(to:url,options:.withoutOverwriting);return url}}}
}
struct CompleteTemplateConfig:View{
    let model:Workspace
    @Binding var recipe:TemplateRecipe
    var design:Binding<BookDesign>{Binding(get:{recipe.design ?? BookDesign()},set:{recipe.design=$0})}
    var body:some View{List{
        Section("配置与组合"){
            ForEach(TemplateKind.selectableChildren,id:\.self){kind in
                NavigationLink{CompleteCategoryConfig(model:model,kind:kind,recipe:$recipe)}label:{HStack{MenuRow(kind.label,"square.stack");if let name=recipe.componentNames?[kind.rawValue]{Text(name).foregroundStyle(.secondary).lineLimit(1)}}}
            }
            NavigationLink{InfoPageView(design:design)}label:{MenuRow("信息页","info.circle",recipe.design?.infoPage==nil ? "关闭":"启用")}
        }
    }.bookPage("完整模板配置")}
}
struct CompleteCategoryConfig:View{
    let model:Workspace
    let kind:TemplateKind
    @Binding var recipe:TemplateRecipe
    var design:Binding<BookDesign>{Binding(get:{recipe.design ?? BookDesign()},set:{recipe.design=$0})}
    var body:some View{List{
        NavigationLink{SubtemplateSelection(model:model,kind:kind,recipe:$recipe)}label:{HStack{MenuRow("选择子模板","square.stack");Text(recipe.componentNames?[kind.rawValue] ?? "未选择").foregroundStyle(.secondary).lineLimit(1)}}
        Section("当前配置"){
            if kind == .frontPages{NavigationLink{FrontPagesView(design:design)}label:{MenuRow("自定义扉页","doc.richtext")}}
            if kind == .typography{NavigationLink{TemplateTypographyStudio(recipe:$recipe)}label:{MenuRow("调整正文排版","textformat")}}
            if kind == .cleanup{NavigationLink{TemplateCleanup(recipe:$recipe)}label:{MenuRow("文本整理","wand.and.stars")}}
            if kind == .output{Picker("输出格式",selection:$recipe.output){Text("不指定").tag(nil as BookFormat?);Text("EPUB").tag(Optional(BookFormat.epub));Text("TXT").tag(Optional(BookFormat.txt))}}
        }
    }.bookPage(kind.label)}
}
struct SubtemplateSelection:View{
    let model:Workspace
    let kind:TemplateKind
    @Binding var recipe:TemplateRecipe
    @State private var entries:[TemplateRevision]=[]
    @State private var loaded=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{List{
        if !loaded{ProgressView("读取子模板")}
        else if entries.isEmpty{ContentUnavailableView("暂无\(kind.label)子模板",systemImage:"square.stack");NavigationLink{TemplateList(model:model,kind:kind)}label:{MenuRow("新建子模板","plus")}}
        ForEach(entries){entry in
            Button{
                var next=TemplateEngine.merge(recipe,entry.recipe,kind:kind)
                var names=recipe.componentNames ?? [:];names[kind.rawValue]=entry.name;next.componentNames=names
                var ids=recipe.componentIDs ?? [:];ids[kind.rawValue]=entry.id;next.componentIDs=ids
                recipe=next;dismiss()
            }label:{HStack{Text(entry.name).foregroundStyle(.primary);Spacer();if recipe.componentIDs?[kind.rawValue]==entry.id{Image(systemName:"checkmark").foregroundStyle(.tint)}}.contentShape(Rectangle())}.buttonStyle(.borderless)
        }
        Button("取消组合（保留当前配置）"){var names=recipe.componentNames ?? [:];names[kind.rawValue]=nil;recipe.componentNames=names;recipe.componentIDs?[kind.rawValue]=nil;dismiss()}.disabled(recipe.componentNames?[kind.rawValue]==nil)
    }.bookPage(kind.label).onAppear{Task{await reload()}}}
    func reload()async{let store=model.templates;if let c=await model.work(queueIfBusy:true,{_ in try store.load()}){entries=c.latest.filter{$0.kind==kind};loaded=true}}
}
struct TemplateTypographyStudio:View{
    @Binding var recipe:TemplateRecipe
    var design:Binding<BookDesign>{Binding(get:{recipe.design ?? BookDesign()},set:{recipe.design=$0})}
    var style:Binding<Typography>{Binding(get:{recipe.design?.typography ?? Typography()},set:{v in var d=recipe.design ?? BookDesign();d.typography=v;recipe.design=d})}
    var body:some View{VStack(spacing:0){
        TypographyLiveSample(style:style.wrappedValue,design:design.wrappedValue)
        List{
            NavigationLink{FontView(style:style,design:design)}label:{MenuRow("正文字体","textformat")}
            NavigationLink{ParagraphView(style:style,design:design.wrappedValue)}label:{MenuRow("段落样式","text.alignleft")}
            NavigationLink{HeadingView(style:style,design:design.wrappedValue)}label:{MenuRow("章节标题","textformat.alt")}
            NavigationLink{LayoutView(style:style,design:design.wrappedValue)}label:{MenuRow("页面布局","rectangle.inset.filled")}
            Toggle("仅覆盖已设置的字段",isOn:Binding(get:{recipe.overlayTypography==true},set:{recipe.overlayTypography=$0}))
        }
    }.bookPage("正文排版")}
}
struct TemplateCleanup:View {
    @Binding var recipe:TemplateRecipe
    var plan:Binding<TextPlan>{Binding(get:{recipe.plan ?? TextPlan()},set:{recipe.plan=$0})}
    var body:some View {Form{Toggle("启用文本整理",isOn:Binding(get:{recipe.plan != nil},set:{recipe.plan=$0 ? TextPlan():nil}));if recipe.plan != nil{Toggle("识别章节",isOn:plan.detectChapters);Toggle("自动分卷",isOn:Binding(get:{recipe.plan?.chaptersPerVolume != nil},set:{recipe.plan?.chaptersPerVolume=$0 ? 100:nil;if $0{recipe.plan?.charactersPerVolume=nil}}));if recipe.plan?.chaptersPerVolume != nil{Stepper("每卷 \(recipe.plan?.chaptersPerVolume ?? 100) 章",value:Binding(get:{recipe.plan?.chaptersPerVolume ?? 100},set:{recipe.plan?.chaptersPerVolume=$0}),in:1...1000)};Toggle("按字符数分卷",isOn:Binding(get:{recipe.plan?.charactersPerVolume != nil},set:{recipe.plan?.charactersPerVolume=$0 ? 100_000:nil;if $0{recipe.plan?.chaptersPerVolume=nil}}));if recipe.plan?.charactersPerVolume != nil {Stepper("每卷约 \(recipe.plan?.charactersPerVolume ?? 100_000) 字符",value:Binding(get:{recipe.plan?.charactersPerVolume ?? 100_000},set:{recipe.plan?.charactersPerVolume=$0}),in:10_000...1_000_000,step:10_000)};Toggle("清除尾部空白",isOn:plan.trimTrailingWhitespace);Toggle("合并空行",isOn:plan.collapseBlankLines);Toggle("修复断行",isOn:plan.joinWrappedLines);Picker("简繁转换",selection:plan.script){Text("不转换").tag(ScriptConversion.none);Text("简体").tag(ScriptConversion.simplified);Text("繁体").tag(ScriptConversion.traditional)};NavigationLink("替换规则"){List{ForEach(Array((recipe.plan?.replacements ?? []).indices),id:\.self){i in if let rule=recipe.plan?.replacements[i]{NavigationLink(rule.pattern.isEmpty ? "新规则":rule.pattern){Form{TextField("查找",text:Binding(get:{recipe.plan?.replacements[i].pattern ?? ""},set:{recipe.plan?.replacements[i].pattern=$0}));TextField("替换为",text:Binding(get:{recipe.plan?.replacements[i].replacement ?? ""},set:{recipe.plan?.replacements[i].replacement=$0}));Toggle("受限正则",isOn:Binding(get:{recipe.plan?.replacements[i].regex ?? false},set:{recipe.plan?.replacements[i].regex=$0}))}}}}.onDelete{recipe.plan?.replacements.remove(atOffsets:$0)};Button("添加规则"){recipe.plan?.replacements.append(ReplaceRule("",""))}}.bookPage("替换规则")}}}.bookPage("文本整理")}
}
struct ApplyTemplateView:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var catalog=TemplateCatalog();@State private var application:TemplateApplication?;@State private var selectedName=""
    @State private var base:ProjectDraft?
    @State private var request=UUID()
    var body:some View {List{
        NavigationLink{EditionGallery(model:model,project:$draft,dirty:$dirty)}label:{MenuRow("用本书预览整书风格","books.vertical")}
        if let t=catalog.latest.first(where:{$0.id==catalog.defaultID}){Section{Button("使用默认：\(t.name)"){prepare(t)}}};Section("选择模板"){ForEach(catalog.latest){t in Button{prepare(t)}label:{MenuRow(t.name,"rectangle.stack","\(t.kind.label) · v\(t.revision)")}}};if let a=application{Section("应用预览：\(selectedName)"){ForEach(Array(a.warnings.enumerated()),id:\.offset){_,w in Text(w)};if let r=a.report{LabeledContent("字符数",value:"\(r.originalCharacters) → \(r.resultCharacters)");LabeledContent("章节数",value:String(r.chapterCount));ForEach(Array(r.changes.enumerated()),id:\.offset){_,c in Text("\(c.rule)：\(c.count)")};ForEach(Array(r.warnings.enumerated()),id:\.offset){_,w in Text(w)}};NavigationLink("浏览成品 EPUB"){EditionBrowser(model:model,prepared:a.draft)};Text("确认后应用配置到当前草稿，原始文件不会被修改。 ");Button("确认应用模板"){guard base?.matches(draft)==true else{model.error="草稿已变化，请重新选择模板。";application=nil;return};draft=a.draft;dirty=true;application=nil}}};}.bookPage("应用模板").task{let store=model.templates;if let c=await model.work(queueIfBusy:true,{_ in try store.load()}){catalog=c}}}
    func prepare(_ t:TemplateRevision){let d=draft,key=UUID();request=key;application=nil;selectedName=t.name
        Task{
            let next=await model.work(queueIfBusy:true){try TemplateEngine.prepare(t,for:d,store:$0)}
            guard key==request,d.matches(draft) else{return}
            base=d;application=next
        }}
}

struct CaptureTemplateView:View {
    let model:Workspace;let draft:ProjectDraft
    var body:some View{List{
        NavigationLink{TemplateEditor(model:model,initial:TemplateEngine.capture(draft),name:draft.title+" 排版")}label:{MenuRow("保存当前项目配置","square.and.arrow.down","保存完整制作配置")}
        if draft.format=="epub"{NavigationLink{ExtractStyleView(model:model,draft:draft)}label:{MenuRow("分析原书排版","text.magnifyingglass","选择可复用的 CSS 参数")}}
    }.bookPage("提取与保存模板")}
}

struct ExtractStyleView:View {
    let model:Workspace;let draft:ProjectDraft
    @State private var extracted:ExtractedStyle?;@State private var name="";@State private var saved=false;@State private var selected=Set<String>()
    var body:some View {List {
        Section {Button("分析原书排版",systemImage:"text.magnifyingglass"){let d=draft;Task{extracted=await model.work{try StyleExtraction.extract($0.book(d))};selected=Set(extracted?.fields ?? []);saved=false}};Text("仅提取可移植的简单 CSS 参数，不复制书籍内容或字体资源。 ").font(.caption).foregroundStyle(.secondary)}
        if let extracted {Section("选择要复用的参数"){ForEach(extracted.fields,id:\.self){field in Toggle(field,isOn:Binding(get:{selected.contains(field)},set:{if $0{selected.insert(field)}else{selected.remove(field)};saved=false}))};Text("未选择的字段不会覆盖目标项目。 ").font(.caption)};Section("提取限制"){ForEach(extracted.warnings,id:\.self){Text($0).font(.caption)}};Section("保存为正文排版子模板"){TextField("模板名称",text:$name);Button(saved ? "已保存":"保存模板"){let n=name,fields=selected,store=model.templates;Task{if await model.work({_ in let r=try StyleExtraction.select(extracted,fields:fields);return try store.save(name:n,kind:.typography,recipe:r)}) != nil{saved=true}}}.disabled(saved || selected.isEmpty || name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}}
    }.bookPage("提取排版模板")}
}

struct EditionGallery:View {
    let model:Workspace
    var project:Binding<ProjectDraft>?=nil
    var dirty:Binding<Bool>?=nil
    var body:some View{
        List {
            Section("用原创样书或本书查看成品"){
                ForEach(Edition.allCases,id:\.self){edition in
                    EditionRow(edition:edition,model:model,project:project,dirty:dirty)
                }
            }
        }.bookPage("整书风格库")
    }
}

private struct EditionRow:View {
    let edition:Edition
    let model:Workspace
    let project:Binding<ProjectDraft>?
    let dirty:Binding<Bool>?
    @State private var loaded:Bool?

    var body:some View {
        NavigationLink {
            EditionBrowser(model:model,initial:edition,project:project,dirty:dirty)
        } label: {
            HStack(spacing:16) {
                ZStack {
                    if let html=try? BookShowcase.thumbnail(edition),loaded != false {
                        SafePreview(html:html,navigate:{_ in},onThumbnailLoad:{loaded=$0})
                        if loaded == nil {ProgressView().tint(Color.secondary)}
                    } else {
                        Image(systemName:"book.closed").foregroundStyle(.secondary)
                    }
                }
                .frame(width:92,height:121)
                .clipShape(RoundedRectangle(cornerRadius:6))
                .allowsHitTesting(false).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:6) {
                    Text(edition.title).font(.headline)
                    Text(description(edition)).font(.subheadline).foregroundStyle(.secondary)
                    if loaded == false {
                        Text("缩略图未载入，轻点可查看成品").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.padding(.vertical,4)
        }
        .accessibilityIdentifier("edition-"+edition.rawValue+(loaded == true ? "" : "-pending"))
    }

    private func description(_ e:Edition)->String {
        switch e {
        case .serial:"分明的章号与舒展段距"
        case .song:"衬线正文与双线装饰"
        case .modern:"左对齐标题与紧凑正文"
        case .large:"放大字号与疏朗行距"
        case .paper:"暖色纸面与宽留白"
        case .notes:"引文、题注与脚注分层"
        }
    }
}

struct EditionBrowser:View {
    let model:Workspace
    let fixed:TemplateRevision?
    let prepared:ProjectDraft?
    let project:Binding<ProjectDraft>?
    let dirty:Binding<Bool>?
    @State private var selected:Edition
    @State private var layout:SourceLayout?
    @State private var bookID:UUID?
    @State private var before=false
    @State private var proof:TemplateProof?
    @State private var thumbnail:String?
    @State private var loaded:String?
    @State private var attempt=0
    @State private var failed=false
    @Environment(\.dismiss) private var dismiss
    init(model:Workspace,initial:Edition = .serial,fixed:TemplateRevision?=nil,prepared:ProjectDraft?=nil,project:Binding<ProjectDraft>?=nil,dirty:Binding<Bool>?=nil){
        self.model=model;self.fixed=fixed;self.prepared=prepared;self.project=project;self.dirty=dirty
        _selected=State(initialValue:initial)
    }
    private var key:String {
        [selected.rawValue,layout?.rawValue ?? "",bookID?.uuidString ?? "",String(before),String(attempt)].joined(separator:"/")
    }
    var body:some View{
        List{
            if prepared==nil {
                Section{
                    if fixed==nil {
                        Picker("整书风格",selection:$selected){ForEach(Edition.allCases,id:\.self){Text($0.title).tag($0)}}
                        Picker("信息页版式",selection:$layout){
                            Text("通用").tag(nil as SourceLayout?)
                            ForEach(SourceLayout.allCases,id:\.self){Text($0.title).tag(Optional($0))}
                        }
                    }
                    if project==nil {
                        Picker("预览用书",selection:$bookID){
                            Text("原创样书").tag(nil as UUID?)
                            ForEach(model.projects){p in Text(p.title).tag(Optional(p.id))}
                        }
                    }
                    Picker("对照",selection:$before){Text("原样").tag(true);Text("套用效果").tag(false)}.pickerStyle(.segmented)
                }footer:{Text("信息页由书匠设计。切换版式不会改写来源。")}
            }
            Section("实际 EPUB · 仅预览"){
                if let proof,loaded==key {
                    let publication=proof.publication
                    if let html=thumbnail {
                        SafePreview(html:html,navigate:{_ in}).id(key).frame(height:250)
                    }
                    NavigationLink{OutputPreview(publication:publication,draft:proof.draft)}
                        label:{MenuRow("浏览全部页面","book")}.accessibilityIdentifier("read-proof")
                    Text("\(proof.draft.title) · \(publication.documentCount) 个文档").font(.footnote)
                    ForEach(proof.warnings,id:\.self){Text($0)}
                    if let project,!before {
                        Button("确认应用到当前草稿"){
                            guard proof.original.matches(project.wrappedValue) else {
                                model.error="草稿已变化，请重新检查预览。";attempt+=1;return
                            }
                            project.wrappedValue=proof.draft;dirty?.wrappedValue=true;dismiss()
                        }
                    }
                }else if failed{Button("重试生成"){attempt+=1}}
                else {ProgressView("正在准备成品")}
            }
            if prepared==nil && fixed==nil {
                NavigationLink("复制到个人模板并编辑"){
                    TemplateEditor(model:model,initial:selected.template(layout:layout).recipe,name:selected.title+" 副本")
                }
            }
        }.bookPage("整书预览").task(id:key){
            let request=key,book=prepared ?? project?.wrappedValue,id=bookID,showOriginal=before
            let revision=prepared==nil ? (fixed ?? selected.template(layout:layout)):nil
            proof=nil;failed=false
            do{try await Task.sleep(for:.milliseconds(250))}catch{return}
            let value=await model.work(queueIfBusy:true){store in
                let source=try book ?? id.map{try store.read($0)}
                let preview=try store.proof(revision,book:source,before:showOriginal)
                return (preview,try? preview.publication.previewHTML(page:0,design:preview.draft.effectiveDesign))
            }
            guard !Task.isCancelled,key==request else{return}
            proof=value?.0;thumbnail=value?.1;loaded=request;failed=value==nil
        }
    }
}
