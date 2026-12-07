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
    func testCatalogAndPreparedArtifactTransactions()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let input=root.appendingPathComponent("book.txt"),source=Data("甲\n乙".utf8);try source.write(to:input)
        let store=ProjectStore(root:root.appendingPathComponent("projects"));var d=try store.importFile(input)
        var details=BookDetails();details.synopsis="私人简介";details.tags="测试";d.details=details;d=try store.save(d)
        let summary=try store.summary(d.id);XCTAssertEqual(summary.details?.synopsis,"");XCTAssertEqual(summary.details?.tags,"测试")
        XCTAssertEqual(try store.summaryInventory().projects.first?.id,d.id)
        let cache=store.root.appendingPathComponent(d.id.uuidString).appendingPathComponent("summary-v1.json")
        try Data("invalid cache".utf8).write(to:cache)
        XCTAssertEqual(try store.summary(d.id).title,d.title)
        var design=BookDesign();design.frontPages=[.illustratedPreset()];d.design=design
        let artifact=try store.prepareEPUB(d),bytes=try Data(contentsOf:artifact.url)
        var different=d;different.author="变更";XCTAssertThrowsError(try store.savePrepared(artifact,for:different))
        let saved=try store.savePrepared(artifact,for:d)
        XCTAssertEqual(try Data(contentsOf:artifact.url),bytes);XCTAssertEqual(try store.read(saved.id).wordCount,2)
        XCTAssertEqual(try store.summary(saved.id).modified,saved.modified)
        XCTAssertThrowsError(try store.savePrepared(artifact,for:d))
        XCTAssertEqual(try store.save(saved).modified,saved.modified)
        XCTAssertEqual(try Data(contentsOf:input),source)
    }
    func testSelectiveZIPReadChecksCRCOnDemand()throws{
        let a=Data("first".utf8),b=Data(repeating:65,count:1024)
        let archive=try ZIP.write([("a.txt",a),("b.txt",b)])
        let index=try ZIP.index(archive)
        XCTAssertEqual(try index.resource("a.txt"),a);XCTAssertEqual(try index.resource("b.txt"),b)
        XCTAssertThrowsError(try index.resource("b.txt",limit:10))
        var damaged=archive;let entry=try XCTUnwrap(index.entries["b.txt"]);damaged[entry.offset] ^= 0xff
        let partial=try ZIP.index(damaged);XCTAssertEqual(try partial.resource("a.txt"),a)
        XCTAssertThrowsError(try partial.resource("b.txt"));XCTAssertThrowsError(try ZIP.read(damaged))
    }

    func testNamedVersionsRestoreAndConflict()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.txt"),bytes=Data("甲".utf8);try bytes.write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects"));var d=try store.importFile(url)
        let original=try store.createVersion(d.id,name:"原始")
        d.title="新标题";d.textOverride="乙";d=try store.save(d)
        let second=try store.createVersion(d.id,name:"修改后")
        XCTAssertThrowsError(try store.restoreVersion(d.id,version:original.id,expectedModified:original.modified))
        let restored=try store.restoreVersion(d.id,version:original.id,expectedModified:d.modified)
        XCTAssertEqual(restored.title,"book");XCTAssertNil(restored.textOverride)
        XCTAssertEqual(try store.book(restored).chapters.first?.text,"甲")
        XCTAssertEqual(try store.versions(d.id).count,2)
        let again=try store.restoreVersion(d.id,version:second.id,expectedModified:restored.modified)
        XCTAssertEqual(again.title,"新标题");XCTAssertEqual(try store.book(again).chapters.first?.text,"乙")
        try store.deleteVersion(d.id,version:original.id);XCTAssertEqual(try store.versions(d.id).count,1)
        XCTAssertEqual(try Data(contentsOf:url),bytes)
    }

}
