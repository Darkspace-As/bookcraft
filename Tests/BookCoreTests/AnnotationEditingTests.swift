import Foundation
import XCTest
@testable import BookCore

final class AnnotationEditingTests: XCTestCase {
    func testExplicitMarkersAndUnrecognizedContent() {
        XCTAssertEqual(AnnotationMarkers.kind(["class":"bookcraft-paragraph-comment"]), .paragraphComment)
        XCTAssertEqual(AnnotationMarkers.kind(["epub:type":"endnote"]), .endnote)
        XCTAssertEqual(AnnotationMarkers.kind(["role":"doc-noteref"]), .reference)
        XCTAssertNil(AnnotationMarkers.kind(["class":"comment something"]))
        XCTAssertEqual(AnnotationMarkers.textKind(" 【章评】读者文字"), .chapterComment)
        XCTAssertNil(AnnotationMarkers.textKind("他说【书评】这个词"))
    }

    func testAnnotationInspectionAndStylePreserveEPUBBody() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let b = try BookEngine.parse(Data("正文".utf8), format: .txt)
        var files = try ZIP.read(BookEngine.export(b, as: .epub))
        let original = Data("<html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><head><title>书</title></head><body><p>正文<a id=\"r\" href=\"#n\" epub:type=\"noteref\">1</a></p><aside id=\"n\" epub:type=\"footnote\"><p>脚注<a href=\"#r\">返回</a></p></aside><div class=\"chapter-comment\"><p class=\"chapter-comment\">章评</p></div><div class=\"paragraph-comment\">段评</div><div class=\"book-review\">书评</div><div class=\"comment\">未识别</div></body></html>".utf8)
        files["EPUB/c1.xhtml"] = original
        let raw = try ZIP.write([("mimetype", BookEngine.mime)] + files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        let url = root.appendingPathComponent("book.epub")
        try raw.write(to: url)
        let store = ProjectStore(root: root.appendingPathComponent("projects")), draft = try store.importFile(url)
        let report = try store.inspectAnnotations(draft)
        XCTAssertEqual(report.groups.count, 5)
        XCTAssertEqual(report.groups.first(where:{$0.kind == .chapterComment})?.count, 1)
        let preview = try store.previewAnnotationStyles(draft, chapter: 0, notes: .subtle, comments: .subtle)
        XCTAssertTrue(preview.afterHTML.contains("chapter-comment"))
        XCTAssertTrue(preview.afterHTML.contains("border-inline-start"))
        XCTAssertTrue(preview.afterHTML.contains("href=\"#r\""))
        XCTAssertNil(try store.recovery(draft.id))
        let next = try store.applyAnnotationStyles(preview, to: draft)
        let output = try store.export(next, format: .epub)
        let exported = try ZIP.read(Data(contentsOf: output))
        // The export may attach a stylesheet to XHTML; the text and anchors must survive.
        let body = try XCTUnwrap(exported["EPUB/c1.xhtml"])
        let xml = try XMLReader.parse(body)
        XCTAssertEqual(xml.all("body").first?.plain, try XMLReader.parse(original).all("body").first?.plain)
        XCTAssertEqual(xml.all("a").map{$0.attrs["href"]}, ["#n", "#r"])
        XCTAssertEqual(xml.all("aside").first?.attrs["id"], "n")
        XCTAssertEqual(try Data(contentsOf: url), raw)
        XCTAssertThrowsError(try store.applyAnnotationStyles(preview, to: next))
    }
}
