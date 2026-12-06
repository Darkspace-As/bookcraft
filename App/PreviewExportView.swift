import SwiftUI
import WebKit
import BookCore

struct PreviewExportView:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var preview:Book?;@State private var page=0
    @State private var result:URL?;@State private var lossy=false
    @State private var format:BookFormat = .epub
    var body:some View { List {
        Section("预览") { Button("生成成品预览",systemImage:"eye"){let d=draft;Task{if let b=await model.work({store in try BookEngine.parse(BookEngine.export(store.book(d),as:.epub,design:d.design),format:.epub)}){preview=b;page=0}}}.disabled(model.busy)
            if let preview,!preview.chapters.isEmpty { NavigationLink { OutputPreview(book:preview,draft:draft) } label:{MenuRow("打开预览","book","\(preview.chapters.count) 个文档")};Text("安全预览使用实际成品结构、生成样式、限额内 PNG / JPEG 和脚注和跨文档导航；授权且限额内的新增字体可预览。原 CSS 及阅读器显示仍需验收。 ").font(.caption).foregroundStyle(.secondary) }
        }
        Section("输出") { Picker("文件格式",selection:$format){Text("EPUB").tag(BookFormat.epub);Text("TXT").tag(BookFormat.txt)};if format == .txt {Text("TXT 不包含封面、图片、排版或字体。 ").font(.caption).foregroundStyle(.secondary)};Button("保存草稿并生成新文件",systemImage:"square.and.arrow.up"){if format == .txt && draft.format=="epub"{lossy=true}else{run(false)}}.disabled(model.busy);if let result {ShareLink(item:result){MenuRow("分享或存储成品","square.and.arrow.up",result.lastPathComponent)}} }
    }.navigationTitle("预览与导出").confirmationDialog("转换为 TXT 将丢失 EPUB 样式、图片与链接结构。继续？",isPresented:$lossy,titleVisibility:.visible){Button("确认转换"){run(true)};Button("取消",role:.cancel){}}.onChange(of:format){result=nil}.onAppear{format=draft.preferredOutput ?? .epub} }
    func run(_ allow:Bool) { let d=draft,f=format;result=nil;Task { if let saved=await model.work({try $0.save(d)}) {draft=saved;dirty=false;model.upsert(saved);result=await model.work({try $0.export(saved,format:f,allowLossy:allow)})} } }
}
struct OutputPreview:View {
    let book:Book;let draft:ProjectDraft;@State private var page=0;@State private var anchor:String?;@State private var history:[Int]=[];@State private var revision=0
    var body:some View { VStack(spacing:0) { HStack{Button("上一页",systemImage:"chevron.left"){anchor=nil;page-=1;revision+=1}.disabled(page==0);Spacer();Text("\(page+1) / \(book.chapters.count)").font(.caption.monospacedDigit());Spacer();Button("下一页",systemImage:"chevron.right"){anchor=nil;page+=1;revision+=1}.disabled(page+1>=book.chapters.count)}.padding().labelStyle(.iconOnly)
        if !history.isEmpty {Button("返回跳转前文档",systemImage:"arrow.uturn.backward"){if let old=history.popLast(){page=old;anchor=nil;revision+=1}}.font(.caption)}
        if let html=try? PreviewRenderer.html(book:book,page:page,design:draft.design,anchor:anchor) { SafePreview(html:html,navigate:{url in if let target=PreviewRenderer.destination(url,book:book){if history.count>=50{history.removeFirst()};history.append(page);page=target.page;anchor=target.fragment;revision+=1}}).id(revision) } else { ContentUnavailableView("预览不可用",systemImage:"exclamationmark.triangle") }
    }.navigationTitle("成品排版预览").navigationBarTitleDisplayMode(.inline) }
}
private struct SafePreview:UIViewRepresentable {
    let html:String;let navigate:(URL)->Void
    final class Coordinator:NSObject,WKNavigationDelegate {
        let navigate:(URL)->Void
        init(navigate:@escaping (URL)->Void){self.navigate=navigate}
        func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping (WKNavigationActionPolicy)->Void) {
            let url=navigationAction.request.url
            if let url,url.scheme=="bookcraft-preview"{decisionHandler(.cancel);if navigationAction.navigationType == .linkActivated{navigate(url)};return}
            let allowed=url?.scheme=="about" && url?.host==nil && (navigationAction.navigationType == .other || url?.fragment != nil)
            decisionHandler(allowed ? .allow:.cancel)
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(navigate:navigate)}
    func makeUIView(context:Context)->WKWebView {
        let config=WKWebViewConfiguration();config.websiteDataStore = .nonPersistent();config.defaultWebpagePreferences.allowsContentJavaScript=false
        let web=WKWebView(frame:.zero,configuration:config);web.navigationDelegate=context.coordinator;web.loadHTMLString(html,baseURL:nil);return web
    }
    func updateUIView(_ web:WKWebView,context:Context) {}
}
