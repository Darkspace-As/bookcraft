import Foundation

/// Conservative, user-selected repairs. No rule removes suspected advertisements automatically.
public enum RefinementPreset: String, CaseIterable, Hashable, Codable, Sendable {
    case trailingWhitespace, extraBlankLines, zeroWidthSpace, joinWrappedLines
    case downloadHints, proseClean, proseJoin, simplify, traditionalize, outline, epubAudit, illustrationAudit

    public var title: String {
        switch self {
        case .downloadHints: "清除独立下载与翻页提示"
        case .proseClean: "净化正文空白与零宽空格"
        case .proseJoin: "保留诗节和列表并合并断行"
        case .outline: "识别章节与分卷目录"
        case .simplify: "繁体转简体"
        case .traditionalize: "简体转繁体"
        case .epubAudit: "检查 EPUB 资源与链接"
        case .illustrationAudit: "核对插图、注释与回链"
        case .trailingWhitespace: "清除行尾空白"
        case .extraBlankLines: "压缩连续空行"
        case .zeroWidthSpace: "移除零宽空格"
        case .joinWrappedLines: "合并疑似异常断行（需审核）"
        }
    }

    public func supports(_ format: BookFormat) -> Bool {
        isAudit ? format == .epub : (format == .txt || self == .zeroWidthSpace)
    }

    var operation: EditorOperation {
        switch self {
        case .trailingWhitespace: .refineProtectedWhitespace
        case .zeroWidthSpace: .refineLiteral(ReplaceRule("\u{200B}", ""))
        default: .refineText(self)
        }
    }
}

public enum RefinementIssue: String, CaseIterable, Hashable, Sendable {
    case trailingWhitespace, extraBlankLines, zeroWidthSpace, replacementCharacter, possibleNotice, duplicateHeading, chapterGap, chapterOrder, wrappedLine, duplicateBody, punctuation

    public var title: String {
        switch self {
        case .trailingWhitespace: "行尾多余空白"
        case .extraBlankLines: "连续空行"
        case .zeroWidthSpace: "零宽空格"
        case .replacementCharacter: "疑似缺字或乱码"
        case .possibleNotice: "疑似网页残留"
        case .duplicateHeading: "重复章节标题候选"
        case .chapterGap: "疑似缺章或跳号"
        case .chapterOrder: "章节倒序或重号候选"
        case .wrappedLine: "疑似异常断行"
        case .duplicateBody: "相邻重复正文候选"
        case .punctuation: "标点异常候选"
        }
    }

    public var guidance: String {
        switch self {
        case .trailingWhitespace: "可通过自动修复清除。"
        case .extraBlankLines: "将三个及更多连续换行压缩为两个，保留正常段落间距。"
        case .zeroWidthSpace: "可能是有意设置的换行位置，请先比较效果。"
        case .replacementCharacter: "请核对原书或编码；不猜测缺失文字。"
        case .possibleNotice: "在逐处审核中确认短行或纯文本段落；不会自动删除。"
        case .duplicateHeading: "同卷内标题相同仍可能是有意安排，请核对。"
        case .chapterGap: "编号跳跃不一定缺章，请与原书目录核对。"
        case .chapterOrder: "编号重复或倒退不一定有误，请核对分卷及顺序。"
        case .wrappedLine: "仅提示连续中文长句的可能断行，可主动选择合并规则并检查预览。"
        case .duplicateBody: "重复可能是有意修辞，请在可视化正文核对，不自动删除。"
        case .punctuation: "请核对标点组合是否有意使用，不自动修改。"
        }
    }
}

public struct RefinementLocation: Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let excerpt: String
}

public struct RefinementFinding: Sendable, Identifiable {
    public var id: RefinementIssue { issue }
    public let issue: RefinementIssue
    public let count: Int
    public let examples: [RefinementLocation]
}

public struct RefinementReport: Sendable {
    public let findings: [RefinementFinding]
    public let eligibleUnits: Int
    public let isEPUB: Bool
}

public struct RefinementExample: Codable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let before: String
    public let after: String
}

public struct RefinementRuleResult: Codable, Sendable, Identifiable {
    public let id: Int
    public let title: String
    public let matches: Int
}

/// Only the validated candidate can be applied. The base digest covers unsaved edits as well as revision.
public struct RefinementPreview: Sendable {
    public let rules: [RefinementRuleResult]
    public let changedUnits: Int
    public let examples: [RefinementExample]
    public let isEPUB: Bool
    let baseDigest: String
    let candidate: ProjectDraft?
    public var canApply: Bool { candidate != nil && changedUnits > 0 }
}

/// Bounded review persisted in a private batch manifest. Shared reports omit excerpts.
public struct AutomationRefinementReport: Codable, Sendable {
    public let recipeName: String
    public let rules: [RefinementRuleResult]
    public let changedUnits: Int
    public let isEPUB: Bool
    public private(set) var examples: [RefinementExample]

    init(recipe: RefinementRecipe, preview: RefinementPreview) {
        recipeName = recipe.name
        rules = preview.rules
        changedUnits = preview.changedUnits
        isEPUB = preview.isEPUB
        examples = Array(preview.examples.prefix(20))
    }

    func withoutExcerpts() -> Self {
        var copy = self
        copy.examples = []
        return copy
    }
}

enum SmartRefinement {
    private static let notices = ["请记住本站域名", "請記住本站域名", "手机用户请浏览", "手機用戶請瀏覽", "本章未完，点击下一页", "本章未完，點擊下一頁", "最新网址", "最新網址"]

    static func isNotice(_ text: String) -> Bool {
        SceneText.notices.contains(text.trimmingCharacters(in:.whitespaces)) || notices.contains { text.contains($0) }
    }

    /// Fixed, linear TXT rules are independent of generic regex size and line limits.
    static func transform(_ operation: EditorOperation, in text: String) throws -> (String, Int) {
        switch operation {
        case let .replaceText(rule), let .refineLiteral(rule): return try TextTransform.replacement(rule, in: text)
        case let .refineText(preset):
            if [.proseClean,.downloadHints,.proseJoin,.simplify,.traditionalize].contains(preset) {
                return try SceneText.transform(preset,text)
            }
            if preset == .joinWrappedLines { return try TextQualityHints.joinWrapped(text) }
            guard preset == .trailingWhitespace || preset == .extraBlankLines else {
                throw BookError.invalid("TXT refinement operation")
            }
            guard text.utf8.count <= ZIP.entryLimit else { throw BookError.limit("refinement input") }
            var output = "", count = 0, checked = 0
            output.reserveCapacity(text.utf8.count)
            if preset == .extraBlankLines {
                var run = 0
                for character in text {
                    checked += 1
                    if checked % 4096 == 0 { try Task.checkCancellation() }
                    if character == "\n" {
                        run += 1
                        if run > 2 { count += 1; continue }
                    } else { run = 0 }
                    output.append(character)
                }
            } else {
                var start = text.startIndex, end = start, pendingEnd = start
                while end < text.endIndex {
                    checked += 1
                    if checked % 4096 == 0 { try Task.checkCancellation() }
                    let character = text[end]
                    if character == "\n" {
                        output.append(contentsOf: text[start..<pendingEnd])
                        if pendingEnd != end { count += 1 }
                        output.append("\n")
                        text.formIndex(after: &end)
                        start = end
                        pendingEnd = end
                    } else {
                        text.formIndex(after: &end)
                        if character != " " && character != "\t" && character != "　" { pendingEnd = end }
                    }
                }
                output.append(contentsOf: text[start..<pendingEnd])
                if pendingEnd != end { count += 1 }
            }
            try Task.checkCancellation()
            return (output, count)
        default: throw BookError.invalid("refinement operation")
        }
    }

    static func visible(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{200B}", with: "⟦零宽空格⟧")
            .replacingOccurrences(of: "\t", with: "⇥")
            .replacingOccurrences(of: " ", with: "·")
            .replacingOccurrences(of: "　", with: "□")
            .replacingOccurrences(of: "\n", with: "↵\n")
    }

    static func inspect(_ book: Book) throws -> RefinementReport {
        var counts: [RefinementIssue: Int] = [:]
        var samples: [RefinementIssue: [RefinementLocation]] = [:]
        var seenHeadings = Set<String>()
        var previousNumber: Int?
        var units = 0
        func record(_ issue: RefinementIssue, title: String, text: String, amount: Int = 1) {
            counts[issue, default: 0] += amount
            let old = samples[issue, default: []]
            if old.count < 5 {
                let excerpt = visible(String(text.prefix(160))) + (text.count > 160 ? "…" : "")
                samples[issue, default: []].append(.init(id: old.count, title: title, excerpt: excerpt))
            }
        }
        func inspectHeading(_ raw: String, title: String) {
            guard TextTransform.isHeading(raw) else { return }
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if TextTransform.isVolumeHeading(key) {
                seenHeadings.removeAll(keepingCapacity: true)
                previousNumber = nil
                return
            }
            if seenHeadings.contains(key) { record(.duplicateHeading, title: title, text: key) }
            else if seenHeadings.count < 20_000 { seenHeadings.insert(key) }
            if let number = TextTransform.numberedChapter(key) {
                if let previous = previousNumber {
                    if number > previous + 1 { record(.chapterGap, title: title, text: "第 \(previous) 章 → \(key)") }
                    else if number <= previous { record(.chapterOrder, title: title, text: "第 \(previous) 章 → \(key)") }
                }
                previousNumber = number
            } else { previousNumber = nil }
        }
        if book.format == .epub {
            var previousVolume: String?
            for chapter in book.chapters {
                try Task.checkCancellation()
                if chapter.volume != previousVolume {
                    previousVolume = chapter.volume
                    seenHeadings.removeAll(keepingCapacity: true)
                    previousNumber = nil
                }
                inspectHeading(chapter.title, title: chapter.title)
            }
        }
        try ProfessionalEditor.visitRefinementText(book) { title, text in
            try Task.checkCancellation()
            if book.format == .txt, book.chapters.indices.contains(units), units > 0,
               book.chapters[units].volume != book.chapters[units - 1].volume {
                seenHeadings.removeAll(keepingCapacity: true)
                previousNumber = nil
            }
            units += 1
            if book.format == .txt {
                var start = text.startIndex
                while let range = text.range(of: "\n\n\n", options: .literal, range: start..<text.endIndex) {
                    try Task.checkCancellation()
                    var end = range.upperBound, excess = 1
                    while end < text.endIndex, text[end] == "\n" {
                        text.formIndex(after: &end)
                        excess += 1
                        if excess % 4096 == 0 { try Task.checkCancellation() }
                    }
                    let a = text.index(range.lowerBound, offsetBy: -35, limitedBy: text.startIndex) ?? text.startIndex
                    let b = text.index(range.upperBound, offsetBy: 35, limitedBy: text.endIndex) ?? text.endIndex
                    record(.extraBlankLines, title: title, text: String(text[a..<b]), amount: excess)
                    start = end
                }
            }
            var priorLine: String?
            for (index, part) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if index % 128 == 0 { try Task.checkCancellation() }
                let line = String(part)
                if book.format == .txt, AnnotationMarkers.textKind(line) != nil {
                    priorLine = nil
                    continue
                }
                if book.format == .txt, let last = line.last, last == " " || last == "\t" || last == "　" {
                    record(.trailingWhitespace, title: title, text: String(line.suffix(160)))
                }
                if line.contains("\u{200B}") { record(.zeroWidthSpace, title: title, text: line) }
                if line.contains("\u{FFFD}") { record(.replacementCharacter, title: title, text: line) }
                if isNotice(line) { record(.possibleNotice, title: title, text: line) }
                if TextQualityHints.suspiciousPunctuation(line) { record(.punctuation, title: title, text: line) }
                if book.format == .txt {
                    if let priorLine {
                        if TextQualityHints.likelyWrapped(priorLine, line) {
                            record(.wrappedLine, title: title, text: String(priorLine.suffix(75)) + "\n" + String(line.prefix(75)))
                        }
                        if TextQualityHints.likelyDuplicate(priorLine, line) {
                            record(.duplicateBody, title: title, text: line)
                        }
                    }
                    inspectHeading(line, title: title)
                    priorLine = line
                }
            }
        }
        return RefinementReport(findings: RefinementIssue.allCases.compactMap { issue in
            guard let count = counts[issue], count > 0 else { return nil }
            return RefinementFinding(issue: issue, count: count, examples: samples[issue] ?? [])
        }, eligibleUnits: units, isEPUB: book.format == .epub)
    }

    /// Show a bounded excerpt around the first actual change, not just the start of a long chapter.
    static func difference(_ before: String, _ after: String) -> (String, String) {
        var a = before.startIndex, b = after.startIndex
        while a < before.endIndex, b < after.endIndex, before[a] == after[b] {
            before.formIndex(after: &a)
            after.formIndex(after: &b)
        }
        func excerpt(_ text: String, at position: String.Index) -> String {
            let start = text.index(position, offsetBy: -35, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(position, offsetBy: 120, limitedBy: text.endIndex) ?? text.endIndex
            return (start == text.startIndex ? "" : "…") + visible(String(text[start..<end])) + (end == text.endIndex ? "" : "…")
        }
        return (excerpt(before, at: a), excerpt(after, at: b))
    }

    static func digest(_ draft: ProjectDraft) throws -> String {
        ContentDigest.sha256(try ProjectBlobStore.comparisonEncoder().encode(draft))
    }
}

/// Two read-only, rendered EPUB snapshots of the same draft. Neither is an export
/// or a saved project. Reading is indexed, with chapter content loaded on demand.
public struct RefinementPublicationComparison: Sendable {
    public let before: IndexedPublication
    public let after: IndexedPublication
    public let design: BookDesign?

    public var aligned: Bool {
        guard before.documentCount == after.documentCount else { return false }
        if before.documentPaths == after.documentPaths { return true }
        func stable(_ path: String) -> String {
            path.replacingOccurrences(of: #"(^|/)bcdesign-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/"#,
                                      with: "$1bcdesign-preview/", options: .regularExpression)
        }
        return zip(before.documentPaths, after.documentPaths).allSatisfy { stable($0.0) == stable($0.1) }
            && (0..<before.documentCount).allSatisfy { before.chapterTitle($0) == after.chapterTitle($0) }
    }
}

extension ProjectStore {
    public func compareRefinementPublications(_ preview: RefinementPreview, to draft: ProjectDraft) throws -> RefinementPublicationComparison {
        guard preview.canApply, let candidate = preview.candidate,
              try SmartRefinement.digest(draft) == preview.baseDigest else { throw BookError.conflict }
        try Task.checkCancellation()
        let lease = try PreviewArchiveLease(prefix: "BookCraft-refinement-")
        let before = lease.directory.appendingPathComponent("before.epub")
        let after = lease.directory.appendingPathComponent("after.epub")
        try writeEPUB(draft, to: before)
        try Task.checkCancellation()
        try writeEPUB(candidate, to: after)
        try Task.checkCancellation()
        let original = try lease.open("before.epub", title: draft.title, verifyAll: true)
        let revised = try lease.open("after.epub", title: candidate.title, verifyAll: true)
        try Task.checkCancellation()
        return RefinementPublicationComparison(before: original, after: revised, design: candidate.effectiveDesign)
    }

    public func inspectRefinement(_ draft: ProjectDraft) throws -> RefinementReport {
        try SmartRefinement.inspect(book(draft))
    }

    public func previewRefinement(_ draft: ProjectDraft, presets: [RefinementPreset], literal: ReplaceRule? = nil) throws -> RefinementPreview {
        guard let format = BookFormat(rawValue: draft.format),
              Set(presets).count == presets.count, !(presets.contains(.simplify) && presets.contains(.traditionalize)),
              presets.allSatisfy({ $0.supports(format) }) else { throw BookError.invalid("refinement presets") }
        // Canonical order keeps previews reproducible regardless of toggle order.
        var named = RefinementPreset.allCases.filter { presets.contains($0) && !$0.isAudit && $0 != .outline }.map { ($0.title, $0.operation) }
        if let literal {
            try RefinementRecipe.validateLiteral(literal)
            named.append(("自定义文字替换", EditorOperation.refineLiteral(literal)))
        }
        guard !presets.isEmpty || literal != nil else { throw BookError.invalid("empty refinement") }
        let original = try book(draft)
        var counts = Array(repeating: 0, count: named.count)
        var examples: [RefinementExample] = []
        var changed = 0, singleText: String?
        try ProfessionalEditor.visitRefinementText(original) { title, text in
            try Task.checkCancellation()
            var result = text
            for i in named.indices {
                let next: String, count: Int
                if case .refineText(.downloadHints) = named[i].1 {
                    var removed: [String] = []
                    (next,count) = try SceneText.transform(.downloadHints,result) { n, line in
                        if removed.count < 20 { removed.append("第 \(n+1) 行 · " + line) }
                    }
                    if count > 0 && examples.count < 20 {
                        examples.append(.init(id:examples.count,title:title+" · 仅独立提示行",
                            before:removed.joined(separator:"\n"),after:"删除 \(count) 处，最多列出前 20 处"))
                    }
                } else {
                    (next,count) = try format == .txt
                        ? RefinementProtection.transformTXT(named[i].1, in: result)
                        : SmartRefinement.transform(named[i].1, in: result)
                }
                counts[i] += count
                result = next
            }
            if original.chapters.count == 1 { singleText = result }
            if result != text {
                changed += 1
                if examples.count < 20 {
                    let pair = SmartRefinement.difference(text, result)
                    examples.append(.init(id: examples.count, title: title, before: pair.0, after: pair.1))
                }
            }
        }
        // Use the existing validated edit path (including EPUB structure/link protection).
        // Do not stage zero-match rules or write anything during preview.
        var operations = named.indices.filter { counts[$0] > 0 }.map { named[$0].1 }
        var summaries = named.indices.map { RefinementRuleResult(id: $0, title: named[$0].0, matches: counts[$0]) }
        func summarize(_ label:String, _ value:Int) {
            summaries.append(.init(id:summaries.count,title:label,matches:value))
        }
        if presets.contains(.outline) {
            if original.chapters.count == 1, original.chapters[0].volume == nil, let text = singleText {
                let c = original.chapters[0]
                let chapters = try SceneText.outline(.init(title:c.title,text:text))
                if chapters.count > 1 || chapters.first?.title != c.title || chapters.first?.volume != nil {
                    operations.append(.refineOutline(count:chapters.count))
                    changed = max(1,changed)
                    examples.append(.init(id:examples.count,title:"目录 · 正文不变",before:c.title,
                        after:chapters.prefix(10).map(\.title).joined(separator:"\n")))
                    summarize("生成目录条目",chapters.count)
                } else { summarize("未发现新的章节边界",0) }
            } else { summarize("保留已有章节",original.chapters.count) }
        }
        if presets.contains(where:\.isAudit) {
            let graph = try PublicationGraph.inspect(original)
            summarize("资源或链接错误",graph.errorCount)
            summarize("需检查的提示",graph.warningCount)
            if presets.contains(.illustrationAudit) {
                summarize("图片引用",graph.edges.filter { $0.kind == .image }.count)
                summarize("注释引用",graph.edges.filter { $0.kind == .noteReference }.count)
                summarize("返回链接",graph.edges.filter { $0.kind == .backlink }.count)
            }
        }
        let candidate = changed > 0 ? try stageRefinement(draft, on: original, operations: operations) : nil
        return RefinementPreview(rules: summaries, changedUnits: changed, examples: examples,
                                 isEPUB: format == .epub, baseDigest: try SmartRefinement.digest(draft), candidate: candidate)
    }

    /// Apply only the exact reviewed candidate and persist a recovery draft before returning it.
    public func applyRefinement(_ preview: RefinementPreview, to draft: ProjectDraft) throws -> ProjectDraft {
        guard preview.canApply, let candidate = preview.candidate,
              try SmartRefinement.digest(draft) == preview.baseDigest else { throw BookError.conflict }
        try checkpoint(candidate)
        return candidate
    }
}
