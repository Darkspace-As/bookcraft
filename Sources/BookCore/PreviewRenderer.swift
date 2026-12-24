import Foundation

/// Builds a resource-backed, sanitized preview, not a general-purpose EPUB browser.
/// No original scripts, arbitrary CSS, remote links or remote images are executed.
public struct PreviewDestination:Sendable,Equatable {
    public let page:Int
    public let fragment:String?
}
public enum PreviewRenderer {
    typealias ResourceReader=(String,Int)throws->Data?
    /// A bounded, local typesetting proof using the same typography renderer as book preview.
    /// No original markup, links, images or scripts are carried into this quick sample.
    public static func typographySample(title:String,text:String,design:BookDesign)throws->String{
        let heading=String(title.prefix(200))
        let excerpt=String(text.prefix(3000))
        let chapter=Chapter(title:heading,text:heading+"\n"+excerpt)
        let book=Book(title:heading,author:"",chapters:[chapter],format:.txt,source:Data(),resources:[:])
        var sampleDesign=BookDesign()
        sampleDesign.typography=design.typography
        sampleDesign.fontData=design.fontData
        sampleDesign.fontEmbeddingAuthorized=design.fontEmbeddingAuthorized
        return try html(book:book,page:0,design:sampleDesign)
    }
    public static func destination(_ url:URL,book:Book) -> PreviewDestination? {
        destination(url,book:book,read:{path,limit in guard let data=book.resources[path],data.count<=limit else{return nil};return data})
    }
    static func destination(_ url:URL,book:Book,read:ResourceReader)->PreviewDestination?{
        guard url.scheme=="bookcraft-preview",url.host=="page",url.user==nil,url.password==nil,url.port==nil,url.query==nil,let page=Int(url.path.dropFirst()),book.documentPaths.indices.contains(page) else{return nil}
        let fragment=url.fragment?.removingPercentEncoding ?? url.fragment
        if let fragment {
            guard fragment.utf8.count<=256,let data=try? read(book.documentPaths[page],512*1024),let root=try? XMLReader.parse(data),let body=root.all("body").first,hasAnchor(body,fragment) else{return nil}
        }
        return PreviewDestination(page:page,fragment:fragment)
    }
    private static func hasAnchor(_ node:XMLNode,_ id:String)->Bool {
        if ["script","style","iframe","object","embed","form","svg","math","audio","video","base","meta","link"].contains(node.name.lowercased()){return false}
        return (node.attrs["id"] ?? node.attrs["xml:id"])==id || node.children.contains{hasAnchor($0,id)}
    }
    public static func html(book:Book, page:Int, design:BookDesign?, anchor:String?=nil) throws -> String {
        guard book.chapters.indices.contains(page) else {throw BookError.invalid("preview page")}
        return try html(book:book,page:page,design:design,anchor:anchor,chapter:book.chapters[page],read:{path,limit in guard let data=book.resources[path],data.count<=limit else{return nil};return data},validateLinkTargets:true)
    }
    static func html(book:Book,page:Int,design:BookDesign?,anchor:String?,chapter:Chapter,read:ResourceReader,validateLinkTargets:Bool)throws->String{
        var typography=design?.typography ?? Typography()
        var embedded:String?=nil
        if typography.font == .embedded || typography.headingFont == .embedded || (typography.font == nil && design?.fontData != nil) {
            if design?.fontEmbeddingAuthorized==true,let data=design?.fontData,data.count<=4*1024*1024,data.count>=12 {
                let media=data.starts(with:[0,1,0,0]) ? "font/ttf" : data.starts(with:Data("OTTO".utf8)) ? "font/otf" : data.starts(with:Data("wOF2".utf8)) ? "font/woff2" : nil
                if let media {embedded="data:\(media);base64,\(data.base64EncodedString())";if typography.font==nil{typography.font = .embedded}}
            }
            if embedded==nil {if typography.font == .embedded{typography.font = .serif};if typography.headingFont == .embedded{typography.headingFont = .serif}}
        }
        var css=try typography.css(embedded:embedded)
        var content:String,cls="",notice="",bodyStyle=""
        let pages=design?.frontPages ?? []
        if book.documentPaths.indices.contains(page),let data=try read(book.documentPaths[page],512*1024) {
            let path=book.documentPaths[page],root=try XMLReader.parse(data)
            guard let body=root.all("body").first else {throw BookError.invalid("preview body")}
            let componentPage=body.attrs["class"]=="bc-component-page"
            var budget=(componentPage ? 12:4)*1024*1024
            content=try renderParts(body,book:book,path:path,budget:&budget,componentPage:componentPage,read:read,validateLinkTargets:validateLinkTargets)
            if componentPage{bodyStyle=try componentStyle(body.attrs["style"]);css=""}else if (body.attrs["class"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains(where:{$0=="bc-page" || $0=="bc-cover"}){css=try Typography().css(embedded:nil)}
            cls=className(body.attrs["class"])
            notice=componentPage ? "":"<p class=\"bc-preview-notice\">安全预览：仅本地图片、当前文档脚注及生成排版；跨文档链接可导航；原书 CSS 未完全还原。</p>"
        } else {
            let limited=String(chapter.text.prefix(30_000))
            content=try limited.components(separatedBy:"\n").enumerated().map { index,line in
                let tag=index==0 && line.trimmingCharacters(in:.whitespaces)==chapter.title ? "h1":"p"
                return "<\(tag)>\(try BookEngine.escape(line))</\(tag)>"
            }.joined()
            cls=pages.indices.contains(page) ? "bc-page bc-\((pages[page].theme ?? .classic).rawValue)" : ""
            notice="<p class=\"bc-preview-notice\">文字预览，最多 30,000 字符。</p>"
        }
        if let anchor,anchor.utf8.count<=256 {content="<p class=\"bc-preview-notice\"><a href=\"#\(try BookEngine.escape(anchor))\">定位到目标段落 / 脚注</a></p>"+content}
        return "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; font-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\"><style>\(css).bc-preview-notice{font:12px sans-serif;color:#777;text-indent:0;}a{overflow-wrap:anywhere}</style></head><body class=\"\(cls)\"\(bodyStyle)>\(content)\(notice)</body></html>"
    }
    private static func className(_ raw:String?)->String {
        let known=Set(["bc-component-page","bc-page","bc-cover","bc-classic","bc-modern","bc-paper","bc-minimal","bc-rule"] + AnnotationMarkers.noteClasses + AnnotationMarkers.commentClasses)
        return (raw ?? "").split(whereSeparator:{$0.isWhitespace}).map(String.init).filter{known.contains($0)}.joined(separator:" ")
    }
    private static func componentStyle(_ raw:String?)throws->String {
        guard let raw,raw.utf8.count<=2048 else{return ""}
        let allowed:Set<String>=["width","height","margin","padding","box-sizing","font-family","font-size","font-weight","line-height","letter-spacing","white-space","text-indent","text-align","color","background-color","display","border","border-top","border-radius","box-shadow","vertical-align","table-layout","border-collapse"]
        let rules=raw.split(separator:";").compactMap{rule -> String? in
            let p=rule.split(separator:":",maxSplits:1);guard p.count==2 else{return nil}
            let k=p[0].trimmingCharacters(in:.whitespaces),v=p[1].trimmingCharacters(in:.whitespaces)
            guard allowed.contains(k),v.utf8.count<=128,v.range(of:#"\A[A-Za-z0-9#.,% \-]+\z"#,options:.regularExpression) != nil else{return nil}
            return k+":"+v
        }.joined(separator:";")
        return rules.isEmpty ? "":" style=\"\(try BookEngine.escape(rules))\""
    }
    private static func renderParts(_ node:XMLNode,book:Book,path:String,budget:inout Int,componentPage:Bool=false,read:ResourceReader,validateLinkTargets:Bool)throws->String {
        var result=""
        for part in node.parts {
            switch part {case .text(let text):result += try BookEngine.escape(text);case .node(let child):result += try render(child,book:book,path:path,budget:&budget,componentPage:componentPage,read:read,validateLinkTargets:validateLinkTargets)}
        };return result
    }
    static func dimensions(_ data:Data)->(String,Int,Int)? {
        let a=Array(data)
        if a.count>=24,a.starts(with:[137,80,78,71,13,10,26,10]),Array(a[12..<16])==Array("IHDR".utf8) {return ("image/png",a[16..<20].reduce(0){$0*256+Int($1)},a[20..<24].reduce(0){$0*256+Int($1)})}
        guard a.count>=4,a.starts(with:[255,216,255]),a.suffix(2)==[255,217] else{return nil}
        var i=2
        while i+3<a.count {
            guard a[i]==255 else{return nil};while i<a.count && a[i]==255 {i+=1};guard i<a.count else{return nil};let marker=a[i];i+=1
            if marker==0xd9 || marker==0xda {return nil};if marker==0x01 || (0xd0...0xd7).contains(marker){continue}
            guard i+2<=a.count else{return nil};let length=Int(a[i])*256+Int(a[i+1]);guard length>=2,i+length<=a.count else{return nil}
            if [0xc0,0xc1,0xc2,0xc3,0xc5,0xc6,0xc7,0xc9,0xca,0xcb,0xcd,0xce,0xcf].contains(marker),length>=7 {return ("image/jpeg",Int(a[i+5])*256+Int(a[i+6]),Int(a[i+3])*256+Int(a[i+4]))};i+=length
        };return nil
    }
    private static func render(_ node:XMLNode,book:Book,path:String,budget:inout Int,componentPage:Bool=false,read:ResourceReader,validateLinkTargets:Bool)throws->String {
        let safe=Set(["p","div","section","aside","h1","h2","h3","h4","h5","h6","span","strong","b","em","i","u","s","small","sup","sub","blockquote","pre","code","ol","ul","li","table","thead","tbody","tr","th","td","ruby","rt","rp","br","hr","a","img","figure","figcaption"])
        let tag=node.name.lowercased()
        if ["script","style","iframe","object","embed","form","svg","math","audio","video","base","meta","link"].contains(tag){return ""}
        guard safe.contains(tag) else {return try renderParts(node,book:book,path:path,budget:&budget,componentPage:componentPage,read:read,validateLinkTargets:validateLinkTargets)}
        var attrs=componentPage ? try componentStyle(node.attrs["style"]):""
        if let id=node.attrs["id"] ?? node.attrs["xml:id"],id.utf8.count<=256 {attrs += " id=\"\(try BookEngine.escape(id))\""}
        var classes=className(node.attrs["class"]).split(separator:" ").map(String.init)
        if let kind=AnnotationMarkers.kind(node.attrs) {
            let marker=AnnotationMarkers.previewClass(kind)
            if !classes.contains(marker){classes.append(marker)}
        }
        let cls=classes.joined(separator:" ");if !cls.isEmpty {attrs += " class=\"\(cls)\""}
        if let role=node.attrs["role"], ["doc-noteref","doc-footnote","doc-endnote"].contains(role) {attrs += " role=\"\(role)\""}
        if tag=="a",let href=node.attrs["href"],href.utf8.count<=512 {
            if href.hasPrefix("#") {attrs += " href=\"\(try BookEngine.escape(href))\""}
            else {
                let parts=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false)
                if let file=parts.first,let target=try? BookEngine.path(String(file),relativeTo:path),let page=book.documentPaths.firstIndex(of:target) {
                    var url=URLComponents();url.scheme="bookcraft-preview";url.host="page";url.path="/\(page)"
                    if parts.count==2{url.fragment=String(parts[1]).removingPercentEncoding}
                    if let link=url.url,!validateLinkTargets || PreviewRenderer.destination(link,book:book,read:read) != nil {attrs += " href=\"\(try BookEngine.escape(link.absoluteString))\""}
                }
            }
        }
        if tag=="img" {
            let alt=try BookEngine.escape(node.attrs["alt"] ?? "图片")
            guard let src=node.attrs["src"],let target=try? BookEngine.path(src,relativeTo:path),let image=try read(target,min(budget,(componentPage ? 4:2)*1024*1024)),image.count<=budget else {return "<span>[\(alt)：未预览]</span>"}
            guard let (media,w,h)=dimensions(image),w>0,h>0,w<=8192,h<=8192,w*h<=16_000_000 else {return "<span>[\(alt)：图片格式或尺寸超出预览上限]</span>"}
            budget-=image.count;return "<img\(attrs) src=\"data:\(media);base64,\(image.base64EncodedString())\" alt=\"\(alt)\">"
        }
        if ["br","hr"].contains(tag){return "<\(tag)\(attrs)>"}
        return "<\(tag)\(attrs)>\(try renderParts(node,book:book,path:path,budget:&budget,componentPage:componentPage,read:read,validateLinkTargets:validateLinkTargets))</\(tag)>"
    }
}
