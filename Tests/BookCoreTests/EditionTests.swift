import XCTest
@testable import BookCore

final class EditionTests:XCTestCase {
    func testFullProofAndPreservation()throws {
        let lease=try PreviewArchiveLease(prefix:"test-editions-")
        let store=ProjectStore(root:lease.directory)
        let data=try BookShowcase.sample()
        let url=lease.directory.appendingPathComponent("source.epub")
        try data.write(to:url)
        let original=try store.importFile(url)
        for (edition,layout) in zip(Edition.allCases,SourceLayout.allCases) {
            let template=edition.template(layout:layout)
            let proof=try store.proof(template,book:original)
            let p=proof.publication
            XCTAssertEqual(p.documentCount,7)
            XCTAssertEqual(Array(p.documentPaths.suffix(3)),["EPUB/c1.xhtml","EPUB/c2.xhtml","EPUB/c3.xhtml"])
            XCTAssertEqual(try p.resourceData(at:"EPUB/hills.png"),BookShowcase.landscape)
            XCTAssertNil(proof.draft.details?.sourceName)
            for i in 0..<p.documentCount {
                let html=try p.previewHTML(page:i,design:proof.draft.effectiveDesign)
                if i==1 { XCTAssertFalse(html.contains("译者")) }
                if i==2 {
                    XCTAssertFalse(html.contains(layout.title))
                    XCTAssertTrue(html.contains(layout.headingStyle))
                }
                if i==3 { XCTAssertTrue(html.contains("bookcraft-preview")) }
                if i==5 { XCTAssertTrue(html.contains("data:image/png"));XCTAssertTrue(html.contains("doc-noteref"));XCTAssertTrue(html.contains("figcaption")) }
                if i==6 { XCTAssertTrue(html.contains("doc-backlink")) }
            }
            XCTAssertTrue(try BookShowcase.quick(edition.typography).contains("blockquote"))
            XCTAssertTrue(try BookShowcase.thumbnail(edition).contains(BookShowcase.title))
            let repeated=try store.proof(template,book:proof.draft)
            XCTAssertEqual(repeated.publication.documentCount,p.documentCount)
            XCTAssertTrue(proof.original.matches(original))
            XCTAssertFalse(proof.draft.matches(original))
            XCTAssertTrue(try store.read(original.id).matches(original))
        }
        XCTAssertEqual(try Data(contentsOf:url),data)
        XCTAssertEqual(try store.proof(Edition.paper.template(),book:nil).publication.documentCount,7)
    }

    func testBoundTitlePageResolvesMetadataAndOmitsEmptyLabels()throws {
        var context=FrontPageContext(title:"星空",author:"青山")
        let titlePage=try XCTUnwrap(Edition.song.template().recipe.design?.frontPages?.first)
        context.details.translator="　"
        XCTAssertFalse(try FrontPageRenderer.preview(titlePage,context:context).contains("译者"))
        let field=FrontValue(.translator,fallback:"未署名",prefix:"译者　")
        XCTAssertEqual(try field.resolve(context),"译者　未署名")
        context.details.translator="南星"
        XCTAssertTrue(try FrontPageRenderer.preview(titlePage,context:context).contains("译者　南星"))
        let data=Data(#"{"type":"frontPages","name":"扉页","purpose":"书目字段","schemaVersion":2,"edition":"song","bindings":["title","subtitle","isbn","asin","sourceURL","platformID","updated","language"]}"#.utf8)
        let page=try XCTUnwrap(ConfigurationImport.check(data).template?.recipe.design?.frontPages?.first)
        context.details.subtitle="河岸短篇集"
        context.details.platformID="189001"
        context.details.isbn="9780140328721"
        context.details.asin="B123456789"
        context.details.updated="2025-01"
        context.details.sourceURL="https://example.org/a?b=c&d=e"
        context.details.language="zh-Hans"
        let preview=try FrontPageRenderer.preview(page,context:context)
        for text in ["河岸短篇集","189001","9780140328721","B123456789","2025-01","a?b=c&amp;d=e","zh-Hans"] {
            XCTAssertTrue(preview.contains(text),text)
        }
    }

    func testTemplateFollowsTXTPlanAndRejectsStaleOutput()throws{
        let lease=try PreviewArchiveLease(prefix:"test-plan-")
        let store=ProjectStore(root:lease.directory),url=lease.directory.appendingPathComponent("test.txt")
        try Data("第一卷 山海\n第一章 云\n山中\n第二章 水\n谷底".utf8).write(to:url)
        var draft=try store.importFile(url)
        draft.plan=TextPlan()
        let proof=try store.proof(Edition.notes.template(),book:draft)
        XCTAssertNotNil(proof.draft.plan)
        let ready=try store.prepareEPUB(proof.draft)
        let p=ready.publication
        XCTAssertEqual(p.documentCount,7)
        XCTAssertTrue(try p.previewHTML(page:5,design:proof.draft.effectiveDesign).contains("bc-number"))
        var changed=proof.draft
        changed.design?.typography?.sizeEm=2
        XCTAssertThrowsError(try store.savePrepared(ready,for:changed))
        let saved=try store.savePrepared(ready,for:proof.draft)
        XCTAssertEqual(try store.read(saved.id).design?.edition,.notes)
    }
}

extension EditionTests {
    func testConservativeCleanupThenNotesEditionOnDisk()throws{
        let lease=try PreviewArchiveLease(prefix:"annotated-")
        let url=lease.directory.appendingPathComponent("illustrated.epub")
        let store=ProjectStore(root:lease.directory)
        var archive=try ZIP.read(BookShowcase.sample())
        for (path,old,new) in [("EPUB/c2.xhtml","沿着","沿\u{200B}着"),("EPUB/c3.xhtml","较低","较\u{200B}低")] {
            let xml=String(decoding:try XCTUnwrap(archive[path]),as:UTF8.self)
            archive[path]=Data(xml.replacingOccurrences(of:old,with:new).utf8)
        }
        let bytes=try ZIP.write((["mimetype"]+archive.keys.filter{$0 != "mimetype"}.sorted()).map{($0,archive[$0]!)})
        try bytes.write(to:url)
        let d=try store.importFile(url)
        let review=try store.previewRefinement(d,presets:[.zeroWidthSpace,.illustrationAudit])
        let refined=try store.applyRefinement(review,to:d)
        let proof=try store.proof(Edition.notes.template(),book:refined)
        let output=try store.prepareEPUB(proof.draft)
        let saved=try store.savePrepared(output,for:proof.draft)
        let p=try IndexedPublication.open(output.url)
        XCTAssertEqual(p.documentCount,7)
        let body=try p.previewHTML(page:5,design:saved.effectiveDesign)
        XCTAssertFalse(body.contains("沿\u{200B}着"))
        XCTAssertTrue(body.contains("图一"))
        let note=try XCTUnwrap(p.destination(URL(string:"bookcraft-preview://page/6#note")!))
        let backlink=try XCTUnwrap(p.destination(URL(string:"bookcraft-preview://page/5#ref")!))
        XCTAssertTrue(body.contains("bookcraft-preview://page/6#note"))
        let end=try p.previewHTML(page:note.page,design:saved.effectiveDesign)
        XCTAssertTrue(end.contains("较\u{200B}低"))
        XCTAssertTrue(end.contains("bookcraft-preview://page/5#ref"))
        XCTAssertEqual(backlink.page,5)
        XCTAssertEqual(try p.resourceData(at:"EPUB/hills.png"),archive["EPUB/hills.png"])
        XCTAssertEqual(try store.read(d.id).design?.edition,.notes)
        XCTAssertEqual(try Data(contentsOf:url),bytes)
    }
}
