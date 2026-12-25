import Foundation

/// An existing public snapshot of a single work. No capture request, script
/// execution, chapter fetch, third-party redirect or archive-provided target.
struct QimaoSnapshot: Sendable {
    static let limit = 2 * 1024 * 1024
    let page: URL
    let date: String
    let resource: URL

    private struct Availability: Decodable {
        struct Snapshots: Decodable {
            struct Record: Decodable {
                let available: Bool
                let status, timestamp, url: String
            }
            let closest: Record?
        }
        let archived_snapshots: Snapshots
    }

    static func request(_ id: String) throws -> URL {
        _ = try BookSource.qimao.link(id)
        guard let url = URL(string:"https://archive.org/wayback/available?url=www.qimao.com%2Fshuku%2F" + id + "%2F")
        else { throw URLError(.badURL) }
        return url
    }

    init(_ data: Data, id: String) throws {
        let unavailable = ConfigurationIssue("七猫存档", "未找到可核对的公开存档。可打开七猫作品页识别或复制书目。")
        let page = try BookSource.qimao.link(id)
        guard data.count <= 16384,
              let response = try? JSONDecoder().decode(Availability.self,from:data),
              let hit = response.archived_snapshots.closest, hit.available, hit.status == "200",
              hit.timestamp.utf8.count == 14,
              hit.timestamp.range(of:#"^[0-9]{8}(?:[01][0-9]|2[0-3])[0-5][0-9][0-5][0-9]$"#,options:.regularExpression) != nil
        else { throw unavailable }
        let stamp = hit.timestamp
        let day = [String(stamp.prefix(4)), String(stamp.dropFirst(4).prefix(2)), String(stamp.dropFirst(6).prefix(2))].joined(separator:"-")
        let expected = "web.archive.org/web/" + stamp + "/" + page.absoluteString
        guard Bibliography.precision(day) == day, hit.url == "http://" + expected || hit.url == "https://" + expected,
              let url = URL(string:"https://web.archive.org/web/" + stamp + "id_/" + page.absoluteString)
        else { throw unavailable }
        self.page = page
        date = day
        resource = url
    }

    func candidate(_ bytes: Data) throws -> BookCandidate {
        guard bytes.count <= Self.limit else { throw BookError.limit("snapshot") }
        let data = bytes.starts(with:[0x1f,0x8b]) ? try ZIP.inflateGzip(bytes,limit:Self.limit) : bytes
        let parsed = try Bibliography.parse(data,url:page)
        // Volatile fields belong to the historical page, not today's work.
        let stable: Set<BibliographicField> = [.title,.author,.platformID,.sourceName,.sourceURL,.cover,.category,.tags]
        return BookCandidate(id:page,values:parsed.values.filter { stable.contains($0.key) },
                             fetched:Date(),archiveDate:date)
    }
}

extension BookLookup {
    public func archivedQimao(_ link: URL, refresh: Bool = false) async throws -> BookCandidate {
        try Task.checkCancellation()
        let (provider,id) = try BookSource.resolve(link)
        guard provider == .qimao else { throw ConfigurationIssue("来源","请使用七猫作品链接。") }
        let page = try provider.link(id)
        if !refresh, let hit = archivedBooks[page], Date().timeIntervalSince(hit.fetched) < 900 {
            return hit
        }
        let record = try await HTTPSInput.fetch(QimaoSnapshot.request(id),limit:16384,types:["application/json"])
        try Task.checkCancellation()
        let snapshot = try QimaoSnapshot(record,id:id)
        let html = try await HTTPSInput.fetch(snapshot.resource,limit:QimaoSnapshot.limit,types:["text/html","application/xhtml+xml"])
        try Task.checkCancellation()
        let result = try snapshot.candidate(html)
        try Task.checkCancellation()
        if archivedBooks.count >= 32,let oldest = archivedBooks.min(by:{$0.value.fetched < $1.value.fetched}) {
            archivedBooks.removeValue(forKey:oldest.key)
        }
        archivedBooks[page] = result
        return result
    }
}

extension Bibliography {
    /// The same work card appears on the live server-rendered page and in
    /// public snapshots. Verify page identity before using its primary image.
    static func qimaoWorkCard(_ html:String,id:String,hasCanonical:Bool) throws -> [BibliographicField:String] {
        let issue=ConfigurationIssue("七猫","页面上的作品编号、书名或作者不一致，请核对链接。")
        let top=String(html.prefix(200_000))
            .replacingOccurrences(of:#"(?is)<(script|style)\b[^>]*>.*?</\1>|<!--.*?-->"#,with:"",options:.regularExpression)
        guard let start=top.range(of:#"<div\b[^>]*\sclass=["']book-information(?:\s[^"']*)?["'][^>]*>"#,options:.regularExpression),
              let title=group(#"<title[^>]*>([^<]+)</title>"#,top).map(plain) else{throw issue}
        let card=String(top[start.upperBound...].prefix(12500))
        let redirect=group(#"\shref=["']/login\?redirect=/shuku/([0-9]+)/["']"#,String(top[..<start.lowerBound]))
        let chapter=group(#"\shref=["'](?:https://www\.qimao\.com)?/shuku/([0-9]+)-[0-9]+/["']"#,card)
        let ids=[redirect,chapter].compactMap{$0}
        guard (hasCanonical || !ids.isEmpty), ids.allSatisfy({$0==id}),
              let name=group(#"<div\b[^>]*class=["']title(?:\s[^"']*)?["'][^>]*>\s*<span\b[^>]*>([^<]+)</span>"#,card).map(plain),
              let author=group(#"作者\s*[:：]\s*(?:<em\b[^>]*>\s*)?<a\b[^>]*>([^<]+)</a>"#,card).map(plain),
              title.hasPrefix(name+"免费阅读"),title.contains("作者-"+author+"作品"),
              let startOfTitle=card.range(of:#"<div\b[^>]*class=["']title(?:\s[^"']*)?["']"#,options:.regularExpression)
        else{throw issue}
        let summary=plain(String(card[startOfTitle.lowerBound...].prefix(5000)))
        var values=try qimaoHeader(summary)
        guard values[.title]==name,values[.author]==author else{throw issue}
        values[.cover]=qimaoCoverInHeader(String(card[..<startOfTitle.lowerBound]),id:id)
        return values
    }
}
