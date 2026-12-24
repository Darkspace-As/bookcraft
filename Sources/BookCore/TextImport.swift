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
    public static func candidates(_ bytes: Data) throws -> [TextEncoding] {
        guard bytes.count<=ZIP.entryLimit else { throw BookError.limit("TXT size") }
        if bytes.starts(with:[0xef,0xbb,0xbf]) { return [.utf8] }
        if bytes.starts(with:[0xff,0xfe]) { return [.utf16LE] }
        if bytes.starts(with:[0xfe,0xff]) { return [.utf16BE] }
        // BOM-less UTF-16 is inferred only from a strong alternating zero-byte signal.
        // Chinese-only ambiguous data still requires explicit selection.
        if bytes.count>=8,bytes.count%2==0 {
            let sample=Array(bytes.prefix(4096)),pairs=sample.count/2
            var even=0,odd=0;for i in 0..<pairs {if sample[i*2]==0 {even+=1};if sample[i*2+1]==0 {odd+=1}}
            if odd*4>=pairs*3,even==0,decodeExact(bytes,.utf16LE) != nil {return [.utf16LE]}
            if even*4>=pairs*3,odd==0,decodeExact(bytes,.utf16BE) != nil {return [.utf16BE]}
        }
        if decodeExact(bytes,.utf8) != nil { return [.utf8] }
        return [.gb18030,.gbk,.big5].filter { decodeExact(bytes,$0) != nil }
    }
    public static func decode(_ bytes: Data, encoding selected: TextEncoding? = nil) throws -> DecodedText {
        let options=try candidates(bytes)
        let bom: (TextEncoding,Int)? = bytes.starts(with:[0xef,0xbb,0xbf]) ? (.utf8,3) : bytes.starts(with:[0xff,0xfe]) ? (.utf16LE,2) : bytes.starts(with:[0xfe,0xff]) ? (.utf16BE,2) : nil
        if let bom, let selected, selected != bom.0 { throw BookError.invalid("encoding conflicts with BOM") }
        let payload=Data(bytes.dropFirst(bom?.1 ?? 0))
        guard let encoding=selected ?? options.first, let text=decodeExact(payload,encoding) else { throw BookError.unsupported("TXT encoding") }
        if selected==nil, bom==nil, options.contains(where:{ decodeExact(payload,$0) != text }) { throw BookError.invalid("ambiguous encoding; select \(options.map(\.rawValue).joined(separator:", "))") }
        return DecodedText(text:text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n"),encoding:encoding)
    }
}
