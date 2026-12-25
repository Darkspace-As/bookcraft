import SwiftUI
import WebKit
import BookCore

struct PreviewExportView:View {
    let model:Workspace;@Binding var draft:ProjectDraft;@Binding var dirty:Bool
    @State private var prepared:PreparedEPUB?
    @State private var showingPreview=false
    @State private var result:URL?;@State private var lossy=false
    @State private var format:BookFormat = .epub
    var body:some View { List {
        Section("预览") { Button("查看排版效果",systemImage:"eye"){let d=draft;Task{prepared=nil;result=nil;if let artifact=await model.work({try $0.prepareEPUB(d)}){guard d.matches(draft) else{model.error="草稿已变化，请重新预览。";return};prepared=artifact;showingPreview=true}}}.disabled(model.busy)
            if let prepared,prepared.publication.documentCount>0 { NavigationLink { OutputPreview(publication:prepared.publication,draft:prepared.snapshot) } label:{MenuRow("打开预览","book","\(prepared.publication.documentCount) 个文档")};Text("可检查排版、图片和章节跳转。不同阅读器的显示可能有所不同。").font(.caption).foregroundStyle(.secondary) }
        }
        Section("质量检查") {NavigationLink{ResourceAuditView(model:model,draft:prepared?.snapshot ?? draft,initialReport:prepared?.report)}label:{MenuRow("EPUB 成品资源报告","checkmark.shield",prepared == nil ? "生成文件的依赖检查":"本次预览成品的报告")}}
        Section("文件名"){
            Toggle("书名和作者",isOn:Binding(get:{draft.useAuthorFilename==true},set:{draft.useAuthorFilename=$0;dirty=true;result=nil;prepared=nil}))
            Text(draft.outputStem+"."+format.rawValue).font(.footnote).foregroundStyle(.secondary)
        }
        Section("输出") { Picker("文件格式",selection:$format){Text("EPUB").tag(BookFormat.epub);Text("TXT").tag(BookFormat.txt)};if format == .txt {Text("TXT 不包含封面、图片、排版或字体。 ").font(.caption).foregroundStyle(.secondary)};Button("保存草稿并生成新文件",systemImage:"square.and.arrow.up"){if format == .txt && draft.format=="epub"{lossy=true}else{run(false)}}.disabled(model.busy);if let result {ShareLink(item:result){MenuRow("分享或存储成品","square.and.arrow.up",result.lastPathComponent)}} }
    }.bookPage("预览与导出").navigationDestination(isPresented:$showingPreview){if let prepared{OutputPreview(publication:prepared.publication,draft:prepared.snapshot)}}.confirmationDialog("转换为 TXT 将丢失 EPUB 样式、图片与链接结构。继续？",isPresented:$lossy,titleVisibility:.visible){Button("确认转换"){run(true)};Button("取消",role:.cancel){}}.onChange(of:format){result=nil}.onAppear{format=draft.preferredOutput ?? .epub} }
    func run(_ allow:Bool) {
        let d=draft,f=format,artifact=prepared;result=nil
        Task{
            if f == .epub{
                if let pair=await model.work({store in let ready=try artifact.flatMap{$0.snapshot.matches(d) ? $0:nil} ?? store.prepareEPUB(d);return (try store.savePrepared(ready,for:d),ready.url)}){draft=pair.0;dirty=false;model.upsert(pair.0);result=pair.1;prepared=nil}
                else{prepared=nil}
            }else if let saved=await model.work({try $0.save(d)}){
                draft=saved;dirty=false;model.upsert(saved);result=await model.work({try $0.export(saved,format:f,allowLossy:allow)})
            }
        }
    }
}
struct OutputPreview:View{
    let publication:IndexedPublication
    let design:BookDesign?
    @State private var page:Int
    @State private var anchor:String?
    @State private var history:[Int]=[]
    @State private var chapters=false
    @State private var filter=""
    @State private var revision=0
    private struct RenderedPage {
        let revision:Int
        let html:String
    }
    @State private var rendered:RenderedPage?
    @State private var visibleRevision:Int?
    @State private var failed=false
    init(publication:IndexedPublication,draft:ProjectDraft,initialPage:Int=0,initialAnchor:String?=nil){
        self.publication=publication;self.design=draft.effectiveDesign;_page=State(initialValue:initialPage);_anchor=State(initialValue:initialAnchor)
    }
    init(publication:IndexedPublication){
        self.publication=publication;self.design=nil;_page=State(initialValue:0);_anchor=State(initialValue:nil)
    }
    private var visibleDocuments:[Int]{
        let indexes=0..<publication.documentCount
        if filter.isEmpty{return Array(indexes)}
        return indexes.filter{publication.chapterTitle($0).localizedCaseInsensitiveContains(filter)}
    }
    var body:some View{VStack(spacing:0){
        HStack{Button("上一页",systemImage:"chevron.left"){anchor=nil;page-=1;revision+=1}.disabled(page==0);Spacer();Text("\(page+1) / \(publication.documentCount)").font(.caption.monospacedDigit());Spacer();Button("下一页",systemImage:"chevron.right"){anchor=nil;page+=1;revision+=1}.disabled(page+1>=publication.documentCount)}.padding().labelStyle(.iconOnly)
        if !history.isEmpty{Button("返回跳转前文档",systemImage:"arrow.uturn.backward"){if let old=history.popLast(){page=old;anchor=nil;revision+=1}}.font(.caption)}
        if let header=design?.typography?.previewHeader{PreviewFurniture(config:header,publication:publication,page:page)}
        ZStack{
            // Keep one isolated WebKit surface for this publication. A replacement
            // document is covered and inert until its own navigation finishes.
            if let rendered {
                SafePreview(html:rendered.html,navigate:{url in
                    let p=publication,request=rendered.revision
                    guard request==revision,visibleRevision==request,!failed else{return}
                    Task {
                        let target=await Task.detached{p.destination(url)}.value
                        guard let target,request==revision,!failed else{return}
                        if history.count>=50{history.removeFirst()}
                        history.append(page)
                        page=target.page
                        anchor=target.fragment
                        revision+=1
                    }
                },documentRevision:rendered.revision,documentResult:{request,success in
                    guard request==revision else{return}
                    visibleRevision=success ? request:nil
                    failed = !success
                })
                .allowsHitTesting(visibleRevision==revision && !failed)
                .accessibilityHidden(visibleRevision != revision || failed)
            }
            if failed || visibleRevision != revision {
                Color(uiColor:.systemBackground)
                if failed {
                    VStack{
                        Label("预览未能显示",systemImage:"exclamationmark.triangle")
                        Button("重新载入此页"){failed=false;revision+=1}
                    }
                }else{
                    ProgressView("读取当前文档")
                }
            }
        }
        if let footer=design?.typography?.previewFooter{PreviewFurniture(config:footer,publication:publication,page:page)}
    }.bookPage("成品排版预览").toolbar{
        ToolbarItem(placement:.topBarTrailing){
            Button("目录",systemImage:"list.bullet"){filter="";chapters=true}
        }
    }.sheet(isPresented:$chapters){
        NavigationStack{
            List(visibleDocuments,id:\.self){i in
                Button{
                    if history.count>=50{history.removeFirst()}
                    history.append(page);page=i;anchor=nil;revision+=1;chapters=false
                }label:{
                    HStack{
                        Text(String(i+1)).monospacedDigit().foregroundStyle(.secondary)
                        let label=publication.chapterTitle(i)
                        Text(label.isEmpty ? "文档 "+String(i+1):label)
                        if page==i{Image(systemName:"checkmark").accessibilityLabel("当前页面")}
                    }
                }
            }.searchable(text:$filter,prompt:"查找章节")
            .bookPage("目录").toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){chapters=false}}}
        }
    }.task(id:revision){
        let request=revision,p=publication,i=page,a=anchor,d=design
        failed=false
        let worker=Task.detached(priority:.userInitiated){try p.previewHTML(page:i,design:d,anchor:a)}
        do {
            let html=try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
            guard !Task.isCancelled,request==revision else{return}
            rendered=RenderedPage(revision:request,html:html)
        } catch {
            if !Task.isCancelled,request==revision {failed=true}
        }
    }}
}
private struct PreviewFurniture:View {
    let config:PageFurniture,publication:IndexedPublication,page:Int
    func label(_ item:PageLabel)->String {
        switch item{case .none:return "";case .title:return publication.title;case .author:return publication.author;case .chapter:return publication.chapterTitle(page);case .documentNumber:return "\(page+1) / \(publication.documentCount)";case .custom:return String(config.custom.prefix(256))}
    }
    func bounded(_ value:Double?,fallback:Double,range:ClosedRange<Double>)->CGFloat{let v=value ?? fallback;return CGFloat(v.isFinite ? min(range.upperBound,max(range.lowerBound,v)):fallback)}
    var body:some View{
        HStack(spacing:4){Text(label(config.left)).frame(maxWidth:.infinity,alignment:.leading);Text(label(config.center)).frame(maxWidth:.infinity);Text(label(config.right)).frame(maxWidth:.infinity,alignment:.trailing)}
            .font(.system(size:bounded(config.size,fallback:12,range:8...24),design:config.font == .serif ? .serif:config.font == .monospace ? .monospaced:.default))
            .lineLimit(1).foregroundStyle(.secondary)
            .padding(.top,bounded(config.top,fallback:6,range:0...40)).padding(.bottom,bounded(config.bottom,fallback:6,range:0...40))
            .padding(.leading,bounded(config.leading,fallback:16,range:0...40)).padding(.trailing,bounded(config.trailing,fallback:16,range:0...40))
    }
}
struct SafePreview:UIViewRepresentable {
    let html:String;let navigate:(URL)->Void
    var onThumbnailLoad:((Bool)->Void)? = nil
    var documentRevision:Int? = nil
    var documentResult:((Int,Bool)->Void)? = nil
    // Only bundled sample jackets share this ephemeral store. User books stay isolated.
    @MainActor private static let galleryData = WKWebsiteDataStore.nonPersistent()
    final class Coordinator:NSObject,WKNavigationDelegate {
        var navigate:(URL)->Void
        var loadedHTML:String?
        var thumbnailResult:((Bool)->Void)?
        var documentResult:((Int,Bool)->Void)?
        var revision:Int?
        var pending:WKNavigation?
        func finish(_ navigation:WKNavigation?,success:Bool){
            if let revision {
                guard let navigation,navigation === pending else{return}
                pending=nil
                documentResult?(revision,success)
            }else{
                thumbnailResult?(success)
            }
        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
            finish(navigation,success:true)
        }
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {
            finish(navigation,success:false)
        }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
            finish(navigation,success:false)
        }
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
            pending=nil
            if let revision {documentResult?(revision,false)}
            thumbnailResult?(false)
        }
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
        let config=WKWebViewConfiguration()
        config.websiteDataStore = onThumbnailLoad == nil ? .nonPersistent() : Self.galleryData
        config.defaultWebpagePreferences.allowsContentJavaScript=false
        let web=WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate=context.coordinator
        if documentRevision != nil {
            // Match the default HTML canvas behind unpainted WebKit tiles.
            web.isOpaque=false
            web.backgroundColor = .white
            web.scrollView.backgroundColor = .white
            web.underPageBackgroundColor = .white
        }
        if onThumbnailLoad != nil {web.scrollView.isScrollEnabled=false}
        return web
    }
    func updateUIView(_ web:WKWebView,context:Context) {
        let coordinator=context.coordinator
        coordinator.navigate=navigate
        coordinator.thumbnailResult=onThumbnailLoad
        coordinator.documentResult=documentResult
        guard coordinator.revision != documentRevision || coordinator.loadedHTML != html else{return}
        coordinator.pending=nil
        coordinator.revision=documentRevision
        coordinator.loadedHTML=html
        let load=web.loadHTMLString(html,baseURL:nil)
        if let revision=documentRevision {
            coordinator.pending=load
            if load == nil {
                DispatchQueue.main.async {
                    guard coordinator.revision==revision else{return}
                    coordinator.documentResult?(revision,false)
                }
            }
        }
    }
    static func dismantleUIView(_ web:WKWebView,coordinator:Coordinator){
        web.navigationDelegate=nil
        coordinator.pending=nil
        coordinator.documentResult=nil
        web.stopLoading()
    }
}

struct ResourceAuditView:View {
    let model:Workspace;let draft:ProjectDraft
    @State private var report:ResourceAuditReport?
    var initialReport:ResourceAuditReport?=nil
    var body:some View {List {
        Section {if initialReport==nil{Button("检查实际 EPUB 成品",systemImage:"checkmark.shield"){let d=draft;Task{report=await model.work{store in let b=try store.book(d);let bytes=try BookEngine.export(b,as:.epub,design:d.effectiveDesign);return try ResourceAudit.inspect(BookEngine.parse(bytes,format:.epub))}}}.disabled(model.busy)}}
        if let report {Section("统计"){LabeledContent("资源大小",value:ByteCountFormatter.string(fromByteCount:Int64(report.totalBytes),countStyle:.file));LabeledContent("引用",value:String(report.references));LabeledContent("缺失引用",value:String(report.missing.count));LabeledContent("未登记引用",value:String(report.unlisted.count));LabeledContent("候选资源",value:String(report.candidates.count));LabeledContent("检查范围",value:report.coverageLimited ? "存在限制":"已检查支持的引用")}
            Section("报告详情"){NavigationLink("缺失引用（\(report.missing.count)）"){AuditRows(title:"缺失引用",rows:report.missing)};NavigationLink("未登记引用（\(report.unlisted.count)）"){AuditRows(title:"未登记引用",rows:report.unlisted)};NavigationLink("候选资源（\(report.candidates.count)）"){AuditRows(title:"候选资源",rows:report.candidates)};NavigationLink("检查限制（\(report.limitations.count)）"){AuditRows(title:"检查限制",rows:report.limitations)}}
            Section{ShareLink(item:report.text){MenuRow("分享检查报告","square.and.arrow.up","纯文本，不含正文及图片")}}
        }
    }.bookPage("成品资源报告").onAppear{if report==nil{report=initialReport}}}
}
private struct AuditRows:View {
    let title:String;let rows:[String]
    @State private var query=""
    var body:some View {List {if rows.isEmpty{Text("没有此类记录").foregroundStyle(.secondary)};ForEach(rows.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)},id:\.self){Text($0).font(.caption).textSelection(.enabled)}}.bookPage(title).searchable(text:$query)}
}
