import Foundation

/// One local text buffer, never part of the project, a batch snapshot, or an
/// export. Opening it still requires a new preview before anything can be applied.
public struct VisualInput: Codable, Identifiable, Sendable {
    public let id: UUID
    public let project: UUID
    public let chapter: Int
    public let block: Int
    public let text: String
    public let updated: Date
    fileprivate let base: String
    fileprivate let original: String
    fileprivate let path: String?

    public var offset: Int { block / VisualEditing.pageSize * VisualEditing.pageSize }

    public func matches(_ page: VisualChapterPage) -> Bool {
        guard page.baseDigest == base, page.path == path, page.chapter.id == chapter,
              let previous = page.blocks.first(where: { $0.id == block })?.editableText else { return false }
        return original == ContentDigest.sha256(Data(previous.utf8))
    }
}

extension ProjectStore {
    private func inputURL(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString).appendingPathComponent("visual-input-v1.json")
    }

    public func visualInput(_ id: UUID) throws -> VisualInput? {
        try ProjectLocks.shared.run(root: root, id: id) {
            let url = inputURL(id)
            guard FileManager.default.fileExists(atPath: url.path) else { return nil }
            let saved = try JSONDecoder().decode(VisualInput.self, from: AutomationQueue.readBounded(url, limit: 512 * 1024))
            guard saved.project == id, saved.chapter >= 0, saved.block >= 0,
                  saved.text.utf8.count <= VisualEditing.editableLimit, !saved.text.contains("\0") else {
                throw BookError.invalid("visual input")
            }
            return saved
        }
    }

    public func storeVisualInput(_ draft: ProjectDraft, page: VisualChapterPage, block: Int,
                                 text: String, session: UUID) throws {
        try ProjectLocks.shared.run(root: root, id: draft.id) {
            try Task.checkCancellation()
            if let saved = try visualInput(draft.id), saved.id != session { throw BookError.conflict }
            let current = try read(draft.id)
            guard current.revision == draft.revision, current.modified == draft.modified,
                  try SmartRefinement.digest(draft) == page.baseDigest,
                  let original = page.blocks.first(where: { $0.id == block })?.editableText,
                  text.utf8.count <= VisualEditing.editableLimit, !text.contains("\0") else { throw BookError.conflict }
            try page.sourceStamp.check(source(draft))
            if text == original {
                try discardVisualInput(draft.id, session: session)
                return
            }
            let input = VisualInput(id: session, project: draft.id, chapter: page.chapter.id,
                                    block: block, text: text, updated: Date(), base: page.baseDigest,
                                    original: ContentDigest.sha256(Data(original.utf8)), path: page.path)
            let data = try JSONEncoder().encode(input)
            guard data.count <= 512 * 1024 else { throw BookError.limit("visual input") }
            try Task.checkCancellation()
            try data.write(to: inputURL(draft.id), options: .atomic)
        }
    }

    public func discardVisualInput(_ id: UUID, session: UUID) throws {
        try ProjectLocks.shared.run(root: root, id: id) {
            guard let existing = try visualInput(id) else { return }
            guard existing.id == session else { throw BookError.conflict }
            try FileManager.default.removeItem(at: inputURL(id))
        }
    }
}
