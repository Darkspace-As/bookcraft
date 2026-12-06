import Foundation
import XCTest
@testable import BookCore
final class BookCoreTests: XCTestCase {
    func testFourPaths() throws {
        let source=Data("\u{feff}第一章\r\n山间 & <雨>".utf8), book=try BookEngine.parse(source,format:.txt,title:"山 & 海")
        XCTAssertEqual(try BookEngine.export(book,as:.txt),Data("第一章\n山间 & <雨>".utf8))
        let epub=try BookEngine.export(book,as:.epub), parsed=try BookEngine.parse(epub,format:.epub)
        XCTAssertEqual(parsed.title,"山 & 海"); XCTAssertEqual(parsed.chapters[0].text,"第一章\n山间 & <雨>\n")
        XCTAssertEqual(try BookEngine.export(parsed,as:.epub),epub)
        XCTAssertThrowsError(try BookEngine.export(parsed,as:.txt)); XCTAssertEqual(try BookEngine.export(parsed,as:.txt,allowLossy:true),Data("第一章\n山间 & <雨>\n".utf8))
    }
    func testTemplateAndOCF() throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt); var template=Template(); template.frontPage=true; template.indent=3
        let data=try BookEngine.export(book,as:.epub,template:template), files=try ZIP.read(data)
        XCTAssertEqual(String(data:data[30..<38],encoding:.utf8),"mimetype"); XCTAssertEqual(Array(data[8..<10]),[0,0]); XCTAssertEqual(Array(data[28..<30]),[0,0]); XCTAssertNotNil(files["EPUB/front.xhtml"])
        XCTAssertTrue(String(decoding:files["EPUB/style.css"]!,as:UTF8.self).contains("3.0em")); template.lineHeight = .infinity; XCTAssertThrowsError(try BookEngine.export(book,as:.epub,template:template))
    }
    func testUnsafeAndCorrupt() throws {
        XCTAssertThrowsError(try ZIP.write([("../evil",Data())])); XCTAssertThrowsError(try ZIP.write([("x",Data()),("x",Data())]))
        var zip=try ZIP.write([("x",Data([1,2,3]))]); zip[31]=42; XCTAssertThrowsError(try ZIP.read(zip)); XCTAssertThrowsError(try BookEngine.parse(Data([0xff]),format:.txt))
        XCTAssertThrowsError(try BookEngine.path("../../x",relativeTo:"EPUB/book.opf")); XCTAssertEqual(try BookEngine.path("../image%20a.png",relativeTo:"EPUB/text/book.opf"),"EPUB/image a.png")
    }
    func testSlicedZIPAndUTF16() throws {
        let zip=try ZIP.write([("x",Data([1,2,3]))]); var prefixed=Data([0]); prefixed.append(zip)
        XCTAssertEqual(try ZIP.read(prefixed.dropFirst())["x"],Data([1,2,3]))
        let book=try BookEngine.parse(Data([0xff,0xfe,0x2d,0x4e]),format:.txt); XCTAssertEqual(book.chapters[0].text,"中")
    }
    func testDeflate() throws {
        // raw DEFLATE stream for 'hello'
        XCTAssertEqual(try ZIP.inflateRaw(Data([203,72,205,201,201,7,0]),size:5),Data("hello".utf8))
        XCTAssertThrowsError(try ZIP.inflateRaw(Data([203,72,205,201,201,7,0]),size:4))
    }
    func testFileProtection() throws {
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true); defer { try? FileManager.default.removeItem(at:dir) }
        let source=dir.appendingPathComponent("a.txt"), destination=dir.appendingPathComponent("b.epub"), raw=Data("正文".utf8); try raw.write(to:source)
        XCTAssertThrowsError(try BookEngine.convert(from:source,to:source)); try BookEngine.convert(from:source,to:destination)
        let first=try Data(contentsOf:destination); XCTAssertThrowsError(try BookEngine.convert(from:source,to:destination)); XCTAssertEqual(try Data(contentsOf:destination),first); XCTAssertEqual(try Data(contentsOf:source),raw)
    }
}
