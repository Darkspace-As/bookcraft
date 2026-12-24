import Foundation
import XCTest
@testable import BookCore

final class BookDesignTests:XCTestCase {
    private let png=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX2cAAAAASUVORK5CYII=")!
    func testAdvancedPagesAndStyle() throws {
        let book=try BookEngine.parse(Data("正文 & 内容".utf8),format:.txt,title:"山 & 海")
        var d=BookDesign(), p=FrontPage(), t=Typography(), i=InfoPage()
        p.theme = .modern; p.subtitle="<收藏>"; p.imprint="自用"; d.frontPages=[p,FrontPage()]; i.synopsis="简介 & 内容"; i.showChapterCount=true; d.infoPage=i; d.coverImage=png
        t.font = .sansSerif; t.sizeEm=1.3; t.weight=600; t.lineHeight=1.9; t.indent=3; t.headingAlignment = .left; t.foreground="#224466"; d.typography=t
        let result=try BookEngine.export(book,as:.epub,design:d), parsed=try BookEngine.parse(result,format:.epub), files=parsed.resources
        XCTAssertEqual(parsed.chapters.count,5); XCTAssertEqual(parsed.chapters.last?.text,"正文 & 内容\n")
        let front=try XCTUnwrap(files.first{$0.key.hasSuffix("/front-1.xhtml")}?.value); XCTAssertTrue(String(decoding:front,as:UTF8.self).contains("&lt;收藏&gt;"))
        let css=try XCTUnwrap(files.first{$0.key.contains("bcdesign-") && $0.key.hasSuffix("style.css")}?.value); XCTAssertTrue(String(decoding:css,as:UTF8.self).contains("font-size:1.3em"))
        XCTAssertEqual(files.first{$0.key.hasSuffix("/cover.png")}?.value,png); XCTAssertTrue(String(decoding:files["EPUB/book.opf"]!,as:UTF8.self).contains("properties=\"cover-image\""))
        XCTAssertEqual(parsed.navigation.map(\.title),["山 & 海"])
        var replacement=BookDesign();replacement.coverImage=png
        let updated=try BookEngine.parse(BookEngine.export(parsed,as:.epub,design:replacement),format:.epub)
        XCTAssertEqual(updated.chapters.count,parsed.chapters.count);XCTAssertEqual(updated.resourcePaths.filter{$0.hasSuffix("/cover.png")}.count,1)
        XCTAssertEqual(updated.navigation,parsed.navigation)
    }
    func testPreservesReviewAndFootnoteMarkup() throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt)
        var files=try ZIP.read(BookEngine.export(book,as:.epub)); let body="<body xmlns:epub=\"http://www.idpf.org/2007/ops\"><p id=\"p1\">正文<a id=\"r1\" epub:type=\"noteref\" href=\"#n1\">1</a><img src=\"pixel.png\" alt=\"图\"/></p><aside id=\"n1\" epub:type=\"footnote\"><p>段评<a href=\"#r1\">返回</a></p></aside></body>"
        let html="<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><!-- </head> --><title>书评</title></head>\(body)</html>"
        files["EPUB/c1.xhtml"]=Data(html.utf8); files["EPUB/pixel.png"]=png
        let opf=String(decoding:files["EPUB/book.opf"]!,as:UTF8.self).replacingOccurrences(of:"</manifest>",with:"<item id=\"pixel\" href=\"pixel.png\" media-type=\"image/png\"/></manifest>"); files["EPUB/book.opf"]=Data(opf.utf8)
        let source=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        let imported=try BookEngine.parse(source,format:.epub); var d=BookDesign(), t=Typography(); t.notes = .subtle; d.typography=t; d.frontPages=[FrontPage()]
        let output=try BookEngine.export(imported,as:.epub,design:d), result=try ZIP.read(output)
        let updated=String(decoding:result["EPUB/c1.xhtml"]!,as:UTF8.self); XCTAssertTrue(updated.contains(body)); XCTAssertTrue(updated.contains("<!-- </head> -->")); XCTAssertTrue(updated.contains("bcdesign-")); XCTAssertEqual(result["EPUB/pixel.png"],png); XCTAssertEqual(result["EPUB/nav.xhtml"],files["EPUB/nav.xhtml"]); XCTAssertEqual(imported.source,source)
        XCTAssertEqual(try BookEngine.export(imported,as:.epub),source)
    }
    func testAssetAndCSSValidation() throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt); var d=BookDesign(), t=Typography()
        t.foreground="red;}@import url(x)"; d.typography=t; XCTAssertThrowsError(try DesignEngine.export(book,design:d))
        d.typography=nil; d.fontData=Data([0,1,0,0]+Array(repeating:0,count:8)); XCTAssertThrowsError(try DesignEngine.export(book,design:d)); d.fontEmbeddingAuthorized=false
        // Original one-glyph font. The old false preference cannot block valid bytes.
        d.fontData = fixtureFont
        let result=try ZIP.read(DesignEngine.export(book,design:d)); XCTAssertEqual(result.first{$0.key.hasSuffix("font.ttf")}?.value,d.fontData)
        d.fontData=Data("bad font".utf8); XCTAssertThrowsError(try DesignEngine.export(book,design:d)); d.fontData=nil; d.coverImage=Data("bad image".utf8); XCTAssertThrowsError(try DesignEngine.export(book,design:d))
        XCTAssertThrowsError(try BookEngine.export(book,as:.txt,design:BookDesign()))
    }
    func testXMLPatchAndRelativePaths() throws {
        let text="<html><head><!-- </head> --><title><![CDATA[</head>]]></title><meta content=\"a &gt; b\"/></head><body/></html>"
        let patch=try XMLPatch(Data(text.utf8)), end=try patch.unique("head",parent:["html"],closing:true)
        let result=try patch.applying([(NSRange(location:end.range.location,length:0),"<link/>")]); XCTAssertEqual(String(decoding:result,as:UTF8.self),text.replacingOccurrences(of:"/></head>",with:"/><link/></head>"))
        XCTAssertEqual(try DesignEngine.relative("OPS/design/style.css",from:"OPS/text/deep/chapter.xhtml"),"../../design/style.css")
        XCTAssertEqual(try DesignEngine.relative("OPS/字体/a.css",from:"OPS/chapter.xhtml"),"%E5%AD%97%E4%BD%93/a.css")
    }
    func testRejectSignedAndFixedLayout() throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt), base=try ZIP.read(BookEngine.export(book,as:.epub))
        for signed in [true,false] {
            var files=base
            if signed { files["META-INF/signatures.xml"]=Data("<signatures/>".utf8) }
            else { files["EPUB/book.opf"]=Data(String(decoding:files["EPUB/book.opf"]!,as:UTF8.self).replacingOccurrences(of:"</metadata>",with:"<meta property=\"rendition:layout\">pre-paginated</meta></metadata>").utf8) }
            let source=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
            XCTAssertThrowsError(try DesignEngine.export(BookEngine.parse(source,format:.epub),design:BookDesign()))
        }
    }
    func testCustomFrontAppearanceAndSeal() throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"山海")
        var page=FrontPage(),design=BookDesign();page.foreground="#223344";page.background="#F6EFE1";page.sealText="典藏 & <印>";page.sealColor="#A44236";page.componentSpacing=1.25;page.components=[.seal,.title,.imprint];design.frontPages=[page]
        let output=try BookEngine.parse(BookEngine.export(book,as:.epub,design:design),format:.epub)
        let html=String(decoding:try XCTUnwrap(output.resources.first{$0.key.hasSuffix("/front-1.xhtml")}?.value),as:UTF8.self)
        XCTAssertTrue(html.contains("color:#223344;background-color:#F6EFE1"));XCTAssertTrue(html.contains("margin-bottom:1.25em"));XCTAssertTrue(html.contains("典藏 &amp; &lt;印&gt;"));XCTAssertLessThan(try XCTUnwrap(html.range(of:"典藏")?.lowerBound),try XCTUnwrap(html.range(of:"<h1")?.lowerBound))
        let decoded=try JSONDecoder().decode(BookDesign.self,from:JSONEncoder().encode(design));XCTAssertEqual(decoded.frontPages?.first?.sealText,page.sealText)
        for invalid in ["red;display:none","#123","#GGGGGG"] {var bad=design;bad.frontPages?[0].background=invalid;XCTAssertThrowsError(try DesignEngine.export(book,design:bad))}
        design.frontPages?[0].componentSpacing=5;XCTAssertThrowsError(try DesignEngine.export(book,design:design))
    }

    func testLibraryCoverEPUB3EPUB2AndGuide()throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"测试")
        var design=BookDesign();design.coverImage=png
        let bytes=try BookEngine.export(book,as:.epub,design:design),files=try ZIP.read(bytes)
        XCTAssertEqual(try ProjectStore.declaredCover(in:files),png)
        var legacy=files
        let opf=String(decoding:try XCTUnwrap(files["EPUB/book.opf"]),as:UTF8.self)
        let pkg=try XMLReader.parse(Data(opf.utf8))
        let item=try XCTUnwrap(pkg.all("item").first{($0.attrs["properties"] ?? "").contains("cover-image")})
        let id=try XCTUnwrap(item.attrs["id"]),href=try XCTUnwrap(item.attrs["href"])
        let bare=opf.replacingOccurrences(of:" properties=\"cover-image\"",with:"")
        legacy["EPUB/book.opf"]=Data(bare.replacingOccurrences(of:"</metadata>",with:"<meta name=\"cover\" content=\"\(id)\"/></metadata>").utf8)
        XCTAssertEqual(try ProjectStore.declaredCover(in:legacy),png)
        legacy["EPUB/book.opf"]=Data(bare.replacingOccurrences(of:"</package>",with:"<guide><reference type=\"cover\" href=\"\(href)\"/></guide></package>").utf8)
        XCTAssertEqual(try ProjectStore.declaredCover(in:legacy),png)
        legacy["EPUB/book.opf"]=Data(bare.utf8)
        XCTAssertNil(try ProjectStore.declaredCover(in:legacy))
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let url=root.appendingPathComponent("book.epub");try bytes.write(to:url)
        let store=ProjectStore(root:root.appendingPathComponent("projects")),draft=try store.importFile(url)
        XCTAssertEqual(try store.coverData(draft),png)
        XCTAssertEqual(try Data(contentsOf:url),bytes)
        let plain=root.appendingPathComponent("book.txt");try Data("正文".utf8).write(to:plain)
        var txt=try store.importFile(plain);XCTAssertNil(try store.coverData(txt));txt.design=design
        XCTAssertEqual(try store.coverData(txt),png)
    }

    func testExtendedLayoutAndCustomPages()throws {
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt)
        var t=Typography();t.font = .monospace;t.headingColor="#112233";t.headingWeight=700;t.headingBefore=2;t.marginLeft=3;t.paragraphBefore=0.5;t.widows=3;t.pageSpread="none"
        var d=BookDesign(),p=CustomBookPage();p.title="自定义";p.text="A & B";d.typography=t;d.reviewPage="原创书评";d.customPages=[p]
        let result=try BookEngine.parse(BookEngine.export(book,as:.epub,design:d),format:.epub)
        XCTAssertTrue(result.chapters.contains{$0.text.contains("原创书评")});XCTAssertTrue(result.chapters.contains{$0.text.contains("A & B")})
        let css=try t.css(embedded:nil);XCTAssertTrue(css.contains("font-family:monospace"));XCTAssertTrue(css.contains("color:#112233"));XCTAssertTrue(css.contains("widows:3"))
        t.headingColor="red;";XCTAssertThrowsError(try t.css(embedded:nil))
    }
    func testAppendChapterPlainTextAndPreservation()throws {
        let txt=try BookEngine.parse(Data("原书".utf8),format:.txt)
        var history=EditorHistory();history.operations=[.appendChapter(title:"新章",text:"新内容 & 文本")];history.cursor=1
        XCTAssertEqual(try ProfessionalEditor.apply(txt,history:history).chapters.count,2)
        let epub=try BookEngine.parse(BookEngine.export(txt,as:.epub),format:.epub)
        let result=try ProfessionalEditor.apply(epub,history:history)
        XCTAssertEqual(result.chapters.count,2);XCTAssertEqual(result.chapters.first,epub.chapters.first)
        XCTAssertEqual(result.resources[epub.documentPaths[0]],epub.resources[epub.documentPaths[0]])
        XCTAssertEqual(result.navigation.last?.title,"新章")
        history.operations.append(.rename(chapter:1,title:"改名"));history.cursor=2
        let renamed=try ProfessionalEditor.apply(epub,history:history);XCTAssertEqual(renamed.chapters.last?.title,"改名");XCTAssertEqual(renamed.navigation.last?.title,"改名")
        history.operations.append(.move(chapter:1,to:0));history.cursor=3
        let moved=try ProfessionalEditor.apply(epub,history:history);XCTAssertEqual(moved.chapters.first?.title,"改名")
        history.cursor=0;XCTAssertEqual(try ProfessionalEditor.apply(epub,history:history).source,epub.source)
    }

    func testComponentPageImagesDynamicFieldsAndPreservation()throws{
        let b=try BookEngine.parse(Data("正文 & 内容".utf8),format:.txt,title:"甲 & 书")
        var d=BookDesign(),p=FrontPage.illustratedPreset(),details=BookDetails()
        details.category="奇幻";details.sourceName="原创来源";details.serialStatus="完结";d.frontDetails=details;d.coverImage=png
        var custom=FrontBlock.make(.image);custom.image=png;p.blocks?.append(custom)
        var hidden=FrontBlock(.text,value:FrontValue(.custom,text:"隐藏内容"));hidden.enabled=false;p.blocks?.append(hidden)
        d.frontPages=[p]
        let round=try JSONDecoder().decode(BookDesign.self,from:JSONEncoder().encode(d))
        let out=try BookEngine.parse(BookEngine.export(b,as:.epub,design:round),format:.epub)
        let path=try XCTUnwrap(out.documentPaths.first),html=String(decoding:try XCTUnwrap(out.resources[path]),as:UTF8.self)
        XCTAssertTrue(html.contains("甲 &amp; 书"));XCTAssertTrue(html.contains("奇幻"));XCTAssertTrue(html.contains("<table"));XCTAssertFalse(html.contains("隐藏内容"))
        XCTAssertEqual(out.resourcePaths.filter{$0.contains("/front-image-")}.count,1)
        // TXT serialization emits one block terminator per input line; compare with the baseline EPUB, not raw TXT.
        let baseline=try BookEngine.parse(BookEngine.export(b,as:.epub),format:.epub)
        XCTAssertEqual(baseline.chapters.last?.text,"正文 & 内容\n")
        XCTAssertEqual(out.chapters.last,baseline.chapters.last)
        for path in baseline.documentPaths{XCTAssertEqual(out.resources[path],baseline.resources[path])}
        let preview=try PreviewRenderer.html(book:out,page:0,design:round)
        XCTAssertTrue(preview.contains("data:image/png;base64,"));XCTAssertTrue(preview.contains("table-layout:fixed"))
        let second=try BookEngine.parse(Data("第二本正文".utf8),format:.txt,title:"乙书")
        let secondOut=try BookEngine.parse(BookEngine.export(second,as:.epub,design:round),format:.epub)
        XCTAssertTrue(secondOut.chapters.first?.text.contains("乙书")==true);XCTAssertFalse(secondOut.chapters.first?.text.contains("甲 & 书")==true)
        p.blocks?[0].color="red;";d.frontPages=[p];XCTAssertThrowsError(try BookEngine.export(b,as:.epub,design:d))
    }
    func testClassicPageCompatibilityAndComponentOrder()throws{
        var page=try JSONDecoder().decode(FrontPage.self,from:Data("{\"subtitle\":\"旧副标题\"}".utf8))
        XCTAssertNil(page.blocks);page.enableBlocks();XCTAssertTrue(page.blocks?.contains(where:{$0.value.text=="旧副标题"})==true)
        var a=FrontBlock(.text,value:FrontValue(.custom,text:"第一")),b=FrontBlock(.text,value:FrontValue(.custom,text:"第二"));a.enabled=true;b.enabled=true
        page.blocks=[b,a]
        let html=try FrontPageRenderer.preview(page,context:FrontPageContext(title:"测试",author:""))
        XCTAssertLessThan(try XCTUnwrap(html.range(of:"第二")?.lowerBound),try XCTUnwrap(html.range(of:"第一")?.lowerBound))
        page.blocks=[a,a];XCTAssertThrowsError(try FrontPageRenderer.preview(page,context:FrontPageContext(title:"测试",author:"")))
    }

    func testPageOnlyDesignPreservesOriginalStylesAndExplicitOverlay()throws{
        let txt=try BookEngine.parse(Data("正文\n\n下一段\n".utf8),format:.txt,title:"书")
        let original=try BookEngine.parse(BookEngine.export(txt,as:.epub),format:.epub)
        var d=BookDesign();d.frontPages=[.illustratedPreset(),FrontPage()]
        let result=try BookEngine.parse(BookEngine.export(original,as:.epub,design:d),format:.epub)
        for path in original.resourcePaths where path != "EPUB/book.opf"{XCTAssertEqual(result.resources[path],original.resources[path],path)}
        XCTAssertEqual(Array(result.chapters.dropFirst(2)),original.chapters)
        XCTAssertEqual(result.navigation,original.navigation)
        let component=String(decoding:try XCTUnwrap(result.resources[result.documentPaths[0]]),as:UTF8.self)
        XCTAssertFalse(component.contains("rel=\"stylesheet\""))
        var t=Typography();t.indent=3;d.typography=t
        let changed=try BookEngine.parse(BookEngine.export(original,as:.epub,design:d),format:.epub)
        let path=try XCTUnwrap(changed.resourcePaths.first{$0.contains("bcdesign-") && $0.hasSuffix("/style.css")})
        XCTAssertEqual(String(decoding:try XCTUnwrap(changed.resources[path]),as:UTF8.self),"p{text-indent:3.0em;}")
        XCTAssertEqual(changed.resources["EPUB/style.css"],original.resources["EPUB/style.css"])
        XCTAssertEqual(Array(changed.chapters.dropFirst(2)),original.chapters)
    }
    func testTextConversionBlockTerminators()throws{
        for input in ["甲","甲\n","甲\n\n乙","甲 & 乙\n\n"]{
            let txt=try BookEngine.parse(Data(input.utf8),format:.txt,title:"测试")
            let baseline=try BookEngine.parse(BookEngine.export(txt,as:.epub),format:.epub)
            XCTAssertEqual(baseline.chapters[0].text,txt.chapters[0].text+"\n")
            var d=BookDesign();d.frontPages=[.illustratedPreset()]
            let final=try BookEngine.parse(BookEngine.export(baseline,as:.epub,design:d),format:.epub)
            XCTAssertEqual(final.chapters.last,baseline.chapters.last)
        }
    }

    func testTwoEditableTitlePagePresets()throws{
        var details=BookDetails();details.category="轻小说";details.listedDate="2026.01.07";details.serialStatus="连载"
        let context=FrontPageContext(title:"测试 & 书",author:"作者甲",details:details,wordCount:320000,cover:png)
        for (page,brand) in [(FrontPage.qidianPreset(),"起点读书"),(.qimaoPreset(),"七猫小说")]{
            let html=try FrontPageRenderer.preview(page,context:context)
            XCTAssertTrue(html.contains(brand))
            XCTAssertTrue(html.contains("测试 &amp; 书"))
            XCTAssertTrue(html.contains("作者甲"))
            XCTAssertTrue(html.contains("轻小说"))
            XCTAssertTrue(html.contains("2026.01.07"))
            XCTAssertTrue(html.contains("32.0"))
            XCTAssertTrue(html.contains("data:image/png;base64,"))
            let decoded=try JSONDecoder().decode(FrontPage.self,from:JSONEncoder().encode(page))
            XCTAssertEqual(decoded.blocks?.map(\.id),page.blocks?.map(\.id))
        }
    }
    func testComponentCodeAndStyleValidation()throws{
        let original=FrontBlock(.text,value:FrontValue(.title))
        var block=original;block.id=UUID();block.color="#123456";block.padding=1;block.placement = .left
        block.lineHeight=2;block.letterSpacing=0.2;block.fontFamily="PingFang SC"
        let code=try FrontPageRenderer.componentCode(block)
        let restored=try FrontPageRenderer.component(from:code,replacing:original)
        XCTAssertEqual(restored.id,original.id);XCTAssertEqual(restored.color,"#123456")
        XCTAssertEqual(restored.lineHeight,2)
        block.fontFamily="x;display:none";XCTAssertThrowsError(try FrontPageRenderer.component(from:FrontPageRenderer.componentCode(block),replacing:original))
        block.fontFamily=nil;block.ruleThickness=100;XCTAssertThrowsError(try FrontPageRenderer.component(from:FrontPageRenderer.componentCode(block),replacing:original))
    }
    func testBackgroundCoverAndCustomRuleExport()throws{
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"自定义")
        var p=FrontPage.qidianPreset(),d=BookDesign()
        p.backgroundImage=png;p.backgroundFit = .contain;p.paddingTop=3;p.paddingLeft=7
        var cover=FrontBlock.make(.cover);cover.image=png
        var line=FrontBlock.make(.divider);line.rule = .double;line.ruleThickness=4
        p.blocks=[cover,line];d.frontPages=[p]
        let preview=try FrontPageRenderer.preview(p,context:FrontPageContext(title:"自定义",author:""))
        XCTAssertTrue(preview.contains("background-image:url('data:image/png;base64,"))
        XCTAssertTrue(preview.contains("4.0px double"))
        let parsed=try BookEngine.parse(BookEngine.export(book,as:.epub,design:d),format:.epub)
        let html=String(decoding:try XCTUnwrap(parsed.resources.first{$0.key.hasSuffix("/front-1.xhtml")}?.value),as:UTF8.self)
        XCTAssertTrue(html.contains("background-image:url('front-image-"))
        XCTAssertEqual(parsed.resourcePaths.filter{$0.contains("/front-image-")}.count,1)
        p.backgroundImage=Data([0,1,2]);XCTAssertThrowsError(try FrontPageRenderer.preview(p,context:FrontPageContext(title:"书",author:"")))
    }
    func testSelectableInfoFieldsAndCustomText()throws{
        let book=try BookEngine.parse(Data("正文".utf8),format:.txt,title:"甲书")
        var page=InfoPage.editable(),design=BookDesign(),details=BookDetails()
        details.bookID="B-123";details.ratingCount="50";details.approvalRate="98%";details.category="轻小说"
        var custom=InfoItem(.custom);custom.label="自定义";custom.overrideText="A & B"
        page.items=[InfoItem(.title),InfoItem(.bookID),InfoItem(.ratingCount),InfoItem(.approvalRate),custom]
        design.frontDetails=details;design.infoPage=page
        let parsed=try BookEngine.parse(BookEngine.export(book,as:.epub,design:design),format:.epub)
        let html=String(decoding:try XCTUnwrap(parsed.resources.first{$0.key.hasSuffix("/info.xhtml")}?.value),as:UTF8.self)
        XCTAssertTrue(html.contains("书名：甲书"));XCTAssertTrue(html.contains("书籍 ID：B-123"))
        XCTAssertTrue(html.contains("评价人数：50"));XCTAssertTrue(html.contains("好评率：98%"))
        XCTAssertTrue(html.contains("自定义：A &amp; B"));XCTAssertFalse(html.contains("类型："))
        XCTAssertEqual(try JSONDecoder().decode(InfoPage.self,from:JSONEncoder().encode(page)).items?.count,5)
    }
    func testCompleteTemplateCompositionRetainsOtherCategories()throws{
        var base=TemplateRecipe(),part=TemplateRecipe(),design=BookDesign(),incoming=BookDesign()
        design.infoPage = .editable();base.design=design;base.output = .epub
        incoming.frontPages=[.qidianPreset()];part.design=incoming
        let merged=TemplateEngine.merge(base,part,kind:.frontPages)
        XCTAssertEqual(merged.design?.frontPages?.count,1)
        XCTAssertNotNil(merged.design?.infoPage?.items)
        XCTAssertEqual(merged.output,.epub)
        var frozen=merged;let id=UUID();frozen.componentNames=["frontPages":"起点"];frozen.componentIDs=["frontPages":id]
        let decoded=try JSONDecoder().decode(TemplateRecipe.self,from:JSONEncoder().encode(frozen))
        XCTAssertEqual(decoded.componentIDs?["frontPages"],id)
    }
    func testBatchCoverMatchingKeyAndLegacyOptions()throws{
        XCTAssertEqual(AutomationQueue.coverKey("  Book  "),"book")
        let old=try JSONDecoder().decode(AutomationOptions.self,from:Data("{\"confirmChanges\":false,\"allowLossy\":false,\"confirmFont\":false}".utf8))
        XCTAssertNil(old.preserveBookCover);XCTAssertNil(old.matchedCovers)
        var options=AutomationOptions();options.preserveBookCover=true;options.matchedCovers=["book":png]
        let decoded=try JSONDecoder().decode(AutomationOptions.self,from:JSONEncoder().encode(options))
        XCTAssertEqual(decoded.matchedCovers?["book"],png)
    }
    func testEPUBCompleteTemplateSkipsTXTOnlyCleanup()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("test.epub")
        let book=try BookEngine.parse(Data("第一章\n正文".utf8),format:.txt,title:"测试")
        try BookEngine.export(book,as:.epub).write(to:source)
        let store=ProjectStore(root:root.appendingPathComponent("projects")),draft=try store.importFile(source)
        var recipe=TemplateRecipe(),design=BookDesign()
        recipe.plan=TextPlan();design.frontPages=[.qimaoPreset()];recipe.design=design
        let template=try TemplateStore(root:root.appendingPathComponent("templates")).save(name:"混合模板",kind:.complete,recipe:recipe)
        let applied=try TemplateEngine.prepare(template,for:draft,store:store)
        XCTAssertNil(applied.draft.plan);XCTAssertEqual(applied.warnings.count,1)
        let result=try BookEngine.load(store.export(applied.draft,format:.epub))
        XCTAssertEqual(result.chapters.last?.text,try store.book(draft).chapters.last?.text)
        XCTAssertNotNil(result.resourcePaths.first{$0.hasSuffix("/front-1.xhtml")})
    }
    func testLocalMetadataRecognitionAndAutomaticFrontBinding()throws{
        let book=try BookEngine.parse(Data("书名：山海之间\n作者：测试作者\n类型：奇幻\n标签：冒险、幻想\n简介：远方的故事\n评分：9.2\n第一章\n正文".utf8),format:.txt,title:"文件")
        XCTAssertEqual(book.title,"山海之间");XCTAssertEqual(book.author,"测试作者")
        XCTAssertEqual(book.details?.category,"奇幻");XCTAssertEqual(book.details?.sourceRating,"9.2")
        XCTAssertEqual(book.details?.synopsis,"远方的故事")
        var details=BookDetails();details.synopsis="手动简介";details.fillMissing(from:try XCTUnwrap(book.details))
        XCTAssertEqual(details.synopsis,"手动简介");XCTAssertEqual(details.tags,"冒险、幻想")
        var page=FrontPage(),design=BookDesign()
        page.blocks=[FrontBlock(.text,value:FrontValue(.title)),FrontBlock(.text,value:FrontValue(.author)),FrontBlock(.text,value:FrontValue(.synopsis)),FrontBlock(.text,value:FrontValue(.rating))]
        design.frontPages=[page];design.frontDetails=details
        let result=try BookEngine.parse(BookEngine.export(book,as:.epub,design:design),format:.epub)
        let html=String(decoding:try XCTUnwrap(result.resources.first{$0.key.hasSuffix("/front-1.xhtml")}?.value),as:UTF8.self)
        XCTAssertTrue(html.contains("手动简介"));XCTAssertTrue(html.contains("9.2"));XCTAssertTrue(html.contains("测试作者"))
        let plain=try BookEngine.parse(Data("第一章\n作者：某人\n正文".utf8),format:.txt,title:"普通书")
        XCTAssertEqual(plain.author,"")
    }
    func testEPUBMetadataAndCoverImport()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        let book=try BookEngine.parse(Data("书名：样书\n作者：作者甲\n第一章\n正文".utf8),format:.txt)
        var design=BookDesign();design.coverImage=png
        var files=try ZIP.read(BookEngine.export(book,as:.epub,design:design))
        let path="EPUB/book.opf"
        let opf=String(decoding:try XCTUnwrap(files[path]),as:UTF8.self)
        files[path]=Data(opf.replacingOccurrences(of:"</metadata>",with:"<dc:subject>幻想</dc:subject><dc:subject>冒险</dc:subject><dc:description>文件自带简介</dc:description><dc:publisher>样书出版社</dc:publisher></metadata>").utf8)
        let source=root.appendingPathComponent("不同文件名.epub")
        let bytes=try ZIP.write([("mimetype",BookEngine.mime)]+files.keys.filter{$0 != "mimetype"}.sorted().map{($0,files[$0]!)})
        try bytes.write(to:source)
        let store=ProjectStore(root:root.appendingPathComponent("projects"))
        var draft=try store.importFile(source)
        XCTAssertEqual(draft.title,"样书");XCTAssertEqual(draft.author,"作者甲")
        XCTAssertEqual(draft.details?.tags,"幻想、冒险");XCTAssertEqual(draft.details?.synopsis,"文件自带简介")
        XCTAssertEqual(try store.coverData(draft),png)
        draft.details?.synopsis="用户修改"
        let context=try store.frontPageContext(draft)
        XCTAssertEqual(context.displayValue(.synopsis),"用户修改")
        XCTAssertEqual(context.cover,png)
        XCTAssertEqual(try Data(contentsOf:source),bytes)
    }
}

// Original U+4E00 horizontal stroke built with FontBuilder, with embedding enabled.
let fixtureFont = Data(base64Encoded:"AAEAAAAKAIAAAwAgT1MvMo7ymSwAAAEoAAAAYGNtYXAADE5TAAABkAAAADRnbHlm+JvjhwAAAcwAAAAaaGVhZDGkJFoAAACsAAAANmhoZWEHbgPCAAAA5AAAACRobXR4BCQAPAAAAYgAAAAGbG9jYQANAAAAAAHEAAAABm1heHAABAAGAAABCAAAACBuYW1lczNMYwAAAegAAAFBcG9zdAAYAAAAAAMsAAAAJgABAAAAAQAANT4bhl8PPPUAAwPoAAAAAOdS7/sAAAAA51Lv+wA8AZADrAH0AAAAAwACAAAAAAAAAAEAAAOE/5wAAAPoADwAPAOsAAEAAAAAAAAAAAAAAAAAAAABAAEAAAACAAQAAQAAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAwPoAZAABQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAAAAAAAAAAAAPz8/PwAATgBOAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAgAAAD6AA8ADwAAAAAAAIAAAADAAAAFAADAAEAAAAUAAQAIAAAAAQABAABAABOAP//AABOAP//sgEAAQAAAAAAAAAAAA0AAAABADwBkAOsAfQAAwAAEzUhFTwDcAGQZGQAAAAAAAAIAGYAAQAAAAAAAQARAAAAAQAAAAAAAgAHABEAAQAAAAAABAAZABgAAQAAAAAABgAYADEAAwABBAkAAQAiAEkAAwABBAkAAgAOAGsAAwABBAkABAAyAHkAAwABBAkABgAwAKtCb29rQ3JhZnQgRml4dHVyZVJlZ3VsYXJCb29rQ3JhZnQgRml4dHVyZSBSZWd1bGFyQm9va0NyYWZ0Rml4dHVyZS1SZWd1bGFyAEIAbwBvAGsAQwByAGEAZgB0ACAARgBpAHgAdAB1AHIAZQBSAGUAZwB1AGwAYQByAEIAbwBvAGsAQwByAGEAZgB0ACAARgBpAHgAdAB1AHIAZQAgAFIAZQBnAHUAbABhAHIAQgBvAG8AawBDAHIAYQBmAHQARgBpAHgAdAB1AHIAZQAtAFIAZQBnAHUAbABhAHIAAAAAAgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAACAAAAFAAA")!
