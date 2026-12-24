// Linux SwiftPM release benchmark. Run with bash Scripts/benchmark-refinement.sh.
// Trial 0 warms up the process. Compare the median of trials 1 through 3.
// The value column records byte counts, replacement matches or notice count.
import Foundation
import BookCore

let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: dir) }
let store = ProjectStore(root: dir.appendingPathComponent("Projects"))
let file = dir.appendingPathComponent("sample.txt")
let bytes = Data(String(repeating: String(repeating: "山", count: 100) + "。\n", count: 10_000).utf8)
try bytes.write(to: file)
let draft = try store.importFile(file)
let edited = try store.edit(draft, operations:[.replaceText(ReplaceRule("。","！")), .replaceText(ReplaceRule("！","？"))])
func measure(_ label: String, _ f: () throws -> Int) rethrows {
    for trial in 0..<4 {
        let start = ProcessInfo.processInfo.systemUptime
        let value = try f()
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        print(label, trial, value, String(format:"%.4f",elapsed))
    }
}
try measure("decode") { try TextImport.decode(bytes).text.utf8.count }
try measure("replay") { try store.book(edited).chapters[0].text.utf8.count }
try measure("preview") { try store.previewRefinement(edited, presets: [], literal: ReplaceRule("？","。")).rules[0].matches }
let epub = try store.export(draft, format: .epub)
let book = try store.importFile(epub)
try measure("epubReview") { try store.reviewNotices(book).eligibleCount }
