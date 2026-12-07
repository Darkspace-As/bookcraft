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

    func testPublicationOutlineKeepsNestedTOC()throws{
        let txt=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"甲")
        var files=try ZIP.read(BookEngine.export(txt,as:.epub))
        files["EPUB/nav.xhtml"]=Data("""
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>目录</title></head><body><nav epub:type="toc"><ol><li><span>第一卷</span><ol><li><a href="c1.xhtml">第一章</a></li></ol></li></ol></nav><nav epub:type="landmarks"><ol><li><a href="c1.xhtml">正文</a></li></ol></nav></body></html>
        """.utf8)
        let book=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub)
        let outline=try PublicationOutline.build(book)
        XCTAssertEqual(outline.toc.first?.title,"第一卷");XCTAssertEqual(outline.toc.first?.children?.first?.target?.path,"EPUB/c1.xhtml")
        XCTAssertEqual(outline.landmarks.first?.title,"正文");XCTAssertEqual(outline.documents.first?.path,"EPUB/c1.xhtml")
        XCTAssertEqual(book.navigation.map(\.title),["第一章"])
        XCTAssertEqual(try PublicationOutline.build(book).documents.first?.id,outline.documents.first?.id)
    }
    func testFrontPageIDsRoundTripAndLegacy()throws{
        let p=FrontPage();XCTAssertNotNil(p.pageID)
        let copy=try JSONDecoder().decode(FrontPage.self,from:JSONEncoder().encode(p))
        XCTAssertEqual(p.pageID,copy.pageID)
        XCTAssertNil(try JSONDecoder().decode(FrontPage.self,from:Data("{}".utf8)).pageID)
    }

    func testLegacyMigrationSharedBlobsAndSafeCompaction()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("book.txt");try Data("正文".utf8).write(to:source)
        let store=ProjectStore(root:root.appendingPathComponent("projects"));var d=try store.importFile(source)
        let png=try XCTUnwrap(Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII="))
        var design=BookDesign(),p=FrontPage.illustratedPreset(),b=FrontBlock.make(.image)
        b.image=png;p.blocks?.append(b);design.coverImage=png;design.frontPages=[p];d.design=design
        let dir=store.root.appendingPathComponent(d.id.uuidString),manifest=dir.appendingPathComponent("draft.json")
        // Simulate a previous version's portable Base64 draft.
        try JSONEncoder().encode(d).write(to:manifest,options:.atomic)
        XCTAssertEqual(try store.read(d.id).design?.coverImage,png)
        d=try store.save(d)
        XCTAssertEqual(try ProjectBlobStore.schema(Data(contentsOf:manifest)),2)
        let storage=try store.projectStorage(d.id);XCTAssertEqual(storage.blobCount,1);XCTAssertEqual(storage.storedBytes,png.count)
        let v=try store.createVersion(d.id,name:"含图片")
        d.design=nil;d=try store.save(d)
        XCTAssertEqual(try store.projectStorage(d.id,compact:true).reclaimedCount,0)
        var recovery=d;recovery.design=design;try store.checkpoint(recovery)
        try store.deleteVersion(d.id,version:v.id)
        XCTAssertEqual(try store.projectStorage(d.id,compact:true).reclaimedCount,0)
        let recoveryURL=dir.appendingPathComponent("recovery.json"),good=try Data(contentsOf:recoveryURL)
        try Data("invalid".utf8).write(to:recoveryURL)
        XCTAssertThrowsError(try store.projectStorage(d.id,compact:true))
        try good.write(to:recoveryURL)
        XCTAssertEqual(try store.recovery(d.id)?.design?.coverImage,png)
        try store.discardRecovery(d.id)
        XCTAssertEqual(try store.projectStorage(d.id,compact:true).reclaimedBytes,png.count)
        XCTAssertEqual(try store.read(d.id).title,d.title)
    }
    func testBlobTamperAndAtomicManifestFailure()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.txt");try Data("甲".utf8).write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects"));var d=try store.importFile(url)
        let original=d,dir=store.root.appendingPathComponent(d.id.uuidString),manifest=dir.appendingPathComponent("draft.json"),before=try Data(contentsOf:manifest)
        let png=try XCTUnwrap(Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII="))
        var design=BookDesign();design.coverImage=png;d.design=design
        let assetDir=dir.appendingPathComponent("Assets-v1");try Data("not directory".utf8).write(to:assetDir)
        XCTAssertThrowsError(try store.save(d));XCTAssertEqual(try Data(contentsOf:manifest),before)
        XCTAssertEqual(try store.read(d.id).modified,original.modified)
        try FileManager.default.removeItem(at:assetDir);d=try store.save(d)
        let blob=try XCTUnwrap(FileManager.default.contentsOfDirectory(at:assetDir,includingPropertiesForKeys:nil).first)
        var corrupt=png;corrupt[0] ^= 1;try corrupt.write(to:blob)
        XCTAssertThrowsError(try store.read(d.id));XCTAssertThrowsError(try store.projectStorage(d.id,compact:true))
        try png.write(to:blob);XCTAssertEqual(try store.read(d.id).design?.coverImage,png)
    }
    func testPreparedArtifactRejectsTampering()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("book.txt");try Data("正文".utf8).write(to:source)
        let store=ProjectStore(root:root.appendingPathComponent("projects")),d=try store.importFile(source),prepared=try store.prepareEPUB(d)
        var bytes=try Data(contentsOf:prepared.url);bytes[0] ^= 1;try bytes.write(to:prepared.url,options:.atomic)
        XCTAssertThrowsError(try store.savePrepared(prepared,for:d));XCTAssertEqual(try store.read(d.id).modified,d.modified)
    }

    func testPublicationGraphDiagnosticsAndDuplicateAssets()throws{
        let txt=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"甲")
        var files=try ZIP.read(BookEngine.export(txt,as:.epub))
        let html="""
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>章节</title></head><body><p id="a"><a id="r" epub:type="noteref" href="#n">注</a><a href="#missing">坏链接</a><img src="a.png"/></p><p id="a">重复</p><aside epub:type="footnote" id="n">脚注</aside></body></html>
        """
        files["EPUB/c1.xhtml"]=Data(html.utf8)
        let png=Data([1,2,3]);files["EPUB/a.png"]=png;files["EPUB/b.png"]=png
        let opf=String(decoding:try XCTUnwrap(files["EPUB/book.opf"]),as:UTF8.self).replacingOccurrences(of:"</manifest>",with:"<item id=\"a\" href=\"a.png\" media-type=\"image/png\"/><item id=\"b\" href=\"b.png\" media-type=\"image/png\"/></manifest>")
        files["EPUB/book.opf"]=Data(opf.utf8)
        let book=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub)
        let graph=try PublicationGraph.inspect(book),codes=Set(graph.diagnostics.map(\.code))
        XCTAssertTrue(codes.contains(.missingAnchor));XCTAssertTrue(codes.contains(.duplicateAnchor))
        XCTAssertTrue(codes.contains(.missingAlt));XCTAssertTrue(codes.contains(.noteWithoutBacklink));XCTAssertTrue(codes.contains(.duplicateAsset))
        XCTAssertEqual(graph.duplicates.first?.repeatedBytes,3)
        XCTAssertTrue(graph.edges.contains{$0.kind == .noteReference && $0.targetFragment=="n"})
        XCTAssertEqual(try PublicationGraph.inspect(book).diagnostics.map(\.id),graph.diagnostics.map(\.id))
    }
    func testVersionDiffAndRevisionIdentity()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.txt");try Data("甲".utf8).write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects"));var d=try store.importFile(url)
        XCTAssertNotNil(d.revision)
        let v=try store.createVersion(d.id,name:"原始"),revision=d.revision
        d.title="改名";d=try store.save(d);XCTAssertNotEqual(d.revision,revision)
        XCTAssertEqual(try store.compareVersion(d.id,version:v.id).map(\.id),["书名"])
        var stale=d;stale.revision=revision;XCTAssertThrowsError(try store.save(stale))
        let first=try store.edit(d,operation:.appendChapter(title:"第二章",text:"乙"))
        let operation=first.editorHistory?.operationIDs?.first;XCTAssertNotNil(operation)
        let undone=try store.undoEdit(first),replacement=try store.edit(undone,operation:.appendChapter(title:"第三章",text:"丙"))
        XCTAssertNotEqual(replacement.editorHistory?.operationIDs?.first,operation)
    }

}
