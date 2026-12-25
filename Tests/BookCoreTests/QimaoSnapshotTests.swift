import Foundation
import XCTest
@testable import BookCore

final class QimaoSnapshotTests: XCTestCase {
    private let cover = "https://cdn.qimao.com/bookimg/zww/upload/readerCover/2/73.jpg"
    private var html: String {
        """
        <head><title>林中的桥免费阅读-作者-林北作品-七猫中文网</title></head>
        <body><a href="/login?redirect=/shuku/367/">登录</a>
        <div class="book-information clearfix left">
          <div class="wrap-pic"><img src="\(cover)"></div>
          <div class="title clearfix"><span>林中的桥</span> <span>9.2<em>分</em></span></div>
          <div class="tags-wrap">连载中 签约作品 历史 架空历史</div>
          <div>作者：<em><a href="/zuozhe/1">林北</a></em></div>
          <div>15.9 万字 更新至 <a href="/shuku/367-71/">相逢</a> 2025-12-12 08:30</div>
        </div>
        <img src="https://cdn.qimao.com/bookimg/zww/upload/readerCover/2/33.jpg">
        </body>
        """
    }
    private func record(_ stamp:String="20260108093241",id:String="367") -> Data {
        Data("""
        {"archived_snapshots":{"closest":{"available":true,"status":"200","timestamp":"\(stamp)",
        "url":"http://web.archive.org/web/\(stamp)/https://www.qimao.com/shuku/\(id)/"}}}
        """.utf8)
    }

    func testOriginAndCoverAreBoundToPublicWork() throws {
        let snapshot=try QimaoSnapshot(record(),id:"367")
        XCTAssertEqual(snapshot.resource.absoluteString,"https://web.archive.org/web/20260108093241id_/https://www.qimao.com/shuku/367/")
        let source=try BookSource.qimao.inputURL("https://m.qimao.com/shuku/367/?ref=private")
        XCTAssertEqual(try QimaoSnapshot.request(BookSource.resolve(source).1).absoluteString,
                       "https://archive.org/wayback/available?url=www.qimao.com%2Fshuku%2F367%2F")
        let current=try Bibliography.parse(Data(html.utf8),url:source)
        XCTAssertNil(current.archiveDate)
        XCTAssertEqual(current.values[.serialStatus],"连载中")
        XCTAssertEqual(current.values[.updated],"2025-12-12")
        let book=try snapshot.candidate(Data(html.utf8))
        XCTAssertEqual(book.id,source)
        XCTAssertEqual(book.name,"林中的桥")
        XCTAssertEqual(book.values[.author],"林北")
        XCTAssertEqual(book.values[.category],"架空历史")
        XCTAssertEqual(book.values[.cover],cover)
        XCTAssertEqual(book.archiveDate,"2026-01-08")
        XCTAssertNil(book.indexChecked)
        for field:BibliographicField in [.sourceWords,.published,.updated,.listedDate,.serialStatus] {
            XCTAssertNil(book.values[field])
        }
        let noCover=html.replacingOccurrences(of:cover,with:"")
        XCTAssertNil(try snapshot.candidate(Data(noCover.utf8)).values[.cover])
        let ambiguous=html.replacingOccurrences(of:"<img src=\""+cover,with:"<img src=\""+cover+"?time=1\"><img src=\""+cover)
        XCTAssertNil(try snapshot.candidate(Data(ambiguous.utf8)).values[.cover])
    }

    func testRejectsInvalidSnapshotsAndConflictingCards() throws {
        for bytes in [record(id:"368"),record("20260230093241"),record("20260810250512"),
                      Data(#"{"archived_snapshots":{}}"#.utf8),record("20260301114525/test")] {
            XCTAssertThrowsError(try QimaoSnapshot(bytes,id:"367"))
        }
        let snapshot=try QimaoSnapshot(record(),id:"367")
        for swap in [("367-71","365-71"),("367/","900/"),("林北作品","江南作品"),("林中的桥免费阅读","另一座桥免费阅读")] {
            XCTAssertThrowsError(try snapshot.candidate(Data(html.replacingOccurrences(of:swap.0,with:swap.1).utf8)))
        }
        XCTAssertThrowsError(try snapshot.candidate(Data(repeating:0,count:QimaoSnapshot.limit+1)))
    }

    func testSnapshotGzipRequiresExactBoundedStream() throws {
        let data=try XCTUnwrap(Data(base64Encoded:"H4sIAAAAAAAC/8tNLUlMSSxJzB2lR+lResjRALv0xIHAAwAA"))
        let expected=Data(String(repeating:"metadata",count:120).utf8)
        XCTAssertEqual(try ZIP.inflateGzip(data,limit:expected.count),expected)
        XCTAssertThrowsError(try ZIP.inflateGzip(data,limit:expected.count-1))
        var forged=data
        forged[forged.count-4]=1
        XCTAssertThrowsError(try ZIP.inflateGzip(forged,limit:expected.count))
        XCTAssertThrowsError(try ZIP.inflateGzip(data+data,limit:expected.count))
    }
}
