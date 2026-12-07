import Foundation

public struct PublicationDocument:Sendable,Identifiable{
    public let id:String,path:String,title:String
    public let index:Int,linear:Bool
}
public struct PublicationResource:Sendable,Identifiable{
    public let id:String,mediaType:String,manifestID:String
    public let bytes:Int
}
public struct PublicationNode:Sendable,Identifiable{
    public let id:String,title:String,target:NavigationEntry?
    public let children:[PublicationNode]?
}
/// Read-only relationship index. Original flat navigation and editing restrictions remain intact.
public struct PublicationOutline:Sendable{
    public let documents:[PublicationDocument],resources:[PublicationResource]
    public let toc:[PublicationNode],landmarks:[PublicationNode],pageList:[PublicationNode]
    public let limitations:[String]
    public static func build(_ book:Book)throws->Self{
        try build(book,read:{book.resources[$0]},size:{book.resources[$0]?.count})
    }
    static func build(_ book:Book,read:(String)throws->Data?,size:(String)->Int?)throws->Self{
        guard book.format == .epub,let container=try read("META-INF/container.xml"),
              let opf=try XMLReader.parse(container).all("rootfile").first?.attrs["full-path"],let raw=try read(opf) else{throw BookError.unsupported("EPUB outline")}
        let pkg=try XMLReader.parse(raw,file:opf)
        let manifest=pkg.children.first{$0.name=="manifest"}?.children.filter{$0.name=="item"} ?? []
        let spine=pkg.children.first{$0.name=="spine"}
        var resources=[PublicationResource](),byID=[String:String](),pathIDs=[String:String](),navPath:String?,seen=Set<String>(),limits=Set<String>()
        for item in manifest{
            guard let id=item.attrs["id"],let href=item.attrs["href"],let media=item.attrs["media-type"],let path=try? BookEngine.path(href,relativeTo:opf),let bytes=size(path)else{continue}
            byID[id]=path
            if seen.insert(path).inserted{pathIDs[path]=id;resources.append(PublicationResource(id:path,mediaType:media,manifestID:id,bytes:bytes))}
            if (item.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("nav"){navPath=path}
        }
        let refs=spine?.children.filter{$0.name=="itemref"} ?? []
        var documentIDs=[String:Int]()
        let documents=book.documentPaths.enumerated().map{i,path -> PublicationDocument in
            let count=documentIDs[path,default:0];documentIDs[path]=count+1
            let linear=refs.indices.contains(i) ? refs[i].attrs["linear"] != "no":true
            return PublicationDocument(id:(pathIDs[path] ?? path)+"\u{0}"+String(count),path:path,title:book.chapters.indices.contains(i) ? book.chapters[i].title:path,index:i,linear:linear)
        }
        var identities=[String:Int]()
        func target(_ label:String,_ href:String,_ base:String)->NavigationEntry?{
            let pieces=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
            let path=String(pieces.first ?? "")
            let resolved:String?=path.isEmpty ? base:(try? BookEngine.path(path,relativeTo:base))
            guard let resolved,size(resolved) != nil else{limits.insert("存在不可解析的目录链接");return nil}
            return NavigationEntry(title:label,path:resolved,fragment:pieces.count==2 ? String(pieces[1]):nil)
        }
        func node(_ kind:String,_ label:String,_ target:NavigationEntry?,_ children:[PublicationNode])->PublicationNode{
            let base=kind+"\u{0}"+(target.map{$0.path+"#"+($0.fragment ?? "")} ?? "group:"+label)
            let count=identities[base,default:0];identities[base]=count+1
            return PublicationNode(id:base+"\u{0}"+String(count),title:label,target:target,children:children.isEmpty ? nil:children)
        }
        func htmlList(_ list:XMLNode,_ kind:String,_ path:String)throws->[PublicationNode]{
            var result=[PublicationNode]()
            for li in list.children where li.name=="li"{
                try Task.checkCancellation()
                let labelNode=li.children.first{$0.name=="a" || $0.name=="span"}
                let label=labelNode?.text ?? "未命名目录"
                let link=labelNode?.attrs["href"].flatMap{target(label,$0,path)}
                var children=[PublicationNode]()
                for sub in li.children where sub.name=="ol"{children += try htmlList(sub,kind,path)}
                result.append(node(kind,label,link,children))
            }
            return result
        }
        func ncxList(_ root:XMLNode,_ path:String)throws->[PublicationNode]{
            var result=[PublicationNode]()
            for p in root.children where p.name=="navPoint"{
                try Task.checkCancellation()
                let label=p.children.first{$0.name=="navLabel"}?.text ?? "未命名目录"
                let link=p.children.first{$0.name=="content"}?.attrs["src"].flatMap{target(label,$0,path)}
                result.append(node("toc",label,link,try ncxList(p,path)))
            }
            return result
        }
        var toc=[PublicationNode](),landmarks=[PublicationNode](),pageList=[PublicationNode]()
        if let navPath,let raw=try read(navPath){
            let root=try XMLReader.parse(raw,file:navPath)
            for nav in root.all("nav"){
                let types=(nav.attrs["epub:type"] ?? "").split(whereSeparator:{$0.isWhitespace})
                for list in nav.children where list.name=="ol"{
                    if types.contains("toc"){toc += try htmlList(list,"toc",navPath)}
                    if types.contains("landmarks"){landmarks += try htmlList(list,"landmarks",navPath)}
                    if types.contains("page-list"){pageList += try htmlList(list,"page-list",navPath)}
                }
            }
            if toc.isEmpty,!book.navigation.isEmpty{limits.insert("目录层级无法识别，保留平面目录")}
        }else if let id=spine?.attrs["toc"],let path=byID[id],let raw=try read(path){
            let root=try XMLReader.parse(raw,file:path)
            if let map=root.all("navMap").first{toc=try ncxList(map,path)}
        }
        if toc.isEmpty{toc=book.navigation.map{node("toc",$0.title,$0,[])}}
        return Self(documents:documents,resources:resources.sorted{$0.id<$1.id},toc:toc,landmarks:landmarks,pageList:pageList,limitations:limits.sorted())
    }
}
