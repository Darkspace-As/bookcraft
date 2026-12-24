import XCTest
@testable import BookCore

final class BibliographyTests:XCTestCase{
    func testPrecisionAndEditionConflicts()throws{
        XCTAssertEqual(Bibliography.precision("2001年"),"2001")
        XCTAssertEqual(Bibliography.precision("2019年6月"),"2019-06")
        XCTAssertEqual(Bibliography.precision("2005-1"),"2005-01")
        XCTAssertNil(Bibliography.precision("2025-02-29"))
        XCTAssertEqual(Bibliography.isbn("0-14-032872-6"),"9780140328721")
        let folder=try PreviewArchiveLease(prefix:"test-editions-"),store=ProjectStore(root:folder.directory)
        let file=folder.directory.appendingPathComponent("sample.txt")
        try Data("春天来了。".utf8).write(to:file)
        var d=try store.importFile(file)
        let base=d
        d.title="春山";d.author="清水"
        var info=BookDetails();info.translator="青木";info.isbn="9780140328721";info.published="2005-01"
        d.details=info;d.recordManualChanges(from:base)
        let url=try BookSource.fanqie.link("123")
        for (field,different) in [(BibliographicField.author,"山木"),(.translator,"雨声"),(.isbn,"9787200050349"),(.published,"2007-01")] {
            var values:[BibliographicField:String]=[.title:"春山",.author:"清水",.category:"诗歌"]
            values[field]=different
            let c=BookCandidate(id:url,values:values,fetched:Date())
            XCTAssertTrue(c.suggested(for:d).isEmpty)
            XCTAssertThrowsError(try store.supplement(d,candidate:c,fields:[.category]))
        }
        let matching=BookCandidate(id:url,values:[.title:"春山",.author:"清水",.category:"诗歌"],fetched:Date())
        XCTAssertThrowsError(try store.supplement(d,candidate:matching,fields:[.author]))
        XCTAssertEqual(matching.suggested(for:d),[.category])
        let next=try store.supplement(d,candidate:matching,fields:[.category])
        XCTAssertEqual(next.details?.translator,"青木")
        XCTAssertTrue(next.locked(.author))
    }
    func testExplicitPageToExportAndRepeat()throws{
        let url=try BookSource.fanqie.link("12345")
        let page=Data(#"<script>window.__INITIAL_STATE__={"page":{"bookId":"12345","bookName":"远山","author":"阿河","wordNumber":250,"abstract":"一段山路。"}};</script><span class="info-last-time">2026-01-01 09:25</span>"#.utf8)
        let result=try Bibliography.parse(page,url:url)
        XCTAssertNil(result.values[.published])
        XCTAssertEqual(result.values[.updated],"2026-01-01")
        XCTAssertThrowsError(try Bibliography.parse(page,url:BookSource.fanqie.link("000")))
        XCTAssertThrowsError(try Bibliography.parse(Data("验证页".utf8),url:url))
        let folder=try PreviewArchiveLease(prefix:"test-fanqie-"),store=ProjectStore(root:folder.directory)
        let file=folder.directory.appendingPathComponent("sample.txt")
        let input=Data("第一章 山中\n一阵风吹过。".utf8)
        try input.write(to:file)
        let d=try store.importFile(file)
        var next=try store.supplement(d,candidate:result,fields:Set(result.values.keys))
        next.useAuthorFilename=true
        let proof=try store.proof(Edition.paper.template(layout:.fanqie),book:next)
        XCTAssertTrue(try proof.publication.chapter(2).text.contains("2026-01-01"))
        let prepared=try store.prepareEPUB(proof.draft)
        XCTAssertEqual(prepared.url.lastPathComponent,"远山 — 阿河.epub")
        let output=try prepared.materializedBook()
        XCTAssertEqual(output.details?.synopsis,"一段山路。")
        XCTAssertEqual(output.details?.sourceURL,url.absoluteString)
        let saved=try store.savePrepared(prepared,for:proof.draft)
        let again=try store.supplement(store.read(saved.id),candidate:result,fields:Set(result.values.keys))
        XCTAssertTrue(again.matches(saved))
        XCTAssertEqual(again.origins?["author"]?.source,url.absoluteString)
        XCTAssertEqual(try Data(contentsOf:file),input)
    }
}

extension BibliographyTests {
    func testEditionLinksAndUnsupportedDetails()throws {
        for source in BookSource.allCases{
            let id=source == .weRead ? "abcd01234":source == .kindle ? "B012345678":"123456"
            let url=try source.link(id)
            XCTAssertEqual(try BookSource.resolve(url).0,source)
            XCTAssertThrowsError(try Bibliography.parse(Data("<title>验证页面</title>".utf8),url:url))
        }
        XCTAssertThrowsError(try BookSource.resolve(URL(string:"https://book.douban.com.example.com/subject/1234/")!))
        let a=try BookSource.douban.link("123456")
        let b=try BookSource.weRead.link("abcd01234")
        let body="""
        <script type="application/ld+json">{"@type":"Book","name":"山海","author":[{"name":"海青"}],"url":"\(a.absoluteString)","isbn":"9780140328721"}</script>
        <span class="pl">出版社:</span><a>松风</a><br>
        <span class="pl">出版时间:</span> 1999-5<br/>
        <span class="pl"> 译者</span>: <a>山月</a><br/>
        """
        let c=try Bibliography.parse(Data(body.utf8),url:a)
        XCTAssertEqual(c.values[.published],"1999-05")
        XCTAssertEqual(c.values[.translator],"山月")
        XCTAssertEqual(c.values[.publisher],"松风")
        XCTAssertThrowsError(try Bibliography.parse(Data(body.utf8),url:b))
        let second="""
        <script type="application/ld+json">{"@type":"Book","name":"山海","author":{"name":"海青"},"url":"\(b.absoluteString)"}</script>
        <span class="introDialog_content_pub_title">出版时间</span><span>2019年6月</span>
        """
        let other=try Bibliography.parse(Data(second.utf8),url:b)
        XCTAssertEqual(other.values[.published],"2019-06")
        XCTAssertNil(other.values[.isbn])
    }
}
