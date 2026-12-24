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
            let blocked = inherited || containers.contains(node.name) ||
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
