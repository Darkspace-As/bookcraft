import Foundation

/// Deliberately narrow Chinese prose heuristics. Repeated lines and punctuation
/// are review candidates, not destructive operations.
enum TextQualityHints {
    static func isHan(_ character: Character) -> Bool {
        guard character.unicodeScalars.count == 1, let scalar = character.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) ||
               (0x20000...0x323AF).contains(v)
    }

    static func likelyWrapped(_ previous: String, _ next: String) -> Bool {
        guard previous.utf8.count <= 4096, next.utf8.count <= 4096,
              previous.count >= 24, next.count >= 6, previous != next,
              AnnotationMarkers.textKind(previous) == nil, AnnotationMarkers.textKind(next) == nil,
              let end = previous.last, let start = next.first,
              isHan(end), isHan(start),
              !TextTransform.isHeading(previous), !TextTransform.isHeading(next),
              !SmartRefinement.isNotice(previous), !SmartRefinement.isNotice(next),
              !previous.contains("\r"), !next.contains("\r"),
              !previous.contains("【"), !next.contains("【"),
              !previous.contains("："), !next.contains("：") else { return false }
        // A line with significant non-Chinese content can be code, URLs, or a list.
        let a = previous.filter(isHan).count, b = next.filter(isHan).count
        return a * 4 >= previous.count * 3 && b * 4 >= next.count * 3
    }

    static func likelyDuplicate(_ previous: String, _ current: String) -> Bool {
        guard current.utf8.count <= 4096, current.count >= 12, previous == current,
              !TextTransform.isHeading(current), !SmartRefinement.isNotice(current) else { return false }
        return current.filter(isHan).count >= 8
    }

    static func suspiciousPunctuation(_ line: String) -> Bool {
        // Do not flag conventional ellipses, repeated exclamation marks, or dashes.
        line.contains("，，") || line.contains("。。") || line.contains("、，") ||
        line.contains("，、") || line.contains("；；")
    }

    /// Join only candidate boundaries of the original LF lines, never across
    /// chapters. Existing line breaks, indentation and punctuation otherwise survive.
    static func joinWrapped(_ text: String) throws -> (String, Int) {
        guard text.utf8.count <= ZIP.entryLimit else { throw BookError.limit("wrapped text") }
        // The TXT decoder generally normalizes LF. Preserve exotic CR boundaries.
        if text.utf8.contains(13) { return (text, 0) }
        var output = "", prior: String?, count = 0
        output.reserveCapacity(text.utf8.count)
        for (index, part) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index % 128 == 0 { try Task.checkCancellation() }
            let line = String(part)
            if let prior {
                if likelyWrapped(prior, line) { count += 1 }
                else { output.append("\n") }
            }
            output.append(line)
            prior = line
        }
        try Task.checkCancellation()
        return (output, count)
    }
}
