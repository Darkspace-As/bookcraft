import Foundation
import XCTest
@testable import BookCore

final class DiskOutputTests:XCTestCase {
    func sandbox()throws->URL {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);return root
    }
    func testLazyZIPMatchesMemoryAndIndependentEntries()throws {
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let target=root.appendingPathComponent("output.zip"),entries=[("mimetype",BookEngine.mime),("001/甲.txt",Data(String(repeating:"书📚\n",count:40_000).utf8)),("002/empty.txt",Data())]
        var requested=[Int]();try ZIP.writeFile(to:target,count:entries.count){i in requested.append(i);return entries[i]}
        XCTAssertEqual(requested,[0,1,2]);let bytes=try Data(contentsOf:target)
        XCTAssertEqual(bytes,try ZIP.write(entries));XCTAssertEqual(try ZIP.read(bytes),Dictionary(uniqueKeysWithValues:entries))
        XCTAssertThrowsError(try ZIP.writeFile(to:target,count:1){_ in ("other",Data())});XCTAssertEqual(try Data(contentsOf:target),bytes)
    }
    func testAtomicOutputFailureLeavesNoPartialFile()throws {
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let target=root.appendingPathComponent("partial.zip")
        XCTAssertThrowsError(try ZIP.writeFile(to:target,count:3){i in if i==2{throw BookError.invalid("injected read failure")};return("\(i).txt",Data(repeating:65,count:256*1024))})
        XCTAssertFalse(FileManager.default.fileExists(atPath:target.path));XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        XCTAssertThrowsError(try ZIP.writeFile(to:target,count:2){_ in ("same",Data([1]))});XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        XCTAssertThrowsError(try AtomicOutput.write(to:target){handle in try handle.write(contentsOf:Data([1]));throw BookError.invalid("injected write failure")});XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
    }
    func testChunkedTXTUnicodeAndLossyGuard()throws {
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let text=String(repeating:"甲👩‍💻e\u{301}\n",count:90_000),chapters=[Chapter(title:"一",text:text),Chapter(title:"二",text:""),Chapter(title:"三",text:"末尾\n")]
        let book=Book(title:"书",author:"",chapters:chapters,format:.txt,source:Data(),resources:[:]),source=root.appendingPathComponent("source.txt"),target=root.appendingPathComponent("output.txt")
        try Data("原书".utf8).write(to:source);try BookEngine.save(book,to:target,protecting:source)
        XCTAssertEqual(try Data(contentsOf:target),try BookEngine.export(book,as:.txt));XCTAssertEqual(try Data(contentsOf:source),Data("原书".utf8))
        let epub=try BookEngine.parse(BookEngine.export(try BookEngine.parse(Data("正文".utf8),format:.txt),as:.epub),format:.epub),lossy=root.appendingPathComponent("lossy.txt")
        XCTAssertThrowsError(try BookEngine.writeTXT(epub,to:lossy,allowLossy:false));XCTAssertFalse(FileManager.default.fileExists(atPath:lossy.path))
        try BookEngine.writeTXT(epub,to:lossy,allowLossy:true);XCTAssertEqual(try Data(contentsOf:lossy),try BookEngine.export(epub,as:.txt,allowLossy:true))
    }
    func testIndexedPublicationAndDiskWriterParity()throws{
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let src=root.appendingPathComponent("input.txt"),out=root.appendingPathComponent("book.epub")
        try Data("第一章\n甲 & 乙\n第二章\n丙".utf8).write(to:src)
        let original=try BookEngine.load(src),plan=TextPlan(),arranged=try TextTransform.preview(original,plan:plan).accept(confirmChanges:true)
        try BookEngine.save(arranged,to:out,protecting:src)
        let book=try BookEngine.load(out),p=try IndexedPublication.open(out)
        XCTAssertEqual(p.wordCount,book.wordCount);XCTAssertEqual(p.documentPaths,book.documentPaths);XCTAssertEqual(p.navigation,book.navigation)
        XCTAssertEqual(p.documentCount,book.chapters.count)
        for i in book.chapters.indices{XCTAssertEqual(try p.chapter(i),book.chapters[i]);XCTAssertEqual(try p.previewHTML(page:i,design:nil),try PreviewRenderer.html(book:book,page:i,design:nil))}
        XCTAssertEqual(try p.materialize().source,book.source)
        XCTAssertEqual(try ResourceAudit.inspect(p).text,try ResourceAudit.inspect(book).text)
        XCTAssertEqual(try p.outline().documents.map(\.id),try PublicationOutline.build(book).documents.map(\.id))
    }
    func testDigestKnownVectorsAndPortableParity(){
        for (text,expected) in [("","e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),("abc","ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")]{
            let bytes=Data(text.utf8);XCTAssertEqual(ContentDigest.portable(bytes),expected);XCTAssertEqual(ContentDigest.sha256(bytes),expected)
        }
        let bytes=Data(repeating:97,count:1000)
        XCTAssertEqual(ContentDigest.portable(bytes),ContentDigest.sha256(bytes))
    }

    func testDiskDesignPreservesResourcesAndText()throws{
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let txt=try BookEngine.parse(Data("第一章\n原正文 & 内容".utf8),format:.txt,title:"测试")
        let src=root.appendingPathComponent("source.epub"),dest=root.appendingPathComponent("designed.epub")
        try BookEngine.export(txt,as:.epub).write(to:src)
        let original=try IndexedPublication.open(src),before=try Data(contentsOf:src)
        var design=BookDesign();design.frontPages=[.illustratedPreset()]
        try DesignEngine.save(original,to:dest,design:design)
        let result=try IndexedPublication.open(dest)
        XCTAssertEqual(result.documentCount,original.documentCount+1)
        XCTAssertEqual(result.navigation,original.navigation)
        for path in original.resourcePaths where path != "EPUB/book.opf"{XCTAssertEqual(try result.resourceData(at:path),try original.resourceData(at:path))}
        XCTAssertEqual(try result.chapter(1),try original.chapter(0))
        XCTAssertEqual(try Data(contentsOf:src),before)
        XCTAssertThrowsError(try DesignEngine.save(original,to:dest,design:design))
        var typography=Typography();typography.indent=3;design.typography=typography
        let styled=root.appendingPathComponent("styled.epub");try DesignEngine.save(original,to:styled,design:design)
        let p=try IndexedPublication.open(styled)
        XCTAssertEqual(try p.chapter(1),try original.chapter(0))
        let css=try XCTUnwrap(p.resourcePaths.first{$0.contains("bcdesign-") && $0.hasSuffix("/style.css")})
        XCTAssertEqual(try p.resourceData(at:css),Data("p{text-indent:3.0em;}".utf8))
        XCTAssertEqual(try p.resourceData(at:"EPUB/style.css"),try original.resourceData(at:"EPUB/style.css"))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:root.path).allSatisfy{!$0.hasPrefix(".design-")})
    }
    func testDiskDesignFailureLeavesNoOutput()throws{
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let src=root.appendingPathComponent("source.epub"),dest=root.appendingPathComponent("bad.epub")
        let txt=try BookEngine.parse(Data("正文".utf8),format:.txt)
        try BookEngine.export(txt,as:.epub).write(to:src)
        var design=BookDesign(),style=Typography();style.foreground="red;invalid";design.typography=style
        XCTAssertThrowsError(try DesignEngine.save(IndexedPublication.open(src),to:dest,design:design))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),["source.epub"])
    }


    func testDiskProfessionalEditorParityAndRollback()throws{
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("source.epub"),target=root.appendingPathComponent("edited.epub")
        let book=try BookEngine.parse(Data("原正文 & 内容".utf8),format:.txt,title:"测试")
        let raw=try BookEngine.export(book,as:.epub);try raw.write(to:source)
        let original=try IndexedPublication.open(source),path=try XCTUnwrap(original.documentPaths.first)
        let memory=try original.materialize()
        let paragraphs=try ProfessionalEditor.paragraphs(memory,path:path)
        let index=try XCTUnwrap(paragraphs.firstIndex(where:{$0.text.contains("原正文")}))
        var history=EditorHistory();history.operations=[.metadata(title:"新书",author:"作者"),.paragraph(path:path,index:index,text:"新正文 & 内容"),.stylesheet(path:"EPUB/style.css",css:"p { color: #123456; }")]
        history.cursor=history.operations.count
        try ProfessionalEditor.saveDisk(original,history:history,to:target)
        let disk=try IndexedPublication.open(target),expected=try ProfessionalEditor.apply(memory,history:history)
        XCTAssertEqual(disk.title,expected.title);XCTAssertEqual(disk.author,expected.author)
        XCTAssertEqual(disk.documentPaths,expected.documentPaths);XCTAssertEqual(disk.navigation,expected.navigation)
        XCTAssertEqual(try disk.chapter(0),expected.chapters[0])
        for resource in disk.resourcePaths where !resource.hasSuffix(".opf"){
            XCTAssertEqual(try disk.resourceData(at:resource),expected.resourceData(at:resource))
        }
        XCTAssertEqual(try Data(contentsOf:source),raw)
        let failure=root.appendingPathComponent("invalid.epub")
        history.operations.append(.paragraph(path:path,index:9999,text:"失败"));history.cursor+=1
        XCTAssertThrowsError(try ProfessionalEditor.saveDisk(original,history:history,to:failure))
        XCTAssertFalse(FileManager.default.fileExists(atPath:failure.path))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:root.path).allSatisfy{!$0.hasPrefix(".editor-")})
        history.operations=[.epubSplit(chapter:0,block:1,title:"拆分")];history.cursor=1
        XCTAssertTrue(ProfessionalEditor.supportsDiskHistory(history))
    }

    func testTypographySampleUsesSafeSharedRenderer()throws{
        var design=BookDesign(),style=Typography()
        style.sizeEm=1.4;style.lineHeight=2.1;style.indent=3;style.foreground="#493829";style.background="#F5EAD6";design.typography=style
        let html=try PreviewRenderer.typographySample(title:"章 & 名",text:"<script>alert(1)</script>\n正文",design:design)
        XCTAssertTrue(html.contains("font-size:1.4em"))
        XCTAssertTrue(html.contains("line-height:2.1"))
        XCTAssertTrue(html.contains("text-indent:3.0em"))
        XCTAssertTrue(html.contains("background-color:#F5EAD6"))
        XCTAssertTrue(html.contains("章 &amp; 名"))
        XCTAssertTrue(html.contains("&lt;script&gt;"))
        XCTAssertFalse(html.contains("<script>"))
        let long=try PreviewRenderer.typographySample(title:"章",text:String(repeating:"甲",count:5000),design:design)
        XCTAssertEqual(long.filter{$0=="甲"}.count,3000)
    }
}
