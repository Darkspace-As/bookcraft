import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum BookFormat: String, Codable, Sendable { case txt, epub }
public struct Chapter: Sendable, Equatable {
    public let title: String
    public let text: String
    public var volume: String? = nil
}
public struct Book: Sendable {
    public let title: String
    public let author: String
    public let chapters: [Chapter]
    public let format: BookFormat
    let source: Data
    let resources: [String:Data]
    public func resourceData(at path:String)->Data? { resources[path] }
    public var resourcePaths: [String] { resources.keys.sorted() }
    public func resourceSize(at path:String) -> Int? { resources[path]?.count }
    public var navigation: [NavigationEntry] = []
    public var documentPaths: [String] = []
    public var details: BookDetails? = nil
    public var wordCount:Int { chapters.reduce(0){$0+$1.text.reduce(0){$0+($1.isWhitespace ? 0:1)}} }
    public var recognizedChapterCount:Int{
        guard format == .txt,chapters.count==1,let text=chapters.first?.text else{return chapters.count}
        var count=0
        text.enumerateLines{line,_ in if TextTransform.isHeading(line){count+=1}}
        return max(1,count)
    }
}
public struct NavigationEntry: Sendable, Equatable {
    public let title: String
    public let path: String
    public let fragment: String?
}
public struct Template: Codable, Sendable {
    var semanticTags:Bool?
    public var frontPage = false
    public var indent = 2.0
    public var paragraphSpacing = 0.6
    public var lineHeight = 1.8
    public init() {}
    func validate() throws {
        guard indent.isFinite, paragraphSpacing.isFinite, lineHeight.isFinite, (0...8).contains(indent), (0...4).contains(paragraphSpacing), (1...3).contains(lineHeight) else { throw BookError.invalid("template range") }
    }
}
final class XMLNode {
    let name: String; let attrs: [String:String]; var parts: [Part] = []
    enum Part { case text(String), node(XMLNode) }
    init(_ name: String,_ attrs: [String:String]) { self.name=name; self.attrs=attrs }
    var text: String { parts.map { switch $0 { case .text(let s): s; case .node(let n): n.text } }.joined() }
    var children: [XMLNode] { parts.compactMap { if case .node(let n)=$0 { return n }; return nil } }
    func all(_ name: String) -> [XMLNode] { (self.name==name ? [self]:[]) + children.flatMap { $0.all(name) } }
    var plain: String {
        if ["script","style","head"].contains(name) { return "" }
        if name=="br" { return "\n" }
        let s=parts.map { switch $0 { case .text(let t): t; case .node(let n): n.plain } }.joined()
        return ["p","div","li","h1","h2","h3","h4","section","blockquote","tr"].contains(name) ? s+"\n" : s
    }
}
final class XMLReader: NSObject, XMLParserDelegate {
    var root: XMLNode?; var stack=[XMLNode](); var count=0; var bad=false
    func parser(_ parser: XMLParser,didStartElement elementName: String,namespaceURI: String?,qualifiedName qName: String?,attributes attributeDict: [String:String]) {
        count += 1; guard stack.count<128, count<=200_000 else { bad=true; parser.abortParsing(); return }
        let node=XMLNode(String(elementName.split(separator:":").last ?? ""),attributeDict)
        if let parent=stack.last { parent.parts.append(.node(node)) } else { root=node }; stack.append(node)
    }
    func parser(_ parser: XMLParser,didEndElement elementName: String,namespaceURI: String?,qualifiedName qName: String?) { _=stack.popLast() }
    func parser(_ parser: XMLParser,foundCharacters string: String) { stack.last?.parts.append(.text(string)) }
    func parser(_ parser: XMLParser,foundCDATA CDATABlock: Data) { if let s=String(data:CDATABlock,encoding:.utf8) { stack.last?.parts.append(.text(s)) } }
    /// Only standardized, inert declarations are recognized. The original archive is never changed by parsing.
    static func sanitized(_ data:Data)throws->Data {
        guard var xml=String(data:data,encoding:.utf8),!xml.contains("\0") else{throw BookError.unsupported("XML encoding")}
        let prolog = #"\A(?:\uFEFF)?(?:\s|<!--[\s\S]*?-->|<\?[\s\S]*?\?>)*"#
        let pattern=prolog + #"(<!DOCTYPE\s+(html|ncx)(?:\s+(?:(PUBLIC)\s+("[^"<>]*"|'[^'<>]*')\s+|SYSTEM\s+)("[^"<>]*"|'[^'<>]*'))?\s*>)"#
        let regex=try NSRegularExpression(pattern:pattern)
        let ns=xml as NSString
        if let m=regex.firstMatch(in:xml,range:NSRange(location:0,length:ns.length)) {
            func value(_ i:Int)->String?{let r=m.range(at:i);return r.location==NSNotFound ? nil:ns.substring(with:r)}
            func unquote(_ s:String?)->String?{s.map{String($0.dropFirst().dropLast())}}
            let root=value(2) ?? "",publicID=unquote(value(4)),systemID=unquote(value(5))
            let known:[String:(String,String)]=[
                "www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd":("html","-//W3C//DTD XHTML 1.0 Strict//EN"),
                "www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd":("html","-//W3C//DTD XHTML 1.0 Transitional//EN"),
                "www.w3.org/TR/xhtml1/DTD/xhtml1-frameset.dtd":("html","-//W3C//DTD XHTML 1.0 Frameset//EN"),
                "www.w3.org/TR/xhtml11/DTD/xhtml11.dtd":("html","-//W3C//DTD XHTML 1.1//EN"),
                "www.daisy.org/z3986/2005/ncx-2005-1.dtd":("ncx","-//NISO//DTD ncx 2005-1//EN")
            ]
            if let systemID {
                let key=systemID.hasPrefix("https://") ? String(systemID.dropFirst(8)):systemID.hasPrefix("http://") ? String(systemID.dropFirst(7)):""
                guard let pair=known[key],pair.0==root,publicID==nil || publicID==pair.1 else{throw BookError.unsupported("XML unknown external DTD")}
            } else if root != "html" {throw BookError.unsupported("XML unknown DTD")}
            let mutable=NSMutableString(string:xml);mutable.replaceCharacters(in:m.range(at:1),with:"");xml=mutable as String
            guard xml.range(of:prolog+"<"+root+#"(?=[\s/>])"#,options:.regularExpression) != nil else{throw BookError.invalid("XML doctype root")}
            if root=="html" {
                // Resolve a small, fixed offline set to numeric references. Never expand declarations or recurse.
                let entities:[String:Int]=["nbsp":160,"iexcl":161,"cent":162,"pound":163,"yen":165,"sect":167,"copy":169,"laquo":171,"reg":174,"deg":176,"plusmn":177,"para":182,"middot":183,"raquo":187,"times":215,"divide":247,"ensp":8194,"emsp":8195,"thinsp":8201,"zwnj":8204,"zwj":8205,"lrm":8206,"rlm":8207,"ndash":8211,"mdash":8212,"lsquo":8216,"rsquo":8217,"sbquo":8218,"ldquo":8220,"rdquo":8221,"bdquo":8222,"dagger":8224,"Dagger":8225,"bull":8226,"hellip":8230,"permil":8240,"prime":8242,"Prime":8243,"lsaquo":8249,"rsaquo":8250,"euro":8364,"trade":8482,"minus":8722,"ne":8800,"le":8804,"ge":8805,"larr":8592,"rarr":8594]
                let re=try NSRegularExpression(pattern:#"<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<\?[\s\S]*?\?>|&([A-Za-z][A-Za-z0-9]*);"#)
                let source=xml as NSString,output=NSMutableString(string:xml)
                for hit in re.matches(in:xml,range:NSRange(location:0,length:source.length)).reversed() {
                    let r=hit.range(at:1);if r.location==NSNotFound{continue}
                    let name=source.substring(with:r)
                    if ["amp","lt","gt","quot","apos"].contains(name){continue}
                    guard let scalar=entities[name] else{throw BookError.unsupported("XML named entity: "+name)}
                    output.replaceCharacters(in:hit.range,with:"&#\(scalar);")
                }
                xml=output as String
            }
        }
        // Fail closed for all other declarations, including internal subsets and parameter entities.
        guard !xml.uppercased().contains("<!DOCTYPE"),!xml.uppercased().contains("<!ENTITY") else{throw BookError.unsupported("XML external/internal DTD")}
        return Data(xml.utf8)
    }
    static func parse(_ data: Data, file:String?=nil) throws -> XMLNode {
        do {
            let reader=XMLReader(),parser=XMLParser(data:try sanitized(data));parser.shouldResolveExternalEntities=false;parser.delegate=reader
            guard parser.parse(),!reader.bad,parser.parserError==nil,let root=reader.root else{throw BookError.invalid("XML line \(parser.lineNumber), column \(parser.columnNumber)")}
            return root
        } catch let error as BookError {
            guard let file else{throw error}
            switch error {
            case .unsupported(let reason):throw BookError.unsupported("\(file): \(reason)")
            case .invalid(let reason):throw BookError.invalid("\(file): \(reason)")
            case .limit(let reason):throw BookError.limit("\(file): \(reason)")
            default:throw error
            }
        }
    }

}
public enum BookEngine {
    static let mime=Data("application/epub+zip".utf8)
    static func path(_ href: String, relativeTo base: String) throws -> String {
        guard let decoded=href.removingPercentEncoding, !decoded.contains(":"), !decoded.contains("\\"), !decoded.contains("?"), !decoded.contains("#"), !decoded.hasPrefix("/") else { throw BookError.unsupported("resource URL") }
        var parts=base.split(separator:"/").dropLast().map(String.init)
        for p in decoded.split(separator:"/",omittingEmptySubsequences:false) {
            if p==".." { guard !parts.isEmpty else { throw BookError.invalid("resource traversal") }; parts.removeLast() }
            else if p != "." { parts.append(String(p)) }
        }
        let result=parts.joined(separator:"/"); guard ZIP.safe(result) else { throw BookError.invalid("resource path") }; return result
    }
    public static func load(_ url: URL, encoding: TextEncoding? = nil) throws -> Book {
        guard let format=BookFormat(rawValue:url.pathExtension.lowercased()) else { throw BookError.unsupported("extension") }
        return try parse(ImportFileAccess.read(url,limit:ZIP.totalLimit),format:format,title:url.deletingPathExtension().lastPathComponent,encoding:encoding)
    }
    public static func parse(_ data: Data, format: BookFormat, title: String = "Untitled", encoding: TextEncoding? = nil) throws -> Book {
        guard data.count<=ZIP.totalLimit else { throw BookError.limit("input size") }
        if format == .txt {
            guard data.count<=ZIP.entryLimit else { throw BookError.limit("TXT size") }
            let text=try TextImport.decode(data,encoding:encoding).text
            let found=BookMetadataRecognition.labeled(String(text.prefix(12000)))
            let resolved=found.title ?? title
            return Book(title:resolved,author:found.author ?? "",chapters:[Chapter(title:resolved,text:text)],format:format,source:data,resources:[:],details:found.details)
        }
        let files=try ZIP.read(data)
        return try scanEPUB(title:title,read:{files[$0]},exists:{files[$0] != nil},retainText:true,source:data,resources:files).book
    }
    /// The same OPF/spine/navigation checks serve materialized books and disk indexes.
    static func scanEPUB(title:String,read:(String)throws->Data?,exists:(String)->Bool,retainText:Bool,source:Data=Data(),resources:[String:Data]=[:])throws->(book:Book,wordCount:Int,characterCount:Int){
        guard try read("mimetype")==mime, let container=try read("META-INF/container.xml") else {throw BookError.invalid("EPUB container")}
        guard !exists("META-INF/encryption.xml") else { throw BookError.unsupported("encrypted EPUB") }
        let root=try XMLReader.parse(container,file:"META-INF/container.xml")
        guard let opf=root.all("rootfile").first?.attrs["full-path"], ZIP.safe(opf), let packageData=try read(opf) else { throw BookError.invalid("OPF path") }
        let package=try XMLReader.parse(packageData,file:opf)
        guard package.name=="package", let manifest=package.children.first(where:{$0.name=="manifest"}), let spine=package.children.first(where:{$0.name=="spine"}) else { throw BookError.invalid("OPF structure") }
        var items=[String:(String,String)](); var navPath:String?=nil
        for item in manifest.children where item.name=="item" {
            guard let id=item.attrs["id"], let href=item.attrs["href"], let type=item.attrs["media-type"], items[id]==nil else { throw BookError.invalid("manifest") }
            let resolved=try path(href,relativeTo:opf); guard exists(resolved) else { throw BookError.invalid("missing resource: \(resolved)") }; items[id]=(resolved,type)
            if (item.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("nav") { navPath=resolved }
        }
        var chapters=[Chapter](), seenSpine=Set<String>(), documentPaths=[String](); var textBytes=0,words=0,characters=0; let metadata=package.children.first(where:{$0.name=="metadata"})
        let opfTitle=BookMetadataRecognition.clean(metadata?.all("title").first?.text), opfAuthor=BookMetadataRecognition.clean(metadata?.all("creator").first?.text)
        var early=BookMetadataRecognition.Found()
        for ref in spine.children where ref.name=="itemref" {
            try Task.checkCancellation()
            guard let id=ref.attrs["idref"], seenSpine.insert(id).inserted, let (p,type)=items[id], let content=try read(p) else { throw BookError.invalid("spine reference") }
            guard type=="application/xhtml+xml" else { throw BookError.unsupported("spine media type") }
            let doc=try XMLReader.parse(content,file:p); guard let body=doc.all("body").first else { throw BookError.invalid("\(p): XHTML body") }
            let name=body.all("h1").first?.text ?? doc.all("title").first?.text ?? p
            let text=body.plain; textBytes += text.utf8.count
            if chapters.count<3, text.utf8.count<=24000 {
                let marker=(body.attrs["epub:type"] ?? "")+" "+name+" "+p
                let isFront=["titlepage","frontmatter","copyright","封面","扉页","书籍信息","简介","cover.xhtml","title.xhtml"].contains{marker.localizedCaseInsensitiveContains($0)}
                let found=BookMetadataRecognition.labeled(text,frontMatter:isFront)
                if early.title==nil{early.title=found.title};if early.author==nil{early.author=found.author}
                early.details.fillMissing(from:found.details)
            }
            guard textBytes<=ZIP.totalLimit else { throw BookError.limit("spine text") }
            for character in text{characters+=1;if !character.isWhitespace{words+=1}}
            chapters.append(Chapter(title:name,text:retainText ? text:""));documentPaths.append(p)
        }
        guard !chapters.isEmpty else { throw BookError.invalid("empty spine") }
        var navigation=[NavigationEntry]()
        func addLink(_ label:String,_ href:String,_ base:String) throws {
            let parts=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
            let target=parts.first.map(String.init) ?? ""
            let resolved=target.isEmpty ? base : try path(target,relativeTo:base)
            guard exists(resolved) else { throw BookError.invalid("missing navigation target") }
            let fragment=parts.count==2 ? String(parts[1]) : nil
            navigation.append(NavigationEntry(title:label,path:resolved,fragment:fragment))
        }
        if let navPath, let navData=try read(navPath) {
            let navDoc=try XMLReader.parse(navData,file:navPath)
            if let toc=navDoc.all("nav").first(where:{ ($0.attrs["epub:type"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("toc") }) {
                for link in toc.all("a") { if let href=link.attrs["href"] { try addLink(link.text,href,navPath) } }
            }
        } else if let id=spine.attrs["toc"], let (ncx, _)=items[id], let ncxData=try read(ncx) {
            let doc=try XMLReader.parse(ncxData,file:ncx)
            for point in doc.all("navPoint") {
                if let href=point.children.first(where:{$0.name=="content"})?.attrs["src"] { try addLink(point.children.first(where:{$0.name=="navLabel"})?.text ?? href,href,ncx) }
            }
        }
        var details=BookMetadataRecognition.opf(metadata,identifier:package.attrs["unique-identifier"])
        details.fillMissing(from:early.details)
        let bookTitle=opfTitle ?? early.title ?? title, author=opfAuthor ?? early.author ?? ""
        return (Book(title:bookTitle,author:author,chapters:chapters,format:.epub,source:source,resources:resources,navigation:navigation,documentPaths:documentPaths,details:details),words,characters)
    }
    static func escape(_ s: String) throws -> String {
        guard s.unicodeScalars.allSatisfy({ $0.value==9 || $0.value==10 || $0.value==13 || (0x20...0xd7ff).contains($0.value) || (0xe000...0xfffd).contains($0.value) || (0x10000...0x10ffff).contains($0.value) }) else { throw BookError.invalid("XML character") }
        return s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }
    public static func export(_ book: Book, as format: BookFormat, template: Template = Template(), allowLossy: Bool = false, design: BookDesign? = nil) throws -> Data {
        try template.validate()
        if let design {
            guard format == .epub else { throw BookError.unsupported("design requires EPUB output") }
            return try DesignEngine.export(book,design:design,template:template)
        }
        if format == .txt {
            if book.format == .epub && !allowLossy { throw BookError.lossyConversion }
            return Data(book.chapters.map(\.text).joined(separator:"\n").utf8)
        }
        if book.format == .epub {
            // V0.1 preserves the original EPUB byte-for-byte; no pretend restyling.
            guard !template.frontPage, template.indent==2, template.paragraphSpacing==0.6, template.lineHeight==1.8 else { throw BookError.unsupported("EPUB restyling deferred") }
            return book.source
        }
        let plan=try txtEPUBEntries(book,template:template)
        let output=try ZIP.write(count:plan.count,entry:plan.entry)
        _=try parse(output,format:.epub);return output
    }
    private static func txtEPUBEntries(_ book:Book,template:Template)throws->(count:Int,entry:(Int)throws->(String,Data)){
        try template.validate()
        let title=try escape(book.title), author=try escape(book.author), identifier=UUID().uuidString
        let css="body{line-height:\(template.lineHeight)}p{white-space:pre-wrap;text-indent:\(template.indent)em;margin:0 0 \(template.paragraphSpacing)em}h1{text-align:center;font-size:1.2em}"
        let header="<html xmlns=\"http://www.w3.org/1999/xhtml\" xml:lang=\"zh-CN\"><head><title>\(title)</title><link rel=\"stylesheet\" href=\"style.css\"/></head><body>"
        var prefix:[(String,Data)]=[("mimetype",mime),("META-INF/container.xml",Data("<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" version=\"1.0\"><rootfiles><rootfile full-path=\"EPUB/book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>".utf8)),("EPUB/style.css",Data(css.utf8))]
        var manifest="<item id=\"css\" href=\"style.css\" media-type=\"text/css\"/><item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>", spine="", nav=""
        var activeVolume: String? = nil
        if template.frontPage {
            prefix.append(("EPUB/front.xhtml",Data((header+"<h1>\(title)</h1><p>\(author)</p></body></html>").utf8)))
            manifest += "<item id=\"front\" href=\"front.xhtml\" media-type=\"application/xhtml+xml\"/>"; spine += "<itemref idref=\"front\"/>"
        }
        for (i,c) in book.chapters.enumerated() {
            try Task.checkCancellation()
            let id="c\(i+1)", name=try escape(c.title)
            manifest += "<item id=\"\(id)\" href=\"\(id).xhtml\" media-type=\"application/xhtml+xml\"/>"; spine += "<itemref idref=\"\(id)\"/>"; if c.volume != activeVolume {
                if activeVolume != nil { nav += "</ol></li>" }
                activeVolume=c.volume
                if let volume=c.volume { nav += "<li><span>\(try escape(volume))</span><ol>" }
            }
            nav += "<li><a href=\"\(id).xhtml\">\(name)</a></li>"
        }
        if activeVolume != nil { nav += "</ol></li>" }
        let modified=ISO8601DateFormatter().string(from:Date())
        let opf="<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" unique-identifier=\"uid\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:identifier id=\"uid\">urn:uuid:\(identifier)</dc:identifier><dc:title>\(title)</dc:title><dc:language>zh-CN</dc:language>\(author.isEmpty ? "" : "<dc:creator>\(author)</dc:creator>")<meta property=\"dcterms:modified\">\(modified)</meta></metadata><manifest>\(manifest)</manifest><spine>\(spine)</spine></package>"
        let suffix:[(String,Data)]=[("EPUB/book.opf",Data(opf.utf8)),("EPUB/nav.xhtml",Data("<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" xml:lang=\"zh-CN\"><head><title>目录</title></head><body><nav epub:type=\"toc\"><h1>目录</h1><ol>\(nav)</ol></nav></body></html>".utf8))]
        let before=prefix.count,chapterCount=book.chapters.count
        return (before+chapterCount+suffix.count,{ index in
            if index<before{return prefix[index]}
            if index>=before+chapterCount{return suffix[index-before-chapterCount]}
            let i=index-before,c=book.chapters[i],id="c\(i+1)"
            let body=try paragraphs(c.text,title:c.title,semantic:template.semanticTags == true)
            return ("EPUB/\(id).xhtml",Data((header+body+"</body></html>").utf8))
        })
    }
    public static func convert(from source: URL,to destination: URL,template: Template = Template(),allowLossy: Bool = false, encoding: TextEncoding? = nil, plan: TextPlan? = nil, confirmChanges: Bool = false, design: BookDesign? = nil) throws {
        let original=try load(source,encoding:encoding)
        let book=try plan.map { try TextTransform.preview(original,plan:$0).accept(confirmChanges:confirmChanges) } ?? original
        try save(book,to:destination,protecting:source,template:template,allowLossy:allowLossy,design:design)
    }
    public static func save(_ book: Book,to destination: URL,protecting source: URL,template: Template = Template(),allowLossy: Bool = false,design: BookDesign? = nil) throws {
        guard source.standardizedFileURL.resolvingSymlinksInPath() != destination.standardizedFileURL.resolvingSymlinksInPath(), !FileManager.default.fileExists(atPath:destination.path) else { throw BookError.conflict }
        guard let format=BookFormat(rawValue:destination.pathExtension.lowercased()) else { throw BookError.unsupported("output extension") }
        if format == .txt {
            try template.validate();guard design==nil else{throw BookError.unsupported("design requires EPUB output")}
            try writeTXT(book,to:destination,allowLossy:allowLossy);return
        }
        if let design{try DesignEngine.save(book,to:destination,protecting:source,design:design,template:template);return}
        if book.format == .txt{
            let plan=try txtEPUBEntries(book,template:template)
            // Validate the staged archive before publishing it to the final path.
            let staging=destination.deletingLastPathComponent().appendingPathComponent(".verify-"+UUID().uuidString+".epub")
            defer{try? FileManager.default.removeItem(at:staging)}
            try ZIP.writeFile(to:staging,count:plan.count,entry:plan.entry)
            _=try IndexedPublication.open(staging,verifyAll:true)
            try FileManager.default.moveItem(at:staging,to:destination);return
        }
        let output=try export(book,as:format,template:template,allowLossy:allowLossy,design:design)
        try AtomicOutput.write(to:destination){try $0.write(contentsOf:output)}
    }
    static func writeTXT(_ book:Book,to destination:URL,allowLossy:Bool)throws {
        guard book.format != .epub || allowLossy else{throw BookError.lossyConversion}
        try AtomicOutput.write(to:destination){handle in
            var total=0,buffer=Data();buffer.reserveCapacity(64*1024)
            func flush()throws {guard buffer.count<=ZIP.totalLimit-total else{throw BookError.limit("TXT output bytes")};try handle.write(contentsOf:buffer);total+=buffer.count;buffer.removeAll(keepingCapacity:true)}
            for (index,chapter) in book.chapters.enumerated(){
                if index>0 {buffer.append(10);if buffer.count>=64*1024{try flush()}}
                for byte in chapter.text.utf8 {buffer.append(byte);if buffer.count>=64*1024{try flush()}}
            }
            if !buffer.isEmpty{try flush()}
        }
    }
}


/// Bounded, local metadata recognition. Explicit OPF metadata takes precedence
/// over labeled front-matter. Never infer ratings, synopsis or author from prose.
enum BookMetadataRecognition{
    struct Found{var title:String?;var author:String?;var details=BookDetails()}
    static func clean(_ value:String?)->String?{
        guard let value else{return nil}
        let text=value.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.utf8.count<=65536 else{return nil}
        return text
    }
    static func key(_ text:String)->String{
        text.lowercased().trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:" ",with:"").replacingOccurrences(of:"_",with:"").replacingOccurrences(of:"-",with:"")
    }
    static func assign(_ raw:String,_ value:String,to f:inout Found){
        guard let v=clean(value) else{return}
        let k=key(raw)
        switch k{
        case "书名","書名","作品名","title":if f.title==nil,v.utf8.count<=4096{f.title=v}
        case "作者","著者","author","creator":if f.author==nil,v.utf8.count<=4096{f.author=v}
        case "简介","簡介","内容简介","作品简介","内容簡介","description","synopsis","summary":if f.details.synopsis.isEmpty{f.details.synopsis=v}
        case "标签","標籤","tag","tags","subject":if f.details.tags.isEmpty{f.details.tags=v}
        case "类型","類型","分类","分類","类别","作品类型","category","genre","calibre:genre":if f.details.category==nil{f.details.category=v}
        case "上架","上架日期","上架时间","发布日期","listeddate","releasedate":if f.details.listedDate==nil{f.details.listedDate=v}
        case "连载","連載","连载状态","連載狀態","作品状态","serialstatus","status":if f.details.serialStatus==nil{f.details.serialStatus=v}
        case "来源","來源","source","platform":if f.details.sourceName==nil{f.details.sourceName=v}
        case "isbn":f.details.isbn=Bibliography.isbn(v)
        case "副标题","subtitle":f.details.subtitle=v
        case "来源链接","sourceurl":f.details.sourceURL=v
        case "平台id","platformid":f.details.platformID=v
        case "asin":f.details.asin=v
        case "书籍id","書籍id","作品id","bookid","identifier":if f.details.bookID==nil{f.details.bookID=v}
        case "评分","評分","rating","calibre:rating":if f.details.sourceRating==nil{f.details.sourceRating=v}
        case "评价人数","評價人數","评分人数","ratingcount":if f.details.ratingCount==nil{f.details.ratingCount=v}
        case "评价记录数","评论数","評論數","reviewcount":if f.details.reviewCount==nil{f.details.reviewCount=v}
        case "好评率","好評率","approvalrate":if f.details.approvalRate==nil{f.details.approvalRate=v}
        case "角色","characters":if f.details.characters.isEmpty{f.details.characters=v}
        case "译者","譯者","translator":if f.details.translator.isEmpty{f.details.translator=v}
        case "出版社","publisher":if f.details.publisher.isEmpty{f.details.publisher=v}
        case "出版时间","出版日期","published","date":if f.details.published.isEmpty{f.details.published=v}
        case "系列","series","calibre:series","belongstocollection":if f.details.series.isEmpty{f.details.series=v}
        case "语言","語言","language":if f.details.language.isEmpty{f.details.language=v}
        default:break
        }
    }
    static func opf(_ metadata:XMLNode?,identifier:String?)->BookDetails{
        guard let metadata else{return BookDetails()}
        var f=Found()
        for n in metadata.children where n.name != "meta" && n.name != "identifier" && n.name != "subject"{assign(n.name,n.text,to:&f)}
        let tags=metadata.all("subject").compactMap{clean($0.text)}
        var seen=Set<String>();let joined=tags.filter{seen.insert($0).inserted}.joined(separator:"、")
        if let v=clean(joined){f.details.tags=v}
        let ids=metadata.all("identifier")
        for id in ids where f.details.isbn==nil { f.details.isbn=Bibliography.isbn(id.text) }
        for n in metadata.all("source") where n.text.hasPrefix("https://") { f.details.sourceURL=n.text }
        for n in metadata.all("contributor") {
            if let id=n.attrs["id"],metadata.all("meta").contains(where:{$0.attrs["refines"]=="#"+id && $0.attrs["property"]=="role" && $0.text=="trl"}){f.details.translator=n.text}
        }
        if let id=ids.first(where:{$0.attrs["id"]==identifier}) ?? ids.first{assign("identifier",id.text,to:&f)}
        for n in metadata.all("meta"){
            guard let name=n.attrs["property"] ?? n.attrs["name"] else{continue}
            // Refinements such as author role are not global metadata.
            if n.attrs["refines"] != nil{continue}
            assign(name,n.attrs["content"] ?? n.text,to:&f)
        }
        for n in metadata.all("contributor") where ["trl","translator"].contains(n.attrs["opf:role"] ?? n.attrs["role"] ?? ""){assign("translator",n.text,to:&f)}
        return f.details
    }
    static func labeled(_ text:String,frontMatter:Bool=false)->Found{
        var f=Found(),recognized=0
        for line in String(text.prefix(12000)).components(separatedBy:.newlines).prefix(100){
            let t=line.trimmingCharacters(in:.whitespacesAndNewlines)
            if TextTransform.isHeading(t),!t.isEmpty{break}
            guard let split=t.firstIndex(where:{$0==":" || $0=="："}),t.distance(from:t.startIndex,to:split)<=20 else{continue}
            let name=String(t[..<split]),value=String(t[t.index(after:split)...])
            let old=f
            assign(name,value,to:&f)
            if old.title != f.title || old.author != f.author || old.details != f.details{recognized+=1}
        }
        // A single labeled synopsis is credible, but isolated dialogue-like labels are not.
        if !frontMatter && recognized<2 && f.details.synopsis.isEmpty {
            // One explicit, supported work URL is sufficient to prefill a query.
            // Recognition alone never starts a network request.
            guard let value=f.details.sourceURL,let url=URL(string:value),
                  (try? BookSource.resolve(url)) != nil else{return Found()}
        }
        return f
    }
}
