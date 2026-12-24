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
    public var editorHistory: EditorHistory? = nil
    public var imported:Date? = nil
    public var wordCount:Int? = nil
    public var details:BookDetails? = nil
    public var metadataRecognitionVersion:Int? = nil
    public var origins:[String:FieldOrigin]?
    public var useAuthorFilename:Bool?
    public var localCreated:Date?,localModified:Date?
    public var includeDetails:Bool? = nil
    public var effectiveDesign:BookDesign? {
        var resolved=design
        if origins?.values.contains(where:{!$0.manual})==true {
            if resolved==nil{resolved=BookDesign()}
            resolved?.publicationDetails=details
        }
        if resolved?.frontPages?.contains(where:{$0.blocks != nil})==true || resolved?.infoPage?.items != nil{resolved?.frontDetails=details}
        guard includeDetails==true else{return resolved}
        var d=resolved ?? BookDesign(),info=d.infoPage ?? InfoPage()
        info.details=details;info.showWordCount=true;d.infoPage=info;return d
    }
    public var revision:UUID? = nil
    public var modified: Date
}

/// Lightweight, rebuildable catalog data. No original text, images, fonts, plans or edit history.
public struct ProjectSummary:Codable,Sendable,Identifiable {
    public let id:UUID,filename:String,format:String,title:String,author:String
    public let modified:Date,imported:Date?,wordCount:Int?,details:BookDetails?
    public let needsDraftForCover:Bool
    public init(_ d:ProjectDraft){
        id=d.id;filename=d.filename;format=d.format;title=d.title;author=d.author;modified=d.modified;imported=d.imported;wordCount=d.wordCount
        var info=d.details;info?.synopsis="";info?.review="";info?.characters="";details=info
        needsDraftForCover=d.design?.coverImage != nil || (d.editorHistory?.cursor ?? 0)>0
    }
}
public struct SummaryInventory:Sendable{
    public let projects:[ProjectSummary],unreadable:[UUID]
}
/// Serializes interactive project operations and recovery writes off the main actor.
/// Queue jobs continue to use isolated frozen stores.
public actor ProjectIOCoordinator{
    private let store:ProjectStore
    public init(store:ProjectStore){self.store=store}
    public func run<T:Sendable>(_ operation:@Sendable (ProjectStore)throws->T)throws->T{
        try Task.checkCancellation()
        return try operation(store)
    }
}
public struct PreparedEPUB:Sendable {
    public let snapshot:ProjectDraft,publication:IndexedPublication,url:URL,report:ResourceAuditReport
    let digest:String
    public func materializedBook()throws->Book{try publication.materialize()}
    let sourceWordCount:Int
}
public struct ProjectInventory:Sendable {
    public let projects:[ProjectDraft], unreadable:[UUID]
}
public struct ProjectStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root=root }
    private var fm: FileManager { .default }
    private func locked<T>(_ id:UUID,_ operation:()throws->T)rethrows->T{try ProjectLocks.shared.run(root:root,id:id,operation)}
    private func blobs(_ id:UUID)->ProjectBlobStore{ProjectBlobStore(root:folder(id).appendingPathComponent("Assets-v1",isDirectory:true))}
    private func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString,isDirectory:true) }
    private func manifest(_ id: UUID) -> URL { folder(id).appendingPathComponent("draft.json") }
    func source(_ d: ProjectDraft) throws -> URL {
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
    public func inventory() throws -> ProjectInventory {
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var valid=[ProjectDraft](),invalid=[UUID]()
        for url in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) {
            guard let id=UUID(uuidString:url.lastPathComponent) else {continue}
            do {valid.append(try read(id))}catch {invalid.append(id)}
        }
        return ProjectInventory(projects:valid.sorted{$0.modified>$1.modified},unreadable:invalid.sorted{$0.uuidString<$1.uuidString})
    }
    private struct SummaryCache:Codable {
        let fileSize:Int,fileModified:Date,summary:ProjectSummary
    }
    private func summaryURL(_ id:UUID)->URL{folder(id).appendingPathComponent("summary-v1.json")}
    private func stamp(_ id:UUID)throws->(Int,Date){
        let info=try manifest(id).resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey])
        guard let size=info.fileSize,let modified=info.contentModificationDate,size<=96*1024*1024 else{throw BookError.invalid("project manifest")}
        return (size,modified)
    }
    private func cacheSummary(_ d:ProjectDraft)throws{
        let (size,modified)=try stamp(d.id)
        let data=try JSONEncoder().encode(SummaryCache(fileSize:size,fileModified:modified,summary:ProjectSummary(d)))
        guard data.count<=1024*1024 else{throw BookError.limit("project summary")}
        try data.write(to:summaryURL(d.id),options:.atomic)
    }
    public func summary(_ id:UUID)throws->ProjectSummary{try locked(id){try summaryUnlocked(id)}}
    private func summaryUnlocked(_ id:UUID)throws->ProjectSummary{
        let (size,modified)=try stamp(id)
        if let bytes=try? AutomationQueue.readBounded(summaryURL(id),limit:1024*1024),
           let cached=try? JSONDecoder().decode(SummaryCache.self,from:bytes),
           cached.fileSize==size,cached.fileModified==modified,cached.summary.id==id,
           let format=BookFormat(rawValue:cached.summary.format),
           fm.fileExists(atPath:folder(id).appendingPathComponent("source."+format.rawValue).path){return cached.summary}
        let d=try read(id);try? cacheSummary(d);return ProjectSummary(d)
    }
    public func summaryInventory()throws->SummaryInventory{
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        var valid=[ProjectSummary](),invalid=[UUID]()
        for url in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil){
            try Task.checkCancellation()
            guard let id=UUID(uuidString:url.lastPathComponent)else{continue}
            do{valid.append(try summary(id))}catch{invalid.append(id)}
        }
        return SummaryInventory(projects:valid.sorted{$0.modified>$1.modified},unreadable:invalid.sorted{$0.uuidString<$1.uuidString})
    }
    public func read(_ id:UUID)throws->ProjectDraft{try locked(id){try readUnlocked(id)}}
    private func readUnlocked(_ id: UUID) throws -> ProjectDraft {
        let bytes=try AutomationQueue.readBounded(manifest(id),limit:96*1024*1024)
        let d=try blobs(id).decode(bytes).draft
        guard d.id==id, fm.fileExists(atPath:try source(d).path) else { throw BookError.invalid("project snapshot") }
        return d
    }
    public func importFile(_ url: URL, encoding: TextEncoding? = nil) throws -> ProjectDraft {
        try importFile(url, encoding: encoding, buildReadingIndex: true)
    }
    func importFile(_ url: URL, encoding: TextEncoding?, buildReadingIndex: Bool) throws -> ProjectDraft {
        guard let format=BookFormat(rawValue:url.pathExtension.lowercased())else{throw BookError.unsupported("extension")}
        let fallback=url.deletingPathExtension().lastPathComponent
        var d=ProjectDraft(id:UUID(),filename:url.lastPathComponent,format:format.rawValue,title:fallback,author:"",encoding:encoding,textOverride:nil,plan:nil,design:nil,modified:Date())
        try fm.createDirectory(at:folder(d.id),withIntermediateDirectories:true)
        do{
            let snapshot=try source(d)
            try ImportFileAccess.copy(url,to:snapshot,limit:format == .txt ? ZIP.entryLimit:ZIP.totalLimit)
            if format == .epub{
                let p=try IndexedPublication.build(ZIP.index(file:source(d)),title:fallback,verifyAll:true)
                d.title=p.title;d.author=p.author;d.wordCount=p.wordCount;d.details=p.details
            }else{
                let b=try BookEngine.parse(AutomationQueue.readBounded(snapshot,limit:ZIP.entryLimit),format:.txt,title:fallback,encoding:encoding)
                d.title=b.title;d.author=b.author;d.wordCount=b.wordCount;d.details=b.details
                // Optional read acceleration must never prevent a valid import.
                if buildReadingIndex { _ = try? VisualTextIndex.create(d, source: snapshot, book: b) }
                try Task.checkCancellation()
            }
            if let attrs=try? url.resourceValues(forKeys:[.creationDateKey,.contentModificationDateKey]){
                d.localCreated=attrs.creationDate;d.localModified=attrs.contentModificationDate
            }
            if d.details?.isbn==nil,let legacy=d.details?.bookID,legacy.lowercased().hasPrefix("urn:isbn:"){d.details?.isbn=Bibliography.isbn(legacy)}
            d.metadataRecognitionVersion=1;d.imported=d.modified;d.revision=UUID();try write(d);return d
        }
        catch { try? fm.removeItem(at:folder(d.id)); throw error }
    }
    private func write(_ d:ProjectDraft) throws {
        let data=try blobs(d.id).encode(d)
        try data.write(to:manifest(d.id),options:.atomic)
        try? cacheSummary(d)
    }
    private func recoveryURL(_ id:UUID) -> URL { folder(id).appendingPathComponent("recovery.json") }
    /// A checkpoint is not a committed project; it may contain temporarily invalid form values.
    public func checkpoint(_ draft:ProjectDraft)throws{try locked(draft.id){try checkpointUnlocked(draft)}}
    private func checkpointUnlocked(_ draft:ProjectDraft) throws {
        let current=try read(draft.id)
        guard current.modified==draft.modified,current.revision==draft.revision,current.filename==draft.filename,current.format==draft.format,current.encoding==draft.encoding else {throw BookError.conflict}
        let data=try blobs(draft.id).encode(draft)
        try data.write(to:recoveryURL(draft.id),options:.atomic)
    }
    public func recovery(_ id:UUID)throws->ProjectDraft?{try locked(id){try recoveryUnlocked(id)}}
    private func recoveryUnlocked(_ id:UUID) throws -> ProjectDraft? {
        let current=try read(id),url=recoveryURL(id)
        guard fm.fileExists(atPath:url.path) else {return nil}
        let d=try blobs(id).decode(AutomationQueue.readBounded(url,limit:96*1024*1024)).draft
        guard d.id==id,d.filename==current.filename,d.format==current.format,d.encoding==current.encoding else {throw BookError.invalid("recovery identity")}
        guard d.modified==current.modified,d.revision==current.revision else {return nil}
        return d
    }
    public func discardRecovery(_ id:UUID)throws{try locked(id){try discardRecoveryUnlocked(id)}}
    private func discardRecoveryUnlocked(_ id:UUID) throws {
        _=try read(id);let url=recoveryURL(id)
        if fm.fileExists(atPath:url.path) {try fm.removeItem(at:url)}
    }
    public func save(_ draft: ProjectDraft) throws -> ProjectDraft {try locked(draft.id){try commit(draft,prepared:nil)}}
    private func commit(_ draft:ProjectDraft,prepared:PreparedEPUB?,restoring:Bool=false)throws->ProjectDraft {
        let old=try read(draft.id)
        guard old.filename==draft.filename, old.format==draft.format, old.encoding==draft.encoding else { throw BookError.invalid("immutable source metadata") }
        if !restoring,old.editorHistory?.operations.isEmpty == false,draft.editorHistory?.operations.isEmpty == false {
            let encoder=ProjectBlobStore.comparisonEncoder();guard old.textOverride==draft.textOverride,try encoder.encode(old.plan)==encoder.encode(draft.plan) else {throw BookError.invalid("undo edits before changing base text or plan")}
        }
        guard old.modified==draft.modified,old.revision==draft.revision else {throw BookError.conflict}
        try draft.details?.validate()
        let encoder=ProjectBlobStore.comparisonEncoder()
        if prepared==nil,try encoder.encode(old)==encoder.encode(draft){
            if try ProjectBlobStore.schema(AutomationQueue.readBounded(manifest(draft.id),limit:96*1024*1024))==1{try write(old)}
            try? discardRecovery(draft.id);return old
        }
        let count:Int
        if let prepared {
            let e=ProjectBlobStore.comparisonEncoder()
            guard try e.encode(prepared.snapshot)==e.encode(draft),
                  try ContentDigest.sha256(AutomationQueue.readBounded(prepared.url,limit:ZIP.totalLimit))==prepared.digest else{throw BookError.conflict}
            count=prepared.sourceWordCount
        }else if let cached=old.wordCount,old.title==draft.title,old.author==draft.author,old.textOverride==draft.textOverride,
                 try encoder.encode(old.plan)==encoder.encode(draft.plan),
                 try encoder.encode(old.editorHistory)==encoder.encode(draft.editorHistory),
                 try encoder.encode(old.effectiveDesign)==encoder.encode(draft.effectiveDesign){
            // No export-relevant changes (e.g. reading status, tags, preferred output).
            count=cached
        }else{
            count=try validateOutput(draft)
        }
        var d=draft; d.imported=old.imported ?? old.modified;d.wordCount=count;d.modified=Date();d.revision=UUID(); try write(d); try? discardRecovery(d.id); return d
    }
    /// Only unchanged EPUB content can use the original archive directly.
    public func indexedPublication(_ d:ProjectDraft)throws->IndexedPublication?{
        guard d.format=="epub",d.textOverride==nil,d.plan==nil,(d.editorHistory?.cursor ?? 0)==0 else{return nil}
        let p=try IndexedPublication.build(ZIP.index(file:source(d)),title:(d.filename as NSString).deletingPathExtension,verifyAll:false)
        guard p.title==d.title,p.author==d.author else{throw BookError.unsupported("use professional metadata editor")}
        return p
    }
    public func book(_ d: ProjectDraft) throws -> Book {
        let url=try source(d)
        guard let f=BookFormat(rawValue:d.format), (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=ZIP.totalLimit else { throw BookError.limit("snapshot size") }
        let original=try BookEngine.parse(AutomationQueue.readBounded(url,limit:ZIP.totalLimit),format:f,title:(d.filename as NSString).deletingPathExtension,encoding:d.encoding)
        guard !d.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, d.title.utf8.count<=4096,d.author.utf8.count<=4096 else { throw BookError.invalid("book metadata") }
        if original.format == .epub {
            guard d.textOverride==nil,d.plan==nil else { throw BookError.unsupported("EPUB content editing deferred") }
            let edited=try d.editorHistory.map { try ProfessionalEditor.apply(original,history:$0) } ?? original
            guard d.title==edited.title,d.author==edited.author else {throw BookError.unsupported("use professional metadata editor")}
            return edited
        }
        let text=d.textOverride ?? original.chapters.map(\.text).joined(separator:"\n")
        guard text.utf8.count<=ZIP.entryLimit,!text.contains("\0") else { throw BookError.limit("draft text") }
        let base=Book(title:d.title,author:d.author,chapters:[Chapter(title:d.title,text:text)],format:.txt,source:original.source,resources:[:],details:d.details ?? original.details)
        let arranged=try d.plan.map { try TextTransform.preview(base,plan:$0).accept(confirmChanges:true) } ?? base
        return try d.editorHistory.map {try ProfessionalEditor.apply(arranged,history:$0)} ?? arranged
    }
    // Source-level editor must not silently flatten already recognized chapters.
    public func editableText(_ d:ProjectDraft) throws -> String {
        guard d.format=="txt",d.editorHistory?.operations.isEmpty != false else {throw BookError.unsupported("source text editor requires TXT without professional history")}
        if let text=d.textOverride {return text}
        return try TextImport.decode(AutomationQueue.readBounded(source(d),limit:ZIP.entryLimit),encoding:d.encoding).text
    }
    public func previewPlan(_ d:ProjectDraft,plan:TextPlan) throws -> TextPreview {
        guard d.editorHistory?.operations.isEmpty != false else {throw BookError.invalid("undo professional edits before changing text plan")}
        var base=d; base.plan=nil
        return try TextTransform.preview(book(base),plan:plan)
    }
    public func confirmPlan(_ d:ProjectDraft,plan:TextPlan,confirm:Bool) throws -> ProjectDraft {
        let p=try previewPlan(d,plan:plan); _=try p.accept(confirmChanges:confirm)
        var updated=d; updated.plan=plan; return try save(updated)
    }
    /// One artifact for preview, resource inspection and sharing; immutable draft snapshot.
    public func prepareEPUB(_ draft:ProjectDraft)throws->PreparedEPUB{
        try prepareEPUB(draft,lease:nil)
    }
    func prepareEPUB(_ draft:ProjectDraft,lease:PreviewArchiveLease?)throws->PreparedEPUB{
        try draft.details?.validate()
        let url=try lease?.directory.appendingPathComponent("after.epub") ?? outputURL(draft,format:.epub)
        do{
            let count=try writeEPUB(draft,to:url)
            let publication=try lease?.open("after.epub",title:draft.title,verifyAll:true) ?? IndexedPublication.open(url,verifyAll:true)
            let report=(try? ResourceAudit.inspect(publication)) ?? ResourceAuditReport(totalBytes:publication.resourcePaths.reduce(0){$0+(publication.resourceSize(at:$1) ?? 0)},references:0,missing:[],unlisted:[],candidates:[],limitations:["资源报告无法完整生成；请独立检查成品。"])
            return PreparedEPUB(snapshot:draft,publication:publication,url:url,report:report,digest:ContentDigest.sha256(publication.archive.data),sourceWordCount:count)
        }catch{if lease==nil {try? fm.removeItem(at:url.deletingLastPathComponent())};throw error}
    }
    public func savePrepared(_ prepared:PreparedEPUB,for draft:ProjectDraft)throws->ProjectDraft{
        try locked(draft.id){try commit(draft,prepared:prepared)}
    }
    private func outputURL(_ d:ProjectDraft,format:BookFormat)throws->URL{
        let out=root.appendingPathComponent("Exports",isDirectory:true).appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:out,withIntermediateDirectories:true)
        let target=out.appendingPathComponent(d.outputStem).appendingPathExtension(format.rawValue)
        return target
    }
    /// A validated staged output, without committing a draft. Used for preparation and batch workers.
    @discardableResult func writeEPUB(_ d:ProjectDraft,to destination:URL)throws->Int{
        try d.details?.validate()
        guard destination.standardizedFileURL.resolvingSymlinksInPath() != (try source(d)).standardizedFileURL.resolvingSymlinksInPath(),!fm.fileExists(atPath:destination.path)else{throw BookError.conflict}
        if let indexed=try indexedPublication(d){
            if let design=d.effectiveDesign{try DesignEngine.save(indexed,to:destination,design:design)}
            else{try indexed.archive.verifyAll();try AtomicOutput.write(to:destination){try $0.write(contentsOf:indexed.archive.data)}}
            return indexed.wordCount
        }
        if ProfessionalEditor.supportsDiskHistory(d.editorHistory),d.format=="epub"{
            return try withDiskEditedEPUB(d){publication in
                guard publication.title==d.title,publication.author==d.author else{throw BookError.unsupported("use professional metadata editor")}
                if let design=d.effectiveDesign{try DesignEngine.save(publication,to:destination,design:design)}
                else{try AtomicOutput.write(to:destination){try $0.write(contentsOf:publication.archive.data)}}
                return publication.wordCount
            }
        }
        let candidate=try book(d)
        try BookEngine.save(candidate,to:destination,protecting:source(d),design:d.effectiveDesign)
        return candidate.wordCount
    }
    /// Content-only index; never adds design pages to editable chapter coordinates.
    func withVisualPublication<T>(_ d: ProjectDraft, _ action: (IndexedPublication) throws -> T) throws -> T {
        if let indexed = try indexedPublication(d) { return try action(indexed) }
        guard ProfessionalEditor.supportsDiskHistory(d.editorHistory) else { throw BookError.unsupported("visual EPUB history") }
        return try withDiskEditedEPUB(d) { publication in
            guard publication.title == d.title, publication.author == d.author else {
                throw BookError.unsupported("use professional metadata editor")
            }
            return try action(publication)
        }
    }
    private func withDiskEditedEPUB<T>(_ d:ProjectDraft,_ action:(IndexedPublication)throws->T)throws->T{
        guard d.format=="epub",d.textOverride==nil,d.plan==nil,let history=d.editorHistory else{throw BookError.unsupported("EPUB draft text plan")}
        let original=try IndexedPublication.build(ZIP.index(file:source(d)),title:(d.filename as NSString).deletingPathExtension,verifyAll:false)
        let lease = try PreviewArchiveLease(prefix: "BookCraft-edit-")
        let candidate = lease.directory.appendingPathComponent("edited.epub")
        try ProfessionalEditor.saveDisk(original,history:history,to:candidate)
        let publication = try lease.open("edited.epub", title: "Untitled", verifyAll: false)
        return try action(publication)
    }
    func validateOutput(_ draft:ProjectDraft)throws->Int{
        if draft.effectiveDesign==nil{
            if let indexed=try indexedPublication(draft){return indexed.wordCount}
            if draft.format=="epub",ProfessionalEditor.supportsDiskHistory(draft.editorHistory){
                return try withDiskEditedEPUB(draft){publication in
                    guard publication.title==draft.title,publication.author==draft.author else{throw BookError.unsupported("use professional metadata editor")}
                    return publication.wordCount
                }
            }
            return try book(draft).wordCount
        }
        let dir=fm.temporaryDirectory.appendingPathComponent("BookCraft-validate-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true);defer{try? fm.removeItem(at:dir)}
        return try writeEPUB(draft,to:dir.appendingPathComponent("validation.epub"))
    }
    public func export(_ d:ProjectDraft,format:BookFormat,allowLossy:Bool=false)throws->URL{
        let target=try outputURL(d,format:format),out=target.deletingLastPathComponent()
        do {if format == .epub{try writeEPUB(d,to:target)}else{try BookEngine.save(book(d),to:target,protecting:source(d),allowLossy:allowLossy)};return target}
        catch { try? fm.removeItem(at:out); throw error }
    }
    // Freeze a saved project into an independent job store; neither draft nor source is edited.
    func freeze(_ draft:ProjectDraft,into destination:ProjectStore,limit:Int)throws->Int{try locked(draft.id){try freezeUnlocked(draft,into:destination,limit:limit)}}
    private func freezeUnlocked(_ draft:ProjectDraft,into destination:ProjectStore,limit:Int) throws -> Int {
        let current=try read(draft.id);guard current.modified==draft.modified,current.revision==draft.revision else{throw BookError.conflict}
        let sourceURL=try source(draft)
        let manifestData=try JSONEncoder().encode(draft)
        guard manifestData.count<=limit,manifestData.count<=96*1024*1024 else {throw BookError.limit("project snapshot")}
        let folder=destination.folder(draft.id);guard !fm.fileExists(atPath:folder.path) else {throw BookError.conflict}
        try fm.createDirectory(at:folder,withIntermediateDirectories:true)
        do {
            let bytes=try ImportFileAccess.copyLocal(sourceURL,to:destination.source(draft),limit:min(ZIP.totalLimit,limit-manifestData.count))
            try destination.write(draft);return bytes+manifestData.count
        }
        catch {try? fm.removeItem(at:folder);throw error}
    }
    public func edit(_ draft:ProjectDraft,operation:EditorOperation) throws -> ProjectDraft {
        try edit(draft,operations:[operation])
    }
    /// Stage a sequence against one immutable base; no partial draft is returned on failure.
    /// Existing per-operation undo/redo semantics are preserved.
    public func edit(_ draft:ProjectDraft,operations:[EditorOperation])throws->ProjectDraft{
        let staged = try appendingHistory(draft, operations: operations)
        let resolved = try resolveEdit(staged)
        try Task.checkCancellation()
        return resolved
    }

    private func appendingHistory(_ draft: ProjectDraft, operations: [EditorOperation]) throws -> ProjectDraft {
        try Task.checkCancellation()
        var d=draft,h=d.editorHistory ?? EditorHistory()
        guard (0...h.operations.count).contains(h.cursor) else{throw BookError.invalid("history cursor")}
        guard !operations.isEmpty,operations.count<=32-h.cursor else{throw BookError.limit("edit transaction")}
        var ids=try h.resolvedIDs(project:draft.id)
        guard ids.count==h.operations.count,Set(ids).count==ids.count else{throw BookError.invalid("history operation identity")}
        ids=Array(ids.prefix(h.cursor));ids.append(contentsOf:operations.map{_ in UUID()});h.operationIDs=ids
        h.operations=Array(h.operations.prefix(h.cursor));h.operations.append(contentsOf:operations);h.cursor=h.operations.count;d.editorHistory=h
        return d
    }

    /// This book was loaded for the same preview, including its active history.
    /// Check the whole persisted history, then validate only the new suffix on
    /// that immutable value. No snapshot or cache survives the preview call.
    func stageRefinement(_ draft: ProjectDraft, on original: Book, operations: [EditorOperation]) throws -> ProjectDraft {
        guard original.format == .txt else { return try edit(draft, operations: operations) }
        let staged = try appendingHistory(draft, operations: operations)
        guard let history = staged.editorHistory else { throw BookError.invalid("missing edit history") }
        try ProfessionalEditor.validateHistory(history)
        var suffix = EditorHistory()
        suffix.operations = operations
        suffix.cursor = operations.count
        _ = try ProfessionalEditor.apply(original, history: suffix)
        try Task.checkCancellation()
        return staged
    }

    /// Validate and commit a sequence under the existing project revision lock.
    /// Failure leaves the previous manifest/source intact; assets may be reclaimed by explicit cleanup.
    public func commitEdits(_ draft:ProjectDraft,operations:[EditorOperation])throws->ProjectDraft{
        try locked(draft.id){
            let current=try read(draft.id)
            guard current.modified==draft.modified,current.revision==draft.revision else{throw BookError.conflict}
            let staged=try edit(draft,operations:operations)
            return try commit(staged,prepared:nil)
        }
    }
    /// Logical chapter identities are scoped to this project and its unchanged base text/plan.
    /// Merged IDs are lineage aliases, not exact paragraph/anchor destinations.
    public func chapterIdentities(_ draft:ProjectDraft)throws->[ChapterIdentity]{
        var base=draft;base.editorHistory=nil
        let keys:[String]
        if draft.format=="epub"{
            let original=try IndexedPublication.build(ZIP.index(file:source(draft)),title:(draft.filename as NSString).deletingPathExtension,verifyAll:false)
            keys=try original.outline().documents.map(\.id)
        }else{
            let original=try book(base)
            keys=original.chapters.indices.map{String($0)}
        }
        return try (draft.editorHistory ?? EditorHistory()).chapterIdentities(project:draft.id,base:keys)
    }
    public func undoEdit(_ draft:ProjectDraft,redo:Bool=false) throws -> ProjectDraft {
        var d=draft;guard var h=d.editorHistory else {throw BookError.invalid("no history")};let next=h.cursor+(redo ? 1 : -1);guard (0...h.operations.count).contains(next) else {throw BookError.invalid("history boundary")};h.cursor=next;d.editorHistory=h;return try resolveEdit(d)
    }
    private func resolveEdit(_ draft:ProjectDraft) throws -> ProjectDraft {
        var d=draft
        if d.format=="epub",ProfessionalEditor.supportsDiskHistory(d.editorHistory){
            let metadata=try withDiskEditedEPUB(d){($0.title,$0.author)}
            d.title=metadata.0;d.author=metadata.1;return d
        }
        if d.format=="epub" {guard d.textOverride==nil,d.plan==nil else {throw BookError.unsupported("EPUB draft text plan")};let original=try BookEngine.load(source(d));let edited=try ProfessionalEditor.apply(original,history:d.editorHistory ?? EditorHistory());d.title=edited.title;d.author=edited.author;return d}
        _=try book(d);return d
    }
    public func delete(_ id: UUID) throws {try locked(id){_=try read(id);try fm.removeItem(at:folder(id))}}
}

extension ProjectStore {
    /// Read only a declared cover, never infer a random illustration. Does not change the original archive.
    /// Fill missing source fields for previously imported projects; never overwrite user values.
    public func recognizeMissingMetadata(_ draft:ProjectDraft,force:Bool=false)throws->ProjectDraft{
        guard force || draft.metadataRecognitionVersion==nil else{return draft}
        var next=draft
        let sourceDetails:BookDetails?
        if draft.format=="epub"{
            let p=try IndexedPublication.build(ZIP.index(file:source(draft)),title:(draft.filename as NSString).deletingPathExtension,verifyAll:false)
            sourceDetails=p.details
            if (next.editorHistory?.cursor ?? 0)==0{
                if next.author.isEmpty{next.author=p.author}
                if next.title==(draft.filename as NSString).deletingPathExtension{next.title=p.title}
            }
        }else{
            let b=try BookEngine.parse(AutomationQueue.readBounded(source(draft),limit:ZIP.entryLimit),format:.txt,title:(draft.filename as NSString).deletingPathExtension,encoding:draft.encoding)
            sourceDetails=b.details
            if next.author.isEmpty{next.author=b.author}
            if next.title==(draft.filename as NSString).deletingPathExtension{next.title=b.title}
        }
        var details=next.details ?? BookDetails()
        if let sourceDetails{details.fillMissing(from:sourceDetails)}
        next.details=details;next.metadataRecognitionVersion=1
        return next
    }
    public func frontPageContext(_ draft:ProjectDraft,cover:Data?=nil)throws->FrontPageContext{
        let d=try recognizeMissingMetadata(draft)
        let image=try cover ?? coverData(d)
        if let indexed=try indexedPublication(d){
            return FrontPageContext(title:d.title,author:d.author,details:d.details ?? indexed.details ?? BookDetails(),wordCount:indexed.wordCount,cover:image,chapterCount:indexed.documentCount)
        }
        let b=try book(d)
        return FrontPageContext(title:d.title,author:d.author,details:d.details ?? b.details ?? BookDetails(),wordCount:b.wordCount,cover:image,chapterCount:b.recognizedChapterCount)
    }
    public func coverData(_ d:ProjectDraft)throws->Data? {
        if let cover=d.design?.coverImage {return cover.count<=16*1024*1024 ? cover:nil}
        guard d.format=="epub" else{return nil}
        if let h=d.editorHistory,h.cursor>0{return try Self.declaredCover(in:book(d).resources,allowNamedFallback:true)}
        return try indexedCover(source(d))
    }
    public func coverData(_ summary:ProjectSummary)throws->Data?{
        if summary.needsDraftForCover{return try coverData(read(summary.id))}
        guard summary.format=="epub" else{return nil}
        return try indexedCover(folder(summary.id).appendingPathComponent("source.epub"))
    }
    private func indexedCover(_ url:URL)throws->Data?{
        let archive=try ZIP.index(file:url)
        return try Self.declaredCover(allowNamedFallback:true){path,limit in
            guard let entry=archive.entries[path],entry.size<=limit else{return nil}
            return try archive.resource(path,limit:limit)
        }
    }
    static func declaredCover(in files:[String:Data],allowNamedFallback:Bool=false)throws->Data?{
        try declaredCover(allowNamedFallback:allowNamedFallback){path,limit in guard let data=files[path],data.count<=limit else{return nil};return data}
    }
    static func declaredCover(allowNamedFallback:Bool=false,read:(String,Int)throws->Data?)throws->Data?{
        guard let container=try read("META-INF/container.xml",2*1024*1024),let opf=try XMLReader.parse(container).all("rootfile").first?.attrs["full-path"],ZIP.safe(opf),let raw=try read(opf,2*1024*1024)else{return nil}
        let package=try XMLReader.parse(raw,file:opf)
        let items=package.children.first(where:{$0.name=="manifest"})?.children.filter{$0.name=="item"} ?? []
        let types:Set<String>=["image/png","image/jpeg","image/gif","image/webp","image/bmp","image/tiff"]
        func image(_ item:XMLNode)throws->Data? {
            guard let media=item.attrs["media-type"],types.contains(media),let href=item.attrs["href"],let path=try? BookEngine.path(href,relativeTo:opf),let data=try read(path,16*1024*1024),!data.isEmpty else{return nil}
            return data
        }
        for item in items where (item.attrs["properties"] ?? "").split(whereSeparator:{$0.isWhitespace}).contains("cover-image") {
            if let data=try image(item){return data}
        }
        for meta in package.children.first(where:{$0.name=="metadata"})?.all("meta") ?? [] where meta.attrs["name"]=="cover" {
            if let id=meta.attrs["content"],let item=items.first(where:{$0.attrs["id"]==id}),let data=try image(item){return data}
        }
        // Older books may point to a cover XHTML document in the OPF guide.
        for reference in package.children.first(where:{$0.name=="guide"})?.children ?? [] where reference.attrs["type"]=="cover" {
            guard let href=reference.attrs["href"],let base=href.components(separatedBy:"#").first,!base.isEmpty,let path=try? BookEngine.path(base,relativeTo:opf) else{continue}
            func imageAt(_ target:String)throws->Data? {
                for item in items {
                    if let href=item.attrs["href"],(try? BookEngine.path(href,relativeTo:opf))==target,let data=try image(item){return data}
                };return nil
            }
            if let data=try imageAt(path){return data}
            guard let doc=try read(path,2*1024*1024),let root=try? XMLReader.parse(doc,file:path) else{continue}
            let images=root.all("img")+root.all("image")
            if images.count==1,let node=images.first,let href=node.attrs["src"] ?? node.attrs["xlink:href"] ?? node.attrs["href"],let target=try? BookEngine.path(href,relativeTo:path),let data=try imageAt(target){return data}
        }
        if allowNamedFallback{
            let names:Set<String>=["cover","frontcover","front-cover","封面"]
            let candidates=items.filter{item in
                guard let href=item.attrs["href"],let media=item.attrs["media-type"],types.contains(media) else{return false}
                let stem=((href as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                return names.contains(stem)
            }
            if candidates.count==1,let item=candidates.first{return try image(item)}
        }
        return nil
    }
}


public struct ProjectVersion:Codable,Sendable,Identifiable{
    public let id:UUID,projectID:UUID,name:String,created:Date,modified:Date,byteCount:Int
}
extension ProjectStore {
    private func versionsFolder(_ id:UUID)->URL{folder(id).appendingPathComponent("Versions",isDirectory:true)}
    private func versionFolder(_ id:UUID,_ version:UUID)->URL{versionsFolder(id).appendingPathComponent(version.uuidString,isDirectory:true)}
    private func versionInfo(_ id:UUID,_ version:UUID)throws->ProjectVersion{
        let path=versionFolder(id,version).appendingPathComponent("version.json")
        let v=try JSONDecoder().decode(ProjectVersion.self,from:AutomationQueue.readBounded(path,limit:16384))
        guard v.id==version,v.projectID==id,(0...96*1024*1024).contains(v.byteCount)else{throw BookError.invalid("version identity")}
        return v
    }
    public func versions(_ id:UUID)throws->[ProjectVersion]{try locked(id){try versionsUnlocked(id)}}
    private func versionsUnlocked(_ id:UUID)throws->[ProjectVersion]{
        _=try read(id);let root=versionsFolder(id)
        guard fm.fileExists(atPath:root.path)else{return []}
        return try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).compactMap{url in
            guard let version=UUID(uuidString:url.lastPathComponent)else{return nil}
            return try versionInfo(id,version)
        }.sorted{$0.created>$1.created}
    }
    /// Explicit named snapshots of saved configuration, sharing the immutable source.
    public func createVersion(_ id:UUID,name:String)throws->ProjectVersion{try locked(id){try createVersionUnlocked(id,name:name)}}
    private func createVersionUnlocked(_ id:UUID,name:String)throws->ProjectVersion{
        let name=name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.isEmpty,name.utf8.count<=256 else{throw BookError.invalid("version name")}
        let d=try read(id),existing=try versions(id),data=try blobs(id).encode(d)
        guard existing.count<20,data.count<=96*1024*1024,existing.reduce(0,{$0+$1.byteCount})+data.count<=128*1024*1024 else{throw BookError.limit("project versions")}
        let v=ProjectVersion(id:UUID(),projectID:id,name:name,created:Date(),modified:d.modified,byteCount:data.count)
        let temp=versionsFolder(id).appendingPathComponent(v.id.uuidString+".tmp",isDirectory:true)
        try fm.createDirectory(at:temp,withIntermediateDirectories:true)
        do{
            try data.write(to:temp.appendingPathComponent("draft.json"),options:.withoutOverwriting)
            try JSONEncoder().encode(v).write(to:temp.appendingPathComponent("version.json"),options:.withoutOverwriting)
            try fm.moveItem(at:temp,to:versionFolder(id,v.id));return v
        }catch{try? fm.removeItem(at:temp);throw error}
    }
    public func restoreVersion(_ id:UUID,version:UUID,expectedModified:Date)throws->ProjectDraft{try locked(id){try restoreVersionUnlocked(id,version:version,expectedModified:expectedModified)}}
    private func restoreVersionUnlocked(_ id:UUID,version:UUID,expectedModified:Date)throws->ProjectDraft{
        let current=try read(id);guard current.modified==expectedModified else{throw BookError.conflict}
        let v=try versionInfo(id,version),data=try AutomationQueue.readBounded(versionFolder(id,version).appendingPathComponent("draft.json"),limit:96*1024*1024)
        guard data.count==v.byteCount else{throw BookError.invalid("version size")}
        var draft=try blobs(id).decode(data).draft
        guard draft.id==id,draft.modified==v.modified else{throw BookError.invalid("version snapshot")}
        draft.modified=current.modified;draft.revision=current.revision
        return try commit(draft,prepared:nil,restoring:true)
    }
    public func deleteVersion(_ id:UUID,version:UUID)throws{try locked(id){try deleteVersionUnlocked(id,version:version)}}
    private func deleteVersionUnlocked(_ id:UUID,version:UUID)throws{
        _=try read(id);_=try versionInfo(id,version)
        try fm.removeItem(at:versionFolder(id,version))
    }
}


extension ProjectStore{
    /// Compaction is deliberately explicit and fail-closed: every authoritative
    /// current, recovery and named-version manifest must decode and verify first.
    public func projectStorage(_ id:UUID,compact:Bool=false)throws->ProjectStorageReport{
        try locked(id){
            let current=try read(id),store=blobs(id),files=try store.files()
            var used=Set<String>()
            func include(_ url:URL,expected:ProjectVersion?=nil)throws{
                let bytes=try AutomationQueue.readBounded(url,limit:ProjectBlobStore.manifestLimit)
                let decoded=try store.decode(bytes)
                guard decoded.draft.id==id,decoded.draft.format==current.format,decoded.draft.filename==current.filename,decoded.draft.encoding==current.encoding else{throw BookError.invalid("asset manifest identity")}
                if let expected{guard bytes.count==expected.byteCount,decoded.draft.modified==expected.modified else{throw BookError.invalid("asset version identity")}}
                used.formUnion(decoded.refs)
            }
            if compact{
                try include(manifest(id))
                if fm.fileExists(atPath:recoveryURL(id).path){try include(recoveryURL(id))}
                for version in try versions(id){try include(versionFolder(id,version.id).appendingPathComponent("draft.json"),expected:version)}
            }
            var count=0,bytes=0
            if compact{
                for file in files where !used.contains(file.digest){
                    try fm.removeItem(at:file.url);count+=1;bytes+=file.size
                }
            }
            return ProjectStorageReport(blobCount:files.count-count,storedBytes:files.reduce(0){$0+$1.size}-bytes,reclaimedCount:count,reclaimedBytes:bytes)
        }
    }
}


public struct ProjectVersionDifference:Sendable,Identifiable{
    public let id:String,current:String,saved:String
}
extension ProjectStore{
    public func compareVersion(_ id:UUID,version:UUID)throws->[ProjectVersionDifference]{
        try locked(id){
            let current=try read(id),v=try versionInfo(id,version)
            let data=try AutomationQueue.readBounded(versionFolder(id,version).appendingPathComponent("draft.json"),limit:96*1024*1024)
            let old=try blobs(id).decode(data).draft
            guard data.count==v.byteCount,old.id==id,old.modified==v.modified else{throw BookError.invalid("version snapshot")}
            let encoder=ProjectBlobStore.comparisonEncoder()
            var rows=[ProjectVersionDifference]()
            func compare<T:Encodable>(_ label:String,_ a:T,_ b:T,_ current:String="已变更",_ saved:String="历史配置")throws{
                if try encoder.encode(a) != encoder.encode(b){rows.append(ProjectVersionDifference(id:label,current:current,saved:saved))}
            }
            try compare("书名",current.title,old.title,current.title,old.title)
            try compare("作者",current.author,old.author,current.author,old.author)
            try compare("书籍资料",current.details,old.details)
            try compare("正文覆盖",current.textOverride,old.textOverride,current.textOverride.map{"\($0.count) 字符"} ?? "原始正文",old.textOverride.map{"\($0.count) 字符"} ?? "原始正文")
            try compare("整理方案",current.plan,old.plan)
            try compare("编辑历史",current.editorHistory,old.editorHistory,"\((current.editorHistory?.cursor ?? 0)) 项操作","\((old.editorHistory?.cursor ?? 0)) 项操作")
            try compare("正文排版",current.design?.typography,old.design?.typography)
            try compare("扉页",current.design?.frontPages,old.design?.frontPages,"\((current.design?.frontPages?.count ?? 0)) 页","\((old.design?.frontPages?.count ?? 0)) 页")
            try compare("封面",current.design?.coverImage,old.design?.coverImage,current.design?.coverImage==nil ? "原封面":"自定义",old.design?.coverImage==nil ? "原封面":"自定义")
            try compare("字体",current.design?.fontData,old.design?.fontData)
            try compare("信息页",current.design?.infoPage,old.design?.infoPage)
            try compare("书评页",current.design?.reviewPage,old.design?.reviewPage)
            try compare("自定义页",current.design?.customPages,old.design?.customPages)
            try compare("输出格式",current.preferredOutput,old.preferredOutput,current.preferredOutput?.rawValue ?? "默认",old.preferredOutput?.rawValue ?? "默认")
            try compare("输出扩展资料",current.includeDetails,old.includeDetails)
            try compare("模板来源",current.templateID,old.templateID)
            try compare("模板修订",current.templateRevision,old.templateRevision)
            return rows
        }
    }
}
