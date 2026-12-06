import Foundation
import CZlib

public enum BookError: Error, Equatable, Sendable {
    case invalid(String), unsupported(String), limit(String), conflict, lossyConversion
}

// Small, bounded ZIP32/OCF adapter. Compression and CRC are delegated to system zlib.
struct ZIP {
    static let entryLimit = 32 * 1024 * 1024
    static let totalLimit = 128 * 1024 * 1024
    static let countLimit = 10_000
    static func safe(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\\") && !path.contains(":") && !path.contains("\0") && !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
    }
    static func crc(_ data: Data) -> UInt32 {
        data.withUnsafeBytes { UInt32(crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(data.count))) }
    }
    static func inflateRaw(_ data: Data, size: Int) throws -> Data {
        var output = Data(count: max(1, size)); var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw BookError.invalid("inflate init") }
        defer { inflateEnd(&stream) }
        let status = data.withUnsafeBytes { src in
            output.withUnsafeMutableBytes { dst in
                stream.next_in = UnsafeMutablePointer(mutating: src.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = uInt(data.count)
                stream.next_out = dst.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = uInt(max(1, size))
                return CZlib.inflate(&stream, Z_FINISH)
            }
        }
        guard status == Z_STREAM_END, stream.total_out == size, stream.total_in == data.count else { throw BookError.invalid("deflate size") }
        return Data(output.prefix(size))
    }
    static func read(_ input: Data) throws -> [String: Data] {
        let data = Data(input) // normalize a sliced Data value to zero-based offsets
        guard data.count >= 22, data.count <= totalLimit else { throw BookError.limit("ZIP size") }
        func n(_ offset: Int, _ width: Int) throws -> Int {
            guard offset >= 0, width <= data.count, offset <= data.count-width else { throw BookError.invalid("ZIP bounds") }
            return (0..<width).reduce(0) { $0 | Int(data[offset+$1]) << ($1*8) }
        }
        func bytes(_ offset: Int, _ count: Int) throws -> Data {
            guard offset >= 0, count >= 0, count <= data.count, offset <= data.count-count else { throw BookError.invalid("ZIP bounds") }
            return data.subdata(in: offset..<offset+count)
        }
        var end: Int?; for i in stride(from: data.count-22, through: max(0,data.count-65_557), by: -1) {
            if try n(i,4) == 0x06054b50, try i+22+n(i+20,2) == data.count { end=i; break }
        }
        guard let e=end, try n(e+4,2)==0, try n(e+6,2)==0, try n(e+8,2)==n(e+10,2) else { throw BookError.unsupported("ZIP directory") }
        let count=try n(e+10,2), length=try n(e+12,4), start=try n(e+16,4)
        guard count <= countLimit, start+length==e else { throw BookError.limit("ZIP directory") }
        var cursor=start, total=0, result=[String:Data](), seen=Set<String>(), ranges=[Range<Int>]()
        for _ in 0..<count {
            guard cursor+46<=e, try n(cursor,4)==0x02014b50 else { throw BookError.invalid("central header") }
            let flags=try n(cursor+8,2), method=try n(cursor+10,2), checksum=try n(cursor+16,4), compressed=try n(cursor+20,4), size=try n(cursor+24,4)
            let nameLen=try n(cursor+28,2), extra=try n(cursor+30,2), comment=try n(cursor+32,2), local=try n(cursor+42,4), mode=try n(cursor+38,4)>>16
            guard flags & ~0x080e == 0, method==0 || method==8, try n(cursor+34,2)==0, mode & 0xf000 != 0xa000 else { throw BookError.unsupported("ZIP flags/method/link") }
            guard cursor+46+nameLen+extra+comment<=e, let name=String(data:try bytes(cursor+46,nameLen),encoding:.utf8) else { throw BookError.invalid("ZIP name") }
            cursor += 46+nameLen+extra+comment
            let directory=name.hasSuffix("/"), path=directory ? String(name.dropLast()) : name
            guard safe(path), seen.insert(path).inserted, size<=entryLimit, compressed<=entryLimit, total+size<=totalLimit else { throw BookError.limit("ZIP path/size/duplicate") }
            guard local+30<=start, try n(local,4)==0x04034b50, try n(local+6,2)==flags, try n(local+8,2)==method else { throw BookError.invalid("local header") }
            let ln=try n(local+26,2), le=try n(local+28,2), offset=local+30+ln+le
            guard try bytes(local+30,ln)==Data(name.utf8), offset+compressed<=start else { throw BookError.invalid("ZIP local name/size") }
            if flags & 8 == 0 { guard try n(local+14,4)==checksum, try n(local+18,4)==compressed, try n(local+22,4)==size else { throw BookError.invalid("local size/CRC") } }
            ranges.append(local..<offset+compressed)
            let raw=try bytes(offset,compressed), value=method==0 ? raw : try inflateRaw(raw,size:size)
            guard value.count==size, crc(value)==UInt32(checksum) else { throw BookError.invalid("ZIP CRC/size") }
            if !directory { result[path]=value } else if size != 0 { throw BookError.invalid("directory data") }
            total += size
        }
        guard cursor==e else { throw BookError.invalid("central length") }
        ranges.sort { $0.lowerBound<$1.lowerBound }; for (a,b) in zip(ranges,ranges.dropFirst()) where a.overlaps(b) { throw BookError.invalid("overlapping ZIP entries") }
        return result
    }
    static func write(_ entries: [(String,Data)]) throws -> Data {
        guard entries.count<=countLimit else { throw BookError.limit("ZIP entries") }
        var data=Data(), directory=Data(), seen=Set<String>(), total=0
        func add(_ value: Int,_ width: Int,to target: inout Data) { for i in 0..<width { target.append(UInt8(truncatingIfNeeded:value>>(8*i))) } }
        for (name,body) in entries {
            let path=Data(name.utf8), size=body.count, offset=data.count, checksum=Int(crc(body))
            guard safe(name), seen.insert(name).inserted, path.count<=65535, size<=entryLimit, total+size<=totalLimit else { throw BookError.limit("ZIP output") }
            total += size
            for (v,w) in [(0x04034b50,4),(20,2),(0x800,2),(0,2),(0,2),(33,2),(checksum,4),(size,4),(size,4),(path.count,2),(0,2)] { add(v,w,to:&data) }
            data.append(path); data.append(body)
            for (v,w) in [(0x02014b50,4),(20,2),(20,2),(0x800,2),(0,2),(0,2),(33,2),(checksum,4),(size,4),(size,4),(path.count,2),(0,2),(0,2),(0,2),(0,2),(0,4),(offset,4)] { add(v,w,to:&directory) }
            directory.append(path)
        }
        let offset=data.count; data.append(directory)
        for (v,w) in [(0x06054b50,4),(0,2),(0,2),(entries.count,2),(entries.count,2),(directory.count,4),(offset,4),(0,2)] { add(v,w,to:&data) }
        guard data.count<=totalLimit else { throw BookError.limit("ZIP output bytes") }; return data
    }
}
