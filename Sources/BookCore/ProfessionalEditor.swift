import Foundation

public enum EditorOperation: Codable, Sendable {
    case appendChapter(title:String,text:String)
    case epubSplit(chapter:Int,block:Int,title:String)
    case epubMerge(chapter:Int)
    case move(chapter:Int,to:Int)
    case split(chapter:Int,line:Int,title:String)
    case merge(chapter:Int)
    case rename(chapter:Int,title:String)
    case replaceChapter(chapter:Int,text:String)
    case replaceLines(chapter:Int,start:Int,count:Int,text:String)
    case replaceText(ReplaceRule)
    case refineText(RefinementPreset)
    case refineOutline(count:Int)
    case refineProtectedWhitespace
    case refineNotices([RefinementNoticeEdit])
    case refineProtectedNotices([RefinementNoticeEdit])
    case refineLiteral(ReplaceRule)
    case metadata(title:String,author:String)
    case paragraph(path:String,index:Int,text:String)
    case stylesheet(path:String,css:String)
    case image(path:String,data:Data)
    case addImage(chapter:Int,name:String,data:Data,alt:String)
    case renameImage(path:String,name:String)
    case deleteImage(path:String)
    public var label:String{switch self{case .appendChapter:"新增章节";case .epubSplit,.split:"拆分章节";case .epubMerge,.merge:"合并章节";case .move:"移动章节";case .rename:"章节改名";case .replaceChapter,.replaceLines,.paragraph:"正文编辑";case .replaceText:"全文替换";case .refineOutline,.refineText,.refineProtectedWhitespace:"智能精修";case .refineNotices,.refineProtectedNotices:"逐处清理网页残留";case .refineLiteral:"正文安全替换";case .metadata:"书籍资料";case .stylesheet:"样式表";case .image:"替换图片";case .addImage:"插入图片";case .renameImage:"图片改名";case .deleteImage:"删除图片"}}
}
public struct EditorHistory: Codable, Sendable {
    public var operations:[EditorOperation]=[]
    public var operationIDs:[UUID]? = nil
    public var cursor=0
    public init() {}
}
public struct ChapterIdentity:Sendable,Identifiable,Equatable{
    public let id:String
    public var mergedIDs:[String]=[]
    public var index:Int
}
extension EditorHistory{
    func resolvedIDs(project:UUID)throws->[UUID]{
        if let operationIDs{
            guard operationIDs.count==operations.count,Set(operationIDs).count==operationIDs.count else{throw BookError.invalid("history operation identity")}
            return operationIDs
        }
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        return try operations.enumerated().map{index,operation in
            let prefix=Data((project.uuidString+":"+String(index)+":").utf8)
            let hex=ContentDigest.sha256(prefix+(try encoder.encode(operation)))
            let value=String(hex.prefix(32)),chars=Array(value)
            let uuid=[String(chars[0..<8]),String(chars[8..<12]),String(chars[12..<16]),String(chars[16..<20]),String(chars[20..<32])].joined(separator:"-")
            guard let id=UUID(uuidString:uuid)else{throw BookError.invalid("legacy operation identity")};return id
        }
    }
    func chapterIdentities(project:UUID,base:[String])throws->[ChapterIdentity]{
        guard operations.count<=32,(0...operations.count).contains(cursor),Set(base).count==base.count else{throw BookError.invalid("chapter identity base")}
        let ids=try resolvedIDs(project:project)
        var rows=base.enumerated().map{ChapterIdentity(id:"base:"+$0.element,index:$0.offset)}
        for i in 0..<cursor{
            try Task.checkCancellation()
            let next=ChapterIdentity(id:"edit:"+ids[i].uuidString,index:0)
            switch operations[i]{
            case let .refineOutline(count):
                guard rows.count == 1, count > 0, count < ZIP.countLimit-8 else { throw BookError.invalid("outline identity") }
                for j in 1..<count { rows.append(.init(id:next.id+":\(j)",index:j)) }
            case .appendChapter:rows.append(next)
            case let .split(chapter,_,_),let .epubSplit(chapter,_,_):
                guard rows.indices.contains(chapter)else{throw BookError.invalid("split identity")};rows.insert(next,at:chapter+1)
            case let .merge(chapter),let .epubMerge(chapter):
                guard rows.indices.contains(chapter),chapter+1<rows.count else{throw BookError.invalid("merge identity")}
                let removed=rows.remove(at:chapter+1);rows[chapter].mergedIDs += [removed.id]+removed.mergedIDs
            case let .move(chapter,to):
                guard rows.indices.contains(chapter),rows.indices.contains(to)else{throw BookError.invalid("move identity")};rows.swapAt(chapter,to)
            default:break
            }
        }
        for i in rows.indices{rows[i].index=i}
        return rows
    }
}
public struct EditorHit: Sendable, Identifiable {
    public let id:Int, chapter:Int, title:String, excerpt:String
}
public struct EditableParagraph: Sendable, Identifiable {
    public let id:Int, text:String
}
public struct StructureReport: Sendable {
    public let documents:Int, resources:Int, links:Int, errors:[String], warnings:[String]
}
public enum ProfessionalEditor {
    public static func search(_ book:Book,query:String) throws -> [EditorHit] {
        guard !query.isEmpty,query.utf8.count<=256 else {throw BookError.invalid("search query")}
        var result=[EditorHit]()
        for (i,c) in book.chapters.enumerated() {
            try Task.checkCancellation()
            var start=c.text.startIndex
            while let r=c.text.range(of:query,options:.literal,range:start..<c.text.endIndex) {
                let a=c.text.index(r.lowerBound,offsetBy:-30,limitedBy:c.text.startIndex) ?? c.text.startIndex
                let b=c.text.index(r.upperBound,offsetBy:30,limitedBy:c.text.endIndex) ?? c.text.endIndex
                result.append(EditorHit(id:result.count,chapter:i,title:c.title,excerpt:String(c.text[a..<b])))
                if result.count==500 {return result};start=r.upperBound
            }
        };return result
    }
    static func validateHistory(_ history: EditorHistory) throws {
        guard history.operations.count<=32,(0...history.operations.count).contains(history.cursor),try JSONEncoder().encode(history).count<=24*1024*1024 else {throw BookError.limit("edit history")}
        if let ids=history.operationIDs{
            guard ids.count==history.operations.count,Set(ids).count==ids.count else{throw BookError.invalid("history operation identity")}
        }
    }
    static func apply(_ book:Book,history:EditorHistory) throws -> Book {
        try validateHistory(history)
        try Task.checkCancellation()
        if history.cursor==0 {return book}
        if book.format == .epub {
            var result=book, pending=[EditorOperation]()
            for op in history.operations.prefix(history.cursor) {
                try Task.checkCancellation()
                switch op {
                case let .appendChapter(title,text):
                    if !pending.isEmpty {result=try epub(result,pending);pending=[]}
                    result=try EPUBStructure.appendChapter(result,title:title,text:text)
                case let .rename(i,title):
                    if !pending.isEmpty {result=try epub(result,pending);pending=[]}
                    result=try EPUBStructure.renameChapter(result,index:i,title:title)
                case let .epubSplit(i,block,title):
                    if !pending.isEmpty {result=try epub(result,pending);pending=[]}
                    result=try EPUBStructure.transform(result,index:i,split:block,title:title)
                case let .epubMerge(i):
                    if !pending.isEmpty {result=try epub(result,pending);pending=[]}
                    result=try EPUBStructure.transform(result,index:i,split:nil,title:nil)
                case let .move(i,j):
                    if !pending.isEmpty {result=try epub(result,pending);pending=[]}
                    result=try EPUBStructure.swap(result,index:i,other:j)
                case .addImage, .renameImage, .deleteImage:
                    if !pending.isEmpty {result=try epub(result,pending);pending=[]}
                    result=try EPUBStructure.editImage(result,operation:op)
                default:pending.append(op)
                }
            }
            return pending.isEmpty ? result : try epub(result,pending)
        }
        var chapters=book.chapters
        for op in history.operations.prefix(history.cursor) {
            try Task.checkCancellation()
            func check(_ i:Int) throws {guard chapters.indices.contains(i) else {throw BookError.invalid("chapter index")}}
            switch op {
            case let .appendChapter(title,text):
                try validTitle(title);guard text.utf8.count<=500_000,!text.contains("\0") else{throw BookError.limit("chapter text")};chapters.append(Chapter(title:title,text:text,volume:chapters.last?.volume))
            case let .split(i,line,title):
                try check(i);try validTitle(title);let c=chapters[i],lines=c.text.components(separatedBy:"\n")
                guard line>0,line<lines.count else {throw BookError.invalid("split line")}
                chapters.replaceSubrange(i...i,with:[Chapter(title:c.title,text:lines.prefix(line).joined(separator:"\n"),volume:c.volume),Chapter(title:title,text:lines.dropFirst(line).joined(separator:"\n"),volume:c.volume)])
            case let .merge(i):
                try check(i);guard i+1<chapters.count,chapters[i].volume==chapters[i+1].volume else {throw BookError.invalid("merge requires adjacent same-volume chapters")}
                let a=chapters[i],b=chapters[i+1];chapters.replaceSubrange(i...i+1,with:[Chapter(title:a.title,text:a.text+"\n"+b.text,volume:a.volume)])
            case let .move(i,j):
                try check(i);try check(j);guard abs(i-j)==1,chapters[i].volume==chapters[j].volume else {throw BookError.invalid("move requires adjacent same-volume chapters")};chapters.swapAt(i,j)
            case let .rename(i,title):try check(i);try validTitle(title);let c=chapters[i];chapters[i]=Chapter(title:title,text:c.text,volume:c.volume)
            case let .replaceChapter(i,text):try check(i);guard text.utf8.count<=500_000,!text.contains("\0") else {throw BookError.limit("chapter text")};let c=chapters[i];chapters[i]=Chapter(title:c.title,text:text,volume:c.volume)
            case let .replaceLines(i,start,count,text):
                try check(i);let c=chapters[i];var lines=c.text.components(separatedBy:"\n")
                guard start>=0,count>0,count<=200,start<lines.count,count<=lines.count-start,text.utf8.count<=500_000,!text.contains("\0") else {throw BookError.invalid("line block")}
                lines.replaceSubrange(start..<start+count,with:text.components(separatedBy:"\n"));chapters[i]=Chapter(title:c.title,text:lines.joined(separator:"\n"),volume:c.volume)
            case let .refineOutline(count):
                guard chapters.count == 1, chapters[0].volume == nil else { throw BookError.conflict }
                chapters = try SceneText.outline(chapters[0])
                guard chapters.count == count else { throw BookError.conflict }
            case let .refineNotices(edits):
                chapters = try NoticeRefinement.applyTXT(edits, chapters: chapters)
            case let .refineProtectedNotices(edits):
                guard edits.allSatisfy({ AnnotationMarkers.textKind($0.expected) == nil }) else { throw BookError.invalid("protected annotation") }
                chapters = try NoticeRefinement.applyTXT(edits, chapters: chapters)
            case .replaceText, .refineText, .refineLiteral, .refineProtectedWhitespace:
                var total=0
                for i in chapters.indices {let c=chapters[i],text=try RefinementProtection.transformTXT(op, in: c.text).0;total += text.utf8.count+1;guard total<=ZIP.entryLimit else {throw BookError.limit("replacement total")};chapters[i]=Chapter(title:c.title,text:text,volume:c.volume)}
            default:throw BookError.unsupported("EPUB-only edit")
            }
            guard chapters.count<ZIP.countLimit-8,chapters.reduce(0,{$0+$1.text.utf8.count+1})<=ZIP.entryLimit else {throw BookError.limit("edited text")}
        }
        return Book(title:book.title,author:book.author,chapters:chapters,format:.txt,source:book.source,resources:[:],details:book.details)
    }
    static func validTitle(_ title:String) throws {guard !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,title.utf8.count<=4096 else {throw BookError.invalid("title")};_=try BookEngine.escape(title)}
    private static func opf(read:(String)throws->Data?) throws -> (String,XMLNode) {
        guard let data=try read("META-INF/container.xml") else {throw BookError.invalid("container")};let roots=try XMLReader.parse(data).all("rootfile")
        guard roots.count==1,let path=roots.first?.attrs["full-path"],let opf=try read(path) else {throw BookError.unsupported("rendition")};return (path,try XMLReader.parse(opf))
    }
    private static func manifest(_ path:String,_ package:XMLNode) throws -> [String:String] {
        var result=[String:String]();for item in package.children.first(where:{$0.name=="manifest"})?.children ?? [] where item.name=="item" {guard let href=item.attrs["href"],let media=item.attrs["media-type"] else {throw BookError.invalid("manifest")};let p=try BookEngine.path(href,relativeTo:path);guard result[p]==nil else {throw BookError.unsupported("duplicate manifest path")};result[p]=media};return result
    }
    private static func leaves(_ data: Data, protecting: Bool = false) throws
        -> (XMLPatch, [(NSRange, String)], Set<Int>) {
        let (patch, root) = try XMLPatch.parsed(data)
        guard root.name == "html", root.attrs["xmlns"] == "http://www.w3.org/1999/xhtml" else {
            throw BookError.unsupported("XHTML namespace")
        }
        let ns = patch.text as NSString
        var list: [(NSRange, String)] = [], protected = Set<Int>()
        try RefinementProtection.walk(patch, root: root, protecting: protecting) { index, node, blocked in
            let tag = patch.tags[index]
            guard !tag.empty, ["p","h1","h2","h3","h4"].contains(tag.name),
                  tag.parents.first == "html", tag.parents.contains("body"),
                  !tag.parents.contains(where: { ["script","style","svg","math","a"].contains($0) }),
                  patch.tags.indices.contains(index + 1) else { return }
            let close = patch.tags[index + 1]
            guard close.closing, close.name == tag.name, close.parents == tag.parents else { return }
            let start = NSMaxRange(tag.range)
            let range = NSRange(location: start, length: close.range.location - start)
            // Comments, processing instructions and CDATA are not editable leaves.
            guard ns.range(of: "<", options: .literal, range: range).location == NSNotFound else { return }
            guard node.children.isEmpty else { throw BookError.invalid("text leaf alignment") }
            if blocked { protected.insert(start) }
            list.append((range, node.text))
        }
        return (patch, list, protected)
    }
    public static func paragraphs(_ book:Book,path:String) throws -> [EditableParagraph] {
        guard book.format == .epub,let data=book.resources[path],path.lowercased().hasSuffix(".xhtml") else {throw BookError.invalid("XHTML resource")}
        return try leaves(data).1.enumerated().map{EditableParagraph(id:$0.offset,text:$0.element.1)}
    }
    /// Indexed path with the same text-leaf ordering as the existing paragraph editor.
    static func visualParagraphs(_ publication: IndexedPublication, path: String) throws -> [String] {
        let (opfPath, package) = try opf(read: { try publication.resourceData(at: $0) })
        let types = try manifest(opfPath, package)
        guard types[path] == "application/xhtml+xml", let bytes = try publication.resourceData(at: path) else {
            throw BookError.invalid("visual paragraph document")
        }
        return try leaves(bytes).1.map { $0.1 }
    }
    public static func stylesheet(_ book:Book,path:String) throws -> String {
        guard path.lowercased().hasSuffix(".css"),let bytes=book.resources[path],bytes.count<=256*1024,let css=String(data:bytes,encoding:.utf8) else {throw BookError.unsupported("stylesheet")};return css
    }
    // Both the original in-memory editor and the disk overlay share the same mutation rules.
    private static func mutate(_ ops:[EditorOperation],read:(String)throws->Data?,exists:(String)->Bool,put:(Data,String)throws->Void)throws{
        let (path,package)=try opf(read:read),types=try manifest(path,package)
        guard !exists("META-INF/signatures.xml"),package.attrs["version"]?.hasPrefix("3.")==true,package.attrs["xmlns"]=="http://www.idpf.org/2007/opf",!package.all("meta").contains(where:{$0.attrs["property"]=="rendition:layout" && $0.text.contains("pre-paginated")}),!package.all("itemref").contains(where:{($0.attrs["properties"] ?? "").contains("layout-pre-paginated")}) else {throw BookError.unsupported("editable reflowable EPUB3 required")}
        func required(_ path:String)throws->Data{
            guard let bytes=try read(path)else{throw BookError.invalid("missing edit resource")};return bytes
        }
        for op in ops {
            try Task.checkCancellation()
            switch op {
            case let .metadata(title,author):
                try validTitle(title);guard author.utf8.count<=4096 else {throw BookError.limit("author")}
                let raw=try required(path),patch=try XMLPatch(raw),root=try XMLReader.parse(raw),md=try patch.unique("metadata",parent:["package"],closing:true);var edits=[(NSRange,String)]()
                for (name,value) in [("title",title),("creator",author)] {
                    let nodes=root.children.first(where:{$0.name=="metadata"})?.children.filter{$0.name==name} ?? []
                    let tags=patch.tags.filter{$0.name=="dc:"+name && $0.parents==["package","metadata"]}
                    if nodes.isEmpty && name=="creator" {if !value.isEmpty {edits.append((NSRange(location:md.range.location,length:0),"<dc:creator xmlns:dc=\"http://purl.org/dc/elements/1.1/\">\(try BookEngine.escape(value))</dc:creator>"))};continue}
                    guard nodes.count==1,nodes[0].children.isEmpty,tags.count==2,!tags[0].closing,tags[1].closing else {throw BookError.unsupported("complex metadata")}
                    let start=NSMaxRange(tags[0].range);edits.append((NSRange(location:start,length:tags[1].range.location-start),try BookEngine.escape(value)))
                };try put(patch.applying(edits),path)
            case let .paragraph(p,index,text):
                guard types[p]=="application/xhtml+xml",text.utf8.count<=500_000,let data=try read(p) else {throw BookError.invalid("paragraph target")};let (patch,list,_)=try leaves(data);guard list.indices.contains(index) else {throw BookError.invalid("paragraph index")};try put(patch.applying([(list[index].0,try BookEngine.escape(text))]),p)
            case let .refineNotices(edits), let .refineProtectedNotices(edits):
                try NoticeRefinement.validate(edits)
                let protectsAnnotations: Bool
                if case .refineProtectedNotices = op { protectsAnnotations = true } else { protectsAnnotations = false }
                var groups: [String: [Int: String]] = [:]
                for edit in edits {
                    guard case let .paragraph(path, index) = edit.target, index >= 0,
                          types[path] == "application/xhtml+xml" else { throw BookError.invalid("notice paragraph target") }
                    groups[path, default: [:]][index] = edit.expected
                }
                for p in groups.keys.sorted() {
                    try Task.checkCancellation()
                    let (patch, list, protected) = try leaves(required(p), protecting: protectsAnnotations)
                    let allowed = noticeParagraphStarts(patch).subtracting(protected)
                    var changes: [(NSRange, String)] = []
                    for (index, expected) in groups[p] ?? [:] {
                        guard list.indices.contains(index), allowed.contains(list[index].0.location),
                              (!protectsAnnotations || AnnotationMarkers.textKind(expected) == nil),
                              list[index].1 == expected else { throw BookError.conflict }
                        changes.append((list[index].0, ""))
                    }
                    try put(patch.applying(changes), p)
                }
            case let .refineLiteral(rule):
                guard !rule.regex else { throw BookError.invalid("literal refinement") }
                for p in types.keys.sorted() where types[p] == "application/xhtml+xml" {
                    try Task.checkCancellation()
                    guard let data = try read(p) else { continue }
                    let (patch, list, protected) = try leaves(data, protecting: true)
                    var edits: [(NSRange, String)] = [], expanded = 0
                    for (range, text) in list where !protected.contains(range.location) {
                        try Task.checkCancellation()
                        let next = try TextTransform.replacement(rule, in: text).0
                        if next != text {
                            let escaped = try BookEngine.escape(next)
                            expanded += escaped.utf8.count
                            guard expanded <= ZIP.entryLimit else { throw BookError.limit("replacement expansion") }
                            edits.append((range, escaped))
                        }
                    }
                    if !edits.isEmpty { try put(patch.applying(edits), p) }
                }
            case let .replaceText(rule):
                for p in types.keys.sorted() where types[p]=="application/xhtml+xml" {
                    guard let data=try read(p) else {continue};let (patch,list,_)=try leaves(data);var edits=[(NSRange,String)](), expanded=0;for (r,text) in list {let next=try TextTransform.replacement(rule,in:text).0;if next != text {let escaped=try BookEngine.escape(next);expanded += escaped.utf8.count;guard expanded<=ZIP.entryLimit else {throw BookError.limit("replacement expansion")};edits.append((r,escaped))}};if !edits.isEmpty {try put(patch.applying(edits),p)}
                }
            case let .stylesheet(p,css):
                // Conservative local-only CSS subset: no functions, escapes, imports, comments or URLs.
                let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 \t\r\n{}:;.,#%_-+>~*=![]\"'")
                guard types[p]=="text/css",css.utf8.count<=256*1024,css.unicodeScalars.allSatisfy({allowed.contains($0)}),!css.lowercased().contains("expression"),!css.lowercased().contains("behavior") else {throw BookError.unsupported("CSS subset / external resources")};try put(Data(css.utf8),p)
            case let .image(p,data):
                guard data.count<=16*1024*1024,let type=types[p],(type=="image/png" && data.count>=24 && data.starts(with:[137,80,78,71,13,10,26,10]) && Data(data.dropFirst(12).prefix(4))==Data("IHDR".utf8)) || (type=="image/jpeg" && data.count>=4 && data.starts(with:[255,216,255]) && data.suffix(2)==Data([255,217])) else {throw BookError.invalid("image type / signature")};try put(Data(data),p)
            default:throw BookError.unsupported("chapter restructuring is TXT-only")
            }
        }
        let stamp=ISO8601DateFormatter().string(from:Date()),raw=try required(path),patch=try XMLPatch(raw),root=try XMLReader.parse(raw)
        let meta=root.children.first(where:{$0.name=="metadata"})?.children.filter{$0.name=="meta"} ?? []
        let indices=meta.indices.filter{meta[$0].attrs["property"]=="dcterms:modified"}
        if indices.isEmpty {let end=try patch.unique("metadata",parent:["package"],closing:true);try put(patch.applying([(NSRange(location:end.range.location,length:0),"<meta property=\"dcterms:modified\">\(stamp)</meta>")]),path)}
        else {let tags=patch.tags.filter{$0.name=="meta" && $0.parents==["package","metadata"] && !$0.closing};guard indices.count==1,tags.count==meta.count,!tags[indices[0]].empty else{throw BookError.unsupported("modified metadata")};let start=NSMaxRange(tags[indices[0]].range);guard let end=patch.tags.first(where:{$0.range.location>=start && $0.name=="meta" && $0.closing && $0.parents==["package","metadata"]}) else{throw BookError.invalid("modified metadata")};try put(patch.applying([(NSRange(location:start,length:end.range.location-start),stamp)]),path)}
    }
    private static func epub(_ book:Book,_ ops:[EditorOperation]) throws -> Book {
        var files=book.resources,total=files.values.reduce(0){$0+$1.count}
        let paths=Set(files.keys)
        try mutate(ops,read:{files[$0]},exists:{paths.contains($0)},put:{data,path in
            let next=total-(files[path]?.count ?? 0)+data.count
            guard ZIP.safe(path),data.count<=ZIP.entryLimit,next<=ZIP.totalLimit else{throw BookError.limit("edit overlay")}
            files[path]=data;total=next
        })
        let output=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        let result=try BookEngine.parse(output,format:.epub);guard result.chapters.count==book.chapters.count,result.navigation==book.navigation else {throw BookError.invalid("changed reading order")}
        let old=try validate(book),new=try validate(result);guard Set(new.errors).isSubset(of:Set(old.errors)) else {throw BookError.invalid("introduced broken links")};return result
    }
    static func supportsDiskHistory(_ history:EditorHistory?)->Bool{
        guard let history,history.cursor>0,history.cursor<=history.operations.count else{return false}
        return history.operations.prefix(history.cursor).allSatisfy{op in
            switch op{case .metadata,.paragraph,.replaceText,.refineLiteral,.refineNotices,.refineProtectedNotices,.stylesheet,.image,.rename,.move,.epubSplit,.epubMerge,.appendChapter,.addImage,.renameImage,.deleteImage:return true;default:return false}
        }
    }
    private static func structural(_ op:EditorOperation)->Bool{
        switch op{case .rename,.move,.epubSplit,.epubMerge,.appendChapter,.addImage,.renameImage,.deleteImage:return true;default:return false}
    }
    /// Replay local batches and structural operations into verified disk candidates.
    /// The original remains immutable; only the final candidate is published.
    static func saveDisk(_ original:IndexedPublication,history:EditorHistory,to destination:URL)throws{
        guard supportsDiskHistory(history) else { throw BookError.limit("disk edit history") }
        try validateHistory(history)
        let fm=FileManager.default
        guard !fm.fileExists(atPath:destination.path)else{throw BookError.conflict}
        let dir=destination.deletingLastPathComponent().appendingPathComponent(".editor-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true);defer{try? fm.removeItem(at:dir)}
        try original.archive.verifyAll()
        var current=original,previous:URL?,pending=[EditorOperation]()
        func stage(_ operations:[EditorOperation])throws{
            let scratch=dir.appendingPathComponent(UUID().uuidString,isDirectory:true)
            try fm.createDirectory(at:scratch,withIntermediateDirectories:true)
            defer{try? fm.removeItem(at:scratch)}
            let overlay=DesignOverlay(current,directory:scratch)
            let old=try validate(current)
            let structuralOp=operations.count==1 && structural(operations[0])
            let expected:[String]
            if structuralOp{expected=try EPUBStructure.stageDisk(current,operation:operations[0],overlay:overlay)}
            else{
                expected=current.documentPaths
                try mutate(operations,read:{try overlay.read($0)},exists:{overlay.contains($0)},put:{try overlay.put($0,at:$1)})
            }
            let entries=overlay.paths,candidate=dir.appendingPathComponent(UUID().uuidString+".epub")
            try ZIP.writeFile(to:candidate,count:entries.count){try overlay.entry(entries[$0])}
            let output=try IndexedPublication.build(ZIP.index(file:candidate),title:"Untitled",verifyAll:true)
            guard output.documentPaths==expected,Set(output.resourcePaths)==Set(entries)else{throw BookError.invalid("changed reading order or resources")}
            let new=try validate(output)
            if structuralOp{
                switch operations[0]{
                case .appendChapter:
                    guard Set(new.errors).isSubset(of:Set(old.errors)),Array(output.navigation.dropLast())==current.navigation,output.navigation.last?.path==expected.last else{throw BookError.invalid("append validation")}
                    for index in 0..<current.documentCount{
                        guard try output.chapter(index)==current.chapter(index)else{throw BookError.invalid("append changed chapter")}
                    }
                case .addImage,.renameImage,.deleteImage:
                    guard new.errors.isEmpty,output.navigation==current.navigation else{throw BookError.invalid("image edit validation")}
                default:guard new.errors.isEmpty else{throw BookError.invalid("chapter structure validation")}
                }
                if case let .rename(index,title)=operations[0]{
                    guard output.chapterTitle(index)==title else{throw BookError.invalid("chapter rename validation")}
                }
            }else{
                guard output.navigation==current.navigation,Set(new.errors).isSubset(of:Set(old.errors))else{throw BookError.invalid("introduced broken links or changed navigation")}
            }
            for path in entries{
                try Task.checkCancellation()
                guard try output.resourceData(at:path)==overlay.read(path)else{throw BookError.invalid("edit output mismatch")}
            }
            let obsolete=previous;current=output;previous=candidate
            if let obsolete{try fm.removeItem(at:obsolete)}
        }
        for op in history.operations.prefix(history.cursor){
            try Task.checkCancellation()
            if structural(op){
                if !pending.isEmpty{try stage(pending);pending=[]}
                try stage([op])
            }else{pending.append(op)}
        }
        if !pending.isEmpty{try stage(pending)}
        guard let previous else{throw BookError.invalid("empty edit transaction")}
        try Task.checkCancellation()
        try fm.moveItem(at:previous,to:destination)
    }

    public static func validate(_ book:Book) throws -> StructureReport {
        if book.format == .txt {return StructureReport(documents:book.chapters.count,resources:0,links:0,errors:[],warnings:[])}
        let paths=Set(book.resourcePaths)
        return try validate(documents:book.chapters.count,paths:paths,read:{book.resources[$0]})
    }
    static func validate(_ publication:IndexedPublication)throws->StructureReport{
        try validate(documents:publication.documentCount,paths:Set(publication.resourcePaths),read:{try publication.resourceData(at:$0)})
    }
    private static func validate(documents:Int,paths:Set<String>,read:(String)throws->Data?)throws->StructureReport{
        let (p,package)=try opf(read:read),types=try manifest(p,package);var ids=[String:Set<String>](),links=[(String,String)](),errors=Set<String>(),warnings=Set<String>()
        for (path,type) in types where ["application/xhtml+xml","image/svg+xml","application/x-dtbncx+xml"].contains(type) {
            try Task.checkCancellation();guard let data=try read(path) else {errors.insert("missing: \(path)");continue};let root=try XMLReader.parse(data);var stack=[root],seen=Set<String>()
            while let n=stack.popLast() {if let id=n.attrs["id"] ?? n.attrs["xml:id"],!seen.insert(id).inserted {errors.insert("duplicate ID: \(path)#\(id)")};for key in ["href","src","xlink:href"] {if let href=n.attrs[key],!href.isEmpty {guard links.count<200_000 else {throw BookError.limit("link count")};links.append((path,href))}};stack.append(contentsOf:n.children)};ids[path]=seen
        }
        for (path,href) in links {
            if href.contains(":") || href.hasPrefix("//") {warnings.insert("external or nonlocal link: \(path)");continue}
            let parts=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false),name=String(parts[0]);let target:String
            do {target=name.isEmpty ? path : try BookEngine.path(name,relativeTo:path)}catch{errors.insert("invalid link: \(path) → \(href)");continue}
            if !paths.contains(target) {errors.insert("missing target: \(path) → \(href)")}
            else if parts.count==2,!parts[1].isEmpty,let targetIDs=ids[target],!targetIDs.contains(String(parts[1]).removingPercentEncoding ?? String(parts[1])) {errors.insert("missing anchor: \(path) → \(href)")}
            guard errors.count<=10_000,warnings.count<=10_000 else {throw BookError.limit("validation report")}
        }
        warnings.insert("CSS URL, full EPUB specification and reader rendering are not validated.")
        return StructureReport(documents:documents,resources:paths.count,links:links.count,errors:errors.sorted(),warnings:warnings.sorted())
    }
}

extension ProfessionalEditor {
    /// Only paragraph leaves, never headings, navigation markup or footnote containers.
    private static func noticeParagraphStarts(_ patch: XMLPatch) -> Set<Int> {
        Set(patch.tags.filter {
            !$0.closing && !$0.empty && $0.name == "p" &&
            !$0.parents.contains(where: { ["aside", "nav", "blockquote", "figure", "footer", "header"].contains($0) })
        }.map { NSMaxRange($0.range) })
    }

    static func visitNoticeParagraphs(_ book: Book, _ visit: (String, Int, Int, String, String) throws -> Void) throws {
        let (path, package) = try opf(read: { book.resources[$0] })
        let types = try manifest(path, package)
        var visited = Set<String>()
        for (chapterIndex, documentPath) in book.documentPaths.enumerated() {
            try Task.checkCancellation()
            guard visited.insert(documentPath).inserted, types[documentPath] == "application/xhtml+xml",
                  book.chapters.indices.contains(chapterIndex), let data = book.resources[documentPath] else { continue }
            let (patch, list, protected) = try leaves(data, protecting: true)
            let allowed = noticeParagraphStarts(patch).subtracting(protected)
            for (index, entry) in list.enumerated() where allowed.contains(entry.0.location) {
                try Task.checkCancellation()
                try visit(documentPath, chapterIndex, index, book.chapters[chapterIndex].title, entry.1)
            }
        }
    }

    /// Visit the same protected text-only leaves used by the new refinement operation.
    /// Advanced explicit replaceText and old histories retain their previous scope.
    static func visitRefinementText(_ book: Book, _ visit: (String, String) throws -> Void) throws {
        if book.format == .txt {
            for chapter in book.chapters {
                try Task.checkCancellation()
                try visit(chapter.title, chapter.text)
            }
            return
        }
        let (opfPath, package) = try opf(read: { book.resources[$0] })
        let types = try manifest(opfPath, package)
        var titles: [String: String] = [:]
        for (index, path) in book.documentPaths.enumerated() where book.chapters.indices.contains(index) {
            titles[path] = book.chapters[index].title
        }
        for path in types.keys.sorted() where types[path] == "application/xhtml+xml" {
            try Task.checkCancellation()
            guard let bytes = book.resources[path] else { continue }
            let (_, list, protected) = try leaves(bytes, protecting: true)
            for (range, text) in list where !protected.contains(range.location) {
                try Task.checkCancellation()
                try visit(titles[path] ?? "附加文档", text)
            }
        }
    }
}

public struct ProfessionalReplacementPreview: Sendable {
    public let changes: RefinementPreview
    public let before: Int
    public let after: Int
}

extension ProjectStore {
    /// Manual replacement keeps its broader scope, but uses the same reviewed
    /// snapshot, recovery write and revision check as smart refinement.
    public func previewReplacement(_ draft: ProjectDraft, rule: ReplaceRule) throws -> ProfessionalReplacementPreview {
        let original = try book(draft)
        let candidate = try edit(draft, operation: .replaceText(rule))
        let revised = try book(candidate)
        var examples: [RefinementExample] = []
        var changed = 0, before = 0, after = 0
        for (old, new) in zip(original.chapters, revised.chapters) {
            try Task.checkCancellation()
            before += old.text.count
            after += new.text.count
            guard old.text != new.text else { continue }
            changed += 1
            if examples.count < 20 {
                let pair = SmartRefinement.difference(old.text, new.text)
                examples.append(.init(id: examples.count, title: old.title, before: pair.0, after: pair.1))
            }
        }
        let changes = RefinementPreview(rules: [], changedUnits: changed, examples: examples,
            isEPUB: original.format == .epub, baseDigest: try SmartRefinement.digest(draft),
            candidate: changed > 0 ? candidate : nil)
        return .init(changes: changes, before: before, after: after)
    }
}
