import Foundation

/// Pair the validated XML tree with the lexical opening tags in document order.
/// A mismatch fails closed; never guess an attribute's meaning from raw markup.
/// Existing advanced editing coordinates and legacy operations are unchanged.
enum RefinementProtection {
    private static let containers: Set<String> = ["aside","nav","blockquote","figure","footer","header","script","style","svg","math","a"]
    static func protectedStarts(_ patch: XMLPatch) throws -> Set<Int> {
        let root = try XMLReader.parse(Data(patch.text.utf8))
        let openings = patch.tags.filter { !$0.closing }
        var cursor = 0, protected = Set<Int>()
        var stack: [(XMLNode, Bool)] = [(root, false)]
        while let (node, inherited) = stack.popLast() {
            if cursor % 128 == 0 { try Task.checkCancellation() }
            guard openings.indices.contains(cursor) else { throw BookError.invalid("refinement XML alignment") }
            let tag = openings[cursor]
            cursor += 1
            guard tag.name.split(separator: ":").last.map(String.init) == node.name else {
                throw BookError.invalid("refinement XML alignment")
            }
            let classes = AnnotationMarkers.tokens(node.attrs["class"])
            let semantic = AnnotationMarkers.tokens(node.attrs["epub:type"])
            let roles = AnnotationMarkers.tokens(node.attrs["role"])
            let blocked = inherited || roles.contains("doc-endnotes") || containers.contains(node.name) ||
                AnnotationMarkers.kind(node.attrs) != nil ||
                !classes.isDisjoint(with: ["comment","comments","annotation","annotations"]) ||
                !semantic.isDisjoint(with: ["rearnote","rearnotes","footnotes","endnotes","annotation"])
            if blocked && !tag.empty { protected.insert(NSMaxRange(tag.range)) }
            for child in node.children.reversed() { stack.append((child, blocked)) }
        }
        guard cursor == openings.count else { throw BookError.invalid("refinement XML alignment") }
        return protected
    }
}

extension RefinementProtection {
    /// Keep marked lines and their delimiters intact, including when a literal
    /// spans several lines. Legacy operations retain their original scope.
    static func transformTXT(_ operation: EditorOperation, in text: String) throws -> (String, Int) {
        let rule: EditorOperation
        switch operation {
        case let .refineLiteral(literal):
            guard !literal.regex else { throw BookError.invalid("literal refinement") }
            rule = operation
        case .refineProtectedWhitespace:
            rule = .refineText(.trailingWhitespace)
        default:
            // Blank-line compression only affects LF runs. The join heuristic
            // already excludes both boundaries of every marked line.
            return try SmartRefinement.transform(operation, in: text)
        }
        guard text.contains("【") || text.contains("[") else {
            return try SmartRefinement.transform(rule, in: text)
        }

        var output = "", count = 0, start = text.startIndex, lineStart = start
        func appendEditable(until end: String.Index) throws {
            let (changed, matches) = try SmartRefinement.transform(rule, in: String(text[start..<end]))
            count += matches
            guard output.utf8.count + changed.utf8.count <= ZIP.entryLimit else { throw BookError.limit("edited text") }
            if case .refineLiteral = rule, count > 200_000 { throw BookError.limit("replacement expansion") }
            output.append(changed)
        }
        while lineStart < text.endIndex {
            try Task.checkCancellation()
            let end = text[lineStart...].firstIndex(where: { $0.isNewline }) ?? text.endIndex
            let next = end == text.endIndex ? end : text.index(after: end)
            if AnnotationMarkers.textKind(String(text[lineStart..<end])) != nil {
                let boundary = lineStart == start ? start : text.index(before: lineStart)
                try appendEditable(until: boundary)
                output.append(contentsOf: text[boundary..<next])
                start = next
            }
            lineStart = next
        }
        if start == text.startIndex { return try SmartRefinement.transform(rule, in: text) }
        try appendEditable(until: text.endIndex)
        return (output, count)
    }
}
