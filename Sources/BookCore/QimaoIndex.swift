import Foundation

/// Public bibliographic facts maintained independently of the publisher site.
/// Fetch the same document for everyone. Match the work locally by exact ID.
struct QimaoIndex: Sendable {
    private struct Document: Decodable {
        let version: Int
        let items: [Entry]
    }
    private struct Entry: Decodable {
        let id, url, title, author, category, cover, checked: String
    }
    static let limit = 512 * 1024
    let fetched: Date
    let books: [BookCandidate]

    init(_ data: Data, fetched: Date = Date()) throws {
        let issue = ConfigurationIssue("书匠索引", "书目数据不完整或版本不匹配，请稍后再试。")
        guard data.count <= Self.limit,
              let document = try? JSONDecoder().decode(Document.self, from: data),
              document.version == 1, (1...1000).contains(document.items.count) else { throw issue }
        var seen = Set<String>()
        var results = [BookCandidate]()
        for row in document.items {
            guard let page = try? BookSource.qimao.link(row.id), row.url == page.absoluteString,
                  seen.insert(row.id).inserted,
                  row.checked.count == 10, Bibliography.precision(row.checked) == row.checked,
                  let image = URL(string: row.cover), BookSource.qimao.permitsCover(image, id: row.id),
                  image.query.map({ $0.range(of: #"^time=[0-9]{1,16}$"#, options: .regularExpression) != nil }) ?? true,
                  [row.title, row.author, row.category].allSatisfy({
                      !$0.isEmpty && $0.count <= 128 && !$0.contains("://") &&
                      $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines) &&
                      $0.rangeOfCharacter(from: .controlCharacters) == nil
                  }) else { throw issue }
            let values: [BibliographicField:String] = [
                .title: row.title, .author: row.author, .category: row.category,
                .cover: image.absoluteString, .sourceURL: row.url, .sourceName: BookSource.qimao.title,
                .platformID: row.id
            ]
            results.append(BookCandidate(id:page, values:values, fetched:fetched, indexChecked:row.checked))
        }
        self.fetched = fetched
        books = results
    }

    static func download() async throws -> QimaoIndex {
        // The immutable CDN copy is a transport fallback only. Never fall
        // back from malformed or contradictory data to a successful result.
        let current = URL(string:"https://raw.githubusercontent.com/Darkspace-As/bookcraft/feature/smart-refinement/Catalog/qimao-v1.json")!
        let snapshot = URL(string:"https://cdn.jsdelivr.net/gh/Darkspace-As/bookcraft@4282ace91e250d7c0f4127fec9c6cfe30605298d/Catalog/qimao-v1.json")!
        let bytes: Data
        do {
            bytes = try await HTTPSInput.fetch(current,limit:limit,types:["application/json","text/plain"])
        } catch {
            try Task.checkCancellation()
            guard (error as? ConfigurationIssue)?.httpStatus.map({(500..<600).contains($0)}) == true ||
                    error is URLError else {throw error}
            bytes = try await HTTPSInput.fetch(snapshot,limit:limit,types:["application/json","text/plain"])
        }
        try Task.checkCancellation()
        return try QimaoIndex(bytes)
    }

    func candidate(for page: URL) -> BookCandidate? {
        books.first { $0.id == page }
    }
}

extension BookLookup {
    public func qimaoBooks(refresh: Bool = false) async throws -> [BookCandidate] {
        try await qimaoIndex(refresh:refresh).books
    }

    func qimaoIndex(refresh: Bool) async throws -> QimaoIndex {
        try Task.checkCancellation()
        if !refresh, let index = lastIndex, Date().timeIntervalSince(index.fetched) < 900 {
            return index
        }
        let index = try await QimaoIndex.download()
        try Task.checkCancellation()
        lastIndex = index
        return index
    }

    /// Keep direct site checks separate. A mismatched page ID or a conflicting
    /// title must not be silently converted into an index hit.
    public func lookupWithIndex(_ link: URL, refresh: Bool = false, includeArchive: Bool = false) async throws -> BookCandidate {
        let (provider,id) = try BookSource.resolve(link)
        let page = try provider.link(id)
        try Task.checkCancellation()
        if includeArchive, !refresh, let prior = archivedBooks[page], Date().timeIntervalSince(prior.fetched) < 900 {
            return prior
        }
        do {
            return try await lookup(page,refresh:refresh)
        } catch {
            try Task.checkCancellation()
            let issue = error as? ConfigurationIssue
            guard provider == .qimao,
                  issue?.verificationRequired == true || issue?.httpStatus.map({ [403,408,429].contains($0) || (500..<600).contains($0) }) == true || error is URLError
            else {throw error}
            let original = error
            do {
                let index = try await qimaoIndex(refresh:refresh)
                if let book = index.candidate(for:page) {return book}
            } catch {
                try Task.checkCancellation()
            }
            if includeArchive {
                return try await archivedQimao(page,refresh:refresh)
            }
            throw original
        }
    }
}
