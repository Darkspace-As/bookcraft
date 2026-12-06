import Foundation
import XCTest
import BookCore

final class PublicInterfaceTests: XCTestCase {
    func testPublicTemplateCatalogAndRevisionConflict() throws {
        XCTAssertTrue(TemplateCatalog().latest.isEmpty)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=TemplateStore(root:root),recipe=TemplateEngine.preset(.classic)
        let first=try store.save(name:"初版",kind:.complete,recipe:recipe)
        let second=try store.save(name:"新版",kind:.complete,recipe:recipe,id:first.id,expectedRevision:first.revision)
        XCTAssertThrowsError(try store.save(name:"过期编辑",kind:.complete,recipe:recipe,id:first.id,expectedRevision:first.revision))
        XCTAssertEqual(try store.load().latest.first?.revision,second.revision)
        var catalog=try store.load();catalog.revisions.append(second)
        try JSONEncoder().encode(catalog).write(to:root.appendingPathComponent("catalog.json"))
        XCTAssertThrowsError(try store.load())
    }
    func testEditableTextPreservesChapterHeadings() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("书.txt"),raw="第一章\n甲\n第二章\n乙"
        try Data(raw.utf8).write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects"))
        var draft=try store.importFile(url)
        draft=try store.confirmPlan(draft,plan:TextPlan(),confirm:true)
        XCTAssertEqual(try store.book(draft).chapters.count,2)
        XCTAssertEqual(try store.editableText(draft),raw)
        draft.textOverride=raw.replacingOccurrences(of:"乙",with:"丙");draft.plan=nil
        draft=try store.save(draft)
        draft=try store.confirmPlan(draft,plan:TextPlan(),confirm:true)
        XCTAssertEqual(try store.book(draft).chapters.count,2)
        XCTAssertEqual(try Data(contentsOf:url),Data(raw.utf8))
    }
}
