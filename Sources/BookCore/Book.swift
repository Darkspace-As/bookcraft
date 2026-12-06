import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum BookFormat: String, Sendable { case txt, epub }
public struct Chapter: Sendable, Equatable {
    public let title: String
    public let text: String
}
public struct Book: Sendable {
    public let title: String
    public let author: String
    public let chapters: [Chapter]
    public let format: BookFormat
    let source: Data
    let resources: [String:Data]
}
public struct Template: Codable, Sendable {
    public var frontPage = false
    public var indent = 2.0
    public var paragraphSpacing = 0.6
    public var lineHeight = 1.8
    public init() {}
    func validate() throws {
        guard indent.isFinite, paragraphSpacing.isFinite, lineHeight.isFinite, (0...8).contains(indent), (0...4).contains(paragraphSpacing), (1...3).contains(lineHeight) else { throw BookError.invalid("template range") }
    }
}
private final class XMLNode {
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
private final class XMLReader: NSObject, XMLParserDelegate {
    var root: XMLNode?; var stack=[XMLNode](); var count=0; var bad=false
    func parser(_ parser: XMLParser,didStartElement elementName: String,namespaceURI: String?,qualifiedName qName: String?,attributes attributeDict: [String:String]) {
        count += 1; guard stack.count<128, count<=200_000 else { bad=true; parser.abortParsing(); return }
        let node=XMLNode(String(elementName.split(separator:":").last ?? ""),attributeDict)
        if let parent=stack.last { parent.parts.append(.node(node)) } else { root=node }; stack.append(node)
    }
    func parser(_ parser: XMLParser,didEndElement elementName: String,namespaceURI: String?,qualifiedName qName: String?) { _=stack.popLast() }
    func parser(_ parser: XMLParser,foundCharacters string: String) { stack.last?.parts.append(.text(string)) }
    func parser(_ parser: XMLParser,foundCDATA CDATABlock: Data) { if let s=String(data:CDATABlock,encoding:.utf8) { stack.last?.parts.append(.text(s)) } }
    static func parse(_ data: Data) throws -> XMLNode {
        // Limit this baseline to UTF-8 XML without DTD/entities, including internal entities.
        guard let s=String(data:data,encoding:.utf8), !s.contains("\0"), !s.uppercased().contains("<!DOCTYPE"), !s.uppercased().contains("<!ENTITY") else { throw BookError.unsupported("XML encoding/DTD") }
        let reader=XMLReader(), parser=XMLParser(data:data); parser.shouldResolveExternalEntities=false; parser.delegate=reader
        guard parser.parse(), !reader.bad, let root=reader.root else { throw BookError.invalid("XML") }; return root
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
    public static func load(_ url: URL) throws -> Book {
        let size=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size<=ZIP.totalLimit else { throw BookError.limit("input size") }
        guard let format=BookFormat(rawValue:url.pathExtension.lowercased()) else { throw BookError.unsupported("extension") }
        return try parse(Data(contentsOf:url),format:format,title:url.deletingPathExtension().lastPathComponent)
    }
    public static func parse(_ data: Data, format: BookFormat, title: String = "Untitled") throws -> Book {
        guard data.count<=ZIP.totalLimit else { throw BookError.limit("input size") }
        if format == .txt {
            guard data.count<=ZIP.entryLimit else { throw BookError.limit("TXT size") }
            let encoding: String.Encoding = data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff]) ? .utf16 : .utf8
            guard var text=String(data:data,encoding:encoding), !text.contains("\0") else { throw BookError.unsupported("TXT encoding") }
            if text.hasPrefix("\u{feff}") { text.removeFirst() }; text=text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
            return Book(title:title,author:"",chapters:[Chapter(title:title,text:text)],format:format,source:data,resources:[:])
        }
        let files=try ZIP.read(data)
        guard files["mimetype"]==mime, let container=files["META-INF/container.xml"] else { throw BookError.invalid("EPUB container") }
        guard files["META-INF/encryption.xml"]==nil else { throw BookError.unsupported("encrypted EPUB") }
        let root=try XMLReader.parse(container)
        guard let opf=root.all("rootfile").first?.attrs["full-path"], ZIP.safe(opf), let packageData=files[opf] else { throw BookError.invalid("OPF path") }
        let package=try XMLReader.parse(packageData)
        guard package.name=="package", let manifest=package.children.first(where:{$0.name=="manifest"}), let spine=package.children.first(where:{$0.name=="spine"}) else { throw BookError.invalid("OPF structure") }
        var items=[String:(String,String)]()
        for item in manifest.children where item.name=="item" {
            guard let id=item.attrs["id"], let href=item.attrs["href"], let type=item.attrs["media-type"], items[id]==nil else { throw BookError.invalid("manifest") }
            let resolved=try path(href,relativeTo:opf); guard files[resolved] != nil else { throw BookError.invalid("missing resource: \(resolved)") }; items[id]=(resolved,type)
        }
        var chapters=[Chapter](), seenSpine=Set<String>(); var textBytes=0; let metadata=package.children.first(where:{$0.name=="metadata"})
        let bookTitle=metadata?.all("title").first?.text ?? title, author=metadata?.all("creator").first?.text ?? ""
        for ref in spine.children where ref.name=="itemref" {
            guard let id=ref.attrs["idref"], seenSpine.insert(id).inserted, let (p,type)=items[id], let content=files[p] else { throw BookError.invalid("spine reference") }
            guard type=="application/xhtml+xml" else { throw BookError.unsupported("spine media type") }
            let doc=try XMLReader.parse(content); guard let body=doc.all("body").first else { throw BookError.invalid("XHTML body") }
            let name=body.all("h1").first?.text ?? doc.all("title").first?.text ?? p
            let text=body.plain; textBytes += text.utf8.count
            guard textBytes<=ZIP.totalLimit else { throw BookError.limit("spine text") }
            chapters.append(Chapter(title:name,text:text))
        }
        guard !chapters.isEmpty else { throw BookError.invalid("empty spine") }
        return Book(title:bookTitle,author:author,chapters:chapters,format:format,source:data,resources:files)
    }
    static func escape(_ s: String) throws -> String {
        guard s.unicodeScalars.allSatisfy({ $0.value==9 || $0.value==10 || $0.value==13 || (0x20...0xd7ff).contains($0.value) || (0xe000...0xfffd).contains($0.value) || (0x10000...0x10ffff).contains($0.value) }) else { throw BookError.invalid("XML character") }
        return s.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;")
    }
    public static func export(_ book: Book, as format: BookFormat, template: Template = Template(), allowLossy: Bool = false) throws -> Data {
        try template.validate()
        if format == .txt {
            if book.format == .epub && !allowLossy { throw BookError.lossyConversion }
            return Data(book.chapters.map(\.text).joined(separator:"\n").utf8)
        }
        if book.format == .epub {
            // V0.1 preserves the original EPUB byte-for-byte; no pretend restyling.
            guard !template.frontPage, template.indent==2, template.paragraphSpacing==0.6, template.lineHeight==1.8 else { throw BookError.unsupported("EPUB restyling deferred") }
            return book.source
        }
        let title=try escape(book.title), author=try escape(book.author), identifier=UUID().uuidString
        let css="body{line-height:\(template.lineHeight)}p{white-space:pre-wrap;text-indent:\(template.indent)em;margin:0 0 \(template.paragraphSpacing)em}h1{text-align:center;font-size:1.2em}"
        let header="<html xmlns=\"http://www.w3.org/1999/xhtml\" xml:lang=\"zh-CN\"><head><title>\(title)</title><link rel=\"stylesheet\" href=\"style.css\"/></head><body>"
        var entries:[(String,Data)]=[("mimetype",mime),("META-INF/container.xml",Data("<container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" version=\"1.0\"><rootfiles><rootfile full-path=\"EPUB/book.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>".utf8)),("EPUB/style.css",Data(css.utf8))]
        var manifest="<item id=\"css\" href=\"style.css\" media-type=\"text/css\"/><item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>", spine="", nav=""
        if template.frontPage {
            entries.append(("EPUB/front.xhtml",Data((header+"<h1>\(title)</h1><p>\(author)</p></body></html>").utf8)))
            manifest += "<item id=\"front\" href=\"front.xhtml\" media-type=\"application/xhtml+xml\"/>"; spine += "<itemref idref=\"front\"/>"
        }
        for (i,c) in book.chapters.enumerated() {
            let id="c\(i+1)", name=try escape(c.title)
            let body=try c.text.components(separatedBy:"\n").map { "<p>\(try escape($0))</p>" }.joined()
            entries.append(("EPUB/\(id).xhtml",Data((header+body+"</body></html>").utf8)))
            manifest += "<item id=\"\(id)\" href=\"\(id).xhtml\" media-type=\"application/xhtml+xml\"/>"; spine += "<itemref idref=\"\(id)\"/>"; nav += "<li><a href=\"\(id).xhtml\">\(name)</a></li>"
        }
        let modified=ISO8601DateFormatter().string(from:Date())
        let opf="<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" unique-identifier=\"uid\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:identifier id=\"uid\">urn:uuid:\(identifier)</dc:identifier><dc:title>\(title)</dc:title><dc:language>zh-CN</dc:language>\(author.isEmpty ? "" : "<dc:creator>\(author)</dc:creator>")<meta property=\"dcterms:modified\">\(modified)</meta></metadata><manifest>\(manifest)</manifest><spine>\(spine)</spine></package>"
        entries.append(("EPUB/book.opf",Data(opf.utf8))); entries.append(("EPUB/nav.xhtml",Data("<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\" xml:lang=\"zh-CN\"><head><title>目录</title></head><body><nav epub:type=\"toc\"><h1>目录</h1><ol>\(nav)</ol></nav></body></html>".utf8)))
        let output=try ZIP.write(entries); _=try parse(output,format:.epub); return output
    }
    public static func convert(from source: URL,to destination: URL,template: Template = Template(),allowLossy: Bool = false) throws {
        guard source.standardizedFileURL.resolvingSymlinksInPath() != destination.standardizedFileURL.resolvingSymlinksInPath(), !FileManager.default.fileExists(atPath:destination.path) else { throw BookError.conflict }
        guard let format=BookFormat(rawValue:destination.pathExtension.lowercased()) else { throw BookError.unsupported("output extension") }
        let output=try export(load(source),as:format,template:template,allowLossy:allowLossy)
        // Same-directory temporary file then no-overwrite move. A failed move leaves the source intact.
        let temporary=destination.deletingLastPathComponent().appendingPathComponent(".bookcraft-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at:temporary) }
        try output.write(to:temporary,options:.withoutOverwriting)
        try FileManager.default.moveItem(at:temporary,to:destination)
    }
}
