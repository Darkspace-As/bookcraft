import Foundation
import CoreFoundation
#if canImport(Glibc)
import Glibc

// swift-corelibs Foundation can advertise an encoding yet return nil in both
// directions. These stateless codecs must consume every byte without loss.
private func transcode(_ input: Data, from: String, to: String) -> Data? {
    guard let converter = iconv_open(to, from), converter != UnsafeMutableRawPointer(bitPattern: -1) else { return nil }
    defer { iconv_close(converter) }
    if input.isEmpty { return Data() }
    return input.withUnsafeBytes { bytes in
        var source = UnsafeMutablePointer(mutating: bytes.bindMemory(to: CChar.self).baseAddress)
        var remaining = input.count
        var result = Data(), buffer = [CChar](repeating: 0, count: 65536)
        while remaining > 0 {
            let previous = remaining
            var space = buffer.count
            let status = buffer.withUnsafeMutableBufferPointer { chunk in
                var destination = chunk.baseAddress
                return iconv(converter, &source, &remaining, &destination, &space)
            }
            guard remaining < previous, status == 0 || (status == -1 && errno == E2BIG) else { return nil }
            buffer.withUnsafeBytes { result.append(contentsOf: $0.prefix(buffer.count - space)) }
        }
        return result
    }
}
#endif

public enum TextEncoding: String, CaseIterable, Codable, Sendable {
    case utf8, utf16LE, utf16BE, gb18030, gbk, big5
    #if canImport(Glibc)
    private var legacyName: String? {
        switch self {
        case .gbk, .gb18030: "GB18030"
        case .big5: "BIG5"
        default: nil
        }
    }
    #endif

    func encode(_ text: String) -> Data? {
        #if canImport(Glibc)
        if let legacyName { return transcode(Data(text.utf8), from: "UTF-8", to: legacyName) }
        #endif
        return text.data(using: foundation)
    }

    func decode(_ bytes: Data) -> String? {
        #if canImport(Glibc)
        if let legacyName {
            guard let data = transcode(bytes, from: legacyName, to: "UTF-8") else { return nil }
            return String(data: data, encoding: .utf8)
        }
        #endif
        return String(data: bytes, encoding: foundation)
    }

    var foundation: String.Encoding {
        switch self {
        case .utf8: .utf8
        case .utf16LE: .utf16LittleEndian
        case .utf16BE: .utf16BigEndian
        case .gb18030: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(0x0632))
        // GBK uses the compatible two-byte subset of GB18030; byte validation below rejects four-byte sequences.
        case .gbk: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(0x0632))
        case .big5: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(0x0a03))
        }
    }
}
public struct DecodedText: Sendable {
    public let text: String
    public let encoding: TextEncoding
}
public enum TextImport {
    static func validLegacy(_ bytes: Data, _ encoding: TextEncoding) -> Bool {
        guard [.gb18030,.gbk,.big5].contains(encoding) else { return true }
        let a=Array(bytes); var i=0
        while i<a.count {
            let b=a[i]; if b<0x80 { i += 1; continue }
            guard (0x81...0xfe).contains(b), i+1<a.count else { return false }
            let c=a[i+1]
            if encoding == .gb18030, (0x30...0x39).contains(c) {
                guard i+3<a.count, (0x81...0xfe).contains(a[i+2]), (0x30...0x39).contains(a[i+3]) else { return false }; i += 4
            } else {
                guard encoding == .big5 ? ((0x40...0x7e).contains(c) || (0xa1...0xfe).contains(c)) : ((0x40...0xfe).contains(c) && c != 0x7f) else { return false }; i += 2
            }
        }
        return true
    }
    static func decodeExact(_ bytes: Data, _ encoding: TextEncoding) -> String? {
        guard validLegacy(bytes,encoding), let text=encoding.decode(bytes), !text.contains("\0"), !text.contains("\u{fffd}"), encoding.encode(text)==bytes else { return nil }
        return text
    }
    private static func byteOrderMark(_ bytes: Data) -> (TextEncoding, Int)? {
        if bytes.starts(with: [0xef,0xbb,0xbf]) { return (.utf8, 3) }
        if bytes.starts(with: [0xff,0xfe]) { return (.utf16LE, 2) }
        if bytes.starts(with: [0xfe,0xff]) { return (.utf16BE, 2) }
        return nil
    }

    /// Pass each successful decode to the caller once. Keep the first text only
    /// when importing, and compare alternatives before normalizing newlines.
    private static func probe(_ bytes: Data, accept: (TextEncoding, String) -> Void) throws {
        func attempt(_ encoding: TextEncoding) throws -> Bool {
            try Task.checkCancellation()
            guard let text = decodeExact(bytes, encoding) else { return false }
            accept(encoding, text)
            return true
        }
        // Chinese-only UTF-16 without a strong zero-byte signal remains ambiguous.
        if bytes.count >= 8, bytes.count.isMultiple(of: 2) {
            let sample = Array(bytes.prefix(4096)), pairs = sample.count / 2
            var even = 0, odd = 0
            for i in 0..<pairs {
                if sample[i*2] == 0 { even += 1 }
                if sample[i*2+1] == 0 { odd += 1 }
            }
            if odd*4 >= pairs*3, even == 0, try attempt(.utf16LE) { return }
            if even*4 >= pairs*3, odd == 0, try attempt(.utf16BE) { return }
        }
        if try attempt(.utf8) { return }
        for encoding in [TextEncoding.gb18030, .gbk, .big5] { _ = try attempt(encoding) }
    }

    public static func candidates(_ bytes: Data) throws -> [TextEncoding] {
        guard bytes.count <= ZIP.entryLimit else { throw BookError.limit("TXT size") }
        if let (encoding, _) = byteOrderMark(bytes) { return [encoding] }
        var options: [TextEncoding] = []
        try probe(bytes) { encoding, _ in options.append(encoding) }
        return options
    }

    public static func decode(_ bytes: Data, encoding selected: TextEncoding? = nil) throws -> DecodedText {
        try Task.checkCancellation()
        guard bytes.count <= ZIP.entryLimit else { throw BookError.limit("TXT size") }
        let bom = byteOrderMark(bytes)
        if let bom, let selected, selected != bom.0 { throw BookError.invalid("encoding conflicts with BOM") }
        let encoding: TextEncoding, text: String
        if let specified = selected ?? bom?.0 {
            let payload = bom.map { Data(bytes.dropFirst($0.1)) } ?? bytes
            guard let decoded = decodeExact(payload, specified) else { throw BookError.unsupported("TXT encoding") }
            encoding = specified
            text = decoded
        } else {
            var options: [TextEncoding] = [], first: String?, ambiguous = false
            try probe(bytes) { candidate, decoded in
                options.append(candidate)
                if let first { ambiguous = ambiguous || first != decoded }
                else { first = decoded }
            }
            guard let detected = options.first, let first else { throw BookError.unsupported("TXT encoding") }
            guard !ambiguous else {
                throw BookError.invalid("ambiguous encoding; select \(options.map(\.rawValue).joined(separator:", "))")
            }
            encoding = detected
            text = first
        }
        try Task.checkCancellation()
        let normalized = text.utf8.contains(13)
            ? text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            : text
        return DecodedText(text: normalized, encoding: encoding)
    }
}
