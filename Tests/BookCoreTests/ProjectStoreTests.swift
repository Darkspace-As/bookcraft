import Foundation
import XCTest
@testable import BookCore
final class ProjectStoreTests: XCTestCase {
    func testDraftRoundTripAndExports() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); defer { try? FileManager.default.removeItem(at:dir) }
        let input=dir.appendingPathComponent("original.txt"), data=Data("第一章\n甲\n第二章\n乙".utf8); try data.write(to:input)
        let store=ProjectStore(root:dir.appendingPathComponent("projects")); var d=try store.importFile(input)
        d.title="新书"; d.author="作者"; d.textOverride="第一章\n甲\n第二章\n丙"; d=try store.save(d)
        let plan=TextPlan(); XCTAssertThrowsError(try store.confirmPlan(d,plan:plan,confirm:false)); d=try store.confirmPlan(d,plan:plan,confirm:true)
        var design=BookDesign(); design.frontPages=[FrontPage()]; d.design=design; d=try store.save(d)
        let reopened=try store.list().first!; XCTAssertEqual(reopened.id,d.id); XCTAssertEqual(try store.book(reopened).chapters.count,2)
        let epub=try store.export(reopened,format:.epub), txt=try store.export(reopened,format:.txt)
        XCTAssertEqual(try BookEngine.load(epub).title,"新书"); XCTAssertEqual(try BookEngine.load(epub).author,"作者"); XCTAssertTrue(try String(contentsOf:txt,encoding:.utf8).contains("丙")); XCTAssertEqual(try Data(contentsOf:input),data)
        XCTAssertNotEqual(try store.export(reopened,format:.txt),txt); try store.delete(d.id); XCTAssertTrue(try store.list().isEmpty)
    }
    func testSafePreviewUsesEscapedTextAndStyle() throws {
        let input=try BookEngine.parse(Data("<script>alert(1)</script> & 正文".utf8),format:.txt)
        var design=BookDesign();var style=Typography();style.indent=3;design.typography=style
        let rendered=try BookEngine.parse(BookEngine.export(input,as:.epub,design:design),format:.epub)
        let html=try PreviewRenderer.html(book:rendered,page:0,design:design)
        XCTAssertTrue(html.contains("&lt;script&gt;"));XCTAssertFalse(html.contains("<script>"));XCTAssertTrue(html.contains("text-indent:3.0em"));XCTAssertTrue(html.contains("default-src 'none'"))
        XCTAssertThrowsError(try PreviewRenderer.html(book:rendered,page:99,design:design))
    }
    func testEPUBReadOnlyAndLossyConfirmation() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); defer { try? FileManager.default.removeItem(at:dir) }
        let epub=try BookEngine.export(BookEngine.parse(Data("正文".utf8),format:.txt),as:.epub), input=dir.appendingPathComponent("book.epub"); try epub.write(to:input)
        let store=ProjectStore(root:dir.appendingPathComponent("projects")); var d=try store.importFile(input)
        XCTAssertThrowsError(try store.export(d,format:.txt)); XCTAssertEqual(try Data(contentsOf:store.export(d,format:.epub)),epub)
        d.title="不允许"; XCTAssertThrowsError(try store.save(d)); XCTAssertEqual(try store.read(d.id).title,"Untitled")
    }
}
