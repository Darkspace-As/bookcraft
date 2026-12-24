import Foundation

public enum BookSource:String,CaseIterable,Codable,Sendable {
    case fanqie,qimao,weRead,douban,qidian,kindle
    public var title:String{SourceLayout(rawValue:rawValue)?.title ?? rawValue}
    var prefix:String{
        switch self {
        case .fanqie:"https://fanqienovel.com/page/"
        case .qimao:"https://www.qimao.com/shuku/"
        case .weRead:"https://weread.qq.com/web/bookDetail/"
        case .douban:"https://book.douban.com/subject/"
        case .qidian:"https://www.qidian.com/book/"
        case .kindle:"https://www.amazon.com/dp/"
        }
    }
    public var status:String{
        switch self {
        case .fanqie:"公开作品详情，按链接或作品 ID 查询"
        case .weRead:"按明确的作品链接或详情 ID 读取公开书目信息"
        case .douban:"读取公开版本条目，请核对 ISBN、译者和出版社"
        case .qimao,.qidian:"当前仅识别链接和 ID。未取得可验证的公开详情。"
        case .kindle:"仅保存美国站链接或 ASIN。未连接 Creators API。"
        }
    }
    public var identifierOnly:Bool {self == .kindle || self == .qidian || self == .qimao}
    public func link(_ identifier:String)throws->URL {
        let pattern=self == .weRead ? "^[A-Za-z0-9]{6,64}$":self == .kindle ? "^[A-Z0-9]{10}$":"^[0-9]{1,24}$"
        let suffix=[Self.qimao,.douban,.qidian].contains(self) ? "/":""
        guard identifier.range(of:pattern,options:.regularExpression) != nil,
              let url=URL(string:prefix+identifier+suffix) else{throw ConfigurationIssue("作品 ID","请核对作品编号")}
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
    private var available=Date.distantPast
    private var searchCache=[URL:(Date,[BookCandidate])]()
    private var cache=[URL:BookCandidate]()
    public init(){}
    public func lookup(_ link:URL,refresh:Bool=false)async throws->BookCandidate{
        let (source,id)=try BookSource.resolve(link)
        let url=try source.link(id)
        try Task.checkCancellation()
        if !refresh,let hit=cache[url],Date().timeIntervalSince(hit.fetched)<900{return hit}
        if source.identifierOnly {
            let k:BibliographicField=source == .kindle ? .asin:.platformID
            return BookCandidate(id:url,values:[k:id,.sourceURL:url.absoluteString,.sourceName:source.title],fetched:Date())
        }
        let bytes=try await HTTPSInput.fetch(url,limit:4*1024*1024,types:["text/html","application/xhtml+xml"])
        try Task.checkCancellation()
        let result=try Bibliography.parse(bytes,url:url)
        if cache.count>=32,let old=cache.min(by:{$0.value.fetched<$1.value.fetched}){cache.removeValue(forKey:old.key)}
        cache[url]=result
        return result
    }
    public func cover(_ candidate:BookCandidate)async throws->Data{
        guard let raw=candidate.values[.cover],let url=URL(string:raw),let host=url.host,
              [".byteimg.com",".fqnovelpic.com",".doubanio.com",".image.myqcloud.com"].contains(where:{host.hasSuffix($0)}) else {throw ConfigurationIssue("封面","此来源暂无可用的封面直链")}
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
        case .qidian,.qimao,.kindle:throw invalid
        case .douban,.weRead:
            guard let raw=group(#"<script[^>]*type=["']application/ld\+json["'][^>]*>(.*?)</script>"#,s),
                  let json=try? JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any],
                  json["@type"] as? String=="Book",let direct=json["url"] as? String,let canonical=URL(string:direct),
                  let identity=try? BookSource.resolve(canonical),identity.0==provider,identity.1==id else{throw invalid}
            fields[.title]=json["name"] as? String
            let writers=json["author"] as? [[String:Any]] ?? [json["author"] as? [String:Any] ?? [:]]
            fields[.author]=writers.compactMap{$0["name"] as? String}.joined(separator:"、")
            fields[.isbn]=(json["isbn"] as? String).flatMap(isbn)
            fields[.cover]=group(#"property="og:image"\s+content="([^"]+)""#,s).map(plain)
            fields[.synopsis]=group(#"property="og:description"\s+content="([^"]+)""#,s).map(plain)
            readEdition(s,provider:provider,fields:&fields)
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

extension Bibliography {
    static func plain(_ raw:String)->String {
        raw.replacingOccurrences(of:"<[^>]*>",with:" ",options:.regularExpression)
            .replacingOccurrences(of:"&nbsp;",with:" ")
            .replacingOccurrences(of:"&quot;",with:"\"").replacingOccurrences(of:"&amp;",with:"&")
            .replacingOccurrences(of:"&#39;",with:"'").replacingOccurrences(of:"&lt;",with:"<")
            .replacingOccurrences(of:"&gt;",with:">").replacingOccurrences(of:#"\s+"#,with:" ",options:.regularExpression)
            .trimmingCharacters(in:.whitespacesAndNewlines)
    }
    static func readEdition(_ html:String,provider:BookSource,fields:inout [BibliographicField:String]){
        func value(_ label:String)->String?{
            let pattern=provider == .weRead
                ? #"class="introDialog_content_pub_title">\s*"# + label + #"</span>\s*<span>([^<]+)</span>"#
                : #"class="pl">\s*"# + label + #"[:：]?\s*</span>\s*[:：]?\s*(.*?)<br\s*/?>"#
            return group(pattern,html).map(plain)
        }
        fields[.publisher]=value("出版社")
        fields[.translator]=value("译者")
        fields[.subtitle]=value("副标题")
        fields[.published]=(value("出版时间") ?? value("出版年")).flatMap(precision)
        fields[.sourceWords]=value("字数")?.replacingOccurrences(of:",",with:"")
    }
}

extension BookLookup {
    /// Supplementary edition search. Never take identifiers from a work-wide list.
    public func search(isbn:String="",title:String="",author:String="",refresh:Bool=false)async throws->[BookCandidate]{
        let fields="key,title,author_name,editions,editions.key,editions.title,editions.isbn,editions.publish_date,editions.publisher"
        var items=[URLQueryItem(name:"fields",value:fields),URLQueryItem(name:"limit",value:"5")]
        let code=Bibliography.isbn(isbn)
        if !isbn.isEmpty {
            guard let code else{throw ConfigurationIssue("ISBN","请核对 ISBN 校验位")}
            items.append(URLQueryItem(name:"isbn",value:code))
        }else{
            guard !title.isEmpty,!author.isEmpty else{throw ConfigurationIssue("检索","请提供 ISBN，或同时输入书名和作者")}
            items += [URLQueryItem(name:"title",value:title),URLQueryItem(name:"author",value:author)]
        }
        var parts=URLComponents();parts.scheme="https";parts.host="openlibrary.org";parts.path="/search.json";parts.queryItems=items
        guard let url=parts.url else{throw URLError(.badURL)}
        if !refresh,let hit=searchCache[url],Date().timeIntervalSince(hit.0)<1800{return hit.1}
        let slot=max(Date(),available)
        available=slot.addingTimeInterval(1.2)
        let delay=max(0,slot.timeIntervalSinceNow)
        if delay>0{try await Task.sleep(for:.seconds(delay))}
        let bytes=try await HTTPSInput.fetch(url,limit:1024*1024,types:["application/json"])
        try Task.checkCancellation()
        guard let root=try? JSONSerialization.jsonObject(with:bytes) as? [String:Any],let works=root["docs"] as? [[String:Any]] else{throw ConfigurationIssue("Open Library","无法读取检索结果")}
        var seen=Set<URL>(),list=[BookCandidate]()
        for work in works {
            guard let writers=work["author_name"] as? [String],!writers.isEmpty,
                  let editions=work["editions"] as? [String:Any],let records=editions["docs"] as? [[String:Any]] else{continue}
            for record in records {
                guard let key=record["key"] as? String,key.range(of:#"^/books/OL[0-9]+M$"#,options:.regularExpression) != nil,
                      let link=URL(string:"https://openlibrary.org"+key),let name=record["title"] as? String else{continue}
                let codes=(record["isbn"] as? [String] ?? []).compactMap(Bibliography.isbn)
                if let code,!codes.contains(code){continue}
                guard seen.insert(link).inserted else{continue}
                var values:[BibliographicField:String]=[.title:name,.author:writers.joined(separator:"、"),.sourceURL:link.absoluteString,.sourceName:"Open Library"]
                values[.isbn]=code ?? codes.first
                values[.publisher]=(record["publisher"] as? [String])?.first
                values[.published]=(record["publish_date"] as? [String])?.first.flatMap(Bibliography.precision)
                list.append(BookCandidate(id:link,values:values,fetched:Date()))
            }
        }
        if searchCache.count>=12{searchCache.removeAll()}
        searchCache[url]=(Date(),list)
        return list
    }
}
