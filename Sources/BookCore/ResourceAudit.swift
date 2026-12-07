import Foundation

public struct ResourceAuditReport: Sendable {
    public let totalBytes: Int
    public let references: Int
    public let missing: [String]
    public let unlisted: [String]
    public let candidates: [String]
    public let limitations: [String]
    public var coverageLimited: Bool { !limitations.isEmpty }
    public var text: String {
        (["资源审计 · \(totalBytes) bytes · \(references) 引用"] +
         [("缺失引用",missing),("未登记引用",unlisted),("未发现入站引用的候选资源（不代表可删除）",candidates),("检查限制",limitations)].flatMap { [$0.0 + "：\($0.1.count)"] + $0.1 }).joined(separator:"\n")
    }
}

/// Read-only dependency report. Never use the candidates as deletion authorization.
public enum ResourceAudit {
    static func cssReferences(_ css:String) throws -> (links:[String],limited:Bool) {
        // Mask comments and ordinary string literals; accept literal url() and quoted @import only.
        // Escaped CSS tokens require a full parser: do not guess their destinations.
        guard css.utf8.count<=512*1024,!css.contains("\\") else {return ([],true)}
        let pattern = #"(?is)/\*.*?\*/|@import\s+(?:"([^"]*)"|'([^']*)')|\burl\(\s*(?:"([^"]*)"|'([^']*)'|([^\s()"']+))\s*\)|"[^"]*"|'[^']*'|/\*|\burl\(|@import"#
        let re=try NSRegularExpression(pattern:pattern),ns=css as NSString
        var links=[String](),limited=false
        for m in re.matches(in:css,range:NSRange(location:0,length:ns.length)) {
            if let r=(1...5).map({m.range(at:$0)}).first(where:{$0.location != NSNotFound}) {
                let value=ns.substring(with:r);if !value.isEmpty {links.append(value)}
            } else {
                let token=ns.substring(with:m.range).lowercased()
                if token=="/*" || token=="url(" {limited=true}
                // @import url(...) is handled by the following URL match.
                if token=="@import" {let tail=ns.substring(from:NSMaxRange(m.range)).trimmingCharacters(in:.whitespacesAndNewlines);if !tail.lowercased().hasPrefix("url("){limited=true}}
            }
            guard links.count<=20_000 else {throw BookError.limit("CSS references")}
        }
        return (links,limited)
    }
    public static func inspect(_ book:Book)throws->ResourceAuditReport{
        guard book.format == .epub else{throw BookError.unsupported("EPUB resource audit")}
        return try inspect(read:{book.resources[$0]},size:{book.resources[$0]?.count},total:book.resources.values.reduce(0){$0+$1.count})
    }
    public static func inspect(_ publication:IndexedPublication)throws->ResourceAuditReport{
        try inspect(read:{try publication.resourceData(at:$0)},size:{publication.resourceSize(at:$0)},total:publication.resourcePaths.reduce(0){$0+(publication.resourceSize(at:$1) ?? 0)})
    }
    private static func inspect(read:(String)throws->Data?,size:(String)->Int?,total:Int)throws->ResourceAuditReport{
        guard let container=try read("META-INF/container.xml") else {throw BookError.unsupported("EPUB resource audit")}
        let roots=try XMLReader.parse(container).all("rootfile")
        guard roots.count==1,let opf=roots[0].attrs["full-path"],let data=try read(opf) else {throw BookError.unsupported("single rendition audit")}
        let pkg=try XMLReader.parse(data),items=pkg.children.first(where:{$0.name=="manifest"})?.children ?? []
        var types=[String:String](),byID=[String:String](),used=Set<String>(),missing=Set<String>(),unlisted=Set<String>(),limits=Set<String>(),references=0,cssBytes=0
        for item in items where item.name=="item" {
            guard let href=item.attrs["href"],let id=item.attrs["id"],let media=item.attrs["media-type"] else {throw BookError.invalid("manifest item")}
            let path=try BookEngine.path(href,relativeTo:opf);types[path]=media;byID[id]=path
            if (item.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("cover-image"){used.insert(path)}
        }
        var nodes=[pkg]
        while let n=nodes.popLast() {
            for key in ["idref","fallback","media-overlay","refines","content"] {if let id=n.attrs[key],let target=byID[id.hasPrefix("#") ? String(id.dropFirst()):id]{used.insert(target)}}
            nodes.append(contentsOf:n.children)
        }
        func link(_ raw:String,from:String)throws {
            let value=raw.trimmingCharacters(in:.whitespacesAndNewlines)
            guard !value.isEmpty else{return};references+=1;guard references<=200_000 else{throw BookError.limit("audit references")}
            if value.lowercased().hasPrefix("data:"){return}
            if value.contains(":") || value.hasPrefix("//"){limits.insert("外部链接未访问：\(from)");return}
            let name=String(value.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)[0])
            let target:String
            do {target=name.isEmpty ? from : try BookEngine.path(name,relativeTo:from)}catch{limits.insert("未解析的 URL：\(from)");return}
            used.insert(target)
            if size(target)==nil {missing.insert("\(from) → \(target)")}
            else if types[target]==nil {unlisted.insert("\(from) → \(target)")}
            guard missing.count+unlisted.count+limits.count<=10_000 else{throw BookError.limit("audit report")}
        }
        func css(_ raw:String,from:String)throws {
            let size=raw.utf8.count
            guard size<=512*1024,cssBytes+size<=4*1024*1024 else{limits.insert("CSS 检查预算超限：\(from)");return}
            cssBytes+=size;let scanned=try cssReferences(raw)
            if scanned.limited {limits.insert("复杂或无法解析的 CSS：\(from)")}
            for value in scanned.links {try link(value,from:from)}
        }
        for path in types.keys.sorted() {
            try Task.checkCancellation()
            guard let media=types[path],let length=size(path) else{missing.insert(path);continue}
            if media=="text/css" {
                if length<=512*1024,let bytes=try read(path),let raw=String(data:bytes,encoding:.utf8){try css(raw,from:path)}else{limits.insert("非 UTF-8 或超限 CSS：\(path)")};continue
            }
            guard ["application/xhtml+xml","image/svg+xml","application/x-dtbncx+xml","application/smil+xml"].contains(media) else{if media.contains("javascript"){limits.insert("脚本引用未分析：\(path)")};continue}
            guard length<=2*1024*1024,let bytes=try read(path),let root=try? XMLReader.parse(bytes) else{limits.insert("未检查的文档：\(path)");continue}
            if !root.all("base").isEmpty {limits.insert("HTML 基址变更未解析：\(path)");continue}
            var stack=[root]
            while let node=stack.popLast() {
                if node.attrs["xml:base"] != nil || node.name=="base" {limits.insert("基址变更未解析：\(path)");continue}
                if node.attrs["srcset"] != nil || node.name=="script" {limits.insert("动态或多候选引用未解析：\(path)")}
                for key in ["href","src","xlink:href","poster","data"] {if let value=node.attrs[key]{try link(value,from:path)}}
                if let style=node.attrs["style"]{try css(style,from:path)}
                if node.name=="style"{try css(node.text,from:path)}
                stack.append(contentsOf:node.children)
            }
        }
        let candidates=types.keys.filter {p in let t=types[p] ?? "";return (t.hasPrefix("image/") || t.hasPrefix("font/") || t=="text/css" || t=="application/vnd.ms-opentype" || t=="application/font-woff") && !used.contains(p)}.sorted()
        return ResourceAuditReport(totalBytes:total,references:references,missing:missing.sorted(),unlisted:unlisted.sorted(),candidates:candidates,limitations:limits.sorted())
    }
}
