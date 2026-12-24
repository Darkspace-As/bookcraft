import Foundation
import XCTest
@testable import BookCore

@MainActor final class AutomationQueueTests:XCTestCase {
    func fixture() throws -> (URL,ProjectStore,AutomationQueue) {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let projects=ProjectStore(root:root.appendingPathComponent("projects"))
        return (root,projects,AutomationQueue(root:root.appendingPathComponent("queue"),projects:projects))
    }
    func testBatchRefinementRequiresReviewAndKeepsFrozenInput() async throws {
        let (root, store, queue) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("book.txt")
        let raw = Data("正文私密示例  \n\n\n下一段".utf8)
        try raw.write(to: source)
        let draft = try store.importFile(source)
        var options = AutomationOptions()
        options.output = .epub
        options.confirmChanges = true // template approval must not approve refinement
        options.refinement = try RefinementRecipe(name: "标准清洗", presets: [.trailingWhitespace, .extraBlankLines])
        let batch = try await queue.enqueue([.project(draft.id)], options: options)
        let edited = try store.save(store.edit(draft, operation: .replaceText(ReplaceRule("下一段", "后来修改"))))
        try await queue.resume(batch.id)
        _ = try await queue.runNext(batch.id)
        let review = try await queue.read(batch.id)
        XCTAssertEqual(review.jobs.first?.status, .needsConfirmation)
        XCTAssertEqual(review.jobs.first?.refinementReport?.changedUnits, 1)
        XCTAssertEqual(review.jobs.first?.refinementReport?.rules.map(\.matches), [1, 1])
        XCTAssertTrue(review.jobs.first?.refinementReport?.examples.isEmpty == false)
        let none = try await queue.outputs(batch.id)
        XCTAssertTrue(none.isEmpty)
        let report = try await queue.reportFile(batch.id)
        XCTAssertFalse(String(decoding: try Data(contentsOf: report), as: UTF8.self).contains("正文私密示例"))
        let job = try XCTUnwrap(review.jobs.first)
        do { try await queue.retry(batch.id, job: job.id); XCTFail("confirmation required") } catch {}
        try await queue.retry(batch.id, job: job.id, confirmChanges: true)
        _ = try await queue.runNext(batch.id)
        let urls = try await queue.outputs(batch.id)
        XCTAssertEqual(urls.count, 1)
        let publication = try await queue.previewOutput(batch.id, job: job.id)
        let text = try publication.materialize().chapters.map(\.text).joined(separator: "\n")
        XCTAssertTrue(text.contains("下一段"))
        XCTAssertFalse(text.contains("后来修改"))
        XCTAssertEqual(try store.read(draft.id).revision, edited.revision)
        XCTAssertNil(try store.recovery(draft.id))
        XCTAssertEqual(try Data(contentsOf: source), raw)
        try Data("tampered".utf8).write(to: urls[0])
        do { _ = try await queue.previewOutput(batch.id, job: job.id); XCTFail("tampered output accepted") } catch {}
    }

    func testBatchRefinementNoMatchAndUnsupportedFormatIsolation() async throws {
        let (root, _, queue) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let txt = root.appendingPathComponent("clean.txt")
        let epub = root.appendingPathComponent("book.epub")
        try Data("正文".utf8).write(to: txt)
        let book = try BookEngine.parse(Data("正文".utf8), format: .txt)
        try BookEngine.export(book, as: .epub).write(to: epub)
        var options = AutomationOptions()
        options.refinement = try RefinementRecipe(name: "空白整理", presets: [.trailingWhitespace])
        let batch = try await queue.enqueue([.file(epub, nil), .file(txt, nil)], options: options)
        try await queue.resume(batch.id)
        while try await queue.runNext(batch.id) {}
        let result = try await queue.read(batch.id)
        XCTAssertEqual(result.jobs[0].status, .failed)
        XCTAssertTrue([.completed, .completedWithWarnings].contains(result.jobs[1].status))
        XCTAssertEqual(result.jobs[1].refinementReport?.changedUnits, 0)
        let outputs = try await queue.outputs(batch.id)
        XCTAssertEqual(outputs.count, 1)
    }

    func testFrozenTemplateAndSingleBatchEquivalence() async throws {
        let (root,store,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("小说.txt"),raw=Data("第一章\n甲\n第二章\n乙".utf8);try raw.write(to:source)
        let d=try store.importFile(source);let templates=TemplateStore(root:root.appendingPathComponent("templates"));var recipe=TemplateEngine.preset(.paper);recipe.plan=TextPlan()
        let t=try templates.save(name:"典藏",kind:.complete,recipe:recipe);try templates.setDefault(t.id)
        var options=AutomationOptions();options.confirmChanges=true
        let b=try await q.enqueue([.project(d.id),.file(source,nil)],template:t,options:options)
        var updated=d;updated.title="后来改名";_ = try store.save(updated);_ = try templates.save(name:"新版本",kind:.complete,recipe:TemplateEngine.preset(.modern),id:t.id);try Data("被替换".utf8).write(to:source)
        try await q.resume(b.id);while try await q.runNext(b.id) {}
        let result=try await q.read(b.id),urls=try await q.outputs(b.id);XCTAssertEqual(result.completed,2);XCTAssertEqual(result.template?.revision,1);XCTAssertEqual(urls.count,2);XCTAssertNotEqual(urls[0],urls[1]);XCTAssertEqual(urls[0].lastPathComponent,urls[1].lastPathComponent)
        let archive=try await q.archiveOutputs(b.id),entries=try ZIP.read(Data(contentsOf:archive));XCTAssertEqual(entries.count,2);XCTAssertEqual(entries["001/"+urls[0].lastPathComponent],try Data(contentsOf:urls[0]));XCTAssertEqual(entries["002/"+urls[1].lastPathComponent],try Data(contentsOf:urls[1]))
        let books=try urls.map{try BookEngine.load($0)};XCTAssertEqual(books[0].title,"小说");XCTAssertEqual(books[0].chapters,books[1].chapters);XCTAssertTrue(books[0].chapters.map(\.text).joined().contains("乙"));XCTAssertEqual(try store.read(d.id).title,"后来改名")
        let report=try await q.reportFile(b.id);XCTAssertTrue(FileManager.default.fileExists(atPath:report.path));XCTAssertFalse(String(decoding:try Data(contentsOf:report),as:UTF8.self).contains("fontData"))
    }
    func testFailureIsolationAndConfirmation() async throws {
        let (root,_,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let bad=root.appendingPathComponent("bad.epub"),good=root.appendingPathComponent("good.txt");try Data([1,2,3]).write(to:bad);try Data("第一章\n正文".utf8).write(to:good)
        var recipe=TemplateRecipe();recipe.plan=TextPlan();recipe.output = .txt
        let t=try TemplateStore(root:root.appendingPathComponent("templates")).save(name:"整理",kind:.complete,recipe:recipe)
        let b=try await q.enqueue([.file(bad,nil),.file(good,nil)],template:t);try await q.resume(b.id);while try await q.runNext(b.id) {}
        let after=try await q.read(b.id);XCTAssertEqual(after.jobs.map(\.status),[.failed,.needsConfirmation]);let empty=try await q.outputs(b.id);XCTAssertTrue(empty.isEmpty)
        do {try await q.retry(b.id,job:after.jobs[1].id);XCTFail("confirmation missing")}catch{}
        try await q.retry(b.id,job:after.jobs[1].id,confirmChanges:true);let ran=try await q.runNext(b.id);XCTAssertTrue(ran)
        let end=try await q.read(b.id);XCTAssertEqual(end.jobs[1].status,.completed);XCTAssertEqual(end.jobs[1].attempts,2);let urls=try await q.outputs(b.id);XCTAssertEqual(try Data(contentsOf:urls[0]),Data("第一章\n正文".utf8))
    }
    func testPauseRecoveryAndCancel() async throws {
        let (root,store,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let a=root.appendingPathComponent("a.txt");try Data("正文".utf8).write(to:a)
        let b=try await q.enqueue([.file(a,nil),.file(a,nil),.file(a,nil)]);let initial=try await q.runNext(b.id);XCTAssertFalse(initial)
        try await q.resume(b.id);_ = try await q.runNext(b.id);try await q.pause(b.id);let paused=try await q.runNext(b.id);XCTAssertFalse(paused)
        // Simulate termination after persisting running and before committing result.
        let manifest=root.appendingPathComponent("queue").appendingPathComponent(b.id.uuidString).appendingPathComponent("batch.json")
        var interrupted=try await q.read(b.id);interrupted.paused=false;interrupted.jobs[1].status = .running;interrupted.jobs[1].attempts=1;try JSONEncoder().encode(interrupted).write(to:manifest,options:.atomic)
        let restored=AutomationQueue(root:root.appendingPathComponent("queue"),projects:store);try await restored.recover();let recovery=try await restored.read(b.id);XCTAssertTrue(recovery.paused);XCTAssertEqual(recovery.jobs[1].status,.queued)
        try await restored.resume(b.id);_ = try await restored.runNext(b.id);try await restored.cancel(b.id);let end=try await restored.read(b.id);XCTAssertEqual(end.jobs.map(\.status),[.completed,.completed,.cancelled]);XCTAssertEqual(end.jobs[1].attempts,2);XCTAssertTrue(end.cancelled)
        let urls=try await restored.outputs(b.id);XCTAssertEqual(urls.count,2)
    }
    func testProfessionalEditFrozenWithTemplate() async throws {
        let (root,store,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("edit.txt");try Data("甲\n乙\n丙".utf8).write(to:url);var draft=try store.importFile(url)
        draft=try store.edit(draft,operation:.split(chapter:0,line:1,title:"第二章"));draft=try store.edit(draft,operation:.replaceLines(chapter:1,start:0,count:1,text:"新乙"));draft=try store.save(draft)
        let templates=TemplateStore(root:root.appendingPathComponent("templates"));let t=try templates.save(name:"排版",kind:.complete,recipe:TemplateEngine.preset(.classic));var bad=TemplateRecipe();bad.plan=TextPlan();let other=try templates.save(name:"整理",kind:.complete,recipe:bad)
        XCTAssertThrowsError(try TemplateEngine.prepare(other,for:draft,store:store));let batch=try await q.enqueue([.project(draft.id)],template:t)
        _=try store.save(store.undoEdit(draft));try await q.resume(batch.id);while try await q.runNext(batch.id) {}
        let output=try await q.outputs(batch.id);XCTAssertEqual(output.count,1);let result=try BookEngine.load(output[0]);XCTAssertTrue(result.chapters.last?.text.contains("新乙")==true);XCTAssertEqual(result.chapters.count,3)
    }
    func testBatchResourceAuditWarnings() async throws {
        let (root,_,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt);var files=try ZIP.read(BookEngine.export(book,as:.epub))
        files["EPUB/style.css"]=Data("p{background:url(missing.png)}".utf8)
        let raw=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        let source=root.appendingPathComponent("broken.epub");try raw.write(to:source)
        let batch=try await q.enqueue([.file(source,nil)]);try await q.resume(batch.id);_ = try await q.runNext(batch.id)
        let result=try await q.read(batch.id);XCTAssertEqual(result.jobs.first?.status,.completedWithWarnings);XCTAssertTrue(result.jobs.first?.warnings.contains("Resource audit: 1 missing references")==true)
        let outputs=try await q.outputs(batch.id);XCTAssertEqual(try Data(contentsOf:outputs[0]),raw);XCTAssertEqual(try Data(contentsOf:source),raw)
    }
    func testReusableSchemes() async throws {
        let (root,store,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let id=UUID(),scheme=try await q.saveScheme(name:"  典藏批量  ",templateID:id,output:.epub)
        let restored=AutomationQueue(root:root.appendingPathComponent("queue"),projects:store),schemes=try await restored.schemes()
        XCTAssertEqual(schemes.first?.id,scheme.id);XCTAssertEqual(schemes.first?.name,"典藏批量");XCTAssertEqual(schemes.first?.templateID,id);XCTAssertEqual(schemes.first?.output,.epub)
        try await restored.deleteScheme(scheme.id);let empty=try await restored.schemes();XCTAssertTrue(empty.isEmpty)
    }
    func testLossyPolicyAndMissingSource() async throws {
        let (root,_,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let file=root.appendingPathComponent("book.epub"),book=try BookEngine.parse(Data("正文".utf8),format:.txt);let raw=try BookEngine.export(book,as:.epub);try raw.write(to:file)
        var options=AutomationOptions();options.output = .txt
        let b=try await q.enqueue([.file(file,nil),.file(root.appendingPathComponent("missing.txt"),nil)],options:options);try await q.resume(b.id);_ = try await q.runNext(b.id)
        let failed=try await q.read(b.id);XCTAssertEqual(failed.jobs.map(\.status),[.failed,.failed]);XCTAssertFalse(failed.jobs[1].staged)
        options.allowLossy=true;let allowed=try await q.enqueue([.file(file,nil)],options:options);try await q.resume(allowed.id);_ = try await q.runNext(allowed.id);let end=try await q.read(allowed.id);XCTAssertEqual(end.jobs[0].status,.completedWithWarnings);XCTAssertEqual(try Data(contentsOf:file),raw)
    }
    func testCancelledRunnerCannotPublish()async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("input.txt");try Data("正文".utf8).write(to:source)
        let queue=AutomationQueue(root:root.appendingPathComponent("queue"),projects:ProjectStore(root:root.appendingPathComponent("projects")))
        let batch=try await queue.enqueue([.file(source,nil)]);try await queue.resume(batch.id)
        let runner=Task{while !Task.isCancelled{await Task.yield()};return try await queue.runNext(batch.id)}
        runner.cancel();_=try await runner.value
        let final=try await queue.read(batch.id),outputs=try await queue.outputs(batch.id)
        XCTAssertEqual(final.jobs.first?.status,.cancelled);XCTAssertTrue(final.paused);XCTAssertTrue(outputs.isEmpty)
    }


    func testInterruptedOutputCleanupPreservesCommittedJobsAndInputs() async throws {
        let (root,store,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let fm=FileManager.default,source=root.appendingPathComponent("source.txt")
        try Data("正文".utf8).write(to:source)
        let batch=try await q.enqueue([.file(source,nil),.file(source,nil),.file(source,nil)])
        try await q.resume(batch.id);_ = try await q.runNext(batch.id)
        let completed=try await q.outputs(batch.id)
        XCTAssertEqual(completed.count,1)
        let original=try Data(contentsOf:completed[0])
        let dir=root.appendingPathComponent("queue").appendingPathComponent(batch.id.uuidString)
        var interrupted=try await q.read(batch.id)
        interrupted.jobs[1].status = .running;interrupted.jobs[1].phase = .committing
        interrupted.jobs[1].outputName="orphan.epub";interrupted.jobs[1].outputDigest="uncommitted"
        for job in interrupted.jobs.dropFirst(){
            let folder=dir.appendingPathComponent(job.id.uuidString)
            for name in ["work","output"]{
                let transient=folder.appendingPathComponent(name)
                try fm.createDirectory(at:transient,withIntermediateDirectories:true)
                try Data([1,2,3]).write(to:transient.appendingPathComponent("orphan"))
            }
        }
        try JSONEncoder().encode(interrupted).write(to:dir.appendingPathComponent("batch.json"),options:.atomic)
        let restored=AutomationQueue(root:root.appendingPathComponent("queue"),projects:store)
        try await restored.recover();try await restored.recover()
        let recovered=try await restored.read(batch.id)
        XCTAssertTrue(recovered.paused)
        XCTAssertEqual(recovered.jobs.map(\.status),[.completed,.queued,.queued])
        XCTAssertNil(recovered.jobs[1].phase);XCTAssertNil(recovered.jobs[1].outputName);XCTAssertNil(recovered.jobs[1].outputDigest)
        for job in recovered.jobs.dropFirst(){
            let folder=dir.appendingPathComponent(job.id.uuidString)
            XCTAssertFalse(fm.fileExists(atPath:folder.appendingPathComponent("work").path))
            XCTAssertFalse(fm.fileExists(atPath:folder.appendingPathComponent("output").path))
            XCTAssertTrue(fm.fileExists(atPath:folder.appendingPathComponent("input").appendingPathComponent("source.txt").path))
        }
        XCTAssertEqual(try Data(contentsOf:completed[0]),original)
        try await restored.resume(batch.id);while try await restored.runNext(batch.id){}
        let outputs=try await restored.outputs(batch.id)
        XCTAssertEqual(outputs.count,3)
    }
    func testOutputIntegrityRejectsTamperingAndReadsLegacyManifest() async throws {
        let (root,store,q)=try fixture();defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("source.txt")
        try Data("正文".utf8).write(to:source)
        let batch=try await q.enqueue([.file(source,nil)])
        try await q.resume(batch.id);_ = try await q.runNext(batch.id)
        let outputs=try await q.outputs(batch.id),url=try XCTUnwrap(outputs.first)
        let original=try Data(contentsOf:url)
        var manifest=try await q.read(batch.id)
        XCTAssertEqual(manifest.jobs[0].outputDigest,ContentDigest.sha256(original))
        var tampered=original;tampered[0] ^= 1;try tampered.write(to:url)
        do{_ = try await q.outputs(batch.id);XCTFail("tampered output accepted")}catch{}
        do{_ = try await q.archiveOutputs(batch.id);XCTFail("tampered archive accepted")}catch{}
        try original.write(to:url)
        manifest.jobs[0].outputDigest=nil
        let file=root.appendingPathComponent("queue").appendingPathComponent(batch.id.uuidString).appendingPathComponent("batch.json")
        try JSONEncoder().encode(manifest).write(to:file,options:.atomic)
        let restored=AutomationQueue(root:root.appendingPathComponent("queue"),projects:store)
        let legacy=try await restored.outputs(batch.id)
        XCTAssertEqual(legacy,[url])
        let read=try await restored.read(batch.id)
        XCTAssertNil(read.jobs[0].outputDigest)
    }
}

extension AutomationQueueTests {
    func testReviewSurvivesRestartButDoesNotApproveChangedSnapshotOrOtherJob() async throws {
        let (root, store, queue) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("input.txt")
        let raw = Data("私密原文\n【章评】私密原文".utf8)
        try raw.write(to: source)
        var options = AutomationOptions()
        options.output = .txt
        options.refinement = try RefinementRecipe(name: "整理", presets: [], literal: ReplaceRule("私密原文", "替换内容"))
        let batch = try await queue.enqueue([.file(source, nil), .file(source, nil)], options: options)
        try await queue.resume(batch.id)
        while try await queue.runNext(batch.id) {}
        let reviewed = try await queue.read(batch.id)
        XCTAssertEqual(reviewed.jobs.map(\.status), [.needsConfirmation, .needsConfirmation])
        let first = reviewed.jobs[0], second = reviewed.jobs[1]
        try await queue.retry(batch.id, job: first.id, confirmChanges: true)
        let dir = root.appendingPathComponent("queue")
        let snapshot = dir.appendingPathComponent(batch.id.uuidString).appendingPathComponent(first.id.uuidString)
            .appendingPathComponent("input/input.txt")
        try Data("另一本私密原文".utf8).write(to: snapshot)
        let resumed = AutomationQueue(root: dir, projects: store)
        try await resumed.recover()
        try await resumed.resume(batch.id)
        _ = try await resumed.runNext(batch.id)
        let stale = try await resumed.read(batch.id)
        XCTAssertEqual(stale.jobs.map(\.status), [.needsConfirmation, .needsConfirmation])
        let none = try await resumed.outputs(batch.id)
        XCTAssertTrue(none.isEmpty)
        try await resumed.retry(batch.id, job: second.id, confirmChanges: true)
        _ = try await resumed.runNext(batch.id)
        let files = try await resumed.outputs(batch.id)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(files.first)), Data("替换内容\n【章评】私密原文".utf8))
        let report = try await resumed.reportFile(batch.id)
        let shared = String(decoding: try Data(contentsOf: report), as: UTF8.self)
        for secret in ["私密原文", "替换内容", "reviewDigest"] { XCTAssertFalse(shared.contains(secret)) }
        XCTAssertEqual(try Data(contentsOf: source), raw)
    }
}

extension AutomationQueueTests {
    func testUnreadableAndIncompleteBatchesDoNotBlockHealthyRecovery() async throws {
        let (root, store, queue) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.appendingPathComponent("queue")
        let source = root.appendingPathComponent("input.txt")
        try Data("原文".utf8).write(to: source)
        let broken = try await queue.enqueue([.file(source, nil)])
        let badManifest = base.appendingPathComponent(broken.id.uuidString).appendingPathComponent("batch.json")
        let brokenBytes = Data("{truncated".utf8)
        try brokenBytes.write(to: badManifest)
        let partial = UUID(), folder = base.appendingPathComponent(partial.uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var batch = try await queue.enqueue([.file(source, nil), .file(source, nil)])
        batch.paused = false
        batch.jobs[0].status = .running
        batch.jobs[0].phase = .committing
        batch.jobs[0].attempts = 1
        let manifest = base.appendingPathComponent(batch.id.uuidString).appendingPathComponent("batch.json")
        try JSONEncoder().encode(batch).write(to: manifest, options: .atomic)

        let next = AutomationQueue(root: base, projects: store)
        let report = try await next.recover()
        XCTAssertEqual(Set(report.unavailable), [broken.id, partial])
        XCTAssertEqual(report.resumedAsPaused[batch.id], 1)
        let inventory = try await next.inventory()
        XCTAssertEqual(Set(inventory.unavailable), [broken.id, partial])
        let recovered = try XCTUnwrap(inventory.batches.first)
        XCTAssertEqual(inventory.batches.count, 1)
        XCTAssertTrue(recovered.paused)
        XCTAssertEqual(recovered.jobs.map(\.status), [.queued, .queued])
        XCTAssertNil(recovered.jobs[0].phase)
        let second = try await next.recover()
        XCTAssertTrue(second.resumedAsPaused.isEmpty)
        try await next.resume(batch.id)
        while try await next.runNext(batch.id) {}
        let outputs = try await next.outputs(batch.id)
        XCTAssertEqual(outputs.count, 2)
        XCTAssertEqual(try Data(contentsOf: badManifest), brokenBytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
    }

    func testResumeRepairsInterruptedCommitWithoutRelaunchOrImplicitReview() async throws {
        let (root, _, queue) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("input.txt")
        try Data("正文".utf8).write(to: source)
        var batch = try await queue.enqueue([.file(source, nil), .file(source, nil)])
        batch.jobs[0].status = .running
        batch.jobs[0].attempts = 1
        batch.jobs[0].phase = .committing
        batch.jobs[1].status = .needsConfirmation
        let dir = root.appendingPathComponent("queue").appendingPathComponent(batch.id.uuidString)
        try JSONEncoder().encode(batch).write(to: dir.appendingPathComponent("batch.json"), options: .atomic)
        try await queue.resume(batch.id)
        while try await queue.runNext(batch.id) {}
        let recovered = try await queue.read(batch.id)
        XCTAssertEqual(recovered.jobs.map(\.status), [.completed, .needsConfirmation])
        XCTAssertEqual(recovered.jobs[0].attempts, 2)
        XCTAssertFalse(recovered.jobs[1].confirmed)
        let outputs = try await queue.outputs(batch.id)
        XCTAssertEqual(outputs.count, 1)
    }
}
