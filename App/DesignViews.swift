import SwiftUI
import UIKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import BookCore

struct PageDesignView:View {
    @Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var resetDesign=false
    var design:Binding<BookDesign> { Binding(get:{draft.design ?? BookDesign()},set:{draft.design=$0;dirty=true}) }
    var body:some View { List {
        NavigationLink { FrontPagesView(design:design,draft:draft) } label:{ MenuRow("扉页设计","doc.richtext","\(draft.design?.frontPages?.count ?? 0) 张") }
        NavigationLink { ProjectCoverStudio(design:design,draft:draft) } label:{ MenuRow("封面设计","photo",draft.design?.coverImage == nil ? "保留原封面" : "已选择图片") }
        NavigationLink { InfoPageView(design:design) } label:{ MenuRow("书籍信息页","info.circle",draft.design?.infoPage == nil ? "关闭" : "启用") }
        NavigationLink{ReviewPageView(design:design,defaultText:draft.details?.review ?? "")}label:{MenuRow("书评页","text.bubble","独立书评与收藏评论")}
        NavigationLink{CustomPagesView(design:design)}label:{MenuRow("自定义页面","plus.rectangle","添加、排序和编辑独立文字页")}
        Section { Button("恢复原书设计",role:.destructive){resetDesign=true} }
    }.bookPage("页面设计").confirmationDialog("清除本项目新增设计？",isPresented:$resetDesign,titleVisibility:.visible){Button("确认清除",role:.destructive){draft.design=nil;dirty=true};Button("取消",role:.cancel){}} }
}
struct FrontPagesView:View {
    @Binding var design:BookDesign
    var draft:ProjectDraft?=nil
    var pages:[FrontPage]{design.frontPages ?? []}
    var pageList: Binding<[FrontPage]> { Binding(get: { pages }, set: { design.frontPages = $0 }) }
    @Environment(Workspace.self) private var model
    var body:some View{List{
        Section("我的扉页"){
            if validIDs{
                ForEach(pages,id:\.pageID){p in
                    if let id=p.pageID{
                        NavigationLink{FrontPageForm(pages:pageList,original:p,draft:draft,cover:design.coverImage)}label:{MenuRow("扉页 \((pages.firstIndex{$0.pageID==id} ?? 0)+1)","doc.richtext",p.blocks.map{"\($0.count) 个组件"} ?? "旧版扉页 · 打开后转为组件")}
                        .contextMenu {
                            Button("复制扉页", systemImage: "plus.square.on.square") {
                                do { design.frontPages = try FrontPageEditing.duplicatePage(id, in: pages) }
                                catch { model.error = UserFacingError.message(error) }
                            }.disabled(pages.count >= 12)
                        }
                    }
                }.onDelete{var a=pages;a.remove(atOffsets:$0);design.frontPages=a}.onMove{var a=pages;a.move(fromOffsets:$0,toOffset:$1);design.frontPages=a}
            }else{ProgressView("迁移页面标识")}
        }
        Section("初始模板"){
            Button("起点式扉页",systemImage:"doc.richtext"){design.frontPages=pages+[.qidianPreset()]}.disabled(pages.count>=12)
            Button("七猫式扉页",systemImage:"doc.richtext"){design.frontPages=pages+[.qimaoPreset()]}.disabled(pages.count>=12)
            Button("图文典藏扉页",systemImage:"photo.on.rectangle"){design.frontPages=pages+[.illustratedPreset()]}.disabled(pages.count>=12)
        }
        Section{Button("添加空白扉页",systemImage:"plus"){var p=FrontPage();p.theme = .minimal;p.blocks=[];design.frontPages=pages+[p]}.disabled(pages.count>=12)}
    }.bookPage("扉页设计").toolbar{EditButton()}.task{if !validIDs{var seen=Set<UUID>(),a=pages;for i in a.indices{if let id=a[i].pageID,seen.insert(id).inserted{continue};let id=UUID();a[i].pageID=id;seen.insert(id)};design.frontPages=a}}}
    var validIDs:Bool{let ids=pages.compactMap(\.pageID);return ids.count==pages.count && Set(ids).count==ids.count}
}
private extension Array{subscript(safe i:Int)->Element?{indices.contains(i) ? self[i]:nil}}
struct FrontPageForm: View {
    @Binding var pages: [FrontPage]
    let original: FrontPage
    let initial: FrontPage
    let draft: ProjectDraft?
    let cover: Data?
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var context: FrontPageContext?
    @State private var working: FrontPage
    @State private var changed = false
    @State private var before = false
    @State private var applied = false
    @State private var failed = false

    init(pages: Binding<[FrontPage]>, original: FrontPage, draft: ProjectDraft? = nil, cover: Data? = nil) {
        _pages = pages; self.original = original; self.draft = draft; self.cover = cover
        var value = original
        value.enableBlocks()
        initial = value; _working = State(initialValue: value)
    }

    private var editing: Binding<FrontPage> {
        Binding(get: { working }, set: { working = $0; changed = true; before = false })
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("扉页版本", selection: $before) {
                Text("调整前").tag(true)
                Text("调整后").tag(false)
            }.pickerStyle(.segmented).padding(.horizontal).padding(.top, 8)
            FrontLivePreview(page: before ? initial : working, context: context)
            List {
                NavigationLink { FrontBlockList(page: editing, context: context) } label: {
                    MenuRow("自定义组件", "square.stack.3d.up", "\(working.blocks?.count ?? 0) 个组件")
                }
                NavigationLink { FrontPageStyleForm(page: editing, context: context) } label: {
                    MenuRow("背景设置", "photo.on.rectangle")
                }
                if failed {
                    Button("重新读取书籍资料", systemImage: "arrow.clockwise") { Task { await loadContext() } }
                        .disabled(model.busy)
                }
                Section {
                    Button("撤回本次调整") { working = initial; changed = false; before = false }
                        .disabled(!changed)
                }
            }
        }.bookPage("扉页编辑")
            .guardUnapplied(changed && !applied)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") { apply() }
                        .disabled((!changed && original.blocks != nil) || context == nil || model.busy)
                }
            }
            .task { if context == nil { await loadContext() } }
    }

    private func loadContext() async {
        failed = false
        if let draft {
            let image = cover
            let result = await model.work(queueIfBusy: true) { store in try store.frontPageContext(draft, cover: image) }
            if !Task.isCancelled { context = result; failed = result == nil }
        } else {
            var details = BookDetails()
            details.category = "奇幻"; details.listedDate = "2025-01-01"; details.serialStatus = "完结"
            context = FrontPageContext(title: "山海之间", author: "示例作者", details: details,
                                       wordCount: 2313000, cover: cover, chapterCount: 320)
        }
    }

    private func apply() {
        guard let context else { return }
        do {
            pages = try FrontPageEditing.replacing(original, with: working, in: pages, context: context)
            applied = true; dismiss()
        } catch { model.error = UserFacingError.message(error) }
    }
}
struct FrontLivePreview:View{
    let page:FrontPage
    let context:FrontPageContext?
    @State private var expanded=false
    var html:String?{
        guard page.blocks != nil,let context else{return nil}
        return try? FrontPageRenderer.preview(page,context:context)
    }
    var body:some View{
        let rendered = html
        VStack(spacing:4){
            HStack{Text("实时扉页").font(.caption).foregroundStyle(.secondary);Spacer();Button{expanded=true}label:{Image(systemName:"arrow.up.left.and.arrow.down.right").accessibilityLabel("全屏预览")}.disabled(rendered==nil)}
            if let html=rendered{SafePreview(html:html,navigate:{_ in}).id(html).modifier(BookProofHeight(regular: 220)).clipShape(RoundedRectangle(cornerRadius:8))}
            else{Text(context==nil ? "正在读取书籍资料…" : "当前设置无法预览，请检查组件").font(.caption).foregroundStyle(.secondary).frame(height:120)}
        }.padding(.horizontal).padding(.vertical,6).sheet(isPresented:$expanded){
            NavigationStack{if let html=rendered{SafePreview(html:html,navigate:{_ in}).id(html).navigationTitle("扉页预览").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){expanded=false}}}}}
        }
    }
}
struct FrontPageStyleForm:View {
    @Binding var page:FrontPage
    var context:FrontPageContext?=nil
    @Environment(Workspace.self) private var model
    @State private var importing=false
    @State private var error:String?
    var body:some View{VStack(spacing:0){
        FrontLivePreview(page:page,context:context)
        Form{
            Section("背景"){
                FrontColorSetting(title:"背景颜色",value:$page.background,fallback:"#FFFFFF")
                if let data=page.backgroundImage,let image=UIImage(data:data){Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:90)}
                Button("选择背景图片",systemImage:"photo"){model.chooseFiles(types:[.png,.jpeg],multiple:false,origin:"扉页背景"){urls in guard let url=urls.first else{return};let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}};do{select(try ImportFileAccess.read(url,limit:4*1024*1024))}catch{self.error=UserFacingError.message(error)}}}
                NavigationLink{AssetChoice(model:model,kind:.image){_,data in select(data)}}label:{MenuRow("从资源库选择","folder")}
                Button("移除背景图片",role:.destructive){page.backgroundImage=nil}.disabled(page.backgroundImage==nil)
                Picker("图片适配",selection:Binding(get:{page.backgroundFit ?? .cover},set:{page.backgroundFit=$0})){Text("完整显示").tag(FrontImageFit.contain);Text("填满裁切").tag(FrontImageFit.cover);Text("拉伸").tag(FrontImageFit.fill)}
            }
            Section("独立页边距 (%)"){
                NumberSetting(title:"上",value:$page.paddingTop,fallback:page.verticalPadding ?? 10,range:0...40,step:1)
                NumberSetting(title:"下",value:$page.paddingBottom,fallback:page.verticalPadding ?? 10,range:0...40,step:1)
                NumberSetting(title:"左",value:$page.paddingLeft,fallback:page.horizontalPadding ?? 10,range:0...40,step:1)
                NumberSetting(title:"右",value:$page.paddingRight,fallback:page.horizontalPadding ?? 10,range:0...40,step:1)
            }
        }
    }.bookPage("背景设置").assetError($error)}
    func select(_ data:Data){guard FrontPageRenderer.acceptsImage(data) else{error="请选择不超过 4 MiB 的有效 PNG/JPEG。";return};page.backgroundImage=data}
}
struct FrontBlockList:View {
    @Binding var page:FrontPage
    var context:FrontPageContext?=nil
    var blocks:[FrontBlock]{page.blocks ?? []}
    func binding(_ id:UUID)->Binding<FrontBlock>{Binding(get:{blocks.first{$0.id==id} ?? FrontBlock(.text)},set:{v in var a=blocks;if let i=a.firstIndex(where:{$0.id==id}){a[i]=v;page.blocks=a}})}
    var body:some View{VStack(spacing:0){FrontLivePreview(page:page,context:context);List{
        Section("组件 · \(blocks.count)/32"){
            ForEach(blocks){b in NavigationLink{FrontBlockEditor(block:binding(b.id),page:$page,context:context)}label:{MenuRow(b.name,b.enabled ? "square.stack":"eye.slash",b.kind.label)}.contextMenu{
                Button(b.enabled ? "隐藏":"显示"){var v=b;v.enabled.toggle();binding(b.id).wrappedValue=v}
                Button("上移组件", systemImage: "chevron.up") { move(b.id, by: -1) }
                    .disabled(blocks.first?.id == b.id)
                Button("下移组件", systemImage: "chevron.down") { move(b.id, by: 1) }
                    .disabled(blocks.last?.id == b.id)
                Button("复制组件"){guard blocks.count<32,let i=blocks.firstIndex(where:{$0.id==b.id})else{return};var a=blocks;a.insert(FrontPageEditing.duplicateBlock(b),at:i+1);page.blocks=a}.disabled(blocks.count>=32)
            }}.onDelete{var a=blocks;a.remove(atOffsets:$0);page.blocks=a}.onMove{var a=blocks;a.move(fromOffsets:$0,toOffset:$1);page.blocks=a}
        }
        NavigationLink{List{
            Section("书籍资料组件"){
                ForEach(FrontField.allCases.filter{$0 != .custom},id:\.self){field in
                    Button{guard blocks.count<32 else{return};var item=FrontBlock(.text,name:field.label,value:FrontValue(field));if field == .title{item.size=1.5;item.weight=700};page.blocks=blocks+[item]}label:{MenuRow(field.label,"plus")}.disabled(blocks.count>=32)
                }
            }
            Section("通用组件"){
                ForEach(FrontBlockKind.allCases,id:\.self){k in
                    Button{guard blocks.count<32 else{return};page.blocks=blocks+[.make(k)]}label:{MenuRow(k.label,"plus")}.disabled(blocks.count>=32)
                }
            }
        }.bookPage("添加组件")}label:{MenuRow("添加组件","plus","书名、作者、字数、文字、图片及分割线")}.disabled(blocks.count>=32)
    }}.bookPage("组件管理").toolbar{EditButton()}}
    private func move(_ id: UUID, by delta: Int) {
        if let next = try? FrontPageEditing.movingBlock(id, by: delta, in: page) { page = next }
    }
}
struct FrontBlockEditor:View {
    @Binding var block:FrontBlock
    @Binding var page:FrontPage
    var context:FrontPageContext?=nil
    @Environment(Workspace.self) private var model
    @State private var importing=false
    @State private var error:String?
    var body:some View{VStack(spacing:0){FrontLivePreview(page:page,context:context);Form{
        Section("组件"){TextField("名称",text:$block.name);Toggle("显示组件",isOn:$block.enabled)}
        switch block.kind{
        case .text,.keyValue,.seal:NavigationLink{FrontValueForm(value:$block.value,page:$page,context:context)}label:{MenuRow("内容绑定","text.cursor",block.value.field.label)};if [.text,.keyValue,.seal].contains(block.kind){NavigationLink("附加文字"){FrontValueForm(value:$block.secondary,page:$page,context:context)}}
        case .cover,.image:
            Section("图片"){
                if let data=block.image{LabeledContent("图片大小",value:ByteCountFormatter.string(fromByteCount:Int64(data.count),countStyle:.file))};Button("导入 PNG / JPEG"){model.chooseFiles(types:[.png,.jpeg],multiple:false,origin:"扉页组件图片"){urls in guard let url=urls.first else{return};let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}};do{select(try ImportFileAccess.read(url,limit:4*1024*1024))}catch{self.error=UserFacingError.message(error)}}};NavigationLink{AssetChoice(model:model,kind:.image){_,data in select(data)}}label:{MenuRow("从资源库选择","folder")};Button("移除图片",role:.destructive){block.image=nil}.disabled(block.image==nil)
                
                NavigationLink("图片替代文字"){FrontValueForm(value:$block.value,page:$page,context:context)};number("圆角 (px)",$block.radius,0...30,1);Toggle("边框",isOn:$block.border);Toggle("阴影",isOn:$block.shadow);NumberSetting(title:"固定高度 (em)",value:$block.imageHeight,fallback:10,range:1...40,step:0.5);Button("使用原图比例"){block.imageHeight=nil};Picker("图片适配",selection:Binding(get:{block.imageFit ?? .contain},set:{block.imageFit=$0})){ForEach(FrontImageFit.allCases,id:\.self){Text($0.rawValue).tag($0)}}
            }
        case .grid:Stepper("列数：\(block.columns)",value:$block.columns,in:2...4);NavigationLink{FrontGridItemsView(items:$block.items,page:$page,context:context)}label:{MenuRow("网格项目","square.grid.2x2","\(block.items.count) 项")};number("副标题字号",$block.secondarySize,0.5...2,0.05);FrontColorSetting(title:"副标题颜色",value:$block.secondaryColor,fallback:"#666666")
        case .divider:Picker("线条",selection:$block.rule){Text("实线").tag(FrontRule.solid);Text("虚线").tag(FrontRule.dashed);Text("点线").tag(FrontRule.dotted);Text("双线").tag(FrontRule.double);Text("波浪线").tag(FrontRule.wave)};NumberSetting(title:"线条粗细",value:$block.ruleThickness,fallback:1,range:0.5...12,step:0.5)
        case .spacer:number("留白高度 (em)",$block.height,0...12,0.25)
        }
        if [.text,.grid,.keyValue,.seal].contains(block.kind){Section("文字样式"){Picker("字体族",selection:$block.font){Text("衬线").tag(BodyFont.serif);Text("无衬线").tag(BodyFont.sansSerif);Text("系统").tag(BodyFont.system);Text("等宽").tag(BodyFont.monospace);Text("手写").tag(BodyFont.cursive);Text("装饰").tag(BodyFont.fantasy)};number("字号 (em)",$block.size,0.5...3,0.05);Picker("字重",selection:$block.weight){ForEach(Array(stride(from:100,through:900,by:100)),id:\.self){Text(String($0)).tag($0)}};TextField("自定义字体名称",text:Binding(get:{block.fontFamily ?? ""},set:{block.fontFamily=$0.isEmpty ? nil:$0}));NumberSetting(title:"行高",value:$block.lineHeight,fallback:1.4,range:0.8...4,step:0.1);NumberSetting(title:"字距 (em)",value:$block.letterSpacing,fallback:0,range:-0.1...1,step:0.05)}}
        Section("布局"){Picker("对齐",selection:$block.alignment){Text("左").tag(BookCore.TextAlignment.left);Text("中").tag(BookCore.TextAlignment.center);Text("右").tag(BookCore.TextAlignment.right)};number("宽度 (%)",$block.width,10...100,1);number("上间距 (em)",$block.top,0...12,0.1);number("下间距 (em)",$block.bottom,0...12,0.1);FrontColorSetting(title:"组件颜色",value:$block.color,fallback:"#252525")
            Picker("组件位置",selection:Binding(get:{block.placement ?? block.alignment},set:{block.placement=$0})){Text("左").tag(BookCore.TextAlignment.left);Text("中").tag(BookCore.TextAlignment.center);Text("右").tag(BookCore.TextAlignment.right)}
            NumberSetting(title:"左外距 (em)",value:$block.left,fallback:0,range:0...8,step:0.1)
            NumberSetting(title:"右外距 (em)",value:$block.right,fallback:0,range:0...8,step:0.1)
            Button("恢复自动水平定位"){block.left=nil;block.right=nil}
            NumberSetting(title:"内边距 (em)",value:$block.padding,fallback:0,range:0...4,step:0.1)
            FrontColorSetting(title:"组件背景",value:$block.fill,fallback:"#FFFFFF")
            number("背景圆角 (px)",$block.radius,0...30,1)
        }
        Section("高级"){NavigationLink{FrontBlockCodeEditor(block:$block,page:$page,context:context)}label:{MenuRow("代码自定义","chevron.left.forwardslash.chevron.right","JSON 定义 · 可视化设置双向同步")}}
    }}.bookPage(block.name).assetError($error)}
    func select(_ data:Data){guard FrontPageRenderer.acceptsImage(data) else{error="请选择不超过 4 MiB、1600 万像素的 PNG/JPEG。";return};block.image=data}
    func number(_ title:String,_ value:Binding<Double>,_ range:ClosedRange<Double>,_ step:Double)->some View{NumberSetting(title:title,value:Binding(get:{Optional(value.wrappedValue)},set:{if let v=$0{value.wrappedValue=v}}),fallback:range.lowerBound,range:range,step:step)}
}
struct FrontBlockCodeEditor:View{
    @Binding var block:FrontBlock
    @Binding var page:FrontPage
    var context:FrontPageContext?=nil
    @State private var code=""
    @State private var error:String?
    @State private var initialized=false
    var candidate:FrontBlock?{try? FrontPageRenderer.component(from:code,replacing:block)}
    var previewPage:FrontPage{
        var p=page
        if let candidate,let i=p.blocks?.firstIndex(where:{$0.id==block.id}){p.blocks?[i]=candidate}
        return p
    }
    var body:some View{VStack(spacing:0){
        FrontLivePreview(page:previewPage,context:context)
        Form{
            Section("组件代码 (JSON)"){
                TextEditor(text:$code).font(.system(.caption,design:.monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled().frame(minHeight:240)
                if let error{Text(error).foregroundStyle(.red).font(.caption)}
                if initialized && candidate==nil{Text("代码暂时无效，预览保留已应用的组件。").foregroundStyle(.secondary).font(.caption)}
                Button("还原当前组件代码"){load()}
                Button("应用代码"){apply()}.disabled(candidate==nil)
            }
        }
    }.bookPage("代码自定义").task{if !initialized{load();initialized=true}}}
    func load(){do{code=try FrontPageRenderer.componentCode(block);error=nil}catch{self.error=String(describing:error)}}
    func apply(){do{
        let next=try FrontPageRenderer.component(from:code,replacing:block)
        var p=page
        guard let i=p.blocks?.firstIndex(where:{$0.id==block.id})else{return}
        p.blocks?[i]=next
        _=try FrontPageRenderer.preview(p,context:context ?? FrontPageContext(title:"书名",author:"作者"))
        block=next;load()
    }catch{self.error="代码未应用："+String(describing:error)}}
}
struct FrontValueForm:View {
    @Binding var value:FrontValue
    @Binding var page:FrontPage
    var context:FrontPageContext?
    var body:some View{VStack(spacing:0){
        FrontLivePreview(page:page,context:context)
        Form{
            Picker("数据来源",selection:$value.field){ForEach(FrontField.allCases,id:\.self){Text($0.label).tag($0)}}
            if value.field == .custom{TextEditor(text:$value.text).frame(minHeight:120)}
            else if let context{LabeledContent("当前书籍资料",value:context.displayValue(value.field).isEmpty ? "未填写":context.displayValue(value.field))}
            TextField("前缀",text:$value.prefix);TextField("后缀",text:$value.suffix)
        }
    }.bookPage("内容绑定")}
}
struct FrontGridItemsView:View {
    @Binding var items:[FrontGridItem]
    @Binding var page:FrontPage
    var context:FrontPageContext?=nil
    func binding(_ id:UUID)->Binding<FrontGridItem>{Binding(get:{items.first{$0.id==id} ?? FrontGridItem()},set:{v in if let i=items.firstIndex(where:{$0.id==id}){items[i]=v}})}
    var body:some View{VStack(spacing:0){FrontLivePreview(page:page,context:context);List{
        ForEach(items){e in NavigationLink{FrontGridItemEditor(item:binding(e.id),page:$page,context:context)}label:{MenuRow(e.value.field == .custom ? (e.value.text.isEmpty ? "自定义项目":e.value.text):e.value.field.label,"square",e.caption.field == .custom ? e.caption.text:e.caption.field.label)}}.onDelete{items.remove(atOffsets:$0)}.onMove{items.move(fromOffsets:$0,toOffset:$1)}
        Button("添加信息项",systemImage:"plus"){items.append(FrontGridItem())}.disabled(items.count>=12)
    }}.bookPage("信息网格").toolbar{EditButton()}}
}
struct FrontGridItemEditor:View{
    @Binding var item:FrontGridItem
    @Binding var page:FrontPage
    var context:FrontPageContext?
    var body:some View{VStack(spacing:0){FrontLivePreview(page:page,context:context);Form{
        NavigationLink("主值"){FrontValueForm(value:$item.value,page:$page,context:context)}
        NavigationLink("副标题"){FrontValueForm(value:$item.caption,page:$page,context:context)}
        NumberSetting(title:"主值字号",value:$item.size,fallback:1,range:0.5...3,step:0.05)
        NumberSetting(title:"副标题字号",value:$item.captionSize,fallback:0.75,range:0.5...2,step:0.05)
        NumberSetting(title:"主副标题间距",value:$item.gap,fallback:0,range:0...4,step:0.1)
        FrontColorSetting(title:"主值颜色",value:$item.color,fallback:"#252525")
        FrontColorSetting(title:"副标题颜色",value:$item.captionColor,fallback:"#777777")
        Picker("对齐",selection:Binding(get:{item.alignment ?? .center},set:{item.alignment=$0})){Text("左").tag(BookCore.TextAlignment.left);Text("中").tag(BookCore.TextAlignment.center);Text("右").tag(BookCore.TextAlignment.right)}
        Picker("字重",selection:Binding(get:{item.weight ?? 400},set:{item.weight=$0})){ForEach(Array(stride(from:100,through:900,by:100)),id:\.self){Text(String($0)).tag($0)}}
        Picker("字体",selection:Binding(get:{item.font ?? .sansSerif},set:{item.font=$0})){Text("无衬线").tag(BodyFont.sansSerif);Text("衬线").tag(BodyFont.serif);Text("系统").tag(BodyFont.system);Text("等宽").tag(BodyFont.monospace);Text("手写").tag(BodyFont.cursive)}
    }}.bookPage("信息项")}
}
struct FrontColorSetting:View{
    let title:String
    @Binding var value:String?
    let fallback:String
    var body:some View{ColorPicker(title,selection:Binding(get:{let n=UInt32((value ?? fallback).dropFirst(),radix:16) ?? 0x252525;return Color(red:Double((n>>16)&255)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255)},set:{c in var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;if UIColor(c).getRed(&r,green:&g,blue:&b,alpha:&a){value=String(format:"#%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))}}),supportsOpacity:false);if value != nil{Button("恢复"+title){value=nil}}}
}
struct CoverView:View {
    @Environment(Workspace.self) private var model
    @Binding var design:BookDesign
    var originalCover:Data?=nil
    var title: String = ""
    var author: String = ""
    @State private var photo:PhotosPickerItem?
    var body:some View{List{
        if let data=design.coverImage ?? originalCover,let image=UIImage(data:data){
            Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:230).frame(maxWidth:.infinity)
            NavigationLink{CoverCropStudio(design:$design,source:data)}label:{PrimaryMenuRow("裁切与旋转","crop.rotate","调整封面比例及构图",expanded:true)}
        }
        Section {
            NavigationLink { CoverCompositionStudio(design: $design, source: design.coverImage ?? originalCover, title: title, author: author) } label: { PrimaryMenuRow("图文封面设计", "square.on.square", "背景、书名及文字图层", expanded: true) }
        }
        Section{
            PhotosPicker(selection:$photo,matching:.images){Label("从相册导入",systemImage:"photo.on.rectangle")}
            Button("从文件导入",systemImage:"folder"){model.chooseFiles(types:[.image],multiple:false,origin:"封面"){urls in
                guard let url=urls.first else{return};let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}}
                do{try select(ImportFileAccess.read(url,limit:16*1024*1024))}catch{model.error=UserFacingError.message(error)}
            }}
            NavigationLink{AssetChoice(model:model,kind:.image){_,data in do{try select(data)}catch{model.error=UserFacingError.message(error)}}}label:{MenuRow("从资源库选择","folder")}
            NavigationLink{List(model.projects){book in Button{Task{
                if let data=await model.work(queueIfBusy:true,{store in guard let data=try store.coverData(book) else{throw BookError.invalid("该书没有封面")};return data}){do{try select(data)}catch{model.error=UserFacingError.message(error)}}
            }}label:{LibraryBookRow(draft:book,store:model.store)}}.bookPage("提取书籍封面")}label:{MenuRow("从书库提取封面","books.vertical")}
            Button("使用原书封面",role:.destructive){design.coverImage=nil;design.savedCoverComposition=nil}.disabled(design.coverImage==nil)
        }
    }.bookPage("封面设计").onChange(of:photo){_,item in guard let item else{return};Task{defer{photo=nil};do{guard let data=try await item.loadTransferable(type:Data.self) else{throw BookError.invalid("image")};try select(data)}catch{model.error=UserFacingError.message(error)}}}}
    func select(_ data:Data)throws{design.coverImage=try CoverImageImport.normalized(data);design.savedCoverComposition=nil}
}
enum CoverImageImport{
    static func normalized(_ data:Data)throws->Data{
        guard data.count<=32*1024*1024,let source=CGImageSourceCreateWithData(data as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],let w=props[kCGImagePropertyPixelWidth] as? NSNumber,let h=props[kCGImagePropertyPixelHeight] as? NSNumber,w.doubleValue>0,h.doubleValue>0,w.doubleValue*h.doubleValue<=80_000_000 else{throw BookError.invalid("cover image")}
        if FrontPageRenderer.acceptsImage(data){return data}
        guard let image=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1800] as CFDictionary),let result=UIImage(cgImage:image).jpegData(compressionQuality:0.82),FrontPageRenderer.acceptsImage(result) else{throw BookError.invalid("cover image")}
        return result
    }
}
struct InfoPageView:View {
    @Binding var design:BookDesign
    var items:[InfoItem]{design.infoPage?.items ?? []}
    func binding(_ id:UUID)->Binding<InfoItem>{Binding(get:{items.first{$0.id==id} ?? InfoItem(.custom)},set:{v in if let i=items.firstIndex(where:{$0.id==id}){design.infoPage?.items?[i]=v}})}
    var body:some View{List{
        Toggle("生成信息页",isOn:Binding(get:{design.infoPage != nil},set:{design.infoPage=$0 ? .editable():nil}))
        if design.infoPage != nil{
            Section("显示项目"){
                ForEach(items){item in NavigationLink{InfoItemEditor(item:binding(item.id))}label:{MenuRow(item.label,"text.alignleft")}}
                .onDelete{var a=items;a.remove(atOffsets:$0);design.infoPage?.items=a}
                .onMove{var a=items;a.move(fromOffsets:$0,toOffset:$1);design.infoPage?.items=a}
            }
            NavigationLink{List(InfoField.allCases,id:\.self){field in Button{design.infoPage?.items=items+[InfoItem(field)]}label:{MenuRow(field.label,"plus")}.disabled(items.count>=64)}.bookPage("添加信息")}label:{MenuRow("添加信息","plus")}
        }
    }.bookPage("书籍信息页").toolbar{EditButton()}.task{if design.infoPage?.items==nil{design.infoPage?.enableItems()}}}
}
struct InfoItemEditor:View{
    @Binding var item:InfoItem
    var body:some View{Form{
        Picker("数据来源",selection:$item.field){ForEach(InfoField.allCases,id:\.self){Text($0.label).tag($0)}}
        TextField("显示名称",text:$item.label)
        Toggle("自定义内容",isOn:Binding(get:{item.overrideText != nil || item.field == .custom},set:{item.overrideText=$0 ? (item.overrideText ?? ""):nil})).disabled(item.field == .custom)
        if item.overrideText != nil || item.field == .custom{TextEditor(text:Binding(get:{item.overrideText ?? ""},set:{item.overrideText=$0})).frame(minHeight:120)}
        else{TextField("缺少资料时显示",text:$item.fallback)}
    }.bookPage("信息编辑")}
}
struct TypographyLiveSample:View{
    let style:Typography
    var design:BookDesign=BookDesign()
    @State private var expanded=false
    private var sample:String?{
        var d=design;d.typography=style
        let text=Array(repeating:"清晨的光穿过窗帘，落在书桌上。翻开书页，远方的故事随文字缓缓展开。风吹过街道，行人渐渐多了起来。每一段文字都有自己的节奏，留白让阅读更从容。\n",count:16).joined(separator:"\n")
        return try? PreviewRenderer.typographySample(title:"第一章 · 晨光",text:text,design:d)
    }
    var body:some View{VStack(spacing:4){
        if let sample{SafePreview(html:sample,navigate:{_ in}).id(sample).frame(height:165).clipShape(RoundedRectangle(cornerRadius:8))}
        else{Text("当前样式暂时无法预览").font(.caption).foregroundStyle(.secondary)}
        Button("全屏阅读预览",systemImage:"iphone"){expanded=true}.font(.caption).disabled(sample==nil)
    }.padding(.horizontal).padding(.vertical,5).sheet(isPresented:$expanded){NavigationStack{if let sample{SafePreview(html:sample,navigate:{_ in}).navigationTitle("手机阅读预览").navigationBarTitleDisplayMode(.inline).toolbar{ToolbarItem(placement:.confirmationAction){Button("完成"){expanded=false}}}}}}}
}
struct TypographyView:View {
    @Environment(Workspace.self) private var model
    @Binding var draft:ProjectDraft;@Binding var dirty:Bool
    var style:Binding<Typography> { Binding(get:{draft.design?.typography ?? model.preferences.typography},set:{v in var d=draft.design ?? BookDesign();d.typography=v;draft.design=d;dirty=true}) }
    var design:Binding<BookDesign>{Binding(get:{draft.design ?? BookDesign()},set:{draft.design=$0;dirty=true})}
    var body:some View { List {
        Section{NavigationLink{QuickTypographyStudio(draft:$draft,dirty:$dirty,initial:style.wrappedValue)}label:{PrimaryMenuRow("可视化排版","textformat.size","边看正文边调整字号、行距、段距和配色",expanded:true)}}
        NavigationLink { ReadingStudio(style:style,font:design.wrappedValue.fontData) } label:{MenuRow("整书风格与图文","book.pages")}
        NavigationLink { FontView(style:style,design:design) } label:{MenuRow("正文字体","textformat.size","字体、字号、字重、字距")}
        NavigationLink { ParagraphView(style:style,design:design.wrappedValue) } label:{MenuRow("段落样式","text.alignleft","缩进、行距、段距")}
        NavigationLink { HeadingView(style:style,design:design.wrappedValue) } label:{MenuRow("章节标题","textformat.alt","字号、对齐")}
        NavigationLink { LayoutView(style:style,design:design.wrappedValue) } label:{MenuRow("页面布局","rectangle.inset.filled","边距、颜色、脚注")}
    }.bookPage("排版设计") }
}

private struct QuickTypographyStudio:View {
    @Environment(Workspace.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Binding var draft:ProjectDraft
    @Binding var dirty:Bool
    @State private var style:Typography
    private let initial:Typography
    @State private var chapters: [VisualChapter] = []
    @State private var chapterID = 0
    @State private var sourceChapterID: Int?
    @State private var source: VisualTypographySource?
    @State private var rendered: String?
    @State private var failed = false
    @State private var before = false
    @State private var choosingChapter = false
    @State private var expanded = false
    @State private var refreshToken = 0
    @State private var selected="正文"
    @State private var applying=false
    init(draft:Binding<ProjectDraft>,dirty:Binding<Bool>,initial:Typography){
        _draft=draft;_dirty=dirty;_style=State(initialValue:initial);self.initial=initial
    }
    var changed:Bool{
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return (try? encoder.encode(style)) != (try? encoder.encode(initial))
    }
    private var proofKey: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let selectedStyle = before ? initial : style
        let key = (try? encoder.encode(selectedStyle))?.base64EncodedString() ?? "invalid"
        return "\(source?.id.uuidString ?? ""):\(chapterID):\(before):\(key):\(refreshToken)"
    }
    var body:some View{VStack(spacing:0){
        HStack {
            Button {
                choosingChapter = true
            } label: {
                Label(chapters.first(where: { $0.id == chapterID })?.title ?? "选择章节", systemImage: "list.bullet")
                    .lineLimit(1)
            }.disabled(chapters.isEmpty || applying)
            Spacer()
            Button("全屏", systemImage: "arrow.up.left.and.arrow.down.right") { expanded = true }
                .labelStyle(.iconOnly).disabled(rendered == nil)
        }.padding(.horizontal).padding(.vertical, 5)
        Picker("排版版本", selection: $before) {
            Text("调整前").tag(true); Text("调整后").tag(false)
        }.pickerStyle(.segmented).padding(.horizontal)
        if let html = rendered {
            SafePreview(html: html, navigate: { _ in }).id(html)
                .modifier(BookProofHeight(regular: 220))
                .accessibilityLabel("真实章节排版预览")
        } else if failed {
            ContentUnavailableView("章节暂时无法预览", systemImage: "book").frame(height: 170)
        } else {
            ProgressView("读取正文排版").frame(height: 170)
        }
        if failed {
            Button("重新读取", systemImage: "arrow.clockwise") {
                refreshToken += 1
                Task { await loadSource() }
            }.font(.caption)
        }
        Text(source?.isEPUB == true ? "安全预览 · 原书 CSS 未完全还原" : "正文预览 · 最多 30,000 字符")
            .font(.caption2).foregroundStyle(.secondary).padding(.vertical, 5)
        Picker("调整项目",selection:$selected){ForEach(["正文","段落","标题","配色"],id:\.self){Text($0).tag($0)}}.pickerStyle(.segmented).padding(.horizontal)
        Form{
            switch selected{
            case "正文":
                Picker("字体",selection:Binding(get:{style.font ?? .serif},set:{style.font=$0})){
                    Text("衬线").tag(BodyFont.serif);Text("无衬线").tag(BodyFont.sansSerif);Text("系统").tag(BodyFont.system);Text("等宽").tag(BodyFont.monospace)
                    if draft.design?.fontData != nil{Text("导入字体").tag(BodyFont.embedded)}
                    Text("手写").tag(BodyFont.cursive);Text("装饰").tag(BodyFont.fantasy)
                }
                NumberSetting(title:"字号",value:$style.sizeEm,fallback:1,range:0.5...3,step:0.05)
                NumberSetting(title:"字距",value:$style.letterSpacingEm,fallback:0,range:-0.1...0.5,step:0.01)
                NumberSetting(title:"统一页边距",value:$style.marginEm,fallback:1,range:0...4,step:0.25)
                if [style.marginTop,style.marginBottom,style.marginLeft,style.marginRight].contains(where:{$0 != nil}){
                    Button("统一四边边距"){style.marginTop=nil;style.marginBottom=nil;style.marginLeft=nil;style.marginRight=nil}
                }
            case "段落":
                NumberSetting(title:"行距",value:$style.lineHeight,fallback:1.8,range:1...3,step:0.1)
                NumberSetting(title:"段间距",value:$style.paragraphSpacing,fallback:0.6,range:0...4,step:0.1)
                NumberSetting(title:"首行缩进",value:$style.indent,fallback:2,range:0...8,step:0.25)
                AlignmentPicker(title:"正文对齐",value:$style.alignment,fallback:.justify)
            case "标题":
                NumberSetting(title:"标题字号",value:$style.headingSizeEm,fallback:1.2,range:0.7...3,step:0.05)
                AlignmentPicker(title:"标题对齐",value:$style.headingAlignment,fallback:.center)
                NumberSetting(title:"标题下间距",value:$style.headingAfter,fallback:1,range:0...8,step:0.1)
                FrontColorSetting(title:"标题颜色",value:$style.headingColor,fallback:"#222222")
            default:
                FrontColorSetting(title:"正文颜色",value:$style.foreground,fallback:"#222222")
                FrontColorSetting(title:"背景颜色",value:$style.background,fallback:"#FFFFFF")
                Button("纸白"){style.foreground="#222222";style.background="#FFFFFF"}
                Button("暖纸"){style.foreground="#493829";style.background="#F5EAD6"}
                Button("夜读"){style.foreground="#E5E5E5";style.background="#202124"}
            }
            Section{Button("撤回本次调整"){style=initial}.disabled(!changed)}
        }
    }.bookPage("可视化排版").guardUnapplied(changed && !applying)
        .toolbar{Button("应用"){apply()}.disabled(!changed || applying || model.busy || source == nil)}
        .task {
            let d = draft
            if let result = await model.work(queueIfBusy: true, { try $0.visualChapters(d) }), !Task.isCancelled {
                chapters = result
                if result.isEmpty { failed = true }
            } else if !Task.isCancelled { failed = true }
        }
        .task(id: chapterID) { await loadSource() }
        .task(id: proofKey) {
            guard let source, sourceChapterID == chapterID else { return }
            rendered = nil; failed = false
            var design = draft.effectiveDesign ?? BookDesign()
            design.typography = before ? initial : style
            let snapshot = design
            do {
                try await Task.sleep(for: .milliseconds(150))
                let worker = Task.detached(priority: .userInitiated) { try source.render(design: snapshot) }
                let html = try await withTaskCancellationHandler(operation: { try await worker.value }, onCancel: { worker.cancel() })
                if !Task.isCancelled { rendered = html }
            } catch { if !Task.isCancelled { failed = true } }
        }
        .sheet(isPresented: $choosingChapter) {
            NavigationStack {
                TypographyChapterPicker(chapters: chapters, selected: chapterID) { id in
                    chapterID = id; choosingChapter = false
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { choosingChapter = false } } }
            }
        }
        .sheet(isPresented: $expanded) {
            NavigationStack {
                if let html = rendered {
                    SafePreview(html: html, navigate: { _ in }).id(html)
                        .navigationTitle(before ? "调整前" : "调整后").navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { expanded = false } } }
                }
            }
        }
    }
    private func loadSource() async {
        source = nil; sourceChapterID = nil; rendered = nil; failed = false
        let d = draft, index = chapterID
        let result = await model.work(queueIfBusy: true) { try $0.visualTypographySource(d, chapter: index) }
        guard !Task.isCancelled, index == chapterID else { return }
        source = result; sourceChapterID = result == nil ? nil : index; failed = result == nil
    }
    private func apply(){
        let d = draft, selectedStyle = style
        applying=true
        Task{
            if let next=await model.work({try $0.checkpointVisualTypography(d, style: selectedStyle)}){
                draft=next;dirty=true;dismiss()
            }else{applying=false}
        }
    }

}

struct NumberSetting:View {
    let title:String;@Binding var value:Double?;let fallback:Double;let range:ClosedRange<Double>;let step:Double
    var body:some View {
        Stepper(value:Binding(get:{min(range.upperBound,max(range.lowerBound,value ?? fallback))},set:{value=$0}),in:range,step:step){
            HStack{Text(title);Spacer();Text(String(format:"%.2f",value ?? fallback)).monospacedDigit().foregroundStyle(.secondary)}
        }.accessibilityLabel(title).accessibilityValue(String(format:"%.2f",value ?? fallback))
        .contextMenu{Button("恢复默认",systemImage:"arrow.counterclockwise"){value=nil}}
    }
}
struct FontView:View {
    @Environment(Workspace.self) private var model
    @Binding var style:Typography;@Binding var design:BookDesign;@State private var importing=false;@State private var error:String?
    var body:some View { VStack(spacing:0){TypographyLiveSample(style:style,design:design);Form { Section("字体") { Picker("字体族",selection:Binding(get:{style.font ?? .serif},set:{style.font=$0})){Text("衬线").tag(BodyFont.serif);Text("无衬线").tag(BodyFont.sansSerif);Text("等宽").tag(BodyFont.monospace);Text("手写").tag(BodyFont.cursive);Text("装饰").tag(BodyFont.fantasy);Text("系统").tag(BodyFont.system);if design.fontData != nil {Text("嵌入字体").tag(BodyFont.embedded)}};NumberSetting(title:"字号 (em)",value:$style.sizeEm,fallback:1,range:0.5...3,step:0.05);Picker("字重",selection:Binding(get:{style.weight ?? 400},set:{style.weight=$0})){ForEach(Array(stride(from:100,through:900,by:100)),id:\.self){Text("\($0)").tag($0)}};NumberSetting(title:"字距 (em)",value:$style.letterSpacingEm,fallback:0,range:-0.1...0.5,step:0.01) };Section("嵌入字体") { Button("导入 TTF / OTF / WOFF2"){model.chooseFiles(types:["ttf","otf","woff2"].compactMap{UTType(filenameExtension:$0)} + [.data],multiple:false,origin:"嵌入字体"){urls in guard let url=urls.first else{return};let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}};do{let asset=try model.assets.add(url);let data=try model.assets.bytes(asset);try EmbeddedFont.check(data);design.fontData=data;style.font = .embedded}catch{model.error=UserFacingError.message(error)}}};NavigationLink{AssetChoice(model:model,kind:.font){_,data in do{try EmbeddedFont.check(data);design.fontData=data;style.font = .embedded}catch{model.error="字体文件损坏或不支持嵌入，请换用其他字体。"}}}label:{MenuRow("从资源库选择","folder")};if design.fontData != nil {Button("移除字体",role:.destructive){design.fontData=nil;style.font = .serif;if style.headingFont == .embedded{style.headingFont=nil}}} } }}.bookPage("正文字体").assetError($error) }
}
struct ParagraphView:View {
    @Binding var style:Typography
    var design:BookDesign=BookDesign()
    var body:some View {VStack(spacing:0){TypographyLiveSample(style:style,design:design);Form{
        Section("段落"){NumberSetting(title:"首行缩进 (em)",value:$style.indent,fallback:2,range:0...8,step:0.25);NumberSetting(title:"行距",value:$style.lineHeight,fallback:1.8,range:1...3,step:0.1);NumberSetting(title:"段前 (em)",value:$style.paragraphBefore,fallback:0,range:0...8,step:0.1);NumberSetting(title:"段后 (em)",value:$style.paragraphSpacing,fallback:0.6,range:0...4,step:0.1);NumberSetting(title:"段左 (em)",value:$style.paragraphLeft,fallback:0,range:0...8,step:0.1);NumberSetting(title:"段右 (em)",value:$style.paragraphRight,fallback:0,range:0...8,step:0.1);AlignmentPicker(title:"正文对齐",value:$style.alignment,fallback:.justify)}
        Section("英文排版"){Toggle("连字符断词",isOn:Binding(get:{style.hyphenation ?? false},set:{style.hyphenation=$0}));Toggle("长单词换行",isOn:Binding(get:{style.wrapLongWords ?? false},set:{style.wrapLongWords=$0}))}
        Button("恢复默认段落参数"){style.indent=nil;style.lineHeight=nil;style.paragraphBefore=nil;style.paragraphSpacing=nil;style.paragraphLeft=nil;style.paragraphRight=nil;style.alignment=nil;style.hyphenation=nil;style.wrapLongWords=nil}
    }}.bookPage("段落样式")}
}
struct AlignmentPicker:View {
    let title:String;@Binding var value:BookCore.TextAlignment?;let fallback:BookCore.TextAlignment
    var body:some View{Picker(title,selection:Binding(get:{value ?? fallback},set:{value=$0})){Text("居左").tag(BookCore.TextAlignment.left);Text("居中").tag(BookCore.TextAlignment.center);Text("居右").tag(BookCore.TextAlignment.right);Text("两端").tag(BookCore.TextAlignment.justify)}}
}
struct HeadingView:View {
    @Binding var style:Typography
    var design:BookDesign=BookDesign()
    var body:some View{VStack(spacing:0){TypographyLiveSample(style:style,design:design);Form{
        Section("字体与颜色"){
            Picker("标题字体",selection:$style.headingFont){Text("跟随正文").tag(nil as BodyFont?);Text("衬线").tag(Optional(BodyFont.serif));Text("无衬线").tag(Optional(BodyFont.sansSerif));Text("等宽").tag(Optional(BodyFont.monospace));Text("手写").tag(Optional(BodyFont.cursive));Text("装饰").tag(Optional(BodyFont.fantasy));Text("系统").tag(Optional(BodyFont.system));Text("使用已嵌入字体").tag(Optional(BodyFont.embedded))}
            NumberSetting(title:"标题字号 (em)",value:$style.headingSizeEm,fallback:1.2,range:0.7...3,step:0.05)
            Picker("标题字重",selection:Binding(get:{style.headingWeight ?? 700},set:{style.headingWeight=$0})){ForEach(Array(stride(from:100,through:900,by:100)),id:\.self){Text(String($0)).tag($0)}}
            FrontColorSetting(title:"标题颜色",value:$style.headingColor,fallback:"#222222")
            NumberSetting(title:"标题字距 (em)",value:$style.headingLetterSpacing,fallback:0,range:-0.1...0.5,step:0.01)
        }
        Section("布局"){AlignmentPicker(title:"标题对齐",value:$style.headingAlignment,fallback:.center);NumberSetting(title:"标题行距",value:$style.headingLineHeight,fallback:1.2,range:1...3,step:0.1);NumberSetting(title:"标题上间距 (em)",value:$style.headingBefore,fallback:1,range:0...8,step:0.1);NumberSetting(title:"标题下间距 (em)",value:$style.headingAfter,fallback:1,range:0...8,step:0.1);Toggle("尽量与下一段同页",isOn:Binding(get:{style.headingKeepNext ?? false},set:{style.headingKeepNext=$0}))}
        Button("恢复标题默认"){style.headingFont=nil;style.headingSizeEm=nil;style.headingWeight=nil;style.headingColor=nil;style.headingAlignment=nil;style.headingBefore=nil;style.headingAfter=nil;style.headingLetterSpacing=nil;style.headingLineHeight=nil;style.headingKeepNext=nil}
    }}.bookPage("章节标题")}
}
struct LayoutView:View {
    @Binding var style:Typography
    var design:BookDesign=BookDesign()
    var body:some View{VStack(spacing:0){TypographyLiveSample(style:style,design:design);Form{
        Section("正文安全边距 (em)"){NumberSetting(title:"统一边距",value:$style.marginEm,fallback:1,range:0...4,step:0.25);NumberSetting(title:"上边距",value:$style.marginTop,fallback:style.marginEm ?? 1,range:0...8,step:0.1);NumberSetting(title:"下边距",value:$style.marginBottom,fallback:style.marginEm ?? 1,range:0...8,step:0.1);NumberSetting(title:"左边距",value:$style.marginLeft,fallback:style.marginEm ?? 1,range:0...8,step:0.1);NumberSetting(title:"右边距",value:$style.marginRight,fallback:style.marginEm ?? 1,range:0...8,step:0.1)}
        Section("分页偏好"){Picker("单页 / 双页",selection:$style.pageSpread){Text("保留原书").tag(nil as String?);Text("自动").tag(Optional("auto"));Text("单页").tag(Optional("none"));Text("双页").tag(Optional("both"))}
            Stepper("页顶至少 \(style.widows ?? 2) 行",value:Binding(get:{style.widows ?? 2},set:{style.widows=$0}),in:1...5)
            Stepper("页底至少 \(style.orphans ?? 2) 行",value:Binding(get:{style.orphans ?? 2},set:{style.orphans=$0}),in:1...5)

        }
        Section("书匠预览页眉与页脚"){
            NavigationLink{FurnitureEditor(title:"页眉",config:$style.previewHeader)}label:{MenuRow("页眉","rectangle.topthird.inset.filled","左右及居中内容、字体与间距")}
            NavigationLink{FurnitureEditor(title:"页脚",config:$style.previewFooter)}label:{MenuRow("页脚","rectangle.bottomthird.inset.filled","左右及居中内容、字体与间距")}
            
        }
        NavigationLink{TypographyColors(style:$style)}label:{MenuRow("颜色","paintpalette","正文及背景配色")}
        Picker("脚注样式",selection:Binding(get:{style.notes ?? .preserve},set:{style.notes=$0})){Text("保留").tag(NoteStyle.preserve);Text("低调").tag(NoteStyle.subtle)}
        Picker("评论样式",selection:Binding(get:{style.comments ?? .preserve},set:{style.comments=$0})){Text("保留").tag(NoteStyle.preserve);Text("统一").tag(NoteStyle.subtle)}
        Button("恢复页面默认"){style.marginEm=nil;style.marginTop=nil;style.marginBottom=nil;style.marginLeft=nil;style.marginRight=nil;style.pageSpread=nil;style.widows=nil;style.orphans=nil}
    }}.bookPage("页面布局")}
}
struct FurnitureEditor:View {
    let title:String
    @Binding var config:PageFurniture?
    var value:Binding<PageFurniture>{Binding(get:{config ?? PageFurniture()},set:{config=$0})}
    var body:some View{Form{
        Toggle("显示"+title,isOn:Binding(get:{config != nil},set:{config=$0 ? PageFurniture():nil}))
        if config != nil {
            Section("内容"){picker("左侧",value.left);picker("中间",value.center);picker("右侧",value.right);TextField("自定义文字",text:value.custom)}
            Section("字体"){Picker("字体",selection:value.font){Text("系统默认").tag(nil as BodyFont?);Text("衬线").tag(Optional(BodyFont.serif));Text("无衬线").tag(Optional(BodyFont.sansSerif));Text("等宽").tag(Optional(BodyFont.monospace))}
                NumberSetting(title:"字号 (pt)",value:value.size,fallback:12,range:8...24,step:1)}
            Section("边距 (pt)"){NumberSetting(title:"上",value:value.top,fallback:6,range:0...40,step:1);NumberSetting(title:"下",value:value.bottom,fallback:6,range:0...40,step:1);NumberSetting(title:"左",value:value.leading,fallback:16,range:0...40,step:1);NumberSetting(title:"右",value:value.trailing,fallback:16,range:0...40,step:1)}
        }
    }.bookPage(title)}
    func picker(_ label:String,_ selection:Binding<PageLabel>)->some View{Picker(label,selection:selection){ForEach(PageLabel.allCases,id:\.self){Text($0.label).tag($0)}}}
}
struct TypographyColors:View {
    @Binding var style:Typography
    var body:some View{Form{FrontColorSetting(title:"正文颜色",value:$style.foreground,fallback:"#222222");FrontColorSetting(title:"背景颜色",value:$style.background,fallback:"#FFFFFF");Button("恢复默认颜色"){style.foreground=nil;style.background=nil}}.bookPage("颜色")}
}
struct ReviewPageView:View {
    @Binding var design:BookDesign;let defaultText:String
    var body:some View{Form{Toggle("生成独立书评页",isOn:Binding(get:{design.reviewPage != nil},set:{design.reviewPage=$0 ? defaultText:nil}));if design.reviewPage != nil{TextEditor(text:Binding(get:{design.reviewPage ?? ""},set:{design.reviewPage=$0})).frame(minHeight:240)}}.bookPage("书评页")}
}
struct CustomPagesView:View {
    @Binding var design:BookDesign
    var pages:[CustomBookPage]{design.customPages ?? []}
    var body:some View{List{
        ForEach(pages.indices,id:\.self){i in NavigationLink{CustomPageForm(page:Binding(get:{pages[safe:i] ?? CustomBookPage()},set:{v in var p=pages;if p.indices.contains(i){p[i]=v;design.customPages=p}}))}label:{MenuRow(pages[i].title,"doc.richtext")}}.onDelete{indices in var p=pages;p.remove(atOffsets:indices);design.customPages=p}.onMove{from,to in var p=pages;p.move(fromOffsets:from,toOffset:to);design.customPages=p}
        Button("添加自定义页",systemImage:"plus"){design.customPages=pages+[CustomBookPage()]}.disabled(pages.count>=12)
    }.bookPage("自定义页面").toolbar{EditButton()}}
}
struct CustomPageForm:View {
    @Binding var page:CustomBookPage
    var body:some View{Form{TextField("页面标题",text:$page.title);AlignmentPicker(title:"文字对齐",value:$page.alignment,fallback:.left);TextEditor(text:$page.text).frame(minHeight:240)}.bookPage("编辑页面")}
}
private enum AssetRead { static func read(_ url:URL)throws->Data {let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=16*1024*1024 else {throw BookError.limit("asset size")};let data=try Data(contentsOf:url);guard data.count<=16*1024*1024 else {throw BookError.limit("asset size")};return data} }
private extension View {func assetError(_ error:Binding<String?>)->some View{alert("无法读取资源",isPresented:Binding(get:{error.wrappedValue != nil},set:{if !$0{error.wrappedValue=nil}})){Button("好",role:.cancel){error.wrappedValue=nil}}message:{Text(error.wrappedValue ?? "")}}}



private struct TypographyChapterPicker: View {
    let chapters: [VisualChapter]
    let selected: Int
    let choose: (Int) -> Void
    @State private var query = ""
    var body: some View {
        List(chapters.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }) { chapter in
            Button { choose(chapter.id) } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chapter.title).foregroundStyle(.primary)
                        if let volume = chapter.volume { Text(volume).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if selected == chapter.id { Image(systemName: "checkmark") }
                }
            }
        }.navigationTitle("选择章节").searchable(text: $query, prompt: "搜索章节")
    }
}

private struct ProjectCoverStudio: View {
    @Environment(Workspace.self) private var model
    @Binding var design: BookDesign
    let draft: ProjectDraft
    @State private var original: Data?
    var body: some View {
        CoverView(design: $design, originalCover: original, title: draft.title, author: draft.author)
            .task {
                var d = draft; d.design?.coverImage = nil
                let snapshot = d
                if let result = await model.work(queueIfBusy: true, { store in
                    try store.coverData(snapshot)
                }) { original = result }
            }
    }
}

private enum CoverAspect: String, CaseIterable, Identifiable {
    case original = "原图比例"
    case twoThree = "2 : 3"
    case threeFour = "3 : 4"
    case tenSixteen = "5 : 8"
    case square = "1 : 1"
    var id: Self { self }
    var ratio: Double? {
        switch self {
        case .original: nil
        case .twoThree: 2.0 / 3
        case .threeFour: 3.0 / 4
        case .tenSixteen: 5.0 / 8
        case .square: 1
        }
    }
}

private struct CoverCropSettings: Hashable {
    var aspect: CoverAspect = .original
    var turns = 0
    var zoom = 1.0
    var horizontal = 0.0
    var vertical = 0.0
}

private struct CoverCropStudio: View {
    @Binding var design: BookDesign
    let source: Data
    @Environment(\.dismiss) private var dismiss
    @State private var settings = CoverCropSettings()
    @State private var output: Data?
    @State private var renderedSettings: CoverCropSettings?
    @State private var failed = false
    @State private var confirming = false
    private var changed: Bool { settings != CoverCropSettings() }
    var body: some View {
        VStack(spacing: 0) {
            if let output, let image = UIImage(data: output) {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).modifier(BookProofHeight(regular: 250)).padding(10)
                    .accessibilityLabel("裁切封面预览")
            } else if failed {
                ContentUnavailableView("无法处理此图片", systemImage: "photo.badge.exclamationmark")
                    .frame(height: 180)
            } else {
                ProgressView("生成封面预览").frame(height: 180)
            }
            Form {
                Section("构图") {
                    Picker("封面比例", selection: $settings.aspect) {
                        ForEach(CoverAspect.allCases) { aspect in Text(aspect.rawValue).tag(aspect) }
                    }
                    BookActionRow {
                        Button("向左旋转", systemImage: "rotate.left") { settings.turns = (settings.turns + 3) % 4 }
                        Spacer()
                        Button("向右旋转", systemImage: "rotate.right") { settings.turns = (settings.turns + 1) % 4 }
                    }
                }
                Section("裁切区域") {
                    LabeledContent("缩放", value: String(format: "%.2f×", settings.zoom))
                    Slider(value: $settings.zoom, in: 1...3, step: 0.05)
                        .accessibilityLabel("封面缩放")
                    Text("水平位置").font(.caption)
                    Slider(value: $settings.horizontal, in: -1...1, step: 0.05)
                        .accessibilityLabel("水平位置")
                    Text("垂直位置").font(.caption)
                    Slider(value: $settings.vertical, in: -1...1, step: 0.05)
                        .accessibilityLabel("垂直位置")
                }
                Section { Button("撤回本次调整") { settings = CoverCropSettings() }.disabled(!changed) }
            }
        }.bookPage("裁切与旋转")
            .guardUnapplied(changed)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") { confirming = true }
                        .disabled(!changed || output == nil || renderedSettings != settings)
                }
            }
            .task(id: settings) {
                let current = settings
                renderedSettings = nil; failed = false
                do {
                    try await Task.sleep(for: .milliseconds(120))
                    let data = try CoverRasterEditor.render(source, settings: current)
                    guard !Task.isCancelled, settings == current else { return }
                    output = data; renderedSettings = current
                } catch {
                    if !Task.isCancelled { output = nil; failed = true }
                }
            }
            .confirmationDialog("使用裁切后的图片作为新封面？", isPresented: $confirming, titleVisibility: .visible) {
                Button("应用封面") {
                    guard let output, renderedSettings == settings else { return }
                    design.coverImage = output; design.savedCoverComposition = nil; dismiss()
                }
                Button("取消", role: .cancel) {}
            }
    }
}

@MainActor private enum CoverRasterEditor {
    static func render(_ data: Data, settings: CoverCropSettings) throws -> Data {
        guard data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache:false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let w = properties[kCGImagePropertyPixelWidth] as? NSNumber,
              let h = properties[kCGImagePropertyPixelHeight] as? NSNumber,
              w.doubleValue > 0, h.doubleValue > 0, w.doubleValue * h.doubleValue <= 80_000_000,
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1800
              ] as CFDictionary) else { throw BookError.invalid("cover source") }
        let original = UIImage(cgImage: cg)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let size = CGSize(width: CGFloat(cg.width), height: CGFloat(cg.height))
        let rotatedSize = settings.turns % 2 == 0 ? size : CGSize(width: size.height, height: size.width)
        let rotated = UIGraphicsImageRenderer(size: rotatedSize, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: rotatedSize))
            let g = context.cgContext
            g.translateBy(x: rotatedSize.width / 2, y: rotatedSize.height / 2)
            g.rotate(by: CGFloat(settings.turns) * .pi / 2)
            original.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
        guard let raster = rotated.cgImage else { throw BookError.invalid("cover rotation") }
        let crop = try CoverCropGeometry.rectangle(width: raster.width, height: raster.height,
            ratio: settings.aspect.ratio, zoom: settings.zoom, horizontal: settings.horizontal, vertical: settings.vertical)
        guard let image = raster.cropping(to: CGRect(x: CGFloat(crop.x), y: CGFloat(crop.y), width: CGFloat(crop.width), height: CGFloat(crop.height))) else {
            throw BookError.invalid("cover crop")
        }
        let result = UIImage(cgImage: image)
        for quality: CGFloat in [0.90, 0.80, 0.68, 0.55] {
            if let bytes = result.jpegData(compressionQuality: quality), FrontPageRenderer.acceptsImage(bytes) { return bytes }
        }
        throw BookError.limit("cover output")
    }
}


// MARK: - Layered cover composition

private struct CoverCompositionStudio: View {
    @Binding var design: BookDesign
    let source: Data?
    @State private var initial: CoverCanvas
    @State private var canvas: CoverCanvas
    @State private var selected: UUID?
    @State private var photo: UIImage?
    @State private var backgroundBytes: Data?
    @State private var photoReady = false
    @State private var image: UIImage?
    @State private var renderedCanvas: CoverCanvas?
    @State private var output: Data?
    @State private var failed = false
    @State private var confirming = false
    @State private var applied = false
    @Environment(\.dismiss) private var dismiss

    init(design: Binding<BookDesign>, source: Data?, title: String, author: String) {
        _design = design
        let saved = design.wrappedValue.restorableCoverComposition
        self.source = saved == nil ? source : saved?.backgroundImage
        let value = saved?.canvas ?? CoverCanvas(title: title, author: author, usesPhoto: source != nil)
        _initial = State(initialValue: value); _canvas = State(initialValue: value)
        _selected = State(initialValue: value.layers.first?.id)
    }

    private var selectedIndex: Int? { canvas.layers.firstIndex(where: { $0.id == selected }) }
    private var changed: Bool { canvas != initial }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let ratio = CGFloat(canvas.ratio.ratio)
                let width = min(geometry.size.width, geometry.size.height * ratio)
                let height = width / ratio
                VStack {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .accessibilityLabel("封面成品预览")
                    } else if failed {
                        ContentUnavailableView("当前文字或图片无法排版", systemImage: "photo.badge.exclamationmark")
                    } else { ProgressView("生成封面") }
                }
                .frame(width: width, height: height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 5).onEnded { value in
                    guard let selected, width > 0, height > 0 else { return }
                    try? canvas.translate(selected, dx: Double(value.translation.width / width), dy: Double(value.translation.height / height))
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.modifier(BookProofHeight(regular: 250)).padding(.vertical, 8)
            List {
                Section("背景") {
                    Picker("封面比例", selection: $canvas.ratio) {
                        ForEach(CoverCanvasRatio.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("底色", selection: $canvas.background) {
                        ForEach(CoverCanvasColor.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if photo != nil {
                        Toggle("使用当前封面图片", isOn: $canvas.usesPhoto)
                        if canvas.usesPhoto {
                            LabeledContent("遮罩", value: "\(Int(canvas.shade * 100))%")
                            Slider(value: $canvas.shade, in: 0...0.85, step: 0.05).accessibilityLabel("图片遮罩")
                        }
                    }
                }
                Section("文字图层（\(canvas.layers.count)/\(CoverCanvas.layerLimit)）") {
                    ForEach(canvas.layers) { layer in
                        Button { selected = layer.id } label: {
                            HStack {
                                Image(systemName: layer.visible ? "textformat" : "eye.slash").foregroundStyle(.secondary)
                                Text(layer.text.isEmpty ? "空白文字层" : layer.text).lineLimit(2).foregroundStyle(.primary)
                                Spacer()
                                if selected == layer.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accentColor) }
                            }
                        }.buttonStyle(.plain)
                            .accessibilityLabel(layer.text.isEmpty ? "空白文字层" : layer.text)
                            .accessibilityValue(layer.visible ? "已显示" : "已隐藏")
                            .accessibilityAddTraits(selected == layer.id ? .isSelected : [])
                    }.onDelete { offsets in
                        canvas.layers.remove(atOffsets: offsets)
                        if selectedIndex == nil { selected = canvas.layers.last?.id }
                    }
                    if let index = selectedIndex {
                        NavigationLink {
                            CoverLayerForm(layer: layerBinding(canvas.layers[index].id, fallback: canvas.layers[index]))
                        } label: { MenuRow("编辑所选图层", "slider.horizontal.3") }
                        BookActionRow {
                            Button("向后", systemImage: "chevron.down") { move(-1) }.disabled(index == 0)
                            Spacer()
                            Button("向前", systemImage: "chevron.up") { move(1) }.disabled(index + 1 >= canvas.layers.count)
                        }
                        Button("复制所选图层", systemImage: "plus.square.on.square") {
                            guard canvas.layers.count < CoverCanvas.layerLimit else { return }
                            let copy = canvas.layers[index].duplicated()
                            canvas.layers.insert(copy, at: index + 1); selected = copy.id
                        }.disabled(canvas.layers.count >= CoverCanvas.layerLimit)
                    }
                    Button("添加文字", systemImage: "plus") {
                        guard canvas.layers.count < CoverCanvas.layerLimit else { return }
                        let layer = CoverTextLayer(text: "自定义文字")
                        canvas.layers.append(layer); selected = layer.id
                    }.disabled(canvas.layers.count >= CoverCanvas.layerLimit)
                }
                Section {
                    Button("重置画布") {
                        canvas = initial
                        if photo == nil { canvas.usesPhoto = false }
                        selected = canvas.layers.first?.id
                    }.disabled(!changed)
                    if failed { Text("请检查文字长度、图层大小及字号。").font(.caption).foregroundStyle(.secondary) }
                }
            }
        }.bookPage("图文封面")
            .guardUnapplied(changed && !applied)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("应用") { confirming = true }
                        .disabled(output == nil || renderedCanvas != canvas || !photoReady)
                }
            }
            .task {
                if let source, let decoded = try? CoverCompositionRenderer.thumbnail(source) {
                    for quality: CGFloat in [0.9, 0.8, 0.68, 0.55] {
                        if let bytes = decoded.jpegData(compressionQuality: quality), FrontPageRenderer.acceptsImage(bytes) {
                            backgroundBytes = bytes; photo = UIImage(data: bytes); break
                        }
                    }
                    if FrontPageRenderer.acceptsImage(source), let exact = UIImage(data: source), design.restorableCoverComposition != nil {
                        backgroundBytes = source; photo = exact
                    }
                }
                if photo == nil { canvas.usesPhoto = false }
                photoReady = true
            }
            .task(id: RenderKey(canvas: canvas, ready: photoReady)) {
                guard photoReady else { return }
                let snapshot = canvas
                renderedCanvas = nil; failed = false
                do {
                    try await Task.sleep(for: .milliseconds(180))
                    let result = try CoverCompositionRenderer.render(snapshot, photo: photo)
                    guard !Task.isCancelled, canvas == snapshot else { return }
                    image = UIImage(data: result); output = result; renderedCanvas = snapshot
                } catch {
                    if !Task.isCancelled { image = nil; output = nil; failed = true }
                }
            }
            .confirmationDialog("生成并使用这张封面？", isPresented: $confirming, titleVisibility: .visible) {
                Button("应用封面") {
                    guard let raster = output, renderedCanvas == canvas else { return }
                    do {
                        var next = design
                        try next.setCoverComposition(canvas: canvas, background: backgroundBytes, raster: raster)
                        design = next; applied = true; dismiss()
                    } catch { failed = true; output = nil }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("导出使用 JPEG 成品，项目保留图层以供下次编辑。")
            }
    }

    private struct RenderKey: Hashable { let canvas: CoverCanvas; let ready: Bool }

    private func layerBinding(_ id: UUID, fallback: CoverTextLayer) -> Binding<CoverTextLayer> {
        Binding(get: { canvas.layers.first(where: { $0.id == id }) ?? fallback },
                set: { value in if let index = canvas.layers.firstIndex(where: { $0.id == id }) { canvas.layers[index] = value } })
    }

    private func move(_ delta: Int) {
        guard let index = selectedIndex, canvas.layers.indices.contains(index + delta) else { return }
        canvas.layers.swapAt(index, index + delta)
    }
}

private struct CoverLayerForm: View {
    @Binding var layer: CoverTextLayer

    var body: some View {
        Form {
            Section("文字") {
                TextField("文字", text: Binding(get:{layer.text},set:{layer.text=$0;layer.binding=nil}), axis: .vertical).lineLimit(2...6)
                Toggle("显示", isOn: $layer.visible)
                Picker("颜色", selection: $layer.color) {
                    ForEach(CoverCanvasColor.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Toggle("加粗", isOn: $layer.bold)
                Toggle("衬线字体", isOn: $layer.serif)
                Picker("对齐", selection: $layer.alignment) {
                    ForEach(CoverTextAlignment.allCases, id: \.self) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
                LabeledContent("字号", value: "\(Int(layer.fontScale * 1000))")
                Slider(value: $layer.fontScale, in: 0.025...0.16, step: 0.005).accessibilityLabel("相对字号")
            }
            Section("位置和尺寸") {
                Text("水平位置").font(.caption)
                Slider(value: $layer.horizontal, in: 0...1).accessibilityLabel("水平位置")
                Text("垂直位置").font(.caption)
                Slider(value: $layer.vertical, in: 0...1).accessibilityLabel("垂直位置")
                Text("文字框宽度").font(.caption)
                Slider(value: $layer.width, in: 0.15...1).accessibilityLabel("文字框宽度")
                Text("文字框高度").font(.caption)
                Slider(value: $layer.height, in: 0.06...0.8).accessibilityLabel("文字框高度")
            }
        }.bookPage("编辑文字图层").scrollDismissesKeyboard(.interactively)
    }
}

@MainActor enum CoverCompositionRenderer {
    static func thumbnail(_ data: Data) throws -> UIImage {
        guard data.count <= 32 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache:false] as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString:Any],
              let w = props[kCGImagePropertyPixelWidth] as? NSNumber, let h = props[kCGImagePropertyPixelHeight] as? NSNumber,
              w.doubleValue > 0, h.doubleValue > 0, w.doubleValue * h.doubleValue <= 80_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1800
              ] as CFDictionary) else { throw BookError.invalid("cover composition image") }
        return UIImage(cgImage: image)
    }

    static func render(_ canvas: CoverCanvas, photo: UIImage?) throws -> Data {
        try canvas.validate()
        let size = CGSize(width: (1800 * canvas.ratio.ratio).rounded(), height: 1800)
        let bounds = CGRect(origin: .zero, size: size)
        if canvas.usesPhoto && photo == nil { throw BookError.invalid("missing cover photo") }
        // Prepare text layouts before drawing: no clipping or silently truncated text.
        let layouts = try canvas.layers.filter(\.visible).map { layer -> (NSAttributedString, CGRect) in
            let normalized = try layer.rectangle()
            let rect = CGRect(x: CGFloat(normalized.x) * size.width, y: CGFloat(normalized.y) * size.height,
                              width: CGFloat(normalized.width) * size.width, height: CGFloat(normalized.height) * size.height)
            let inset = rect.insetBy(dx: 4, dy: 4)
            let paragraph = NSMutableParagraphStyle()
            switch layer.alignment { case .left: paragraph.alignment = .left; case .center: paragraph.alignment = .center; case .right: paragraph.alignment = .right }
            paragraph.lineBreakMode = .byCharWrapping
            let weight: UIFont.Weight = layer.bold ? .bold : .regular
            var points = size.width * CGFloat(layer.fontScale)
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            while points >= 12 {
                let base = UIFont.systemFont(ofSize: points, weight: weight)
                let font = layer.serif ? UIFont(descriptor: base.fontDescriptor.withDesign(.serif) ?? base.fontDescriptor, size: points) : base
                let text = NSAttributedString(string: layer.text, attributes: [.font: font, .foregroundColor: color(layer.color), .paragraphStyle: paragraph])
                let measured = text.boundingRect(with: CGSize(width: inset.width, height: .greatestFiniteMagnitude), options: options, context: nil)
                if measured.height.rounded(.up) <= inset.height && measured.width.rounded(.up) <= inset.width + 1 {
                    return (text, CGRect(x: inset.minX, y: inset.midY - measured.height / 2, width: inset.width, height: measured.height.rounded(.up) + 1))
                }
                points *= 0.9
            }
            throw BookError.invalid("cover text does not fit")
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1; format.opaque = true
        let raster = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color(canvas.background).setFill(); context.fill(bounds)
            if canvas.usesPhoto, let photo {
                let scale = max(size.width / photo.size.width, size.height / photo.size.height)
                let w = photo.size.width * scale, h = photo.size.height * scale
                photo.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
                UIColor.black.withAlphaComponent(CGFloat(canvas.shade)).setFill(); context.fill(bounds)
            }
            for (text, rect) in layouts {
                text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            }
        }
        for quality: CGFloat in [0.9, 0.8, 0.68, 0.55] {
            if let data = raster.jpegData(compressionQuality: quality), FrontPageRenderer.acceptsImage(data) { return data }
        }
        throw BookError.limit("cover composition output")
    }

    private static func color(_ value: CoverCanvasColor) -> UIColor {
        let n = value.rgb
        return UIColor(red: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255,
                       blue: CGFloat(n & 255) / 255, alpha: 1)
    }
}

struct ReadingStudio:View {
    @Binding var style:Typography
    var font:Data?=nil
    var defaults=false
    @State private var group=0
    @State private var html:String?
    @State private var failed=false
    @State private var samplePage=1
    private var reading:Binding<ReadingStyle>{
        Binding(get:{style.reading ?? ReadingStyle()},set:{style.reading=$0})
    }
    private var sampleKey:Data {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return (try? encoder.encode(style)) ?? Data()
    }
    var body:some View {
        Form{
            Section {
                if let html {
                    SafePreview(html:html,navigate:{url in
                        if url.path=="/2"{samplePage=2}
                        else if url.path=="/1"{samplePage=1}
                    }).id(html).frame(height:230)
                }else if failed {Text("样例暂时无法显示，请检查字体和排版范围。")}
                else {ProgressView("排版中")}
                Picker("样例",selection:$samplePage){
                    Text("分卷").tag(0);Text("图文").tag(1);Text("脚注").tag(2)
                }.pickerStyle(.segmented)
            } footer:{Text(defaults ? "用原创样文快速预览。更改会保存为以后导入书籍的默认值。":"样文仅展示所选风格。本书的实际内容请在「预览与导出」中查看。")}
            Section{
                Menu("选择起始风格",systemImage:"paintpalette"){
                    ForEach(Edition.allCases,id:\.self){e in
                        Button(e.title){style=e.typography}
                    }
                }
                Picker("调整项目",selection:$group){
                    Text("正文与混排").tag(0);Text("章节与分卷").tag(1);Text("引文、诗歌与分隔").tag(2)
                    Text("插图与题注").tag(3);Text("脚注与评论").tag(4)
                }.onChange(of:group){samplePage=group==4 ? 2:1}
            }
            Section{controls}
        }.bookPage(defaults ? "排版增强":"整书风格与图文")
        .task(id:sampleKey + Data([UInt8(samplePage)])){
            let s=style,i=samplePage,f=font
            do {
                try await Task.sleep(for:.milliseconds(180))
                let h=try await Task.detached { try BookShowcase.quick(s,volume:i==0,notes:i==2,font:f) }.value
                try Task.checkCancellation()
                failed=false;html=h
            }catch{if !Task.isCancelled {failed=true;html=nil}}
        }
    }
    @ViewBuilder var controls:some View {
        switch group {
        case 0:
            Picker("正文字体",selection:$style.font){
                Text("沿用原书").tag(nil as BodyFont?)
                Text("系统").tag(Optional(BodyFont.system));Text("宋体风格").tag(Optional(BodyFont.serif))
                Text("无衬线").tag(Optional(BodyFont.sansSerif))
                if font != nil {Text("导入字体").tag(Optional(BodyFont.embedded))}
            }
            NumberSetting(title:"字号",value:$style.sizeEm,fallback:1,range:0.5...3,step:0.05)
            NumberSetting(title:"行距",value:$style.lineHeight,fallback:1.8,range:1...3,step:0.1)
            NumberSetting(title:"段距",value:$style.paragraphSpacing,fallback:0.6,range:0...4,step:0.1)
            NumberSetting(title:"首行缩进",value:$style.indent,fallback:2,range:0...8,step:0.25)
            NumberSetting(title:"页边距",value:$style.marginEm,fallback:1,range:0...4,step:0.25)
            Toggle("中英文混排",isOn:reading.mixed)
            Toggle("英文连字符断词",isOn:Binding(get:{style.hyphenation ?? false},set:{style.hyphenation=$0}))
            Toggle("长单词自动换行",isOn:Binding(get:{style.wrapLongWords ?? false},set:{style.wrapLongWords=$0}))
        case 1:
            Picker("标题对齐",selection:$style.headingAlignment){
                Text("原书").tag(nil as BookCore.TextAlignment?)
                Text("左对齐").tag(Optional(BookCore.TextAlignment.left));Text("居中").tag(Optional(BookCore.TextAlignment.center))
                Text("右对齐").tag(Optional(BookCore.TextAlignment.right));Text("两端").tag(Optional(BookCore.TextAlignment.justify))
            }
            NumberSetting(title:"标题字号",value:$style.headingSizeEm,fallback:1.2,range:0.7...3,step:0.05)
            NumberSetting(title:"标题上方",value:$style.headingBefore,fallback:1,range:0...8,step:0.1)
            NumberSetting(title:"标题下方",value:$style.headingAfter,fallback:1,range:0...8,step:0.1)
            Toggle("已识别的章号独立成行",isOn:reading.numbered)
            Toggle("放大章首，首段顶格",isOn:reading.opening)
            Toggle("分卷装饰",isOn:reading.ornateVolume)
            adjust("卷首留白",reading.volumeSpace,0...40,1)
        case 2:
            Toggle("引文边线",isOn:reading.quoteRule)
            adjust("引文缩进",reading.quoteIndent,0...5,0.1)
            adjust("引文字号",reading.quoteScale,0.6...1.6,0.05)
            Toggle("保留诗节换行",isOn:reading.verse)
            Picker("场景分隔",selection:reading.separator){
                Text("横线").tag(Ornament.line);Text("星号").tag(Ornament.stars);Text("留白").tag(Ornament.space)
            }
        case 3:
            adjust("图片宽度 (%)",reading.pictureWidth,20...100,2)
            Picker("图片对齐",selection:reading.pictureAlignment){
                Text("左").tag(BookCore.TextAlignment.left);Text("中").tag(BookCore.TextAlignment.center);Text("右").tag(BookCore.TextAlignment.right)
            }
            Toggle("题注在图上方",isOn:reading.captionAbove)
            adjust("题注字号",reading.captionScale,0.6...1.5,0.05)
        default:
            Toggle("弱化脚注",isOn:Binding(get:{style.notes == .subtle},set:{style.notes=$0 ? .subtle:.preserve}))
            Toggle("弱化评论",isOn:Binding(get:{style.comments == .subtle},set:{style.comments=$0 ? .subtle:.preserve}))
            Toggle("突出注释标记和返回链接",isOn:reading.backlinks)
        }
    }
    func adjust(_ label:String,_ field:Binding<Double>,_ range:ClosedRange<Double>,_ step:Double)->some View{
        NumberSetting(title:label,value:Binding(get:{field.wrappedValue},set:{if let value=$0{field.wrappedValue=value}}),fallback:range.lowerBound,range:range,step:step)
    }
}
