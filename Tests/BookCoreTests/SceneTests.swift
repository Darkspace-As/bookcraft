import Foundation
import XCTest
@testable import BookCore

final class SceneTests: XCTestCase {
    func testScenesAndProtectedJourney() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = ProjectStore(root:root.appendingPathComponent("book"))
        let source = root.appendingPathComponent("messy.txt")
        let tail = "【诗歌】\n落月  \n\n\n江心\n【书评】请下载客户端继续阅读\n作者后记\n本章未完，点击下一页\n原文 https://example.org"
        let text = "第一卷 渡口\n第一章 雨\n風來  \n\n\n本章未完，点击下一页\n第二章 雨\n请下载客户端继续阅读\n第一章 雨\n" + tail
        try Data(text.utf8).write(to:source)
        let d = try store.importFile(source)
        let scenes = RefinementScene.all
        XCTAssertEqual(Set(scenes.map(\.id)).count,8)
        XCTAssertThrowsError(try store.previewRefinement(d,presets:scenes[6].recipe.presets))
        let preview = try store.previewRefinement(d,presets:[.proseClean,.downloadHints,.outline,.simplify])
        let applied = try store.applyRefinement(preview,to:d)
        let saved = try store.save(applied)
        let final = try store.book(store.read(saved.id))
        XCTAssertEqual(final.chapters.count,4)
        XCTAssertEqual(try store.chapterIdentities(saved).count,4)
        XCTAssertEqual(final.chapters.map(\.text).joined(separator:"\n"),"第一卷 渡口\n第一章 雨\n风来\n\n第二章 雨\n第一章 雨\n"+tail)
        XCTAssertFalse(try store.previewRefinement(saved,presets:[.proseClean,.downloadHints,.outline,.simplify]).canApply)
        XCTAssertEqual(try store.book(store.undoEdit(saved)).chapters.count,1)
        XCTAssertEqual(try String(contentsOf:source,encoding:.utf8),text)
        let exported = try store.export(saved,format:.epub)
        let epub = try store.importFile(exported)
        for scene in [scenes[5],scenes[6]] {
            let check = try store.previewRefinement(epub,presets:scene.recipe.presets)
            XCTAssertTrue(check.rules.contains { $0.title == "资源或链接错误" && $0.matches == 0 })
        }
    }
}

extension AutomationQueueTests {
    func testFontAndSceneSurviveLegacyFalseAndFrozenBatch() async throws {
        let (root,store,queue) = try fixture()
        defer { try? FileManager.default.removeItem(at:root) }
        let file = root.appendingPathComponent("one.txt")
        try Data("一\n本章未完，点击下一页\n一".utf8).write(to:file)
        let draft = try store.importFile(file)
        let library = TemplateStore(root:root.appendingPathComponent("templates"))
        var recipe = TemplateEngine.preset(.classic)
        recipe.design?.fontData = fixtureFont
        recipe.design?.fontEmbeddingAuthorized = false
        recipe.design?.typography?.font = .embedded
        let input = try library.save(name:"一",kind:.complete,recipe:recipe)
        let archive = try library.export(input)
        let migrated = try library.importArchive(archive,confirmFont:false)
        let single = try TemplateEngine.prepare(migrated,for:draft,store:store,confirmFont:false).draft
        let html = try PreviewRenderer.html(book:store.book(single),page:0,design:single.design)
        XCTAssertTrue(html.contains("data:font/ttf"))
        let singleURL = try store.export(single,format:.epub)
        XCTAssertTrue(try ZIP.read(Data(contentsOf:singleURL)).values.contains(fixtureFont))
        var options = AutomationOptions()
        options.output = .epub; options.confirmFont = false
        options.refinement = RefinementScene.all[1].recipe
        let batch = try await queue.enqueue([.project(draft.id)],template:migrated,options:options)
        try await queue.resume(batch.id)
        _ = try await queue.runNext(batch.id)
        let review = try await queue.read(batch.id)
        XCTAssertEqual(review.jobs[0].status,.needsConfirmation)
        try await queue.retry(batch.id,job:review.jobs[0].id,confirmChanges:true)
        _ = try await queue.runNext(batch.id)
        let urls = try await queue.outputs(batch.id)
        let url = try XCTUnwrap(urls.first)
        XCTAssertTrue(try ZIP.read(Data(contentsOf:url)).values.contains(fixtureFont))
        XCTAssertFalse(try BookEngine.load(url).chapters.contains { $0.text.contains("本章未完") })
    }
}
