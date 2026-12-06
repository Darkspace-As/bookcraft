import SwiftUI
import UIKit
import UniformTypeIdentifiers
import BookCore

struct AppPreferences:Codable {
    var accent="#426E56",appearance="system",fontStyle="system",textSize="system"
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
        Section{NavigationLink{AppearanceSettings(model:model)}label:{MenuRow("主题与外观","paintpalette")};NavigationLink{IconSettings(model:model)}label:{MenuRow("应用图标","app.badge")}}
        Section{NavigationLink{BookDefaultsSettings(model:model)}label:{MenuRow("书籍与文本","book.closed")};NavigationLink{TypographyDefaultsSettings(model:model)}label:{MenuRow("排版增强","textformat")}}
        Section{NavigationLink{PermissionsSettings(model:model)}label:{MenuRow("权限与说明","lock.shield")};NavigationLink{ActivityLogView(model:model)}label:{MenuRow("日志","doc.text.magnifyingglass")};NavigationLink{AboutSettings()}label:{MenuRow("关于书匠","info.circle")}}
    }.navigationTitle("设置").navigationBarTitleDisplayMode(.inline)}
}
struct AppearanceSettings:View {
    @Bindable var model:Workspace
    let colors=[("墨绿","#426E56"),("淡蓝","#709DC9"),("淡青","#58A7AC"),("浅紫","#A08FC4"),("暖橙","#C58C64"),("玫瑰","#C18499"),("石墨","#686E78")]
    var body:some View{Form {
        Section("主题"){Picker("明暗模式",selection:$model.preferences.appearance){Text("跟随系统").tag("system");Text("浅色").tag("light");Text("深色").tag("dark")}
            ForEach(colors,id:\.1){item in Button{model.preferences.accent=item.1}label:{HStack{Circle().fill(color(item.1)).frame(width:24,height:24);Text(item.0).foregroundStyle(.primary);Spacer();if model.preferences.accent==item.1{Image(systemName:"checkmark")}}}}
            ColorPicker("自定义颜色",selection:Binding(get:{model.preferences.color},set:{c in let ui=UIColor(c);var r:CGFloat=0,g:CGFloat=0,b:CGFloat=0,a:CGFloat=0;if ui.getRed(&r,green:&g,blue:&b,alpha:&a){model.preferences.accent=String(format:"#%02X%02X%02X",Int(r*255),Int(g*255),Int(b*255))}}),supportsOpacity:false)}
        Section{NavigationLink{AppFontSettings(model:model)}label:{MenuRow("字体与字号","textformat.size")}}
    }.navigationTitle("主题与外观")}
    func color(_ hex:String)->Color{var p=AppPreferences();p.accent=hex;return p.color}
}
struct AppFontSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form{
        Picker("界面字号",selection:$model.preferences.textSize){Text("跟随系统").tag("system");Text("小").tag("small");Text("中").tag("medium");Text("标准").tag("large");Text("大").tag("xLarge");Text("特大").tag("xxLarge")}
        Picker("界面字体",selection:$model.preferences.fontStyle){Text("系统默认").tag("system");Text("衬线").tag("serif");Text("圆体").tag("rounded");Text("等宽").tag("mono");if model.customFontName != nil{Text("自定义").tag("custom")}}
        NavigationLink{AssetChoice(model:model,kind:.font){asset,_ in do{let url=try model.assets.file(asset);guard let name=model.registerFont(url) else{throw BookError.unsupported("界面字体需要可注册的 TTF 或 OTF")};model.customFontName=name;model.preferences.fontAsset=asset.id;model.preferences.fontStyle="custom"}catch{model.error=String(describing:error)}}}label:{MenuRow("选择自定义字体","textformat")}
        Text("书匠 · 山海之间\nBookCraft 123").padding(.vertical,10)
    }.navigationTitle("字体与字号")}
}
struct IconSettings:View {
    let model:Workspace
    @State private var selection=UIApplication.shared.alternateIconName ?? ""
    var body:some View{List {
        ForEach(["","AppIconBlue","AppIconCyan"],id:\.self){name in Button{change(name)}label:{HStack{RoundedRectangle(cornerRadius:10).fill(name=="AppIconBlue" ? Color.blue.opacity(0.7):name=="AppIconCyan" ? Color.teal.opacity(0.7):DesignSystem.accent).frame(width:44,height:44).overlay{Image(systemName:"book.fill").foregroundStyle(.white)};Text(name=="AppIconBlue" ? "淡蓝":name=="AppIconCyan" ? "淡青":"墨绿").foregroundStyle(.primary);Spacer();if selection==name{Image(systemName:"checkmark")}}}}
        Text("iOS 只允许切换应用随包内置的备用图标。").font(.caption).foregroundStyle(.secondary)
    }.navigationTitle("应用图标")}
    func change(_ name:String){guard UIApplication.shared.supportsAlternateIcons else{model.error="当前安装方式不支持备用图标。";return};UIApplication.shared.setAlternateIconName(name.isEmpty ? nil:name){error in Task{@MainActor in if let error{model.error=error.localizedDescription}else{selection=name}}}}
}
struct BookDefaultsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form {
        Section("导入"){Picker("TXT 编码",selection:$model.encoding){Text("自动识别").tag(nil as TextEncoding?);ForEach(TextEncoding.allCases,id:\.rawValue){Text($0.rawValue).tag(Optional($0))}}}
        Section("新建整理方案"){Picker("简繁转换",selection:$model.preferences.script){Text("不转换").tag("none");Text("转简体").tag("simplified");Text("转繁体").tag("traditional")};Toggle("合并连续空行",isOn:$model.preferences.collapseBlankLines);Toggle("清除行尾空白",isOn:$model.preferences.trimWhitespace);Toggle("修复可能的断行",isOn:$model.preferences.joinWrappedLines)}
        Text("这些是新整理方案的默认值，仍须在项目内预览并确认。不会自动修改原书。").font(.caption).foregroundStyle(.secondary)
    }.navigationTitle("书籍与文本")}
}
struct TypographyDefaultsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form{Toggle("英文连字符断词",isOn:$model.preferences.hyphenation);Toggle("长单词自动换行",isOn:$model.preferences.wrapLongWords);Text("用于新排版方案。断词依赖 EPUB 文档语言及阅读器支持，不修改原始英文单词。").font(.caption).foregroundStyle(.secondary)}.navigationTitle("排版增强")}
}
struct PermissionsSettings:View {
    @Bindable var model:Workspace
    var body:some View{Form{Toggle("确认有权使用导入字体",isOn:$model.preferences.fontRights);NavigationLink("文件访问说明"){ScrollView{Text("使用系统文件选择器授权读取文件，复制到本地工作区。原文件默认不修改。").padding()}.navigationTitle("文件访问")};NavigationLink("资源与版权"){ScrollView{Text("仅导入、嵌入和分享自己有权使用的字体、图片和其他资源。").padding()}.navigationTitle("资源与版权")};NavigationLink("隐私说明"){ScrollView{Text("书籍、模板、任务及日志保存在本机。主动分享时由系统接收端处理。").padding()}.navigationTitle("隐私说明")}}.navigationTitle("权限与说明")}
}
struct ActivityLogView:View {
    let model:Workspace
    @State private var log=""
    @State private var exported:URL?
    @State private var clearing=false
    var body:some View{List{
        Section{NavigationLink("查看日志"){ScrollView{Text(log.isEmpty ? "暂无日志":log).font(.system(.caption,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding()}.navigationTitle("运行日志")};NavigationLink("导出日志"){List{Button("生成日志文件"){export()};if let exported{ShareLink(item:exported){MenuRow("分享日志","square.and.arrow.up")}};Text("日志包含本机错误详情，分享前请检查是否含有不希望公开的文件名。").font(.caption)}.navigationTitle("导出日志")};Button("清空日志",role:.destructive){clearing=true}}
    }.navigationTitle("日志").onAppear{refresh()}.confirmationDialog("清空本机日志？",isPresented:$clearing){Button("清空",role:.destructive){do{if FileManager.default.fileExists(atPath:model.logsURL.path){try FileManager.default.removeItem(at:model.logsURL)};refresh()}catch{model.error=String(describing:error)}}}}
    func refresh(){log=(try? String(contentsOf:model.logsURL,encoding:.utf8)) ?? ""}
    func export(){do{refresh();let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true);try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);let url=dir.appendingPathComponent("BookCraft-log.txt");try Data(log.utf8).write(to:url,options:.withoutOverwriting);exported=url}catch{model.error=String(describing:error)}}
}
struct AboutSettings:View {
    var body:some View{List{LabeledContent("版本",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.0.1");LabeledContent("构建",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "101");Link("使用说明",destination:URL(string:"https://github.com/Darkspace-As/bookcraft/blob/main/docs/USER_GUIDE.md")!);Link("项目仓库",destination:URL(string:"https://github.com/Darkspace-As/bookcraft")!)}.navigationTitle("关于书匠")}
}
struct AssetLibraryView:View {
    let model:Workspace
    @State private var assets:[LocalAsset]=[]
    @State private var importing=false
    var body:some View{List{
        Section{Button("导入文件",systemImage:"plus"){importing=true}}
        Section{ForEach(LocalAssetKind.allCases,id:\.self){kind in NavigationLink{AssetCategoryView(model:model,kind:kind)}label:{MenuRow(kind.label,kind == .image ? "photo":kind == .font ? "textformat":kind == .css ? "curlybraces":"folder", "\(assets.filter{$0.kind==kind}.count) 个")}}}
    }.navigationTitle("导入文件管理").onAppear{refresh()}.fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true){result in do{let urls=try result.get();let scopes=urls.map{$0.startAccessingSecurityScopedResource()};Task{defer{for (i,url) in urls.enumerated() where scopes[i]{url.stopAccessingSecurityScopedResource()}};let store=model.assets;for url in urls.prefix(50){_ = await model.work{_ in try store.add(url)}};refresh()}}catch{model.error=String(describing:error)}}}
    func refresh(){do{assets=try model.assets.list()}catch{model.error=String(describing:error)}}
}
struct AssetCategoryView:View {
    let model:Workspace;let kind:LocalAssetKind
    @State private var assets:[LocalAsset]=[]
    @State private var query=""
    var body:some View{List{ForEach(assets.filter{$0.kind==kind && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query))}){a in NavigationLink{AssetDetailView(model:model,asset:a)}label:{MenuRow(a.name,"doc",ByteCountFormatter.string(fromByteCount:Int64(a.size),countStyle:.file))}}}.searchable(text:$query).navigationTitle(kind.label).onAppear{do{assets=try model.assets.list()}catch{model.error=String(describing:error)}}}
}
struct AssetDetailView:View {
    let model:Workspace;let asset:LocalAsset
    @State private var deleting=false
    @Environment(\.dismiss) private var dismiss
    var body:some View{List{LabeledContent("文件",value:asset.name);LabeledContent("大小",value:ByteCountFormatter.string(fromByteCount:Int64(asset.size),countStyle:.file));if let url=try? model.assets.file(asset){ShareLink(item:url)};Button("删除本地副本",role:.destructive){deleting=true}}.navigationTitle("文件详情").confirmationDialog("删除资源库副本？已嵌入项目的资源不受影响。",isPresented:$deleting){Button("删除",role:.destructive){do{try model.assets.remove(asset);if model.preferences.fontAsset==asset.id{model.preferences.fontAsset=nil;model.preferences.fontStyle="system";model.customFontName=nil};dismiss()}catch{model.error=String(describing:error)}}}}
}
struct AssetChoice:View {
    let model:Workspace;let kind:LocalAssetKind;let selected:(LocalAsset,Data)->Void
    @State private var assets:[LocalAsset]=[]
    @Environment(\.dismiss) private var dismiss
    var body:some View{List(assets.filter{$0.kind==kind}){a in Button(a.name){do{let data=try model.assets.bytes(a);selected(a,data);dismiss()}catch{model.error=String(describing:error)}}}.navigationTitle("从资源库选择").onAppear{do{assets=try model.assets.list()}catch{model.error=String(describing:error)}}}
}
