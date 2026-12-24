import Foundation

public enum PageTheme: String, Codable, Sendable { case classic, modern, paper, minimal }
public enum TextAlignment: String, Codable, Sendable { case left, center, right, justify }
public enum BodyFont: String, Codable, Sendable { case serif, sansSerif, monospace, cursive, fantasy, system, embedded }
public enum NoteStyle: String, Codable, Sendable { case preserve, subtle }

public enum PageLabel:String,Codable,CaseIterable,Sendable {
    case none,title,author,chapter,documentNumber,custom
    public var label:String{switch self{case .none:"不显示";case .title:"书名";case .author:"作者";case .chapter:"章节名称";case .documentNumber:"文档序号";case .custom:"自定义文字"}}
}
public struct PageFurniture:Codable,Sendable {
    public var left:PageLabel = .none,center:PageLabel = .none,right:PageLabel = .none
    public var custom="",font:BodyFont? = nil
    public var size:Double? = nil,top:Double? = nil,bottom:Double? = nil,leading:Double? = nil,trailing:Double? = nil
    public init(){}
}
public struct Typography: Codable, Sendable {
    public var reading: ReadingStyle? = nil
    public var previewHeader:PageFurniture? = nil
    public var previewFooter:PageFurniture? = nil
    public var font: BodyFont? = nil
    public var sizeEm: Double? = nil
    public var weight: Int? = nil
    public var lineHeight: Double? = nil
    public var indent: Double? = nil
    public var paragraphSpacing: Double? = nil
    public var marginEm: Double? = nil
    public var letterSpacingEm: Double? = nil
    public var alignment: TextAlignment? = nil
    public var headingAlignment: TextAlignment? = nil
    public var headingSizeEm: Double? = nil
    public var foreground: String? = nil
    public var background: String? = nil
    public var notes: NoteStyle? = nil
    public var comments: NoteStyle? = nil
    public var hyphenation:Bool? = nil
    public var wrapLongWords:Bool? = nil
    public var paragraphBefore:Double? = nil
    public var paragraphLeft:Double? = nil
    public var paragraphRight:Double? = nil
    public var marginTop:Double? = nil
    public var marginBottom:Double? = nil
    public var marginLeft:Double? = nil
    public var marginRight:Double? = nil
    public var headingBefore:Double? = nil
    public var headingAfter:Double? = nil
    public var headingLetterSpacing:Double? = nil
    public var headingLineHeight:Double? = nil
    public var headingWeight:Int? = nil
    public var headingFont:BodyFont? = nil
    public var headingColor:String? = nil
    public var headingKeepNext:Bool? = nil
    public var pageSpread:String? = nil
    public var widows:Int? = nil
    public var orphans:Int? = nil
    public init() {}
    func overlay(_ incoming:Typography)->Typography {
        var t=self
        t.reading = incoming.reading ?? t.reading
        t.font=incoming.font ?? t.font;t.sizeEm=incoming.sizeEm ?? t.sizeEm;t.weight=incoming.weight ?? t.weight
        t.lineHeight=incoming.lineHeight ?? t.lineHeight;t.indent=incoming.indent ?? t.indent;t.paragraphSpacing=incoming.paragraphSpacing ?? t.paragraphSpacing
        t.marginEm=incoming.marginEm ?? t.marginEm;t.letterSpacingEm=incoming.letterSpacingEm ?? t.letterSpacingEm;t.alignment=incoming.alignment ?? t.alignment
        t.headingAlignment=incoming.headingAlignment ?? t.headingAlignment;t.headingSizeEm=incoming.headingSizeEm ?? t.headingSizeEm
        t.foreground=incoming.foreground ?? t.foreground;t.background=incoming.background ?? t.background;t.notes=incoming.notes ?? t.notes;t.comments=incoming.comments ?? t.comments
        t.hyphenation=incoming.hyphenation ?? t.hyphenation;t.wrapLongWords=incoming.wrapLongWords ?? t.wrapLongWords
        t.paragraphBefore=incoming.paragraphBefore ?? t.paragraphBefore
        t.paragraphLeft=incoming.paragraphLeft ?? t.paragraphLeft
        t.paragraphRight=incoming.paragraphRight ?? t.paragraphRight
        t.marginTop=incoming.marginTop ?? t.marginTop
        t.marginBottom=incoming.marginBottom ?? t.marginBottom
        t.marginLeft=incoming.marginLeft ?? t.marginLeft
        t.marginRight=incoming.marginRight ?? t.marginRight
        t.headingBefore=incoming.headingBefore ?? t.headingBefore
        t.headingAfter=incoming.headingAfter ?? t.headingAfter
        t.headingLetterSpacing=incoming.headingLetterSpacing ?? t.headingLetterSpacing
        t.headingLineHeight=incoming.headingLineHeight ?? t.headingLineHeight
        t.headingWeight=incoming.headingWeight ?? t.headingWeight
        t.headingFont=incoming.headingFont ?? t.headingFont
        t.headingColor=incoming.headingColor ?? t.headingColor
        t.headingKeepNext=incoming.headingKeepNext ?? t.headingKeepNext
        t.pageSpread=incoming.pageSpread ?? t.pageSpread
        t.widows=incoming.widows ?? t.widows
        t.orphans=incoming.orphans ?? t.orphans
        t.previewHeader=incoming.previewHeader ?? t.previewHeader;t.previewFooter=incoming.previewFooter ?? t.previewFooter
        return t
    }
    func css(embedded: String?) throws -> String {
        for (value, range) in [(sizeEm,0.5...3),(lineHeight,1...3),(indent,0...8),(paragraphSpacing,0...4),(marginEm,0...4),(letterSpacingEm,-0.1...0.5),(headingSizeEm,0.7...3)] {
            if let value, !value.isFinite || !range.contains(value) { throw BookError.invalid("typography range") }
        }
        for value in [weight,headingWeight].compactMap({$0}) {guard [100,200,300,400,500,600,700,800,900].contains(value) else{throw BookError.invalid("font weight")}}
        for value in [paragraphBefore,paragraphLeft,paragraphRight,marginTop,marginBottom,marginLeft,marginRight,headingBefore,headingAfter].compactMap({$0}){guard value.isFinite,(0...8).contains(value) else{throw BookError.invalid("spacing")}}
        if let v=headingLetterSpacing{guard v.isFinite,(-0.1...0.5).contains(v) else{throw BookError.invalid("heading letter spacing")}}
        if let v=headingLineHeight{guard v.isFinite,(1...3).contains(v) else{throw BookError.invalid("heading line height")}}
        for v in [widows,orphans].compactMap({$0}){guard (1...5).contains(v) else{throw BookError.invalid("page lines")}}
        if let pageSpread{guard ["auto","none","both"].contains(pageSpread) else{throw BookError.invalid("page spread")}}
        for color in [foreground,background,headingColor].compactMap({$0}) {
            guard color.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else { throw BookError.invalid("color") }
        }
        if font == .embedded && embedded == nil { throw BookError.invalid("missing embedded font") }
        func familyName(_ f:BodyFont)->String{switch f{case .embedded:return "BookCraftEmbedded, serif";case .sansSerif:return "sans-serif";case .monospace:return "monospace";case .cursive:return "cursive";case .fantasy:return "fantasy";case .system:return "system-ui, sans-serif";case .serif:return "serif"}}
        if headingFont == .embedded && embedded==nil{throw BookError.invalid("missing embedded heading font")}
        let family=familyName(font ?? .serif)
        var css=""
        if let embedded { css += "@font-face{font-family:BookCraftEmbedded;src:url('\(embedded)');font-weight:normal;font-style:normal;}\n" }
        css += "body{font-family:\(family);font-size:\(sizeEm ?? 1)em;font-weight:\(weight ?? 400);line-height:\(lineHeight ?? 1.8);margin:\(marginEm ?? 1)em;letter-spacing:\(letterSpacingEm ?? 0)em;text-align:\(alignment?.rawValue ?? "justify");"
        if let foreground { css += "color:\(foreground);" }; if let background { css += "background-color:\(background);" }
        css += "}p{white-space:pre-wrap;text-indent:\(indent ?? 2)em;margin:0 0 \(paragraphSpacing ?? 0.6)em;}h1{font-size:\(headingSizeEm ?? 1.2)em;text-align:\(headingAlignment?.rawValue ?? "center");}img{max-width:100%;height:auto;}"
        css += "body{margin:\(marginTop ?? marginEm ?? 1)em \(marginRight ?? marginEm ?? 1)em \(marginBottom ?? marginEm ?? 1)em \(marginLeft ?? marginEm ?? 1)em;}p{margin:\(paragraphBefore ?? 0)em \(paragraphRight ?? 0)em \(paragraphSpacing ?? 0.6)em \(paragraphLeft ?? 0)em;widows:\(widows ?? 2);orphans:\(orphans ?? 2);}"
        css += "h1,h2,h3{"
        if let headingBefore{css += "margin-top:\(headingBefore)em;"};if let headingAfter{css += "margin-bottom:\(headingAfter)em;"}
        if let headingWeight{css += "font-weight:\(headingWeight);"};if let headingColor{css += "color:\(headingColor);"}
        if let headingFont{css += "font-family:\(familyName(headingFont));"};if let headingLetterSpacing{css += "letter-spacing:\(headingLetterSpacing)em;"};if let headingLineHeight{css += "line-height:\(headingLineHeight);"}
        if headingKeepNext==true{css += "break-after:avoid;page-break-after:avoid;"};css += "}"
        if hyphenation==true {css += "body,p{-webkit-hyphens:auto;hyphens:auto;}"}
        if wrapLongWords==true {css += "p{overflow-wrap:break-word;word-wrap:break-word;}"}
        if notes == .subtle { css += AnnotationMarkers.notesCSS }
        if comments == .subtle { css += AnnotationMarkers.commentsCSS }
        css += "\n.bc-page{text-align:center;padding:12% 5%;}.bc-page p{text-indent:0;text-align:center;}.bc-rule{width:35%;margin:2em auto;border:0;border-top:1px solid currentColor;}.bc-classic{color:#5b4834;background:#f5efe3;}.bc-modern{color:#e7e9e8;background:#263237;}.bc-paper{color:#384c3e;background:#e8eee5;}.bc-minimal{color:#222222;background:#ffffff;}.bc-cover{margin:0;text-align:center;}.bc-cover img{max-width:100%;max-height:95vh;width:auto;height:auto;}"
        if let reading { css += try reading.css() }
        return css
    }
    /// Overlay only explicitly selected values; never turn unspecified fields into defaults.
    func overlayCSS(embedded:String?)throws->String {
        _=try css(embedded:embedded)
        var result=""
        func family(_ f:BodyFont)->String{switch f{case .serif:"serif";case .sansSerif:"sans-serif";case .monospace:"monospace";case .cursive:"cursive";case .fantasy:"fantasy";case .system:"system-ui, sans-serif";case .embedded:"BookCraftEmbedded, serif"}}
        func rule(_ selector:String,_ declarations:[String?]){
            let values=declarations.compactMap{$0}
            if !values.isEmpty{result += selector+"{"+values.joined(separator:";")+";}"}
        }
        func em(_ key:String,_ v:Double?)->String?{v.map{"\(key):\($0)em"}}
        if let embedded{result += "@font-face{font-family:BookCraftEmbedded;src:url('\(embedded)');font-weight:normal;font-style:normal;}"}
        rule("body",[font.map{"font-family:\(family($0))"},em("font-size",sizeEm),weight.map{"font-weight:\($0)"},lineHeight.map{"line-height:\($0)"},em("letter-spacing",letterSpacingEm),alignment.map{"text-align:\($0.rawValue)"},foreground.map{"color:\($0)"},background.map{"background-color:\($0)"},em("margin",marginEm),em("margin-top",marginTop),em("margin-right",marginRight),em("margin-bottom",marginBottom),em("margin-left",marginLeft),hyphenation.map{"hyphens:\($0 ? "auto":"manual")"}])
        rule("p",[em("text-indent",indent),em("margin-top",paragraphBefore),em("margin-bottom",paragraphSpacing),em("margin-left",paragraphLeft),em("margin-right",paragraphRight),widows.map{"widows:\($0)"},orphans.map{"orphans:\($0)"},wrapLongWords.map{"overflow-wrap:\($0 ? "break-word":"normal")"}])
        rule("h1,h2,h3",[em("font-size",headingSizeEm),headingAlignment.map{"text-align:\($0.rawValue)"},em("margin-top",headingBefore),em("margin-bottom",headingAfter),headingWeight.map{"font-weight:\($0)"},headingFont.map{"font-family:\(family($0))"},headingColor.map{"color:\($0)"},em("letter-spacing",headingLetterSpacing),headingLineHeight.map{"line-height:\($0)"},headingKeepNext.map{"break-after:\($0 ? "avoid":"auto")"}])
        if notes == .subtle{result += AnnotationMarkers.notesCSS}
        if comments == .subtle{result += AnnotationMarkers.commentsCSS}
        if let reading { result += try reading.css() }
        return result
    }

}
public enum FrontComponent: String, Codable, CaseIterable, Sendable { case title, divider, subtitle, author, imprint, seal }
public struct FrontPage: Codable, Sendable {
    public var pageID:UUID? = nil
    public var blocks:[FrontBlock]? = nil
    public var horizontalPadding:Double? = nil
    public var paddingTop:Double? = nil,paddingBottom:Double? = nil,paddingLeft:Double? = nil,paddingRight:Double? = nil
    public var backgroundImage:Data? = nil
    public var backgroundFit:FrontImageFit? = nil
    public var components: [FrontComponent]? = nil
    public var verticalPadding: Double? = nil
    public var componentSpacing: Double? = nil
    public var foreground: String? = nil
    public var background: String? = nil
    public var sealText: String? = nil
    public var sealColor: String? = nil
    public var titleSize: Double? = nil
    public var textAlignment: TextAlignment? = nil
    public var theme: PageTheme? = nil
    public var subtitle: String? = nil
    public var imprint: String? = nil
    public var showAuthor: Bool? = nil
    public var divider: Bool? = nil
    public init() {pageID=UUID()}
}
public enum InfoField:String,Codable,CaseIterable,Sendable{
    case subtitle,translator,publisher,published,language,sourceURL,updated,platformID,isbn,asin
    case title,author,bookID,chapterCount,wordCount,category,listedDate,serialStatus,tags,rating,ratingCount,reviewCount,approvalRate,synopsis,source,custom
    public var label:String{switch self{case .subtitle:"副标题";case .translator:"译者";case .publisher:"出版社";case .published:"出版时间";case .language:"语言";case .sourceURL:"来源链接";case .updated:"内容更新";case .platformID:"平台 ID";case .isbn:"ISBN";case .asin:"ASIN";case .title:"书名";case .author:"作者";case .bookID:"书籍 ID";case .chapterCount:"章节数";case .wordCount:"字数";case .category:"类型";case .listedDate:"上架日期";case .serialStatus:"连载状态";case .tags:"标签";case .rating:"评分";case .ratingCount:"评价人数";case .reviewCount:"评价记录数";case .approvalRate:"好评率";case .synopsis:"简介";case .source:"来源";case .custom:"自定义信息"}}
}
public struct InfoItem:Codable,Sendable,Identifiable{
    public var id=UUID()
    public var field:InfoField
    public var label:String
    public var overrideText:String? = nil
    public var fallback:String = ""
    public init(_ field:InfoField){self.field=field;label=field.label}
}
public struct InfoPage: Codable, Sendable {
    public var layout: SourceLayout? = nil
    public var synopsis: String? = nil
    public var edition: String? = nil
    public var showChapterCount: Bool? = nil
    public var showWordCount:Bool? = nil
    public var details:BookDetails? = nil
    public var items:[InfoItem]? = nil
    public init() {}
    public static func editable()->Self{var page=Self();page.items=[.init(.title),.init(.author),.init(.chapterCount),.init(.wordCount),.init(.category),.init(.synopsis)];return page}
    public mutating func enableItems(){guard items==nil else{return};var a=[InfoItem(.title),InfoItem(.author)];if showChapterCount==true{a.append(.init(.chapterCount))};if showWordCount==true{a.append(.init(.wordCount))};if let edition,!edition.isEmpty{var item=InfoItem(.custom);item.label="版本";item.overrideText=edition;a.append(item)};if let synopsis,!synopsis.isEmpty{var item=InfoItem(.synopsis);item.overrideText=synopsis;a.append(item)};for (label,value) in details?.rows ?? []{var item=InfoItem(.custom);item.label=label;item.overrideText=value;a.append(item)};items=a}
}
public struct CustomBookPage:Codable,Sendable {
    public var title="自定义页面",text=""
    public var alignment:TextAlignment? = nil
    public init(){}
}
public struct BookDesign: Codable, Sendable {
    public var edition: Edition? = nil
    var publicationDetails:BookDetails?
    public var frontDetails:BookDetails? = nil
    public var reviewPage:String? = nil
    public var customPages:[CustomBookPage]? = nil
    public var typography: Typography? = nil
    public var frontPages: [FrontPage]? = nil
    public var infoPage: InfoPage? = nil
    public var coverImage: Data? = nil {
        didSet { if oldValue != coverImage { savedCoverComposition = nil } }
    }
    public var savedCoverComposition: SavedCoverComposition? = nil
    public var fontData: Data? = nil
    public var fontEmbeddingAuthorized: Bool? = nil
    public init() {}
}

// Deliberately limited XML edit primitive. The parsed tree validates structure; this
// scanner locates real tags (not comments, CDATA or quoted attribute values).
struct XMLPatch {
    struct Tag { let name: String; let parents: [String]; let range: NSRange; let closing: Bool; let empty: Bool }
    let text: String
    let tags: [Tag]
    init(_ data: Data) throws {
        self = try Self.parsed(data).patch
    }
    /// The tree is available during editing without retaining it in the patch.
    static func parsed(_ input: Data) throws -> (patch: XMLPatch, root: XMLNode) {
        let data = try XMLReader.sanitized(input)
        let root = try XMLReader.parse(data)
        guard let text = String(data: data, encoding: .utf8) else { throw BookError.invalid("XML encoding") }
        return (try XMLPatch(validated: text), root)
    }
    private init(validated text: String) throws {
        self.text=text
        let pattern = #"<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<\?[\s\S]*?\?>|</?[A-Za-z_][A-Za-z0-9_.:-]*(?:"[^"]*"|'[^']*'|[^'"<>])*>"#
        let regex=try NSRegularExpression(pattern:pattern), ns=text as NSString
        var stack=[String](), tags=[Tag](), offset=0
        for match in regex.matches(in:text,range:NSRange(location:0,length:ns.length)) {
            let gap=ns.substring(with:NSRange(location:offset,length:match.range.location-offset))
            guard !gap.contains("<") else { throw BookError.unsupported("XML token") }; offset=NSMaxRange(match.range)
            let token=ns.substring(with:match.range)
            if token.hasPrefix("<!") || token.hasPrefix("<?") { continue }
            let closing=token.hasPrefix("</"), empty=token.hasSuffix("/>")
            let name=String(token.dropFirst(closing ? 2 : 1).prefix{ !$0.isWhitespace && $0 != "/" && $0 != ">" })
            if closing { guard stack.popLast()==name else { throw BookError.invalid("XML nesting") } }
            tags.append(Tag(name:name,parents:stack,range:match.range,closing:closing,empty:empty))
            if !closing && !empty { stack.append(name) }
        }
        guard stack.isEmpty, !ns.substring(from:offset).contains("<") else { throw BookError.invalid("XML token tail") }
        self.tags=tags
    }
    func unique(_ name:String, parent:[String], closing:Bool) throws -> Tag {
        let matches=tags.filter{$0.name==name && $0.parents==parent && $0.closing==closing && !$0.empty}
        guard matches.count==1,let tag=matches.first else { throw BookError.unsupported("expected unique XML element: \(name)") }; return tag
    }
    func applying(_ edits:[(NSRange,String)]) throws -> Data {
        let result=NSMutableString(string:text); var upper=result.length
        for (range,value) in edits.sorted(by:{$0.0.location>$1.0.location}) {
            guard range.location>=0, NSMaxRange(range)<=upper else { throw BookError.invalid("overlapping XML edits") }
            result.replaceCharacters(in:range,with:value); upper=range.location
        }
        let data=Data((result as String).utf8); _=try XMLReader.parse(data); return data
    }
}

/// Changed resources are staged separately; unchanged entries are read directly
/// from the original ZIP index. The disk writer never retains all XHTML or images.
final class DesignOverlay{
    let original:IndexedPublication
    let directory:URL?
    private var memory=[String:Data](),disk=[String:URL](),sizes=[String:Int]()
    private let originalPaths:Set<String>
    private var removed=Set<String>()
    private var total:Int
    init(_ original:IndexedPublication,directory:URL?){
        self.original=original;self.directory=directory
        let paths=Set(original.resourcePaths);originalPaths=paths
        total=paths.reduce(0){$0+(original.resourceSize(at:$1) ?? 0)}
    }
    func contains(_ path:String)->Bool{!removed.contains(path) && (sizes[path] != nil || originalPaths.contains(path))}
    func read(_ path:String)throws->Data?{
        if removed.contains(path){return nil}
        if let value=memory[path]{return value}
        if let file=disk[path]{return try AutomationQueue.readBounded(file,limit:ZIP.entryLimit)}
        return try original.resourceData(at:path)
    }
    func put(_ data:Data,at path:String)throws{
        try Task.checkCancellation()
        let old=contains(path) ? (sizes[path] ?? original.resourceSize(at:path) ?? 0):0
        let newTotal=total-old+data.count
        guard ZIP.safe(path),data.count<=ZIP.entryLimit,newTotal<=ZIP.totalLimit else{throw BookError.limit("design overlay")}
        if let directory{
            let url=disk[path] ?? directory.appendingPathComponent(UUID().uuidString+".entry")
            try data.write(to:url,options:.atomic);disk[path]=url
        }else{memory[path]=data}
        removed.remove(path);sizes[path]=data.count;total=newTotal
    }
    func remove(_ path:String)throws{
        try Task.checkCancellation()
        guard path != "mimetype",contains(path)else{throw BookError.invalid("edit removal")}
        if let file=disk[path]{try FileManager.default.removeItem(at:file)}
        total-=sizes[path] ?? original.resourceSize(at:path) ?? 0
        disk[path]=nil;memory[path]=nil;sizes[path]=nil;removed.insert(path)
    }
    var paths:[String]{["mimetype"]+originalPaths.union(sizes.keys).subtracting(removed).filter{$0 != "mimetype"}.sorted()}
    func entry(_ path:String)throws->(String,Data){
        guard let data=try read(path)else{throw BookError.invalid("missing staged resource")}
        return(path,data)
    }
}
private struct DesignMetadata{
    let title:String,author:String,wordCount:Int,documentCount:Int,details:BookDetails?
    init(_ book:Book){title=book.title;author=book.author;wordCount=book.wordCount;documentCount=book.recognizedChapterCount;details=book.details}
    init(_ publication:IndexedPublication){title=publication.title;author=publication.author;wordCount=publication.wordCount;documentCount=publication.documentCount;details=publication.details}
}

public enum DesignEngine {
    private static let opfNS="http://www.idpf.org/2007/opf", htmlNS="http://www.w3.org/1999/xhtml"
    private static func image(_ input:Data) throws -> (String,String) {
        let data=Data(input)
        guard data.count<=16*1024*1024 else { throw BookError.limit("cover size") }
        if data.count>=24 && data.starts(with:[137,80,78,71,13,10,26,10]) && Data(data[12..<16])==Data("IHDR".utf8) { return ("png","image/png") }
        if data.count>=4 && data.starts(with:[255,216,255]) && data.suffix(2)==Data([255,217]) { return ("jpg","image/jpeg") }
        throw BookError.unsupported("cover image signature")
    }
    private static func font(_ data:Data) throws -> (String,String) {
        guard data.count>=12,data.count<=16*1024*1024 else { throw BookError.limit("font size") }
        if data.starts(with:[0,1,0,0]) { return ("ttf","font/ttf") }
        if data.starts(with:Data("OTTO".utf8)) { return ("otf","font/otf") }
        if data.starts(with:Data("wOF2".utf8)) { return ("woff2","font/woff2") }
        throw BookError.unsupported("font signature")
    }
    static func relative(_ target:String,from source:String) throws -> String {
        let a=source.split(separator:"/").dropLast(), b=target.split(separator:"/"); var i=0
        while i<a.count && i<b.count && a[a.index(a.startIndex,offsetBy:i)]==b[b.index(b.startIndex,offsetBy:i)] { i+=1 }
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return Array(repeating:"..",count:a.count-i).joined(separator:"/") + (a.count>i ? "/" : "") + (try b.dropFirst(i).map { part in guard let value=String(part).addingPercentEncoding(withAllowedCharacters:allowed) else { throw BookError.invalid("resource URI") }; return value }.joined(separator:"/"))
    }
    private static func check(_ root:XMLNode) throws {
        var stack=[root]
        while let node=stack.popLast() {
            guard node.attrs["xml:base"]==nil else { throw BookError.unsupported("xml:base") }
            stack.append(contentsOf:node.children)
        }
    }
    public static func export(_ book:Book, design:BookDesign, template:Template=Template()) throws -> Data {
        try template.validate()
        var template=template;template.semanticTags=design.typography?.reading != nil
        let baseline=book.format == .txt ? try BookEngine.export(book,as:.epub,template:template):book.source
        let original=try IndexedPublication.build(ZIP.index(baseline),title:book.title,verifyAll:true)
        let overlay=DesignOverlay(original,directory:nil)
        let added=try render(overlay,meta:DesignMetadata(book),design:design)
        let paths=overlay.paths,output=try ZIP.write(count:paths.count,entry:{try overlay.entry(paths[$0])})
        let verified=try IndexedPublication.build(ZIP.index(output),title:book.title,verifyAll:true)
        try verify(overlay,verified:verified,added:added)
        return output
    }
    static func save(_ book:Book,to destination:URL,protecting source:URL,design:BookDesign,template:Template)throws{
        try template.validate()
        let fm=FileManager.default,scratch=destination.deletingLastPathComponent().appendingPathComponent(".design-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:true);defer{try? fm.removeItem(at:scratch)}
        let original:IndexedPublication
        if book.format == .txt{
            var template=template;template.semanticTags=design.typography?.reading != nil
            let baseline=scratch.appendingPathComponent("baseline.epub")
            try BookEngine.save(book,to:baseline,protecting:source,template:template)
            original=try IndexedPublication.open(baseline,verifyAll:true)
        }else{original=try IndexedPublication.build(ZIP.index(book.source),title:book.title,verifyAll:true)}
        try write(original,meta:DesignMetadata(book),to:destination,scratch:scratch,design:design)
    }
    static func save(_ original:IndexedPublication,to destination:URL,design:BookDesign)throws{
        let fm=FileManager.default,scratch=destination.deletingLastPathComponent().appendingPathComponent(".design-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:true);defer{try? fm.removeItem(at:scratch)}
        try original.archive.verifyAll()
        try write(original,meta:DesignMetadata(original),to:destination,scratch:scratch,design:design)
    }
    private static func write(_ original:IndexedPublication,meta:DesignMetadata,to destination:URL,scratch:URL,design:BookDesign)throws{
        let fm=FileManager.default
        guard !fm.fileExists(atPath:destination.path)else{throw BookError.conflict}
        let overlay=DesignOverlay(original,directory:scratch)
        let added=try render(overlay,meta:meta,design:design),paths=overlay.paths
        let staging=scratch.appendingPathComponent("verified.epub")
        try ZIP.writeFile(to:staging,count:paths.count,entry:{try overlay.entry(paths[$0])})
        let verified=try IndexedPublication.open(staging,verifyAll:true)
        try verify(overlay,verified:verified,added:added)
        try Task.checkCancellation();try fm.moveItem(at:staging,to:destination)
    }
    private static func verify(_ overlay:DesignOverlay,verified:IndexedPublication,added:[String])throws{
        let original=overlay.original
        guard verified.documentPaths==added+original.documentPaths,verified.navigation==original.navigation,
              Set(verified.resourcePaths)==Set(overlay.paths)else{throw BookError.invalid("design changed original order or resources")}
        for i in original.documentPaths.indices{
            try Task.checkCancellation()
            guard try original.chapter(i)==verified.chapter(i+added.count)else{throw BookError.invalid("design changed original content")}
        }
        for path in overlay.paths{
            try Task.checkCancellation()
            guard try overlay.read(path)==verified.resourceData(at:path)else{throw BookError.invalid("resource changed")}
        }
    }
    private static func render(_ files:DesignOverlay,meta:DesignMetadata,design:BookDesign)throws->[String]{
        guard !files.contains("META-INF/signatures.xml") else { throw BookError.unsupported("signed EPUB") }
        guard let containerBytes=try files.read("META-INF/container.xml")else{throw BookError.invalid("EPUB container")}
        let container=try XMLReader.parse(containerBytes)
        guard container.all("rootfile").count==1,let opf=container.all("rootfile").first?.attrs["full-path"],let opfData=try files.read(opf) else { throw BookError.unsupported("multiple renditions") }
        let package=try XMLReader.parse(opfData); try check(package)
        guard package.attrs["xmlns"]==opfNS,package.attrs["version"]?.hasPrefix("3.")==true,let metadata=package.children.first(where:{$0.name=="metadata"}),let manifest=package.children.first(where:{$0.name=="manifest"}),let spine=package.children.first(where:{$0.name=="spine"}) else { throw BookError.unsupported("design requires EPUB3 default OPF namespace") }
        guard !metadata.all("meta").contains(where:{$0.attrs["property"]=="rendition:layout" && $0.text.trimmingCharacters(in:.whitespacesAndNewlines)=="pre-paginated"}),!spine.all("itemref").contains(where:{($0.attrs["properties"] ?? "").contains("layout-pre-paginated")}) else { throw BookError.unsupported("fixed layout") }
        guard [metadata,manifest,spine].allSatisfy({$0.attrs["xmlns"]==nil || $0.attrs["xmlns"]==opfNS}) else { throw BookError.unsupported("OPF child namespace") }
        let prefix="bcdesign-"+UUID().uuidString.lowercased(), directory=String(opf.split(separator:"/").dropLast().joined(separator:"/")), folder=(directory.isEmpty ? "" : directory+"/")+prefix
        let cssPath=folder+"/style.css", styleID=prefix+"-css"
        var pages=design.frontPages ?? []; guard pages.count<=12 else { throw BookError.limit("front pages") }
        try FrontPageRenderer.validatePages(pages)
        if let style=design.edition { pages.insert(style.jacket,at:0) }
        var addedManifest="", addedSpine="", newPages=[String]()
        func add(_ filename:String,_ data:Data,_ media:String,_ id:String,_ properties:String="") throws -> String {
            let target=folder+"/"+filename; guard !files.contains(target) else { throw BookError.conflict };try files.put(data,at:target)
            addedManifest += "<item id=\"\(id)\" href=\"\(try BookEngine.escape(relative(target,from:opf)))\" media-type=\"\(media)\"\(properties.isEmpty ? "" : " properties=\"\(properties)\"")/>"
            return target
        }
        var embedded:String?=nil
        try EmbeddedFont.validate(design)
        if let data=design.fontData {
            let (ext,media)=try font(data), name="font."+ext; _=try add(name,data,media,prefix+"-font"); embedded=name
        }
        var typography=design.typography ?? Typography(); if design.fontData != nil && typography.font==nil { typography.font = .embedded }
        let bodyCSS=try typography.overlayCSS(embedded:embedded)
        if !bodyCSS.isEmpty{_=try add("style.css",Data(bodyCSS.utf8),"text/css",styleID)}
        // Generated pages use their own defaults; component pages use inline layout only.
        let frontCSS=try Typography().css(embedded:nil)
        var frontStyleAdded=false
        func page(_ name:String,_ label:String,_ body:String) throws {
            let isComponent=body.hasPrefix("<body class=\"bc-component-page\"")
            if !isComponent && !frontStyleAdded{_=try add("front.css",Data(frontCSS.utf8),"text/css",prefix+"-front-css");frontStyleAdded=true}
            let link=isComponent ? "":"<link rel=\"stylesheet\" type=\"text/css\" href=\"front.css\"/>"
            let id=prefix+"-"+name, html="<html xmlns=\"\(htmlNS)\" xml:lang=\"zh-CN\"><head><title>\(try BookEngine.escape(label))</title>\(link)</head>\(body)</html>"
            newPages.append(try add(name+".xhtml",Data(html.utf8),"application/xhtml+xml",id)); addedSpine += "<itemref idref=\"\(id)\"/>"
        }
        let title=try BookEngine.escape(meta.title), author=try BookEngine.escape(meta.author)
        var frontImages=[String:String](),frontBytes=0
        var frontContext:FrontPageContext?
        if pages.contains(where:{$0.blocks != nil}){
            let cover=try design.coverImage ?? ProjectStore.declaredCover(allowNamedFallback:true,read:{path,limit in
                guard let size=files.original.resourceSize(at:path),size<=limit else{return nil}
                return try files.original.resourceData(at:path,limit:limit)
            })
            frontContext=FrontPageContext(title:meta.title,author:meta.author,details:design.frontDetails ?? meta.details ?? BookDetails(),wordCount:meta.wordCount,cover:cover,chapterCount:meta.documentCount)
        }
        for (i,p) in pages.enumerated() {
            if p.blocks != nil,let context=frontContext{
                var live = p
                if design.edition != nil && i == 0 && context.cover == nil { live.blocks?.removeAll { $0.kind == .cover } }
                let body=try FrontPageRenderer.body(live,context:context){data,media in
                    let digest=ContentDigest.sha256(data);if let name=frontImages[digest]{return name}
                    frontBytes+=data.count;guard frontBytes<=12*1024*1024 else{throw BookError.limit("front output images")}
                    let n=frontImages.count+1,name="front-image-\(n)."+(media=="image/png" ? "png":"jpg")
                    _=try add(name,data,media,prefix+"-front-image-\(n)");frontImages[digest]=name;return name
                }
                if design.edition != nil && i == 0 { try page("jacket","封面",body) }
                else { try page("front-\(i+1)","扉页",body) }
                continue
            }
            let subtitle=try BookEngine.escape(p.subtitle ?? ""), imprint=try BookEngine.escape(p.imprint ?? "")
            let order=p.components ?? FrontComponent.allCases, padding=p.verticalPadding ?? 12, size=p.titleSize ?? 1.2
            guard Set(order).count==order.count,order.contains(.title),padding.isFinite,(0...40).contains(padding),size.isFinite,(0.7...3).contains(size) else {throw BookError.invalid("front page layout")}
            let seal=try BookEngine.escape(p.sealText ?? ""),sealColor=p.sealColor ?? "#A44236"
            guard (p.sealText?.utf8.count ?? 0)<=256 else {throw BookError.limit("front page seal")}
            for color in [p.foreground,p.background,Optional(sealColor)].compactMap({$0}) {
                guard color.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else {throw BookError.invalid("front page color")}
            }
            if let spacing=p.componentSpacing {guard spacing.isFinite,(0...4).contains(spacing) else {throw BookError.invalid("front page spacing")}}
            let align=p.textAlignment?.rawValue ?? "center"
            let titleStyle=p.titleSize == nil && p.textAlignment == nil ? "" : " style=\"font-size:\(size)em;text-align:\(align)\""
            let textStyle=p.textAlignment == nil ? "" : " style=\"text-align:\(align)\""
            var bodyRules=[String]()
            if p.verticalPadding != nil || p.textAlignment != nil {bodyRules.append("padding:\(padding)% 5%;text-align:\(align)")}
            if let color=p.foreground {bodyRules.append("color:\(color)")}
            if let color=p.background {bodyRules.append("background-color:\(color)")}
            let bodyStyle=bodyRules.isEmpty ? "" : " style=\"\(bodyRules.joined(separator:";"))\""
            let spacingStyle=p.componentSpacing.map {" style=\"margin-bottom:\($0)em\""} ?? ""
            let elements=order.map { component -> String in
                switch component {
                case .title:return "<h1\(titleStyle)>\(title)</h1>"
                case .divider:return p.divider==false ? "" : "<hr class=\"bc-rule\"/>"
                case .subtitle:return "<p\(textStyle)>\(subtitle)</p>"
                case .author:return p.showAuthor==false || author.isEmpty ? "" : "<p\(textStyle)>\(author)</p>"
                case .imprint:return "<p\(textStyle)>\(imprint)</p>"
                case .seal:return seal.isEmpty ? "" : "<p\(textStyle)><span style=\"display:inline-block;border:2px solid \(sealColor);color:\(sealColor);padding:0.25em 0.45em;letter-spacing:0.1em\">\(seal)</span></p>"
                }
            }.filter{!$0.isEmpty}.map{spacingStyle.isEmpty ? $0 : "<div\(spacingStyle)>\($0)</div>"}.joined()
            try page("front-\(i+1)","扉页","<body class=\"bc-page bc-\((p.theme ?? .classic).rawValue)\"\(bodyStyle)>\(elements)</body>")
        }
        if let cover=design.coverImage {
            let (ext,media)=try image(cover)
            let official=manifest.children.filter{($0.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("cover-image")}
            let legacy=metadata.all("meta").filter{$0.attrs["name"]=="cover"}
            if !official.isEmpty || !legacy.isEmpty {
                guard official.count==1,legacy.allSatisfy({$0.attrs["content"]==official[0].attrs["id"]}),official[0].attrs["media-type"]==media,let href=official[0].attrs["href"] else {throw BookError.unsupported("cover replacement requires a unique same-format cover")}
                let target=try BookEngine.path(href,relativeTo:opf);guard files.contains(target) else {throw BookError.invalid("cover resource")};try files.put(cover,at:target)
            } else {
                _=try add("cover."+ext,cover,media,prefix+"-cover-image","cover-image")
                if design.edition == nil { try page("cover","封面","<body class=\"bc-cover\"><img src=\"cover.\(ext)\" alt=\"\(title)\"/></body>") }
            }
        }
        if let info=design.infoPage {
            if let items=info.items{
                guard items.count<=64,Set(items.map(\.id)).count==items.count else{throw BookError.limit("info items")}
                let details=design.frontDetails ?? meta.details ?? info.details ?? BookDetails()
                try details.validate()
                var rows=""
                for item in items{
                    let value:String
                    switch item.field{
                    case .title:value=meta.title
                    case .author:value=meta.author
                    case .chapterCount:value=String(meta.documentCount)
                    case .wordCount:value=String(meta.wordCount)
                    case .custom:value=""
                    default:value=details.rows.first{$0.0==item.field.label}?.1 ?? ""
                    }
                    let actual=item.overrideText ?? (value.isEmpty ? item.fallback:value)
                    if actual.isEmpty{continue}
                    guard item.label.utf8.count<=256,actual.utf8.count<=65536 else{throw BookError.limit("info field")}
                    let style=info.layout?.rowStyle(item.field) ?? "text-align:left;white-space:pre-wrap;text-indent:0"
                    rows += "<p style=\"\(style)\">\(try BookEngine.escape(item.label))：\(try BookEngine.escape(actual))</p>"
                }
                if !rows.isEmpty {
                    let slot = design.edition?.jacket
                    let accent = slot?.foreground ?? "#33473C"
                    let paper=design.edition == .paper ? "#FAF4E6":"#FFFFFF"
                    let heading=info.layout?.headingStyle ?? "font-size:1.4em;text-align:left"
                    try page("info","书籍信息","<body class=\"bc-component-page\" style=\"padding:8%;color:\(accent);background-color:\(paper);overflow-wrap:anywhere\"><h1 style=\"\(heading)\">书籍信息</h1>\(rows)</body>")
                }
            }else{
            let synopsis=try BookEngine.escape(info.synopsis ?? ""), edition=try BookEngine.escape(info.edition ?? "")
            try info.details?.validate()
            var extra=""
            if info.showWordCount==true {extra += "<p>字数：\(meta.wordCount)</p>"}
            for (label,value) in info.details?.rows ?? [] {extra += "<p>\(try BookEngine.escape(label))：\(try BookEngine.escape(value))</p>"}
            try page("info","书籍信息","<body class=\"bc-page\"><h1>\(title)</h1><p>\(author)</p><p>\(edition)</p>\(info.showChapterCount==true ? "<p>文档数：\(meta.documentCount)</p>" : "")\(extra)<p>\(synopsis)</p></body>")
        }
            }
        if let edition=design.edition {
            var links = ""
            for (i,path) in files.original.documentPaths.enumerated() {
                let name=files.original.chapterTitle(i)
                let target=try relative(path,from:folder+"/contents.xhtml")
                let label=name.isEmpty ? "文档 \(i+1)" : name
                links += "<p><a style=\"color:\(edition.jacket.foreground ?? "#333333")\" href=\"\(try BookEngine.escape(target))\">\(try BookEngine.escape(label))</a></p>"
            }
            try page("contents","目录","<body class=\"bc-component-page\" style=\"padding:8%;background-color:#FFFFFF;color:#272727\"><h1>目录</h1>\(links)</body>")
        }
        if let review=design.reviewPage {
            guard review.utf8.count<=500_000 else{throw BookError.limit("review page")}
            try page("review","书评","<body class=\"bc-page\"><h1>书评</h1><p>\(try BookEngine.escape(review))</p></body>")
        }
        let custom=design.customPages ?? [];guard custom.count<=12 else{throw BookError.limit("custom pages")}
        for (i,p) in custom.enumerated(){
            guard !p.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,p.title.utf8.count<=4096,p.text.utf8.count<=500_000 else{throw BookError.limit("custom page")}
            let heading=try BookEngine.escape(p.title),text=try BookEngine.escape(p.text),align=p.alignment?.rawValue ?? "left"
            try page("custom-\(i+1)",p.title,"<body class=\"bc-page\" style=\"text-align:\(align)\"><h1>\(heading)</h1><p style=\"text-align:\(align)\">\(text)</p></body>")
        }
        // Preserve old manifest/spine entries and all old XHTML body bytes, changing only head links.
        let items=Dictionary(uniqueKeysWithValues:manifest.children.filter{$0.name=="item"}.compactMap { item in item.attrs["id"].map{($0,item)} })
        var changed=Set<String>()
        for ref in spine.children where ref.name=="itemref" && !bodyCSS.isEmpty {
            guard let id=ref.attrs["idref"],let item=items[id],let href=item.attrs["href"],item.attrs["media-type"]=="application/xhtml+xml" else { throw BookError.invalid("spine") }
            if (item.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("nav") { continue }
            let path=try BookEngine.path(href,relativeTo:opf); guard let data=try files.read(path),changed.insert(path).inserted else { throw BookError.unsupported("shared spine path") }
            let root=try XMLReader.parse(data); try check(root)
            guard root.name=="html",root.attrs["xmlns"]==htmlNS,let head=root.children.first(where:{$0.name=="head"}),head.attrs["xmlns"]==nil || head.attrs["xmlns"]==htmlNS else { throw BookError.unsupported("XHTML head namespace") }
            let patch=try XMLPatch(data), end=try patch.unique("head",parent:["html"],closing:true)
            let link="<link rel=\"stylesheet\" type=\"text/css\" href=\"\(try BookEngine.escape(relative(cssPath,from:path)))\"/>"
            let updated=try patch.applying([(NSRange(location:end.range.location,length:0),link)])
            try files.put(updated,at:path)
        }
        let patch=try XMLPatch(opfData), m=try patch.unique("manifest",parent:["package"],closing:true), s=try patch.unique("spine",parent:["package"],closing:false), md=try patch.unique("metadata",parent:["package"],closing:true)
        var edits=[(NSRange(location:m.range.location,length:0),addedManifest),(NSRange(location:NSMaxRange(s.range),length:0),addedSpine)]
        if let details=design.publicationDetails {
            let additions=try Bibliography.opf(details,metadata:metadata,prefix:prefix)
            if !additions.isEmpty {edits.append((NSRange(location:md.range.location,length:0),additions))}
        }
        if let spread=typography.pageSpread {
            let existing=metadata.children.filter{$0.name=="meta" && $0.attrs["property"]=="rendition:spread"}
            guard existing.isEmpty else{throw BookError.unsupported("existing rendition:spread; preserve original")}
            edits.append((NSRange(location:md.range.location,length:0),"<meta property=\"rendition:spread\">\(spread)</meta>"))
        }
        // Refresh the required EPUB3 modification timestamp without touching other metadata.
        let metas=metadata.children.filter{$0.name=="meta"}, indices=metas.indices.filter{metas[$0].attrs["property"]=="dcterms:modified"}
        let stamp=ISO8601DateFormatter().string(from:Date())
        if indices.isEmpty { edits.append((NSRange(location:md.range.location,length:0),"<meta property=\"dcterms:modified\">\(stamp)</meta>")) }
        else {
            let opens=patch.tags.filter{$0.name=="meta" && $0.parents==["package","metadata"] && !$0.closing}
            guard indices.count==1,opens.count==metas.count,!opens[indices[0]].empty else { throw BookError.unsupported("modified metadata") }
            let start=NSMaxRange(opens[indices[0]].range)
            guard let end=patch.tags.first(where:{$0.range.location>=start && $0.name=="meta" && $0.closing && $0.parents==["package","metadata"]}) else { throw BookError.invalid("modified meta end") }
            edits.append((NSRange(location:start,length:end.range.location-start),stamp))
        }
        try files.put(patch.applying(edits),at:opf)
        return newPages
    }
}
