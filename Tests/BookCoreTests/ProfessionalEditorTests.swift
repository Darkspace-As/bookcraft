import Foundation
import XCTest
@testable import BookCore
final class ProfessionalEditorTests:XCTestCase {
    func testTXTEditingHistoryAndSource() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("book.txt"),raw=Data("第一行\n第二行\n第三行".utf8);try raw.write(to:url);let store=ProjectStore(root:dir.appendingPathComponent("projects"));var d=try store.importFile(url)
        d=try store.edit(d,operation:.split(chapter:0,line:1,title:"新章"));XCTAssertEqual(try store.book(d).chapters.count,2);XCTAssertEqual(try BookEngine.export(store.book(d),as:.txt),raw)
        d=try store.edit(d,operation:.replaceLines(chapter:1,start:0,count:1,text:"改字"));d=try store.edit(d,operation:.merge(chapter:0));d=try store.save(d);d=try store.read(d.id);XCTAssertEqual(try store.book(d).chapters[0].text,"第一行\n改字\n第三行")
        d=try store.undoEdit(d);XCTAssertEqual(try store.book(d).chapters.count,2);d=try store.undoEdit(d);XCTAssertEqual(try BookEngine.export(store.book(d),as:.txt),raw);d=try store.undoEdit(d,redo:true);XCTAssertTrue(try store.book(d).chapters[1].text.contains("改字"));d=try store.edit(d,operation:.rename(chapter:1,title:"卷末"));XCTAssertThrowsError(try store.undoEdit(d,redo:true));XCTAssertEqual(try Data(contentsOf:url),raw)
        XCTAssertThrowsError(try store.confirmPlan(d,plan:TextPlan(),confirm:true))
    }
    private func fixture() throws -> Data {
        let b=try BookEngine.parse(Data("正文".utf8),format:.txt);var files=try ZIP.read(BookEngine.export(b,as:.epub));files["EPUB/c1.xhtml"]=Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>书</title><link href=\"style.css\" rel=\"stylesheet\"/></head><body><p id=\"p\">正文 &amp; 内容</p><p>正文<a id=\"r\" href=\"#n\">1</a></p><aside id=\"n\"><p>段评<a href=\"#r\">返</a></p></aside></body></html>".utf8);return try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
    }
    func testEPUBPreservingEdits() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString);try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:dir)}
        let raw=try fixture(),url=dir.appendingPathComponent("book.epub");try raw.write(to:url);let store=ProjectStore(root:dir.appendingPathComponent("projects"));var d=try store.importFile(url)
        d=try store.edit(d,operation:.metadata(title:"新 & 书",author:"作者"));XCTAssertEqual(d.title,"新 & 书");XCTAssertEqual(d.author,"作者")
        let p="EPUB/c1.xhtml";XCTAssertEqual(try ProfessionalEditor.paragraphs(store.book(d),path:p).map(\.text),["正文 & 内容"])
        d=try store.edit(d,operation:.paragraph(path:p,index:0,text:"编辑 <正文>"));d=try store.edit(d,operation:.replaceText(ReplaceRule("正文","新文")));d=try store.edit(d,operation:.stylesheet(path:"EPUB/style.css",css:"p { color: #123456; }"));d=try store.save(d)
        let book=try store.book(d),html=String(decoding:book.resources[p]!,as:UTF8.self);XCTAssertTrue(html.contains("编辑 &lt;新文&gt;"));XCTAssertTrue(html.contains("正文<a id=\"r\" href=\"#n\">1</a>"));XCTAssertEqual(try ProfessionalEditor.validate(book).errors,[]);XCTAssertEqual(book.navigation,try BookEngine.parse(raw,format:.epub).navigation);XCTAssertEqual(try Data(contentsOf:url),raw)
        XCTAssertThrowsError(try store.edit(d,operation:.stylesheet(path:"EPUB/style.css",css:"@import url(https://example.com);")))
        let exported=try store.export(d,format:.epub);XCTAssertEqual(try BookEngine.load(exported).title,"新 & 书");var style=BookDesign();style.typography=Typography();d.design=style;XCTAssertEqual(try BookEngine.load(store.export(d,format:.epub)).title,"新 & 书")
        for _ in 0..<4 {d=try store.undoEdit(d)};XCTAssertEqual(try store.book(d).source,raw)
    }
    func testBrokenAnchorReportAndImage() throws {
        let raw=try fixture();var files=try ZIP.read(raw);let path="EPUB/c1.xhtml";files[path]=Data(String(decoding:files[path]!,as:UTF8.self).replacingOccurrences(of:"href=\"#n\"",with:"href=\"#missing\"").utf8)
        let b=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub);XCTAssertTrue(try ProfessionalEditor.validate(b).errors.contains(where:{$0.contains("missing anchor")}))
        var d=BookDesign();let png=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII=")!;d.coverImage=png;let coverBook=try BookEngine.parse(BookEngine.export(BookEngine.parse(Data("正文".utf8),format:.txt),as:.epub,design:d),format:.epub);let cover=try XCTUnwrap(coverBook.resourcePaths.first{$0.hasSuffix("cover.png")});var h=EditorHistory();h.operations=[.image(path:cover,data:png)];h.cursor=1;XCTAssertEqual(try ProfessionalEditor.apply(coverBook,history:h).resources[cover],png);h.operations=[.image(path:cover,data:Data("bad".utf8))];XCTAssertThrowsError(try ProfessionalEditor.apply(coverBook,history:h))
    }
    func testLongTextSearchAndBlock() throws {
        let text=String(repeating:"山海之间长篇小说正文内容。\n",count:100_000),b=try BookEngine.parse(Data(text.utf8),format:.txt);XCTAssertEqual(try ProfessionalEditor.search(b,query:"山海").count,500);var h=EditorHistory();h.operations=[.replaceLines(chapter:0,start:50_000,count:1,text:"新行")];h.cursor=1;let edited=try ProfessionalEditor.apply(b,history:h);XCTAssertTrue(edited.chapters[0].text.contains("新行"));XCTAssertEqual(edited.chapters[0].text.components(separatedBy:"\n").count,100_001)
    }

    func testAtomicEditSequenceAndRevisionConflict()throws{
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("book.txt"),raw=Data("甲\n乙\n丙".utf8)
        try raw.write(to:url)
        let store=ProjectStore(root:dir.appendingPathComponent("projects")),base=try store.importFile(url)
        let manifest=store.root.appendingPathComponent(base.id.uuidString).appendingPathComponent("draft.json")
        let before=try Data(contentsOf:manifest)
        XCTAssertThrowsError(try store.commitEdits(base,operations:[.split(chapter:0,line:1,title:"二"),.rename(chapter:99,title:"坏")]))
        XCTAssertEqual(try Data(contentsOf:manifest),before)
        XCTAssertEqual(try store.read(base.id).revision,base.revision)
        let saved=try store.commitEdits(base,operations:[.split(chapter:0,line:1,title:"二"),.replaceLines(chapter:1,start:0,count:1,text:"新乙")])
        XCTAssertNotEqual(saved.revision,base.revision)
        XCTAssertEqual(try store.book(saved).chapters.map(\.text),["甲","新乙\n丙"])
        XCTAssertEqual(saved.editorHistory?.cursor,2)
        XCTAssertEqual(Set(saved.editorHistory?.operationIDs ?? []).count,2)
        XCTAssertThrowsError(try store.commitEdits(base,operations:[.rename(chapter:0,title:"过期")]))
        XCTAssertEqual(try store.read(base.id).revision,saved.revision)
        let undone=try store.undoEdit(saved)
        XCTAssertEqual(try store.book(undone).chapters.map(\.text),["甲","乙\n丙"])
        XCTAssertEqual(try Data(contentsOf:url),raw)
    }
    func testEPUBEditSequenceRollbackAndHistoryIdentity()throws{
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:dir)}
        let url=dir.appendingPathComponent("book.epub"),raw=try fixture()
        try raw.write(to:url)
        let store=ProjectStore(root:dir.appendingPathComponent("projects")),base=try store.importFile(url)
        let path="EPUB/c1.xhtml"
        XCTAssertThrowsError(try store.commitEdits(base,operations:[.metadata(title:"新书",author:"作者"),.paragraph(path:path,index:999,text:"坏")]))
        XCTAssertEqual(try store.read(base.id).title,base.title)
        let saved=try store.commitEdits(base,operations:[.metadata(title:"新书",author:"作者"),.paragraph(path:path,index:0,text:"新正文")])
        let book=try store.book(saved)
        XCTAssertEqual(book.title,"新书")
        XCTAssertEqual(try ProfessionalEditor.paragraphs(book,path:path).map(\.text),["新正文"])
        XCTAssertTrue(String(decoding:try XCTUnwrap(book.resources[path]),as:UTF8.self).contains("href=\"#n\""))
        XCTAssertEqual(try Data(contentsOf:url),raw)
        var corrupt=try XCTUnwrap(saved.editorHistory)
        let id=UUID();corrupt.operationIDs=[id,id]
        XCTAssertThrowsError(try ProfessionalEditor.apply(BookEngine.parse(raw,format:.epub),history:corrupt))
    }

    func testChapterIdentityLineageAndLegacyMigration()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.txt");try Data("甲\n乙\n丙".utf8).write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects")),base=try store.importFile(url)
        var legacy=base,h=EditorHistory()
        h.operations=[.split(chapter:0,line:1,title:"二")];h.cursor=1;legacy.editorHistory=h
        let split=try store.chapterIdentities(legacy)
        let moved=try store.edit(legacy,operation:.move(chapter:1,to:0))
        XCTAssertEqual(try store.chapterIdentities(moved).map(\.id),Array(split.map(\.id).reversed()))
        let merged=try store.edit(moved,operation:.merge(chapter:0))
        XCTAssertEqual(try store.chapterIdentities(merged).first?.mergedIDs,[split[0].id])
        let undo=try store.undoEdit(merged)
        XCTAssertEqual(try store.chapterIdentities(undo),try store.chapterIdentities(moved))
        let branch=try store.edit(legacy,operation:.appendChapter(title:"新",text:"丁"))
        XCTAssertEqual(try store.chapterIdentities(branch).prefix(2).map(\.id),split.map(\.id))
        try store.checkpoint(branch)
        let restored=try XCTUnwrap(store.recovery(base.id))
        XCTAssertEqual(try store.chapterIdentities(restored),try store.chapterIdentities(branch))
        XCTAssertEqual(try store.read(base.id).revision,base.revision)
    }
}
