import Foundation
import BookCore

let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }
let source = dir.appendingPathComponent("reading.txt")
let store = ProjectStore(root: dir.appendingPathComponent("Projects"))
let rows = 50_000
func line(_ i: Int) -> String { "正文" + String(i) + String(repeating: "山", count: 50) }
try (0..<rows).map(line).joined(separator: "\r\n").write(to: source, atomically: true, encoding: .utf8)
func time<T>(_ label: String, _ trial: Int, _ body: () throws -> T) rethrows -> T {
    let start = ProcessInfo.processInfo.systemUptime
    let value = try body()
    print(label, trial, String(format: "%.6f", ProcessInfo.processInfo.systemUptime - start))
    return value
}
for trial in 0...3 {
    let draft = try time("import", trial) { try store.importFile(source) }
    let counts = try time("statistics", trial) {
        #if REUSABLE
        return try store.readingCounts(draft)
        #else
        let book = try store.book(draft)
        return (book.recognizedChapterCount, book.wordCount)
        #endif
    }
    precondition(counts.0 == 1 && counts.1 == draft.wordCount)
    let chapters = try time("chapters", trial) { try store.visualChapters(draft) }
    precondition(chapters.count == 1)
    try time("fivePages", trial) {
        #if REUSABLE
        let reader = try store.visualReader(draft, chapter: 0)
        #endif
        for offset in [0, 20, 25_000, 49_980, 120] {
            #if REUSABLE
            let page = try reader.page(offset: offset)
            #else
            let page = try store.visualChapterPage(draft, chapter: 0, offset: offset)
            #endif
            precondition(page.totalBlocks == rows && page.blocks.count == 20)
            precondition(page.blocks.first?.editableText == line(offset) && page.blocks.last?.editableText == line(offset+19))
            precondition(page.html != nil)
        }
    }
}
