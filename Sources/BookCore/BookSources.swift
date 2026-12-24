import Foundation

public enum BookSource:String,CaseIterable,Codable,Sendable {
    case fanqie
    public var title:String{
        switch self {case .fanqie:"番茄"}
    }
    var prefix:String{
        switch self {case .fanqie:"https://fanqienovel.com/page/"}
    }
    public var status:String{
        switch self {case .fanqie:"公开作品详情，按链接或作品 ID 查询"}
    }
    public func link(_ identifier:String)throws->URL {
        guard identifier.range(of:#"^[0-9]{1,24}$"#,options:.regularExpression) != nil,
              let url=URL(string:prefix+identifier) else{throw ConfigurationIssue("作品 ID","请核对作品编号")}
        return url
    }
    public static func resolve(_ url:URL)throws->(BookSource,String){
        guard url.scheme=="https",url.port==nil,url.user==nil,url.password==nil else{throw ConfigurationIssue("链接","请使用作品详情页 HTTPS 链接")}
        for item in allCases where url.absoluteString.hasPrefix(item.prefix) {
            let path=url.pathComponents
            guard let id=path.last,let direct=try? item.link(id),direct.pathComponents==path else{continue}
            return (item,id)
        }
        throw ConfigurationIssue("链接","当前不支持这个地址，请检查来源与详情页链接")
    }
}

public actor BookLookup {
    public static let shared=BookLookup()
    private var cache=[URL:BookCandidate]()
    public init(){}
    public func lookup(_ link:URL,refresh:Bool=false)async throws->BookCandidate{
        let (source,id)=try BookSource.resolve(link)
        let url=try source.link(id)
        if !refresh,let hit=cache[url],Date().timeIntervalSince(hit.fetched)<900{return hit}
        let bytes=try await HTTPSInput.fetch(url,limit:4*1024*1024,types:["text/html","application/xhtml+xml"])
        try Task.checkCancellation()
        let result=try Bibliography.parse(bytes,url:url)
        if cache.count>=32,let old=cache.min(by:{$0.value.fetched<$1.value.fetched}){cache.removeValue(forKey:old.key)}
        cache[url]=result
        return result
    }
    public func cover(_ candidate:BookCandidate)async throws->Data{
        guard let raw=candidate.values[.cover],let url=URL(string:raw),let host=url.host,
              [".byteimg.com",".fqnovelpic.com"].contains(where:{host.hasSuffix($0)}) else {throw ConfigurationIssue("封面","此来源暂无可用的封面直链")}
        return try await HTTPSInput.fetch(url,limit:6*1024*1024,types:["image/png","image/jpeg","image/webp"])
    }
}

extension Bibliography {
    static func group(_ regex:String,_ html:String)->String? {
        guard let exp=try? NSRegularExpression(pattern:regex,options:[.caseInsensitive,.dotMatchesLineSeparators]),
              let hit=exp.firstMatch(in:html,range:NSRange(html.startIndex...,in:html)),hit.numberOfRanges>=2,
              let range=Range(hit.range(at:1),in:html) else{return nil}
        return String(html[range]).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    public static func parse(_ bytes:Data,url:URL)throws->BookCandidate{
        let (provider,id)=try BookSource.resolve(url)
        let invalid=ConfigurationIssue(provider.title,"未取得可核对的作品资料。请检查链接，稍后重试。")
        guard bytes.count<=4*1024*1024,let s=String(data:bytes,encoding:.utf8) else{throw invalid}
        var fields:[BibliographicField:String]=[.platformID:id,.sourceURL:url.absoluteString,.sourceName:provider.title]
        switch provider {
        case .fanqie:
            guard let raw=group(#"window\.__INITIAL_STATE__\s*=\s*(\{.*?\})\s*;"#,s),
                  let json=try? JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any],
                  let page=json["page"] as? [String:Any],page["bookId"] as? String==id else{throw invalid}
            fields[.title]=page["bookName"] as? String
            fields[.author]=page["author"] as? String
            fields[.synopsis]=page["abstract"] as? String
            fields[.cover]=page["thumbUrl"] as? String
            fields[.serialStatus]=group(#"class="info-label-yellow">([^<]+)"#,s)
            fields[.updated]=group(#"class="info-last-time">([0-9]{4}-[0-9]{2}-[0-9]{2})"#,s).flatMap(precision)
            if let number=page["wordNumber"] as? NSNumber{fields[.sourceWords]=number.stringValue}
            else{fields[.sourceWords]=page["wordNumber"] as? String}
            if let categories=page["categoryV2"] as? String,
               let list=try? JSONSerialization.jsonObject(with:Data(categories.utf8)) as? [[String:Any]] {
                let labels=list.compactMap{$0["Name"] as? String}
                fields[.tags]=labels.joined(separator:"、")
                fields[.category]=labels.first
            }
        }
        fields=fields.filter{!$0.value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.value.utf8.count<=65536}
        guard fields[.title] != nil,fields[.author] != nil else{throw invalid}
        return BookCandidate(id:url,values:fields,fetched:Date())
    }
}
