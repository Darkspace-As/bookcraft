import Foundation
import XCTest
@testable import BookCore

final class DeviceFeedbackTests:XCTestCase {
    func testCommonHTMLDoctypeAndUnsafeEntities()throws {
        let base=try BookEngine.parse(Data("甲乙".utf8),format:.txt,title:"测试")
        let bytes=try BookEngine.export(base,as:.epub)
        var files=try ZIP.read(bytes)
        let path="EPUB/c1.xhtml"
        let original=String(decoding:try XCTUnwrap(files[path]),as:UTF8.self)
        let html=original.replacingOccurrences(of:"<html",with:"<!DOCTYPE html>\n<html")
        files[path]=Data(html.utf8)
        let compatible=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        let imported=try BookEngine.parse(compatible,format:.epub)
        XCTAssertEqual(imported.wordCount,2)
        XCTAssertEqual(try BookEngine.export(imported,as:.epub),compatible)
        XCTAssertThrowsError(try XMLReader.parse(Data("<!DOCTYPE html [<!ENTITY x 'bad'>]><html>&x;</html>".utf8)))
        XCTAssertThrowsError(try XMLReader.parse(Data("<!DOCTYPE html SYSTEM 'https://example.com/test.dtd'><html/>".utf8)))
    }
    func testBookDetailsPersistenceAndInfoPage()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let input=root.appendingPathComponent("书.txt")
        try Data("甲 乙\n丙".utf8).write(to:input)
        let store=ProjectStore(root:root.appendingPathComponent("projects"))
        var d=try store.importFile(input)
        XCTAssertEqual(d.wordCount,3);XCTAssertNotNil(d.imported)
        var details=BookDetails();details.tags="奇幻";details.review="很好 & <推荐>";details.publisher="出版社";details.rating=4
        d.details=details;d.includeDetails=true
        d=try store.save(d);XCTAssertEqual(try store.read(d.id).details,details)
        let url=try store.export(d,format:.epub),out=try BookEngine.load(url)
        XCTAssertTrue(out.chapters.contains{$0.text.contains("字数：3") && $0.text.contains("很好 & <推荐>")})
        XCTAssertEqual(try Data(contentsOf:input),Data("甲 乙\n丙".utf8))
    }
    func testAssetLibraryAndHyphenation()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:root)}
        let store=LocalAssetStore(root:root)
        let a=try store.add(name:"样式.css",data:Data("p{}".utf8))
        XCTAssertEqual(a.kind,.css);XCTAssertEqual(try store.bytes(a),Data("p{}".utf8))
        XCTAssertEqual(try store.list().count,1);XCTAssertThrowsError(try store.add(name:"../x.css",data:Data()))
        try store.remove(a);XCTAssertTrue(try store.list().isEmpty)
        var t=Typography();t.hyphenation=true;t.wrapLongWords=true
        XCTAssertTrue(try t.css(embedded:nil).contains("hyphens:auto"))
        XCTAssertTrue(try t.css(embedded:nil).contains("overflow-wrap:break-word"))
    }
}
