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

extension BibliographyTests {
    func testQidianCanonicalIdentityAndSeparateDates()throws {
        let source=BookSource.qidian
        let mobile="https://m.qidian.com/book/13579/"
        let url=try source.link("13579")
        XCTAssertEqual(try source.inputURL(mobile+"?share=1"),url)
        XCTAssertEqual(try source.detailURL("13579").absoluteString,mobile)
        XCTAssertFalse(BookSource.sameWork(mobile,"https://m.qidian.com/book/135780/"))
        XCTAssertThrowsError(try source.inputURL("https://m.qidian.com/book/a/13579/"))
        XCTAssertThrowsError(try source.inputURL("https://m.qidian.com.evil.example/book/13579/"))
        XCTAssertThrowsError(try source.inputURL("https://m.qidian.com/book/13579/chapter/"))
        let page="""
        <script type="application/ld+json">{"@graph":[{"@type":"Book","url":"\(mobile)","identifier":{"propertyID":"QIDIAN_BOOK_ID","value":"13579"},"name":"江上","author":{"name":"江南"},"genre":"历史","datePublished":"2019-02-03T16:20:01+08:00","dateModified":"2024-05-06T09:01:07+08:00","image":"https://bookcover.yuewen.com/qdbimg/99/13579/600","additionalProperty":[{"name":"连载状态","value":"完本"}]}]}</script>
        <script id="vite-plugin-ssr_pageContext" type="application/json">{"pageContext":{"pageProps":{"pageData":{"bookInfo":{"bookId":13579,"bookName":"江上","authorName":"江南","wordsCnt":2167},"authorInfo":{"wordsCnt":90107}}}}}</script>
        """
        let unrelated="""
        <script type="application/ld+json">{"@type":"WebSite"}</script>
        """
        let alternate=page.replacingOccurrences(of:#""image":"https://bookcover.yuewen.com/qdbimg/99/13579/600""#,with:#""image":{"url":"https://bookcover.yuewen.com/qdbimg/99/13579/600"}"#)
        let nested=try Bibliography.parse(Data((unrelated+alternate).utf8),url:url)
        XCTAssertEqual(nested.values[.cover],"https://bookcover.yuewen.com/qdbimg/99/13579/600")
        let c=try Bibliography.parse(Data(page.utf8),url:URL(string:mobile)!)
        XCTAssertEqual(c.id,url)
        XCTAssertEqual(c.values[.sourceURL],url.absoluteString)
        XCTAssertEqual(c.values[.sourceWords],"2167")
        XCTAssertEqual(c.values[.listedDate],"2019-02-03")
        XCTAssertEqual(c.values[.updated],"2024-05-06")
        XCTAssertNil(c.values[.published])
        XCTAssertEqual(c.values[.serialStatus],"完本")
        XCTAssertNotNil(c.values[.cover])
        for change in [("bookId\":13579","bookId\":12345"),("value\":\"13579","value\":\"13578"),("/book/13579","/book/13570")] {
            XCTAssertThrowsError(try Bibliography.parse(Data(page.replacingOccurrences(of:change.0,with:change.1).utf8),url:url))
        }
        let root=try PreviewArchiveLease(prefix:"qidian-")
        let store=ProjectStore(root:root.directory)
        let file=root.directory.appendingPathComponent("测试.txt")
        try Data(("来源链接："+mobile+"?share=1\n正文").utf8).write(to:file)
        let d=try store.importFile(file)
        XCTAssertTrue(c.conflicts(with:d).isEmpty)
        XCTAssertTrue(c.suggested(for:d).contains(.author))
        XCTAssertFalse(c.suggested(for:d).contains(.cover))
        let next=try store.supplement(d,candidate:c,fields:c.suggested(for:d))
        XCTAssertEqual(next.title,"江上")
        XCTAssertEqual(next.author,"江南")
        XCTAssertNil(next.details?.isbn)
        XCTAssertTrue(next.details?.published.isEmpty==true)
        let proof=try store.proof(Edition.paper.template(layout:.qidian),book:next)
        XCTAssertTrue(try proof.publication.chapter(2).text.contains("2019-02-03"))
    }

    func testQimaoVerificationAndCopiedSelection()throws {
        let source=BookSource.qimao
        let url=try source.link("12345")
        XCTAssertThrowsError(try Bibliography.parse(Data("<html><title>验证</title>captcha</html>".utf8),url:url)) {
            XCTAssertTrue(($0 as? ConfigurationIssue)?.reason.contains("浏览器")==true)
        }
        let pasted="春江\n9.1分\n完结 签约作品 历史 架空历史\n作者： 青山 主角： 阿水\n63.11万字 100次阅读\n更新至 末章 2024-03-04 07:08:09"
        let c=try Bibliography.qimaoSelection(pasted,for:url)
        XCTAssertTrue(c.isCopied)
        XCTAssertEqual(c.name,"春江")
        XCTAssertEqual(c.values[.author],"青山")
        XCTAssertEqual(c.values[.sourceWords],"63.11万字")
        XCTAssertEqual(c.values[.updated],"2024-03-04")
        XCTAssertNil(c.values[.published])
        XCTAssertEqual(c.values[.category],"架空历史")
        XCTAssertThrowsError(try Bibliography.qimaoSelection(pasted+"\nhttps://www.qimao.com/shuku/999/",for:url))
        XCTAssertThrowsError(try Bibliography.qimaoSelection(pasted,for:BookSource.qidian.link("12345")))
        XCTAssertThrowsError(try Bibliography.qimaoSelection("验证页\n作者：山水",for:url))
        XCTAssertThrowsError(try Bibliography.qimaoSelection(String(repeating:"书",count:22000),for:url))

        let html="""
        <head><link href="\(url.absoluteString)" rel="canonical"/></head>
        <body><h1>春江</h1><span>9.1分</span><div>完结 签约作品 历史 架空历史</div>
        <p>作者：<a>青山</a> 主角：阿水</p><div>63.11万字</div></body>
        """
        let online=try Bibliography.parse(Data(html.utf8),url:url)
        XCTAssertFalse(online.isCopied)
        XCTAssertEqual(online.name,c.name)
        XCTAssertEqual(online.values[.author],c.values[.author])
        XCTAssertThrowsError(try Bibliography.parse(Data(html.utf8),url:source.link("11111")))
        XCTAssertNil(try source.reference("12345").values[.title])

        let root=try PreviewArchiveLease(prefix:"qimao-")
        let file=root.directory.appendingPathComponent(UUID().uuidString+".txt")
        let bytes=Data(("来源链接："+url.absoluteString+"\n第一章 试排\n山顶亮起一盏灯。").utf8)
        try bytes.write(to:file)
        let store=ProjectStore(root:root.directory),d=try store.importFile(file)
        XCTAssertEqual(d.details?.sourceURL,url.absoluteString)
        XCTAssertTrue(c.suggested(for:d).isEmpty)
        let fields=c.missingFields(in:d)
        var next=try store.supplement(d,candidate:c,fields:fields)
        next.useAuthorFilename=true
        let proof=try store.proof(nil,book:next)
        XCTAssertEqual(proof.draft.outputStem,"春江 — 青山")
        let ready=try store.prepareEPUB(proof.draft)
        let saved=try store.savePrepared(ready,for:next)
        XCTAssertTrue(try store.read(saved.id).locked(.author))
        XCTAssertEqual(try BookEngine.load(ready.url).author,"青山")
        XCTAssertEqual(try Data(contentsOf:file),bytes)
    }

    func testQimaoPageRequiresCurrentWorkAndCoverBelongsToItsHeader()async throws {
        let url=try BookSource.qimao.link("12345")
        let other=try BookSource.qimao.link("54321")
        let image="https://cdn.qimao.com/bookimg/zww/upload/readerCover/90/555_360x480.jpg?time=123"
        let header="渡江\n9.1分\n完结 签约作品 历史 架空历史\n作者： 青山 主角： 阿水\n63.11万字"
        let fields=["location":url.absoluteString,"header":header,"title":"渡江免费阅读-青山","image":image]
        let client=BookLookup()
        let item=try await client.recognizeQimao(for:url,displayed:url,fields:fields)
        XCTAssertFalse(item.isCopied)
        XCTAssertEqual(item.values[.cover],image)
        XCTAssertEqual(item.values[.author],"青山")
        let cached=try await client.lookup(url)
        XCTAssertEqual(cached.fetched,item.fetched)
        XCTAssertThrowsError(try Bibliography.qimaoDocument(for:url,displayed:other,fields:fields))
        for (k,v) in [("location",other.absoluteString),("canonical",other.absoluteString),("ogURL",other.absoluteString),("title","别的书"),("header","请验证")] {
            var changed=fields
            changed[k]=v
            XCTAssertThrowsError(try Bibliography.qimaoDocument(for:url,displayed:url,fields:changed))
        }
        for bad in ["https://cdn.qimao.com/logo.png",image.replacingOccurrences(of:"cdn.",with:"other."),
                    image.replacingOccurrences(of:"/90/",with:"/%2e%2e/"),image.replacingOccurrences(of:"https:",with:"http:")] {
            var changed=fields
            changed["image"]=bad
            let result=try Bibliography.qimaoDocument(for:url,displayed:url,fields:changed)
            XCTAssertNil(result.values[.cover])
            XCTAssertEqual(result.name,"渡江")
        }
        let html="""
        <head><link rel="canonical" href="\(url.absoluteString)"></head>
        <body><img src="/logo.png"><img data-src="\(image)"><h1>渡江</h1>
        <span>9.1分</span><div>完结 签约作品 历史 架空历史</div><p>作者： 青山</p>
        <img src="\(image.replacingOccurrences(of:"555",with:"666"))"></body>
        """
        let direct=try Bibliography.parse(Data(html.utf8),url:url)
        XCTAssertEqual(direct.values[.title],item.name)
        XCTAssertEqual(direct.values[.cover],image)
        XCTAssertNil(try Bibliography.qimaoSelection(header,for:url).values[.cover])
    }

    func testDownloadedJPEGToleratesOnlyOneTrailingLineEnding()throws {
        // Minimal SOF framing fixture for the metadata and transport check.
        let framing=Data([0xff,0xd8,0xff,0xc0,0,11,8,0,24,0,18,1,1,0x11,0,0xff,0xd9])
        for suffix in ["","\n","\r\n"] {
            let incoming=framing+Data(suffix.utf8)
            XCTAssertEqual(try BookLookup.checkedCover(incoming),framing)
        }
        XCTAssertThrowsError(try BookLookup.checkedCover(framing.dropLast()+Data([0x0a])))
        XCTAssertThrowsError(try BookLookup.checkedCover(framing+Data("extra\n".utf8)))
        XCTAssertThrowsError(try BookLookup.checkedCover(framing+Data("\n\n".utf8)))
    }

    func testCoverHostIsBoundToSourceAndEdition()throws {
        let image=URL(string:"https://img3.doubanio.com/view/subject/l/public/s123.jpg")!
        XCTAssertTrue(BookSource.douban.permitsCover(image,id:"123"))
        XCTAssertFalse(BookSource.qidian.permitsCover(image,id:"123"))
        for raw in ["https://img3.doubanio.com.example.org/view/subject/l/public/s123.jpg","https://img3.doubanio.com/other/123.jpg","https://user@img3.doubanio.com/view/subject/l/public/s123.jpg","http://img3.doubanio.com/view/subject/l/public/s123.jpg"] {
            XCTAssertFalse(BookSource.douban.permitsCover(URL(string:raw)!,id:"123"))
        }
        XCTAssertFalse(BookSource.qidian.permitsCover(URL(string:"https://bookcover.yuewen.com/qdbimg/1/999/600")!,id:"123"))
        XCTAssertTrue(BookSource.weRead.permitsCover(URL(string:"https://cdn.weread.qq.com/weread/cover/abc.jpg")!,id:"a123456"))
    }
}

extension BibliographyTests {
    func testIndexRequiresUniqueCanonicalWorksAndPreservesProvenance() throws {
        let page=try BookSource.qimao.link("631")
        let row=["id":"631","url":page.absoluteString,"title":"树上的信","author":"北海","category":"文学",
                 "checked":"2026-12-24","cover":"https://cdn.qimao.com/bookimg/zww/upload/readerCover/1/42.jpg?time=150"]
        func index(_ entries:[[String:String]],version:Int=1)throws->QimaoIndex {
            try QimaoIndex(JSONSerialization.data(withJSONObject:["version":version,"items":entries]))
        }
        let list=try index([row])
        let book=try XCTUnwrap(list.candidate(for:page))
        XCTAssertEqual(book.indexChecked,"2026-12-24")
        XCTAssertNil(book.values[.updated])
        XCTAssertNil(book.values[.published])
        XCTAssertEqual(book.values[.cover],row["cover"])
        XCTAssertNil(list.candidate(for:try BookSource.qimao.link("632")))
        XCTAssertNil(list.candidate(for:try BookSource.qidian.link("631")))
        XCTAssertThrowsError(try index([row,row]))
        XCTAssertThrowsError(try index([row],version:2))
        for (key,value) in [("id","52"),("url","https://www.qimao.com/shuku/630/"),("checked","2025-02-29"),
                            ("author",""),("cover","https://example.org/bookimg/zww/upload/readerCover/1/42.jpg"),
                            ("cover",row["cover"]!+"&url=other")] {
            var bad=row
            bad[key]=value
            XCTAssertThrowsError(try index([bad]),key)
        }
        let old=Data(#"{"source":"local","manual":true,"fetched":123}"#.utf8)
        let origin=try JSONDecoder().decode(FieldOrigin.self,from:old)
        XCTAssertTrue(origin.manual)
        XCTAssertNil(origin.indexChecked)
        XCTAssertNil(origin.archiveDate)
    }

    func testEditionGraphCoverAndAmbiguity() throws {
        let link=try BookSource.douban.link("12687")
        let cover="https://img9.doubanio.com/view/subject/l/public/s135.jpg"
        let record = """
        <script type = 'application/ld+json'>[{"@graph":[{"@type":"Book","url":"\(link)",
        "name":"青岸","author":{"name":"青羽"},"image":{"url":"\(cover)"}}]}]</script>
        """
        let html = """
        <meta content="小镇的风 &amp; 雨" property='og:description'>
        <meta property="og:image" content="https://example.org/bad.jpg">
        <script type="application/ld+json">{"@type":"WebSite"}</script>
        """ + record
        let item=try Bibliography.parse(Data(html.utf8),url:link)
        XCTAssertEqual(item.values[.cover],cover)
        XCTAssertEqual(item.values[.synopsis],"小镇的风 & 雨")
        XCTAssertThrowsError(try Bibliography.parse(Data((html+record.replacingOccurrences(of:"12687",with:"12345")).utf8),url:link))
        XCTAssertThrowsError(try Bibliography.parse(Data((html+record.replacingOccurrences(of:"青羽",with:"白鹤")).utf8),url:link))
    }
}
