import Foundation
import XCTest
@testable import BookCore
final class RefinementTests:XCTestCase {
    func testCompressionAndBOMlessEncoding()throws {
        let data=Data(String(repeating:"正文内容\n",count:1000).utf8),zip=try ZIP.write([("mimetype",BookEngine.mime),("large.txt",data)])
        XCTAssertLessThan(zip.count,data.count/4);XCTAssertEqual(try ZIP.read(zip)["large.txt"],data);XCTAssertEqual(Array(zip[8..<10]),[0,0])
        for enc in [TextEncoding.utf16LE,.utf16BE] {let bytes=try XCTUnwrap("ASCII text 123".data(using:enc.foundation));XCTAssertEqual(try TextImport.decode(bytes).encoding,enc)}
    }
    func testChineseSequenceAndVolumeTarget()throws {
        let input="第一章\n"+String(repeating:"甲",count:700)+"\n第三章\n"+String(repeating:"乙",count:700)
        let b=try BookEngine.parse(Data(input.utf8),format:.txt);var p=TextPlan();p.charactersPerVolume=1000
        let result=try TextTransform.preview(b,plan:p);XCTAssertEqual(result.report.volumeCount,2);XCTAssertTrue(result.report.warnings.contains{$0.contains("1 → 3")});XCTAssertEqual(try BookEngine.export(result.accept(confirmChanges:true),as:.txt),Data(input.utf8));XCTAssertEqual(TextTransform.chapterNumber("一百零二"),102);XCTAssertEqual(TextTransform.chapterNumber("十二万三千"),123000)
        p.chaptersPerVolume=10;XCTAssertThrowsError(try TextTransform.preview(b,plan:p))
    }
    func testProjectInventoryAndStaleSave()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.txt");try Data("正文".utf8).write(to:url);let store=ProjectStore(root:root.appendingPathComponent("projects"));let d=try store.importFile(url);var newer=d;newer.title="更新";_ = try store.save(newer)
        XCTAssertThrowsError(try store.save(d));let id=UUID(),bad=store.root.appendingPathComponent(id.uuidString);try FileManager.default.createDirectory(at:bad,withIntermediateDirectories:true);try Data("bad".utf8).write(to:bad.appendingPathComponent("draft.json"))
        let result=try store.inventory();XCTAssertEqual(result.projects.map(\.title),["更新"]);XCTAssertEqual(result.unreadable,[id]);XCTAssertTrue(FileManager.default.fileExists(atPath:bad.path))
    }
    func testResourcePreviewAndTemplateVariables()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let b=try BookEngine.parse(Data("正文".utf8),format:.txt);var f=try ZIP.read(BookEngine.export(b,as:.epub));f["EPUB/c1.xhtml"]=Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>书</title></head><body><p id=\"r\">正文<a href=\"#n\">注</a><a href=\"https://example.com\">外</a><img src=\"pic.png\" onload=\"bad()\"/><script>bad()</script></p><aside id=\"n\"><a href=\"#r\">返</a></aside></body></html>".utf8);f["EPUB/pic.png"]=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII=")!
        let parsed=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+f.keys.filter{$0 != "mimetype"}.sorted().map{($0,f[$0]!)}),format:.epub),html=try PreviewRenderer.html(book:parsed,page:0,design:nil)
        XCTAssertTrue(html.contains("data:image/png;base64,"));XCTAssertTrue(html.contains("href=\"#n\""));XCTAssertFalse(html.contains("https://example.com"));XCTAssertFalse(html.contains("bad()"))
        let txt=root.appendingPathComponent("book.txt");try Data("正文".utf8).write(to:txt);let store=ProjectStore(root:root.appendingPathComponent("projects"));var draft=try store.importFile(txt);draft.title="{{author}}";draft.author="作者"
        let templates=TemplateStore(root:root.appendingPathComponent("templates")),t=try templates.save(name:"完整",kind:.complete,recipe:TemplateEngine.preset(.classic));draft=try TemplateEngine.prepare(t,for:draft,store:store).draft
        XCTAssertEqual(draft.design?.frontPages?.first?.subtitle,"{{author}}")
        let output=try templates.save(name:"输出",kind:.output,recipe:TemplateRecipe());draft=try TemplateEngine.prepare(output,for:draft,store:store).draft;XCTAssertEqual(draft.design?.frontPages?.first?.subtitle,"{{author}}")
    }
}
