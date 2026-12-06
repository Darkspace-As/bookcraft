import Foundation
import XCTest
@testable import BookCore

final class DiskOutputTests:XCTestCase {
    func sandbox()throws->URL {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);return root
    }
    func testLazyZIPMatchesMemoryAndIndependentEntries()throws {
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let target=root.appendingPathComponent("output.zip"),entries=[("mimetype",BookEngine.mime),("001/甲.txt",Data(String(repeating:"书📚\n",count:40_000).utf8)),("002/empty.txt",Data())]
        var requested=[Int]();try ZIP.writeFile(to:target,count:entries.count){i in requested.append(i);return entries[i]}
        XCTAssertEqual(requested,[0,1,2]);let bytes=try Data(contentsOf:target)
        XCTAssertEqual(bytes,try ZIP.write(entries));XCTAssertEqual(try ZIP.read(bytes),Dictionary(uniqueKeysWithValues:entries))
        XCTAssertThrowsError(try ZIP.writeFile(to:target,count:1){_ in ("other",Data())});XCTAssertEqual(try Data(contentsOf:target),bytes)
    }
    func testAtomicOutputFailureLeavesNoPartialFile()throws {
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let target=root.appendingPathComponent("partial.zip")
        XCTAssertThrowsError(try ZIP.writeFile(to:target,count:3){i in if i==2{throw BookError.invalid("injected read failure")};return("\(i).txt",Data(repeating:65,count:256*1024))})
        XCTAssertFalse(FileManager.default.fileExists(atPath:target.path));XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        XCTAssertThrowsError(try ZIP.writeFile(to:target,count:2){_ in ("same",Data([1]))});XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        XCTAssertThrowsError(try AtomicOutput.write(to:target){handle in try handle.write(contentsOf:Data([1]));throw BookError.invalid("injected write failure")});XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
    }
    func testChunkedTXTUnicodeAndLossyGuard()throws {
        let root=try sandbox();defer{try? FileManager.default.removeItem(at:root)}
        let text=String(repeating:"甲👩‍💻e\u{301}\n",count:90_000),chapters=[Chapter(title:"一",text:text),Chapter(title:"二",text:""),Chapter(title:"三",text:"末尾\n")]
        let book=Book(title:"书",author:"",chapters:chapters,format:.txt,source:Data(),resources:[:]),source=root.appendingPathComponent("source.txt"),target=root.appendingPathComponent("output.txt")
        try Data("原书".utf8).write(to:source);try BookEngine.save(book,to:target,protecting:source)
        XCTAssertEqual(try Data(contentsOf:target),try BookEngine.export(book,as:.txt));XCTAssertEqual(try Data(contentsOf:source),Data("原书".utf8))
        let epub=try BookEngine.parse(BookEngine.export(try BookEngine.parse(Data("正文".utf8),format:.txt),as:.epub),format:.epub),lossy=root.appendingPathComponent("lossy.txt")
        XCTAssertThrowsError(try BookEngine.writeTXT(epub,to:lossy,allowLossy:false));XCTAssertFalse(FileManager.default.fileExists(atPath:lossy.path))
        try BookEngine.writeTXT(epub,to:lossy,allowLossy:true);XCTAssertEqual(try Data(contentsOf:lossy),try BookEngine.export(epub,as:.txt,allowLossy:true))
    }
}
