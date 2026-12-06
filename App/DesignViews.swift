import SwiftUI
import UIKit
import UniformTypeIdentifiers
import BookCore

struct PageDesignView:View {
    @Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var resetDesign=false
    var design:Binding<BookDesign> { Binding(get:{draft.design ?? BookDesign()},set:{draft.design=$0;dirty=true}) }
    var body:some View { List {
        NavigationLink { FrontPagesView(design:design) } label:{ MenuRow("扉页设计","doc.richtext","\(draft.design?.frontPages?.count ?? 0) 张") }
        NavigationLink { CoverView(design:design) } label:{ MenuRow("封面设计","photo",draft.design?.coverImage == nil ? "保留原封面" : "已选择图片") }
        NavigationLink { InfoPageView(design:design) } label:{ MenuRow("书籍信息页","info.circle",draft.design?.infoPage == nil ? "关闭" : "启用") }
        Section { Button("恢复原书设计",role:.destructive){resetDesign=true}; Text("恢复原书设计会清除本项目新增的扉页、封面、字体及排版配置，不会修改源文件。 ").font(.caption).foregroundStyle(.secondary) }
    }.navigationTitle("页面设计").confirmationDialog("清除本项目新增设计？",isPresented:$resetDesign,titleVisibility:.visible){Button("确认清除",role:.destructive){draft.design=nil;dirty=true};Button("取消",role:.cancel){}} }
}
struct FrontPagesView:View {
    @Binding var design:BookDesign
    var pages:[FrontPage] { design.frontPages ?? [] }
    var body:some View { List {
        ForEach(Array(pages.enumerated()),id:\.offset) { index,page in NavigationLink { FrontPageForm(page:Binding(get:{(design.frontPages ?? [])[safe:index] ?? FrontPage()},set:{p in var a=pages;if a.indices.contains(index){a[index]=p;design.frontPages=a}})) } label:{ MenuRow("扉页 \(index+1)","doc.richtext",(page.theme ?? .classic).label) } }.onDelete{indices in var a=pages;a.remove(atOffsets:indices);design.frontPages=a}.onMove{from,to in var a=pages;a.move(fromOffsets:from,toOffset:to);design.frontPages=a}
        Button("添加扉页",systemImage:"plus") { var a=pages;a.append(FrontPage());design.frontPages=a }.disabled(pages.count>=12)
    }.navigationTitle("扉页设计").toolbar{EditButton()} }
}
private extension Array { subscript(safe index:Int)->Element? { indices.contains(index) ? self[index] : nil } }
struct FrontPageForm:View {
    @Binding var page:FrontPage
    var body:some View { Form { Section("风格") { Picker("主题",selection:Binding(get:{page.theme ?? .classic},set:{page.theme=$0})){ForEach([PageTheme.classic,.modern,.paper,.minimal],id:\.rawValue){Text($0.label).tag($0)}};Toggle("显示作者",isOn:Binding(get:{page.showAuthor ?? true},set:{page.showAuthor=$0}));Toggle("分隔线",isOn:Binding(get:{page.divider ?? true},set:{page.divider=$0})) };Section("文字") { TextField("副标题",text:Binding(get:{page.subtitle ?? ""},set:{page.subtitle=$0}));TextField("收藏文字",text:Binding(get:{page.imprint ?? ""},set:{page.imprint=$0})) };NavigationLink("组件布局") { FrontLayoutView(page:$page) };NavigationLink("配色与印章") { FrontAppearanceView(page:$page) };NavigationLink("主题示意") { ThemePreview(theme:page.theme ?? .classic) } }.navigationTitle("扉页设置") }
}
struct CoverView:View {
    @Environment(Workspace.self) private var model
    @Binding var design:BookDesign;@State private var importing=false;@State private var error:String?
    var body:some View { Form { if let data=design.coverImage,let image=UIImage(data:data){Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:260)};Button("选择 PNG / JPEG",systemImage:"photo"){importing=true};NavigationLink{AssetChoice(model:model,kind:.image){_,data in if UIImage(data:data) != nil{design.coverImage=data}else{error="请选择 PNG 或 JPEG。"}}}label:{MenuRow("从资源库选择","folder")};Button("移除新增封面",role:.destructive){design.coverImage=nil}.disabled(design.coverImage==nil);Text("已有官方封面的 EPUB 支持唯一同格式封面替换；其他情况会拒绝。 ").foregroundStyle(.secondary) }.navigationTitle("封面设计").fileImporter(isPresented:$importing,allowedContentTypes:[.png,.jpeg]){result in do { let asset=try model.assets.add(result.get());design.coverImage=try model.assets.bytes(asset) } catch {self.error=String(describing:error)} }.assetError($error) }
}
struct InfoPageView:View {
    @Binding var design:BookDesign
    var body:some View { Form { Toggle("生成信息页",isOn:Binding(get:{design.infoPage != nil},set:{design.infoPage=$0 ? InfoPage():nil})); if design.infoPage != nil { Section("信息") { TextField("版本",text:Binding(get:{design.infoPage?.edition ?? ""},set:{design.infoPage?.edition=$0}));TextField("简介",text:Binding(get:{design.infoPage?.synopsis ?? ""},set:{design.infoPage?.synopsis=$0}),axis:.vertical);Toggle("显示文档数",isOn:Binding(get:{design.infoPage?.showChapterCount ?? true},set:{design.infoPage?.showChapterCount=$0}));Toggle("显示字数",isOn:Binding(get:{design.infoPage?.showWordCount ?? false},set:{design.infoPage?.showWordCount=$0})) } } }.navigationTitle("书籍信息页") }
}
struct TypographyView:View {
    @Environment(Workspace.self) private var model
    @Binding var draft:ProjectDraft;@Binding var dirty:Bool
    var style:Binding<Typography> { Binding(get:{draft.design?.typography ?? model.preferences.typography},set:{v in var d=draft.design ?? BookDesign();d.typography=v;draft.design=d;dirty=true}) }
    var design:Binding<BookDesign>{Binding(get:{draft.design ?? BookDesign()},set:{draft.design=$0;dirty=true})}
    var body:some View { List {
        NavigationLink { FontView(style:style,design:design) } label:{MenuRow("正文字体","textformat.size","字体、字号、字重、字距")}
        NavigationLink { ParagraphView(style:style) } label:{MenuRow("段落样式","text.alignleft","缩进、行距、段距")}
        NavigationLink { HeadingView(style:style) } label:{MenuRow("章节标题","textformat.alt","字号、对齐")}
        NavigationLink { LayoutView(style:style) } label:{MenuRow("页面布局","rectangle.inset.filled","边距、颜色、脚注")}
        Section { Text("已有 EPUB 的原内联样式可能覆盖新增 CSS。实际显示取决于阅读器。 ").font(.caption).foregroundStyle(.secondary) }
    }.navigationTitle("排版设计") }
}
struct NumberSetting:View {
    let title:String;@Binding var value:Double?;let fallback:Double;let range:ClosedRange<Double>;let step:Double
    var body:some View { VStack(alignment:.leading) { LabeledContent(title,value:String(format:"%.2f",value ?? fallback));Slider(value:Binding(get:{value ?? fallback},set:{value=$0}),in:range,step:step).accessibilityLabel(title) } }
}
struct FontView:View {
    @Environment(Workspace.self) private var model
    @Binding var style:Typography;@Binding var design:BookDesign;@State private var importing=false;@State private var error:String?
    var body:some View { Form { Section("字体") { Picker("字体族",selection:Binding(get:{style.font ?? .serif},set:{style.font=$0})){Text("衬线").tag(BodyFont.serif);Text("无衬线").tag(BodyFont.sansSerif);if design.fontData != nil {Text("嵌入字体").tag(BodyFont.embedded)}};NumberSetting(title:"字号 (em)",value:$style.sizeEm,fallback:1,range:0.5...3,step:0.05);Picker("字重",selection:Binding(get:{style.weight ?? 400},set:{style.weight=$0})){ForEach(Array(stride(from:100,through:900,by:100)),id:\.self){Text("\($0)").tag($0)}};NumberSetting(title:"字距 (em)",value:$style.letterSpacingEm,fallback:0,range:-0.1...0.5,step:0.01) };Section("嵌入字体") { Button("导入 TTF / OTF / WOFF2"){importing=true}.disabled(!model.preferences.fontRights);NavigationLink{AssetChoice(model:model,kind:.font){_,data in design.fontData=data;design.fontEmbeddingAuthorized=true;style.font = .embedded}}label:{MenuRow("从资源库选择","folder")}.disabled(!model.preferences.fontRights);if design.fontData != nil {Button("移除字体",role:.destructive){design.fontData=nil;style.font = .serif}} } }.navigationTitle("正文字体").fileImporter(isPresented:$importing,allowedContentTypes:["ttf","otf","woff2"].compactMap{UTType(filenameExtension:$0)} + [.data]){result in do {guard model.preferences.fontRights else{throw BookError.invalid("font rights")};let asset=try model.assets.add(result.get());design.fontData=try model.assets.bytes(asset);design.fontEmbeddingAuthorized=true;style.font = .embedded}catch{self.error=String(describing:error)}}.assetError($error) }
}
struct ParagraphView:View {
    @Binding var style:Typography
    var body:some View { Form {NumberSetting(title:"首行缩进",value:$style.indent,fallback:2,range:0...8,step:0.25);NumberSetting(title:"行距",value:$style.lineHeight,fallback:1.8,range:1...3,step:0.1);NumberSetting(title:"段距",value:$style.paragraphSpacing,fallback:0.6,range:0...4,step:0.1);AlignmentPicker(title:"正文对齐",value:$style.alignment,fallback:.justify)}.navigationTitle("段落样式") }
}
struct AlignmentPicker:View {
    let title:String;@Binding var value:BookCore.TextAlignment?;let fallback:BookCore.TextAlignment
    var body:some View {Picker(title,selection:Binding(get:{value ?? fallback},set:{value=$0})){Text("居左").tag(BookCore.TextAlignment.left);Text("居中").tag(BookCore.TextAlignment.center);Text("居右").tag(BookCore.TextAlignment.right);Text("两端").tag(BookCore.TextAlignment.justify)}}
}
struct HeadingView:View { @Binding var style:Typography;var body:some View {Form{NumberSetting(title:"标题字号",value:$style.headingSizeEm,fallback:1.2,range:0.7...3,step:0.1);AlignmentPicker(title:"标题对齐",value:$style.headingAlignment,fallback:.center)}.navigationTitle("章节标题")} }
struct LayoutView:View {
    @Binding var style:Typography
    var body:some View {Form{NumberSetting(title:"页边距",value:$style.marginEm,fallback:1,range:0...4,step:0.25);Section("颜色（#RRGGBB，空白为默认）"){TextField("文字颜色",text:Binding(get:{style.foreground ?? ""},set:{style.foreground=$0.isEmpty ? nil:$0})).textInputAutocapitalization(.never);TextField("背景颜色",text:Binding(get:{style.background ?? ""},set:{style.background=$0.isEmpty ? nil:$0})).textInputAutocapitalization(.never)};Picker("脚注样式",selection:Binding(get:{style.notes ?? .preserve},set:{style.notes=$0})){Text("保留").tag(NoteStyle.preserve);Text("低调").tag(NoteStyle.subtle)};Section("英文排版"){Toggle("连字符断词",isOn:Binding(get:{style.hyphenation ?? false},set:{style.hyphenation=$0}));Toggle("长单词换行",isOn:Binding(get:{style.wrapLongWords ?? false},set:{style.wrapLongWords=$0}))}}.navigationTitle("页面布局")}
}
private enum AssetRead { static func read(_ url:URL)throws->Data {let access=url.startAccessingSecurityScopedResource();defer{if access{url.stopAccessingSecurityScopedResource()}};guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=16*1024*1024 else {throw BookError.limit("asset size")};let data=try Data(contentsOf:url);guard data.count<=16*1024*1024 else {throw BookError.limit("asset size")};return data} }
private extension View {func assetError(_ error:Binding<String?>)->some View{alert("无法读取资源",isPresented:Binding(get:{error.wrappedValue != nil},set:{if !$0{error.wrappedValue=nil}})){Button("好",role:.cancel){error.wrappedValue=nil}}message:{Text(error.wrappedValue ?? "")}}}

struct FrontLayoutView:View {
    @Binding var page:FrontPage
    var components:[FrontComponent] {page.components ?? FrontComponent.allCases}
    var body:some View {List {
        Section("组件顺序"){ForEach(components,id:\.self){component in Text(label(component))}.onMove{from,to in var order=components;order.move(fromOffsets:from,toOffset:to);page.components=order};Button("恢复默认顺序"){page.components=nil}}
        Section("布局"){NumberSetting(title:"组件间距 (em)",value:$page.componentSpacing,fallback:0.6,range:0...4,step:0.1);NumberSetting(title:"顶部及底部留白 (%)",value:$page.verticalPadding,fallback:12,range:0...40,step:1);NumberSetting(title:"书名字号 (em)",value:$page.titleSize,fallback:1.2,range:0.7...3,step:0.1);Picker("文字对齐",selection:Binding(get:{page.textAlignment ?? .center},set:{page.textAlignment=$0})){Text("左对齐").tag(BookCore.TextAlignment.left);Text("居中").tag(BookCore.TextAlignment.center);Text("右对齐").tag(BookCore.TextAlignment.right)};Text("应用到实际导出扉页；主题示意不是自定义布局的完整预览。 ").font(.caption)}
    }.navigationTitle("组件布局").toolbar{EditButton()}}
    func label(_ item:FrontComponent)->String{switch item{case .title:"书名";case .divider:"分隔线";case .subtitle:"副标题";case .author:"作者";case .imprint:"收藏文字";case .seal:"印章"}}
}

struct FrontAppearanceView:View {
    @Binding var page:FrontPage
    var body:some View {Form {
        Section("配色（#RRGGBB）") {
            TextField("文字颜色（留空使用主题）",text:Binding(get:{page.foreground ?? ""},set:{page.foreground=$0.isEmpty ? nil:$0})).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("背景颜色（留空使用主题）",text:Binding(get:{page.background ?? ""},set:{page.background=$0.isEmpty ? nil:$0})).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("恢复主题配色"){page.foreground=nil;page.background=nil}
        }
        Section("文字印章") {
            TextField("印章文字（留空关闭）",text:Binding(get:{page.sealText ?? ""},set:{value in page.sealText=value.isEmpty ? nil:value;if !value.isEmpty,var order=page.components,!order.contains(.seal){order.append(.seal);page.components=order}}))
            TextField("印章颜色",text:Binding(get:{page.sealColor ?? "#A44236"},set:{page.sealColor=$0.isEmpty ? nil:$0})).textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("印章随组件顺序排版，支持模板变量。颜色必须为六位十六进制色值；实际成品可在预览与导出检查。 ").font(.caption).foregroundStyle(.secondary)
        }
    }.navigationTitle("配色与印章")}
}
