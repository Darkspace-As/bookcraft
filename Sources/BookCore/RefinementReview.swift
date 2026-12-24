import Foundation

public enum RefinementNoticeTarget: Codable, Hashable, Sendable {
    case line(chapter: Int, index: Int)
    case paragraph(path: String, index: Int)
}

/// Exact source text is kept in the local edit history so replay rejects a changed target.
public struct RefinementNoticeEdit: Codable, Hashable, Sendable {
    public let target: RefinementNoticeTarget
    public let expected: String
}

public struct RefinementNoticeCandidate: Sendable, Identifiable {
    public var id: RefinementNoticeTarget { edit.target }
    public let title: String
    public let position: String
    public let text: String
    public let preceding: String?
    public let following: String?
    let edit: RefinementNoticeEdit
}

public struct RefinementNoticeReview: Sendable {
    public let candidates: [RefinementNoticeCandidate]
    public let eligibleCount: Int
    public let offset: Int
    public var hasPrevious: Bool { offset > 0 }
    public var hasNext: Bool { offset + candidates.count < eligibleCount }
    public let isEPUB: Bool
    let baseDigest: String
}

enum NoticeRefinement {
    static let maxSelection = 200

    static func eligible(_ text: String) -> Bool {
        !text.isEmpty && text.utf8.count <= 1024 && !text.contains("\n") &&
        !text.contains("\r") && !TextTransform.isHeading(text) &&
        SmartRefinement.isNotice(text)
    }

    static func validate(_ edits: [RefinementNoticeEdit]) throws {
        guard !edits.isEmpty, edits.count <= maxSelection,
              Set(edits.map(\.target)).count == edits.count,
              edits.allSatisfy({ eligible($0.expected) }) else {
            throw BookError.invalid("notice selection")
        }
    }

    static func scan(_ book: Book, digest: String, offset: Int = 0) throws -> RefinementNoticeReview {
        guard offset >= 0, offset % maxSelection == 0, offset <= ZIP.entryLimit else { throw BookError.invalid("notice page") }
        var candidates: [RefinementNoticeCandidate] = []
        var total = 0
        func add(_ target: RefinementNoticeTarget, title: String, position: String, text: String,
                 preceding: String?, following: String?) {
            guard eligible(text), AnnotationMarkers.textKind(text) == nil else { return }
            total += 1
            guard total > offset, candidates.count < maxSelection else { return }
            candidates.append(.init(title: title, position: position, text: text,
                                    preceding: preceding.map { String($0.suffix(120)) },
                                    following: following.map { String($0.prefix(120)) },
                                    edit: .init(target: target, expected: text)))
        }
        if book.format == .txt {
            for (chapterIndex, chapter) in book.chapters.enumerated() {
                try Task.checkCancellation()
                let lines = chapter.text.components(separatedBy: "\n")
                for index in lines.indices {
                    if index % 128 == 0 { try Task.checkCancellation() }
                    add(.line(chapter: chapterIndex, index: index), title: chapter.title,
                        position: "第 \(chapterIndex + 1) 节 · 第 \(index + 1) 行", text: lines[index],
                        preceding: index > 0 ? lines[index - 1] : nil,
                        following: index + 1 < lines.count ? lines[index + 1] : nil)
                }
            }
        } else {
            try ProfessionalEditor.visitNoticeParagraphs(book) { path, chapterIndex, index, title, text in
                add(.paragraph(path: path, index: index), title: title,
                    position: "第 \(chapterIndex + 1) 个文档 · 可编辑段落 \(index + 1)",
                    text: text, preceding: nil, following: nil)
            }
        }
        guard offset == 0 || offset < total else { throw BookError.invalid("notice page outside results") }
        return .init(candidates: candidates, eligibleCount: total, offset: offset, isEPUB: book.format == .epub, baseDigest: digest)
    }

    static func applyTXT(_ edits: [RefinementNoticeEdit], chapters: [Chapter]) throws -> [Chapter] {
        try validate(edits)
        var grouped: [Int: [Int: String]] = [:]
        for edit in edits {
            guard case let .line(chapter, index) = edit.target, chapters.indices.contains(chapter), index >= 0 else {
                throw BookError.invalid("notice line target")
            }
            grouped[chapter, default: [:]][index] = edit.expected
        }
        var result = chapters
        for (chapterIndex, targets) in grouped {
            try Task.checkCancellation()
            let chapter = chapters[chapterIndex], lines = chapter.text.components(separatedBy: "\n")
            for (index, expected) in targets {
                guard lines.indices.contains(index), lines[index] == expected else { throw BookError.conflict }
            }
            var kept: [String] = []
            for index in lines.indices {
                if index % 128 == 0 { try Task.checkCancellation() }
                if targets[index] == nil { kept.append(lines[index]) }
            }
            result[chapterIndex] = Chapter(title: chapter.title, text: kept.joined(separator: "\n"), volume: chapter.volume)
        }
        return result
    }
}

extension ProjectStore {
    public func reviewNotices(_ draft: ProjectDraft, offset: Int = 0) throws -> RefinementNoticeReview {
        try NoticeRefinement.scan(book(draft), digest: SmartRefinement.digest(draft), offset: offset)
    }

    /// A selected location, not a global match. Preview has no write side effects.
    public func previewNoticeRemoval(_ draft: ProjectDraft, review: RefinementNoticeReview,
                                     selected: Set<RefinementNoticeTarget>) throws -> RefinementPreview {
        guard !selected.isEmpty, selected.count <= NoticeRefinement.maxSelection,
              try SmartRefinement.digest(draft) == review.baseDigest else { throw BookError.conflict }
        let chosen = review.candidates.filter { selected.contains($0.id) }
        guard chosen.count == selected.count else { throw BookError.invalid("notice selection") }
        let edits = chosen.map(\.edit)
        try NoticeRefinement.validate(edits)
        let candidate = try edit(draft, operation: .refineProtectedNotices(edits))
        let examples = chosen.prefix(20).enumerated().map { index, item in
            RefinementExample(id: index, title: item.title + " · " + item.position,
                              before: item.text, after: review.isEPUB ? "（段落文字已清空，保留结构）" : "（此行已删除）")
        }
        let units: Int
        if review.isEPUB { units = chosen.count }
        else {
            units = Set(chosen.compactMap { item -> Int? in
                if case let .line(chapter, _) = item.id { return chapter }
                return nil
            }).count
        }
        return RefinementPreview(rules: [.init(id: 0, title: "仅处理已选位置", matches: chosen.count)],
                                 changedUnits: units, examples: examples, isEPUB: review.isEPUB,
                                 baseDigest: review.baseDigest, candidate: candidate)
    }
}

/// Local, explicitly saved configuration; never stores a selected book's contents or positions.
public struct RefinementRecipe: Codable, Sendable, Identifiable {
    public let id: UUID
    public let name: String
    public let presets: [RefinementPreset]
    public let literal: ReplaceRule?

    public init(name: String, presets: [RefinementPreset], literal: ReplaceRule? = nil, id: UUID = UUID()) throws {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.presets = RefinementPreset.allCases.filter { presets.contains($0) }
        self.literal = literal
        guard self.presets.count == presets.count else { throw BookError.invalid("recipe presets") }
        try validate()
    }

    public func supports(_ format: BookFormat) -> Bool {
        presets.allSatisfy { $0.supports(format) }
    }

    func validate() throws {
        guard supports(.txt) || supports(.epub), !(presets.contains(.simplify) && presets.contains(.traditionalize)),
              !name.isEmpty, name.count <= 64, name.utf8.count <= 256,
              name == name.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.contains(where: { $0.isNewline }), Set(presets).count == presets.count,
              !presets.isEmpty || literal != nil else { throw BookError.invalid("refinement recipe") }
        if let literal { try Self.validateLiteral(literal) }
    }

    static func validateLiteral(_ literal: ReplaceRule) throws {
        guard !literal.regex, !literal.pattern.isEmpty, literal.pattern != literal.replacement,
                  literal.pattern.utf8.count <= 256, literal.replacement.utf8.count <= 4096,
                  !literal.pattern.contains("\0"), !literal.replacement.contains("\0") else {
            throw BookError.invalid("recipe literal")
        }
    }
}

public enum RefinementRecipeCatalog {
    private static let limit = 256 * 1024

    public static func decode(_ data: Data) throws -> [RefinementRecipe] {
        if data.isEmpty { return [] }
        guard data.count <= limit else { throw BookError.limit("refinement recipes") }
        let values = try JSONDecoder().decode([RefinementRecipe].self, from: data)
        try validate(values)
        return values
    }

    public static func encode(_ values: [RefinementRecipe]) throws -> Data {
        try validate(values)
        let data = try JSONEncoder().encode(values)
        guard data.count <= limit else { throw BookError.limit("refinement recipes") }
        return data
    }

    private static func validate(_ values: [RefinementRecipe]) throws {
        guard values.count <= 30, Set(values.map(\.id)).count == values.count,
              Set(values.map { $0.name.lowercased() }).count == values.count else {
            throw BookError.invalid("refinement recipe catalog")
        }
        for value in values { try value.validate() }
    }
}
