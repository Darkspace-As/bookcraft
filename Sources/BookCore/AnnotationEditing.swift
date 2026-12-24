import Foundation

public enum AnnotationKind: String, CaseIterable, Hashable, Sendable {
    case bookReview, chapterComment, paragraphComment, footnote, endnote, reference
    public var title: String {
        switch self {
        case .bookReview: "书评"
        case .chapterComment: "章评"
        case .paragraphComment: "段评"
        case .footnote: "脚注"
        case .endnote: "尾注"
        case .reference: "注释引用"
        }
    }
}

/// Explicit portable markers only. Unknown source-specific markup is retained.
/// Neither a guessed semantic classification nor a style change rewrites XHTML.
enum AnnotationMarkers {
    static let commentClasses = ["book-review", "chapter-comment", "paragraph-comment",
                                 "bookcraft-book-review", "bookcraft-chapter-comment", "bookcraft-paragraph-comment"]
    static let noteClasses = ["footnote", "endnote", "noteref"]
    static func tokens(_ raw: String?) -> Set<String> {
        Set((raw ?? "").split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }
    static func kind(_ attrs: [String: String]) -> AnnotationKind? {
        let semantic = tokens(attrs["epub:type"])
        let roles = tokens(attrs["role"])
        let classes = tokens(attrs["class"])
        if semantic.contains("noteref") || roles.contains("doc-noteref") || classes.contains("noteref") { return .reference }
        if semantic.contains("footnote") || roles.contains("doc-footnote") || classes.contains("footnote") { return .footnote }
        if semantic.contains("endnote") || roles.contains("doc-endnote") || classes.contains("endnote") { return .endnote }
        let map: [(AnnotationKind, String)] = [(.bookReview, "book-review"), (.chapterComment, "chapter-comment"), (.paragraphComment, "paragraph-comment")]
        for (kind, key) in map {
            if classes.contains(key) || classes.contains("bookcraft-" + key) { return kind }
        }
        return nil
    }
    static func textKind(_ line: String) -> AnnotationKind? {
        let text = line.trimmingCharacters(in: .whitespaces)
        for kind in AnnotationKind.allCases where kind != .reference {
            if text.hasPrefix("【" + kind.title + "】") || text.hasPrefix("[" + kind.title + "]") { return kind }
        }
        return nil
    }
    static let notesCSS = "a[role~=doc-noteref],a.noteref,a[*|type~=noteref]{font-size:.8em;color:inherit;}[role~=doc-footnote],[role~=doc-endnote],.footnote,.endnote,aside[*|type~=footnote],aside[*|type~=endnote],li[*|type~=footnote],li[*|type~=endnote],div[*|type~=footnote],div[*|type~=endnote]{font-size:.9em;}"
    static let commentsCSS = commentClasses.map { "." + $0 }.joined(separator: ",") + "{font-size:.9em;border-inline-start:1px solid currentColor;padding-inline-start:.65em;margin-block:.5em;text-indent:0;}"
    static func previewClass(_ kind: AnnotationKind) -> String {
        switch kind {
        case .bookReview: "book-review"
        case .chapterComment: "chapter-comment"
        case .paragraphComment: "paragraph-comment"
        case .footnote: "footnote"
        case .endnote: "endnote"
        case .reference: "noteref"
        }
    }
}

public struct AnnotationSample: Identifiable, Sendable {
    public let id: Int
    public let chapter: Int?
    public let title: String
    public let text: String
}
public struct AnnotationGroup: Identifiable, Sendable {
    public var id: AnnotationKind { kind }
    public let kind: AnnotationKind
    public let count: Int
    public let samples: [AnnotationSample]
}
public struct AnnotationReport: Sendable {
    public let groups: [AnnotationGroup]
    public let skippedDocuments: Int
    public let isEPUB: Bool
    public var firstChapter: Int? {
        groups.flatMap(\.samples).compactMap(\.chapter).min()
    }
}

enum AnnotationInspector {
    private struct Collector {
        var counts: [AnnotationKind: Int] = [:]
        var examples: [AnnotationKind: [AnnotationSample]] = [:]
        var skipped = 0
        mutating func add(_ kind: AnnotationKind, chapter: Int?, title: String, text: String) {
            counts[kind, default: 0] += 1
            if examples[kind, default: []].count < 5 {
                examples[kind, default: []].append(.init(id: counts[kind, default: 0], chapter: chapter,
                    title: title, text: String(text.prefix(240))))
            }
        }
        func report(isEPUB: Bool) -> AnnotationReport {
            .init(groups: AnnotationKind.allCases.compactMap { kind in
                guard let count = counts[kind], count > 0 else { return nil }
                return .init(kind: kind, count: count, samples: examples[kind] ?? [])
            }, skippedDocuments: skipped, isEPUB: isEPUB)
        }
    }

    static func inspect(_ publication: IndexedPublication, review: String) throws -> AnnotationReport {
        var collector = Collector()
        if !review.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            collector.add(.bookReview, chapter: nil, title: "独立书评资料", text: review)
        }
        let outline = try publication.outline()
        var chapters: [String: Int] = [:]
        for (index, path) in publication.documentPaths.enumerated() where chapters[path] == nil {
            chapters[path] = index
        }
        for resource in outline.resources where resource.mediaType == "application/xhtml+xml" {
            try Task.checkCancellation()
            guard resource.bytes <= 2 * 1024 * 1024,
                  let data = try publication.resourceData(at: resource.id, limit: 2 * 1024 * 1024),
                  let root = try? XMLReader.parse(data, file: resource.id),
                  let body = root.all("body").first else { collector.skipped += 1; continue }
            let chapter = chapters[resource.id]
            let title = chapter.map { publication.chapterTitle($0) } ?? "附加文档"
            var stack: [(XMLNode, AnnotationKind?)] = [(body, nil)]
            var visited = 0
            while let (node, owner) = stack.popLast() {
                visited += 1
                if visited % 128 == 0 { try Task.checkCancellation() }
                if ["script","style","svg","math","nav","head"].contains(node.name) { continue }
                let kind = AnnotationMarkers.kind(node.attrs)
                if let kind, kind != owner {
                    let sample = (collector.examples[kind]?.count ?? 0) < 5 ? node.plain : ""
                    collector.add(kind, chapter: chapter, title: title, text: sample)
                }
                // Avoid counting nested wrappers of the same annotation twice.
                for child in node.children.reversed() { stack.append((child, kind ?? owner)) }
            }
        }
        return collector.report(isEPUB: true)
    }

    static func inspect(_ book: Book, review: String) throws -> AnnotationReport {
        var collector = Collector()
        if !review.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            collector.add(.bookReview, chapter: nil, title: "独立书评资料", text: review)
        }
        for (index, chapter) in book.chapters.enumerated() {
            try Task.checkCancellation()
            for (lineNumber, line) in chapter.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if lineNumber % 128 == 0 { try Task.checkCancellation() }
                let text = String(line.prefix(512))
                if let kind = AnnotationMarkers.textKind(text) {
                    collector.add(kind, chapter: index, title: chapter.title, text: text)
                }
            }
        }
        return collector.report(isEPUB: false)
    }
}

public struct AnnotationStylePreview: Sendable {
    public let beforeHTML: String
    public let afterHTML: String
    let digest: String
    let candidate: ProjectDraft
}

extension ProjectStore {
    public func inspectAnnotations(_ draft: ProjectDraft) throws -> AnnotationReport {
        if draft.format == "epub" {
            return try withVisualPublication(draft) { publication in
                try AnnotationInspector.inspect(publication, review: draft.details?.review ?? publication.details?.review ?? "")
            }
        }
        let original = try book(draft)
        return try AnnotationInspector.inspect(original, review: draft.details?.review ?? original.details?.review ?? "")
    }

    public func previewAnnotationStyles(_ draft: ProjectDraft, chapter: Int, notes: NoteStyle, comments: NoteStyle) throws -> AnnotationStylePreview {
        guard draft.format == "epub" else { throw BookError.unsupported("annotation styling requires EPUB") }
        var next = draft, design = draft.design ?? BookDesign(), style = design.typography ?? Typography()
        style.notes = notes; style.comments = comments; design.typography = style; next.design = design
        let source = try visualTypographySource(draft, chapter: chapter)
        let before = try source.render(design: draft.effectiveDesign ?? BookDesign())
        let after = try source.render(design: next.effectiveDesign ?? BookDesign())
        _ = try validateOutput(next)
        return .init(beforeHTML: before, afterHTML: after, digest: try SmartRefinement.digest(draft), candidate: next)
    }

    public func applyAnnotationStyles(_ preview: AnnotationStylePreview, to draft: ProjectDraft) throws -> ProjectDraft {
        guard try SmartRefinement.digest(draft) == preview.digest else { throw BookError.conflict }
        try checkpoint(preview.candidate)
        return preview.candidate
    }
}
