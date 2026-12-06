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
    func testLegacyExternalDTDsPreserveOriginalAndAllowEditing()throws {
        let original=try BookEngine.export(BookEngine.parse(Data("正文".utf8),format:.txt,title:"书"),as:.epub)
        var files=try ZIP.read(original)
        let path="EPUB/c1.xhtml",nav="EPUB/nav.xhtml"
        let html=String(decoding:try XCTUnwrap(files[path]),as:UTF8.self)
        files[path]=Data(html.replacingOccurrences(of:"<html",with:"<!-- legacy -->\n<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.1//EN\" \"http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd\">\n<html").replacingOccurrences(of:"正文",with:"正文&nbsp;&mdash;").utf8)
        let ncx=Data("""
        <?xml version="1.0"?>
        <!DOCTYPE ncx PUBLIC '-//NISO//DTD ncx 2005-1//EN' 'http://www.daisy.org/z3986/2005/ncx-2005-1.dtd'>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/"><navMap><navPoint id="n"><navLabel><text>旧目录</text></navLabel><content src="c1.xhtml"/></navPoint></navMap></ncx>
        """.utf8)
        files["EPUB/toc.ncx"]=ncx
        let opf=String(decoding:try XCTUnwrap(files["EPUB/book.opf"]),as:UTF8.self)
        files["EPUB/book.opf"]=Data(opf.replacingOccurrences(of:"properties=\"nav\"",with:"").replacingOccurrences(of:"</manifest>",with:"<item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/></manifest>").replacingOccurrences(of:"<spine>",with:"<spine toc=\"ncx\">").utf8)
        XCTAssertNotNil(files[nav])
        func archive(_ f:[String:Data])throws->Data{try ZIP.write([("mimetype",BookEngine.mime)]+f.keys.filter{$0 != "mimetype"}.sorted().map{($0,f[$0]!)})}
        let bytes=try archive(files),book=try BookEngine.parse(bytes,format:.epub)
        XCTAssertTrue(book.chapters[0].text.contains("正文\u{A0}—"))
        XCTAssertEqual(book.navigation.first?.title,"旧目录")
        XCTAssertEqual(try BookEngine.export(book,as:.epub),bytes)
        let patch=try XMLPatch(try XCTUnwrap(files[path]))
        let end=try patch.unique("body",parent:["html"],closing:true)
        let edited=try patch.applying([(NSRange(location:end.range.location,length:0),"<p>新增</p>")])
        XCTAssertTrue(try XMLReader.parse(edited).plain.contains("新增"))
        XCTAssertFalse(String(decoding:edited,as:UTF8.self).contains("<!DOCTYPE"))
        files[path]=Data(html.replacingOccurrences(of:"<html",with:"<!DOCTYPE html [<!ENTITY bad SYSTEM 'file:///private/test'>]><html").utf8)
        XCTAssertThrowsError(try BookEngine.parse(archive(files),format:.epub)){error in
            XCTAssertTrue(String(describing:error).contains(path))
        }
    }
    func testDTDWhitelistAndEntitySafety()throws {
        let safe=Data(#"<!DOCTYPE html SYSTEM 'https://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd'><html><p>&nbsp;&amp;nbsp;<![CDATA[&nbsp;]]></p></html>"#.utf8)
        XCTAssertEqual(try XMLReader.parse(safe).text,"\u{A0}&nbsp;&nbsp;")
        for xml in [
            "<!DOCTYPE html SYSTEM 'file:///etc/passwd'><html/>",
            "<!DOCTYPE html SYSTEM 'http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd' [<!ENTITY x 'bad'>]><html/>",
            "<!DOCTYPE html PUBLIC '-//wrong//EN' 'http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd'><html/>",
            "<!DOCTYPE html><!DOCTYPE html><html/>",
            "<!DOCTYPE html><ncx/>",
            "<!DOCTYPE html><html>&unknown;</html>"
        ] {XCTAssertThrowsError(try XMLReader.parse(Data(xml.utf8)),xml)}
    }

}
