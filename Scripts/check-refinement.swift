import Foundation
import BookCore

// Run via Scripts/check-refinement.sh with the original SVG and footnote fixture.
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let target = URL(fileURLWithPath: CommandLine.arguments[2])
let store = ProjectStore(root: target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString))
let raw = try Data(contentsOf: input)
let draft = try store.importFile(input)
let preview = try store.previewRefinement(draft, presets: [], literal: ReplaceRule("原创", "精修"))
precondition(preview.rules[0].matches == 1)
let next = try store.applyRefinement(preview, to: draft)
let review = try store.reviewNotices(next)
precondition(review.eligibleCount == 1)
let removal = try store.previewNoticeRemoval(next, review: review, selected: [review.candidates[0].id])
let result = try store.applyRefinement(removal, to: next)
let saved = try store.save(result)
let epub = try store.export(store.read(saved.id), format: .epub)
let output = try BookEngine.load(epub)
let original = try BookEngine.load(input)
for path in original.resourcePaths where !path.hasSuffix(".opf") && path != "EPUB/c1.xhtml" {
    precondition(original.resourceData(at: path) == output.resourceData(at: path))
}
let html = String(decoding: output.resourceData(at: "EPUB/c1.xhtml")!, as: UTF8.self)
let expected = String(decoding: original.resourceData(at: "EPUB/c1.xhtml")!, as: UTF8.self)
    .replacingOccurrences(of:"原创正文", with: "精修正文").replacingOccurrences(of:"<p>最新网址</p>", with: "<p></p>")
precondition(html == expected)
precondition(output.navigation == original.navigation)
precondition(output.documentPaths == original.documentPaths)
let unchanged = try Data(contentsOf: input)
precondition(raw == unchanged)
try FileManager.default.copyItem(at: epub, to: target)
print("Verified review, export, source, markup, links, SVG and navigation.")
