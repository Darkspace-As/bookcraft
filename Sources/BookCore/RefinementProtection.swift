import Foundation

/// Pair the validated XML tree with the lexical opening tags in document order.
/// A mismatch fails closed; never guess an attribute's meaning from raw markup.
/// Existing advanced editing coordinates and legacy operations are unchanged.
enum RefinementProtection {
    private static let containers: Set<String> = ["aside","nav","blockquote","figure","footer","header","script","style","svg","math","a"]
    static func walk(_ patch: XMLPatch, root: XMLNode, protecting: Bool,
                     visit: (Int, XMLNode, Bool) throws -> Void) throws {
        var stack: [(XMLNode, Bool)] = [(root, false)]
        for (index, tag) in patch.tags.enumerated() {
            if index % 128 == 0 { try Task.checkCancellation() }
            if tag.closing { continue }
            guard let (node, inherited) = stack.popLast(),
                  tag.name.split(separator: ":").last.map(String.init) == node.name else {
                throw BookError.invalid("refinement XML alignment")
            }
            let blocked = protecting && (inherited || isProtected(node))
            try visit(index, node, blocked)
            for child in node.children.reversed() { stack.append((child, blocked)) }
        }
        guard stack.isEmpty else { throw BookError.invalid("refinement XML alignment") }
    }

    private static func isProtected(_ node: XMLNode) -> Bool {
        if containers.contains(node.name) { return true }
        guard !node.attrs.isEmpty else { return false }
        let classes = AnnotationMarkers.tokens(node.attrs["class"])
        let semantic = AnnotationMarkers.tokens(node.attrs["epub:type"])
        let roles = AnnotationMarkers.tokens(node.attrs["role"])
        return roles.contains("doc-endnotes") || AnnotationMarkers.kind(node.attrs) != nil ||
            !classes.isDisjoint(with: ["comment","comments","annotation","annotations"]) ||
            !semantic.isDisjoint(with: ["rearnote","rearnotes","footnotes","endnotes","annotation"])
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
