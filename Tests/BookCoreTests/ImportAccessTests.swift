import Foundation
import XCTest
@testable import BookCore

final class ImportAccessTests:XCTestCase {
    func testLocalFileReadAndSizeLimit()throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer{try? FileManager.default.removeItem(at:root)}
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        let url=root.appendingPathComponent("第一本.TXT"),data=Data("第一章\n本机导入自检。".utf8)
        try data.write(to:url)
        XCTAssertEqual(try ImportFileAccess.read(url,limit:data.count),data)
        XCTAssertThrowsError(try ImportFileAccess.read(url,limit:data.count-1))
        let project=ProjectStore(root:root.appendingPathComponent("projects"))
        let draft=try project.importFile(url)
        let target=try project.export(draft,format:.epub)
        XCTAssertTrue(try BookEngine.load(target).chapters.contains{$0.text.contains("本机导入自检")})
        XCTAssertEqual(try Data(contentsOf:url),data)
    }
}
