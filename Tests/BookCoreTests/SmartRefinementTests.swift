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
