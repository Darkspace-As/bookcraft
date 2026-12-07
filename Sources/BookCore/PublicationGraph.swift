import Foundation

public enum DiagnosticSeverity:String,Codable,Sendable,CaseIterable{case error,warning,suggestion}
public enum DiagnosticCode:String,Codable,Sendable{
    case missingResource="BC-G001",invalidReference="BC-G002",missingAnchor="BC-G003",duplicateAnchor="BC-G004"
    case unsupportedReference="BC-G005",missingAlt="BC-A001",missingLanguage="BC-A002",missingTitle="BC-A003"
    case noteWithoutBacklink="BC-N001",unverifiedNote="BC-N002",duplicateAsset="BC-R001",coverage="BC-G006"
}
public struct PublicationDiagnostic:Sendable,Identifiable{
    public let id:String,code:DiagnosticCode,severity:DiagnosticSeverity,message:String,path:String
    public let anchor:String?,targetPath:String?,targetFragment:String?,suggestion:String
}
public enum PublicationEdgeKind:String,Sendable{case hyperlink,image,stylesheet,cssResource,noteReference,backlink,media,metadata}
public struct PublicationEdge:Sendable{
    public let sourcePath:String,sourceAnchor:String?,targetPath:String,targetFragment:String?,kind:PublicationEdgeKind
}
public struct DuplicateResourceGroup:Sendable,Identifiable{
    public let id:String,paths:[String],bytesPerResource:Int
    public var repeatedBytes:Int{max(0,paths.count-1)*bytesPerResource}
}
public struct PublicationGraph:Sendable{
    public let outline:PublicationOutline,edges:[PublicationEdge],diagnostics:[PublicationDiagnostic],duplicates:[DuplicateResourceGroup]
    public let anchorCount:Int,coverageLimited:Bool
    public var errorCount:Int{diagnostics.filter{$0.severity == .error}.count}
    public var warningCount:Int{diagnostics.filter{$0.severity == .warning}.count}
    private struct Location:Hashable{let path:String,id:String}
    private struct Link{
        let path:String,anchor:String?,noteOwner:String?,href:String,kind:PublicationEdgeKind
    }
    public static func inspect(_ publication:IndexedPublication)throws->Self{
        try build(outline:publication.outline(),read:{try publication.resourceData(at:$0)},size:{publication.resourceSize(at:$0)})
    }
    public static func inspect(_ book:Book)throws->Self{
        try build(outline:PublicationOutline.build(book),read:{book.resources[$0]},size:{book.resources[$0]?.count})
    }
    private static func build(outline:PublicationOutline,read:(String)throws->Data?,size:(String)->Int?)throws->Self{
        var types=[String:String]()
        for item in outline.resources{types[item.id]=item.mediaType}
        var diagnostic=[String:PublicationDiagnostic](),links=[Link](),edges=[PublicationEdge](),anchors=[String:Set<String>](),notes=Set<Location>(),anchorCount=0,limited=false
        func issue(_ code:DiagnosticCode,_ severity:DiagnosticSeverity,_ path:String,_ anchor:String?=nil,_ target:String?=nil,_ fragment:String?=nil,_ message:String,_ suggestion:String)throws{
            let id=[code.rawValue,path,anchor ?? "",target ?? "",fragment ?? "",message].joined(separator:"\u{0}")
            if diagnostic[id] == nil{
                guard diagnostic.count<10_000 else{throw BookError.limit("graph diagnostics")}
                diagnostic[id]=PublicationDiagnostic(id:id,code:code,severity:severity,message:message,path:path,anchor:anchor,targetPath:target,targetFragment:fragment,suggestion:suggestion)
            }
        }
        func coverage(_ path:String,_ message:String)throws{
            limited=true;try issue(.coverage,.warning,path,nil,nil,nil,message,"保留原始资源；复杂规则需要人工检查或完整 EPUBCheck。")
        }
        func add(_ path:String,_ anchor:String?,_ note:String?,_ href:String,_ kind:PublicationEdgeKind)throws{
            guard !href.isEmpty else{return}
            guard href.utf8.count<=4096 else{try coverage(path,"超长引用未解析");return}
            guard links.count<200_000 else{throw BookError.limit("publication edges")}
            links.append(Link(path:path,anchor:anchor,noteOwner:note,href:href,kind:kind))
        }
        var cssBytes=0
        func css(_ value:String,_ path:String,_ anchor:String?)throws{
            guard value.utf8.count<=512*1024,cssBytes+value.utf8.count<=4*1024*1024 else{try coverage(path,"CSS 检查预算超限");return}
            cssBytes+=value.utf8.count
            let scan=try ResourceAudit.cssReferences(value)
            if scan.limited{try coverage(path,"复杂 CSS 引用未完整解析")}
            for href in scan.links{try add(path,anchor,nil,href,.cssResource)}
        }
        for item in outline.resources{
            try Task.checkCancellation()
            let path=item.id,media=item.mediaType
            guard let length=size(path)else{try issue(.missingResource,.error,path,nil,nil,nil,"资源不存在","恢复原资源或修复清单。");continue}
            if media=="text/css"{
                if length<=512*1024,let data=try read(path),let value=String(data:data,encoding:.utf8){try css(value,path,nil)}else{try coverage(path,"非 UTF-8 或超限 CSS")}
                continue
            }
            guard ["application/xhtml+xml","image/svg+xml","application/x-dtbncx+xml","application/smil+xml"].contains(media)else{
                if media.contains("javascript"){try coverage(path,"脚本引用未分析")};continue
            }
            guard length<=2*1024*1024,let data=try read(path),let root=try? XMLReader.parse(data,file:path)else{try coverage(path,"超限或无法解析的 XML 文档");continue}
            if !root.all("base").isEmpty{try coverage(path,"HTML 基址变更未解析");continue}
            if media=="application/xhtml+xml"{
                if (root.attrs["xml:lang"] ?? root.attrs["lang"] ?? "").isEmpty{try issue(.missingLanguage,.suggestion,path,nil,nil,nil,"文档未标明语言","在 XHTML 根元素声明适当语言。")}
                if root.all("title").first?.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty != false{try issue(.missingTitle,.warning,path,nil,nil,nil,"文档缺少有效标题","补充有意义的 XHTML title。")}
            }
            var seen=Set<String>(),stack:[(XMLNode,String?,String?)]=[(root,nil,nil)]
            while let (n,inherited,note)=stack.popLast(){
                let id=n.attrs["id"] ?? n.attrs["xml:id"]
                let anchor=id ?? inherited
                if let id{
                    if !seen.insert(id).inserted{try issue(.duplicateAnchor,.error,path,id,nil,nil,"重复锚点 ID","为重复 ID 分配唯一名称并验证所有入站链接。")}
                    else{anchorCount+=1;guard anchorCount<=200_000 else{throw BookError.limit("publication anchors")}}
                }
                if n.attrs["xml:base"] != nil{try coverage(path,"xml:base 子树未解析");continue}
                let semantic=(n.attrs["epub:type"] ?? "").split(whereSeparator:{$0.isWhitespace})
                let isNote=semantic.contains("footnote") || semantic.contains("endnote") || n.attrs["role"]=="doc-footnote" || n.attrs["role"]=="doc-endnote"
                let owner=isNote ? id ?? note:note
                if isNote,let id{notes.insert(Location(path:path,id:id))}
                if n.attrs["srcset"] != nil || n.name=="script"{try coverage(path,"动态或多候选资源引用未解析")}
                if n.name=="img",n.attrs["alt"]==nil{try issue(.missingAlt,.warning,path,anchor,nil,nil,"图片缺少 alt 属性","为有意义图片添加描述，装饰图使用空 alt。")}
                let noteref=semantic.contains("noteref") || n.attrs["role"]=="doc-noteref"
                for key in ["href","src","xlink:href","poster","data"]{
                    guard let value=n.attrs[key]else{continue}
                    let kind:PublicationEdgeKind
                    if noteref{kind = .noteReference}
                    else if owner != nil && n.name=="a"{kind = .backlink}
                    else if n.name=="img" || n.name=="image"{kind = .image}
                    else if n.name=="link" && (n.attrs["rel"] ?? "").lowercased()=="stylesheet"{kind = .stylesheet}
                    else if n.name=="a" || n.name=="content"{kind = .hyperlink}
                    else{kind = .media}
                    try add(path,anchor,owner,value,kind)
                }
                if let style=n.attrs["style"]{try css(style,path,anchor)}
                if n.name=="style"{try css(n.text,path,anchor)}
                for child in n.children.reversed(){stack.append((child,anchor,owner))}
            }
            anchors[path]=seen
        }
        var noteRefs=[(Location,Location?)](),backlinks=[Location:Set<Location>]()
        for link in links{
            try Task.checkCancellation()
            let href=link.href.trimmingCharacters(in:.whitespacesAndNewlines)
            if href.isEmpty || href.lowercased().hasPrefix("data:"){continue}
            if href.contains(":") || href.hasPrefix("//"){
                limited=true;try issue(.unsupportedReference,.warning,link.path,link.anchor,nil,nil,"外部或非本地引用未访问","检查电子书离线可用性。");continue
            }
            if link.kind == .cssResource && href.hasPrefix("#"){try coverage(link.path,"CSS 文档上下文片段未解析");continue}
            let parts=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false),name=String(parts.first ?? "")
            let target:String
            do{target=name.isEmpty ? link.path:try BookEngine.path(name,relativeTo:link.path)}
            catch{try issue(.invalidReference,.error,link.path,link.anchor,nil,nil,"无法解析本地引用","检查路径、编码与相对目录。");continue}
            let fragment=parts.count==2 && !parts[1].isEmpty ? String(parts[1]).removingPercentEncoding ?? String(parts[1]):nil
            edges.append(PublicationEdge(sourcePath:link.path,sourceAnchor:link.anchor,targetPath:target,targetFragment:fragment,kind:link.kind))
            guard size(target) != nil else{try issue(.missingResource,.error,link.path,link.anchor,target,fragment,"引用目标文件不存在","恢复目标文件，或编辑对应引用。");continue}
            if let fragment,let ids=anchors[target],!ids.contains(fragment){try issue(.missingAnchor,.error,link.path,link.anchor,target,fragment,"目标锚点不存在","检查 ID 和链接片段。");continue}
            if let fragment,link.kind == .noteReference{
                let location=Location(path:target,id:fragment)
                if notes.contains(location){noteRefs.append((location,link.anchor.map{Location(path:link.path,id:$0)}))}
                else{try issue(.unverifiedNote,.suggestion,link.path,link.anchor,target,fragment,"脚注目标未识别为语义脚注","检查 epub:type 或 role；不自动改写。")}
            }
            if let owner=link.noteOwner,let fragment,link.kind == .backlink{
                backlinks[Location(path:link.path,id:owner),default:[]].insert(Location(path:target,id:fragment))
            }
        }
        for (note,source) in noteRefs{
            if let source,backlinks[note]?.contains(source) != true{try issue(.noteWithoutBacklink,.suggestion,note.path,note.id,source.path,source.id,"未发现返回原引用的显式链接","可增加脚注返回链接；阅读器也可能提供内建返回。")}
        }
        var hashes=[String:(Int,[String])]()
        for item in outline.resources where item.mediaType.hasPrefix("image/") || item.mediaType.hasPrefix("font/") || ["application/vnd.ms-opentype","application/font-woff"].contains(item.mediaType){
            try Task.checkCancellation()
            guard let data=try read(item.id)else{continue}
            let hash=ContentDigest.sha256(data)
            if var group=hashes[hash]{group.1.append(item.id);hashes[hash]=group}else{hashes[hash]=(data.count,[item.id])}
        }
        let duplicates=hashes.filter{$0.value.1.count>1}.map{DuplicateResourceGroup(id:$0.key,paths:$0.value.1.sorted(),bytesPerResource:$0.value.0)}.sorted{$0.paths[0]<$1.paths[0]}
        for group in duplicates{try issue(.duplicateAsset,.suggestion,group.paths[0],nil,nil,nil,"发现 \(group.paths.count) 个字节完全相同的资源","仅为重复候选；合并前须验证并迁移所有依赖，不自动删除。")}
        if !outline.limitations.isEmpty{for value in outline.limitations{try coverage("OPF",value)}}
        let sorted=diagnostic.values.sorted{a,b in
            let rank:[DiagnosticSeverity:Int]=[.error:0,.warning:1,.suggestion:2]
            if a.severity != b.severity{return rank[a.severity]!<rank[b.severity]!}
            return a.id<b.id
        }
        return Self(outline:outline,edges:edges,diagnostics:sorted,duplicates:duplicates,anchorCount:anchorCount,coverageLimited:limited)
    }
}
