import SwiftUI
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
    var fontRights=false
    var script="none",collapseBlankLines=false,trimWhitespace=false,joinWrappedLines=false,hyphenation=false,wrapLongWords=false
    static func load()->Self{guard let data=UserDefaults.standard.data(forKey:"BookCraft.preferences"),let p=try? JSONDecoder().decode(Self.self,from:data) else{return Self()};return p}
    func save(){if let data=try? JSONEncoder().encode(self){UserDefaults.standard.set(data,forKey:"BookCraft.preferences")}}
    var color:Color{let n=UInt32(accent.dropFirst(),radix:16) ?? 0x426E56;return Color(red:Double((n>>16)&255)/255,green:Double((n>>8)&255)/255,blue:Double(n&255)/255)}
    var surface:Color {Color(uiColor:.systemGroupedBackground)}
    var scheme:ColorScheme?{appearance=="dark" ? .dark:appearance=="light" ? .light:nil}
    var dynamicSize:DynamicTypeSize?{switch textSize{case "small":.small;case "medium":.medium;case "large":.large;case "xLarge":.xLarge;case "xxLarge":.xxLarge;default:nil}}
    var plan:TextPlan {var p=TextPlan();p.script=ScriptConversion(rawValue:script) ?? .none;p.collapseBlankLines=collapseBlankLines;p.trimTrailingWhitespace=trimWhitespace;p.joinWrappedLines=joinWrappedLines;return p}
    var typography:Typography {var t=Typography();t.hyphenation=hyphenation ? true:nil;t.wrapLongWords=wrapLongWords ? true:nil;return t}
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
        Section{NavigationLink{BookDefaultsSettings(model:model)}label:{PrimaryMenuRow("书籍与文本","book.closed","编码、简繁转换与文本整理")};NavigationLink{TypographyDefaultsSettings(model:model)}label:{PrimaryMenuRow("排版增强","textformat","英文断词和默认排版")}}
        Section{NavigationLink{PermissionsSettings(model:model)}label:{MenuRow("权限与说明","lock.shield")};NavigationLink{UsageGuideView()}label:{MenuRow("使用说明","book")};NavigationLink{AboutSettings(model:model)}label:{MenuRow("关于书匠","info.circle")}}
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
struct IconSettings:View {
    let model:Workspace
    @State private var selection=UIApplication.shared.alternateIconName ?? ""
    var body:some View{List {
        ForEach(["","AppIconBlue","AppIconCyan"],id:\.self){name in Button{change(name)}label:{HStack{RoundedRectangle(cornerRadius:10).fill(name=="AppIconBlue" ? Color.blue.opacity(0.7):name=="AppIconCyan" ? Color.teal.opacity(0.7):DesignSystem.accent).frame(width:44,height:44).overlay{Image(systemName:"book.fill").foregroundStyle(.white)};Text(name=="AppIconBlue" ? "淡蓝":name=="AppIconCyan" ? "淡青":"墨绿").foregroundStyle(.primary);Spacer();if selection==name{Image(systemName:"checkmark")}}}}
        NavigationLink{CustomIconView(model:model)}label:{MenuRow("自定义图片图标","photo")}
        Text("内置图标可直接切换；自定义图片可通过快捷指令创建桌面入口。").font(.caption).foregroundStyle(.secondary)
    }.bookPage("应用图标")}
    func change(_ name:String){guard UIApplication.shared.supportsAlternateIcons else{model.error="当前安装方式不支持备用图标。";return};UIApplication.shared.setAlternateIconName(name.isEmpty ? nil:name){error in Task{@MainActor in if let error{model.error=error.localizedDescription}else{selection=name}}}}
}
struct BookDefaultsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form {
        Section("导入"){Picker("TXT 编码",selection:$model.encoding){Text("自动识别").tag(nil as TextEncoding?);ForEach(TextEncoding.allCases,id:\.rawValue){Text($0.rawValue).tag(Optional($0))}}}
        Section("新建整理方案"){Picker("简繁转换",selection:$model.preferences.script){Text("不转换").tag("none");Text("转简体").tag("simplified");Text("转繁体").tag("traditional")};Toggle("合并连续空行",isOn:$model.preferences.collapseBlankLines);Toggle("清除行尾空白",isOn:$model.preferences.trimWhitespace);Toggle("修复可能的断行",isOn:$model.preferences.joinWrappedLines)}
        Text("这些是新整理方案的默认值，仍须在项目内预览并确认。不会自动修改原书。").font(.caption).foregroundStyle(.secondary)
    }.bookPage("书籍与文本")}
}
struct TypographyDefaultsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form{Toggle("英文连字符断词",isOn:$model.preferences.hyphenation);Toggle("长单词自动换行",isOn:$model.preferences.wrapLongWords);Text("用于新排版方案。断词依赖 EPUB 文档语言及阅读器支持，不修改原始英文单词。").font(.caption).foregroundStyle(.secondary)}.bookPage("排版增强")}
}
struct PermissionsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form{Toggle("确认有权使用导入字体",isOn:$model.preferences.fontRights);NavigationLink("文件访问说明"){ScrollView{Text("使用系统文件选择器授权读取文件，复制到本地工作区。原文件默认不修改。").padding()}.bookPage("文件访问")};NavigationLink("资源与版权"){ScrollView{Text("仅导入、嵌入和分享自己有权使用的字体、图片和其他资源。").padding()}.bookPage("资源与版权")};NavigationLink("隐私说明"){ScrollView{Text("书籍、模板、任务及日志保存在本机。主动分享时由系统接收端处理。").padding()}.bookPage("隐私说明")}}.bookPage("权限与说明")}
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
struct CustomIconView:View {
    let model:Workspace
    @State private var image:UIImage?
    @State private var busy=false
    var url:URL{model.logsURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("BookCraftCustomIcon.png")}
    var body:some View{List{
        Section{if let image{Image(uiImage:image).resizable().scaledToFit().frame(width:112,height:112).clipShape(RoundedRectangle(cornerRadius:24)).frame(maxWidth:.infinity).padding(8)}
            Button("导入自定义图片",systemImage:"photo"){model.chooseFiles(types:[.image],multiple:false,origin:"自定义图标"){urls in if let u=urls.first{load(u)}}}.disabled(busy)
            if image != nil{ShareLink(item:url){MenuRow("导出图标图片","square.and.arrow.up")};Button("移除图片",role:.destructive){do{try FileManager.default.removeItem(at:url);image=nil}catch{model.log("技术详情："+String(describing:error));model.error=UserFacingError.message(error)}}}}
        Section("桌面图标"){Text("iOS 不允许应用直接用任意图片替换已安装应用的系统图标。可以将这里生成的 PNG 保存到文件或照片，在快捷指令中创建打开书匠的自定义桌面入口。").font(.caption)
            NavigationLink("设置步骤"){List{Text("1. 导出图标图片并保存到文件或照片。");Text("2. 在快捷指令中新建快捷指令，添加「打开 App」，选择书匠。");Text("3. 选择「添加到主屏幕」，点击图标选择刚保存的图片，再添加。");Text("原应用图标仍然存在，可以从主屏幕移除而保留在 App 资源库。")}.bookPage("自定义桌面图标")}
            Link("Apple 官方操作说明",destination:URL(string:"https://support.apple.com/guide/shortcuts/apd735880972/ios")!)
        }
    }.bookPage("自定义图片图标").onAppear{image=UIImage(contentsOfFile:url.path)}}
    func load(_ source:URL){let access=source.startAccessingSecurityScopedResource(),target=url;busy=true
        Task{defer{busy=false;if access{source.stopAccessingSecurityScopedResource()}}
            if let bytes=await model.work({_ in
                let data=try ImportFileAccess.read(source,limit:16*1024*1024)
                guard let src=CGImageSourceCreateWithData(data as CFData,nil),let cg=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1024] as CFDictionary) else{throw BookError.invalid("图标图片无法解码")}
                let pixels=1024
                guard let ctx=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:pixels*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{throw BookError.invalid("图标画布")}
                ctx.setFillColor(red:1,green:1,blue:1,alpha:1);ctx.fill(CGRect(x:0,y:0,width:pixels,height:pixels))
                let side=CGFloat(pixels),scale=max(side/CGFloat(cg.width),side/CGFloat(cg.height)),w=CGFloat(cg.width)*scale,h=CGFloat(cg.height)*scale
                ctx.interpolationQuality = .high;ctx.draw(cg,in:CGRect(x:(side-w)/2,y:(side-h)/2,width:w,height:h))
                let dataOut=NSMutableData()
                guard let icon=ctx.makeImage(),let destination=CGImageDestinationCreateWithData(dataOut as CFMutableData,UTType.png.identifier as CFString,1,nil) else{throw BookError.invalid("图标编码")}
                CGImageDestinationAddImage(destination,icon,nil);guard CGImageDestinationFinalize(destination) else{throw BookError.invalid("图标编码")}
                let png=dataOut as Data;try png.write(to:target,options:.atomic);return png
            }){image=UIImage(data:bytes);model.log("已生成自定义图标 PNG")}
        }
    }
}
struct AboutSettings:View {
    let model:Workspace
    var body:some View{List{NavigationLink{ActivityLogView(model:model)}label:{MenuRow("日志","doc.text.magnifyingglass")};LabeledContent("版本",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0.6");LabeledContent("构建",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "106");NavigationLink("使用说明"){UsageGuideView()};Link("项目仓库",destination:URL(string:"https://github.com/Darkspace-As/bookcraft")!)}.bookPage("关于书匠")}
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
