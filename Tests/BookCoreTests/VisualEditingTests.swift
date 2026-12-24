import Foundation
import XCTest
@testable import BookCore

final class VisualEditingTests: XCTestCase {
    func testVisualTXTBlockPreviewAndRecovery() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("book.txt")
        let raw = Data((0..<45).map { "正文\($0)" }.joined(separator: "\n").utf8)
        try raw.write(to: url)
        let store = ProjectStore(root: root.appendingPathComponent("projects"))
        let draft = try store.importFile(url)
        XCTAssertEqual(try store.visualChapters(draft).count, 1)
        let page = try store.visualChapterPage(draft, chapter: 0, offset: 20)
        XCTAssertEqual(page.blocks.first?.id, 20)
        XCTAssertEqual(page.totalBlocks, 45)
        XCTAssertTrue(page.hasNext)
        XCTAssertThrowsError(try store.visualChapterPage(draft, chapter: 0, offset: 1))
        XCTAssertThrowsError(try store.previewVisualBlock(draft, page: page, block: 0, replacement: "错位"))
        let preview = try store.previewVisualBlock(draft, page: page, block: 21, replacement: "修订21")
        XCTAssertTrue(preview.afterHTML.contains("修订21"))
        XCTAssertNil(try store.recovery(draft.id))
        let applied = try store.applyVisualBlock(preview, to: draft)
        let lines = try store.book(applied).chapters[0].text.components(separatedBy: "\n")
        XCTAssertEqual(lines[21], "修订21")
        XCTAssertEqual(lines[20], "正文20")
        XCTAssertEqual(lines[22], "正文22")
        XCTAssertNotNil(try store.recovery(draft.id))
        XCTAssertThrowsError(try store.applyVisualBlock(preview, to: applied))
        XCTAssertEqual(try store.book(store.undoEdit(applied)).chapters[0].text, String(decoding: raw, as: UTF8.self))
        XCTAssertEqual(try Data(contentsOf: url), raw)
    }

    func testIndexedVisualEPUBKeepsNestedMarkupAndAnchor() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let b = try BookEngine.parse(Data("正文".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(b, as: .epub))
        files["EPUB/c1.xhtml"] = Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>书</title></head><body><p id=\"x\">原文</p><p>保护<a href=\"#x\">链接</a></p><p>后文</p></body></html>".utf8)
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter { $0 != "mimetype" }.sorted().map { ($0, files[$0]!) })
        let url = root.appendingPathComponent("book.epub")
        try raw.write(to: url)
        let store = ProjectStore(root: root.appendingPathComponent("projects"))
        let draft = try store.importFile(url)
        let page = try store.visualChapterPage(draft, chapter: 0)
        XCTAssertEqual(page.blocks.compactMap(\.editableText), ["原文", "后文"])
        let preview = try store.previewVisualBlock(draft, page: page, block: 0, replacement: "新文")
        let applied = try store.applyVisualBlock(preview, to: draft)
        let refreshed = try store.visualChapterPage(applied, chapter: 0)
        XCTAssertEqual(refreshed.blocks.first?.editableText, "新文")
        XCTAssertTrue(refreshed.html?.contains("链接") == true)
        let proof = try store.visualTypographySource(applied, chapter: 0)
        var design = BookDesign(), style = Typography()
        style.lineHeight = 2.2; design.typography = style
        let html = try proof.render(design: design)
        XCTAssertTrue(html.contains("新文"))
        XCTAssertTrue(html.contains("line-height:2.2"))
        let saved = try store.save(applied)
        XCTAssertEqual(try ProfessionalEditor.validate(store.book(saved)).errors, [])
        XCTAssertEqual(try Data(contentsOf: url), raw)
    }

    func testCoverCropGeometryBoundsAndPosition() throws {
        let centered = try CoverCropGeometry.rectangle(width: 1200, height: 800, ratio: 2.0 / 3, zoom: 1, horizontal: 0, vertical: 0)
        XCTAssertEqual(centered, .init(x: 334, y: 0, width: 533, height: 800))
        let original = try CoverCropGeometry.rectangle(width: 800, height: 1200, ratio: nil, zoom: 1, horizontal: 0, vertical: 0)
        XCTAssertEqual(original, .init(x: 0, y: 0, width: 800, height: 1200))
        let edge = try CoverCropGeometry.rectangle(width: 1200, height: 800, ratio: 1, zoom: 2, horizontal: 1, vertical: -1)
        XCTAssertEqual(edge, .init(x: 800, y: 0, width: 400, height: 400))
        XCTAssertThrowsError(try CoverCropGeometry.rectangle(width: 0, height: 800, ratio: 1, zoom: 1, horizontal: 0, vertical: 0))
        XCTAssertThrowsError(try CoverCropGeometry.rectangle(width: 100, height: 100, ratio: 1, zoom: .infinity, horizontal: 0, vertical: 0))
    }

    func testLongVisualProofShowsLateChange() {
        let prefix = String(repeating: "甲", count: 8000)
        let suffix = String(repeating: "乙", count: 5000)
        let pair = VisualEditing.proofText(prefix + "原文" + suffix, prefix + "新文" + suffix)
        XCTAssertTrue(pair.0.contains("原文"))
        XCTAssertTrue(pair.1.contains("新文"))
        XCTAssertLessThanOrEqual(pair.0.count, 3000)
        XCTAssertLessThanOrEqual(pair.1.count, 3000)
        let short = VisualEditing.proofText("原文", "新文")
        XCTAssertEqual(short.0, "原文")
        XCTAssertEqual(short.1, "新文")
    }

    func testTXTWindowMatchesExistingEditorCoordinates() throws {
        let inputs = ["", "\n", "\n\n", "正文", "正文\n", "\n正文", "甲\r\n乙\n",
                      "😀\n𠮷\n", "a\u{2028}b\n",
                      (0..<67).map { "第\($0)行" }.joined(separator: "\n") + "\n",
                      String(repeating: "甲", count: 100_000) + "\n尾"]
        for text in inputs {
            let original = text.components(separatedBy: "\n")
            for offset in stride(from: 0, to: original.count, by: 20) {
                let page = try VisualEditing.txtWindow(text, offset: offset)
                let expected = try VisualEditing.window(original, offset: offset)
                XCTAssertEqual(page.total, original.count)
                XCTAssertEqual(page.blocks.map(\.id), expected.map(\.id))
                XCTAssertEqual(page.blocks.map(\.editableText), expected.map(\.editableText))
                XCTAssertEqual(page.blocks.map(\.excerpt), expected.map(\.excerpt))
            }
        }
        let large = String(repeating: "\n", count: 100_000)
        let final = try VisualEditing.txtWindow(large, offset: 100_000)
        XCTAssertEqual(final.total, 100_001)
        XCTAssertEqual(final.blocks.first?.editableText, "")
        for offset in [-20, 1, 40, Int.max] {
            XCTAssertThrowsError(try VisualEditing.txtWindow("一\n二", offset: offset))
        }
    }

    func testPrivatePreviewLeaseSurvivesReturnedPublication() throws {
        var retained: IndexedPublication?
        let folder: URL
        do {
            let lease = try PreviewArchiveLease(prefix: "BookCraft-test-")
            folder = lease.directory
            let book = try BookEngine.parse(Data("保留的文字".utf8), format: .txt)
            try BookEngine.export(book, as: .epub).write(to: folder.appendingPathComponent("edited.epub"))
            retained = try lease.open("edited.epub", title: "测试", verifyAll: true)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(try XCTUnwrap(retained).chapter(0).text.contains("保留的文字"))
        retained = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testVisualPageBoundsAndLargeBlock() throws {
        let values = Array(repeating: "a", count: 21) + [String(repeating: "字", count: 30_000)]
        let result = try VisualEditing.window(values, offset: 20)
        XCTAssertEqual(result.map(\.id), [20, 21])
        XCTAssertNil(result.last?.editableText)
        XCTAssertEqual(result.last?.excerpt.count, 240)
        XCTAssertThrowsError(try VisualEditing.window(values, offset: 40))
    }

    func testVisualTypographyValidationBeforeCheckpoint() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("book.txt")
        try Data("真实正文".utf8).write(to: url)
        let store = ProjectStore(root: root.appendingPathComponent("projects"))
        let draft = try store.importFile(url)
        var style = Typography(); style.lineHeight = 100
        XCTAssertThrowsError(try store.checkpointVisualTypography(draft, style: style))
        XCTAssertNil(try store.recovery(draft.id))
        style.lineHeight = 2.1
        let next = try store.checkpointVisualTypography(draft, style: style)
        XCTAssertEqual(next.design?.typography?.lineHeight, 2.1)
        XCTAssertEqual(try store.recovery(draft.id)?.design?.typography?.lineHeight, 2.1)
        XCTAssertEqual(try store.read(draft.id).revision, draft.revision)
    }
}

extension VisualEditingTests {
    func testSparseReadingWindowMatchesImporterAndTracksCurrentProof() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("mixed.txt")
        // CR is the final byte of the first 64 KiB read. Include a long line,
        // empty lines, a BOM, mixed endings and several sparse anchor boundaries.
        let rows = (0..<603).map { i -> String in
            if i == 0 { return String(repeating: "a", count: 65535) }
            if i == 202 { return String(repeating: "山", count: 85_000) }
            return i % 15 == 0 ? "" : "第\(i)行 · 😀𠮷"
        }
        let raw = Data([0xef, 0xbb, 0xbf]) + Data(rows.enumerated().map {
            $0.element + ["\r\n", "\r", "\n"][$0.offset % 3]
        }.joined().utf8)
        try raw.write(to: url)
        let store = ProjectStore(root: dir.appendingPathComponent("projects"))
        let d = try store.importFile(url), source = try store.source(d)
        XCTAssertTrue(FileManager.default.fileExists(atPath: VisualTextIndex.url(for: source).path),
                      "Import must generate an index even when Foundation bridges normalized text")
        let index = try XCTUnwrap(VisualTextIndex.load(d, source: source))
        XCTAssertEqual(index.total, rows.count + 1)
        let original = try store.book(d)
        let expected = original.chapters[0].text.components(separatedBy: "\n")
        let opening = try store.visualTypographySource(d, chapter: 0)
        XCTAssertEqual(opening.chapter?.text, String(original.chapters[0].text.prefix(30_000)))
        let counts = try store.readingCounts(d)
        XCTAssertEqual(counts.0, original.recognizedChapterCount)
        XCTAssertEqual(counts.1, original.wordCount)
        let reader = try store.visualReader(d, chapter: 0)
        for offset in [0, 20, 180, 200, 220, 400, 580, 600, 40] {
            let result = try reader.page(offset: offset)
            let reference = try VisualEditing.window(expected, offset: offset)
            XCTAssertEqual(result.blocks.map(\.editableText), reference.map(\.editableText))
            XCTAssertEqual(result.blocks.map(\.excerpt), reference.map(\.excerpt))
            XCTAssertEqual(result.blocks.map(\.id), reference.map(\.id))
            XCTAssertEqual(result.totalBlocks, expected.count)
        }
        let page = try reader.page(offset: 600)
        XCTAssertEqual(page.blocks.last?.editableText, "")
        XCTAssertTrue(page.html?.contains("第601行") == true)
        XCTAssertFalse(page.html?.contains("第1行") == true)
        XCTAssertEqual(try page.pageOffset(containing: 601), 600)
        XCTAssertEqual(try page.pageOffset(containing: 600), 580)
        XCTAssertEqual(page.previousOffset, 580)
        XCTAssertFalse(page.hasNext)
        for n in [0, -1, Int.max, 605] { XCTAssertThrowsError(try page.pageOffset(containing: n)) }
        for n in [-20, 1, 620, Int.max] { XCTAssertThrowsError(try reader.page(offset: n)) }
        let preview = try store.previewVisualBlock(d, page: page, block: 601, replacement: "新的一行")
        let changed = try store.applyVisualBlock(preview, to: d)
        let edited = try store.visualReader(changed, chapter: 0)
        XCTAssertEqual(try edited.page(offset: 600).blocks[1].editableText, "新的一行")
        XCTAssertEqual(try edited.page(offset: 180).blocks.count, 20)
        XCTAssertNil(try VisualTextIndex.load(changed, source: source))
        let exported = try store.export(store.read(store.save(changed).id), format: .txt)
        var amended = expected
        amended[601] = "新的一行"
        XCTAssertEqual(try Data(contentsOf: exported), Data(amended.joined(separator: "\n").utf8))
        XCTAssertEqual(try Data(contentsOf: url), raw)
    }

    func testBrokenIndexRebuildAndSourceChangeRejectsStalePage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("chapter.txt")
        let bytes = Data(String(repeating: "正文\n", count: 40_000).utf8)
        try bytes.write(to: url)
        let store = ProjectStore(root: dir.appendingPathComponent("projects"))
        let d = try store.importFile(url), source = try store.source(d)
        let cache = VisualTextIndex.url(for: source)
        try Data("broken".utf8).write(to: cache)
        let fallback = try store.visualChapterPage(d, chapter: 0, offset: 39_980)
        XCTAssertEqual(fallback.blocks.first?.editableText, "正文")
        XCTAssertNotNil(try VisualTextIndex.load(d, source: source))
        let session = try store.visualReader(d, chapter: 0)
        let page = try session.page(offset: 20)
        let preview = try store.previewVisualBlock(d, page: page, block: 20, replacement: "新文")
        try Data(String(repeating: "原文\n", count: 40_000).utf8).write(to: source, options: .atomic)
        XCTAssertNil(try VisualTextIndex.load(d, source: source))
        XCTAssertThrowsError(try session.page(offset: 40))
        XCTAssertThrowsError(try store.previewVisualBlock(d, page: page, block: 20, replacement: "错位"))
        XCTAssertThrowsError(try store.applyVisualBlock(preview, to: d))
        XCTAssertNil(try store.recovery(d.id))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testUTF16AndOverrideRetainEditingCoordinatesWithoutRawOffsets() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("utf16.txt")
        let bytes = Data([0xff,0xfe]) + (try XCTUnwrap(String(repeating: "山水\r\n", count: 36_000).data(using: .utf16LittleEndian)))
        try bytes.write(to: url)
        let store = ProjectStore(root: dir.appendingPathComponent("projects"))
        var d = try store.importFile(url)
        XCTAssertNil(try VisualTextIndex.load(d, source: store.source(d)))
        XCTAssertEqual(try store.visualChapterPage(d, chapter: 0, offset: 35_980).blocks.last?.editableText, "山水")
        d.textOverride = "手工改写\r\n第二行"
        let page = try store.visualChapterPage(d, chapter: 0)
        XCTAssertEqual(page.blocks.compactMap(\.editableText), d.textOverride?.components(separatedBy: "\n"))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    func testUnappliedInputRecoveryIsSeparateFromProjectAndCannotReplaceAnotherSession() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("draft.txt")
        let raw = Data((0..<45).map { "原文\($0)" }.joined(separator: "\n").utf8)
        try raw.write(to: url)
        let store = ProjectStore(root: dir.appendingPathComponent("projects"))
        let d = try store.importFile(url), session = UUID()
        let page = try store.visualChapterPage(d, chapter: 0, offset: 40)
        try store.storeVisualInput(d, page: page, block: 43, text: "尚未确认", session: session)
        let reopened = ProjectStore(root: store.root)
        let input = try XCTUnwrap(reopened.visualInput(d.id))
        XCTAssertEqual(input.offset, 40)
        XCTAssertTrue(input.matches(try reopened.visualChapterPage(d, chapter: input.chapter, offset: input.offset)))
        XCTAssertFalse(input.matches(try reopened.visualChapterPage(d, chapter: 0)))
        XCTAssertEqual(input.text, "尚未确认")
        XCTAssertNil(try reopened.recovery(d.id))
        XCTAssertEqual(try Data(contentsOf: reopened.export(reopened.read(d.id), format: .txt)), raw)
        XCTAssertThrowsError(try reopened.storeVisualInput(d, page: page, block: 43, text: "其他窗口", session: UUID()))
        XCTAssertThrowsError(try reopened.discardVisualInput(d.id, session: UUID()))
        XCTAssertThrowsError(try reopened.storeVisualInput(d, page: page, block: 43, text: String(repeating:"大",count:30_000), session: session))
        let preview = try reopened.previewVisualBlock(d, page: page, block: input.block, replacement: input.text)
        let next = try reopened.applyVisualBlock(preview, to: d)
        XCTAssertFalse(input.matches(try reopened.visualChapterPage(next, chapter: 0, offset: 40)))
        XCTAssertEqual(try reopened.visualInput(d.id)?.text, input.text)
        let saved = try reopened.save(next)
        XCTAssertThrowsError(try reopened.storeVisualInput(d, page: page, block: 43, text: "旧", session: session))
        try reopened.discardVisualInput(d.id, session: session)
        XCTAssertNil(try reopened.visualInput(d.id))
        XCTAssertTrue(try reopened.book(saved).chapters[0].text.contains(input.text))
        XCTAssertEqual(try Data(contentsOf: url), raw)
    }
}

extension VisualEditingTests {
    func testUTF8WindowDoesNotRepairCutScalarsOrDropInlineBOM() throws {
        let value = "\u{feff}段落𠮷"
        let bytes = Data(value.utf8)
        XCTAssertEqual(VisualTextIndex.strictUTF8(bytes), value)
        for count in 1...3 {
            XCTAssertNil(VisualTextIndex.strictUTF8(bytes.dropLast(count)))
        }
        XCTAssertNil(VisualTextIndex.strictUTF8([0x80]))
        XCTAssertEqual(VisualTextIndex.strictUTF8([UInt8]()), "")
    }
}
