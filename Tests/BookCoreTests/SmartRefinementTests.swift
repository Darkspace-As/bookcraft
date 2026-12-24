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

extension SmartRefinementTests {
    func testProtectedTXTThroughRecoveryRedoAndBothExports() throws {
        let notes = "  【书评】原文  \n[章评]原文\u{200B}\n【段评】最新网址\n[脚注]原文\n【尾注】原文\t"
        let raw = Data(("原文  \n" + notes + "\n原\u{200B}文\n最新网址").utf8)
        try withProject(raw, extension: "txt") { store, draft, url in
            var original = draft, details = BookDetails()
            details.review = "独立书评原文"
            details.publisher = "示例出版社"
            original.details = details
            let issues = try store.inspectRefinement(original).findings
            for issue in [RefinementIssue.trailingWhitespace, .zeroWidthSpace, .possibleNotice] {
                XCTAssertEqual(issues.first { $0.issue == issue }?.count, 1)
            }
            let crossing = try store.previewRefinement(original, presets: [], literal: ReplaceRule("\n  【书评】", ""))
            XCTAssertFalse(crossing.canApply)
            let preview = try store.previewRefinement(original, presets: [.zeroWidthSpace, .trailingWhitespace],
                                                       literal: ReplaceRule("原文", "修订"))
            XCTAssertEqual(preview.rules.map(\.matches), [1, 1, 2])
            XCTAssertNil(try store.recovery(draft.id))
            let applied = try store.applyRefinement(preview, to: original)
            let review = try store.reviewNotices(applied)
            XCTAssertEqual(review.eligibleCount, 1)
            let removal = try store.previewNoticeRemoval(applied, review: review, selected: [XCTUnwrap(review.candidates.first).id])
            _ = try store.applyRefinement(removal, to: applied)
            let reopenedStore = ProjectStore(root: store.root)
            let recovered = try XCTUnwrap(reopenedStore.recovery(draft.id))
            let undone = try reopenedStore.undoEdit(recovered)
            XCTAssertTrue(try reopenedStore.book(undone).chapters[0].text.hasSuffix("\n最新网址"))
            let saved = try reopenedStore.save(reopenedStore.undoEdit(undone, redo: true))
            let reopened = try store.read(saved.id)
            XCTAssertNil(try store.recovery(saved.id))
            let expected = "修订\n" + notes + "\n修订"
            XCTAssertEqual(try store.book(reopened).details, details)
            XCTAssertEqual(try Data(contentsOf: store.export(reopened, format: .txt)), Data(expected.utf8))
            let epub = try BookEngine.load(store.export(reopened, format: .epub))
            XCTAssertTrue(epub.chapters[0].text.contains("【段评】最新网址"))
            XCTAssertTrue(epub.chapters[0].text.contains("[脚注]原文"))
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }

    func testLegacyTXTReplayAndInvalidRefinement() throws {
        try withProject(Data("【脚注】原文  \n正文".utf8), extension: "txt") { store, draft, _ in
            let legacy = Data(#"{"operations":[{"replaceText":{"_0":{"pattern":"原文","replacement":"改过","regex":false}}},{"refineText":{"_0":"trailingWhitespace"}}],"cursor":2}"#.utf8)
            var old = draft
            old.editorHistory = try JSONDecoder().decode(EditorHistory.self, from: legacy)
            XCTAssertEqual(try store.book(old).chapters[0].text, "【脚注】改过\n正文")
            XCTAssertThrowsError(try store.previewRefinement(draft, presets: []))
            XCTAssertThrowsError(try store.previewRefinement(draft, presets: [], literal: ReplaceRule("", "内容")))
            XCTAssertThrowsError(try store.previewRefinement(draft, presets: [], literal: ReplaceRule("\0", "内容")))
            XCTAssertThrowsError(try store.previewRefinement(draft, presets: [.trailingWhitespace, .trailingWhitespace]))
            XCTAssertNil(try store.recovery(draft.id))
        }
    }

    func testEPUBRefinementReplayPreservesNestedNotesLinksAndResources() throws {
        let source = try BookEngine.parse(Data("原书".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(source, as: .epub))
        let html = """
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>原书</title></head><body>
        <p id="body">原文</p><p id="ad">最新网址</p>
        <p><a id="ref" href="#n" epub:type="noteref">原文</a></p>
        <section epub:type="endnotes"><div id="n" epub:type="endnote"><div><p>原文</p><p>最新网址</p></div><a href="#ref">返回</a></div></section>
        <div role="doc-endnotes"><ol><li><p>原文</p></li></ol></div>
        <section class="extra bookcraft-book-review"><div><p>原文</p></div></section>
        <div role="doc-footnote"><section><p>最新网址</p></section></div>
        <p>其他文字</p></body></html>
        """
        let path = "EPUB/c1.xhtml"
        files[path] = Data(html.utf8)
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter { $0 != "mimetype" }.sorted().map { ($0, files[$0]!) })
        try withProject(raw, extension: "epub") { store, draft, url in
            XCTAssertEqual(try store.inspectRefinement(draft).findings.first { $0.issue == .possibleNotice }?.count, 1)
            let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("原文", "修订"))
            XCTAssertEqual(preview.rules.first?.matches, 1)
            let compared = try store.compareRefinementPublications(preview, to: draft)
            let replaced = html.replacingOccurrences(of: "id=\"body\">原文", with: "id=\"body\">修订")
            XCTAssertEqual(try compared.after.materialize().resourceData(at: path), Data(replaced.utf8))
            let applied = try store.applyRefinement(preview, to: draft)
            let review = try store.reviewNotices(applied)
            XCTAssertEqual(review.eligibleCount, 1)
            let removal = try store.previewNoticeRemoval(applied, review: review, selected: [XCTUnwrap(review.candidates.first).id])
            _ = try store.applyRefinement(removal, to: applied)
            let recovery = try XCTUnwrap(store.recovery(draft.id))
            let undone = try store.undoEdit(recovery)
            XCTAssertEqual(try store.book(undone).resourceData(at: path), Data(replaced.utf8))
            let saved = try store.save(store.undoEdit(undone, redo: true))
            let reopened = try ProjectStore(root: store.root).read(saved.id)
            let expected = Data(replaced.replacingOccurrences(of: "id=\"ad\">最新网址", with: "id=\"ad\">").utf8)
            XCTAssertEqual(try store.book(reopened).resourceData(at: path), expected)
            let result = try BookEngine.load(store.export(reopened, format: .epub))
            XCTAssertEqual(result.resourceData(at: path), expected)
            let original = try BookEngine.parse(raw, format: .epub)
            XCTAssertEqual(result.documentPaths, original.documentPaths)
            XCTAssertEqual(result.navigation, original.navigation)
            XCTAssertEqual(try ProfessionalEditor.validate(result).errors, [])
            for (name, bytes) in files where name != path && !name.hasSuffix(".opf") {
                XCTAssertEqual(result.resourceData(at: name), bytes, name)
            }
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }
}

extension SmartRefinementTests {
    func testProfessionalReplacementRejectsStaleDraftAndCheckpointsOnlyAfterConfirmation() throws {
        let raw = Data("原文\n【书评】原文".utf8)
        try withProject(raw, extension: "txt") { store, draft, url in
            let preview = try store.previewReplacement(draft, rule: ReplaceRule("原文", "改写"))
            XCTAssertTrue(preview.changes.canApply)
            XCTAssertTrue(try XCTUnwrap(preview.changes.examples.first).after.contains("【书评】改写"))
            let newer = try store.edit(draft, operation: .replaceChapter(chapter: 0, text: "另一份正文"))
            XCTAssertThrowsError(try store.applyRefinement(preview.changes, to: newer))
            XCTAssertNil(try store.recovery(draft.id))
            let applied = try store.applyRefinement(preview.changes, to: draft)
            XCTAssertEqual(try store.book(XCTUnwrap(store.recovery(draft.id))).chapters[0].text, "改写\n【书评】改写")
            _ = try store.save(applied)
            XCTAssertThrowsError(try store.applyRefinement(preview.changes, to: draft))
            XCTAssertNil(try store.recovery(draft.id))
            XCTAssertEqual(try Data(contentsOf: url), raw)
        }
    }

    func testCoverLayersSurviveRecoverySaveAndVersionRestore() throws {
        let raw = Data("正文".utf8)
        try withProject(raw, extension: "txt") { store, draft, _ in
            let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jf2sAAAAASUVORK5CYII="))
            var next = draft, design = BookDesign()
            let canvas = CoverCanvas(title: "测试图层", author: "作者", usesPhoto: true)
            try design.setCoverComposition(canvas: canvas, background: png, raster: png)
            next.design = design
            try store.checkpoint(next)
            let recovered = try XCTUnwrap(store.recovery(draft.id))
            XCTAssertEqual(recovered.design?.restorableCoverComposition?.canvas, canvas)
            _ = try store.save(recovered)
            let version = try store.createVersion(draft.id, name: "保存图层")
            var reopened = try ProjectStore(root: store.root).read(draft.id)
            XCTAssertEqual(reopened.design?.restorableCoverComposition?.backgroundImage, png)
            reopened.design?.coverImage = nil
            let cleared = try store.save(reopened)
            XCTAssertNil(try store.read(draft.id).design?.savedCoverComposition)
            let restored = try store.restoreVersion(draft.id, version: version.id, expectedModified: cleared.modified)
            XCTAssertEqual(restored.design?.restorableCoverComposition?.canvas, canvas)
            XCTAssertEqual(try store.coverData(restored), png)
        }
    }
}

extension SmartRefinementTests {
    func testRefinementAfterUndoBranchesWithoutReplayingDiscardedEdits() throws {
        let raw = Data("第一行\n第二行\n【段评】第二行".utf8)
        try withProject(raw, extension: "txt") { store, draft, _ in
            let staged = try store.edit(draft, operations: [
                .split(chapter: 0, line: 1, title: "第二节"),
                .replaceLines(chapter: 1, start: 0, count: 1, text: "中间结果"),
                .replaceText(ReplaceRule("中间结果","已撤销"))
            ])
            let base = try store.undoEdit(staged)
            let preview = try store.previewRefinement(base, presets: [], literal: ReplaceRule("中间结果", "最终结果"))
            let revised = try store.applyRefinement(preview, to: base)
            XCTAssertThrowsError(try store.undoEdit(revised, redo: true))
            let saved = try store.save(revised)
            let reopened = try store.read(saved.id)
            XCTAssertEqual(try store.book(reopened).chapters.map(\.text), ["第一行","最终结果\n【段评】第二行"])
            XCTAssertEqual(try store.book(store.undoEdit(reopened)).chapters, try store.book(base).chapters)
        }
    }
}

extension SmartRefinementTests {
    func testLeafCoordinatesWithEntitiesCommentsAndMixedMarkup() throws {
        let source = try BookEngine.parse(Data("示例".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(source, as: .epub))
        let path = "EPUB/c1.xhtml"
        let html = """
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>原书</title></head><body>
        <h1>章节</h1><p>甲<!--保留-->乙</p><p><![CDATA[甲乙]]></p><p>甲<em>乙</em></p>
        <div class="paragraph-comment"><p>甲&amp;乙</p></div><p></p>
        <p id="body">甲&#38;乙</p><p>最新网址</p></body></html>
        """
        files[path] = Data(html.utf8)
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter { $0 != "mimetype" }.sorted().map { ($0, files[$0]!) })
        try withProject(raw, extension: "epub") { store, draft, _ in
            let manual = try ProfessionalEditor.paragraphs(store.book(draft), path: path)
            XCTAssertEqual(manual.map(\.text), ["章节", "甲&乙", "", "甲&乙", "最新网址"])
            let review = try store.reviewNotices(draft)
            XCTAssertEqual(review.candidates.first?.id, .paragraph(path: path, index: 4))
            let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("甲&乙", "正文"))
            XCTAssertEqual(preview.rules.first?.matches, 1)
            let applied = try store.applyRefinement(preview, to: draft)
            let exported = try BookEngine.load(store.export(applied, format: .epub))
            let expected = html.replacingOccurrences(of: "甲&#38;乙", with: "正文")
            XCTAssertEqual(exported.resourceData(at: path), Data(expected.utf8))
        }
    }
}
