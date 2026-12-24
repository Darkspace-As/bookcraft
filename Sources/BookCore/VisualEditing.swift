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
    let sourceStamp: VisualSourceStamp

    public func pageOffset(containing number: Int) throws -> Int {
        guard number > 0, number <= totalBlocks else { throw BookError.invalid("visual block number") }
        return (number - 1) / VisualEditing.pageSize * VisualEditing.pageSize
    }
    public var previousOffset: Int { max(0, offset - VisualEditing.pageSize) }
    public var nextOffset: Int { hasNext ? offset + blocks.count : offset }
}

public struct VisualBlockPreview: Sendable {
    public let beforeHTML: String
    public let afterHTML: String
    public let proposedText: String
    let baseDigest: String
    let candidate: ProjectDraft
    let sourceStamp: VisualSourceStamp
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

/// One immutable session per chapter and draft generation. In particular, EPUB
/// paging never has to regenerate a disk overlay or walk its XML a second time.
public struct VisualChapterReader: Sendable {
    private let read: @Sendable (Int) throws -> VisualChapterPage
    fileprivate init(_ read: @escaping @Sendable (Int) throws -> VisualChapterPage) { self.read = read }

    public func page(offset: Int = 0) throws -> VisualChapterPage {
        try Task.checkCancellation()
        let value = try read(offset)
        try Task.checkCancellation()
        return value
    }
}

/// Edited chapters retain the result of one history replay. Sparse string indices
/// let later pages start near their target without copying the whole chapter.
private struct VisualTextSession: Sendable {
    let text: String
    let anchors: [String.Index]
    let total: Int

    init(_ text: String) throws {
        self.text = text
        let bytes = text.utf8
        var starts = [bytes.startIndex], lines = 1, checked = 0
        for i in bytes.indices {
            checked += 1
            if checked.isMultiple(of: 65536) { try Task.checkCancellation() }
            if bytes[i] == 13 {
                // CR from a manual edit must preserve legacy separator behavior.
                self.anchors = []
                self.total = 0
                return
            }
            if bytes[i] == 10 {
                if lines.isMultiple(of: VisualTextIndex.stride) { starts.append(bytes.index(after: i)) }
                lines += 1
            }
        }
        self.anchors = starts
        self.total = lines
    }

    func window(_ offset: Int) throws -> (total: Int, blocks: [VisualTextBlock]) {
        if anchors.isEmpty { return try VisualEditing.txtWindow(text, offset: offset) }
        guard offset >= 0, offset < total, offset.isMultiple(of: VisualEditing.pageSize) else {
            throw BookError.invalid("visual chapter page")
        }
        let group = offset / VisualTextIndex.stride
        let end = group + 1 < anchors.count ? anchors[group + 1] : text.endIndex
        let slice = String(text[anchors[group]..<end])
        let local = try VisualEditing.txtWindow(slice, offset: offset % VisualTextIndex.stride)
        return (total, local.blocks.prefix(min(VisualEditing.pageSize, total - offset)).map {
            VisualTextBlock(id: group * VisualTextIndex.stride + $0.id, excerpt: $0.excerpt, editableText: $0.editableText)
        })
    }
}

extension ProjectStore {
    public func readingCounts(_ draft: ProjectDraft) throws -> (Int, Int) {
        if let indexed = try indexedPublication(draft) { return (indexed.documentCount, indexed.wordCount) }
        if let index = try VisualTextIndex.load(draft, source: source(draft)) { return (index.chapters, index.words) }
        let book = try book(draft)
        return (book.recognizedChapterCount, book.wordCount)
    }

    public func visualChapters(_ draft: ProjectDraft) throws -> [VisualChapter] {
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                (0..<publication.documentCount).map { VisualChapter(id: $0, title: publication.chapterTitle($0), volume: nil) }
            }
        }
        if try VisualTextIndex.load(draft, source: source(draft)) != nil {
            return [.init(id: 0, title: draft.title, volume: nil)]
        }
        return try book(draft).chapters.enumerated().map {
            VisualChapter(id: $0.offset, title: $0.element.title, volume: $0.element.volume)
        }
    }

    public func visualReader(_ draft: ProjectDraft, chapter: Int) throws -> VisualChapterReader {
        try Task.checkCancellation()
        let digest = try SmartRefinement.digest(draft)
        let url = try source(draft), stamp = try VisualSourceStamp(url)
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                guard publication.documentPaths.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
                let path = publication.documentPaths[chapter]
                let text = try ProfessionalEditor.visualParagraphs(publication, path: path)
                let title = publication.chapterTitle(chapter)
                let html = try? publication.previewHTML(page: chapter, design: draft.effectiveDesign)
                return VisualChapterReader { offset in
                    try stamp.check(url)
                    return VisualChapterPage(chapter: .init(id: chapter, title: title, volume: nil),
                        offset: offset, totalBlocks: text.count, blocks: try VisualEditing.window(text, offset: offset),
                        html: html, isEPUB: true, baseDigest: digest, path: path, sourceStamp: stamp)
                }
            }
        }

        let index = try VisualTextIndex.load(draft, source: url)
        let info: VisualChapter
        let memory: VisualTextSession?
        if index != nil {
            guard chapter == 0 else { throw BookError.invalid("chapter index") }
            info = .init(id: 0, title: draft.title, volume: nil)
            memory = nil
        } else {
            let original = try book(draft)
            guard original.chapters.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
            let c = original.chapters[chapter]
            info = .init(id: chapter, title: c.title, volume: c.volume)
            memory = try VisualTextSession(c.text)
            // Old projects and damaged caches become eligible again on next open.
            if VisualTextIndex.eligible(draft), original.source.count >= VisualTextIndex.minimumSize {
                try stamp.check(url)
                var actual = draft
                actual.wordCount = nil
                _ = try? VisualTextIndex.create(actual, source: url, book: original)
            }
        }
        let design = draft.effectiveDesign
        return VisualChapterReader { offset in
            try stamp.check(url)
            let total: Int, blocks: [VisualTextBlock]
            if let index {
                total = index.total
                blocks = try index.window(source: url, offset: offset)
            } else if let memory {
                (total, blocks) = try memory.window(offset)
            } else { throw BookError.invalid("reading source") }
            // Keep the proof local to the displayed rows, including after a jump.
            let sample = blocks.map { $0.editableText ?? $0.excerpt + "…" }.joined(separator: "\n")
            let book = Book(title: info.title, author: "", chapters: [Chapter(title: info.title, text: sample)],
                            format: .txt, source: Data(), resources: [:])
            return VisualChapterPage(chapter: info, offset: offset, totalBlocks: total, blocks: blocks,
                html: try? PreviewRenderer.html(book: book, page: 0, design: design),
                isEPUB: false, baseDigest: digest, path: nil, sourceStamp: stamp)
        }
    }

    public func visualChapterPage(_ draft: ProjectDraft, chapter: Int, offset: Int = 0) throws -> VisualChapterPage {
        try visualReader(draft, chapter: chapter).page(offset: offset)
    }

    public func previewVisualBlock(_ draft: ProjectDraft, page: VisualChapterPage, block: Int,
                                   replacement: String) throws -> VisualBlockPreview {
        guard try SmartRefinement.digest(draft) == page.baseDigest,
              let original = page.blocks.first(where: { $0.id == block })?.editableText else { throw BookError.conflict }
        try page.sourceStamp.check(source(draft))
        let operation = try VisualEditing.operation(page: page, block: block, replacement: replacement)
        let candidate: ProjectDraft
        if page.isEPUB {
            candidate = try edit(draft, operation: operation)
        } else {
            // Never authorize a write using derived byte offsets. Compare the
            // actual target from a canonical decode and validated history replay.
            let current = try book(draft), chapter = page.chapter.id
            guard current.chapters.indices.contains(chapter),
                  try VisualEditing.txtWindow(current.chapters[chapter].text, offset: page.offset)
                    .blocks.first(where: { $0.id == block })?.editableText == original else {
                throw BookError.conflict
            }
            candidate = try stageRefinement(draft, on: current, operations: [operation])
        }
        let design = draft.effectiveDesign ?? BookDesign()
        // Fragment proof uses the same typography renderer. The full chapter proof is separate.
        let proof = VisualEditing.proofText(original, replacement)
        let before = try PreviewRenderer.typographySample(title: page.chapter.title, text: proof.0, design: design)
        let after = try PreviewRenderer.typographySample(title: page.chapter.title, text: proof.1, design: design)
        return VisualBlockPreview(beforeHTML: before, afterHTML: after, proposedText: replacement,
                                  baseDigest: page.baseDigest, candidate: candidate, sourceStamp: page.sourceStamp)
    }

    public func applyVisualBlock(_ preview: VisualBlockPreview, to draft: ProjectDraft) throws -> ProjectDraft {
        guard try SmartRefinement.digest(draft) == preview.baseDigest else { throw BookError.conflict }
        try Task.checkCancellation()
        try preview.sourceStamp.check(source(draft))
        try checkpoint(preview.candidate)
        return preview.candidate
    }

    public func visualTypographySource(_ draft: ProjectDraft, chapter: Int) throws -> VisualTypographySource {
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                guard publication.documentPaths.indices.contains(chapter) else { throw BookError.invalid("chapter index") }
                return VisualTypographySource(id: UUID(), title: publication.chapterTitle(chapter), isEPUB: true,
                                              chapter: nil, publication: publication, page: chapter)
            }
        }
        if chapter == 0, let index = try VisualTextIndex.load(draft, source: source(draft)),
           let excerpt = try index.opening(source: source(draft)) {
            return VisualTypographySource(id: UUID(), title: draft.title, isEPUB: false,
                chapter: Chapter(title: draft.title, text: excerpt), publication: nil, page: 0)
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
