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
