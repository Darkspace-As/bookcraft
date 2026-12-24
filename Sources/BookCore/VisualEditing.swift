import Foundation

public struct VisualChapter: Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let volume: String?
}

public struct VisualTextBlock: Sendable, Identifiable {
    public let id: Int
    public let excerpt: String
    /// Nil for unusually large blocks; they remain readable but require the existing block editor.
    public let editableText: String?
}

public struct VisualChapterPage: Sendable {
    public let chapter: VisualChapter
    public let offset: Int
    public let totalBlocks: Int
    public let blocks: [VisualTextBlock]
    public let html: String?
    public let isEPUB: Bool
    public var hasPrevious: Bool { offset > 0 }
    public var hasNext: Bool { offset + blocks.count < totalBlocks }
    let baseDigest: String
    let path: String?
}

public struct VisualBlockPreview: Sendable {
    public let beforeHTML: String
    public let afterHTML: String
    public let proposedText: String
    let baseDigest: String
    let candidate: ProjectDraft
}

/// An immutable chapter source for interactive typography, with resources read on demand.
/// TXT retains only the selected chapter; EPUB retains its compressed indexed archive.
public struct VisualTypographySource: Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let isEPUB: Bool
    let chapter: Chapter?
    let publication: IndexedPublication?
    let page: Int

    public func render(design: BookDesign) throws -> String {
        try Task.checkCancellation()
        if let publication { return try publication.previewHTML(page: page, design: design) }
        guard let chapter else { throw BookError.invalid("visual typography source") }
        let text = String(chapter.text.prefix(30_000))
        let book = Book(title: chapter.title, author: "", chapters: [Chapter(title: chapter.title, text: text)],
                        format: .txt, source: Data(), resources: [:])
        return try PreviewRenderer.html(book: book, page: 0, design: design)
    }
}

enum VisualEditing {
    static let pageSize = 20
    static let editableLimit = 64 * 1024

    static func window(_ text: [String], offset: Int) throws -> [VisualTextBlock] {
        guard offset >= 0, offset % pageSize == 0, offset <= text.count,
              offset == 0 || offset < text.count else { throw BookError.invalid("visual chapter page") }
        return text.dropFirst(offset).prefix(pageSize).enumerated().map { index, value in
            VisualTextBlock(id: offset + index, excerpt: String(value.prefix(240)),
                            editableText: value.utf8.count <= editableLimit ? value : nil)
        }
    }

    /// Scan LF-normalized TXT without allocating one String for every line.
    /// Materialize only the requested window; preserve the legacy editor's
    /// separator semantics for text containing CR.
    static func txtWindow(_ text: String, offset: Int) throws -> (total: Int, blocks: [VisualTextBlock]) {
        guard offset >= 0, offset % pageSize == 0 else { throw BookError.invalid("visual chapter page") }
        let bytes = text.utf8
        if bytes.contains(13) {
            let lines = text.components(separatedBy: "\n")
            return (lines.count, try window(lines, offset: offset))
        }
        var blocks: [VisualTextBlock] = [], line = 0, start = bytes.startIndex, checked = 0
        func record(_ end: String.UTF8View.Index) {
            if line >= offset, line - offset < pageSize {
                let slice = bytes[start..<end]
                let editable = slice.count <= editableLimit ? String(decoding: slice, as: UTF8.self) : nil
                let excerpt = editable.map { String($0.prefix(240)) } ?? String(String(decoding: slice.prefix(4096), as: UTF8.self).prefix(240))
                blocks.append(VisualTextBlock(id: line, excerpt: excerpt, editableText: editable))
            }
            line += 1
        }
        for index in bytes.indices {
            checked += 1
            if checked == 65536 { try Task.checkCancellation(); checked = 0 }
            if bytes[index] == 10 {
                record(index); start = bytes.index(after: index)
            }
        }
        record(bytes.endIndex)
        try Task.checkCancellation()
        guard offset == 0 || offset < line else { throw BookError.invalid("visual chapter page") }
        return (line, blocks)
    }

    /// Center long-text proofs near the first changed character, instead of
    /// always showing the beginning of a potentially much longer paragraph.
    static func proofText(_ original: String, _ replacement: String) -> (String, String) {
        var a = original.startIndex, b = replacement.startIndex
        while a < original.endIndex, b < replacement.endIndex, original[a] == replacement[b] {
            original.formIndex(after: &a)
            replacement.formIndex(after: &b)
        }
        func excerpt(_ value: String, at position: String.Index) -> String {
            if value.count <= 3000 { return value }
            let start = value.index(position, offsetBy: -500, limitedBy: value.startIndex) ?? value.startIndex
            let end = value.index(position, offsetBy: 2400, limitedBy: value.endIndex) ?? value.endIndex
            return (start == value.startIndex ? "" : "…\n") + String(value[start..<end]) + (end == value.endIndex ? "" : "\n…")
        }
        return (excerpt(original, at: a), excerpt(replacement, at: b))
    }

    static func operation(page: VisualChapterPage, block: Int, replacement: String) throws -> EditorOperation {
        guard let original = page.blocks.first(where: { $0.id == block })?.editableText,
              original != replacement, replacement.utf8.count <= editableLimit,
              !replacement.contains("\0") else { throw BookError.invalid("visual block edit") }
        if page.isEPUB {
            guard let path = page.path else { throw BookError.invalid("visual paragraph path") }
            return .paragraph(path: path, index: block, text: replacement)
        }
        return .replaceLines(chapter: page.chapter.id, start: block, count: 1, text: replacement)
    }
}

extension ProjectStore {
    public func visualChapters(_ draft: ProjectDraft) throws -> [VisualChapter] {
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                (0..<publication.documentCount).map { VisualChapter(id: $0, title: publication.chapterTitle($0), volume: nil) }
            }
        }
        return try book(draft).chapters.enumerated().map {
            VisualChapter(id: $0.offset, title: $0.element.title, volume: $0.element.volume)
        }
    }

    public func visualChapterPage(_ draft: ProjectDraft, chapter: Int, offset: Int = 0) throws -> VisualChapterPage {
        let digest = try SmartRefinement.digest(draft)
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                guard publication.documentPaths.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
                let path = publication.documentPaths[chapter]
                let text = try ProfessionalEditor.visualParagraphs(publication, path: path)
                return VisualChapterPage(chapter: .init(id: chapter, title: publication.chapterTitle(chapter), volume: nil),
                    offset: offset, totalBlocks: text.count, blocks: try VisualEditing.window(text, offset: offset),
                    html: try? publication.previewHTML(page: chapter, design: draft.effectiveDesign),
                    isEPUB: true, baseDigest: digest, path: path)
            }
        }
        let original = try book(draft)
        guard original.chapters.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
        let c = original.chapters[chapter], window = try VisualEditing.txtWindow(c.text, offset: offset)
        return VisualChapterPage(chapter: .init(id: chapter, title: c.title, volume: c.volume),
            offset: offset, totalBlocks: window.total, blocks: window.blocks,
            html: try? PreviewRenderer.html(book: original, page: chapter, design: draft.effectiveDesign),
            isEPUB: false, baseDigest: digest, path: nil)
    }

    public func previewVisualBlock(_ draft: ProjectDraft, page: VisualChapterPage, block: Int,
                                   replacement: String) throws -> VisualBlockPreview {
        guard try SmartRefinement.digest(draft) == page.baseDigest,
              let original = page.blocks.first(where: { $0.id == block })?.editableText else { throw BookError.conflict }
        let operation = try VisualEditing.operation(page: page, block: block, replacement: replacement)
        let candidate = try edit(draft, operation: operation)
        let design = draft.effectiveDesign ?? BookDesign()
        // Fragment proof uses the same typography renderer. The full chapter proof is separate.
        let proof = VisualEditing.proofText(original, replacement)
        let before = try PreviewRenderer.typographySample(title: page.chapter.title, text: proof.0, design: design)
        let after = try PreviewRenderer.typographySample(title: page.chapter.title, text: proof.1, design: design)
        return VisualBlockPreview(beforeHTML: before, afterHTML: after, proposedText: replacement,
                                  baseDigest: page.baseDigest, candidate: candidate)
    }

    public func applyVisualBlock(_ preview: VisualBlockPreview, to draft: ProjectDraft) throws -> ProjectDraft {
        guard try SmartRefinement.digest(draft) == preview.baseDigest else { throw BookError.conflict }
        try checkpoint(preview.candidate)
        return preview.candidate
    }

    public func visualTypographySource(_ draft: ProjectDraft, chapter: Int) throws -> VisualTypographySource {
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                guard publication.documentPaths.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
                // Own the compressed bytes when a temporary replay archive will be deleted.
                let owned: IndexedPublication
                if (draft.editorHistory?.cursor ?? 0) > 0 {
                    let bytes = publication.archive.data.withUnsafeBytes { Data($0) }
                    owned = try IndexedPublication.build(ZIP.index(bytes), title: publication.title, verifyAll: false)
                } else { owned = publication }
                return VisualTypographySource(id: UUID(), title: owned.chapterTitle(chapter), isEPUB: true,
                                              chapter: nil, publication: owned, page: chapter)
            }
        }
        let book = try book(draft)
        guard book.chapters.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
        let c = book.chapters[chapter]
        return VisualTypographySource(id: UUID(), title: c.title, isEPUB: false,
            chapter: Chapter(title: c.title, text: String(c.text.prefix(30_000)), volume: c.volume), publication: nil, page: 0)
    }

    /// Validate the actual output before accepting typography into the recovery draft.
    public func checkpointVisualTypography(_ draft: ProjectDraft, style: Typography) throws -> ProjectDraft {
        var next = draft, design = draft.design ?? BookDesign()
        design.typography = style
        next.design = design
        _ = try validateOutput(next)
        try checkpoint(next)
        return next
    }
}
