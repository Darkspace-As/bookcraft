import Foundation

/// A hint for invalidating derived reading data, never a substitute for validating
/// the original book when previewing an edit, saving, or exporting.
struct VisualSourceStamp: Codable, Equatable, Sendable {
    let size: Int
    let modified: Date
    let fileNumber: UInt64

    init(_ url: URL) throws {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let length = attrs[.size] as? NSNumber, let date = attrs[.modificationDate] as? Date,
              let number = attrs[.systemFileNumber] as? NSNumber else { throw BookError.invalid("reading source") }
        size = length.intValue
        modified = date
        fileNumber = number.uint64Value
    }

    func check(_ url: URL) throws {
        guard try self == VisualSourceStamp(url) else { throw BookError.conflict }
    }
}

/// Byte offsets refer to the immutable UTF-8 source, before newline normalization.
/// Only every tenth page gets an anchor, even for files with millions of empty lines.
struct VisualTextIndex: Codable, Sendable {
    static let stride = VisualEditing.pageSize * 10
    static let minimumSize = 256 * 1024
    static let chunkSize = 64 * 1024
    let project: UUID
    let stamp: VisualSourceStamp
    let starts: [Int]
    let total: Int
    let chapters: Int
    let words: Int

    static func url(for source: URL) -> URL {
        source.deletingLastPathComponent().appendingPathComponent("reading-offsets-v1.json")
    }

    static func eligible(_ d: ProjectDraft) -> Bool {
        d.format == "txt" && (d.encoding == nil || d.encoding == .utf8) &&
        d.textOverride == nil && d.plan == nil && d.editorHistory == nil &&
        !d.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        d.title.utf8.count <= 4096 && d.author.utf8.count <= 4096
    }

    private struct Cache: Codable {
        let payload: Data
        let digest: String
    }

    static func create(_ d: ProjectDraft, source: URL, book: Book) throws -> Self? {
        guard eligible(d), book.source.count >= minimumSize, book.chapters.count == 1 else { return nil }
        let stamp = try VisualSourceStamp(source)
        guard stamp.size == book.source.count, stamp.size <= ZIP.entryLimit else { throw BookError.conflict }
        let start = book.source.starts(with: [0xef, 0xbb, 0xbf]) ? 3 : 0
        var offsets = [start], lines = 1
        // Compare against the actual importer result. Other encodings keep using
        // the full parser, including ambiguous input and manual encoding choices.
        // Foundation newline replacement can return a bridged, non-contiguous
        // string on Apple platforms. Request a contiguous UTF-8 view explicitly.
        var normalized = book.chapters[0].text
        let matches = try book.source.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            try normalized.withUTF8 { expected in
                var i = start, j = 0
                while i < raw.count {
                    if (i & (chunkSize - 1)) < 2 { try Task.checkCancellation() }
                    let byte = raw[i]
                    i += 1
                    if byte == 13, i < raw.count, raw[i] == 10 { i += 1 }
                    guard j < expected.count, expected[j] == (byte == 13 ? 10 : byte) else { return false }
                    j += 1
                    if byte == 10 || byte == 13 {
                        if lines.isMultiple(of: stride) { offsets.append(i) }
                        lines += 1
                    }
                }
                return j == expected.count
            }
        }
        guard matches else { return nil }
        let index = Self(project: d.id, stamp: stamp, starts: offsets, total: lines,
                         chapters: book.recognizedChapterCount, words: d.wordCount ?? book.wordCount)
        try Task.checkCancellation()
        try stamp.check(source)
        let encoder = JSONEncoder()
        let payload = try encoder.encode(index)
        let cache = Cache(payload: payload, digest: ContentDigest.sha256(payload))
        try encoder.encode(cache).write(to: url(for: source), options: .atomic)
        return index
    }

    static func load(_ d: ProjectDraft, source: URL) throws -> Self? {
        guard eligible(d) else { return nil }
        let url = url(for: source)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try AutomationQueue.readBounded(url, limit: 3 * 1024 * 1024)
            let cache = try JSONDecoder().decode(Cache.self, from: data)
            guard ContentDigest.sha256(cache.payload) == cache.digest else { return nil }
            let index = try JSONDecoder().decode(Self.self, from: cache.payload)
            guard index.project == d.id, index.stamp.size <= ZIP.entryLimit,
                  index.stamp.size >= minimumSize, (1...index.stamp.size + 1).contains(index.total),
                  index.starts.count == (index.total - 1) / stride + 1,
                  index.starts.first == 0 || index.starts.first == 3,
                  index.chapters > 0, index.words >= 0,
                  let last = index.starts.last, last <= index.stamp.size,
                  zip(index.starts, index.starts.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
            try index.stamp.check(source)
            try Task.checkCancellation()
            return index
        } catch is CancellationError { throw CancellationError() }
        catch { return nil } // Missing, outdated or damaged cache: use the canonical parser.
    }

    // String(validating:as:) requires iOS 18 / macOS 15. Compare the decoded
    // bytes exactly so a partial scalar never becomes a replacement character.
    static func strictUTF8<Bytes: Collection>(_ bytes: Bytes) -> String? where Bytes.Element == UInt8 {
        let text = String(decoding: bytes, as: UTF8.self)
        return text.utf8.elementsEqual(bytes) ? text : nil
    }

    /// A bounded prefix normally suffices for the 30,000-character chapter proof.
    /// Fall back for unusually long grapheme clusters, never split the last one.
    func opening(source: URL) throws -> String? {
        try Task.checkCancellation()
        try stamp.check(source)
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        try file.seek(toOffset: UInt64(starts[0]))
        let data = try file.read(upToCount: 3 * Self.chunkSize) ?? Data()
        try stamp.check(source)
        try Task.checkCancellation()
        for trim in 0...min(3, data.count) {
            if let text = Self.strictUTF8(data.dropLast(trim)) {
                let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                guard normalized.prefix(30_001).count > 30_000 else { return nil }
                return String(normalized.prefix(30_000))
            }
        }
        return nil
    }

    func window(source: URL, offset: Int) throws -> [VisualTextBlock] {
        guard offset >= 0, offset < total, offset.isMultiple(of: VisualEditing.pageSize) else {
            throw BookError.invalid("visual chapter page")
        }
        try Task.checkCancellation()
        try stamp.check(source)
        let file = try FileHandle(forReadingFrom: source)
        defer { try? file.close() }
        var position = starts[offset / Self.stride]
        try file.seek(toOffset: UInt64(position))
        var line = offset / Self.stride * Self.stride, skipLF = false
        var blocks: [VisualTextBlock] = [], bytes: [UInt8] = []
        let stop = min(total, offset + VisualEditing.pageSize)
        func record() throws {
            if line >= offset {
                let editable: String?
                if bytes.count > VisualEditing.editableLimit { editable = nil }
                else {
                    guard let value = Self.strictUTF8(bytes) else { throw BookError.conflict }
                    editable = value
                }
                let sample = editable ?? String(decoding: bytes.prefix(4096), as: UTF8.self)
                blocks.append(.init(id: line, excerpt: String(sample.prefix(240)), editableText: editable))
                bytes.removeAll(keepingCapacity: true)
            }
            line += 1
        }
        while position < stamp.size, line < stop {
            try Task.checkCancellation()
            guard let chunk = try file.read(upToCount: min(Self.chunkSize, stamp.size - position)),
                  !chunk.isEmpty else { throw BookError.conflict }
            position += chunk.count
            for byte in chunk {
                if skipLF { skipLF = false; if byte == 10 { continue } }
                if byte == 10 || byte == 13 {
                    try record()
                    skipLF = byte == 13
                    if line == stop { break }
                } else if line >= offset, bytes.count <= VisualEditing.editableLimit {
                    bytes.append(byte)
                }
            }
        }
        if line < stop { try record() } // Including the empty line after a final delimiter.
        guard line == stop else { throw BookError.conflict }
        try stamp.check(source)
        try Task.checkCancellation()
        return blocks
    }
}
