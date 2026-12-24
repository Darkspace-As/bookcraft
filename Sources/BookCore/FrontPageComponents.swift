import Foundation

public enum FrontField:String,Codable,CaseIterable,Sendable {
    case custom,title,author,category,listedDate,wordCount,wordCountWan,serialStatus,tags,characters,synopsis,review,translator,publisher,published,series,readingStatus,rating,source,bookID,chapterCount,ratingCount,reviewCount,approvalRate
    case subtitle,sourceURL,updated,platformID,isbn,asin,language
    public var label:String{switch self{
        case .subtitle:"副标题";case .sourceURL:"来源链接";case .updated:"内容更新"
        case .platformID:"平台 ID";case .isbn:"ISBN";case .asin:"ASIN";case .language:"语言"
        case .custom:"自定义文字";case .title:"书名";case .author:"作者";case .category:"类型";case .listedDate:"上架日期";case .wordCount:"字数";case .wordCountWan:"万字";case .serialStatus:"连载状态";case .tags:"标签";case .characters:"角色";case .synopsis:"简介";case .review:"书评";case .translator:"译者";case .publisher:"出版社";case .published:"出版时间";case .series:"系列";case .readingStatus:"阅读状态";case .rating:"评分";case .source:"来源";case .bookID:"书籍 ID";case .chapterCount:"章节数";case .ratingCount:"评价人数";case .reviewCount:"评价记录数";case .approvalRate:"好评率"}}
}
public struct FrontValue:Codable,Sendable {
    public var field:FrontField = .custom
    public var text="",fallback="",prefix="",suffix=""
    public init(_ field:FrontField = .custom,text:String="",fallback:String="",prefix:String="",suffix:String=""){self.field=field;self.text=text;self.fallback=fallback;self.prefix=prefix;self.suffix=suffix}
    func resolve(_ c:FrontPageContext)throws->String{
        guard [text,fallback,prefix,suffix].allSatisfy({$0.utf8.count<=8192}) else{throw BookError.limit("front text")}
        let value=field == .custom ? text:c.value(field)
        let missing = field == .custom ? value.isEmpty : value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        if field != .custom && missing && fallback.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            return ""
        }
        let result=prefix+(missing ? fallback:value)+suffix
        guard result.utf8.count<=65536 else{throw BookError.limit("front field")}
        return result
    }
}
public struct FrontPageContext:Sendable {
    public var title:String,author:String,details:BookDetails,wordCount:Int,cover:Data?
    public var chapterCount:Int?
    public init(title:String,author:String,details:BookDetails=BookDetails(),wordCount:Int=0,cover:Data?=nil,chapterCount:Int?=nil){self.title=title;self.author=author;self.details=details;self.wordCount=wordCount;self.cover=cover;self.chapterCount=chapterCount}
    public static func from(_ book:Book,details:BookDetails?=nil,cover:Data?=nil)throws->Self{
        let image=try cover ?? ProjectStore.declaredCover(in:book.resources,allowNamedFallback:true)
        return Self(title:book.title,author:book.author,details:details ?? book.details ?? BookDetails(),wordCount:book.wordCount,cover:image,chapterCount:book.recognizedChapterCount)
    }
    public func displayValue(_ field:FrontField)->String{value(field)}
    func value(_ field:FrontField)->String{
        switch field{
        case .subtitle:return details.subtitle ?? ""
        case .sourceURL:return details.sourceURL ?? ""
        case .updated:return details.updated ?? ""
        case .platformID:return details.platformID ?? ""
        case .isbn:return details.isbn ?? ""
        case .asin:return details.asin ?? ""
        case .language:return details.language
        case .custom:return "";case .title:return title;case .author:return author;case .category:return details.category ?? "";case .listedDate:return details.listedDate ?? "";case .wordCount:return String(wordCount);case .wordCountWan:return String(format:"%.1f",locale:Locale(identifier:"en_US_POSIX"),Double(wordCount)/10000);case .serialStatus:return details.serialStatus ?? "";case .tags:return details.tags;case .characters:return details.characters;case .synopsis:return details.synopsis;case .review:return details.review;case .translator:return details.translator;case .publisher:return details.publisher;case .published:return details.published;case .series:return details.series;case .readingStatus:return details.status;case .rating:return details.sourceRating ?? (details.rating==0 ? "":"\(details.rating)/5");case .source:return details.sourceName ?? "";case .bookID:return details.bookID ?? "";case .chapterCount:return chapterCount.map(String.init) ?? "";case .ratingCount:return details.ratingCount ?? "";case .reviewCount:return details.reviewCount ?? "";case .approvalRate:return details.approvalRate ?? ""}
    }
}
public enum FrontBlockKind:String,Codable,CaseIterable,Sendable {
    case text,cover,image,grid,divider,spacer,keyValue,seal
    public var label:String{switch self{case .text:"文字";case .cover:"书籍封面";case .image:"自定义图片";case .grid:"信息网格";case .divider:"分割线";case .spacer:"留白";case .keyValue:"键值信息";case .seal:"文字印章"}}
}
public enum FrontRule:String,Codable,CaseIterable,Sendable{case solid,dashed,dotted,double,wave}
public struct FrontGridItem:Codable,Sendable,Identifiable{
    public var id=UUID(),value=FrontValue(),caption=FrontValue()
    public var size:Double? = nil, captionSize:Double? = nil, color:String? = nil, captionColor:String? = nil
    public var alignment:TextAlignment? = nil, font:BodyFont? = nil, weight:Int? = nil
    public var gap:Double? = nil
    public init(value:FrontValue=FrontValue(),caption:FrontValue=FrontValue()){self.value=value;self.caption=caption}
}
public enum FrontImageFit:String,Codable,CaseIterable,Sendable{case contain,cover,fill}
public struct FrontBlock:Codable,Sendable,Identifiable{
    public var id=UUID()
    public var kind:FrontBlockKind
    public var name:String
    public var enabled=true
    public var value=FrontValue(),secondary=FrontValue()
    public var items:[FrontGridItem]=[]
    public var columns=3
    public var image:Data?
    public var alignment:TextAlignment = .center
    public var font:BodyFont = .sansSerif
    public var size=1.0,secondarySize=0.75
    public var weight=400
    public var color:String?,secondaryColor:String?
    public var top=0.0,bottom=0.6,width=100.0,radius=0.0,height=1.0
    public var rule:FrontRule = .solid
    public var border=false,shadow=false
    // Optional fields preserve decoding of previously saved component templates.
    public var placement:TextAlignment? = nil
    public var left:Double? = nil,right:Double? = nil,padding:Double? = nil
    public var lineHeight:Double? = nil,letterSpacing:Double? = nil
    public var ruleThickness:Double? = nil
    public var fill:String? = nil,fontFamily:String? = nil
    public var imageHeight:Double? = nil
    public var imageFit:FrontImageFit? = nil
    public init(_ kind:FrontBlockKind,name:String?=nil,value:FrontValue=FrontValue()){self.kind=kind;self.name=name ?? kind.label;self.value=value}
    public static func make(_ kind:FrontBlockKind)->Self{
        var b=Self(kind)
        switch kind{
        case .text:b.value=FrontValue(.custom,text:"自定义文字")
        case .cover,.image:b.width=44;b.value=FrontValue(.custom,text:kind.label)
        case .grid:b.items=[FrontGridItem(value:FrontValue(.category,fallback:"未知"),caption:FrontValue(.custom,text:"类型")),FrontGridItem(value:FrontValue(.listedDate,fallback:"未知"),caption:FrontValue(.custom,text:"上架")),FrontGridItem(value:FrontValue(.wordCountWan),caption:FrontValue(.serialStatus,fallback:"状态未知",prefix:"万字 / "))];b.weight=600
        case .divider:b.color="#B5B5B5";b.rule = .dashed
        case .spacer:b.height=2
        case .keyValue:b.value=FrontValue(.author,prefix:"作者：");b.alignment = .right
        case .seal:b.value=FrontValue(.custom,text:"私人典藏");b.color="#A44236"
        };return b
    }
}
extension FrontPage {
    public mutating func enableBlocks(){
        guard blocks==nil else{return}
        // Preserve the old theme's effective colors during migration.
        let colors=FrontPageRenderer.colors(theme ?? .classic)
        if foreground==nil{foreground=colors.0};if background==nil{background=colors.1}
        blocks=(components ?? FrontComponent.allCases).compactMap{kind in
            var b=FrontBlock(.text)
            switch kind{
            case .title:b.name="书名";b.value=FrontValue(.title);b.size=titleSize ?? 1.2;b.weight=700
            case .author:guard showAuthor != false else{return nil};b.name="作者";b.value=FrontValue(.author)
            case .divider:guard divider != false else{return nil};b=FrontBlock.make(.divider);b.width=35;b.rule = .solid
            case .subtitle:b.name="副标题";b.value=FrontValue(.custom,text:subtitle ?? "")
            case .imprint:b.name="收藏文字";b.value=FrontValue(.custom,text:imprint ?? "")
            case .seal:guard let sealText,!sealText.isEmpty else{return nil};b=FrontBlock.make(.seal);b.value=FrontValue(.custom,text:sealText);b.color=sealColor ?? "#A44236"
            };b.alignment=textAlignment ?? .center;b.bottom=componentSpacing ?? 0.6;return b
        }
    }
    public static func qidianPreset()->Self {
        var p=FrontPage();p.theme = .minimal;p.foreground="#252525";p.background="#F5F5F5";p.verticalPadding=2;p.horizontalPadding=12
        var brand=FrontBlock(.text,name:"顶部来源标识",value:FrontValue(.custom,text:"起点读书"));brand.color="#FFFFFF";brand.fill="#ED1736";brand.radius=8;brand.width=24;brand.padding=0.25;brand.weight=700;brand.size=0.85;brand.bottom=3.5
        var cover=FrontBlock.make(.cover);cover.width=46;cover.border=true;cover.padding=0.3;cover.radius=2;cover.bottom=1.1
        var title=FrontBlock(.text,name:"书名",value:FrontValue(.title));title.size=1.45;title.weight=500;title.bottom=2.8
        var grid=FrontBlock.make(.grid);grid.weight=400;grid.size=1.12;grid.secondarySize=0.72;grid.secondaryColor="#777777";grid.bottom=0
        var space=FrontBlock.make(.spacer);space.height=8
        var line=FrontBlock.make(.divider);line.rule = .wave;line.color="#BBBBBB";line.bottom=0.6
        var message=FrontBlock(.text,name:"作者寄语",value:FrontValue(.custom,text:"感谢阅读，欢迎收藏、追读与评论！"));message.alignment = .left;message.bottom=0.3
        var author=FrontBlock(.text,name:"作者署名",value:FrontValue(.author,prefix:"—— "));author.alignment = .right;author.bottom=0.5
        var lower=line;lower.id=UUID()
        var end=FrontBlock.make(.spacer);end.height=10
        var footer=FrontBlock(.text,name:"来源声明",value:FrontValue(.custom,text:"来源：起点中文网 · 个人电子书整理"));footer.size=0.78
        var rights=FrontBlock(.text,name:"版权提示",value:FrontValue(.custom,text:"请尊重原作者及权利人的合法权益"));rights.size=0.78
        p.blocks=[brand,cover,title,grid,space,line,message,author,lower,end,footer,rights];return p
    }
    public static func qimaoPreset()->Self {
        var p=illustratedPreset()
        if var blocks=p.blocks {
            blocks[0].value=FrontValue(.custom,text:"七猫小说")
            blocks[0].bottom=3
            blocks[1].width=43
            blocks[2].size=1.5
            blocks[11].value=FrontValue(.custom,text:"来源：七猫小说 · 个人电子书导出")
            p.blocks=blocks
        }
        return p
    }
    public static func illustratedPreset()->Self {
        var p=FrontPage();p.theme = .minimal;p.foreground="#252525";p.background="#FFFFFF";p.verticalPadding=10;p.horizontalPadding=10
        var source=FrontBlock(.text,name:"顶部来源",value:FrontValue(.source,fallback:"私人典藏"));source.color="#965449";source.size=1.25;source.weight=600;source.bottom=2.7
        var cover=FrontBlock.make(.cover);cover.bottom=1.15
        var title=FrontBlock(.text,name:"书名",value:FrontValue(.title));title.size=1.55;title.weight=700;title.bottom=2.3
        var author=FrontBlock(.text,name:"作者",value:FrontValue(.author));author.weight=600;author.bottom=2.1
        var grid=FrontBlock.make(.grid);grid.size=1.15;grid.secondarySize=0.8
        var space=FrontBlock.make(.spacer);space.height=4
        let line=FrontBlock.make(.divider)
        var notice=FrontBlock(.text,name:"版权提示",value:FrontValue(.custom,text:"感谢阅读，请支持正版作品。"));notice.alignment = .left
        var line2=line;line2.id=UUID()
        var endSpace=FrontBlock.make(.spacer);endSpace.height=5
        var footer=FrontBlock(.text,name:"来源说明",value:FrontValue(.source,fallback:"个人电子书",prefix:"来源："));footer.size=0.9
        var rights=FrontBlock(.text,name:"权利声明",value:FrontValue(.custom,text:"请尊重原作者及权利人的合法权益"));rights.size=0.9
        p.blocks=[source,cover,title,author,grid,space,line,notice,.make(.keyValue),line2,endSpace,footer,rights]
        return p
    }
}
public enum FrontPageRenderer{
    static func media(_ data:Data)->String? {
        guard data.count<=4*1024*1024,let (m,w,h)=PreviewRenderer.dimensions(data),w>0,h>0,w<=8192,h<=8192,w*h<=16_000_000 else{return nil};return m
    }
    public static func acceptsImage(_ data:Data)->Bool{media(data) != nil}
    static func colors(_ theme:PageTheme)->(String,String){
        switch theme{case .classic:return ("#5B4834","#F5EFE3");case .modern:return ("#E7E9E8","#263237");case .paper:return ("#384C3E","#E8EEE5");case .minimal:return ("#252525","#FFFFFF")}
    }
    public static func componentCode(_ block:FrontBlock)throws->String{
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        return String(decoding:try encoder.encode(block),as:UTF8.self)
    }
    public static func component(from code:String,replacing original:FrontBlock)throws->FrontBlock{
        guard code.utf8.count<=6*1024*1024 else{throw BookError.limit("component code")}
        var block=try JSONDecoder().decode(FrontBlock.self,from:Data(code.utf8))
        block.id=original.id
        var page=FrontPage();page.blocks=[block]
        try validatePages([page])
        // Validate text and rendering as well as schema; no scripts or raw CSS.
        _=try preview(page,context:FrontPageContext(title:"书名",author:"作者"))
        return block
    }
    static func validatePages(_ pages:[FrontPage])throws{
        var bytes=0
        for p in pages{
            guard let blocks=p.blocks else{continue}
            if let image=p.backgroundImage{guard acceptsImage(image) else{throw BookError.invalid("front background image")};bytes+=image.count;guard bytes<=8*1024*1024 else{throw BookError.limit("front images total")}}
            for (v,r) in [(p.paddingTop,0.0...40.0),(p.paddingBottom,0.0...40.0),(p.paddingLeft,0.0...40.0),(p.paddingRight,0.0...40.0)]{if let v{guard v.isFinite,r.contains(v) else{throw BookError.invalid("front page padding")}}}
            guard blocks.count<=32,Set(blocks.map(\.id)).count==blocks.count else{throw BookError.limit("front component count")}
            for b in blocks{
                guard !b.name.isEmpty,b.name.utf8.count<=256,(2...4).contains(b.columns),b.items.count<=12,Set(b.items.map(\.id)).count==b.items.count,[100,200,300,400,500,600,700,800,900].contains(b.weight),b.font != .embedded else{throw BookError.invalid("front component settings")}
                for (v,r) in [(b.size,0.5...3),(b.secondarySize,0.5...2),(b.top,0...12),(b.bottom,0...12),(b.width,10...100),(b.radius,0...30),(b.height,0...12)]{guard v.isFinite,r.contains(v) else{throw BookError.invalid("front component range")}}
                for (v,r) in [(b.left,0.0...8.0),(b.right,0.0...8.0),(b.padding,0.0...4.0),(b.lineHeight,0.8...4.0),(b.letterSpacing,-0.1...1.0),(b.ruleThickness,0.5...12.0),(b.imageHeight,1.0...40.0)]{if let v{guard v.isFinite,r.contains(v) else{throw BookError.invalid("front custom range")}}}
                if let family=b.fontFamily{guard family.utf8.count<=80,family.range(of:"^[\\p{L}\\p{N} _-]+$",options:.regularExpression) != nil else{throw BookError.invalid("front font family")}}
                for item in b.items{
                    for (v,r) in [(item.size,0.5...3.0),(item.captionSize,0.5...2.0),(item.gap,0.0...4.0)]{if let v{guard v.isFinite,r.contains(v) else{throw BookError.invalid("front grid range")}}}
                    if let w=item.weight{guard [100,200,300,400,500,600,700,800,900].contains(w) else{throw BookError.invalid("front grid weight")}}
                    guard item.font != .embedded else{throw BookError.invalid("front grid font")}
                    for c in [item.color,item.captionColor].compactMap({$0}){guard c.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else{throw BookError.invalid("front grid color")}}
                }
                for color in [b.color,b.secondaryColor,b.fill,p.foreground,p.background].compactMap({$0}){guard color.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else{throw BookError.invalid("front component color")}}
                if let data=b.image{guard [.image,.cover].contains(b.kind),acceptsImage(data) else{throw BookError.invalid("front image")};bytes+=data.count;guard bytes<=8*1024*1024 else{throw BookError.limit("front images total")}}
            }
        }
    }
    static func body(_ p:FrontPage,context:FrontPageContext,imageURL:(Data,String)throws->String)throws->String{
        try validatePages([p]);guard let blocks=p.blocks else{throw BookError.invalid("component page")}
        let v=p.verticalPadding ?? 10,h=p.horizontalPadding ?? 10
        guard v.isFinite,(0...40).contains(v),h.isFinite,(0...25).contains(h) else{throw BookError.invalid("front padding")}
        for c in [p.foreground,p.background].compactMap({$0}){guard c.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else{throw BookError.invalid("front color")}}
        let theme:(String,String)
        switch p.theme ?? .classic{case .classic:theme=("#5B4834","#F5EFE3");case .modern:theme=("#E7E9E8","#263237");case .paper:theme=("#384C3E","#E8EEE5");case .minimal:theme=("#252525","#FFFFFF")}
        var result=""
        for b in blocks where b.enabled{
            let family:String
            switch b.font{case .serif:family="serif";case .sansSerif:family="sans-serif";case .monospace:family="monospace";case .cursive:family="cursive";case .fantasy:family="fantasy";case .system:family="system-ui,sans-serif";case .embedded:throw BookError.invalid("front font")}
            let position=b.placement ?? b.alignment
            let l=b.left.map{"\($0)em"} ?? (position == .left ? "0":"auto"),r=b.right.map{"\($0)em"} ?? (position == .right ? "0":"auto")
            let style="width:\(b.width)%;margin:\(b.top)em \(r) \(b.bottom)em \(l);box-sizing:border-box;font-family:\(b.fontFamily.map{"\($0),"} ?? "")\(family);font-size:\(b.size)em;font-weight:\(b.weight);line-height:\(b.lineHeight ?? 1.4);letter-spacing:\(b.letterSpacing ?? 0)em;padding:\(b.padding ?? 0)em;white-space:pre-wrap;text-indent:0;text-align:\(b.alignment.rawValue);"+(b.color.map{"color:\($0);"} ?? "")+(b.fill.map{"background-color:\($0);border-radius:\(b.radius)px;"} ?? "")
            var content=""
            switch b.kind{
            case .text,.keyValue,.seal:
                let text=try BookEngine.escape(b.value.resolve(context)),secondary=try BookEngine.escape(b.secondary.resolve(context))
                if text.isEmpty && secondary.isEmpty{continue}
                content=b.kind == .seal ? "<span style=\"display:inline-block;border:2px solid currentColor;padding:0.25em 0.45em\">\(text)</span>":text
                if !secondary.isEmpty{content += "<span style=\"font-size:\(b.secondarySize)em;font-weight:400\">\(secondary)</span>"}
            case .cover,.image:
                guard let data=b.kind == .cover ? (b.image ?? context.cover):b.image,let media=media(data) else{content="<span style=\"font-size:0.8em;color:#888888\">暂无可用 PNG/JPEG 图片</span>";break}
                let src=try BookEngine.escape(imageURL(data,media)),alt=try BookEngine.escape(b.value.resolve(context))
                let decoration=(b.border ? "border:1px solid currentColor;":"")+(b.shadow ? "box-shadow:0 0.25em 0.6em #999999;":"")
                content="<img src=\"\(src)\" alt=\"\(alt.isEmpty ? "图片":alt)\" style=\"width:100%;height:\(b.imageHeight.map{"\($0)em"} ?? "auto");object-fit:\(b.imageFit?.rawValue ?? "contain");display:block;border-radius:\(b.radius)px;\(decoration)\"/>"
            case .grid:
                if b.items.isEmpty{continue}
                var rows=""
                for start in stride(from:0,to:b.items.count,by:b.columns){
                    rows += "<tr>"
                    for j in start..<(start+b.columns){
                        if j<b.items.count{
                            let item=b.items[j],a=try BookEngine.escape(item.value.resolve(context)),z=try BookEngine.escape(item.caption.resolve(context))
                            let family:String
                            switch item.font{case .serif:family="serif";case .sansSerif:family="sans-serif";case .system:family="system-ui,sans-serif";case .monospace:family="monospace";case .cursive:family="cursive";case .fantasy:family="fantasy";default:family="inherit"}
                            rows += "<td style=\"width:\(100.0/Double(b.columns))%;vertical-align:top;text-align:\(item.alignment?.rawValue ?? "center");padding:0.2em;font-family:\(family)\"><div style=\"font-size:\(item.size.map{$0/b.size} ?? 1)em;font-weight:\(item.weight ?? b.weight);\(item.color.map{"color:\($0);"} ?? "")\">\(a)</div><div style=\"margin-top:\(item.gap ?? 0)em;font-size:\(item.captionSize ?? b.secondarySize)em;font-weight:400;\((item.captionColor ?? b.secondaryColor).map{"color:\($0);"} ?? "")\">\(z)</div></td>"
                        }else{rows += "<td></td>"}
                    };rows += "</tr>"
                }
                content="<table style=\"width:100%;table-layout:fixed;border-collapse:collapse\"><tbody>\(rows)</tbody></table>"
            case .divider:
                if b.rule == .wave{content="<div style=\"overflow:hidden;white-space:nowrap;line-height:1;font-size:\(b.ruleThickness ?? 1)em\">"+String(repeating:"﹏",count:100)+"</div>"}
                else{content="<hr style=\"margin:0;border:0;border-top:\(b.ruleThickness ?? 1)px \(b.rule.rawValue) currentColor\"/>"}
            case .spacer:content="<div style=\"height:\(b.height)em\"></div>"
            }
            result += "<div style=\"\(style)\">\(content)</div>"
            guard result.utf8.count<=500_000 else{throw BookError.limit("front XHTML")}
        }
        var backgroundStyle=""
        if let data=p.backgroundImage,let media=media(data){
            let url=try BookEngine.escape(imageURL(data,media))
            backgroundStyle="background-image:url('\(url)');background-size:\(p.backgroundFit == .contain ? "contain":p.backgroundFit == .fill ? "100% 100%":"cover");background-position:center;background-repeat:no-repeat;"
        }
        return "<body class=\"bc-component-page\" style=\"margin:0;padding:\(p.paddingTop ?? v)% \(p.paddingRight ?? h)% \(p.paddingBottom ?? v)% \(p.paddingLeft ?? h)%;color:\(p.foreground ?? theme.0);background-color:\(p.background ?? theme.1);\(backgroundStyle)font-family:sans-serif;font-size:1em;font-weight:400;letter-spacing:0;line-height:1.4;text-align:center\">\(result)</body>"
    }
    public static func preview(_ page:FrontPage,context:FrontPageContext)throws->String{
        var total=0
        let body=try body(page,context:context){data,media in total+=data.count;guard total<=12*1024*1024 else{throw BookError.limit("preview images")};return "data:\(media);base64,\(data.base64EncodedString())"}
        return "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\"></head>\(body)</html>"
    }
}
