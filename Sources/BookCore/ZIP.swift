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
        try inflate(data, size: size, windowBits: -MAX_WBITS)
    }
    // Some archived HTML responses retain the original gzip envelope.
    // Never allocate from the untrusted trailer before enforcing the cap.
    static func inflateGzip(_ data: Data, limit: Int) throws -> Data {
        guard data.count >= 18, data.count <= limit, data.starts(with: [0x1f, 0x8b, 8]) else {
            throw BookError.invalid("gzip")
        }
        let size = data.suffix(4).reversed().reduce(0) { ($0 << 8) | Int($1) }
        guard size <= limit else { throw BookError.limit("gzip") }
        return try inflate(data, size: size, windowBits: MAX_WBITS + 16)
    }
    private static func inflate(_ data: Data, size: Int, windowBits: Int32) throws -> Data {
        var output = Data(count: max(1, size)); var stream = z_stream()
        guard inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw BookError.invalid("inflate init") }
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
    static func deflateRaw(_ data:Data) throws -> Data {
        var stream=z_stream()
        guard deflateInit2_(&stream,Z_DEFAULT_COMPRESSION,Z_DEFLATED,-MAX_WBITS,8,Z_DEFAULT_STRATEGY,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size))==Z_OK else {throw BookError.invalid("deflate init")}
        defer {deflateEnd(&stream)}
        let capacity=Int(deflateBound(&stream,uLong(data.count)));var output=Data(count:capacity)
        let status=data.withUnsafeBytes {src in output.withUnsafeMutableBytes {dst in
            stream.next_in=UnsafeMutablePointer(mutating:src.bindMemory(to:UInt8.self).baseAddress);stream.avail_in=uInt(data.count)
            stream.next_out=dst.bindMemory(to:UInt8.self).baseAddress;stream.avail_out=uInt(capacity)
            return CZlib.deflate(&stream,Z_FINISH)
        }}
        guard status==Z_STREAM_END,stream.total_in==data.count else {throw BookError.invalid("deflate output")};return Data(output.prefix(Int(stream.total_out)))
    }
    struct IndexedEntry:Sendable {
        let offset:Int,compressed:Int,size:Int,method:Int,checksum:UInt32,directory:Bool
    }
    /// Validates all headers and resource budgets before any selective decompression.
    /// Payload CRC is verified when read; full import still validates every payload.
    struct ArchiveIndex:Sendable {
        let data:Data,entries:[String:IndexedEntry]
        func resource(_ path:String,limit:Int=ZIP.entryLimit)throws->Data?{
            guard let e=entries[path],!e.directory else{return nil}
            guard e.size<=limit else{throw BookError.limit("ZIP selected resource")}
            return try decode(e)
        }
        func verifyAll()throws{
            for e in entries.values{try Task.checkCancellation();_=try decode(e)}
        }
        func decode(_ e:IndexedEntry)throws->Data{
            let raw=data.subdata(in:e.offset..<e.offset+e.compressed)
            let value=e.method==0 ? raw:try ZIP.inflateRaw(raw,size:e.size)
            guard value.count==e.size,ZIP.crc(value)==e.checksum else{throw BookError.invalid("ZIP CRC/size")}
            return value
        }
    }
    static func index(file:URL)throws->ArchiveIndex{
        let info=try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard info.isRegularFile==true,let size=info.fileSize,size<=totalLimit else{throw BookError.limit("ZIP file size")}
        return try index(Data(contentsOf:file,options:.mappedIfSafe))
    }
    static func read(_ input:Data)throws->[String:Data]{
        let archive=try index(input);var result=[String:Data]()
        for (path,e) in archive.entries {
            try Task.checkCancellation()
            let bytes=try archive.decode(e)
            if !e.directory{result[path]=bytes}
        }
        return result
    }
    static func index(_ input:Data)throws->ArchiveIndex {
        let data=input.startIndex==0 ? input:Data(input)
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
        var cursor=start, total=0, entries=[String:IndexedEntry](), seen=Set<String>(), ranges=[Range<Int>]()
        for _ in 0..<count {
            try Task.checkCancellation()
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
            var endOfEntry=offset+compressed
            if flags & 8 != 0 {
                // A descriptor is mandatory when bit 3 is set; match the central directory.
                let d=endOfEntry
                func matches(_ p:Int)throws->Bool {guard p+12<=start else{return false};return try n(p,4)==checksum && n(p+4,4)==compressed && n(p+8,4)==size}
                if d+16<=start,try n(d,4)==0x08074b50,try matches(d+4) {endOfEntry=d+16}
                else if try matches(d) {endOfEntry=d+12}
                else {throw BookError.invalid("ZIP data descriptor")}
            }
            ranges.append(local..<endOfEntry)
            guard !directory || size==0 else{throw BookError.invalid("directory data")}
            guard method != 0 || size==compressed else{throw BookError.invalid("ZIP stored size")}
            entries[path]=IndexedEntry(offset:offset,compressed:compressed,size:size,method:method,checksum:UInt32(checksum),directory:directory)
            total += size
        }
        guard cursor==e else { throw BookError.invalid("central length") }
        ranges.sort { $0.lowerBound<$1.lowerBound }; for (a,b) in zip(ranges,ranges.dropFirst()) where a.overlaps(b) { throw BookError.invalid("overlapping ZIP entries") }
        return ArchiveIndex(data:data,entries:entries)
    }
    // Shared ZIP encoder for memory and disk sinks. Lazy providers retain
    // only one uncompressed entry and its compressed payload at a time.
    static func write(_ entries: [(String,Data)]) throws -> Data {
        try write(count:entries.count,entry:{entries[$0]})
    }
    static func write(count:Int,entry:(Int)throws->(String,Data))throws->Data{
        var output=Data()
        try write(count:count,entry:entry,emit:{output.append($0)})
        return output
    }
    static func writeFile(to destination:URL,count:Int,entry:(Int)throws->(String,Data)) throws {
        try AtomicOutput.write(to:destination) { handle in
            try write(count:count,entry:entry,emit:{try handle.write(contentsOf:$0)})
        }
    }
    private static func write(count:Int,entry:(Int)throws->(String,Data),emit:(Data)throws->Void) throws {
        guard (0...countLimit).contains(count) else {throw BookError.limit("ZIP entries")}
        var directory=Data(),seen=Set<String>(),total=0,offset=0
        func add(_ value:Int,_ width:Int,to target:inout Data) {for i in 0..<width{target.append(UInt8(truncatingIfNeeded:value>>(8*i)))}}
        func send(_ bytes:Data)throws {guard bytes.count<=totalLimit-offset else{throw BookError.limit("ZIP output bytes")};try emit(bytes);offset+=bytes.count}
        for index in 0..<count {
            try Task.checkCancellation()
            let (name,body)=try entry(index),path=Data(name.utf8),size=body.count,start=offset
            guard safe(name),seen.insert(name).inserted,path.count<=65535,size<=entryLimit,total+size<=totalLimit else{throw BookError.limit("ZIP output")}
            total+=size;let checksum=Int(crc(body)),deflated=name != "mimetype" && size>=128 ? try deflateRaw(body):body
            let method=deflated.count<size ? 8:0,payload=method==8 ? deflated:body
            var header=Data()
            for (v,w) in [(0x04034b50,4),(20,2),(0x800,2),(method,2),(0,2),(33,2),(checksum,4),(payload.count,4),(size,4),(path.count,2),(0,2)]{add(v,w,to:&header)}
            header.append(path);try send(header);try send(payload)
            guard directory.count+46+path.count<=totalLimit-offset else{throw BookError.limit("ZIP directory bytes")}
            for (v,w) in [(0x02014b50,4),(20,2),(20,2),(0x800,2),(method,2),(0,2),(33,2),(checksum,4),(payload.count,4),(size,4),(path.count,2),(0,2),(0,2),(0,2),(0,2),(0,4),(start,4)]{add(v,w,to:&directory)}
            directory.append(path)
        }
        let start=offset,length=directory.count;try send(directory);var end=Data()
        for (v,w) in [(0x06054b50,4),(0,2),(0,2),(count,2),(count,2),(length,4),(start,4),(0,2)]{add(v,w,to:&end)}
        try send(end)
    }
}

// No-overwrite file output shared by TXT and ZIP; publish only after close.
enum AtomicOutput {
    static func write(to destination:URL,body:(FileHandle)throws->Void)throws {
        let fm=FileManager.default
        guard !fm.fileExists(atPath:destination.path) else{throw BookError.conflict}
        let temp=destination.deletingLastPathComponent().appendingPathComponent(".bookcraft-"+UUID().uuidString+".tmp")
        try Data().write(to:temp,options:.withoutOverwriting)
        defer{try? fm.removeItem(at:temp)}
        let handle=try FileHandle(forWritingTo:temp)
        do{try body(handle);try handle.synchronize();try handle.close()}
        catch{try? handle.close();throw error}
        try fm.moveItem(at:temp,to:destination)
    }
}
