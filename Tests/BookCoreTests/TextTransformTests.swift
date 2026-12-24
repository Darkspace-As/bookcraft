import Foundation
import XCTest
@testable import BookCore
final class TextTransformTests: XCTestCase {
    func testEncoding() throws {
        let text="中文測試𠀀"
        for encoding in [TextEncoding.gb18030,.gbk,.big5] {
            let original=encoding == .gb18030 ? text : "中文測試"
            let bytes=try XCTUnwrap(encoding.encode(original))
            let gbk = Data([0xd6,0xd0,0xce,0xc4,0x9c,0x79,0xd4,0x87])
            let expected = encoding == .big5 ? Data([0xa4,0xa4,0xa4,0xe5,0xb4,0xfa,0xb8,0xd5])
                : encoding == .gbk ? gbk : gbk + Data([0x95,0x32,0x82,0x36])
            XCTAssertEqual(bytes, expected)
            XCTAssertEqual(try TextImport.decode(bytes,encoding:encoding).text,original)
        }
        let long = String(repeating: "中文測試𠀀", count: 8192)
        let data = try XCTUnwrap(TextEncoding.gb18030.encode(long))
        XCTAssertEqual(try TextImport.decode(data, encoding: .gb18030).text, long)
        XCTAssertThrowsError(try TextImport.decode(data, encoding: .gbk))
        let ambiguous=Data([0xd6,0xd0]); XCTAssertTrue(try TextImport.candidates(ambiguous).contains(.big5)); XCTAssertThrowsError(try TextImport.decode(ambiguous))
        XCTAssertEqual(try TextImport.decode(ambiguous,encoding:.gbk).text,"中")
        XCTAssertThrowsError(try TextImport.decode(Data([0xff]),encoding:.gb18030))
        XCTAssertThrowsError(try TextImport.decode(Data([0xef,0xbb,0xbf,65]),encoding:.gbk))
    }
    func testChaptersAndVolumesNoLoss() throws {
        let text="序言文字\n第一卷 山海\n第1章 开端\n甲\n\n第3章 相见\n乙\n第3章 相见\n丙\n第二卷 新篇\n第一章 归来\n丁\n"
        let book=try BookEngine.parse(Data(text.utf8),format:.txt), preview=try TextTransform.preview(book)
        XCTAssertEqual(preview.proposed.chapters.count,7); XCTAssertEqual(preview.report.volumeCount,2)
        XCTAssertTrue(preview.report.warnings.contains{$0.contains("Duplicate")}); XCTAssertTrue(preview.report.warnings.contains{$0.contains("sequence")})
        XCTAssertThrowsError(try preview.accept()); let edited=try preview.accept(confirmChanges:true)
        XCTAssertEqual(try BookEngine.export(edited,as:.txt),Data(text.utf8)); XCTAssertEqual(try BookEngine.export(book,as:.txt),Data(text.utf8))
        let epub=try BookEngine.export(edited,as:.epub), files=try ZIP.read(epub)
        XCTAssertTrue(String(decoding:files["EPUB/nav.xhtml"]!,as:UTF8.self).contains("<span>第一卷 山海</span><ol>"))
        XCTAssertTrue(String(decoding:files["EPUB/c3.xhtml"]!,as:UTF8.self).contains("<h1>第1章 开端</h1>"))
    }
    func testRulesPreviewAndConversion() throws {
        let text="第一章\n廣告123  \n\n\n漢字\n第二章\n這是一段很長很長的文字需要進行斷行修復測試\n接續文字。"
        let book=try BookEngine.parse(Data(text.utf8),format:.txt); var plan=TextPlan(); plan.trimTrailingWhitespace=true; plan.collapseBlankLines=true; plan.joinWrappedLines=true; plan.replacements=[ReplaceRule("廣告[0-9]+","",regex:true),ReplaceRule("接續","後續")]; plan.script = .simplified; plan.chaptersPerVolume=1
        let p=try TextTransform.preview(book,plan:plan); XCTAssertTrue(p.report.requiresConfirmation); XCTAssertEqual(p.report.volumeCount,2); XCTAssertTrue(p.report.changes.count>=5)
        let out=String(decoding:try BookEngine.export(p.accept(confirmChanges:true),as:.txt),as:UTF8.self); XCTAssertFalse(out.contains("廣告")); XCTAssertTrue(out.contains("汉字")); XCTAssertTrue(out.contains("后续文字。")); XCTAssertEqual(try BookEngine.export(book,as:.txt),Data(text.utf8))
    }
    func testRejectUnsafeRegexAndEPUBEditing() throws {
        let book=try BookEngine.parse(Data("aaaa\n".utf8),format:.txt); var plan=TextPlan(); plan.replacements=[ReplaceRule("(a+)+$","x",regex:true)]; XCTAssertThrowsError(try TextTransform.preview(book,plan:plan))
        let epub=try BookEngine.parse(BookEngine.export(book,as:.epub),format:.epub); XCTAssertThrowsError(try TextTransform.preview(epub)); XCTAssertEqual(try BookEngine.export(epub,as:.epub),epub.source)
    }
    func testNavigationAndResourcePreservation() throws {
        let book=try BookEngine.parse(Data("第1章\n甲\n第2章\n乙".utf8),format:.txt)
        let split=try TextTransform.preview(book).accept(confirmChanges:true)
        let original=try BookEngine.export(split,as:.epub), parsed=try BookEngine.parse(original,format:.epub)
        XCTAssertEqual(parsed.navigation.map(\.title),["第1章","第2章"])
        XCTAssertTrue(parsed.resourcePaths.contains("EPUB/style.css"))
        XCTAssertEqual(try BookEngine.export(parsed,as:.epub),original)
    }
    func testAutomaticVolumeAndNoHeading() throws {
        let book=try BookEngine.parse(Data("无标题正文\n".utf8),format:.txt); let p=try TextTransform.preview(book); XCTAssertEqual(p.report.chapterCount,1); XCTAssertFalse(p.report.requiresConfirmation)
        var plan=TextPlan(); plan.chaptersPerVolume=1
        let b=try BookEngine.parse(Data("第1章\n甲\n第2章\n乙".utf8),format:.txt); XCTAssertEqual(try TextTransform.preview(b,plan:plan).report.volumeCount,2)
    }
}

extension TextTransformTests {
    func testDetectionAndExplicitDecodingAgreeOnBOMAndLineEndings() throws {
        let original = "甲\r\n乙\r丙\n丁"
        let samples: [(TextEncoding, [UInt8])] = [(.utf8, [0xef,0xbb,0xbf]), (.utf16LE, [0xff,0xfe]), (.utf16BE, [0xfe,0xff])]
        for (encoding, bom) in samples {
            let bytes = Data(bom) + (try XCTUnwrap(original.data(using: encoding.foundation)))
            XCTAssertEqual(try TextImport.candidates(bytes), [encoding])
            XCTAssertEqual(try TextImport.decode(bytes).text, "甲\n乙\n丙\n丁")
            XCTAssertEqual(try TextImport.decode(bytes, encoding: encoding).text, "甲\n乙\n丙\n丁")
            XCTAssertThrowsError(try TextImport.decode(bytes, encoding: .big5))
        }
        let slice = Data([1,2] + Array("正文\n".utf8)).dropFirst(2)
        XCTAssertEqual(try TextImport.decode(slice).text, "正文\n")
        XCTAssertThrowsError(try TextImport.decode(Data([0xef,0xbb,0xbf,0x80])))
        XCTAssertThrowsError(try TextImport.decode(Data([0x41,0x00]), encoding: .utf8))
        XCTAssertEqual(try TextImport.decode(Data()).text, "")
    }
}
