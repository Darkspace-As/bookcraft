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

    func testStreamingCopyLimitAndNoOverwrite()throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
        let source=root.appendingPathComponent("large.txt"),target=root.appendingPathComponent("copy.txt")
        let data=Data(String(repeating:"书籍正文📚\n",count:150_000).utf8)
        try data.write(to:source)
        XCTAssertThrowsError(try ImportFileAccess.copy(source,to:target,limit:data.count-1))
        XCTAssertFalse(FileManager.default.fileExists(atPath:target.path))
        XCTAssertEqual(try ImportFileAccess.copy(source,to:target,limit:data.count),data.count)
        XCTAssertEqual(try Data(contentsOf:target),data)
        XCTAssertThrowsError(try ImportFileAccess.copy(source,to:target,limit:data.count))
        XCTAssertEqual(try Data(contentsOf:target),data)
        XCTAssertEqual(try Data(contentsOf:source),data)
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath:root.path)),Set(["large.txt","copy.txt"]))
    }
}
