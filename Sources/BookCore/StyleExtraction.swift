import Foundation

public struct ExtractedStyle: Sendable {
    public let recipe: TemplateRecipe
    public let fields: [String]
    public let warnings: [String]
}
/// Extract only unambiguous, portable values from simple stylesheet rules.
/// Never execute CSS or copy fonts, URLs, or other resources.
public enum StyleExtraction {
    public static func extract(_ book:Book) throws -> ExtractedStyle {
        guard book.format == .epub else {throw BookError.unsupported("style extraction requires EPUB")}
        var values=[String:Set<String>](), warnings=Set<String>(), seen=Set<String>(), bytes=0
        let comment=try NSRegularExpression(pattern:#"/\*[\s\S]*?\*/"#)
        let rule=try NSRegularExpression(pattern:#"([^{}]+)\{([^{}]*)\}"#)
        let supported:[String:Set<String>]=["body":["font-family","font-size","font-weight","line-height","margin","letter-spacing","text-align","color","background-color"],"p":["text-indent","margin-bottom","margin"],"h1":["font-size","text-align"]]
        func scan(_ raw:String)throws {
            let css=comment.stringByReplacingMatches(in:raw,range:NSRange(location:0,length:(raw as NSString).length),withTemplate:"")
            // Complex constructs can alter cascade or resource resolution; skip entire sheet.
            guard !css.contains("@"),!css.contains("\\"),!css.contains("("),!css.contains("!"),!css.contains("<") else {warnings.insert("已跳过含复杂规则或资源引用的样式表");return}
            let ns=css as NSString
            for m in rule.matches(in:css,range:NSRange(location:0,length:ns.length)) {
                let selector=ns.substring(with:m.range(at:1)).trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                guard let allowed=supported[selector] else {warnings.insert("仅提取 body、p、h1 简单选择器");continue}
                for declaration in ns.substring(with:m.range(at:2)).split(separator:";") {
                    let pair=declaration.split(separator:":",maxSplits:1);guard pair.count==2 else{continue}
                    let key=pair[0].trimmingCharacters(in:.whitespacesAndNewlines).lowercased(),value=pair[1].trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                    if allowed.contains(key),value.utf8.count<=128 {values[selector+"."+key,default:[]].insert(value)}
                }
            }
        }
        for path in book.documentPaths.prefix(100) {
            guard let data=book.resources[path],data.count<=512*1024 else{continue}
            let root=try XMLReader.parse(data)
            if let head=root.all("head").first {
                for link in head.all("link") where (link.attrs["rel"] ?? "").lowercased()=="stylesheet" {
                    guard let href=link.attrs["href"],let target=try? BookEngine.path(href,relativeTo:path),seen.insert(target).inserted,let data=book.resources[target],data.count<=256*1024,bytes+data.count<=1024*1024,let css=String(data:data,encoding:.utf8) else{continue}
                    bytes+=data.count;try scan(css)
                }
                for node in head.all("style") where node.text.utf8.count<=256*1024 && bytes+node.text.utf8.count<=1024*1024 {bytes+=node.text.utf8.count;try scan(node.text)}
            }
        }
        if book.documentPaths.count>100 {warnings.insert("仅检查前 100 个阅读文档")}
        var t=Typography(),fields=[String]()
        func value(_ key:String)->String? {guard let v=values[key] else{return nil};guard v.count==1 else{warnings.insert("冲突样式已忽略：\(key)");return nil};return v.first}
        func num(_ key:String,_ unit:String,_ range:ClosedRange<Double>)->Double? {guard let v=value(key),v.hasSuffix(unit),let n=Double(v.dropLast(unit.count)),n.isFinite,range.contains(n) else{return nil};fields.append(key);return n}
        t.sizeEm=num("body.font-size","em",0.5...3);t.lineHeight=num("body.line-height","",1...3);t.marginEm=num("body.margin","em",0...4);t.letterSpacingEm=num("body.letter-spacing","em",(-0.1)...0.5);t.indent=num("p.text-indent","em",0...8);t.paragraphSpacing=num("p.margin-bottom","em",0...4);t.headingSizeEm=num("h1.font-size","em",0.7...3)
        if let v=value("body.font-weight"),let n=Int(v),[100,200,300,400,500,600,700,800,900].contains(n){t.weight=n;fields.append("body.font-weight")}
        if let v=value("body.font-family"),["serif","sans-serif"].contains(v){t.font=v=="serif" ? .serif:.sansSerif;fields.append("body.font-family")}
        if let v=value("body.text-align"),let a=TextAlignment(rawValue:v){t.alignment=a;fields.append("body.text-align")}
        if let v=value("h1.text-align"),let a=TextAlignment(rawValue:v){t.headingAlignment=a;fields.append("h1.text-align")}
        for key in ["body.color","body.background-color"] {if let v=value(key),v.range(of:"^#[0-9a-f]{6}$",options:.regularExpression) != nil {if key=="body.color"{t.foreground=v}else{t.background=v};fields.append(key)}}
        if t.paragraphSpacing==nil,let v=value("p.margin") {let a=v.split(whereSeparator:{$0.isWhitespace});if a.count==4,a[0]=="0",a[1]=="0",a[3]=="0",a[2].hasSuffix("em"),let n=Double(a[2].dropLast(2)),(0...4).contains(n){t.paragraphSpacing=n;fields.append("p.margin")}}
        guard !fields.isEmpty else{throw BookError.unsupported("no unambiguous portable CSS fields")}
        _=try t.css(embedded:nil);var d=BookDesign(),r=TemplateRecipe();d.typography=t;r.design=d;r.overlayTypography=true
        warnings.insert("不是 CSS 级联还原；未提取字体文件、图片、内联样式或复杂选择器")
        return ExtractedStyle(recipe:r,fields:fields.sorted(),warnings:warnings.sorted())
    }
    /// Select only fields that were actually identified. The resulting component preserves all other settings.
    public static func select(_ extracted:ExtractedStyle,fields:Set<String>)throws->TemplateRecipe {
        guard !fields.isEmpty,fields.isSubset(of:Set(extracted.fields)),let source=extracted.recipe.design?.typography else{throw BookError.invalid("style selection")}
        var t=Typography()
        func keep<T>(_ key:String,_ kp:WritableKeyPath<Typography,T?>){if fields.contains(key){t[keyPath:kp]=source[keyPath:kp]}}
        keep("body.font-family",\.font);keep("body.font-size",\.sizeEm);keep("body.font-weight",\.weight);keep("body.line-height",\.lineHeight)
        keep("body.margin",\.marginEm);keep("body.letter-spacing",\.letterSpacingEm);keep("body.text-align",\.alignment);keep("p.text-indent",\.indent)
        keep("p.margin-bottom",\.paragraphSpacing);keep("p.margin",\.paragraphSpacing);keep("h1.font-size",\.headingSizeEm);keep("h1.text-align",\.headingAlignment)
        keep("body.color",\.foreground);keep("body.background-color",\.background)
        var d=BookDesign(),r=TemplateRecipe();d.typography=t;r.design=d;r.overlayTypography=true;try TemplateEngine.validate(r);return r
    }

}
