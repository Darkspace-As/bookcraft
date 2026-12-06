import Foundation

public struct ProjectDraft: Codable, Sendable, Identifiable {
    public let id: UUID
    public let filename: String
    public let format: String
    public var title: String
    public var author: String
    public var encoding: TextEncoding?
    public var textOverride: String?
    public var plan: TextPlan?
    public var design: BookDesign?
    public var preferredOutput: BookFormat? = nil
    public var templateID: UUID? = nil
    public var templateRevision: Int? = nil
    public var modified: Date
}

public struct ProjectStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root=root }
    private var fm: FileManager { .default }
    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString,isDirectory:true) }
    private func manifest(_ id: UUID) -> URL { folder(id).appendingPathComponent("draft.json") }
    private func source(_ d: ProjectDraft) throws -> URL {
        guard let f=BookFormat(rawValue:d.format) else { throw BookError.invalid("project format") }
        return folder(d.id).appendingPathComponent("source.\(f.rawValue)")
    }
    public func list() throws -> [ProjectDraft] {
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        return try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).compactMap { url in
            guard let id=UUID(uuidString:url.lastPathComponent) else { return nil }
            return try read(id)
        }.sorted { $0.modified > $1.modified }
    }
    public func read(_ id: UUID) throws -> ProjectDraft {
        let d=try JSONDecoder().decode(ProjectDraft.self,from:Data(contentsOf:manifest(id)))
        guard d.id==id, fm.fileExists(atPath:try source(d).path) else { throw BookError.invalid("project snapshot") }
        return d
    }
    public func importFile(_ url: URL, encoding: TextEncoding? = nil) throws -> ProjectDraft {
        let book=try BookEngine.load(url,encoding:encoding)
        let d=ProjectDraft(id:UUID(),filename:url.lastPathComponent,format:book.format.rawValue,title:book.title,author:book.author,encoding:encoding,textOverride:nil,plan:nil,design:nil,modified:Date())
        try fm.createDirectory(at:folder(d.id),withIntermediateDirectories:true)
        do { try book.source.write(to:source(d),options:.withoutOverwriting); try write(d); return d }
        catch { try? fm.removeItem(at:folder(d.id)); throw error }
    }
    private func write(_ d:ProjectDraft) throws {
        let data=try JSONEncoder().encode(d)
        guard data.count<=96*1024*1024 else { throw BookError.limit("project draft") }
        try data.write(to:manifest(d.id),options:.atomic)
    }
    public func save(_ draft: ProjectDraft) throws -> ProjectDraft {
        let old=try read(draft.id)
        guard old.filename==draft.filename, old.format==draft.format, old.encoding==draft.encoding else { throw BookError.invalid("immutable source metadata") }
        let candidate=try book(draft)
        if let design=draft.design { _=try BookEngine.export(candidate,as:.epub,design:design) }
        var d=draft; d.modified=Date(); try write(d); return d
    }
    public func book(_ d: ProjectDraft) throws -> Book {
        let url=try source(d)
        guard let f=BookFormat(rawValue:d.format), (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=ZIP.totalLimit else { throw BookError.limit("snapshot size") }
        let original=try BookEngine.parse(Data(contentsOf:url),format:f,title:(d.filename as NSString).deletingPathExtension,encoding:d.encoding)
        guard !d.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, d.title.utf8.count<=4096,d.author.utf8.count<=4096 else { throw BookError.invalid("book metadata") }
        if original.format == .epub {
            guard d.textOverride==nil,d.plan==nil,d.title==original.title,d.author==original.author else { throw BookError.unsupported("EPUB content editing deferred") }
            return original
        }
        let text=d.textOverride ?? original.chapters.map(\.text).joined(separator:"\n")
        guard text.utf8.count<=ZIP.entryLimit,!text.contains("\0") else { throw BookError.limit("draft text") }
        let base=Book(title:d.title,author:d.author,chapters:[Chapter(title:d.title,text:text)],format:.txt,source:original.source,resources:[:])
        return try d.plan.map { try TextTransform.preview(base,plan:$0).accept(confirmChanges:true) } ?? base
    }
    public func previewPlan(_ d:ProjectDraft,plan:TextPlan) throws -> TextPreview {
        var base=d; base.plan=nil
        return try TextTransform.preview(book(base),plan:plan)
    }
    public func confirmPlan(_ d:ProjectDraft,plan:TextPlan,confirm:Bool) throws -> ProjectDraft {
        let p=try previewPlan(d,plan:plan); _=try p.accept(confirmChanges:confirm)
        var updated=d; updated.plan=plan; return try save(updated)
    }
    public func export(_ d: ProjectDraft,format:BookFormat,allowLossy:Bool=false) throws -> URL {
        let out=root.appendingPathComponent("Exports",isDirectory:true).appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:out,withIntermediateDirectories:true)
        let raw=d.title.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) || "/\\:".unicodeScalars.contains($0) ? "_" : String($0) }.joined()
        let name=String(raw.prefix(60)).trimmingCharacters(in:.whitespacesAndNewlines)
        let target=out.appendingPathComponent(name.isEmpty || name=="." || name==".." ? "BookCraft" : name).appendingPathExtension(format.rawValue)
        do { try BookEngine.save(book(d),to:target,protecting:source(d),allowLossy:allowLossy,design:format == .epub ? d.design : nil); return target }
        catch { try? fm.removeItem(at:out); throw error }
    }
    // Freeze a saved project into an independent job store; neither draft nor source is edited.
    func freeze(_ draft:ProjectDraft,into destination:ProjectStore,limit:Int) throws -> Int {
        let sourceURL=try source(draft),data=try AutomationQueue.readBounded(sourceURL,limit:min(ZIP.totalLimit,limit))
        let manifestData=try JSONEncoder().encode(draft)
        guard data.count+manifestData.count<=limit,manifestData.count<=96*1024*1024 else {throw BookError.limit("project snapshot")}
        let folder=destination.folder(draft.id);guard !fm.fileExists(atPath:folder.path) else {throw BookError.conflict}
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        do {try data.write(to:destination.source(draft),options:.withoutOverwriting);try destination.write(draft);return data.count+manifestData.count}
        catch {try? fm.removeItem(at:folder);throw error}
    }
    public func delete(_ id: UUID) throws { _=try read(id); try fm.removeItem(at:folder(id)) }
}
