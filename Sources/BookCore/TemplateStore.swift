import Foundation

public enum TemplateKind: String, Codable, CaseIterable, Sendable { case complete, typography, frontPages, cover, info, cleanup, output }
public struct TemplateRecipe: Codable, Sendable {
    public var design: BookDesign? = nil
    public var plan: TextPlan? = nil
    public var output: BookFormat? = nil
    /// For typography components only: nil fields preserve the receiving configuration.
    public var overlayTypography: Bool? = nil
    public var componentNames:[String:String]? = nil
    public var componentIDs:[String:UUID]? = nil
    public init() {}
}
public struct TemplateRevision: Codable, Sendable, Identifiable {
    public let id: UUID
    public let revision: Int
    public let name: String
    public let kind: TemplateKind
    public let recipe: TemplateRecipe
    public let created: Date
}
public struct TemplateArchive: Codable, Sendable {
    public let schemaVersion: Int
    public let template: TemplateRevision
}
public struct TemplateCatalog: Codable, Sendable {
    public var schemaVersion = 1
    public var revisions: [TemplateRevision] = []
    public var defaultID: UUID? = nil
    public init() {}
    public var latest: [TemplateRevision] {
        var seen=Set<UUID>(); return revisions.reversed().filter{seen.insert($0.id).inserted}
    }
}
public struct TemplateApplication: Sendable {
    public let draft: ProjectDraft
    public let report: TextReport?
    public var warnings:[String] = []
}
public enum TemplateEngine {
    public static func component(_ recipe: TemplateRecipe, kind: TemplateKind) -> TemplateRecipe {
        if kind == .complete { var r=recipe;r.overlayTypography=nil;r.design?.frontDetails=nil;r.design?.publicationDetails=nil;r.design?.savedCoverComposition=nil;return r }
        var out=TemplateRecipe(), d=BookDesign()
        switch kind {
        case .complete: break
        case .typography: d.typography=recipe.design?.typography; d.fontData=recipe.design?.fontData; d.fontEmbeddingAuthorized=recipe.design?.fontEmbeddingAuthorized; out.design=d;out.overlayTypography=recipe.overlayTypography
        case .frontPages: d.frontPages=recipe.design?.frontPages; out.design=d
        case .cover: d.coverImage=recipe.design?.coverImage; out.design=d
        case .info: d.infoPage=recipe.design?.infoPage;d.reviewPage=recipe.design?.reviewPage;d.customPages=recipe.design?.customPages; out.design=d
        case .cleanup: out.plan=recipe.plan
        case .output: out.output=recipe.output
        }
        return out
    }
    public static func merge(_ base: TemplateRecipe, _ part: TemplateRecipe, kind: TemplateKind) -> TemplateRecipe {
        if kind == .complete { var r = part; r.design?.savedCoverComposition = nil; return r }
        var r=base, d=base.design ?? BookDesign()
        switch kind {
        case .complete: break
        case .typography:
            if part.overlayTypography==true {
                if let incoming=part.design?.typography {
                    d.typography=(d.typography ?? Typography()).overlay(incoming)
                    if let font=incoming.font,font != .embedded,d.typography?.headingFont != .embedded {d.fontData=nil;d.fontEmbeddingAuthorized=nil}
                }
                if let data=part.design?.fontData,part.design?.typography?.font == nil || part.design?.typography?.font == .embedded {
                    d.fontData=data;d.fontEmbeddingAuthorized=part.design?.fontEmbeddingAuthorized
                    var t=d.typography ?? Typography();t.font = .embedded;d.typography=t
                }
            } else {d.typography=part.design?.typography;d.fontData=part.design?.fontData;d.fontEmbeddingAuthorized=part.design?.fontEmbeddingAuthorized}
            r.design=d
        case .frontPages: d.frontPages=part.design?.frontPages; r.design=d
        case .cover: d.coverImage=part.design?.coverImage; d.savedCoverComposition=nil; r.design=d
        case .info: d.infoPage=part.design?.infoPage;d.reviewPage=part.design?.reviewPage;d.customPages=part.design?.customPages; r.design=d
        case .cleanup: r.plan=part.plan
        case .output: r.output=part.output
        }
        return r
    }
    public static func compose(_ base: TemplateRecipe, components: [TemplateRevision]) throws -> TemplateRecipe {
        var seen=Set<String>(), r=base
        for c in components { guard c.kind != .complete, seen.insert(c.kind.rawValue).inserted else { throw BookError.invalid("duplicate or complete component") }; r=merge(r,c.recipe,kind:c.kind) }
        return r
    }
    public static func capture(_ draft: ProjectDraft) -> TemplateRecipe { var r=TemplateRecipe(); r.design=draft.design; r.design?.savedCoverComposition=nil; r.plan=draft.plan; r.output=draft.preferredOutput; return r }
    public static func preset(_ theme: PageTheme) -> TemplateRecipe {
        var r=TemplateRecipe(), d=BookDesign(), p=FrontPage(), t=Typography()
        p.theme=theme;p.subtitle="{{title}}";p.imprint="私人典藏";d.frontPages=[p];t.indent=2;t.lineHeight=1.8;t.paragraphSpacing=0.6
        if theme == .modern { t.background="#263237";t.foreground="#E7E9E8" }
        d.typography=t;r.design=d;r.output = .epub;return r
    }
    static func validate(_ recipe:TemplateRecipe) throws {
        let book=try BookEngine.parse(Data("第一章\n示例".utf8),format:.txt)
        if let plan=recipe.plan { _=try TextTransform.preview(book,plan:plan) }
        if let design=recipe.design { _=try BookEngine.export(book,as:.epub,design:design) }
    }
    static func expand(_ input:String?, values:[String:String]) -> String? {
        guard let input else { return nil }
        // Single pass: inserted metadata is not parsed again as template syntax.
        let regex=try! NSRegularExpression(pattern:#"\{\{(title|author|wordCount|edition)\}\}"#)
        let ns=input as NSString, result=NSMutableString(string:input)
        for m in regex.matches(in:input,range:NSRange(location:0,length:ns.length)).reversed() { result.replaceCharacters(in:m.range,with:values[ns.substring(with:m.range(at:1))] ?? "") }
        return result as String
    }
    public static func prepare(_ template:TemplateRevision, for draft:ProjectDraft, store:ProjectStore, confirmFont:Bool=false) throws -> TemplateApplication {
        try prepare(template,for:draft,store:store,validate:store.validateOutput).0
    }

    // An actual proof already performs full rendering, reopening and resource verification.
    // Both entry points must finish validating before exposing a candidate.
    static func prepare<T>(_ template:TemplateRevision,for draft:ProjectDraft,store:ProjectStore,
                           validate:(ProjectDraft)throws->T)throws->(TemplateApplication,T){
        var d=try store.recognizeMissingMetadata(draft)
        var r=merge(capture(d),template.recipe,kind:template.kind),warnings:[String]=[]
        let inheritedPlan=template.kind == .complete && r.design?.edition != nil && r.plan == nil
        if inheritedPlan { r.plan=d.plan }
        if template.kind == .complete, r.design?.coverImage==nil,let cover=d.design?.coverImage{var design=r.design ?? BookDesign();design.coverImage=cover;design.savedCoverComposition=d.design?.restorableCoverComposition;r.design=design}
        if draft.format=="txt",(draft.editorHistory?.operations.isEmpty == false) {
            let e=JSONEncoder();e.outputFormatting=[.sortedKeys]
            guard try e.encode(r.plan)==e.encode(draft.plan) else {throw BookError.invalid("clear professional history before changing cleanup plan")}
        }
        if r.plan != nil && d.format != "txt" {
            guard template.kind == .complete else{throw BookError.unsupported("TXT cleanup template cannot modify EPUB")}
            r.plan=nil
            warnings.append("此书为 EPUB，已跳过仅适用于 TXT 的文本整理，其他模板配置继续应用。")
        }
        try EmbeddedFont.validate(r.design)
        var base=d;base.editorHistory=nil;base.plan=nil
        if d.format=="epub" {base=d}
        let report=try (inheritedPlan ? nil:r.plan).map { try store.previewPlan(base,plan:$0).report }
        let fields=(r.design?.frontPages ?? []).flatMap{[$0.subtitle,$0.imprint,$0.sealText]} + [r.design?.infoPage?.synopsis,r.design?.infoPage?.edition]
        let count:Int
        if !fields.contains(where:{$0?.contains("{{wordCount}}")==true}){count=0}
        else if let indexed=try store.indexedPublication(d){count=indexed.characterCount}
        else if draft.editorHistory?.operations.isEmpty == false{count=try store.book(d).chapters.reduce(0){$0+$1.text.count}}
        else if let report{count=report.resultCharacters}
        else{count=try store.book(base).chapters.reduce(0){$0+$1.text.count}}
        let values=["title":d.title,"author":d.author,"wordCount":String(count),"edition":r.design?.infoPage?.edition ?? ""]
        if template.kind == .complete || template.kind == .frontPages, var pages=r.design?.frontPages { for i in pages.indices { pages[i].subtitle=expand(pages[i].subtitle,values:values);pages[i].imprint=expand(pages[i].imprint,values:values);pages[i].sealText=expand(pages[i].sealText,values:values) };r.design?.frontPages=pages }
        if template.kind == .complete || template.kind == .info, var info=r.design?.infoPage { info.synopsis=expand(info.synopsis,values:values);info.edition=expand(info.edition,values:values);r.design?.infoPage=info }
        if template.kind == .complete && r.design?.infoPage?.items != nil{d.includeDetails=false}
        if template.kind != .cover, r.design?.coverImage == d.design?.coverImage, let saved=d.design?.restorableCoverComposition { r.design?.savedCoverComposition=saved }
        d.design=r.design;d.plan=r.plan;d.preferredOutput=r.output;d.templateID=template.id;d.templateRevision=template.revision
        // Validate against actual source before offering confirmation, without writing a draft.
        try Task.checkCancellation()
        let verified=try validate(d)
        return (TemplateApplication(draft:d,report:report,warnings:warnings),verified)
    }
}
public struct TemplateStore: Sendable {
    public let root: URL
    private var file:URL { root.appendingPathComponent("catalog.json") }
    private static let limit=96*1024*1024
    public init(root:URL) { self.root=root }
    public func load() throws -> TemplateCatalog {
        guard FileManager.default.fileExists(atPath:file.path) else { return TemplateCatalog() }
        guard (try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=Self.limit else { throw BookError.limit("template catalog") }
        let c=try JSONDecoder().decode(TemplateCatalog.self,from:AutomationQueue.readBounded(file,limit:Self.limit));guard c.schemaVersion==1,c.revisions.count<=1000 else { throw BookError.unsupported("template catalog version/size") }
        var last=[UUID:TemplateRevision]()
        for t in c.revisions {
            let previous=last[t.id]
            guard t.revision==(previous?.revision ?? 0)+1,previous==nil || previous?.kind==t.kind,!t.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,t.name.utf8.count<=256 else {throw BookError.invalid("template catalog revision")}
            last[t.id]=t
        }
        if let id=c.defaultID {guard last[id]?.kind == .complete else {throw BookError.invalid("template default reference")}}
        return c
    }
    private func write(_ c:TemplateCatalog) throws {
        let bytes=try JSONEncoder().encode(c);guard bytes.count<=Self.limit,c.revisions.count<=1000 else { throw BookError.limit("template catalog") }
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);try bytes.write(to:file,options:.atomic)
    }
    public func save(name:String,kind:TemplateKind,recipe:TemplateRecipe,id:UUID?=nil,expectedRevision:Int?=nil) throws -> TemplateRevision {
        let clean=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !clean.isEmpty,clean.utf8.count<=256 else { throw BookError.invalid("template name") }
        var c=try load();let old=c.latest.first{$0.id==id}
        if id != nil { guard let old,old.kind==kind else { throw BookError.invalid("template identity/kind") } }
        if let expectedRevision {guard old?.revision==expectedRevision else {throw BookError.conflict}}
        let r=TemplateEngine.component(recipe,kind:kind);try TemplateEngine.validate(r)
        let t=TemplateRevision(id:id ?? UUID(),revision:(old?.revision ?? 0)+1,name:clean,kind:kind,recipe:r,created:Date());c.revisions.append(t);try write(c);return t
    }
    public func duplicate(_ t:TemplateRevision,name:String) throws -> TemplateRevision { try save(name:name,kind:t.kind,recipe:t.recipe) }
    public func setDefault(_ id:UUID?) throws { var c=try load();if let id { guard c.latest.contains(where:{$0.id==id && $0.kind == .complete}) else { throw BookError.invalid("default requires complete template") } };c.defaultID=id;try write(c) }
    public func delete(_ id:UUID) throws { var c=try load();c.revisions.removeAll{$0.id==id};if c.defaultID==id {c.defaultID=nil};try write(c) }
    public func export(_ t:TemplateRevision) throws -> Data {
        let bytes=try JSONEncoder().encode(TemplateArchive(schemaVersion:1,template:t));guard bytes.count<=Self.limit else { throw BookError.limit("template export") };return bytes
    }
    public func importArchive(_ data:Data,confirmFont:Bool=false) throws -> TemplateRevision {
        guard data.count<=Self.limit else { throw BookError.limit("template import") }
        let a=try JSONDecoder().decode(TemplateArchive.self,from:data);guard a.schemaVersion==1 else { throw BookError.unsupported("template schema") }
        let r=a.template.recipe
        return try save(name:a.template.name,kind:a.template.kind,recipe:r)
    }
}
