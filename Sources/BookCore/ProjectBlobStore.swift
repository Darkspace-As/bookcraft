import Foundation

/// Process-local recursive locks shared by ProjectStore instances. Independent projects
/// do not share a transaction lock. Frozen jobs have separate roots.
final class ProjectLocks:@unchecked Sendable{
    static let shared=ProjectLocks()
    private let guardLock=NSLock()
    private var entries=[String:NSRecursiveLock]()
    func run<T>(root:URL,id:UUID,_ body:()throws->T)rethrows->T{
        let key=root.standardizedFileURL.resolvingSymlinksInPath().path+"/"+id.uuidString
        guardLock.lock()
        let lock=entries[key] ?? NSRecursiveLock();entries[key]=lock
        guardLock.unlock()
        lock.lock();defer{lock.unlock()}
        return try body()
    }
}

struct ProjectBlobReference:Codable,Sendable{
    let bookcraftBlob:String
    let size:Int
}
private struct DraftEnvelope:Codable{
    let schemaVersion:Int
    let draft:ProjectDraft
}
private struct DraftSchema:Decodable{let schemaVersion:Int?}

/// Tracks expanded binary size, even when a manifest repeats one content hash.
private final class BlobBudget:@unchecked Sendable{
    private let lock=NSLock()
    private var total=0
    private var refs=Set<String>()
    func add(_ size:Int,digest:String?=nil)throws{
        lock.lock();defer{lock.unlock()}
        guard (0...32*1024*1024).contains(size),size<=72*1024*1024-total else{throw BookError.limit("draft expanded assets")}
        total+=size;if let digest{refs.insert(digest)}
    }
    func result()->(Int,Set<String>){lock.lock();defer{lock.unlock()};return(total,refs)}
}

public struct ProjectStorageReport:Sendable{
    public let blobCount:Int,storedBytes:Int,reclaimedCount:Int,reclaimedBytes:Int
}

/// Private per-project CAS. The manifest is the commit point; new blobs are immutable.
/// All callers use the project transaction lock. Portable template/automation JSON stays
/// Base64, so it never contains unresolved local references.
struct ProjectBlobStore:Sendable{
    let root:URL
    static let diskLimit=256*1024*1024
    static let manifestLimit=96*1024*1024
    private var fm:FileManager{.default}
    private func valid(_ digest:String)->Bool{
        digest.utf8.count==64 && digest.utf8.allSatisfy{(48...57).contains($0)||(97...102).contains($0)}
    }
    private func url(_ digest:String)throws->URL{
        guard valid(digest)else{throw BookError.invalid("asset digest")}
        return root.appendingPathComponent(digest+".blob")
    }
    func files()throws->[(digest:String,url:URL,size:Int)]{
        guard fm.fileExists(atPath:root.path)else{return []}
        let urls=try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard urls.count<=10_000 else{throw BookError.limit("project asset entries")}
        return try urls.compactMap{file in
            let hash=file.deletingPathExtension().lastPathComponent
            guard file.pathExtension=="blob",valid(hash)else{return nil}
            let info=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard info.isRegularFile==true,info.isSymbolicLink != true,let size=info.fileSize,(0...32*1024*1024).contains(size)else{throw BookError.invalid("project asset file")}
            return(hash,file,size)
        }
    }
    func read(_ reference:ProjectBlobReference)throws->Data{
        guard (0...32*1024*1024).contains(reference.size)else{throw BookError.limit("asset reference")}
        let file=try url(reference.bookcraftBlob)
        let info=try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard info.isRegularFile==true,info.isSymbolicLink != true,info.fileSize==reference.size else{throw BookError.invalid("asset file size")}
        let data=try AutomationQueue.readBounded(file,limit:reference.size)
        guard data.count==reference.size,ContentDigest.sha256(data)==reference.bookcraftBlob else{throw BookError.invalid("asset integrity")}
        return data
    }
    func put(_ bytes:Data)throws->ProjectBlobReference{
        guard bytes.count<=32*1024*1024 else{throw BookError.limit("asset size")}
        let reference=ProjectBlobReference(bookcraftBlob:ContentDigest.sha256(bytes),size:bytes.count)
        let file=try url(reference.bookcraftBlob)
        if fm.fileExists(atPath:file.path){
            guard try read(reference)==bytes else{throw BookError.invalid("asset collision")}
            return reference
        }
        let current=try files()
        guard current.count<10_000,current.reduce(0,{$0+$1.size})+bytes.count<=Self.diskLimit else{throw BookError.limit("project asset storage; compact unused assets")}
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        try AtomicOutput.write(to:file){try $0.write(contentsOf:bytes)}
        return reference
    }
    func encode(_ draft:ProjectDraft)throws->Data{
        let budget=BlobBudget(),encoder=JSONEncoder()
        encoder.outputFormatting=[.sortedKeys]
        encoder.dataEncodingStrategy = .custom{bytes,encoder in
            try budget.add(bytes.count)
            let ref=try put(bytes);try ref.encode(to:encoder)
        }
        let result=try encoder.encode(DraftEnvelope(schemaVersion:2,draft:draft))
        guard result.count+budget.result().0<=Self.manifestLimit else{throw BookError.limit("project draft")}
        return result
    }
    static func comparisonEncoder()->JSONEncoder{
        let e=JSONEncoder();e.outputFormatting=[.sortedKeys]
        e.dataEncodingStrategy = .custom{data,encoder in
            try ProjectBlobReference(bookcraftBlob:ContentDigest.sha256(data),size:data.count).encode(to:encoder)
        }
        return e
    }
    static func schema(_ data:Data)throws->Int{try JSONDecoder().decode(DraftSchema.self,from:data).schemaVersion ?? 1}
    func decode(_ data:Data)throws->(draft:ProjectDraft,refs:Set<String>){
        let schema=try Self.schema(data)
        if schema==1{return(try JSONDecoder().decode(ProjectDraft.self,from:data),[])}
        guard schema==2 else{throw BookError.unsupported("project storage schema")}
        let budget=BlobBudget(),decoder=JSONDecoder()
        decoder.dataDecodingStrategy = .custom{decoder in
            let ref=try ProjectBlobReference(from:decoder)
            try budget.add(ref.size,digest:ref.bookcraftBlob)
            return try read(ref)
        }
        let envelope=try decoder.decode(DraftEnvelope.self,from:data),result=budget.result()
        guard data.count+result.0<=Self.manifestLimit else{throw BookError.limit("project draft")}
        return(envelope.draft,result.1)
    }
}
