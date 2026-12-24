import Foundation
import XCTest
@testable import BookCore

final class TextQualityHintsTests: XCTestCase {
    func testWrappedRulePreservesNonCandidateBoundaries() throws {
        let left = "这是一段来自书籍的中文正文句子用来模拟下载以后产生的意外断行位置"
        let right = "后续正文继续叙述故事"
        let original = left + "\n" + right + "。\n\n第一章\n" + left + "\n　　新段落保留原有缩进\n"
        XCTAssertTrue(TextQualityHints.likelyWrapped(left, right))
        let (result, count) = try TextQualityHints.joinWrapped(original)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(result, left + right + "。\n\n第一章\n" + left + "\n　　新段落保留原有缩进\n")
        XCTAssertEqual(try TextQualityHints.joinWrapped("甲\r\n乙").0, "甲\r\n乙")
        XCTAssertEqual(try TextQualityHints.joinWrapped("").0, "")
        XCTAssertEqual(try TextQualityHints.joinWrapped("\n\n").0, "\n\n")
    }

    func testHintsDoNotFlagExpressivePunctuationOrShortRepeats() {
        XCTAssertFalse(TextQualityHints.suspiciousPunctuation("真的？！……！！"))
        XCTAssertTrue(TextQualityHints.suspiciousPunctuation("他说，，这不对"))
        XCTAssertFalse(TextQualityHints.likelyDuplicate("好", "好"))
        let line = "山间的清风拂过寂静的树林和河岸。"
        XCTAssertTrue(TextQualityHints.likelyDuplicate(line, line))
        XCTAssertFalse(TextQualityHints.likelyWrapped(line, "第二章"))
    }

    func testProjectReviewAndUndoOfWrappedRule() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("book.txt")
        let left = "这是一段来自书籍的中文正文句子用来模拟下载以后产生的意外断行位置"
        let repeated = "山间的清风拂过寂静的树林和河岸。"
        let raw = Data((left + "\n继续叙述故事。\n" + repeated + "\n" + repeated + "\n他说，，再见。").utf8)
        try raw.write(to: source)
        let store = ProjectStore(root: root.appendingPathComponent("projects"))
        let draft = try store.importFile(source)
        let report = try store.inspectRefinement(draft)
        XCTAssertNotNil(report.findings.first { $0.issue == .wrappedLine })
        XCTAssertNotNil(report.findings.first { $0.issue == .duplicateBody })
        XCTAssertNotNil(report.findings.first { $0.issue == .punctuation })
        let preview = try store.previewRefinement(draft, presets: [.joinWrappedLines])
        XCTAssertEqual(preview.rules.first?.matches, 1)
        let next = try store.applyRefinement(preview, to: draft)
        let revised = try store.book(next).chapters[0].text
        XCTAssertTrue(revised.contains(repeated + "\n" + repeated))
        XCTAssertTrue(revised.contains("，，"))
        XCTAssertEqual(try store.book(store.undoEdit(next)).chapters[0].text, String(decoding: raw, as: UTF8.self))
    }
}
