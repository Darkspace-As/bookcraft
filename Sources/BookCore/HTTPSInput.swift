import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One ephemeral session per request. All mutable buffers/callbacks stay on its serial delegate queue.
final class HTTPSInput:NSObject,URLSessionDataDelegate,@unchecked Sendable {
    let limit:Int,types:Set<String>
    private var bytes=Data()
    private var continuation:CheckedContinuation<Data,Error>?
    private var failure:Error?
    private init(limit:Int,types:Set<String>){self.limit=limit;self.types=types}

    static func fetch(_ url:URL,limit:Int,types:Set<String>,coverSource:URL?=nil)async throws->Data {
        guard url.scheme?.lowercased()=="https",url.user==nil,url.password==nil,
              !((url.host ?? "").isEmpty),url.port==nil || url.port==443,url.fragment==nil,
              url.absoluteString.utf8.count<4096 else{throw ConfigurationIssue("URL","请输入直接指向文件的 HTTPS 链接")}
        let delegate=HTTPSInput(limit:limit,types:types)
        let config=URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies=false;config.urlCredentialStorage=nil;config.urlCache=nil
        config.timeoutIntervalForRequest=15;config.timeoutIntervalForResource=25
        config.httpAdditionalHeaders=["User-Agent":"BookCraft/1.0.7 (+https://github.com/Darkspace-As/bookcraft)"]
        let queue=OperationQueue();queue.maxConcurrentOperationCount=1
        let session=URLSession(configuration:config,delegate:delegate,delegateQueue:queue)
        defer{session.finishTasksAndInvalidate()}
        var request=URLRequest(url:url)
        // Only a validated, canonical Douban book is the referring page for its own CDN.
        if let coverSource {
            let (source,id)=try BookSource.resolve(coverSource)
            guard source == .douban,coverSource == (try source.link(id)),
                  source.permitsCover(url,id:id) else{throw ConfigurationIssue("封面","封面与书目来源不匹配")}
            request.setValue(coverSource.absoluteString,forHTTPHeaderField:"Referer")
        }
        let task=session.dataTask(with:request)
        return try await withTaskCancellationHandler(operation:{
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation{ (c:CheckedContinuation<Data,Error>) in
                queue.addOperation {
                    if task.state == .canceling || task.state == .completed {
                        c.resume(throwing:CancellationError())
                    }else{
                        delegate.continuation=c
                        task.resume()
                    }
                }
            }
        },onCancel:{queue.addOperation{task.cancel()}})
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void){
        failure=ConfigurationIssue("URL","链接发生跳转，请使用最终文件的直接地址")
        completionHandler(nil)
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,completionHandler:@escaping @Sendable (URLSession.ResponseDisposition)->Void){
        if let http=response as? HTTPURLResponse,http.statusCode != 200 {
            failure=failure ?? ConfigurationIssue("URL","来源暂不可用（\(http.statusCode)）",httpStatus:http.statusCode)
        }else if !types.contains(response.mimeType?.lowercased() ?? "") {
            failure=ConfigurationIssue("URL","返回的文件类型不匹配")
        }else if response.expectedContentLength>limit {failure=ConfigurationIssue("URL","文件超过读取上限")}
        completionHandler(failure == nil ? .allow:.cancel)
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data){
        guard data.count<=limit-bytes.count else{failure=ConfigurationIssue("URL","文件超过读取上限");dataTask.cancel();return}
        bytes.append(data)
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?){
        let callback=continuation;continuation=nil
        if let e=failure ?? error {callback?.resume(throwing:e)}
        else{callback?.resume(returning:bytes)}
    }
}

extension ConfigurationImport {
    public static func download(_ url:URL)async throws->Data {
        try await HTTPSInput.fetch(url,limit:limit,types:["application/json","text/plain","application/octet-stream"])
    }
}
