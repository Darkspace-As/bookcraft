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
        case .qimao:"输入作品链接或编号。优先查七猫，遇到网站验证时尝试书匠索引和已允许的公开存档。"
        case .qidian:"通过起点公开移动页查询，支持桌面或移动作品链接与作品 ID。"
        case .kindle:"仅保存美国站链接或 ASIN。未连接 Creators API。"
        }
    }
    public var identifierOnly:Bool {self == .kindle}

    public func reference(_ text:String)throws->BookCandidate {
        let url=try inputURL(text)
        let (_,id)=try Self.resolve(url)
        let field:BibliographicField=self == .kindle ? .asin:.platformID
        return BookCandidate(id:url,values:[field:id,.sourceURL:url.absoluteString,.sourceName:title],fetched:Date())
    }

    func detailURL(_ id:String)throws->URL {
        let canonical=try link(id)
        if self == .qidian,let mobile=URL(string:"https://m.qidian.com/book/"+id+"/") {return mobile}
        return canonical
    }
    public func inputURL(_ text:String)throws->URL {
        let raw=text.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let input=URL(string:raw),input.scheme != nil else{return try link(raw)}
        let (actual,id)=try Self.resolve(input)
        guard self==actual else{throw ConfigurationIssue("来源","请选择与链接一致的来源（"+actual.title+"）。")}
        return try link(id)
    }
    public static func sameWork(_ left:String,_ right:String)->Bool {
        guard let a=URL(string:left),let b=URL(string:right),
              let x=try? resolve(a),let y=try? resolve(b) else{return false}
        return x.0==y.0 && x.1==y.1
    }
    func permitsCover(_ url:URL,id:String)->Bool {
        guard url.scheme=="https",url.user==nil,url.password==nil,url.port==nil,
              url.fragment==nil,let host=url.host?.lowercased(),url.absoluteString.utf8.count<4096 else{return false}
        switch self {
        case .douban:
            return host.range(of:#"^img[0-9]*\.doubanio\.com$"#,options:.regularExpression) != nil &&
                url.path.range(of:#"^/view/subject/[lsm]/public/[a-zA-Z0-9_-]+\.(?:jpg|jpeg|png|webp)$"#,options:.regularExpression) != nil
        case .qidian:
            let parts=url.pathComponents
            return host=="bookcover.yuewen.com" && parts.count==5 && parts[1]=="qdbimg" && parts[3]==id
        case .qimao:
            guard host=="cdn.qimao.com",let path=URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedPath else{return false}
            return path.range(of:#"^/bookimg/(?:[a-zA-Z0-9_-]+/){1,5}readerCover/[0-9]+/[a-zA-Z0-9_-]+\.(?:jpg|jpeg|png|webp)$"#,options:.regularExpression) != nil
        case .fanqie:return host.hasSuffix(".byteimg.com") || host.hasSuffix(".fqnovelpic.com")
        case .weRead:return host.hasSuffix(".image.myqcloud.com") || host=="cdn.weread.qq.com"
        case .kindle:return false
        }
    }
    public func link(_ identifier:String)throws->URL {
        let pattern=self == .weRead ? "^[A-Za-z0-9]{6,64}$":self == .kindle ? "^[A-Z0-9]{10}$":"^[0-9]{1,24}$"
        let suffix=[Self.qimao,.douban,.qidian].contains(self) ? "/":""
        guard identifier.range(of:pattern,options:.regularExpression) != nil,
              let url=URL(string:prefix+identifier+suffix) else{throw ConfigurationIssue("作品 ID","请核对作品编号")}
        return url
    }
    public static func resolve(_ url:URL)throws->(BookSource,String){
        guard url.scheme=="https",url.port==nil,url.user==nil,url.password==nil else{throw ConfigurationIssue("链接","请使用作品详情页 HTTPS 链接")}
        for item in allCases {
            let mobile=(item == .qidian || item == .qimao) && url.absoluteString.hasPrefix(item.prefix.replacingOccurrences(of:"//www.",with:"//m."))
            guard url.absoluteString.hasPrefix(item.prefix) || mobile else{continue}
            guard let id=url.pathComponents.last,let direct=try? item.link(id),
                  let parts=URLComponents(url:url,resolvingAgainstBaseURL:false) else{continue}
            let path="/"+direct.pathComponents.dropFirst().joined(separator:"/")
            guard parts.percentEncodedPath==path || parts.percentEncodedPath==path+"/" else{continue}
            return (item,id)
        }
        throw ConfigurationIssue("链接","当前不支持这个地址，请检查来源与详情页链接")
    }
}

public actor BookLookup {
    public static let shared=BookLookup()
    var lastIndex:QimaoIndex?
    var archivedBooks=[URL:BookCandidate]()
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
            return try source.reference(id)
        }
        let bytes=try await HTTPSInput.fetch(source.detailURL(id),limit:4*1024*1024,types:["text/html","application/xhtml+xml"])
        try Task.checkCancellation()
        let result=try Bibliography.parse(bytes,url:url)
        remember(result)
        return result
    }
    public func recognizeQimao(for page:URL,displayed:URL,fields:[String:String])throws->BookCandidate{
        try Task.checkCancellation()
        let result=try Bibliography.qimaoDocument(for:page,displayed:displayed,fields:fields)
        try Task.checkCancellation()
        remember(result)
        return result
    }
    private func remember(_ result:BookCandidate){
        archivedBooks[result.id]=nil
        if cache.count>=32,let old=cache.min(by:{$0.value.fetched<$1.value.fetched}){cache.removeValue(forKey:old.key)}
        cache[result.id]=result
    }
    public func cover(_ candidate:BookCandidate)async throws->Data{
        try Task.checkCancellation()
        let (provider,id)=try BookSource.resolve(candidate.id)
        guard let raw=candidate.values[.cover],let url=URL(string:raw),provider.permitsCover(url,id:id) else{
            throw ConfigurationIssue("封面","此来源暂无可用的封面直链")
        }
        let data=try await HTTPSInput.fetch(url,limit:6*1024*1024,types:["image/png","image/jpeg","image/webp"],
                                            coverSource:provider == .douban ? candidate.id:nil)
        try Task.checkCancellation()
        return try Self.checkedCover(data)
    }

    static func checkedCover(_ bytes:Data)throws->Data{
        // Some public JPEG responses end with a single line terminator after
        // EOI. Normalize only that transport artifact on this downloaded copy.
        var data=bytes
        if data.starts(with:[0xff,0xd8,0xff]) {
            if data.suffix(3)==[0xff,0xd9,0x0a]{data.removeLast()}
            else if data.suffix(4)==[0xff,0xd9,0x0d,0x0a]{data.removeLast(2)}
        }
        let webp=data.count>12 && data.starts(with:"RIFF".utf8) && data.dropFirst(8).starts(with:"WEBP".utf8)
        guard webp || PreviewRenderer.dimensions(data) != nil else{
            throw ConfigurationIssue("封面","取回的不是可识别的图片，请取消封面后继续")
        }
        return data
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
        let canonicalURL=try provider.link(id)
        var fields:[BibliographicField:String]=[.platformID:id,.sourceURL:canonicalURL.absoluteString,.sourceName:provider.title]
        switch provider {
        case .kindle:throw invalid
        case .qidian:try readQidian(s,id:id,fields:&fields)
        case .qimao:try readQimao(s,id:id,fields:&fields)
        case .douban,.weRead:
            guard let json=editionRecord(s,provider:provider,id:id) else{throw invalid}
            fields[.title]=json["name"] as? String
            let writers=json["author"] as? [[String:Any]] ?? [json["author"] as? [String:Any] ?? [:]]
            fields[.author]=writers.compactMap{$0["name"] as? String}.joined(separator:"、")
            fields[.isbn]=(json["isbn"] as? String).flatMap(isbn)
            let image=json["image"] as? String ?? (json["image"] as? [String:Any])?["url"] as? String
            for raw in [openGraph("image",in:s),image].compactMap({$0}) {
                if let url=URL(string:raw.hasPrefix("//") ? "https:"+raw:raw),provider.permitsCover(url,id:id) {
                    fields[.cover]=url.absoluteString
                    break
                }
            }
            fields[.synopsis]=openGraph("description",in:s)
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
        if let raw=fields[.cover] {
            let address=raw.hasPrefix("//") ? "https:"+raw:raw
            fields[.cover]=URL(string:address).flatMap{provider.permitsCover($0,id:id) ? $0.absoluteString:nil}
        }
        fields=fields.filter{!$0.value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.value.utf8.count<=65536}
        guard fields[.title] != nil,fields[.author] != nil else{throw invalid}
        return BookCandidate(id:canonicalURL,values:fields,fetched:Date())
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
    // The first JSON-LD script may describe the website, not the work.
    // Never mix global edition fields with an ambiguous list of books.
    private static func editionRecord(_ html:String,provider:BookSource,id:String)->[String:Any]? {
        let pattern = #"<script\b[^>]*\stype\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script\s*>"#
        guard let regex=try? NSRegularExpression(pattern:pattern,options:[.caseInsensitive,.dotMatchesLineSeparators]) else{return nil}
        let scripts=regex.matches(in:html,range:NSRange(html.startIndex...,in:html))
        guard scripts.count<=32 else{return nil}
        var result:[String:Any]?
        for script in scripts {
            guard let range=Range(script.range(at:1),in:html),
                  let json=try? JSONSerialization.jsonObject(with:Data(html[range].utf8)) else{continue}
            let rows=json as? [[String:Any]] ?? [json as? [String:Any] ?? [:]]
            for row in rows {
                let graph=row["@graph"] as? [[String:Any]] ?? []
                for record in [row]+graph where record["@type"] as? String=="Book" {
                    guard result==nil,let direct=record["url"] as? String,let canonical=URL(string:direct),
                          let identity=try? BookSource.resolve(canonical),identity.0==provider,identity.1==id else{return nil}
                    result=record
                }
            }
        }
        return result
    }

    private static func openGraph(_ key:String,in html:String)->String? {
        let head=String(html.prefix(262144)).components(separatedBy:"</head>").first ?? ""
        let pattern = #"<meta\b[^>]*\sproperty\s*=\s*["']og:"# + key + #"["'][^>]*>"#
        guard let tag=group("("+pattern+")",head) else{return nil}
        return (group(#"\scontent\s*=\s*"([^"]+)""#,tag) ?? group(#"\scontent\s*=\s*'([^']+)'"#,tag)).map(plain)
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

extension Bibliography {
    // Treat structured data as JSON. Never run scripts or request chapter URLs.
    private static func novelDate(_ raw:String?) -> String? {
        guard let raw else{return nil}
        return group(#"^([0-9]{4}-[0-9]{2}-[0-9]{2})(?:T|\s|$)"#,raw).flatMap(precision)
    }

    static func readQidian(_ html:String,id:String,fields:inout [BibliographicField:String])throws {
        let invalid=ConfigurationIssue("起点","无法核对移动页的作品编号和书目，请检查作品链接或稍后重试。")
        let page=try BookSource.qidian.link(id).absoluteString
        guard let book=editionRecord(html,provider:.qidian,id:id),
              let identity=book["identifier"] as? [String:Any],
              identity["propertyID"] as? String=="QIDIAN_BOOK_ID",identity["value"] as? String==id,
              let link=book["url"] as? String,BookSource.sameWork(link,page),
              let title=book["name"] as? String,let author=(book["author"] as? [String:Any])?["name"] as? String else{throw invalid}
        if let same=book["sameAs"] as? String,!BookSource.sameWork(same,page){throw invalid}
        fields[.title]=title
        fields[.author]=author
        fields[.category]=book["genre"] as? String
        fields[.language]=book["inLanguage"] as? String
        fields[.synopsis]=(book["description"] as? String).map(plain)
        fields[.cover]=book["image"] as? String ?? (book["image"] as? [String:Any])?["url"] as? String
        // On a serial detail page datePublished describes its listing, not a print edition.
        fields[.listedDate]=novelDate(book["datePublished"] as? String)
        fields[.updated]=novelDate(book["dateModified"] as? String)
        let properties=book["additionalProperty"] as? [[String:Any]] ?? []
        fields[.serialStatus]=properties.first{$0["name"] as? String=="连载状态"}?["value"] as? String

        if let raw=group(#"<script\b[^>]*\bid=["']vite-plugin-ssr_pageContext["'][^>]*>(.*?)</script>"#,html),
           let root=try? JSONSerialization.jsonObject(with:Data(raw.utf8)) as? [String:Any],
           let context=root["pageContext"] as? [String:Any],let props=context["pageProps"] as? [String:Any],
           let data=props["pageData"] as? [String:Any],let info=data["bookInfo"] as? [String:Any] {
            let pageID=info["bookId"] as? String ?? (info["bookId"] as? NSNumber)?.stringValue
            guard pageID==id,info["bookName"] as? String==title,info["authorName"] as? String==author else{throw invalid}
            if let words=info["wordsCnt"] as? Int,words>0{fields[.sourceWords]=String(words)}
            let labels=[info["chanName"],info["subCateName"]].compactMap{$0 as? String}
            fields[.tags]=labels.joined(separator:"、")
        }
    }
}

extension Bibliography {
    /// Parse a selection made by the reader. It is not a verified response or a cache entry.
    public static func qimaoSelection(_ text:String,for link:URL)throws->BookCandidate{
        let (source,id)=try BookSource.resolve(link)
        guard source == .qimao,text.utf8.count<=65536 else{throw ConfigurationIssue("七猫","请只复制作品页顶部的书目信息，最多 64 KB。")}
        let page=try source.link(id)
        let links=try NSRegularExpression(pattern:#"(?i)(?:www|m)\.qimao\.com/shuku/([0-9]+)"#)
        for hit in links.matches(in:text,range:NSRange(text.startIndex...,in:text)){
            guard let r=Range(hit.range(at:1),in:text),text[r]==id else{
                throw ConfigurationIssue("作品编号","复制的书目中含有其他作品链接，请重新核对。")
            }
        }
        var values=try qimaoHeader(text)
        values[.sourceURL]=page.absoluteString
        values[.sourceName]=source.title
        values[.platformID]=id
        return BookCandidate(id:page,values:values,fetched:Date(),isCopied:true)
    }

    static func qimaoHeader(_ raw:String)throws->[BibliographicField:String] {
        let problem=ConfigurationIssue("七猫","请从书名开始复制，包含连载状态和“作者”一行，不需要复制正文。")
        let text=raw.split(whereSeparator:\.isNewline).map{$0.trimmingCharacters(in:.whitespaces)}.filter{!$0.isEmpty}.joined(separator:"\n")
        guard let marker=text.range(of:#"作\s*者\s*[:：]"#,options:.regularExpression) else{throw problem}
        let first=String(text[..<marker.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
        let rest=String(text[marker.upperBound...]).trimmingCharacters(in:.whitespacesAndNewlines)
        guard let state=first.range(of:#"(?:连载中|已完结|完结|连载)(?=\s|签约|$)"#,options:.regularExpression),
              let author=group(#"^([^\s：:，,<>]{1,64}?)(?=\s|主角[:：]|$)"#,rest) else{throw problem}
        let head=String(first[..<state.lowerBound]).trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:#"\s*\d{1,2}(?:\.\d+)?\s*分$"#,with:"",options:.regularExpression)
        guard let name=head.split(separator:"\n").last?.trimmingCharacters(in:.whitespaces),
              !name.isEmpty,name.count<=128,!name.contains("://"),!name.contains("<"),!name.contains(">"),
              !author.contains("://") else{throw problem}
        var result:[BibliographicField:String]=[.title:name,.author:author,.serialStatus:String(first[state])]
        let labels=first[state.upperBound...].split(whereSeparator:\.isWhitespace).map(String.init)
            .filter{!["签约作品","签约","未签约","VIP"].contains($0)}
        if !labels.isEmpty,labels.count<=3,labels.allSatisfy({$0.count<=15 && $0.allSatisfy(\.isLetter)}) {
            result[.category]=labels.last
            result[.tags]=labels.joined(separator:"、")
        }
        let stats=String(rest.prefix(650))
        result[.sourceWords]=group(#"(?:^|\s)([0-9]{1,10}(?:\.[0-9]+)?\s*万?字)(?:\s|$)"#,stats)
        result[.updated]=group(#"更新至.{0,180}?(\d{4}-\d{2}-\d{2})(?:\s|$)"#,stats).flatMap(precision)
        return result
    }

    /// Only fields read from the currently displayed work. A manual paste never
    /// acquires a cover or becomes a verified cache entry through this path.
    public static func qimaoDocument(for requested:URL,displayed:URL,fields:[String:String])throws->BookCandidate {
        let problem=ConfigurationIssue("七猫","未能核对当前作品。请在作品详情显示后重新识别，或复制书目。")
        let (source,id)=try BookSource.resolve(requested)
        guard source == .qimao,BookSource.sameWork(requested.absoluteString,displayed.absoluteString),
              fields.count<=8,fields.values.allSatisfy({$0.utf8.count<=16384}),
              let location=fields["location"],BookSource.sameWork(location,requested.absoluteString),
              let title=fields["title"],let header=fields["header"] else{throw problem}
        for key in ["canonical","ogURL"] {
            if let url=fields[key],!url.isEmpty,!BookSource.sameWork(url,location){throw problem}
        }
        var values=try qimaoHeader(header)
        guard let name=values[.title],let author=values[.author],
              title==name || title.hasPrefix(name+"免费阅读") || title.hasPrefix(name+"-"),
              !author.isEmpty else{throw problem}
        let page=try source.link(id)
        values[.platformID]=id
        values[.sourceURL]=page.absoluteString
        values[.sourceName]=source.title
        values[.cover]=qimaoCover(fields["image"],id:id)
        return BookCandidate(id:page,values:values,fetched:Date())
    }

    private static func qimaoCover(_ value:String?,id:String)->String? {
        guard let value else{return nil}
        let raw=plain(value)
        guard let url=URL(string:raw.hasPrefix("//") ? "https:"+raw:raw),
              BookSource.qimao.permitsCover(url,id:id) else{return nil}
        return url.absoluteString
    }

    /// Never infer a cover from the numeric work ID. The CDN uses a separate
    /// image identifier. Only inspect images before the work's author line.
    private static func qimaoHero(_ html:String,id:String)->String?{
        let top=String(html.prefix(200_000))
        guard let marker=top.range(of:#"作\s*者\s*[:：]"#,options:.regularExpression) else{return nil}
        return qimaoCoverInHeader(String(top[..<marker.lowerBound]),id:id)
    }

    static func qimaoCoverInHeader(_ header:String,id:String)->String? {
        let tags=header.components(separatedBy:"<").filter{$0.hasPrefix("img ")}
        let urls=Set(tags.compactMap{tag in
            qimaoCover(group(#"\s(?:data-src|src)\s*=\s*["']([^"']*?/readerCover/[^"']+)["']"#,tag),id:id)
        })
        return urls.count==1 ? urls.first:nil
    }

    static func readQimao(_ html:String,id:String,fields:inout [BibliographicField:String])throws {
        let unavailable=ConfigurationIssue("七猫","未能核对作品详情，可打开七猫作品页，复制书目到本机识别。")
        let head=String(html.prefix(65536)).components(separatedBy:"</head>").first ?? ""
        let tags=head.components(separatedBy:"<").filter{$0.hasPrefix("meta ") || $0.hasPrefix("link ")}
        func meta(_ key:String)->String? {
            for tag in tags {
                let name=group(#"(?:property|name|rel)\s*=\s*["']([^"']+)["']"#,tag)
                if name==key,let raw=group(#"(?:content|href)\s*=\s*["']([^"']+)["']"#,tag){return plain(raw)}
            }
            return nil
        }
        let canonical=try BookSource.qimao.link(id).absoluteString
        let links=["canonical","og:url","og:novel:read_url"].compactMap(meta)
        // The site's server-rendered template has no canonical meta tag.
        // Require its own work-specific links and matching visible header.
        if html.contains("book-information") {
            guard links.allSatisfy({BookSource.sameWork($0.hasPrefix("//") ? "https:"+$0:$0,canonical)}) else{throw unavailable}
            let record=try qimaoWorkCard(html,id:id,hasCanonical:!links.isEmpty)
            if let name=meta("og:novel:book_name"),name != record[.title]{throw unavailable}
            if let author=meta("og:novel:author"),author != record[.author]{throw unavailable}
            fields.merge(record,uniquingKeysWith:{old,_ in old})
            return
        }
        guard !links.isEmpty else{
            if html.localizedCaseInsensitiveContains("captcha") || html.contains("访问验证"){
                throw ConfigurationIssue("七猫","网站需要在浏览器中验证。请打开七猫作品页，完成后再识别，或稍后重试。",verificationRequired:true)
            }
            throw unavailable
        }
        guard links.allSatisfy({BookSource.sameWork($0.hasPrefix("//") ? "https:"+$0:$0,canonical)}) else{throw unavailable}
        let body=String(html.prefix(200_000))
            .replacingOccurrences(of:#"(?is)<(?:head|script|style)\b[^>]*>.*?</(?:head|script|style)>"#,with:"",options:.regularExpression)
            .replacingOccurrences(of:#"(?i)</(?:h1|h2|div|p|li|section)>|<br\s*/?>"#,with:"\n",options:.regularExpression)
            .replacingOccurrences(of:"<[^>]{1,4096}>",with:" ",options:.regularExpression)
            .replacingOccurrences(of:"&nbsp;",with:" ").replacingOccurrences(of:"&amp;",with:"&")
        let visible=try? qimaoHeader(body)
        let title=meta("og:novel:book_name") ?? visible?[.title]
        let writer=meta("og:novel:author") ?? visible?[.author]
        guard let title,let writer,!title.isEmpty,!writer.isEmpty else{throw unavailable}
        if let visible {
            guard visible[.title]==title,visible[.author]==writer else{throw unavailable}
            fields.merge(visible,uniquingKeysWith:{old,_ in old})
        }
        fields[.title]=title
        fields[.author]=writer
        fields[.category]=meta("og:novel:category") ?? fields[.category]
        fields[.serialStatus]=meta("og:novel:status") ?? fields[.serialStatus]
        fields[.updated]=novelDate(meta("og:novel:update_time")) ?? fields[.updated]
        fields[.synopsis]=meta("og:description")
        fields[.cover]=qimaoCover(meta("og:image"),id:id) ?? qimaoHero(html,id:id)
    }
}
