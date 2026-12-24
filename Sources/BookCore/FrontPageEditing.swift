import Foundation

/// Staged, page-scoped editing. The existing FrontPage data and renderer remain
/// the source of truth for templates, preview and export.
public enum FrontPageEditing {
    private static func encoded(_ page: FrontPage) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(page)
    }

    public static func duplicateBlock(_ block: FrontBlock) -> FrontBlock {
        var copy = block
        copy.id = UUID()
        copy.items = block.items.map { item in
            var value = item; value.id = UUID(); return value
        }
        return copy
    }

    public static func duplicatePage(_ id: UUID, in pages: [FrontPage]) throws -> [FrontPage] {
        guard pages.count < 12, let index = pages.firstIndex(where: { $0.pageID == id }) else {
            throw BookError.invalid("front page duplication")
        }
        var result = pages, copy = pages[index]
        copy.pageID = UUID()
        copy.blocks = copy.blocks?.map(duplicateBlock)
        result.insert(copy, at: index + 1)
        try validateCollection(result)
        return result
    }

    public static func movingBlock(_ id: UUID, by delta: Int, in page: FrontPage) throws -> FrontPage {
        guard delta == -1 || delta == 1, var blocks = page.blocks,
              let index = blocks.firstIndex(where: { $0.id == id }),
              blocks.indices.contains(index + delta) else { throw BookError.invalid("front block move") }
        blocks.swapAt(index, index + delta)
        var result = page; result.blocks = blocks
        return result
    }

    /// Replace just one page, and reject a stale baseline, missing identity or
    /// invalid candidate. Validate the collection's aggregate image budget,
    /// then run the same renderer that produces real EPUB component pages.
    public static func replacing(_ original: FrontPage, with candidate: FrontPage,
                                 in pages: [FrontPage], context: FrontPageContext) throws -> [FrontPage] {
        guard let id = original.pageID, candidate.pageID == id,
              let index = pages.firstIndex(where: { $0.pageID == id }),
              try encoded(original) == encoded(pages[index]) else { throw BookError.conflict }
        guard candidate.blocks != nil else { throw BookError.invalid("component page") }
        var result = pages
        result[index] = candidate
        try validateCollection(result)
        _ = try FrontPageRenderer.preview(candidate, context: context)
        return result
    }

    private static func validateCollection(_ pages: [FrontPage]) throws {
        let ids = pages.compactMap(\.pageID)
        guard pages.count <= 12, ids.count == pages.count, Set(ids).count == ids.count else {
            throw BookError.invalid("front page identity")
        }
        try FrontPageRenderer.validatePages(pages)
    }
}
