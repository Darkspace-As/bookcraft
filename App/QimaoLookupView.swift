import SwiftUI
import WebKit
import BookCore

struct QimaoWork:Identifiable {
    let id:URL
}

/// This browser is independent of the offline, script-free EPUB preview.
/// It has no access to the draft, app credentials or the user's browser cookies.
struct QimaoLookupView:View {
    let work:QimaoWork
    let accept:(BookCandidate)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var status="正在打开七猫作品页…"
    @State private var request=0
    @State private var reload=0

    var body:some View{
        NavigationStack{
            VStack(spacing:8){
                Text(status).font(.callout).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.horizontal).accessibilityIdentifier("qimao-status")
                QimaoBrowser(page:work.id,request:request,status:$status,accept:accept)
                    .id(reload)
                Button("识别当前页"){request+=1}.buttonStyle(.borderedProminent)
                Text("只读取本页书目和封面地址。遇到网站验证，请按页面提示操作。")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }.bookPage("七猫作品页").toolbar{
                ToolbarItem(placement:.cancellationAction){Button("取消"){dismiss()}}
                ToolbarItem(placement:.topBarTrailing){
                    Button("重新加载"){status="正在重新打开作品页…";reload+=1}
                }
            }
        }
    }
}

private struct QimaoBrowser:UIViewRepresentable {
    let page:URL
    let request:Int
    @Binding var status:String
    let accept:(BookCandidate)->Void

    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeUIView(context:Context)->WKWebView{
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically=false
        let web=WKWebView(frame:.zero,configuration:config)
        web.navigationDelegate=context.coordinator
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--test-qimao-page") {
            // Original layout fixture, with no network resources.
            web.loadHTMLString("""
                <html><head><title>逍遥四公子免费阅读-七猫中文网</title>
                <link rel="canonical" href="https://www.qimao.com/shuku/1809361/">
                </head><body>
                <img data-src="https://cdn.qimao.com/bookimg/zww/upload/readerCover/520/1558519_360x480.jpg?time=1719540912">
                <h1>逍遥四公子</h1><span>9.3分</span><div>完结 签约作品 历史 架空历史</div>
                <p>作者： 修果 主角： 宁宸</p><div>635.11万字</div>
                <p>更新至 最新章节 2026-10-23 07:02:23</p></body></html>
                """,baseURL:page)
            return web
        }
        #endif
        web.load(URLRequest(url:page,timeoutInterval:25))
        return web
    }
    func updateUIView(_ web:WKWebView,context:Context){
        let coordinator=context.coordinator
        let previous=coordinator.parent.request
        coordinator.parent=self
        if request != previous {coordinator.read(web)}
    }
    static func dismantleUIView(_ web:WKWebView,coordinator:Coordinator){
        coordinator.stop()
        web.navigationDelegate=nil
        web.stopLoading()
    }

    @MainActor final class Coordinator:NSObject,WKNavigationDelegate {
        var parent:QimaoBrowser
        private var job:Task<Void,Never>?
        private var complete=false
        init(_ parent:QimaoBrowser){self.parent=parent}
        func stop(){job?.cancel();job=nil;complete=false}

        func webView(_ web:WKWebView,decidePolicyFor action:WKNavigationAction,
                     decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
            guard let frame=action.targetFrame,let url=action.request.url else{decisionHandler(.cancel);return}
            if !frame.isMainFrame {
                decisionHandler(url.scheme=="https" || url.absoluteString=="about:blank" ? .allow:.cancel)
                return
            }
            decisionHandler(BookSource.sameWork(parent.page.absoluteString,url.absoluteString) ? .allow:.cancel)
        }
        func webView(_ web:WKWebView,didStartProvisionalNavigation navigation:WKNavigation!){
            stop()
        }
        func webView(_ web:WKWebView,didFinish navigation:WKNavigation!){
            complete=true
            read(web)
        }
        func webView(_ web:WKWebView,didFail navigation:WKNavigation!,withError error:Error){failed(error)}
        func webView(_ web:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){failed(error)}
        func webViewWebContentProcessDidTerminate(_ web:WKWebView){failed(nil)}
        private func failed(_ error:Error?){
            if (error as? URLError)?.code == .cancelled{return}
            stop()
            parent.status="页面未能载入，请重新加载或返回复制书目。"
        }

        func read(_ web:WKWebView){
            job?.cancel()
            job=Task { [weak self,weak web] in
                guard let self,let web,!Task.isCancelled else{return}
                guard complete,let displayed=web.url,
                      BookSource.sameWork(parent.page.absoluteString,displayed.absoluteString) else{
                    parent.status="请等作品详情显示后再识别。"
                    return
                }
                do {
                    // The SDK also exposes an overload with an optional completion
                    // handler. Make receipt of a dictionary explicit.
                    let fields:[String:String]=try await withCheckedThrowingContinuation { reply in
                        web.evaluateJavaScript(Self.header,in:nil,in:.defaultClient) { result in
                            switch result {
                            case .success(let value):
                                guard let fields=value as? [String:String] else{
                                    reply.resume(throwing:BookError.conflict)
                                    return
                                }
                                reply.resume(returning:fields)
                            case .failure(let error):
                                reply.resume(throwing:error)
                            }
                        }
                    }
                    guard !Task.isCancelled,web.url==displayed else{return}
                    let item=try await BookLookup.shared.recognizeQimao(for:parent.page,displayed:displayed,fields:fields)
                    guard !Task.isCancelled,web.url==displayed else{return}
                    parent.accept(item)
                }catch{
                    guard !Task.isCancelled else{return}
                    parent.status="尚未读到完整书目。请在作品详情显示后点「识别当前页」，也可返回复制书目。"
                }
            }
        }

        // Fixed read-only script in an isolated content world. No user input
        // is interpolated, no form controls, cookies or chapter lists are read.
        private static let header = #"""
        (() => {
          const meta = key => document.querySelector('meta[property="'+key+'"]')?.content || '';
          const absolute = raw => {
            try { return raw ? new URL(raw,document.baseURI).href.slice(0,4096) : ''; }
            catch { return ''; }
          };
          const docTitle = document.title.trim();
          const title = docTitle.split('免费阅读')[0].trim();
          const heading = document.querySelector('h1');
          const name = title && docTitle.includes('免费阅读') ? title : heading?.innerText.trim();
          const text = document.body.innerText.slice(0,4096);
          const start = name ? text.indexOf(name) : -1;
          const header = start < 0 ? '' : text.slice(start,start+1000).split(/作品简介|内容简介|章节目录/)[0];
          const images = new Set();
          const writer = [...document.querySelectorAll('a')].slice(0,80)
            .find(a => /作\s*者\s*[:：]/.test(a.parentElement?.innerText.slice(0,30)));
          for (const img of [...document.images].slice(0,24)) {
            if (writer && (writer.compareDocumentPosition(img) & Node.DOCUMENT_POSITION_FOLLOWING)) break;
            const src = absolute(img.dataset.src || img.currentSrc || img.src);
            if (src.includes('/readerCover/')) images.add(src);
          }
          const og = absolute(meta('og:image'));
          return {location:location.href,canonical:document.querySelector('link[rel="canonical"]')?.href || '',
                  ogURL:absolute(meta('og:url')), title:(name || '').slice(0,128),header,
                  image:og.includes('/readerCover/') ? og : (images.size===1 ? [...images][0] : '')};
        })()
        """#
    }
}
