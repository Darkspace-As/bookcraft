import Foundation
import XCTest
@testable import BookCore
final class EPUBStructureTests:XCTestCase {
    func fixture() throws -> Book {
        let b=try BookEngine.parse(Data("第一章\n甲\n第二章\n乙".utf8),format:.txt)
        let arranged=try TextTransform.preview(b).accept(confirmChanges:true)
        var f=try ZIP.read(BookEngine.export(arranged,as:.epub))
        let header="<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>书</title><link rel=\"stylesheet\" href=\"style.css\"/></head><body>",tail="</body></html>"
        f["EPUB/c1.xhtml"]=Data((header+"<p id=\"a\">甲<a href=\"#note\">注</a></p><aside id=\"note\"><p>注释<a href=\"#a\">返</a></p><img src=\"pic.png\" alt=\"图\"/></aside>"+tail).utf8)
        f["EPUB/c2.xhtml"]=Data((header+"<p><a href=\"c1.xhtml#note\">跨章</a></p>"+tail).utf8)
        let opf=String(decoding:f["EPUB/book.opf"]!,as:UTF8.self).replacingOccurrences(of:"</manifest>",with:"<item id=\"pic\" href=\"pic.png\" media-type=\"image/png\"/></manifest>")
        f["EPUB/book.opf"]=Data(opf.utf8);f["EPUB/pic.png"]=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII=")!
        return try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+f.keys.filter{$0 != "mimetype"}.sorted().map{($0,f[$0]!)}),format:.epub)
    }
    func testSplitMergeAndLinks()throws {
        let b=try fixture();XCTAssertEqual(try EPUBStructure.blockCount(b,chapter:0),2)
        var h=EditorHistory();h.operations=[.epubSplit(chapter:0,block:1,title:"新章")];h.cursor=1
        let split=try ProfessionalEditor.apply(b,history:h),path="EPUB/bc-split-1.xhtml"
        XCTAssertEqual(split.chapters.count,3);XCTAssertEqual(split.navigation.map(\.title),["第一章","新章","第二章"])
        XCTAssertTrue(String(decoding:split.resources["EPUB/c1.xhtml"]!,as:UTF8.self).contains("bc-split-1.xhtml#note"));XCTAssertTrue(String(decoding:split.resources[path]!,as:UTF8.self).contains("c1.xhtml#a"));XCTAssertTrue(String(decoding:split.resources["EPUB/c2.xhtml"]!,as:UTF8.self).contains("bc-split-1.xhtml#note"));XCTAssertEqual(split.resources["EPUB/pic.png"],b.resources["EPUB/pic.png"])
        h.operations.append(.epubMerge(chapter:0));h.cursor=2;let merged=try ProfessionalEditor.apply(b,history:h)
        XCTAssertEqual(merged.chapters.count,2);XCTAssertNil(merged.resources[path]);XCTAssertEqual(try ProfessionalEditor.validate(merged).errors,[]);XCTAssertTrue(String(decoding:merged.resources["EPUB/c1.xhtml"]!,as:UTF8.self).contains("href=\"#note\""));XCTAssertEqual(merged.navigation[1].path,"EPUB/c1.xhtml");XCTAssertNotNil(merged.navigation[1].fragment);XCTAssertEqual(merged.resources["EPUB/pic.png"],b.resources["EPUB/pic.png"])
        h.cursor=0;XCTAssertEqual(try ProfessionalEditor.apply(b,history:h).source,b.source)
    }
    func testAdjacentMove()throws {
        let b=try fixture();var h=EditorHistory();h.operations=[.move(chapter:0,to:1)];h.cursor=1
        let moved=try ProfessionalEditor.apply(b,history:h);XCTAssertEqual(moved.documentPaths,Array(b.documentPaths.reversed()));XCTAssertEqual(moved.navigation.map(\.title),Array(b.navigation.map(\.title).reversed()));XCTAssertEqual(try ProfessionalEditor.validate(moved).errors,[])
        XCTAssertEqual(moved.resources["EPUB/c1.xhtml"],b.resources["EPUB/c1.xhtml"]);XCTAssertEqual(moved.resources["EPUB/c2.xhtml"],b.resources["EPUB/c2.xhtml"])
        h.cursor=0;XCTAssertEqual(try ProfessionalEditor.apply(b,history:h).source,b.source)
    }
    func testRejectUnsupportedStructure()throws {
        let b=try fixture();XCTAssertThrowsError(try EPUBStructure.transform(b,index:0,split:2,title:"坏"));var f=b.resources;f["EPUB/style.css"]=Data("p{background:url(pic.png)}".utf8)
        let input=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+f.keys.filter{$0 != "mimetype"}.sorted().map{($0,f[$0]!)}),format:.epub)
        XCTAssertThrowsError(try EPUBStructure.transform(input,index:0,split:1,title:"拒绝"))
    }
}

extension EPUBStructureTests {
    func testImageInsertRenameDeleteAndUndo()throws {
        let original=try fixture(),png=original.resources["EPUB/pic.png"]!
        var h=EditorHistory();h.operations=[.addImage(chapter:1,name:"new.png",data:png,alt:"图 & 文"),.renameImage(path:"EPUB/new.png",name:"renamed.png")];h.cursor=2
        let changed=try ProfessionalEditor.apply(original,history:h)
        XCTAssertEqual(changed.resources["EPUB/renamed.png"],png);XCTAssertNil(changed.resources["EPUB/new.png"])
        XCTAssertTrue(String(decoding:changed.resources["EPUB/c2.xhtml"]!,as:UTF8.self).contains("src=\"renamed.png\" alt=\"图 &amp; 文\""))
        XCTAssertEqual(changed.navigation,original.navigation);XCTAssertTrue(try ProfessionalEditor.validate(changed).errors.isEmpty)
        h.operations.append(.deleteImage(path:"EPUB/renamed.png"));h.cursor=3;XCTAssertThrowsError(try ProfessionalEditor.apply(original,history:h))
        h.cursor=1;XCTAssertEqual(try ProfessionalEditor.apply(original,history:h).resources["EPUB/new.png"],png)
        h.cursor=0;XCTAssertEqual(try ProfessionalEditor.apply(original,history:h).source,original.source)
        var files=original.resources;files["EPUB/c1.xhtml"]=Data(String(decoding:files["EPUB/c1.xhtml"]!,as:UTF8.self).replacingOccurrences(of:"<img src=\"pic.png\" alt=\"图\"/>",with:"").utf8)
        let unused=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}),format:.epub)
        let deleted=try EPUBStructure.editImage(unused,operation:.deleteImage(path:"EPUB/pic.png"));XCTAssertNil(deleted.resources["EPUB/pic.png"]);XCTAssertTrue(try ProfessionalEditor.validate(deleted).errors.isEmpty)
        XCTAssertThrowsError(try EPUBStructure.editImage(original,operation:.deleteImage(path:"EPUB/pic.png")))
        XCTAssertThrowsError(try EPUBStructure.editImage(original,operation:.addImage(chapter:0,name:"../bad.png",data:png,alt:"")))
        XCTAssertThrowsError(try EPUBStructure.editImage(original,operation:.addImage(chapter:0,name:"pic.png",data:png,alt:"")))
        XCTAssertThrowsError(try EPUBStructure.editImage(original,operation:.renameImage(path:"EPUB/pic.png",name:"wrong.jpg")))
    }
}

extension EPUBStructureTests {
    func testCSSReferencesAndReadOnlyReport()throws {
        let b=try fixture()
        var f=b.resources
        f["EPUB/style.css"]=Data(#"/* url(fake.png) */ p{background:url('pic.png');content:"url(fake2.png)"} @import "missing.css"; h1{background:URL(missing.png)}"#.utf8)
        let changed=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+f.keys.filter{$0 != "mimetype"}.sorted().map{($0,f[$0]!)}),format:.epub)
        let report=try ResourceAudit.inspect(changed)
        XCTAssertEqual(report.missing,["EPUB/style.css → EPUB/missing.css","EPUB/style.css → EPUB/missing.png"])
        XCTAssertFalse(report.candidates.contains("EPUB/pic.png"));XCTAssertEqual(changed.resources,f)
    }
    func testConservativeCSSAndCandidateCoverage()throws {
        let simple=try ResourceAudit.cssReferences(#"@import url('style.css');p{background:url(../images/pic.png)}"#)
        XCTAssertEqual(simple.links,["style.css","../images/pic.png"]);XCTAssertFalse(simple.limited)
        XCTAssertTrue(try ResourceAudit.cssReferences(#"p{background:u\72l(pic.png)}"#).limited)
        XCTAssertTrue(try ResourceAudit.cssReferences("p{background:url(").limited)
    }
    func testCommentBubbleAndUnlistedResourceReport()throws {
        let b=try fixture();var f=b.resources
        let svg=Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><text>1</text></svg>".utf8)
        f["EPUB/bubble.svg"]=svg;f["EPUB/unused.png"]=f["EPUB/pic.png"]!;f["EPUB/loose.png"]=f["EPUB/pic.png"]!
        f["EPUB/book.opf"]=Data(String(decoding:f["EPUB/book.opf"]!,as:UTF8.self).replacingOccurrences(of:"</manifest>",with:"<item id=\"bubble\" href=\"bubble.svg\" media-type=\"image/svg+xml\"/><item id=\"unused\" href=\"unused.png\" media-type=\"image/png\"/></manifest>").utf8)
        f["EPUB/c1.xhtml"]=Data(String(decoding:f["EPUB/c1.xhtml"]!,as:UTF8.self).replacingOccurrences(of:"<a href=\"#note\">注</a>",with:"<a href=\"#note\"><img src=\"bubble.svg\" alt=\"段评\"/></a>").replacingOccurrences(of:"</aside>",with:"<img src=\"loose.png\" srcset=\"pic.png 2x\" alt=\"图\"/></aside>").utf8)
        let input=try BookEngine.parse(ZIP.write([("mimetype",BookEngine.mime)]+f.keys.filter{$0 != "mimetype"}.sorted().map{($0,f[$0]!)}),format:.epub)
        let report=try ResourceAudit.inspect(input)
        XCTAssertEqual(report.unlisted,["EPUB/c1.xhtml → EPUB/loose.png"]);XCTAssertEqual(report.candidates,["EPUB/unused.png"])
        XCTAssertTrue(report.coverageLimited);XCTAssertTrue(report.missing.isEmpty);XCTAssertEqual(input.resources["EPUB/bubble.svg"],svg)
        XCTAssertTrue(try ProfessionalEditor.validate(input).errors.isEmpty)
    }


    func testDiskStructureReplayAndIdentity()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let original=try fixture(),source=root.appendingPathComponent("source.epub")
        try original.source.write(to:source)
        let indexed=try IndexedPublication.open(source)
        var history=EditorHistory()
        history.operations=[.epubSplit(chapter:0,block:1,title:"新章"),.epubMerge(chapter:0),.metadata(title:"新书",author:"作者")]
        for cursor in 1...history.operations.count{
            history.cursor=cursor
            let destination=root.appendingPathComponent("stage-\(cursor).epub")
            try ProfessionalEditor.saveDisk(indexed,history:history,to:destination)
            let disk=try IndexedPublication.open(destination),memory=try ProfessionalEditor.apply(original,history:history)
            XCTAssertEqual(disk.documentPaths,memory.documentPaths);XCTAssertEqual(disk.navigation,memory.navigation)
            XCTAssertEqual(disk.title,memory.title)
            XCTAssertEqual(try ProfessionalEditor.validate(disk).errors,[])
            for path in disk.resourcePaths where !path.hasSuffix(".opf"){XCTAssertEqual(try disk.resourceData(at:path),memory.resources[path])}
            let originalID=try indexed.outline().documents[0].id
            XCTAssertEqual(try disk.outline().documents[0].id,originalID)
        }
        history.operations=[.move(chapter:0,to:1)];history.cursor=1
        let moved=root.appendingPathComponent("moved.epub")
        try ProfessionalEditor.saveDisk(indexed,history:history,to:moved)
        let reordered=try IndexedPublication.open(moved)
        XCTAssertEqual(try reordered.outline().documents.map(\.id),Array(try indexed.outline().documents.map(\.id).reversed()))
        history.operations=[.epubSplit(chapter:0,block:1,title:"新章"),.epubMerge(chapter:99)];history.cursor=2
        let failed=root.appendingPathComponent("failed.epub")
        XCTAssertThrowsError(try ProfessionalEditor.saveDisk(indexed,history:history,to:failed))
        XCTAssertFalse(FileManager.default.fileExists(atPath:failed.path))
        XCTAssertEqual(try Data(contentsOf:source),original.source)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:root.path).allSatisfy{!$0.hasPrefix(".editor-")})
    }

    func testDiskAppendAndImageOperations()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let original=try fixture(),source=root.appendingPathComponent("source.epub")
        try original.source.write(to:source);let indexed=try IndexedPublication.open(source),png=try XCTUnwrap(original.resources["EPUB/pic.png"])
        var history=EditorHistory()
        history.operations=[.appendChapter(title:"第三章",text:"新正文"),.addImage(chapter:2,name:"new.png",data:png,alt:"图"),.renameImage(path:"EPUB/new.png",name:"renamed.png")]
        history.cursor=3
        let output=root.appendingPathComponent("edited.epub")
        try ProfessionalEditor.saveDisk(indexed,history:history,to:output)
        let disk=try IndexedPublication.open(output),memory=try ProfessionalEditor.apply(original,history:history)
        XCTAssertEqual(disk.documentPaths,memory.documentPaths);XCTAssertEqual(disk.navigation,memory.navigation)
        for path in disk.resourcePaths where !path.hasSuffix(".opf"){XCTAssertEqual(try disk.resourceData(at:path),memory.resources[path])}
        history.operations.append(.deleteImage(path:"EPUB/renamed.png"));history.cursor=4
        let failure=root.appendingPathComponent("failure.epub")
        XCTAssertThrowsError(try ProfessionalEditor.saveDisk(indexed,history:history,to:failure))
        XCTAssertFalse(FileManager.default.fileExists(atPath:failure.path))
        var files=original.resources
        files["EPUB/c1.xhtml"]=Data(String(decoding:files["EPUB/c1.xhtml"]!,as:UTF8.self).replacingOccurrences(of:"<img src=\"pic.png\" alt=\"图\"/>",with:"").utf8)
        let unused=root.appendingPathComponent("unused.epub")
        try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)}).write(to:unused)
        history.operations=[.deleteImage(path:"EPUB/pic.png")];history.cursor=1
        let removed=root.appendingPathComponent("removed.epub")
        try ProfessionalEditor.saveDisk(IndexedPublication.open(unused),history:history,to:removed)
        XCTAssertNil(try IndexedPublication.open(removed).resourceData(at:"EPUB/pic.png"))
        XCTAssertEqual(try Data(contentsOf:source),original.source)
    }

    func testVisibleSplitChoicesMatchActualBoundary()throws{
        let book=try fixture(),choices=try EPUBStructure.splitChoices(book,chapter:0)
        XCTAssertEqual(choices.map(\.id),[1])
        let choice=try XCTUnwrap(choices.first)
        XCTAssertTrue(choice.before.contains("甲"));XCTAssertTrue(choice.after.contains("注释"))
        let changed=try EPUBStructure.transform(book,index:0,split:choice.id,title:"新章")
        XCTAssertTrue(changed.chapters[1].text.contains("注释"))
        XCTAssertThrowsError(try EPUBStructure.splitChoices(book,chapter:99))
    }
}
