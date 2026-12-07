import Foundation

/// Conservative reflowable EPUB3 chapter restructuring. All changes are staged in memory.
/// Same-directory documents preserve relative asset URLs; unsupported link mechanisms fail closed.
public enum EPUBStructure {
    struct Item { let id:String, path:String, media:String, node:XMLNode }
    struct Layout {
        let opf:String, package:XMLNode, items:[Item], spine:[Item], nav:Item
        init(_ book:Book,requireRewriteSafety:Bool=true) throws {
            guard book.format == .epub,book.resources["META-INF/signatures.xml"]==nil,
                  let container=book.resources["META-INF/container.xml"] else {throw BookError.unsupported("unsigned EPUB3 required")}
            let roots=try XMLReader.parse(container).all("rootfile")
            guard roots.count==1,let opf=roots[0].attrs["full-path"],let data=book.resources[opf] else {throw BookError.unsupported("rendition")}
            self.opf=opf;let p=try XMLReader.parse(data);package=p
            guard p.attrs["xmlns"]=="http://www.idpf.org/2007/opf",p.attrs["version"]?.hasPrefix("3.")==true,
                  p.all("guide").isEmpty,p.all("collection").isEmpty,p.all("link").isEmpty,
                  !p.all("meta").contains(where:{$0.attrs["property"]=="rendition:layout" && $0.text.contains("pre-paginated")}),
                  let m=p.children.first(where:{$0.name=="manifest"}),let s=p.children.first(where:{$0.name=="spine"}),s.attrs["toc"]==nil else {throw BookError.unsupported("simple reflowable EPUB3 package required")}
            var list=[Item](),ids=Set<String>(),paths=Set<String>()
            for n in m.children where n.name=="item" {
                guard let id=n.attrs["id"],let href=n.attrs["href"],let media=n.attrs["media-type"],ids.insert(id).inserted,n.attrs["media-overlay"]==nil,n.attrs["fallback"]==nil else {throw BookError.unsupported("manifest reference")}
                let path=try BookEngine.path(href,relativeTo:opf);guard paths.insert(path).inserted else {throw BookError.unsupported("shared manifest path")}
                list.append(Item(id:id,path:path,media:media,node:n))
            }
            items=list;let navs=list.filter{($0.node.attrs["properties"] ?? "").split(separator:" ").contains("nav")}
            guard navs.count==1,navs[0].media=="application/xhtml+xml" else {throw BookError.unsupported("EPUB3 navigation required")};nav=navs[0]
            let refs=s.children.filter{$0.name=="itemref"};spine=try refs.map{r in
                guard r.attrs.count==1,let id=r.attrs["idref"],let item=list.first(where:{$0.id==id}),item.media=="application/xhtml+xml",item.id != navs[0].id else {throw BookError.unsupported("simple linear spine required")};return item
            }
            if requireRewriteSafety {
            try EPUBStructure.inspect(p)
            for i in list {
                guard let bytes=book.resources[i.path] else {throw BookError.invalid("missing resource")}
                if i.media=="text/css" {guard let css=String(data:bytes,encoding:.utf8),!css.contains("\\"),!css.lowercased().contains("url") else {throw BookError.unsupported("CSS references require manual review")}}
                else if ["application/xhtml+xml","image/svg+xml"].contains(i.media) {try EPUBStructure.inspect(XMLReader.parse(bytes))}
                else if !["image/png","image/jpeg","image/gif","image/webp","font/ttf","font/otf","font/woff2","application/vnd.ms-opentype"].contains(i.media) {throw BookError.unsupported("unhandled resource type: \(i.media)")}
            }
            }
            guard try ProfessionalEditor.validate(book).errors.isEmpty else {throw BookError.invalid("repair existing broken links first")}
        }
    }
    static func inspect(_ root:XMLNode) throws {
        var stack=[root]
        while let n=stack.popLast() {
            guard !["script","style","base","iframe","object","embed","form","math","svg"].contains(n.name),n.attrs.keys.allSatisfy({k in !["xml:base","srcset","style","aria-labelledby","aria-describedby","aria-controls","aria-owns","aria-activedescendant","aria-flowto","aria-details","aria-errormessage","for","headers","usemap","idref","refines","poster","data","background","action","formaction","cite","longdesc","ping","srcdoc","manifest"].contains(k) && !k.lowercased().hasPrefix("on") && !(k.contains(":") && !["xml:lang","xml:id","epub:type","xlink:href"].contains(k) && !k.hasPrefix("xmlns:"))}) else {
                // OPF itemref has an idref by design; permit only that attribute on that element.
                if n.name=="itemref",n.attrs.count==1,n.attrs["idref"] != nil {continue}
                throw BookError.unsupported("complex reference or inline style: \(n.name)")
            }
            stack.append(contentsOf:n.children)
        }
    }
    struct Document {
        let prefix:String, body:String, suffix:String, blocks:[Int], ids:Set<String>, normalizedPrefix:String
        init(_ data:Data) throws {
            let root=try XMLReader.parse(data),patch=try XMLPatch(data),ns=patch.text as NSString
            guard root.name=="html",root.attrs["xmlns"]=="http://www.w3.org/1999/xhtml",let body=root.children.first(where:{$0.name=="body"}),body.attrs.isEmpty,
                  body.parts.allSatisfy({if case .text(let t)=$0 {return t.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty};return true}) else {throw BookError.unsupported("plain body container required")}
            let a=try patch.unique("body",parent:["html"],closing:false),b=try patch.unique("body",parent:["html"],closing:true)
            let start=NSMaxRange(a.range);prefix=ns.substring(to:start);suffix=ns.substring(from:b.range.location);self.body=ns.substring(with:NSRange(location:start,length:b.range.location-start))
            blocks=patch.tags.filter{!$0.closing && $0.parents==["html","body"]}.map{$0.range.location-start}
            let t=try patch.unique("title",parent:["html","head"],closing:false),u=try patch.unique("title",parent:["html","head"],closing:true)
            let prefixString=NSMutableString(string:prefix);prefixString.replaceCharacters(in:NSRange(location:NSMaxRange(t.range),length:u.range.location-NSMaxRange(t.range)),with:"");normalizedPrefix=prefixString as String
            ids=EPUBStructure.identifiers(root)
            guard blocks.count==body.children.count else {throw BookError.invalid("body blocks")}
        }
        func data(_ body:String)->Data {Data((prefix+body+suffix).utf8)}
    }
    static func identifiers(_ root:XMLNode)->Set<String> {var ids=Set<String>(),stack=[root];while let n=stack.popLast(){if let id=n.attrs["id"] ?? n.attrs["xml:id"] {ids.insert(id)};stack.append(contentsOf:n.children)};return ids}
    static func uri(_ path:String,_ fragment:String?,from:String)throws->String {
        let base=path==from && fragment != nil ? "" : try DesignEngine.relative(path,from:from)
        guard let fragment else{return base};return base+"#"+fragment
    }
    static func target(_ href:String,from:String)throws->(String,String?)? {
        if href.contains(":") || href.hasPrefix("//") {return nil}
        let p=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false),name=String(p[0]);return (name.isEmpty ? from : try BookEngine.path(name,relativeTo:from),p.count==2 ? String(p[1]):nil)
    }
    // Locate attributes only inside real XML start tags. The XML parser decodes entities before mapping.
    static func rewrite(_ data:Data,from:String,to:String,map:(String,String?)->(String,String?))throws->Data {
        let patch=try XMLPatch(data),ns=patch.text as NSString
        let regex=try NSRegularExpression(pattern:#"\s+([A-Za-z_][A-Za-z0-9_.:-]*)\s*=\s*("[^"]*"|'[^']*')"#);var edits=[(NSRange,String)]()
        for tag in patch.tags where !tag.closing {
            let token=ns.substring(with:tag.range),ts=token as NSString
            for m in regex.matches(in:token,range:NSRange(location:0,length:ts.length)) where ["href","src","xlink:href"].contains(ts.substring(with:m.range(at:1))) {
                let r=m.range(at:2),raw=ts.substring(with:r),value=try XMLReader.parse(Data(("<x a="+raw+"/>").utf8)).attrs["a"] ?? ""
                guard let (p,f)=try target(value,from:from) else {continue};let (next,frag)=map(p,f)
                if next != p || frag != f || (from != to && p==from && (value.hasPrefix("#") || value.isEmpty)) {
                    let encoded=try BookEngine.escape(uri(next,frag,from:to));edits.append((NSRange(location:tag.range.location+r.location,length:r.length),"\""+encoded+"\""))
                }
            }
        };return try patch.applying(edits)
    }
    static func element(_ patch:XMLPatch,name:String,parent:[String],index:Int)throws->NSRange {
        let opens=patch.tags.filter{$0.name==name && $0.parents==parent && !$0.closing};guard opens.indices.contains(index) else {throw BookError.invalid("XML element index")};let a=opens[index]
        if a.empty {return a.range};guard let b=patch.tags.first(where:{$0.closing && $0.name==name && $0.parents==parent && $0.range.location>=NSMaxRange(a.range)}) else {throw BookError.invalid("XML closing element")};return NSRange(location:a.range.location,length:NSMaxRange(b.range)-a.range.location)
    }
    public static func blockCount(_ book:Book,chapter:Int)throws->Int {let l=try Layout(book);guard l.spine.indices.contains(chapter) else {throw BookError.invalid("chapter index")};return try Document(book.resources[l.spine[chapter].path]!).blocks.count}
    static func timestamp(_ l:Layout,patch:XMLPatch)throws->(NSRange,String) {
        let modified=l.package.children.first(where:{$0.name=="metadata"})?.children.filter{$0.name=="meta"} ?? []
        let indices=modified.indices.filter{modified[$0].attrs["property"]=="dcterms:modified"},stamp=ISO8601DateFormatter().string(from:Date()),value="<meta property=\"dcterms:modified\">\(stamp)</meta>"
        if indices.isEmpty {let end=try patch.unique("metadata",parent:["package"],closing:true);return (NSRange(location:end.range.location,length:0),value)}
        guard indices.count==1,modified[indices[0]].attrs.count==1 else {throw BookError.unsupported("modified metadata")};return (try element(patch,name:"meta",parent:["package","metadata"],index:indices[0]),value)
    }
    static func swap(_ book:Book,index:Int,other:Int)throws->Book {
        let l=try Layout(book,requireRewriteSafety:false);guard l.spine.indices.contains(index),l.spine.indices.contains(other),abs(index-other)==1 else {throw BookError.invalid("adjacent chapter required")}
        let i=min(index,other),j=max(index,other),a=l.spine[i],b=l.spine[j];var files=book.resources
        let nav=try XMLPatch(files[l.nav.path]!),root=try XMLReader.parse(files[l.nav.path]!)
        guard root.all("nav").count==1,root.all("nav")[0].attrs["epub:type"]=="toc" else {throw BookError.unsupported("single TOC required")}
        let links=nav.tags.filter{$0.name=="a" && !$0.closing},nodes=root.all("a"),ns=nav.text as NSString;guard links.count==nodes.count else {throw BookError.invalid("TOC mapping")}
        func itemRange(_ path:String)throws->NSRange {
            let matches=try nodes.indices.filter{k in guard let href=nodes[k].attrs["href"],let t=try target(href,from:l.nav.path) else{return false};return t.0==path}
            guard matches.count==1,let href=nodes[matches[0]].attrs["href"],let t=try target(href,from:l.nav.path),t.1==nil else {throw BookError.unsupported("unique file-level TOC link required")}
            let link=links[matches[0]],parent=Array(link.parents.dropLast());guard link.parents.last=="li",link.parents.contains("nav"),let open=nav.tags.last(where:{$0.name=="li" && !$0.closing && $0.parents==parent && $0.range.location<link.range.location}),let close=nav.tags.first(where:{$0.name=="li" && $0.closing && $0.parents==parent && $0.range.location>link.range.location}) else {throw BookError.unsupported("TOC list item")}
            let r=NSRange(location:open.range.location,length:NSMaxRange(close.range)-open.range.location)
            guard links.filter({NSLocationInRange($0.range.location,r)}).count==1,!nav.tags.contains(where:{$0.name=="ol" && NSLocationInRange($0.range.location,r)}) else {throw BookError.unsupported("TOC item contains child entries")};return r
        }
        let ra=try itemRange(a.path),rb=try itemRange(b.path)
        guard NSMaxRange(ra)<=rb.location,ns.substring(with:NSRange(location:NSMaxRange(ra),length:rb.location-NSMaxRange(ra))).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw BookError.unsupported("adjacent TOC siblings required")}
        files[l.nav.path]=try nav.applying([(ra,ns.substring(with:rb)),(rb,ns.substring(with:ra))])
        let opf=try XMLPatch(files[l.opf]!),ps=opf.text as NSString,sa=try element(opf,name:"itemref",parent:["package","spine"],index:i),sb=try element(opf,name:"itemref",parent:["package","spine"],index:j)
        files[l.opf]=try opf.applying([(sa,ps.substring(with:sb)),(sb,ps.substring(with:sa)),try timestamp(l,patch:opf)])
        let output=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),result=try BookEngine.parse(output,format:.epub)
        var paths=book.documentPaths;paths.swapAt(i,j);guard result.documentPaths==paths,try ProfessionalEditor.validate(result).errors.isEmpty else {throw BookError.invalid("chapter move validation")};return result
    }
    static func transform(_ book:Book,index:Int,split:Int?,title:String?)throws->Book {
        let l=try Layout(book);guard l.spine.indices.contains(index) else {throw BookError.invalid("chapter index")};let a=l.spine[index],doc=try Document(book.resources[a.path]!);var files=book.resources
        guard a.node.attrs.count==3 else {throw BookError.unsupported("chapter manifest properties")}
        let opf=try XMLPatch(files[l.opf]!),manifestEnd=try opf.unique("manifest",parent:["package"],closing:true),spineRange=try element(opf,name:"itemref",parent:["package","spine"],index:index)
        var expected=book.chapters.count,edits=[(NSRange,String)]()
        if let split,let title {
            try ProfessionalEditor.validTitle(title);guard split>0,split<doc.blocks.count else {throw BookError.invalid("split block")}
            // Deterministic path allocation makes persisted edit history replayable.
            var n=1,newID="",newPath="";repeat {newID="bc-split-\(n)";newPath=(a.path as NSString).deletingLastPathComponent;newPath=(newPath.isEmpty ? "" : newPath+"/")+newID+".xhtml";n+=1} while files[newPath] != nil || l.items.contains(where:{$0.id==newID})
            let body=doc.body as NSString,first=doc.data(body.substring(to:doc.blocks[split])),second=doc.data(body.substring(from:doc.blocks[split]));let moved=identifiers(try XMLReader.parse(second)),remaining=identifiers(try XMLReader.parse(first))
            guard moved.isDisjoint(with:remaining) else {throw BookError.unsupported("duplicated head/body anchors")}
            func map(_ p:String,_ f:String?)->(String,String?) {if p==a.path,let f,moved.contains(f.removingPercentEncoding ?? f){return(newPath,f)};return(p,f)}
            for item in l.items where item.media=="application/xhtml+xml" {files[item.path]=try rewrite(item.path==a.path ? first : files[item.path]!,from:item.path,to:item.path,map:map)}
            let rewritten=try rewrite(second,from:a.path,to:newPath,map:map),p=try XMLPatch(rewritten),start=try p.unique("title",parent:["html","head"],closing:false),end=try p.unique("title",parent:["html","head"],closing:true)
            files[newPath]=try p.applying([(NSRange(location:NSMaxRange(start.range),length:end.range.location-NSMaxRange(start.range)),try BookEngine.escape(title))])
            // Insert a new entry at the same nested TOC level, after the matching chapter list item.
            let nav=try XMLPatch(files[l.nav.path]!),navRoot=try XMLReader.parse(files[l.nav.path]!)
            guard navRoot.all("nav").count==1,navRoot.all("nav")[0].attrs["epub:type"]=="toc" else {throw BookError.unsupported("single TOC required")}
            let links=nav.tags.filter{$0.name=="a" && !$0.closing},nodes=navRoot.all("a");guard links.count==nodes.count else {throw BookError.invalid("TOC mapping")}
            let matches=try nodes.indices.filter{i in guard let href=nodes[i].attrs["href"],let t=try target(href,from:l.nav.path) else{return false};return t.0==a.path && t.1==nil}
            guard matches.count==1 else {throw BookError.unsupported("one chapter TOC entry required")};let link=links[matches[0]],parents=link.parents;guard parents.last=="li",parents.contains("nav"),let close=nav.tags.first(where:{$0.name=="li" && $0.closing && $0.parents==Array(parents.dropLast()) && $0.range.location>link.range.location}) else {throw BookError.unsupported("TOC list structure")}
            let newLink="<li><a href=\"\(try BookEngine.escape(uri(newPath,nil,from:l.nav.path)))\">\(try BookEngine.escape(title))</a></li>"
            files[l.nav.path]=try nav.applying([(NSRange(location:NSMaxRange(close.range),length:0),newLink)])
            edits=[(NSRange(location:manifestEnd.range.location,length:0),"<item id=\"\(newID)\" href=\"\(try BookEngine.escape(DesignEngine.relative(newPath,from:l.opf)))\" media-type=\"application/xhtml+xml\"/>"),(NSRange(location:NSMaxRange(spineRange),length:0),"<itemref idref=\"\(newID)\"/>")];expected+=1
        } else {
            guard index+1<l.spine.count else {throw BookError.invalid("no following chapter")};let b=l.spine[index+1],other=try Document(files[b.path]!)
            guard b.node.attrs.count==3,(a.path as NSString).deletingLastPathComponent==(b.path as NSString).deletingLastPathComponent,doc.normalizedPrefix==other.normalizedPrefix,doc.suffix==other.suffix,doc.ids.isDisjoint(with:other.ids) else {throw BookError.unsupported("merge requires matching headers, directory and distinct anchors")}
            var n=1,marker="bc-merged-1";while doc.ids.contains(marker) || other.ids.contains(marker){n+=1;marker="bc-merged-\(n)"}
            func map(_ p:String,_ f:String?)->(String,String?) {p==b.path ? (a.path,(f?.isEmpty==false ? f:marker)):(p,f)}
            for item in l.items where item.media=="application/xhtml+xml" && item.path != b.path {files[item.path]=try rewrite(files[item.path]!,from:item.path,to:item.path,map:map)}
            let left=try Document(files[a.path]!),right=try Document(rewrite(files[b.path]!,from:b.path,to:a.path,map:map));files[a.path]=left.data(left.body+"<div id=\"\(marker)\"></div>"+right.body);files[b.path]=nil
            let manifestIndex=l.items.firstIndex(where:{$0.id==b.id})!;edits=[(try element(opf,name:"item",parent:["package","manifest"],index:manifestIndex),""),(try element(opf,name:"itemref",parent:["package","spine"],index:index+1),"")];expected-=1
        }
        edits.append(try timestamp(l,patch:opf))
        files[l.opf]=try opf.applying(edits)
        let data=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        let result=try BookEngine.parse(data,format:.epub);guard result.chapters.count==expected,try ProfessionalEditor.validate(result).errors.isEmpty else {throw BookError.invalid("chapter restructuring validation")};return result
    }
}

extension EPUBStructure {
    /// Manage images only in a verified simple package; reject unsupported reference mechanisms.
    static func editImage(_ book:Book,operation:EditorOperation)throws->Book {
        let layout=try Layout(book)
        let known=Set(layout.items.map(\.path)+[layout.opf,"mimetype","META-INF/container.xml"])
        guard Set(book.resources.keys).isSubset(of:known) else {throw BookError.unsupported("unlisted resources require manual review")}
        var files=book.resources
        let patch=try XMLPatch(files[layout.opf]!)
        var edits=[try timestamp(layout,patch:patch)]
        func safeName(_ name:String)throws {
            guard name.utf8.count<=128,name.range(of:#"^[A-Za-z0-9][A-Za-z0-9_.-]*\.(png|jpg|jpeg)$"#,options:.regularExpression) != nil else {throw BookError.invalid("use a simple PNG/JPEG filename")}
        }
        func media(_ name:String)->String {name.hasSuffix(".png") ? "image/png":"image/jpeg"}
        func path(_ name:String,near:String)->String {let dir=(near as NSString).deletingLastPathComponent;return dir.isEmpty ? name:dir+"/"+name}
        func unique(_ path:String)throws {guard !files.keys.contains(where:{$0.lowercased()==path.lowercased()}) else {throw BookError.conflict}}
        func item(_ path:String)throws->(Int,Item) {
            guard let i=layout.items.firstIndex(where:{$0.path==path}),["image/png","image/jpeg"].contains(layout.items[i].media) else {throw BookError.invalid("manifest image")};return(i,layout.items[i])
        }
        switch operation {
        case let .addImage(chapter,name,data,alt):
            try safeName(name);guard layout.spine.indices.contains(chapter),alt.utf8.count<=1024,data.count<=16*1024*1024 else {throw BookError.limit("image insertion")}
            let kind=media(name)
            guard (kind=="image/png" && data.count>=24 && data.starts(with:[137,80,78,71,13,10,26,10]) && Data(data.dropFirst(12).prefix(4))==Data("IHDR".utf8)) || (kind=="image/jpeg" && data.count>=4 && data.starts(with:[255,216,255]) && data.suffix(2)==Data([255,217])) else {throw BookError.invalid("image signature")}
            let chapterPath=layout.spine[chapter].path,destination=path(name,near:chapterPath);try unique(destination)
            var n=1;while layout.items.contains(where:{$0.id=="bc-image-\(n)"}){n+=1}
            let end=try patch.unique("manifest",parent:["package"],closing:true)
            edits.append((NSRange(location:end.range.location,length:0),"<item id=\"bc-image-\(n)\" href=\"\(try BookEngine.escape(uri(destination,nil,from:layout.opf)))\" media-type=\"\(kind)\"/>"))
            let doc=try XMLPatch(files[chapterPath]!),body=try doc.unique("body",parent:["html"],closing:true)
            files[chapterPath]=try doc.applying([(NSRange(location:body.range.location,length:0),"<p><img src=\"\(try BookEngine.escape(uri(destination,nil,from:chapterPath)))\" alt=\"\(try BookEngine.escape(alt))\"/></p>")]);files[destination]=data
        case let .renameImage(old,name):
            try safeName(name);let (i,image)=try item(old);guard image.media==media(name),image.node.attrs.count==3 else {throw BookError.unsupported("image properties or type")}
            let destination=path(name,near:old);try unique(destination)
            let range=try element(patch,name:"item",parent:["package","manifest"],index:i)
            edits.append((range,"<item id=\"\(try BookEngine.escape(image.id))\" href=\"\(try BookEngine.escape(uri(destination,nil,from:layout.opf)))\" media-type=\"\(image.media)\"/>"))
            for doc in layout.items where doc.media=="application/xhtml+xml" {files[doc.path]=try rewrite(files[doc.path]!,from:doc.path,to:doc.path){p,f in (p==old ? destination:p,f)}}
            files[destination]=files.removeValue(forKey:old)
        case let .deleteImage(old):
            let (i,image)=try item(old);guard image.node.attrs.count==3 else {throw BookError.unsupported("protected image properties")}
            // Fail closed for any package metadata references, including EPUB2 cover IDs.
            var nodes=[layout.package];while let node=nodes.popLast(){if node !== image.node, node.attrs.values.contains(where:{$0==image.id || $0=="#"+image.id}) {throw BookError.invalid("image referenced by package")};nodes.append(contentsOf:node.children)}
            for doc in layout.items where doc.media=="application/xhtml+xml" {
                var referenced=false;_ = try rewrite(files[doc.path]!,from:doc.path,to:doc.path){p,f in if p==old{referenced=true};return(p,f)}
                guard !referenced else {throw BookError.invalid("image is referenced")}
            }
            edits.append((try element(patch,name:"item",parent:["package","manifest"],index:i),""));files.removeValue(forKey:old)
        default:throw BookError.unsupported("image operation")
        }
        files[layout.opf]=try patch.applying(edits)
        let result=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub)
        guard result.documentPaths==book.documentPaths,result.navigation==book.navigation,try ProfessionalEditor.validate(result).errors.isEmpty else {throw BookError.invalid("image edit validation")};return result
    }
}

extension EPUBStructure {
    /// Append a plain-text chapter without moving or rewriting existing content or resource links.
    static func appendChapter(_ book:Book,title:String,text:String)throws->Book {
        try ProfessionalEditor.validTitle(title)
        guard text.utf8.count<=500_000,!text.contains("\0"),book.format == .epub,book.resources["META-INF/signatures.xml"]==nil,let container=book.resources["META-INF/container.xml"] else{throw BookError.unsupported("chapter append")}
        let roots=try XMLReader.parse(container).all("rootfile")
        guard roots.count==1,let opf=roots.first?.attrs["full-path"],let raw=book.resources[opf] else{throw BookError.unsupported("rendition")}
        let package=try XMLReader.parse(raw,file:opf)
        guard package.attrs["xmlns"]=="http://www.idpf.org/2007/opf",package.attrs["version"]?.hasPrefix("3.")==true,
              let manifest=package.children.first(where:{$0.name=="manifest"}),let spine=package.children.first(where:{$0.name=="spine"}),spine.attrs["toc"]==nil,
              !package.all("meta").contains(where:{$0.attrs["property"]=="rendition:layout" && $0.text.contains("pre-paginated")}),!spine.all("itemref").contains(where:{($0.attrs["properties"] ?? "").contains("layout-pre-paginated")}) else{throw BookError.unsupported("append requires reflowable EPUB3 without legacy parallel TOC")}
        let items=manifest.children.filter{$0.name=="item"},navItems=items.filter{($0.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("nav")}
        guard navItems.count==1,let href=navItems.first?.attrs["href"] else{throw BookError.unsupported("unique navigation required")}
        let navPath=try BookEngine.path(href,relativeTo:opf)
        guard let navData=book.resources[navPath] else{throw BookError.invalid("navigation")}
        let root=try XMLReader.parse(navData,file:navPath),nav=try XMLPatch(navData)
        let toc=root.all("nav").filter{$0.attrs["epub:type"]=="toc"}
        guard toc.count==1,root.all("nav").count==1,toc[0].children.filter({$0.name=="ol"}).count==1 else{throw BookError.unsupported("single TOC required")}
        let end=try nav.unique("ol",parent:["html","body","nav"],closing:true)
        var files=book.resources
        let dir=(opf as NSString).deletingLastPathComponent
        var n=1,id="bc-chapter-1",path=""
        repeat{id="bc-chapter-\(n)";path=(dir.isEmpty ? "":dir+"/")+id+".xhtml";n+=1}while files[path] != nil || items.contains(where:{$0.attrs["id"]==id})
        let safe=try BookEngine.escape(title),body=try text.components(separatedBy:"\n").map{"<p>\(try BookEngine.escape($0))</p>"}.joined()
        files[path]=Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(safe)</title></head><body><h1>\(safe)</h1>\(body)</body></html>".utf8)
        files[navPath]=try nav.applying([(NSRange(location:end.range.location,length:0),"<li><a href=\"\(try BookEngine.escape(uri(path,nil,from:navPath)))\">\(safe)</a></li>")])
        let patch=try XMLPatch(raw),m=try patch.unique("manifest",parent:["package"],closing:true),s=try patch.unique("spine",parent:["package"],closing:true)
        var edits=[(NSRange(location:m.range.location,length:0),"<item id=\"\(id)\" href=\"\(try BookEngine.escape(uri(path,nil,from:opf)))\" media-type=\"application/xhtml+xml\"/>"),(NSRange(location:s.range.location,length:0),"<itemref idref=\"\(id)\"/>")]
        let meta=package.children.first(where:{$0.name=="metadata"})?.children.filter{$0.name=="meta"} ?? [],indices=meta.indices.filter{meta[$0].attrs["property"]=="dcterms:modified"}
        let stamp="<meta property=\"dcterms:modified\">\(ISO8601DateFormatter().string(from:Date()))</meta>"
        if indices.isEmpty{let end=try patch.unique("metadata",parent:["package"],closing:true);edits.append((NSRange(location:end.range.location,length:0),stamp))}
        else{guard indices.count==1,meta[indices[0]].attrs.count==1 else{throw BookError.unsupported("modified metadata")};edits.append((try element(patch,name:"meta",parent:["package","metadata"],index:indices[0]),stamp))}
        files[opf]=try patch.applying(edits)
        let result=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub)
        guard result.documentPaths==book.documentPaths+[path],Array(result.chapters.dropLast())==book.chapters,Array(result.navigation.dropLast())==book.navigation,result.navigation.last?.path==path else{throw BookError.invalid("append validation")}
        return result
    }
}

extension EPUBStructure {
    static func renameChapter(_ book:Book,index:Int,title:String)throws->Book {
        try ProfessionalEditor.validTitle(title)
        let layout=try Layout(book,requireRewriteSafety:false)
        guard layout.spine.indices.contains(index) else{throw BookError.invalid("chapter index")}
        let path=layout.spine[index].path,escaped=try BookEngine.escape(title)
        var files=book.resources
        let doc=try XMLPatch(files[path]!),root=try XMLReader.parse(files[path]!)
        let a=try doc.unique("title",parent:["html","head"],closing:false),b=try doc.unique("title",parent:["html","head"],closing:true)
        var edits=[(NSRange(location:NSMaxRange(a.range),length:b.range.location-NSMaxRange(a.range)),escaped)]
        if let h=root.children.first(where:{$0.name=="body"})?.children.first(where:{$0.name=="h1"}) {
            guard h.children.isEmpty else{throw BookError.unsupported("complex chapter heading")}
            let a=try doc.unique("h1",parent:["html","body"],closing:false),b=try doc.unique("h1",parent:["html","body"],closing:true)
            edits.append((NSRange(location:NSMaxRange(a.range),length:b.range.location-NSMaxRange(a.range)),escaped))
        }else if !root.all("h1").isEmpty{throw BookError.unsupported("nested chapter heading")}
        files[path]=try doc.applying(edits)
        let nav=try XMLPatch(files[layout.nav.path]!),nodes=try XMLReader.parse(files[layout.nav.path]!).all("a"),tags=nav.tags.filter{$0.name=="a" && !$0.closing}
        guard tags.count==nodes.count else{throw BookError.invalid("TOC mapping")}
        let matches=try nodes.indices.filter{i in guard let href=nodes[i].attrs["href"],let t=try target(href,from:layout.nav.path) else{return false};return t.0==path && t.1==nil}
        guard matches.count==1,let i=matches.first,nodes[i].children.isEmpty else{throw BookError.unsupported("unique plain TOC label required")}
        let start=NSMaxRange(tags[i].range)
        guard let end=nav.tags.first(where:{$0.closing && $0.name=="a" && $0.parents==tags[i].parents && $0.range.location>=start}) else{throw BookError.invalid("TOC label")}
        files[layout.nav.path]=try nav.applying([(NSRange(location:start,length:end.range.location-start),escaped)])
        let opf=try XMLPatch(files[layout.opf]!);files[layout.opf]=try opf.applying([try timestamp(layout,patch:opf)])
        let result=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub)
        guard result.documentPaths==book.documentPaths,result.chapters.count==book.chapters.count,result.chapters[index].title==title,try ProfessionalEditor.validate(result).errors.isEmpty else{throw BookError.invalid("chapter rename validation")}
        return result
    }
}
