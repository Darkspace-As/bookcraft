import Foundation
import CoreFoundation

public struct ConfigurationIssue: Error, LocalizedError, Sendable {
    public let path:String, reason:String
    let verificationRequired:Bool
    let httpStatus:Int?
    init(_ path:String,_ reason:String,verificationRequired:Bool=false,httpStatus:Int?=nil){
        self.path=path;self.reason=reason
        self.verificationRequired=verificationRequired;self.httpStatus=httpStatus
    }
    public var errorDescription:String?{"\(path) · \(reason)"}
}

public struct CheckedConfiguration:Sendable {
    public let name:String,purpose:String
    public let rule:RefinementRecipe?
    public let template:TemplateRevision?
    public var formats:String {
        if let rule {return [BookFormat.txt,.epub].filter(rule.supports).map{$0.rawValue.uppercased()}.joined(separator:" / ")}
        return template?.recipe.plan == nil ? "TXT / EPUB":"TXT"
    }
    public func trial(in store:ProjectStore,book:ProjectDraft?=nil)throws->RefinementPreview {
        guard let rule else{throw ConfigurationIssue("type","请选择精修方案")}
        if let book {
            guard let format=BookFormat(rawValue:book.format),rule.supports(format) else{throw ConfigurationIssue("operations","本书格式不支持这组操作")}
            return try store.previewRefinement(book,presets:rule.presets,literal:rule.literal)
        }
        let lease=try PreviewArchiveLease(prefix:"bookcraft-example-")
        let txt=rule.supports(.txt)
        let url=lease.directory.appendingPathComponent(txt ? "示例.txt":"示例.epub")
        let text="第一章 起點\n清晨\u{200B}的海面。  \n\n\n\n本章未完，点击下一页继续阅读\n【诗歌】\n半山云\n一江月\n【诗歌结束】\n作者后记\n给每一位读者。\n书评\n值得再读。"
        try (txt ? Data(text.utf8):BookShowcase.sample()).write(to:url)
        let temp=ProjectStore(root:lease.directory.appendingPathComponent("project"))
        return try trial(in:temp,book:temp.importFile(url))
    }
}

/// This is a closed input vocabulary. The schema and parser share the same field registry.
public enum ConfigurationImport {
    public static let limit=2*1024*1024
    static let fields=FrontField.allCases.filter{$0 != .custom}
    static let ranges:[String:ClosedRange<Double>]=["sizeEm":0.5...3,"lineHeight":1...3,"indent":0...8,"paragraphSpacing":0...4,"marginEm":0...4]
    enum Kind:String,CaseIterable{case rules,typography,frontPages,complete}
    private static func properties(_ kind:Kind)->[String:Any] {
        var p:[String:Any]=["schemaVersion":["const":2],"type":["const":kind.rawValue],
                           "name":["type":"string","minLength":1,"maxLength":64],"purpose":["type":"string","minLength":1,"maxLength":300]]
        if kind == .rules {
            p["replace"]=["type":"object","properties":["find":["type":"string","minLength":1,"maxLength":256],"with":["type":"string","maxLength":4096]],"required":["find","with"],"additionalProperties":false]
            p["operations"]=["type":"array","uniqueItems":true,"items":["enum":RefinementPreset.allCases.map(\.rawValue)]]
        }else{
            p["edition"]=["enum":Edition.allCases.map(\.rawValue)]
            if kind == .complete {p["layout"]=["enum":SourceLayout.allCases.map(\.rawValue)]}
            if kind != .frontPages {
                for (key,bounds) in ranges {p[key]=["type":"number","minimum":bounds.lowerBound,"maximum":bounds.upperBound]}
                p["headingAlignment"]=["enum":["left","center","right"]]
            }
            if kind != .typography {
                p["bindings"]=["type":"array","uniqueItems":true,"minItems":1,"maxItems":10,"contains":["const":"title"],"items":["enum":fields.map(\.rawValue)]]
            }
        }
        return p
    }
    static func required(_ kind:Kind)->[String] { ["schemaVersion","name","purpose","type",kind == .rules ? "operations":"edition"] }
    private static func json(_ object:Any)throws->String {
        String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]),as:UTF8.self)
    }
    public static func schema()throws->String {
        let variants:[[String:Any]]=Kind.allCases.map{kind in
            var value:[String:Any]=["type":"object","properties":properties(kind),"required":required(kind),"additionalProperties":false]
            if kind == .rules {
                value["anyOf"]=[["required":["replace"]],["properties":["operations":["minItems":1]]]]
            }
            return value
        }
        return try json(["$schema":"https://json-schema.org/draft/2020-12/schema","oneOf":variants])
    }
    public static func export(_ rule:RefinementRecipe)throws->String{
        var p:[String:Any]=["name":rule.name,"schemaVersion":2,"type":"rules","purpose":"个人精修方案","operations":rule.presets.map(\.rawValue)]
        if let literal=rule.literal{p["replace"]=["find":literal.pattern,"with":literal.replacement]}
        return try json(p)
    }
    public static func example(rules:Bool)throws->String {
        if rules { return try json(["schemaVersion":2,"type":"rules","name":"保留诗节的净化","purpose":"整理明确下载提示和异常空行，保留后记、书评与诗歌","operations":[RefinementPreset.downloadHints.rawValue,RefinementPreset.proseClean.rawValue]]) }
        return try json(["schemaVersion":2,"type":"complete","name":"纸感小集","purpose":"书名作者扉页、来源简介和脚注分层","edition":Edition.paper.rawValue,"layout":SourceLayout.douban.rawValue,"bindings":["title","author"],"sizeEm":NSDecimalNumber(mantissa:115,exponent:-2,isNegative:false),"headingAlignment":"center"])
    }
    public static func instructions(rules:Bool)throws->String {
        let ops=RefinementPreset.allCases.map{op in
            let names=[BookFormat.txt,.epub].filter(op.supports).map(\.rawValue).joined(separator:"/")
            return "\(op.rawValue) \(op.title) \(names)"
        }.joined(separator:"\n")
        let task=rules ? "清理 TXT 下载提示和异常空行，保留后记、书评、诗歌换行。":"制作纸感文学完整模板，标题居中，正文字号略大，扉页绑定书名作者，信息页显示来源和简介，保留脚注。"
        return """
        \(task)
        仅输出一个符合以下 BookCraft v2 Schema 的 JSON 对象，无 Markdown、脚本、UUID 或虚构的下载链接。不能实现的要求请指出。格式由操作支持的交集决定。按规则注册顺序执行。replace 为最后一步纯文字替换（find 与 with 不同，UTF-8 上限分别为 256 和 4096 字节），不可用正则。繁简转换只能选一个方向。保护依赖明确标记。
        \(ops)
        版式适用于 TXT 或可重排 EPUB，成品为 EPUB。edition 选择整书起点。layout 只调整信息页。bindings 按顺序指定扉页字段，必须含 title。字号、缩进、段距、页边距单位为 em，lineHeight 为倍数。
        \(fields.map{$0.rawValue+" "+$0.label}.joined(separator:"，"))
        \(Edition.allCases.map{$0.rawValue+" "+$0.title}.joined(separator:"，"))
        \(SourceLayout.allCases.map{$0.rawValue+" "+$0.title}.joined(separator:"，"))
        \(try schema())
        有效样例
        \(try example(rules:rules))
        """
    }
    public static func file(_ url:URL)throws->Data{try ImportFileAccess.read(url,limit:limit)}
    public static func check(_ data:Data)throws->CheckedConfiguration {
        guard data.count<=limit else{throw ConfigurationIssue("$","超过 2 MB，请精简配置")}
        guard let p=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else{throw ConfigurationIssue("$","需要一个完整的 JSON 对象")}
        guard let v=p["schemaVersion"] as? NSNumber,CFGetTypeID(v) != CFBooleanGetTypeID() else{throw ConfigurationIssue("schemaVersion","需要数字版本")}
        if v.doubleValue==1 {
            do{
                let a=try JSONDecoder().decode(TemplateArchive.self,from:data)
                try known(p,try JSONSerialization.jsonObject(with:JSONEncoder().encode(a)),"$")
                return try checked(a.template.name,"旧版模板 · 将另存为新副本",a.template.kind,a.template.recipe)
            }catch let e as ConfigurationIssue{throw e}
            catch{throw ConfigurationIssue("template","旧模板字段或资源无效")}
        }
        guard v.doubleValue==2 else{throw ConfigurationIssue("schemaVersion","支持旧模板 1 和配置 2")}
        guard let kind=Kind(rawValue:p["type"] as? String ?? "") else{throw ConfigurationIssue("type","未知的配置类型")}
        let keys=properties(kind)
        for key in p.keys.sorted() where keys[key]==nil {throw ConfigurationIssue(key,"该类型不支持此字段")}
        for key in required(kind) where p[key]==nil {throw ConfigurationIssue(key,"缺少必填字段")}
        func text(_ key:String,_ max:Int)throws->String {
            guard let value=p[key] as? String, !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  value.unicodeScalars.count<=max,!value.contains(where:{$0.isNewline}) else{throw ConfigurationIssue(key,"请填写 1 到 \(max) 个字符的单行文字")}
            return value
        }
        let name=try text("name",64),purpose=try text("purpose",300)
        if kind == .rules {
            guard let items=p["operations"] as? [String] else{throw ConfigurationIssue("operations","需要实际操作列表")}
            var ops=[RefinementPreset]()
            for (i,value) in items.enumerated() {
                guard let op=RefinementPreset(rawValue:value),!ops.contains(op) else {throw ConfigurationIssue("operations[\(i)]","未知或重复的操作 \(value.prefix(64))")}
                ops.append(op)
            }
            var literal:ReplaceRule?
            if let value=p["replace"] {
                guard let fields=value as? [String:String],fields.count==2,let find=fields["find"],let with=fields["with"] else{throw ConfigurationIssue("replace","仅接受 find 和 with 文本")}
                let item=ReplaceRule(find,with)
                do{try RefinementRecipe.validateLiteral(item)}catch{throw ConfigurationIssue("replace","请检查替换前后内容和字节长度")}
                literal=item
            }
            guard let rule=try? RefinementRecipe(name:name,presets:ops,literal:literal) else{throw ConfigurationIssue("operations","操作格式不兼容或繁简方向冲突")}
            return CheckedConfiguration(name:name,purpose:purpose,rule:rule,template:nil)
        }
        guard let edition=Edition(rawValue:p["edition"] as? String ?? "") else{throw ConfigurationIssue("edition","未知的整书风格")}
        let layout=SourceLayout(rawValue:p["layout"] as? String ?? "")
        if p["layout"] != nil && layout==nil {throw ConfigurationIssue("layout","未知的信息页版式")}
        var recipe=edition.template(layout:layout).recipe
        if let raw=p["bindings"] {
            guard let list=raw as? [String],list.count<=10,list.contains("title") else{throw ConfigurationIssue("bindings","需要书名 title，最多十个字段")}
            var blocks=[FrontBlock]()
            for (i,item) in list.enumerated(){
                guard let field=FrontField(rawValue:item),fields.contains(field),!list.prefix(i).contains(item) else{throw ConfigurationIssue("bindings[\(i)]","未知或重复的绑定")}
                var block=FrontBlock(.text,value:.init(field));block.size=field == .title ? 1.65:1
                block.font=edition.typography.font ?? .serif
                blocks.append(block)
            }
            recipe.design?.frontPages?[0].blocks=blocks
        }
        var style=edition.typography
        for (key,range) in ranges where p[key] != nil {
            guard let n=p[key] as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),range.contains(n.doubleValue) else{throw ConfigurationIssue(key,"数值必须在 \(range.lowerBound) 至 \(range.upperBound) 之间")}
            switch key {
            case "sizeEm":style.sizeEm=n.doubleValue
            case "indent":style.indent=n.doubleValue
            case "marginEm":style.marginEm=n.doubleValue
            case "lineHeight":style.lineHeight=n.doubleValue
            case "paragraphSpacing":style.paragraphSpacing=n.doubleValue
            default:throw ConfigurationIssue(key,"不支持该参数")
            }
        }
        if let raw=p["headingAlignment"] {
            guard let value=TextAlignment(rawValue:raw as? String ?? ""),value != .justify else{throw ConfigurationIssue("headingAlignment","请选择 left、center 或 right")}
            style.headingAlignment=value
        }
        recipe.design?.typography=style
        return try checked(name,purpose,kind == .complete ? .complete:kind == .frontPages ? .frontPages:.typography,recipe)
    }
    static func checked(_ name:String,_ purpose:String,_ kind:TemplateKind,_ recipe:TemplateRecipe)throws->CheckedConfiguration {
        let component=TemplateEngine.component(recipe,kind:kind)
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.utf8.count<=256 else{throw ConfigurationIssue("name","模板名称无效")}
        do{try TemplateEngine.validate(component)}catch{throw ConfigurationIssue("template.recipe","样式、资源或范围无效")}
        return CheckedConfiguration(name:name,purpose:purpose,rule:nil,template:.preview(name:name,recipe:component,kind:kind))
    }
    private static func known(_ input:Any,_ encoded:Any,_ path:String)throws{
        if let raw=input as? [String:Any],let output=encoded as? [String:Any] {
            for (k,v) in raw where !(v is NSNull) {
                guard let next=output[k] else{throw ConfigurationIssue(path+"."+k,"旧模板包含未知字段")}
                try known(v,next,path+"."+k)
            }
        }else if let raw=input as? [Any],let output=encoded as? [Any] {
            for (i,v) in raw.enumerated() where output.indices.contains(i){try known(v,output[i],path+"[\(i)]")}
        }
    }
}
