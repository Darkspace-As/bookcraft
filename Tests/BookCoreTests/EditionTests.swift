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
                if i==2 { XCTAssertFalse(html.contains(layout.title)) }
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
