import Foundation

/// The legacy authorization flags carry no policy. Check the resource itself.
public enum EmbeddedFont {
    static func validate(_ design: BookDesign?) throws {
        if let data = design?.fontData { try check(data) }
        else if design?.typography?.font == .embedded || design?.typography?.headingFont == .embedded {
            throw BookError.invalid("missing embedded font")
        }
    }
    public static func check(_ data: Data) throws {
        guard (12...16*1024*1024).contains(data.count) else { throw BookError.limit("font size") }
        let bytes = data.startIndex
        func word(_ offset: Int) -> Int { Int(data[bytes+offset]) * 256 + Int(data[bytes+offset+1]) }
        func long(_ offset: Int) -> Int { word(offset) * 65536 + word(offset+2) }
        if data.starts(with: "wOF2".utf8) {
            guard data.count > 48, long(8) == data.count, (1...4096).contains(word(12)), word(14) == 0,
                  long(16) > 0, long(16) <= 64*1024*1024, (1...data.count-48).contains(long(20))
            else { throw BookError.invalid("WOFF2 font") }
            return
        }
        let count = word(4)
        guard data.starts(with:[0,1,0,0]) || data.starts(with:"OTTO".utf8),
              (1...4096).contains(count), 12 + 16*count <= data.count else { throw BookError.invalid("font header") }
        var tables = Set<Int>()
        for index in 0..<count {
            let row = 12 + index*16
            let name = long(row), start = long(row+8), length = long(row+12)
            guard tables.insert(name).inserted, start >= 12+count*16, start+length <= data.count else {
                throw BookError.invalid("font table")
            }
            if name == 0x4F532F32 { // OS/2.fsType, restricted or bitmap-only embedding
                guard length >= 10, word(start+8) & 0x0202 == 0 else { throw BookError.unsupported("font embedding restricted") }
            }
            if name == 0x6d617870 {
                guard length >= 6, word(start+4) > 0 else { throw BookError.invalid("font glyphs") }
            }
        }
        guard tables.isSuperset(of: [0x636d6170,0x68656164,0x6d617870]) else { throw BookError.invalid("font tables") }
    }
}
