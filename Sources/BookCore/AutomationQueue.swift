import Foundation

public enum JobPhase:String,Codable,Sendable{
    case reading,template,refining,rendering,checking,committing
    public var label:String{switch self{case .reading:"读取输入";case .template:"应用模板";case .refining:"智能精修";case .rendering:"生成成品";case .checking:"质量检查";case .committing:"提交成品"}}
}
private final class JobProgress:@unchecked Sendable{
    let job:UUID
    private let lock=NSLock()
    private var phase:JobPhase = .reading
    init(job:UUID){self.job=job}
    func set(_ value:JobPhase){lock.lock();phase=value;lock.unlock()}
    func current()->JobPhase{lock.lock();defer{lock.unlock()};return phase}
}
public enum JobStatus: String, Codable, Sendable { case queued, running, needsConfirmation, failed, completed, completedWithWarnings, cancelled }
public enum JobInput: Sendable { case file(URL, TextEncoding?), project(UUID) }
public struct AutomationOptions: Codable, Sendable {
    public var output: BookFormat? = nil
    public var confirmChanges = false
    public var allowLossy = false
    public var confirmFont = false
    public var preserveBookCover:Bool? = nil
    public var matchedCovers:[String:Data]? = nil
    /// Freeze the complete recipe, not a reference to the editable local catalog.
    public var refinement: RefinementRecipe? = nil
    public init() {}
}
public struct AutomationJob: Codable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public var status: JobStatus = .queued
    public var phase:JobPhase? = nil
    public var attempts = 0
    public var staged = false
    public var projectID: UUID? = nil
    public var encoding: TextEncoding? = nil
    public var outputName: String? = nil
    // Optional for manifests written before output integrity tracking.
    public var outputDigest: String? = nil
    public var report: TextReport? = nil
    public var refinementReport: AutomationRefinementReport? = nil
    public var warnings: [String] = []
    public var error: String? = nil
    public var confirmed = false
    // Local only. An approval is valid for this job's reviewed inputs and settings.
    var reviewDigest: String? = nil
}
public struct AutomationBatch: Codable, Sendable, Identifiable {
    public let id: UUID
    public let created: Date
    public let template: TemplateRevision?
    public let options: AutomationOptions
    public var paused = true
    public var cancelled = false
    public var jobs: [AutomationJob]
    public var completed: Int { jobs.filter { $0.status == .completed || $0.status == .completedWithWarnings }.count }
    public var settled: Int { jobs.filter { ![.queued,.running].contains($0.status) }.count }
}

/// Faults belong to a batch. A malformed or incomplete manifest must not
/// prevent recovery of unrelated work, and must never authorize file cleanup.
public struct AutomationInventory: Sendable {
    public let batches: [AutomationBatch]
    public let unavailable: [UUID]
}

public struct AutomationRecovery: Sendable {
    public let resumedAsPaused: [UUID: Int]
    public let unavailable: [UUID]
}

// One actor per workspace. The worker owns only an isolated, frozen input snapshot.
// A job is committed only after a validated output exists. Interrupted running jobs
// are requeued on explicit recovery; private uncommitted output is discarded on retry.
public actor AutomationQueue {
    private let root: URL
    private let projects: ProjectStore
    private var active: UUID? = nil
    private var activeWorker:Task<AutomationJob,Never>?
    private var progress:JobProgress?
    private let fm = FileManager.default
    private static let manifestLimit = 96*1024*1024
    public init(root:URL, projects:ProjectStore) { self.root=root; self.projects=projects }
    private func folder(_ id:UUID)->URL { root.appendingPathComponent(id.uuidString,isDirectory:true) }
    private func jobFolder(_ batch:UUID,_ job:UUID)->URL { folder(batch).appendingPathComponent(job.uuidString,isDirectory:true) }
    private func manifest(_ id:UUID)->URL { folder(id).appendingPathComponent("batch.json") }
    private func write(_ batch:AutomationBatch) throws {
        let bytes=try JSONEncoder().encode(batch); guard bytes.count<=Self.manifestLimit else { throw BookError.limit("batch manifest") }
        try bytes.write(to:manifest(batch.id),options:.atomic)
    }
    public func read(_ id:UUID) throws -> AutomationBatch {
        let url=manifest(id)
        guard try folder(id).resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
              try url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw BookError.invalid("batch folder")
        }
        var b=try JSONDecoder().decode(AutomationBatch.self,from:Self.readBounded(url,limit:Self.manifestLimit,checkCancellation:false))
        guard b.id==id,b.jobs.count<=50,Set(b.jobs.map(\.id)).count==b.jobs.count else { throw BookError.invalid("batch identity") }
        if active==id,let progress,let i=b.jobs.firstIndex(where:{$0.id==progress.job && $0.status == .running}){b.jobs[i].phase=progress.current()};return b
    }
    public func list() throws -> [AutomationBatch] {
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        return try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).compactMap { url in
            guard let id=UUID(uuidString:url.lastPathComponent),fm.fileExists(atPath:manifest(id).path) else { return nil }
            return try read(id)
        }.sorted{$0.created>$1.created}
    }
    private func batchIDs() throws -> [UUID] {
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        return try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .compactMap { UUID(uuidString: $0.lastPathComponent) }
    }

    public func inventory() throws -> AutomationInventory {
        var readable: [AutomationBatch] = [], unavailable: [UUID] = []
        for id in try batchIDs() {
            try Task.checkCancellation()
            do { readable.append(try read(id)) }
            catch { unavailable.append(id) }
        }
        return AutomationInventory(batches: readable.sorted { $0.created > $1.created }, unavailable: unavailable)
    }

    @discardableResult
    public func recover() throws -> AutomationRecovery {
        guard active == nil else { throw BookError.conflict }
        var paused: [UUID: Int] = [:], unavailable: [UUID] = []
        for id in try batchIDs() {
            try Task.checkCancellation()
            do {
                let count = try recoverBatch(id)
                if count > 0 { paused[id] = count }
            } catch { unavailable.append(id) }
        }
        return AutomationRecovery(resumedAsPaused: paused, unavailable: unavailable)
    }

    private func recoverBatch(_ id: UUID) throws -> Int {
        var b = try read(id), changed = false, interrupted = 0
        for i in b.jobs.indices {
            let status = b.jobs[i].status
            guard status != .completed && status != .completedWithWarnings else { continue }
            let dir = jobFolder(b.id, b.jobs[i].id)
            // Never follow an unexpected folder link while cleaning private staging files.
            if fm.fileExists(atPath: dir.path) {
                guard try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw BookError.invalid("job folder")
                }
            }
            try Self.removeTransientFiles(dir)
            if status == .running || (b.cancelled && status == .queued) {
                if !b.cancelled { interrupted += 1 }
                b.jobs[i].status = b.cancelled ? .cancelled : .queued
                b.jobs[i].error = nil
                changed = true
            }
            if b.jobs[i].phase != nil || b.jobs[i].outputName != nil || b.jobs[i].outputDigest != nil {
                b.jobs[i].phase = nil
                b.jobs[i].outputName = nil
                b.jobs[i].outputDigest = nil
                changed = true
            }
        }
        if !b.paused && b.jobs.contains(where: { $0.status == .queued }) { b.paused = true; changed = true }
        if changed { try write(b) }
        return interrupted
    }
    public func enqueue(_ inputs:[JobInput], template:TemplateRevision?=nil, options:AutomationOptions=AutomationOptions()) throws -> AutomationBatch {
        guard !inputs.isEmpty,inputs.count<=50,template?.kind == .complete || template==nil else { throw BookError.invalid("batch input/template") }
        if let recipe=template?.recipe { try TemplateEngine.validate(recipe) }
        try options.refinement?.validate()
        if let covers=options.matchedCovers{
            guard covers.count<=50,covers.values.reduce(0,{$0+$1.count})<=16*1024*1024,covers.values.allSatisfy(FrontPageRenderer.acceptsImage) else{throw BookError.limit("matched covers")}
        }
        if template?.recipe.design?.fontData != nil && !options.confirmFont { throw BookError.invalid("confirm font rights") }
        let id=UUID(), base=folder(id);try fm.createDirectory(at:base,withIntermediateDirectories:true)
        var b=AutomationBatch(id:id,created:Date(),template:template,options:options,jobs:[]); var total=0
        do {
            for input in inputs {
                let jobID=UUID();var job=AutomationJob(id:jobID,name:input.name);let dir=jobFolder(id,jobID)
                try fm.createDirectory(at:dir,withIntermediateDirectories:true)
                do {
                    switch input {
                    case .file(let url,let encoding):
                        let name=url.lastPathComponent
                        guard Self.safeName(name),BookFormat(rawValue:url.pathExtension.lowercased()) != nil else { throw BookError.unsupported("input extension/name") }
                        let inputDir=dir.appendingPathComponent("input",isDirectory:true);try fm.createDirectory(at:inputDir,withIntermediateDirectories:true)
                        let bytes=try ImportFileAccess.copy(url,to:inputDir.appendingPathComponent(name),limit:min(ZIP.totalLimit,512*1024*1024-total))
                        total+=bytes;job.encoding=encoding
                    case .project(let projectID):
                        let d=try projects.read(projectID), store=ProjectStore(root:dir.appendingPathComponent("snapshot",isDirectory:true))
                        let bytes=try projects.freeze(d,into:store,limit:512*1024*1024-total);total+=bytes
                        job=AutomationJob(id:jobID,name:d.title);job.projectID=projectID
                    }
                    job.staged=true
                } catch { job.status = .failed;job.error="Input snapshot: \(Self.message(error))";try? fm.removeItem(at:dir) }
                b.jobs.append(job)
            }
            try write(b);return b
        } catch {try? fm.removeItem(at:base);throw error}
    }
    // Work and output are private to this job. Input and frozen project snapshots are never removed here.
    private static func removeTransientFiles(_ dir:URL)throws{
        let fm=FileManager.default
        for name in ["work","output"]{
            let url=dir.appendingPathComponent(name,isDirectory:true)
            if fm.fileExists(atPath:url.path){try fm.removeItem(at:url)}
        }
    }
    private static func digestOutput(_ url:URL)throws->String{
        let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,size>=0,size<=ZIP.totalLimit else{
            throw BookError.invalid("output file")
        }
        try Task.checkCancellation()
        let bytes=try Data(contentsOf:url,options:.mappedIfSafe)
        guard bytes.count==size,bytes.count<=ZIP.totalLimit else{throw BookError.invalid("output size changed")}
        let digest=ContentDigest.sha256(bytes)
        try Task.checkCancellation()
        return digest
    }
    static func safeName(_ s:String)->Bool { !s.isEmpty && s != "." && s != ".." && !s.contains("/") && !s.contains("\\") && !s.contains("\0") && s.utf8.count<=255 }
    static func readBounded(_ url:URL,limit:Int,checkCancellation:Bool=true) throws -> Data {
        let info=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey]);guard info.isRegularFile != false,(info.fileSize ?? 0)<=limit,limit>=0 else {throw BookError.limit("input snapshot")}
        let handle=try FileHandle(forReadingFrom:url);defer {try? handle.close()};var data=Data()
        while let part=try handle.read(upToCount:min(1024*1024,limit-data.count+1)),!part.isEmpty {if checkCancellation{try Task.checkCancellation()};data.append(part);guard data.count<=limit else {throw BookError.limit("input snapshot")}}
        return data
    }
    static func message(_ error:Error)->String { if let e=error as? BookError {return String(describing:e)};return "File or processing error (\((error as NSError).code))" }
    public func resume(_ id: UUID) throws {
        var b = try read(id)
        guard !b.cancelled else { throw BookError.invalid("cancelled batch") }
        // A worker may have finished but failed to commit its final manifest.
        // Permit an explicit retry without requiring another app launch.
        if active != id, b.jobs.contains(where: { $0.status == .running }) {
            _ = try recoverBatch(id)
            b = try read(id)
        }
        b.paused = false
        try write(b)
    }
    public func pause(_ id:UUID) throws { var b=try read(id);b.paused=true;try write(b) }
    public func cancel(_ id:UUID) throws {
        var b=try read(id);b.paused=true;b.cancelled=true
        for i in b.jobs.indices where [.queued,.needsConfirmation,.failed].contains(b.jobs[i].status) {b.jobs[i].status = .cancelled};try write(b)
        if active==id{activeWorker?.cancel()}
    }
    public func retry(_ id:UUID,job:UUID,confirmChanges:Bool=false) throws {
        var b=try read(id);guard !b.cancelled,let i=b.jobs.firstIndex(where:{$0.id==job}),b.jobs[i].staged,[.failed,.needsConfirmation].contains(b.jobs[i].status) else {throw BookError.invalid("job not retryable")}
        if b.jobs[i].status == .needsConfirmation && !confirmChanges {throw BookError.invalid("confirm changes before retry")}
        guard !confirmChanges || b.jobs[i].status == .needsConfirmation else { throw BookError.conflict }
        b.jobs[i].confirmed = b.jobs[i].confirmed || confirmChanges
        b.jobs[i].status = .queued;b.jobs[i].phase=nil;b.jobs[i].error=nil;b.jobs[i].outputName=nil;b.jobs[i].outputDigest=nil;b.jobs[i].warnings=[];b.jobs[i].report=nil;b.jobs[i].refinementReport=nil;try write(b)
    }
    public func runNext(_ id:UUID) async throws -> Bool {
        guard active==nil else {throw BookError.conflict}
        var b=try read(id);guard !b.paused,!b.cancelled,let i=b.jobs.firstIndex(where:{$0.status == .queued}) else {return false}
        b.jobs[i].status = .running;b.jobs[i].phase = .reading;b.jobs[i].attempts+=1;try write(b);active=id;defer{active=nil;activeWorker=nil;progress=nil}
        let job=b.jobs[i],dir=jobFolder(id,job.id),template=b.template,options=b.options
        let progress=JobProgress(job:job.id);self.progress=progress
        let worker=Task.detached(priority:.userInitiated){Self.process(job,dir:dir,template:template,options:options,progress:progress)};activeWorker=worker
        var result=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
        // Read fresh state: pause or cancel may have arrived during the detached worker.
        var current=try read(id);guard let index=current.jobs.firstIndex(where:{$0.id==job.id}),current.jobs[index].status == .running else {throw BookError.conflict}
        if current.cancelled || result.status == .cancelled || Task.isCancelled{
            try Self.removeTransientFiles(dir)
            result.status = .cancelled;result.outputName=nil;result.outputDigest=nil;result.error=nil;current.paused=true
        }
        result.phase=nil;current.jobs[index]=result
        do {try write(current)} catch {
            // Without a committed manifest the generated output is not a published result.
            try? Self.removeTransientFiles(dir)
            throw error
        }
        return true
    }
    private struct ReviewInputs: Encodable {
        let job: UUID
        let source: String
        let project: ProjectDraft?
        let encoding: TextEncoding?
        let template: TemplateRevision?
        let options: AutomationOptions
    }

    private static func process(_ initial:AutomationJob,dir:URL,template:TemplateRevision?,options:AutomationOptions,progress:JobProgress)->AutomationJob {
        var j=initial;let fm=FileManager.default, work=dir.appendingPathComponent("work",isDirectory:true),out=dir.appendingPathComponent("output",isDirectory:true)
        defer {try? fm.removeItem(at:work)}
        do {
            try Task.checkCancellation()
            try Self.removeTransientFiles(dir)
            let store:ProjectStore,draft:ProjectDraft
            if let id=j.projectID {store=ProjectStore(root:dir.appendingPathComponent("snapshot",isDirectory:true));draft=try store.read(id)}
            else {guard safeName(j.name) else {throw BookError.invalid("input name")};store=ProjectStore(root:work);draft=try store.importFile(dir.appendingPathComponent("input").appendingPathComponent(j.name),encoding:j.encoding, buildReadingIndex:false)}
            try Task.checkCancellation()
            progress.set(.template);var d=try store.recognizeMissingMetadata(draft)
            if let template {
                var selected=template
                if options.preserveBookCover==true{
                    var recipe=template.recipe
                    recipe.design?.coverImage=draft.design?.coverImage;recipe.design?.savedCoverComposition=nil
                    selected=TemplateRevision(id:template.id,revision:template.revision,name:template.name,kind:template.kind,recipe:recipe,created:template.created)
                }
                let applied=try TemplateEngine.prepare(selected,for:draft,store:store,confirmFont:options.confirmFont);d=applied.draft;j.report=applied.report;j.warnings=applied.warnings+(applied.report?.warnings ?? [])
            } else if d.design?.fontData != nil && !options.confirmFont {throw BookError.invalid("confirm font rights")}
            // A batch recipe uses the identical preview/staging path as single-book refinement.
            // Do not save/checkpoint the frozen input or mutate the user's project.
            if let recipe = options.refinement {
                progress.set(.refining)
                try recipe.validate()
                guard let format = BookFormat(rawValue: d.format), recipe.supports(format) else {
                    throw BookError.unsupported("refinement recipe does not support this input format")
                }
                let preview = try store.previewRefinement(d, presets: recipe.presets, literal: recipe.literal)
                j.refinementReport = AutomationRefinementReport(recipe: recipe, preview: preview)
                if let candidate = preview.candidate { d = candidate }
            }
            // Review both reports together before approving. Template pre-approval never
            // implicitly approves a new refinement recipe, even if it only has fixed rules.
            let templateNeedsReview = j.report?.requiresConfirmation == true && !options.confirmChanges
            let refinementNeedsReview = (j.refinementReport?.changedUnits ?? 0) > 0
            if templateNeedsReview || refinementNeedsReview {
                // A file import creates a fresh project ID and timestamps on every
                // attempt. Bind it to its actual imported bytes and encoding.
                let inputs = ReviewInputs(job: j.id, source: try digestOutput(store.source(draft)),
                    project: j.projectID == nil ? nil : draft, encoding: draft.encoding,
                    template: template, options: options)
                let digest = ContentDigest.sha256(try ProjectBlobStore.comparisonEncoder().encode(inputs))
                guard j.confirmed, j.reviewDigest == digest else {
                    j.confirmed = false
                    j.reviewDigest = digest
                    j.status = .needsConfirmation
                    j.error = "Review text changes before export"
                    return j
                }
            }
            // Preserve each book's own cover rather than copying a template's unrelated cover.
            if options.preserveBookCover==true{
                if let own=draft.design?.coverImage{var design=d.design ?? BookDesign();design.coverImage=own;design.savedCoverComposition=draft.design?.restorableCoverComposition;d.design=design}else{d.design?.coverImage=nil;d.design?.savedCoverComposition=nil}
                if try store.coverData(draft)==nil{
                    let keys=[Self.coverKey(draft.title),Self.coverKey((draft.filename as NSString).deletingPathExtension)]
                    let matches=keys.compactMap{options.matchedCovers?[$0]}
                    if let cover=matches.first, matches.allSatisfy({$0==cover}){
                        var design=d.design ?? BookDesign();design.coverImage=cover;d.design=design
                    }else if !matches.isEmpty{j.warnings.append("Multiple different matching cover images; no replacement applied.")}
                }
            }
            try Task.checkCancellation()
            let format=options.output ?? d.preferredOutput ?? .epub
            if format == .txt && d.format == "epub" && !options.allowLossy {throw BookError.lossyConversion}
            if format == .txt && (d.design != nil || d.format == "epub") {j.warnings.append("TXT cannot retain EPUB styling, images or links.")}
            progress.set(.rendering);let name=Self.outputName(d.title,format:format)
            try Task.checkCancellation()
            try fm.createDirectory(at:out,withIntermediateDirectories:true);let destination=out.appendingPathComponent(name)
            if format == .epub {
                try store.writeEPUB(d,to:destination)
                progress.set(.checking);let output=try IndexedPublication.open(destination,verifyAll:true)
                do {
                    let audit=try ResourceAudit.inspect(output)
                    if !audit.missing.isEmpty {j.warnings.append("Resource audit: \(audit.missing.count) missing references")}
                    if !audit.unlisted.isEmpty {j.warnings.append("Resource audit: \(audit.unlisted.count) unlisted references")}
                    if audit.coverageLimited {j.warnings.append("Resource audit coverage limited: \(audit.limitations.count) notices")}
                } catch {j.warnings.append("Resource audit could not complete; review output manually")}
                try Task.checkCancellation()
            }else{try BookEngine.writeTXT(store.book(d),to:destination,allowLossy:options.allowLossy)}
            try Task.checkCancellation()
            progress.set(.committing)
            j.outputDigest=try digestOutput(destination)
            j.outputName=name;j.error=nil;j.status=j.warnings.isEmpty ? .completed:.completedWithWarnings
        } catch is CancellationError{try? fm.removeItem(at:out);j.status = .cancelled;j.error=nil;j.outputName=nil;j.outputDigest=nil}
        catch {try? fm.removeItem(at:out);j.status = .failed;j.error=message(error);j.outputName=nil;j.outputDigest=nil}
        return j
    }
    public static func coverKey(_ name:String)->String{
        name.trimmingCharacters(in:.whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }
    static func outputName(_ title:String,format:BookFormat)->String {
        var name=String(title.prefix(40)).unicodeScalars.map{CharacterSet.controlCharacters.contains($0) || "/\\:".unicodeScalars.contains($0) ? "_":String($0)}.joined().trimmingCharacters(in:.whitespacesAndNewlines)
        if name.isEmpty || name=="." || name==".." {name="BookCraft"};while name.utf8.count>220 {name.removeLast()};return name+"."+format.rawValue
    }
    private func outputRecords(_ id:UUID)throws->[(url:URL,digest:String?)]{
        let b=try read(id)
        return try b.jobs.compactMap{j in
            guard [.completed,.completedWithWarnings].contains(j.status) else{return nil}
            guard let n=j.outputName,safeOutput(n) else{throw BookError.invalid("output filename")}
            return (jobFolder(id,j.id).appendingPathComponent("output").appendingPathComponent(n),j.outputDigest)
        }
    }
    public func outputs(_ id:UUID) throws -> [URL] {
        try outputRecords(id).map{record in
            let digest=try Self.digestOutput(record.url)
            if let expected=record.digest,expected != digest{throw BookError.invalid("output integrity mismatch")}
            // Older manifests have no trusted digest; do not silently invent one.
            return record.url
        }
    }
    /// Reopen the exact committed result for in-app reading, never an unapproved candidate.
    public func previewOutput(_ id: UUID, job: UUID) throws -> IndexedPublication {
        let batch = try read(id)
        guard let entry = batch.jobs.first(where: { $0.id == job }),
              [.completed, .completedWithWarnings].contains(entry.status),
              let name = entry.outputName, safeOutput(name),
              BookFormat(rawValue: (name as NSString).pathExtension.lowercased()) == .epub,
              let expected = entry.outputDigest else { throw BookError.invalid("verified EPUB output required") }
        let url = jobFolder(id, job).appendingPathComponent("output").appendingPathComponent(name)
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size >= 0, size <= ZIP.totalLimit else { throw BookError.invalid("output file") }
        let bytes = try Self.readBounded(url, limit: ZIP.totalLimit)
        guard bytes.count == size, ContentDigest.sha256(bytes) == expected else { throw BookError.invalid("output integrity mismatch") }
        return try IndexedPublication.build(ZIP.index(bytes), title: (name as NSString).deletingPathExtension, verifyAll: true)
    }

    public func archiveOutputs(_ id:UUID) throws -> URL {
        let records=try outputRecords(id);guard !records.isEmpty else{throw BookError.invalid("no completed output")}
        var total=0;let destination=folder(id).appendingPathComponent("BookCraft-"+UUID().uuidString+".zip")
        try ZIP.writeFile(to:destination,count:records.count){index in
            let record=records[index],url=record.url
            let info=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
            guard info.isRegularFile==true,info.isSymbolicLink != true else{throw BookError.invalid("output file")}
            let data=try Self.readBounded(url,limit:min(ZIP.entryLimit,ZIP.totalLimit-total))
            // Verify the exact bytes placed in the archive, not an earlier read of the file.
            if let expected=record.digest,ContentDigest.sha256(data) != expected{throw BookError.invalid("output integrity mismatch")}
            total+=data.count
            return (String(format:"%03d",index+1)+"/"+url.lastPathComponent,data)
        };return destination
    }
    private func safeOutput(_ name:String)->Bool {Self.safeName(name)}
    public func reportFile(_ id:UUID) throws -> URL {
        let b=try read(id),url=folder(id).appendingPathComponent("report.json"),encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        // Do not export private book excerpts, recipe patterns, fonts or cover data.
        var sanitized = b.jobs
        for i in sanitized.indices {
            sanitized[i].reviewDigest = nil
            sanitized[i].refinementReport = sanitized[i].refinementReport?.withoutExcerpts()
        }
        struct Report: Codable {let id:UUID;let templateName:String?;let templateRevision:Int?;let refinementName:String?;let jobs:[AutomationJob]}
        try encoder.encode(Report(id:id,templateName:b.template?.name,templateRevision:b.template?.revision,refinementName:b.options.refinement?.name,jobs:sanitized)).write(to:url,options:.atomic);return url
    }
    public func delete(_ id:UUID) throws {guard active != id else {throw BookError.conflict};_ = try read(id);try fm.removeItem(at:folder(id))}
}
private extension JobInput {var name:String {switch self {case .file(let url,_):url.lastPathComponent;case .project(let id):id.uuidString}}}

public struct AutomationScheme: Codable, Sendable, Identifiable {
    public let id:UUID
    public let name:String
    public let templateID:UUID?
    public let output:BookFormat?
}
public extension AutomationQueue {
    private var schemesURL:URL {root.appendingPathComponent("schemes.json")}
    func schemes() throws -> [AutomationScheme] {
        guard fm.fileExists(atPath:schemesURL.path) else {return []}
        let data=try Self.readBounded(schemesURL,limit:256*1024),list=try JSONDecoder().decode([AutomationScheme].self,from:data)
        guard list.count<=100,Set(list.map(\.id)).count==list.count else {throw BookError.invalid("automation schemes")};return list
    }
    func saveScheme(name:String,templateID:UUID?,output:BookFormat?) throws -> AutomationScheme {
        let clean=name.trimmingCharacters(in:.whitespacesAndNewlines);guard !clean.isEmpty,clean.utf8.count<=256 else {throw BookError.invalid("scheme name")}
        var list=try schemes();guard list.count<100 else {throw BookError.limit("automation schemes")};let scheme=AutomationScheme(id:UUID(),name:clean,templateID:templateID,output:output);list.append(scheme)
        try fm.createDirectory(at:root,withIntermediateDirectories:true);try JSONEncoder().encode(list).write(to:schemesURL,options:.atomic);return scheme
    }
    func deleteScheme(_ id:UUID) throws {var list=try schemes();list.removeAll{$0.id==id};try JSONEncoder().encode(list).write(to:schemesURL,options:.atomic)}
}
