import SwiftUI
import PhotosUI
import UIKit
import ImageIO
import UniformTypeIdentifiers
import BookCore

struct AppPreferences:Codable {
    var accent="#426E56",appearance="system",fontStyle="system",textSize="system"
    var floatingNavigation:Bool? = nil // legacy preference, retained for decoding
    var minimizeTabsOnScroll:Bool? = nil
    var blurWorkbenchHeader:Bool? = nil
    var fontAsset:UUID?
    var script="none",collapseBlankLines=false,trimWhitespace=false,joinWrappedLines=false,hyphenation=false,wrapLongWords=false
    static func load()->Self{guard let data=UserDefaults.standard.data(forKey:"BookCraft.preferences"),let p=try? JSONDecoder().decode(Self.self,from:data) else{return Self()};return p}
    func save(){if let data=try? JSONEncoder().encode(self){UserDefaults.standard.set(data,forKey:"BookCraft.preferences")}}
    var color:Color{let n=UInt32(accent.dropFirst(),radix:16) ?? 0x426E56;return Color(red:Double((n>>16)&255)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255)}
    var surface:Color {Color(uiColor:.systemGroupedBackground)}
    var scheme:ColorScheme?{appearance=="dark" ? .dark:appearance=="light" ? .light:nil}
    var dynamicSize:DynamicTypeSize?{switch textSize{case "small":.small;case "medium":.medium;case "large":.large;case "xLarge":.xLarge;case "xxLarge":.xxLarge;default:nil}}
    var plan:TextPlan {var p=TextPlan();p.script=ScriptConversion(rawValue:script) ?? .none;p.collapseBlankLines=collapseBlankLines;p.trimTrailingWhitespace=trimWhitespace;p.joinWrappedLines=joinWrappedLines;return p}
    var defaultTypography:Typography?
    var typography:Typography {if let defaultTypography{return defaultTypography};var t=Typography();t.hyphenation=hyphenation ? true:nil;t.wrapLongWords=wrapLongWords ? true:nil;return t}
}
struct AppAppearance:ViewModifier {
    let model:Workspace
    @Environment(\.dynamicTypeSize) private var systemSize
    func body(content:Content)->some View {
        content.tint(model.preferences.color).font(font).dynamicTypeSize(model.preferences.dynamicSize ?? systemSize).preferredColorScheme(model.preferences.scheme)
    }
    var font:Font{
        if model.preferences.fontStyle=="custom",let name=model.customFontName{return .custom(name,size:17,relativeTo:.body)}
        switch model.preferences.fontStyle{case "serif":return .system(.body,design:.serif);case "rounded":return .system(.body,design:.rounded);case "mono":return .system(.body,design:.monospaced);default:return .body}
    }
}
struct SettingsHome:View {
    let model:Workspace
    var body:some View{List {
        Section{NavigationLink{AppearanceSettings(model:model)}label:{PrimaryMenuRow("主题与外观","paintpalette","主题色、明暗模式和字体")};NavigationLink{IconSettings(model:model)}label:{PrimaryMenuRow("应用图标","app.badge","切换内置应用图标")}}
        Section{NavigationLink{BookDefaultsSettings(model:model)}label:{PrimaryMenuRow("书籍与文本","book.closed","编码、简繁转换与文本整理")};NavigationLink{TypographyDefaultsSettings(model:model)}label:{PrimaryMenuRow("排版增强","textformat","新书默认风格、章节、图片与注释")}}
        ConfigurationSection(model:model)
        Section{NavigationLink{PermissionsSettings(model:model)}label:{MenuRow("权限与说明","lock.shield")};NavigationLink{AboutSettings(model:model)}label:{MenuRow("关于书匠","info.circle")}}
    }.bookPage("设置",root:true)}
}
struct AppearanceSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form {
        Section{
            Picker("明暗模式",selection:$model.preferences.appearance){Text("跟随系统").tag("system");Text("浅色").tag("light");Text("深色").tag("dark")}
            NavigationLink{ThemeColorsView(model:model)}label:{HStack{MenuRow("主题颜色","paintpalette");Spacer();Circle().fill(model.preferences.color).frame(width:20,height:20)}}
            NavigationLink{AppFontSettings(model:model)}label:{MenuRow("字体与字号","textformat.size")}
        }
        Section("导航栏"){
            if #available(iOS 26.0,*) {
                LabeledContent("导航样式",value:"系统 Liquid Glass")
                Toggle("滚动时收起底部导航",isOn:Binding(get:{model.preferences.minimizeTabsOnScroll==true},set:{model.preferences.minimizeTabsOnScroll=$0}))
            }else{LabeledContent("导航样式",value:"系统标准导航")}
            Toggle("顶部滚动模糊",isOn:Binding(get:{model.preferences.blurWorkbenchHeader != false},set:{model.preferences.blurWorkbenchHeader=$0}))
        }
    }.bookPage("主题与外观")}
}
struct ThemeColorsView:View {
    @Bindable var model:Workspace
    let colors=[("墨绿","#426E56"),("淡蓝","#709DC9"),("淡青","#58A7AC"),("浅紫","#A08FC4"),("暖橙","#C58C64"),("玫瑰","#C18499"),("石墨","#686E78")]
    var body:some View{Form{
        Section("预设配色"){
            ForEach(colors,id:\.1){item in Button{model.preferences.accent=item.1}label:{HStack{Circle().fill(color(item.1)).frame(width:24,height:24);Text(item.0).foregroundStyle(.primary);Spacer();if model.preferences.accent==item.1{Image(systemName:"checkmark")}}}}
        }
        Section{ColorPicker("自定义颜色",selection:Binding(get:{model.preferences.color},set:{c in let ui=UIColor(c);var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;if ui.getRed(&r,green:&g,blue:&b,alpha:&a){model.preferences.accent=String(format:"#%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))}}),supportsOpacity:false)}
    }.bookPage("主题颜色")}
    func color(_ hex:String)->Color{var p=AppPreferences();p.accent=hex;return p.color}
}
struct AppFontSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form{
        Picker("界面字号",selection:$model.preferences.textSize){Text("跟随系统").tag("system");Text("小").tag("small");Text("中").tag("medium");Text("标准").tag("large");Text("大").tag("xLarge");Text("特大").tag("xxLarge")}
        Picker("界面字体",selection:$model.preferences.fontStyle){Text("系统默认").tag("system");Text("衬线").tag("serif");Text("圆体").tag("rounded");Text("等宽").tag("mono");if model.customFontName != nil{Text("自定义").tag("custom")}}
        NavigationLink{AssetChoice(model:model,kind:.font){asset,_ in do{let url=try model.assets.file(asset);guard let name=model.registerFont(url) else{throw BookError.unsupported("界面字体需要可注册的 TTF 或 OTF")};model.customFontName=name;model.preferences.fontAsset=asset.id;model.preferences.fontStyle="custom"}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}}label:{MenuRow("选择自定义字体","textformat")}
        Text("书匠 · 山海之间\nBookCraft 123").padding(.vertical,10)
    }.bookPage("字体与字号")}
}
struct IconSettings:View{
    let model:Workspace
    @State private var selection=UIApplication.shared.alternateIconName ?? ""
    @State private var photo:PhotosPickerItem?
    @State private var pending:IconEditingInput?
    @State private var custom:[URL]=[]
    var folder:URL{model.logsURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("BookCraftIcons",isDirectory:true)}
    let icons:[(String,String,Color)]=[("","默认图标",DesignSystem.accent),("AppIconBlue","淡蓝",.blue),("AppIconCyan","淡青",.teal),("AppIconInk","墨黑",.black),("AppIconIvory","象牙白",.gray),("AppIconLavender","雾紫",.purple)]
    var body:some View{List{
        Section("内置图标"){
            ForEach(icons,id:\.0){icon in Button{change(icon.0)}label:{
                HStack(spacing:12){
                    if ["AppIconInk","AppIconIvory","AppIconLavender"].contains(icon.0){Image(icon.0+"Preview").resizable().scaledToFit().frame(width:46,height:46).clipShape(RoundedRectangle(cornerRadius:10))}
                    else{RoundedRectangle(cornerRadius:10).fill(icon.2).frame(width:46,height:46).overlay{Image(systemName:"book.fill").foregroundStyle(.white)}}
                    Text(icon.1).foregroundStyle(.primary);Spacer()
                    if selection==icon.0{Image(systemName:"checkmark").foregroundStyle(.tint)}
                }
            }.buttonStyle(.plain)}
        }
        Section("导入"){
            PhotosPicker(selection:$photo,matching:.images){Label("从相册导入",systemImage:"photo.on.rectangle")}
            Button("从文件导入",systemImage:"folder"){model.chooseFiles(types:[.image],multiple:false,origin:"自定义图标"){urls in
                guard let url=urls.first else{return}
                let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}}
                do{try open(ImportFileAccess.read(url,limit:32*1024*1024))}catch{model.error=UserFacingError.message(error)}
            }}
        }
        Section("自定义图标"){
            if custom.isEmpty{Text("暂无自定义图标").foregroundStyle(.secondary)}
            ForEach(custom,id:\.self){url in
                HStack(spacing:12){
                    if let image=UIImage(contentsOfFile:url.path){Image(uiImage:image).resizable().scaledToFit().frame(width:46,height:46).clipShape(RoundedRectangle(cornerRadius:10))}
                    Text("自定义图标");Spacer()
                    ShareLink(item:url){Image(systemName:"square.and.arrow.up")}.buttonStyle(.borderless)
                }.swipeActions{Button("删除",role:.destructive){do{try FileManager.default.removeItem(at:url);refresh()}catch{model.error=UserFacingError.message(error)}}}
            }
        }
    }.bookPage("应用图标").onAppear{selection=UIApplication.shared.alternateIconName ?? "";refresh()}
    .onChange(of:photo){_,item in guard let item else{return};Task{defer{photo=nil};do{guard let bytes=try await item.loadTransferable(type:Data.self)else{throw BookError.invalid("image")};try open(bytes)}catch{model.error=UserFacingError.message(error)}}}
    .sheet(item:$pending){input in NavigationStack{IconImageEditor(image:input.image){png in
        do{try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);try png.write(to:folder.appendingPathComponent(UUID().uuidString+".png"),options:.withoutOverwriting);refresh();pending=nil}catch{model.error=UserFacingError.message(error)}
    }}}
    }
    func change(_ name:String){guard UIApplication.shared.supportsAlternateIcons else{model.error="当前安装方式不支持备用图标。";return};UIApplication.shared.setAlternateIconName(name.isEmpty ? nil:name){error in Task{@MainActor in if let error{model.error=error.localizedDescription}else{selection=name}}}}
    func refresh(){
        do{
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let legacy=folder.deletingLastPathComponent().appendingPathComponent("BookCraftCustomIcon.png")
            let migrated=folder.appendingPathComponent("legacy.png")
            if FileManager.default.fileExists(atPath:legacy.path),!FileManager.default.fileExists(atPath:migrated.path){try FileManager.default.moveItem(at:legacy,to:migrated)}
            custom=try FileManager.default.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles]).filter{$0.pathExtension.lowercased()=="png"}.sorted{$0.lastPathComponent<$1.lastPathComponent}
        }catch{model.error=UserFacingError.message(error)}
    }
    func open(_ bytes:Data)throws{
        guard custom.count<50 else{throw BookError.limit("custom icon count")}
        guard bytes.count<=32*1024*1024,let source=CGImageSourceCreateWithData(bytes as CFData,[kCGImageSourceShouldCache:false] as CFDictionary),let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],let w=props[kCGImagePropertyPixelWidth] as? NSNumber,let h=props[kCGImagePropertyPixelHeight] as? NSNumber,w.doubleValue>0,h.doubleValue>0,w.doubleValue*h.doubleValue<=80_000_000,
              let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:2048] as CFDictionary)else{throw BookError.invalid("icon image")}
        pending=IconEditingInput(image:UIImage(cgImage:cg))
    }
}
private struct IconEditingInput:Identifiable{let id=UUID();let image:UIImage}
private struct IconImageEditor:View{
    let image:UIImage
    let save:(Data)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var fill=true
    @State private var zoom=1.0
    @State private var x=0.0
    @State private var y=0.0
    @State private var turns=0
    @State private var background=Color.white
    @State private var error=false
    var body:some View{VStack(spacing:0){
        Image(uiImage:render(320)).resizable().scaledToFit().frame(width:220,height:220).clipShape(RoundedRectangle(cornerRadius:48)).padding(.vertical,14)
        Form{
            Picker("适配",selection:$fill){Text("裁切").tag(true);Text("完整").tag(false)}
            VStack(alignment:.leading){Text("缩放");Slider(value:$zoom,in:1...3)}
            VStack(alignment:.leading){Text("水平位置");Slider(value:$x,in:-0.75...0.75)}
            VStack(alignment:.leading){Text("垂直位置");Slider(value:$y,in:-0.75...0.75)}
            ColorPicker("背景颜色",selection:$background,supportsOpacity:false)
            Button("旋转 90°",systemImage:"rotate.right"){turns=(turns+1)%4}
            Button("重置",systemImage:"arrow.counterclockwise"){fill=true;zoom=1;x=0;y=0;turns=0;background = .white}
        }
    }.bookPage("编辑图标").toolbar{
        ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
        ToolbarItem(placement:.confirmationAction){Button("确定"){if let png=render(1024).pngData(){save(png)}else{error=true}}}
    }.alert("无法保存图标",isPresented:$error){Button("好",role:.cancel){}}}
    func render(_ pixels:CGFloat)->UIImage{
        let format=UIGraphicsImageRendererFormat();format.scale=1;format.opaque=true
        let side=pixels,rotated=turns%2==1
        let width=rotated ? image.size.height:image.size.width,height=rotated ? image.size.width:image.size.height
        let base=fill ? max(side/width,side/height):min(side/width,side/height)
        let scale=base*CGFloat(zoom)
        return UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format).image{context in
            UIColor(background).setFill();context.fill(CGRect(x:0,y:0,width:side,height:side))
            let cg=context.cgContext;cg.translateBy(x:side*(0.5+CGFloat(x)),y:side*(0.5+CGFloat(y)));cg.rotate(by:CGFloat(turns) * CGFloat.pi / 2)
            let w=image.size.width*scale,h=image.size.height*scale
            image.draw(in:CGRect(x:-w/2,y:-h/2,width:w,height:h))
        }
    }
}
struct BookDefaultsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form {
        Section("导入"){Picker("TXT 编码",selection:$model.encoding){Text("自动识别").tag(nil as TextEncoding?);ForEach(TextEncoding.allCases,id:\.rawValue){Text($0.rawValue).tag(Optional($0))}}}
        Section("新建整理方案"){Picker("简繁转换",selection:$model.preferences.script){Text("不转换").tag("none");Text("转简体").tag("simplified");Text("转繁体").tag("traditional")};Toggle("合并连续空行",isOn:$model.preferences.collapseBlankLines);Toggle("清除行尾空白",isOn:$model.preferences.trimWhitespace);Toggle("修复可能的断行",isOn:$model.preferences.joinWrappedLines)}
        
    }.bookPage("书籍与文本")}
}
struct TypographyDefaultsSettings:View {
    @Bindable var model:Workspace
    var body:some View {
        ReadingStudio(style:Binding(get:{model.preferences.typography},set:{model.preferences.defaultTypography=$0}),defaults:true)
    }
}
struct SettingsRow: View {
    let name: String
    let image: String
    var value: String?
    var external = false
    var body: some View {
        HStack(spacing: 8) {
            MenuRow(name, image).layoutPriority(1)
            if let value { Text(value).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false) }
            if external { Image(systemName: "arrow.up.right").foregroundStyle(.secondary).accessibilityHidden(true) }
        }.contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
struct PermissionsSettings: View {
    let model: Workspace
    var body: some View {
        List {
            NavigationLink { UsageGuideView() } label: { SettingsRow(name: "使用说明", image: "book") }
            explanation("文件访问说明", "folder", "使用系统文件选择器读取所选文件，并复制到本地工作区。默认保留原文件。")
            explanation("资源说明", "textformat", "请使用有权嵌入和分享的字体与图片。字体需支持对应文字，缺字时阅读器可能改用备用字体。")
            explanation("隐私说明", "hand.raised", "书稿、模板、任务和日志保存在本机。主动查询书目时发送作品编号、ISBN 或书名与作者。七猫查询在网站受限时会从 GitHub 或 jsDelivr 获取书匠公开索引，在本机匹配作品。允许公开网页存档补查时，索引未命中会向 Internet Archive 发送七猫公开作品链接，不发送搜索词或书稿。导入链接或获取封面时会连接相应网站，不上传正文。分享时请先核对内容。")
        }.bookPage("权限与说明")
    }
    private func explanation(_ name: String, _ icon: String, _ text: String) -> some View {
        NavigationLink {
            ScrollView { Text(text).frame(maxWidth: .infinity, alignment: .leading).padding() }.bookPage(name)
        } label: { SettingsRow(name: name, image: icon) }
    }
}
struct ActivityLogView:View {
    let model:Workspace
    @State private var exported:URL?
    @State private var clearing=false
    @State private var checking=false
    @State private var result:String?
    var body:some View{List{
        Section{NavigationLink("查看日志"){ScrollView{Text(model.logText.isEmpty ? "尚未记录事件":model.logText).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding()}.bookPage("运行日志").onAppear{model.log("打开日志详情")}}
            NavigationLink("导出日志"){List{Button("生成日志文件"){export()};if let exported{ShareLink(item:exported){MenuRow("分享日志","square.and.arrow.up")}};Text("日志包含本机错误详情，分享前请检查。").font(.caption)}.bookPage("导出日志")}
            NavigationLink("本机导入目录"){LocalInboxView(model:model)};NavigationLink("导入自检"){Form{Button("运行内置样书自检"){checking=true;Task{let passed=await model.diagnosticImport();result=passed ? "通过：TXT 导入、项目保存、EPUB 导出及回读":"失败，请查看运行日志";checking=false}}.disabled(checking);if checking{ProgressView()};if let result{Text(result)};Text("不需要从文件管理器选择文件，不修改你的书库。用来区分引擎问题和系统文件选择问题。").font(.caption)}.bookPage("导入自检")}
            Button("清空日志",role:.destructive){clearing=true}}
        if let error=model.logStorageError{Section("存储状态"){Text(error).font(.caption).foregroundStyle(.orange)}}
    }.bookPage("日志").onAppear{model.log("进入日志页面")}.confirmationDialog("清空本机日志？",isPresented:$clearing){Button("清空",role:.destructive){model.clearLog();exported=nil}}
    }
    func export(){do{model.log("生成日志分享文件");let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true);try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);let url=dir.appendingPathComponent("BookCraft-log.txt");try Data(model.logText.utf8).write(to:url,options:.withoutOverwriting);exported=url}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}
}
struct AboutSettings: View {
    let model: Workspace
    var body: some View {
        List {
            NavigationLink { ActivityLogView(model:model) } label: { SettingsRow(name:"日志", image:"doc.text.magnifyingglass") }
            SettingsRow(name:"版本", image:"tag", value: Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
            SettingsRow(name:"构建", image:"hammer", value: Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—")
            Link(destination: URL(string:"https://github.com/Darkspace-As/bookcraft")!) {
                SettingsRow(name:"项目仓库", image:"chevron.left.forwardslash.chevron.right", external:true)
            }.buttonStyle(.plain).accessibilityLabel("项目仓库").accessibilityHint("在浏览器中打开 GitHub")
        }.bookPage("关于书匠")
    }
}
struct UsageGuideView:View{
    var body:some View{List{
        NavigationLink("组件代码自定义"){ScrollView{
            VStack(alignment:.leading,spacing:14){
                Text("进入扉页 → 自定义组件 → 选择组件 → 高级 → 代码自定义。").font(.body)
                Text("编辑器提供完整 JSON；仅修改需要的字段，保留其他字段，点击应用代码。修改后实时预览。").font(.body)
                Text("字段示例").font(.headline)
                Text("name：组件名称\nkind：text / cover / image / grid / divider / spacer / keyValue / seal\nvalue.field：title、author、category、listedDate、wordCount、custom 等\nvalue.text：自定义文字\nsize：字号（em）\nfontFamily：阅读器可用字体名\nweight：100–900\ncolor / fill：#RRGGBB\nalignment / placement：left / center / right\nwidth：百分比\n top / bottom / left / right / padding：em\nlineHeight / letterSpacing：行高和字距\nrule：solid / dashed / dotted / double / wave\nruleThickness：线宽\nimage：PNG/JPEG Base64").font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                Text("例如将 size 改为 1.5、color 改为 #252525。图片也可以直接通过界面导入，不必手写 Base64。代码为数据定义，不执行脚本。")
                Text("字体可用性与分页取决于阅读器；不保证像素一致。").foregroundStyle(.secondary)
            }.padding()
        }.bookPage("组件代码自定义")}
        NavigationLink("模板与组合"){ScrollView{Text("完整模板可以组合子模板，也可以直接修改配置。选择子模板后复制该版本的配置，后续子模板更新不会改动已经保存的完整模板。\n\n正文排版可选择仅覆盖已设置字段或整组替换。完整模板应用到项目时会替换相应设计和整理配置。子模板只修改对应类别。\n\n旧版文字变量：{{title}}、{{author}}、{{wordCount}}、{{edition}}。组件式扉页请优先使用字段绑定。\n\n流式 EPUB 的分页与页眉页脚由阅读器控制。").padding()}.bookPage("模板与组合")}
        NavigationLink("自定义桌面图标"){ScrollView{Text("系统原生图标只能切换应用内置的备用图标。导入的自定义图片可以编辑并保存，点击分享图标导出 PNG，再在快捷指令中创建打开书匠的快捷指令并添加到主屏幕，选择该图片。原应用图标仍保留在 App 资源库。").padding()}.bookPage("自定义桌面图标")}
        NavigationLink("页面与导出"){ScrollView{Text("底部导航仅在工作台、书库、模板、设置一级页面显示。系统支持时，开启滚动收起底栏后，在可滚动的一级页面向下滚动可收起；关闭后保持正常尺寸。\n\n恢复原书设计会移除项目新增设计，不修改原文件。已有 EPUB 的内联样式可能覆盖新增 CSS；页眉页脚是书匠预览设置。TXT 不保留封面、图片、字体及排版。\n\n单本转换只选一本书，批量转换最多选择 50 本。任务建立时复制输入与模板；原书不修改，涉及有损转换或文字修改仍保留确认。").padding()}.bookPage("页面与导出")}
        NavigationLink("正文与资源编辑"){ScrollView{Text("跨书复制只复制文字，不迁移图片、脚注、样式或链接。复杂 EPUB 中含链接、脚注及图片的段落受到保护；CSS 仅支持安全的本地子集。图片替换应使用相同格式，插入 PNG/JPEG 时使用安全文件名，单张最多 16 MiB。资源检查只报告候选，不自动删除。").padding()}.bookPage("正文与资源编辑")}
        NavigationLink("文件与封面"){ScrollView{Text("通过系统文件选择器导入模板 JSON、图片、字体和其他文件。封面可以从相册、文件、资源库或书库提取；批量任务按每本书保留原封面或匹配本地同名图片。原书不会被覆盖。").padding()}.bookPage("文件与封面")}
    }.bookPage("使用说明")}
}
struct AssetLibraryView:View {
    let model:Workspace
    @State private var assets:[LocalAsset]=[]
    @State private var status=""
    var body:some View{List{
        Section{Button("导入文件",systemImage:"plus"){model.chooseFiles(types:[.data,.item],multiple:true,origin:"资源库"){importFiles($0)}}.disabled(model.pickerActive)}
        if !status.isEmpty{Text(status).font(.caption).foregroundStyle(.secondary)}
        Section{ForEach(LocalAssetKind.allCases,id:\.self){kind in NavigationLink{AssetCategoryView(model:model,kind:kind)}label:{MenuRow(kind.label,kind == .image ? "photo":kind == .font ? "textformat":kind == .css ? "curlybraces":"folder", "\(assets.filter{$0.kind==kind}.count) 个")}}}
    }.bookPage("导入文件管理").onAppear{refresh()}}
    func importFiles(_ urls:[URL]){
        let scopes=urls.map{$0.startAccessingSecurityScopedResource()},store=model.assets
        Task{defer{for (i,url) in urls.enumerated() where scopes[i]{url.stopAccessingSecurityScopedResource()}}
            var count=0
            for url in urls.prefix(50){if await model.work(queueIfBusy:true,{_ in try store.add(url)}) != nil{count+=1}}
            refresh();status="已导入 \(count) / \(min(50,urls.count)) 个文件"
        }
    }
    func refresh(){do{assets=try model.assets.list()}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}
}
struct AssetCategoryView:View {
    let model:Workspace;let kind:LocalAssetKind
    @State private var assets:[LocalAsset]=[]
    @State private var query=""
    var body:some View{List{ForEach(assets.filter{$0.kind==kind && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))}){a in NavigationLink{AssetDetailView(model:model,asset:a)}label:{MenuRow(a.name,"doc",ByteCountFormatter.string(fromByteCount:Int64(a.size),countStyle:.file))}}}.searchable(text:$query).bookPage(kind.label).onAppear{do{assets=try model.assets.list()}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}}
}
struct AssetDetailView:View {
    let model:Workspace;let asset:LocalAsset
    @State private var deleting=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{List{LabeledContent("文件",value:asset.name);LabeledContent("大小",value:ByteCountFormatter.string(fromByteCount:Int64(asset.size),countStyle:.file));if let url=try? model.assets.file(asset){ShareLink(item:url)};Button("删除本地副本",role:.destructive){deleting=true}}.bookPage("文件详情").confirmationDialog("删除资源库副本？已嵌入项目的资源不受影响。",isPresented:$deleting){Button("删除",role:.destructive){do{try model.assets.remove(asset);if model.preferences.fontAsset==asset.id{model.preferences.fontAsset=nil;model.preferences.fontStyle="system";model.customFontName=nil};dismiss()}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}}}
}
struct AssetChoice:View {
    let model:Workspace;let kind:LocalAssetKind;let selected:(LocalAsset,Data)->Void
    @State private var assets:[LocalAsset]=[]
    @Environment(\.dismiss) private var dismiss
    var body:some View{List(assets.filter{$0.kind==kind}){a in Button(a.name){do{let data=try model.assets.bytes(a);selected(a,data);dismiss()}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}}.bookPage("从资源库选择").onAppear{do{assets=try model.assets.list()}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}}
}

struct LocalInboxView:View {
    let model:Workspace
    @State private var files:[URL]=[]
    @State private var status=""
    var body:some View{List{
        Section{Button("刷新文件"){refresh()};Text("在系统文件 App 中打开「我的 iPhone → 书匠 → Import」，复制 TXT 或 EPUB 到此目录。返回书匠刷新并选择文件导入。").font(.caption)}
        Section("可导入文件"){if files.isEmpty{Text("尚无文件").foregroundStyle(.secondary)};ForEach(files,id:\.self){url in Button{model.log("本机目录导入点击");Task{if let d=await model.importFile(url){status="已加入书库：\(d.title)"}}}label:{MenuRow(url.lastPathComponent,"doc.text")}.disabled(model.busy)}}
        if !status.isEmpty{Section{Text(status)}}
    }.bookPage("本机导入目录").onAppear{refresh()}}
    func refresh(){do{try FileManager.default.createDirectory(at:model.inboxURL,withIntermediateDirectories:true);files=try FileManager.default.contentsOfDirectory(at:model.inboxURL,includingPropertiesForKeys:[.isRegularFileKey],options:[.skipsHiddenFiles]).filter{["txt","epub"].contains($0.pathExtension.lowercased()) && (try? $0.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile)==true}.sorted{$0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending}}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}
}

private struct ConfigurationSection:View {
    let model:Workspace
    @State private var copied=false
    var body:some View{
        Section("AI 规则与模板"){
            NavigationLink{
                List{
                    Section("制作规则"){
                        Text("复制规则说明给外部 AI，补充你的要求，例如整理 TXT 的重复下载提示和异常空行，保留后记、书评和诗歌换行。")
                    }
                    Section("制作模板"){
                        Text("复制模板说明，请 AI 制作纸感模板，扉页显示书名和作者，信息页显示来源和简介，章节标题居中并保留脚注。")
                    }
                    Section("导入和检查"){
                        Text("先粘贴内容或选择文件。只有文件已真实托管时才使用 HTTPS 直链。书匠不会把书稿发给 AI。检查样例或选择自己的书试运行，满意后保存副本。")
                    }
                }.bookPage("如何让 AI 帮我制作")
            }label:{MenuRow("如何让 AI 帮我制作","questionmark.circle")}
            Button{copy(true)}label:{MenuRow("复制规则制作说明","doc.on.doc")}
            Button{copy(false)}label:{MenuRow("复制模板制作说明","doc.on.doc")}
            NavigationLink{ConfigurationEditor(model:model)}label:{MenuRow("粘贴 AI 返回内容","doc.on.clipboard")}
            NavigationLink{ConfigurationEditor(model:model,mode:.file)}label:{MenuRow("从文件导入","doc")}
            NavigationLink{ConfigurationEditor(model:model,mode:.link)}label:{MenuRow("从 HTTPS 链接导入","link")}
            NavigationLink{ConfigurationLibrary(model:model)}label:{MenuRow("已导入的规则与模板","books.vertical")}
        }.alert("制作说明已复制",isPresented:$copied){Button("好"){}}
    }
    func copy(_ rules:Bool){
        do{UIPasteboard.general.string=try ConfigurationImport.instructions(rules:rules);copied=true}
        catch{model.error="制作说明暂时无法生成。"}
    }
}

private struct ConfigurationLibrary:View{
    let model:Workspace
    @AppStorage("BookCraft.refinementRecipes.v1") private var stored=Data()
    @State private var removing:UUID?
    var body:some View{
        List{
            Section("我的方案"){
                if let list=try? RefinementRecipeCatalog.decode(stored){
                    if list.isEmpty{Text("尚无个人方案").foregroundStyle(.secondary)}
                    ForEach(list){item in
                        NavigationLink(item.name){
                            ConfigurationEditor(model:model,initial:(try? ConfigurationImport.export(item)) ?? "")
                        }.swipeActions{Button("删除",role:.destructive){removing=item.id}}
                    }
                }else{Text("方案库无法读取，原文件已保留。")}
            }
            Section("个人模板"){
                ForEach(TemplateKind.allCases,id:\.self){kind in
                    NavigationLink(kind.label){TemplateList(model:model,kind:kind)}
                }
            }
        }.bookPage("已导入的规则与模板")
        .confirmationDialog("删除这个个人方案？",isPresented:Binding(get:{removing != nil},set:{if !$0{removing=nil}}),titleVisibility:.visible){
            Button("删除",role:.destructive){
                do{
                    var items=try RefinementRecipeCatalog.decode(stored)
                    items.removeAll{$0.id==removing}
                    stored=try RefinementRecipeCatalog.encode(items)
                }catch{model.error="未能更新方案库。"}
            }
        }
    }
}

private struct ConfigurationEditor:View {
    enum Mode{case text,file,link}
    let model:Workspace,mode:Mode
    @State private var text:String
    @State private var url=""
    @State private var request:Task<Void,Never>?
    @State private var checked:CheckedConfiguration?
    @State private var message=""
    @State private var saved=false
    @State private var bookID:UUID?
    @State private var review:RefinementPreview?
    @State private var proof:TemplateProof?
    @AppStorage("BookCraft.refinementRecipes.v1") private var stored=Data()
    init(model:Workspace,mode:Mode = .text,initial:String=""){
        self.model=model;self.mode=mode;_text=State(initialValue:initial)
    }
    var body:some View {
        List{
            Section{
                if mode == .file {
                    Button("选择配置文件"){
                        model.chooseFiles(types:[.json,.plainText,.data],multiple:false,origin:"配置导入"){files in
                            if let file=files.first{run(file:file)}
                        }
                    }
                }else if mode == .link {
                    TextField("已托管文件的 HTTPS 直链",text:$url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("获取并检查"){run(link:url)}
                }
                if mode == .text || !text.isEmpty {
                    TextEditor(text:Binding(get:{text},set:{text=$0;clear()}))
                        .frame(minHeight:140).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .accessibilityLabel("配置内容")
                    Button("检查并试运行"){run()}.disabled(text.isEmpty)
                    if !text.isEmpty{ShareLink(item:text){Label("分享配置文本",systemImage:"square.and.arrow.up")}}
                }
                if mode == .text {
                    Button("试用内置规则示例"){text=(try? ConfigurationImport.example(rules:true)) ?? "";run()}
                    Button("试用纸感模板示例"){text=(try? ConfigurationImport.example(rules:false)) ?? "";run()}
                }
            }footer:{Text("支持 2 MB 以内的 JSON。请核对内容后再保存。")}.disabled(request != nil).onChange(of:url){clear()}
            if request != nil {
                ProgressView("正在检查配置")
                Button("取消"){request?.cancel();request=nil;clear()}
            }
            if !message.isEmpty {
                Section("需要修正"){
                    Text(message).textSelection(.enabled)
                    Button("复制给 AI 修正"){UIPasteboard.general.string="请按书匠制作说明修正以下问题，并仅返回完整 JSON。\n"+message}
                }
            }
            if let checked {
                Section(checked.name){
                    Text(checked.purpose)
                    LabeledContent("适用格式",value:checked.formats)
                    if let rule=checked.rule {
                        ForEach(rule.presets,id:\.self){Text($0.title)}
                        if let literal=rule.literal {Text("文字替换　\(literal.pattern) → \(literal.replacement)")}
                    }
                    if let t=checked.template {
                        LabeledContent("类型",value:t.kind.label)
                        if let design=t.recipe.design{
                            if let edition=design.edition {Text(edition.title)}
                            if let layout=design.infoPage?.layout{Text(layout.title+"信息页")}
                            if let size=design.typography?.sizeEm {Text("正文字号 \(size.formatted()) em")}
                        }
                    }
                    Picker("试运行用书",selection:$bookID){
                        Text("原创示例").tag(nil as UUID?)
                        ForEach(model.projects){Text($0.title).tag(Optional($0.id))}
                    }.onChange(of:bookID){run()}.disabled(request != nil)
                }
                results
                if (review != nil || proof != nil) && !saved{
                    Button("确认保存到个人库"){save(checked)}.disabled(model.busy)
                }
                if saved{Label("已保存副本",systemImage:"checkmark.circle")}
            }
        }.bookPage("检查并试运行").onDisappear{request?.cancel();request=nil}
    }

    @ViewBuilder var results:some View{
        if let review {
            Section("试运行结果"){
                ForEach(review.rules){item in LabeledContent(item.title,value:String(item.matches))}
                if !review.canApply{Text("这本书没有需要应用的更改。")}
                ForEach(review.examples){item in
                    VStack(alignment:.leading,spacing:4){Text(item.before).foregroundStyle(.secondary);Text(item.after)}
                }
            }
        }
        if let proof {
            Section("试运行结果"){
                ForEach(proof.warnings,id:\.self){Text($0)}
                NavigationLink("浏览套用后的成品"){
                    OutputPreview(publication:proof.publication,draft:proof.draft)
                }
            }
        }
    }
    func clear(){checked=nil;review=nil;proof=nil;message="";saved=false}
    func run(file:URL?=nil,link:String?=nil){
        clear()
        let original=text,store=model.store,id=bookID
        request=Task{
            defer{if !Task.isCancelled {request=nil}}
            do{
                let data:Data
                if let file {data=try await Task.detached{try ConfigurationImport.file(file)}.value}
                else if let link {
                    guard let target=URL(string:link) else{throw URLError(.badURL)}
                    data=try await ConfigurationImport.download(target)
                }else{data=Data(original.utf8)}
                try Task.checkCancellation()
                guard let raw=String(data:data,encoding:.utf8) else{throw URLError(.cannotDecodeContentData)}
                text=raw
                let item=try await Task.detached{try ConfigurationImport.check(data)}.value
                try Task.checkCancellation()
                checked=item
                let pair=try await Task.detached{()throws->(RefinementPreview?,TemplateProof?) in
                    let book=try id.map{try store.read($0)}
                    if let template=item.template {
                        return (nil,try store.proof(template,book:book))
                    }
                    return (try item.trial(in:store,book:book),nil)
                }.value
                try Task.checkCancellation()
                review=pair.0;proof=pair.1
            }catch{if !Task.isCancelled{message=(error as? ConfigurationIssue)?.errorDescription ?? (error is URLError ? "下载或解码失败，请检查网络和直链。":UserFacingError.message(error))}}
        }
    }
    func save(_ item:CheckedConfiguration){
        if let rule=item.rule {
            do{
                var list=try RefinementRecipeCatalog.decode(stored)
                guard !list.contains(where:{$0.name.lowercased()==rule.name.lowercased()}) else{message="name · 已有同名方案，请修改名称。";return}
                list.append(rule);stored=try RefinementRecipeCatalog.encode(list);saved=true
            }catch{message="方案库已满或无法读取，原数据已保留。"}
        }else if let template=item.template{
            let library=model.templates
            Task{if await model.work({_ in try library.duplicate(template,name:item.name)}) != nil{saved=true}}
        }
    }
}
