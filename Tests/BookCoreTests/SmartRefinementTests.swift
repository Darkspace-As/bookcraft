import Foundation
import XCTest
@testable import BookCore

final class SmartRefinementTests: XCTestCase {
    private func withProject(_ data: Data, extension suffix: String,
                             _ run: (ProjectStore, ProjectDraft, URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("book." + suffix)
        try data.write(to: url)
        let store = ProjectStore(root: root.appendingPathComponent("projects"))
        try run(store, store.importFile(url), url)
    }

    func testInspectionPreviewRecoveryAndUndo() throws {
        let raw = Data("第一章\n正文  \n\n\n请记住本站域名\n零\u{200B}宽\n第一章\n末尾".utf8)
        try withProject(raw, extension: "txt") { store, draft, url in
            let report = try store.inspectRefinement(draft)
            XCTAssertTrue(report.findings.contains { $0.issue == .trailingWhitespace })
            XCTAssertTrue(report.findings.contains { $0.issue == .extraBlankLines })
            XCTAssertTrue(report.findings.contains { $0.issue == .possibleNotice })
            XCTAssertTrue(report.findings.contains { $0.issue == .duplicateHeading })
            XCTAssertTrue(report.findings.contains { $0.issue == .zeroWidthSpace })
            let preview = try store.previewRefinement(draft, presets: [.trailingWhitespace, .extraBlankLines])
            XCTAssertTrue(preview.canApply)
            XCTAssertEqual(preview.rules.map(\.matches), [1, 1])
            XCTAssertEqual(preview.changedUnits, 1)
            XCTAssertNil(try store.recovery(draft.id))
            XCTAssertTrue(try store.book(draft).chapters[0].text.contains("正文  "))
            let applied = try store.applyRefinement(preview, to: draft)
            let text = try store.book(applied).chapters[0].text
            XCTAssertTrue(text.contains("正文\n\n请记住本站域名"))
            XCTAssertTrue(text.contains("\u{200B}"))
            XCTAssertEqual(try store.recovery(draft.id)?.editorHistory?.cursor, 2)
            XCTAssertEqual(try store.read(draft.id).revision, draft.revision)
            let saved = try store.save(applied)
            let undoOne = try store.undoEdit(saved)
            let undoTwo = try store.undoEdit(undoOne)
            XCTAssertEqual(try store.book(undoTwo).chapters[0].text, String(decoding: raw, as: UTF8.self))
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }

    func testFixedRulesHandleLongLinesAndBlankRuns() throws {
        let long = String(repeating: "a", count: 2_100_000)
        let input = long + " \t　\n\n\n\n\n\n\n末尾  "
        let trimmed = try SmartRefinement.transform(.refineText(.trailingWhitespace), in: input)
        XCTAssertEqual(trimmed.1, 2)
        let collapsed = try SmartRefinement.transform(.refineText(.extraBlankLines), in: trimmed.0)
        XCTAssertEqual(collapsed.1, 5)
        XCTAssertEqual(collapsed.0, long + "\n\n末尾")
        XCTAssertEqual(try SmartRefinement.transform(.refineText(.extraBlankLines), in: collapsed.0).1, 0)
        XCTAssertEqual(try SmartRefinement.transform(.refineText(.trailingWhitespace), in: collapsed.0).1, 0)
        XCTAssertThrowsError(try SmartRefinement.transform(.refineText(.zeroWidthSpace), in: "abc"))
    }

    func testBatchReportRoundTripAndExcerptRedaction() throws {
        let raw = Data("私密正文  \n\n\n末尾".utf8)
        try withProject(raw, extension: "txt") { store, draft, _ in
            let recipe = try RefinementRecipe(name: "标准清洗", presets: [.trailingWhitespace, .extraBlankLines])
            let preview = try store.previewRefinement(draft, presets: recipe.presets)
            let report = AutomationRefinementReport(recipe: recipe, preview: preview)
            let restored = try JSONDecoder().decode(AutomationRefinementReport.self, from: JSONEncoder().encode(report))
            XCTAssertEqual(restored.recipeName, recipe.name)
            XCTAssertEqual(restored.rules.map(\.matches), [1, 1])
            XCTAssertEqual(restored.changedUnits, 1)
            XCTAssertFalse(restored.examples.isEmpty)
            let sanitized = report.withoutExcerpts()
            XCTAssertTrue(sanitized.examples.isEmpty)
            XCTAssertFalse(report.examples.isEmpty)
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(sanitized), as: UTF8.self).contains("私密正文"))
        }
    }

    func testRenderedComparisonDoesNotWriteProjectOrExport() throws {
        let raw = Data("第一章\n甲原文\n第二章\n乙原文".utf8)
        try withProject(raw, extension: "txt") { store, draft, url in
            let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("原文", "修订"))
            let comparison = try store.compareRefinementPublications(preview, to: draft)
            XCTAssertTrue(comparison.aligned)
            XCTAssertEqual(comparison.before.documentCount, comparison.after.documentCount)
            XCTAssertTrue(try comparison.before.materialize().chapters.map(\.text).joined().contains("甲原文"))
            XCTAssertTrue(try comparison.after.materialize().chapters.map(\.text).joined().contains("甲修订"))
            XCTAssertTrue(try comparison.after.previewHTML(page: 0, design: comparison.design).contains("修订"))
            XCTAssertNil(try store.recovery(draft.id))
            XCTAssertEqual(try store.read(draft.id).revision, draft.revision)
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.root.appendingPathComponent("Exports").path))
            XCTAssertEqual(try Data(contentsOf: url), raw)
            var changed = draft
            changed.title = "另一次编辑"
            XCTAssertThrowsError(try store.compareRefinementPublications(preview, to: changed))
        }
    }

    func testNoMatchAndStaleUnsavedPreview() throws {
        try withProject(Data("原书内容".utf8), extension: "txt") { store, draft, _ in
            let empty = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("不存在", ""))
            XCTAssertFalse(empty.canApply)
            XCTAssertThrowsError(try store.applyRefinement(empty, to: draft))
            let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("原书", "新书"))
            var changed = draft
            changed.title = "另一次未保存编辑"
            XCTAssertThrowsError(try store.applyRefinement(preview, to: changed))
            XCTAssertNil(try store.recovery(draft.id))
            let saved = try store.commitEdits(draft, operations: [.replaceText(ReplaceRule("原书", "其他"))])
            XCTAssertThrowsError(try store.applyRefinement(preview, to: draft))
            XCTAssertEqual(try store.read(draft.id).revision, saved.revision)
        }
    }

    func testSelectedNoticesOnlyAndUndo() throws {
        let text = "第一章\n请记住本站域名\n正文\n请记住本站域名\n结尾"
        let raw = Data(text.utf8)
        try withProject(raw, extension: "txt") { store, draft, url in
            let review = try store.reviewNotices(draft)
            XCTAssertEqual(review.eligibleCount, 2)
            let target = try XCTUnwrap(review.candidates.last?.id)
            let preview = try store.previewNoticeRemoval(draft, review: review, selected: [target])
            XCTAssertEqual(preview.rules.first?.matches, 1)
            XCTAssertNil(try store.recovery(draft.id))
            let applied = try store.applyRefinement(preview, to: draft)
            XCTAssertEqual(try store.book(applied).chapters[0].text, "第一章\n请记住本站域名\n正文\n结尾")
            XCTAssertThrowsError(try store.previewNoticeRemoval(applied, review: review, selected: [target]))
            let saved = try store.save(applied)
            XCTAssertEqual(try store.book(store.undoEdit(saved)).chapters[0].text, text)
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }

    func testNoticePagingAndSelectionIsolation() throws {
        let raw = Data(Array(repeating: "请记住本站域名\n正文", count: 205).joined(separator: "\n").utf8)
        try withProject(raw, extension: "txt") { store, draft, _ in
            let first = try store.reviewNotices(draft)
            let next = try store.reviewNotices(draft, offset: 200)
            XCTAssertEqual(first.eligibleCount, 205)
            XCTAssertEqual(first.candidates.count, 200)
            XCTAssertTrue(first.hasNext)
            XCTAssertFalse(first.hasPrevious)
            XCTAssertEqual(next.candidates.count, 5)
            XCTAssertTrue(next.hasPrevious)
            XCTAssertFalse(next.hasNext)
            XCTAssertEqual(next.offset, 200)
            let target = try XCTUnwrap(next.candidates.first?.id)
            XCTAssertThrowsError(try store.previewNoticeRemoval(draft, review: first, selected: [target]))
            let preview = try store.previewNoticeRemoval(draft, review: next, selected: [target])
            let edited = try store.applyRefinement(preview, to: draft)
            XCTAssertEqual(try store.reviewNotices(edited).eligibleCount, 204)
            XCTAssertThrowsError(try store.reviewNotices(draft, offset: 400))
            XCTAssertThrowsError(try store.reviewNotices(draft, offset: 1))
        }
    }

    func testNoticeTargetValidation() throws {
        let chapters = [Chapter(title: "书", text: "正文\n请记住本站域名\n结尾")]
        let target = RefinementNoticeTarget.line(chapter: 0, index: 1)
        let wrong = RefinementNoticeEdit(target: target, expected: "最新网址")
        let correct = RefinementNoticeEdit(target: target, expected: "请记住本站域名")
        XCTAssertThrowsError(try NoticeRefinement.applyTXT([wrong], chapters: chapters))
        XCTAssertThrowsError(try NoticeRefinement.applyTXT([correct, correct], chapters: chapters))
        XCTAssertThrowsError(try NoticeRefinement.applyTXT([.init(target: .line(chapter: 0, index: 0), expected: "正文")], chapters: chapters))
        XCTAssertEqual(try NoticeRefinement.applyTXT([correct], chapters: chapters)[0].text, "正文\n结尾")
    }

    func testSequenceCandidatesRespectVolumeBoundaries() throws {
        let raw = Data("第一卷\n第一章\n正文\n第三章\n正文\n第二章\n正文\n第二卷\n第一章\n正文\n第二章\n正文".utf8)
        try withProject(raw, extension: "txt") { store, draft, _ in
            let findings = try store.inspectRefinement(draft).findings
            XCTAssertEqual(findings.first(where: { $0.issue == .chapterGap })?.count, 1)
            XCTAssertEqual(findings.first(where: { $0.issue == .chapterOrder })?.count, 1)
            XCTAssertNil(findings.first(where: { $0.issue == .duplicateHeading }))
        }
    }

    func testRecipeRoundTripAndInvalidCatalog() throws {
        let recipe = try RefinementRecipe(name: "网文整理", presets: [.extraBlankLines, .trailingWhitespace],
                                          literal: ReplaceRule("多余文字", ""))
        let decoded = try RefinementRecipeCatalog.decode(RefinementRecipeCatalog.encode([recipe]))
        XCTAssertEqual(decoded.first?.id, recipe.id)
        XCTAssertEqual(decoded.first?.presets, [.trailingWhitespace, .extraBlankLines])
        XCTAssertEqual(decoded.first?.literal?.pattern, "多余文字")
        XCTAssertFalse(recipe.supports(.epub))
        XCTAssertThrowsError(try RefinementRecipeCatalog.encode([recipe, recipe]))
        XCTAssertThrowsError(try RefinementRecipe(name: "错误", presets: [], literal: ReplaceRule("x", "", regex: true)))
        XCTAssertThrowsError(try RefinementRecipeCatalog.decode(Data("broken".utf8)))
    }

    func testEPUBNoticeReviewRetainsMarkupAndLinks() throws {
        let source = try BookEngine.parse(Data("正文".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(source, as: .epub))
        files["EPUB/c1.xhtml"] = Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>书</title></head><body><h1>第一章</h1><p id=\"ad\">请记住本站域名</p><p>请记住本站域名</p><p>正文<a href=\"#ad\">注</a></p><aside><p>最新网址</p></aside></body></html>".utf8)
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter { $0 != "mimetype" }.sorted().map { ($0, files[$0]!) })
        try withProject(raw, extension: "epub") { store, draft, url in
            let review = try store.reviewNotices(draft)
            XCTAssertEqual(review.eligibleCount, 2)
            let target = try XCTUnwrap(review.candidates.first?.id)
            let preview = try store.previewNoticeRemoval(draft, review: review, selected: [target])
            let applied = try store.applyRefinement(preview, to: draft)
            let saved = try store.save(applied)
            let book = try store.book(saved)
            let html = String(decoding: try XCTUnwrap(book.resourceData(at: "EPUB/c1.xhtml")), as: UTF8.self)
            XCTAssertTrue(html.contains("<p id=\"ad\"></p>"))
            XCTAssertTrue(html.contains("<p>请记住本站域名</p>"))
            XCTAssertTrue(html.contains("href=\"#ad\""))
            XCTAssertTrue(html.contains("<aside><p>最新网址</p></aside>"))
            XCTAssertEqual(try ProfessionalEditor.validate(book).errors, [])
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }

    func testRefinementProtectsMarkedAnnotationsAndLegacyHistory() throws {
        let source = try BookEngine.parse(Data("正文".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(source, as: .epub))
        let original = "<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><head><title>书</title></head><body><p id=\"body\">最新网址</p><section class=\"paragraph-comment\"><p id=\"comment\">最新网址</p></section><div role=\"doc-footnote\"><p id=\"note\">最新网址</p></div><p class=\"chapter-comment\">最新网址</p><div class=\"comment\"><p>最新网址</p></div><p>其他正文</p></body></html>"
        files["EPUB/c1.xhtml"] = Data(original.utf8)
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        try withProject(raw, extension: "epub") { store, draft, url in
            let review = try store.reviewNotices(draft)
            XCTAssertEqual(review.eligibleCount, 1)
            let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("最新网址", "已修复"))
            XCTAssertEqual(preview.rules.first?.matches, 1)
            let applied = try store.applyRefinement(preview, to: draft)
            let book = try store.book(applied)
            let html = String(decoding: try XCTUnwrap(book.resourceData(at:"EPUB/c1.xhtml")), as: UTF8.self)
            XCTAssertEqual(html, original.replacingOccurrences(of:"id=\"body\">最新网址", with:"id=\"body\">已修复"))
            let legacy = try store.edit(draft, operation:.replaceText(ReplaceRule("最新网址","旧操作")))
            let oldBook = try store.book(legacy)
            let oldHTML = String(decoding: try XCTUnwrap(oldBook.resourceData(at:"EPUB/c1.xhtml")), as: UTF8.self)
            XCTAssertTrue(oldHTML.contains("id=\"comment\">旧操作"))
            XCTAssertEqual(try Data(contentsOf:url),raw)
        }
    }

    func testEPUBPreviewUsesSameSafeTextLeaves() throws {
        let source = try BookEngine.parse(Data("正文".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(source, as: .epub))
        files["EPUB/c1.xhtml"] = Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>书</title><link href=\"style.css\" rel=\"stylesheet\"/></head><body><p id=\"p\">待修正文字</p><p>待修正文字<a id=\"r\" href=\"#n\">1</a></p><aside id=\"n\"><p>段评<a href=\"#r\">返</a></p></aside></body></html>".utf8)
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter { $0 != "mimetype" }.sorted().map { ($0, files[$0]!) })
        try withProject(raw, extension: "epub") { store, draft, url in
            XCTAssertThrowsError(try store.previewRefinement(draft, presets: [.trailingWhitespace]))
            let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("待修正文字", "已修正文字"))
            XCTAssertEqual(preview.rules.first?.matches, 1)
            XCTAssertEqual(preview.changedUnits, 1)
            let saved = try store.save(store.applyRefinement(preview, to: draft))
            let book = try store.book(saved)
            let html = String(decoding: try XCTUnwrap(book.resourceData(at: "EPUB/c1.xhtml")), as: UTF8.self)
            XCTAssertTrue(html.contains("已修正文字</p>"))
            XCTAssertTrue(html.contains("待修正文字<a id=\"r\" href=\"#n\">"))
            XCTAssertEqual(try ProfessionalEditor.validate(book).errors, [])
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }
}
