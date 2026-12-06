import Foundation
import XCTest
@testable import BookCore

final class RecoveryStyleTests:XCTestCase {
    func testRecoveryCheckpointDoesNotCommitAndRejectsStale() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.txt");try Data("正文".utf8).write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects"));let original=try store.importFile(url)
        var draft=original;draft.title="";try store.checkpoint(draft)
        XCTAssertEqual(try store.recovery(original.id)?.title,"");XCTAssertEqual(try store.read(original.id).title,original.title)
        XCTAssertThrowsError(try store.save(draft));draft.title="新书";try store.checkpoint(draft);_ = try store.save(draft)
        XCTAssertNil(try store.recovery(original.id));XCTAssertThrowsError(try store.checkpoint(original));XCTAssertEqual(try Data(contentsOf:url),Data("正文".utf8))
        var fresh=try store.read(original.id);fresh.author="作者";try store.checkpoint(fresh);try store.discardRecovery(fresh.id);XCTAssertNil(try store.recovery(fresh.id))
    }
    func testExtractionAndCustomFrontPage() throws {
        let source=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"书名")
        var design=BookDesign(),t=Typography(),p=FrontPage();t.indent=3;t.lineHeight=2;t.sizeEm=1.3;t.foreground="#123456";design.typography=t
        p.components=[.imprint,.title,.subtitle];p.imprint="收藏";p.subtitle="副标题";p.verticalPadding=20;p.titleSize=2;p.textAlignment = .left;design.frontPages=[p]
        let book=try BookEngine.parse(BookEngine.export(source,as:.epub,design:design),format:.epub)
        let extracted=try StyleExtraction.extract(book);XCTAssertNil(extracted.recipe.design?.typography?.indent);XCTAssertNil(extracted.recipe.design?.typography?.lineHeight);XCTAssertTrue(extracted.warnings.contains{$0.contains("冲突样式")});XCTAssertEqual(extracted.recipe.design?.typography?.foreground,"#123456")
        let path=try XCTUnwrap(book.documentPaths.first),html=try XCTUnwrap(String(data:try XCTUnwrap(book.resources[path]),encoding:.utf8))
        XCTAssertTrue(html.contains("padding:20.0%"));XCTAssertTrue(html.contains("font-size:2.0em"));XCTAssertTrue(try XCTUnwrap(html.range(of:"收藏")).lowerBound < (try XCTUnwrap(html.range(of:"<h1"))).lowerBound)
        var simple=Template();simple.indent=3;simple.lineHeight=2
        let simpleBook=try BookEngine.parse(BookEngine.export(source,as:.epub,template:simple),format:.epub)
        let portable=try StyleExtraction.extract(simpleBook);XCTAssertEqual(portable.recipe.design?.typography?.indent,3);XCTAssertEqual(portable.recipe.design?.typography?.lineHeight,2)
        p.components=[.title,.title];design.frontPages=[p];XCTAssertThrowsError(try BookEngine.export(source,as:.epub,design:design))
    }
    func testCrossDocumentPreview() throws {
        let a="<html><body><p><a href=\"b.xhtml#note\">脚注</a><a href=\"https://example.com\">外部</a></p></body></html>"
        let b="<html><body><aside id=\"note\">内容<a href=\"a.xhtml\">返回</a></aside></body></html>"
        var book=Book(title:"书",author:"",chapters:[Chapter(title:"甲",text:"甲"),Chapter(title:"乙",text:"乙")],format:.epub,source:Data(),resources:["a.xhtml":Data(a.utf8),"b.xhtml":Data(b.utf8)])
        book.documentPaths=["a.xhtml","b.xhtml"]
        let html=try PreviewRenderer.html(book:book,page:0,design:nil),url=try XCTUnwrap(URL(string:"bookcraft-preview://page/1#note"))
        XCTAssertTrue(html.contains(url.absoluteString));XCTAssertFalse(html.contains("example.com"));XCTAssertEqual(PreviewRenderer.destination(url,book:book)?.fragment,"note")
        XCTAssertNil(PreviewRenderer.destination(URL(string:"bookcraft-preview://page/1#missing")!,book:book));XCTAssertNil(PreviewRenderer.destination(URL(string:"https://page/1#note")!,book:book))
        XCTAssertTrue(try PreviewRenderer.html(book:book,page:1,design:nil,anchor:"note").contains("href=\"#note\""))
    }

}
