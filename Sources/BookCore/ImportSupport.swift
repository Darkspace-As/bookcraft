import Foundation

public enum ImportFileAccess {
    /// Copy provider files into private storage without retaining the whole source in memory.
    /// The destination must not exist; failure never publishes a partial input snapshot.
    @discardableResult public static func copy(_ source:URL,to destination:URL,limit:Int=128*1024*1024)throws->Int{
        #if os(iOS)
        if source.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(URL(fileURLWithPath:NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path+"/"){
            return try copyLocal(source,to:destination,limit:limit)
        }
        #endif
        #if os(iOS) || os(macOS)
        let scoped=source.startAccessingSecurityScopedResource()
        defer{if scoped{source.stopAccessingSecurityScopedResource()}}
        var failure:NSError?,result:Result<Int,Error>?
        NSFileCoordinator(filePresenter:nil).coordinate(readingItemAt:source,options:[],error:&failure){resolved in
            result=Result{try copyLocal(resolved,to:destination,limit:limit)}
        }
        if let result{return try result.get()}
        if let failure{throw failure}
        throw BookError.invalid("file provider did not return a readable file")
        #else
        return try copyLocal(source,to:destination,limit:limit)
        #endif
    }
    static func copyLocal(_ source:URL,to destination:URL,limit:Int)throws->Int{
        try Task.checkCancellation()
        let info=try source.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
        guard limit>=0,info.isRegularFile==true,let size=info.fileSize,size>=0,size<=limit else{throw BookError.limit("input snapshot")}
        let input=try FileHandle(forReadingFrom:source);defer{try? input.close()}
        var total=0
        try AtomicOutput.write(to:destination){output in
            while let bytes=try input.read(upToCount:min(1024*1024,limit-total+1)),!bytes.isEmpty{
                try Task.checkCancellation()
                guard bytes.count<=limit-total else{throw BookError.limit("input snapshot")}
                try output.write(contentsOf:bytes);total+=bytes.count
            }
            guard total==size else{throw BookError.invalid("input size changed during copy")}
            try Task.checkCancellation()
        }
        return total
    }
    public static func read(_ url:URL,limit:Int=128*1024*1024)throws->Data {
        #if os(iOS)
        // Copies from UIDocumentPicker(asCopy: true) and our own inbox are already local.
        if url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(URL(fileURLWithPath:NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path+"/"){
            return try AutomationQueue.readBounded(url,limit:limit)
        }
        #endif
        #if os(iOS) || os(macOS)
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        var failure:NSError?,result:Result<Data,Error>?
        NSFileCoordinator(filePresenter:nil).coordinate(readingItemAt:url,options:[],error:&failure){resolved in
            result=Result{try AutomationQueue.readBounded(resolved,limit:limit)}
        }
        if let result{return try result.get()}
        if let failure{throw failure}
        throw BookError.invalid("file provider did not return a readable file")
        #else
        return try AutomationQueue.readBounded(url,limit:limit)
        #endif
    }
}
public struct BookDetails:Codable,Sendable,Equatable {
    public var sourceWords:String?
    public var subtitle:String?,sourceURL:String?,updated:String?,platformID:String?,isbn:String?,asin:String?
    public var tags="",characters="",synopsis="",review="",translator="",publisher="",published="",series="",status="",language=""
    public var category:String? = nil,listedDate:String? = nil,serialStatus:String? = nil,sourceName:String? = nil
    public var bookID:String? = nil,ratingCount:String? = nil,reviewCount:String? = nil,approvalRate:String? = nil
    public var sourceRating:String? = nil
    public var rating=0
    public init(){}
    public var rows:[(String,String)] {
        let source:[(String,String)] = [
            ("来源字数",sourceWords ?? ""),("副标题",subtitle ?? ""),("来源链接",sourceURL ?? ""),("内容更新",updated ?? ""),("平台 ID",platformID ?? ""),("ISBN",isbn ?? ""),("ASIN",asin ?? ""),
            ("书籍 ID",bookID ?? ""),
            ("评价人数",ratingCount ?? ""),
            ("评价记录数",reviewCount ?? ""),
            ("好评率",approvalRate ?? ""),
            ("类型",category ?? ""),
            ("上架日期",listedDate ?? ""),
            ("连载状态",serialStatus ?? ""),
            ("来源",sourceName ?? "")
        ]
        let descriptive:[(String,String)] = [
            ("标签",tags),("角色",characters),("简介",synopsis),("书评",review),
            ("译者",translator),("出版社",publisher),("出版时间",published),
            ("系列",series),("阅读状态",status),("语言",language),
            ("评分",sourceRating ?? (rating==0 ? "":"\(rating)/5"))
        ]
        return (source + descriptive).filter{!$0.1.isEmpty}
    }
    public mutating func fillMissing(from source:Self){
        let text:[WritableKeyPath<Self,String>]=[\.tags,\.characters,\.synopsis,\.review,\.translator,\.publisher,\.published,\.series,\.status,\.language]
        let optional:[WritableKeyPath<Self,String?>]=[\.subtitle,\.sourceURL,\.updated,\.platformID,\.isbn,\.asin,\.sourceWords,\.category,\.listedDate,\.serialStatus,\.sourceName,\.bookID,\.ratingCount,\.reviewCount,\.approvalRate,\.sourceRating]
        for key in text where self[keyPath:key].trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{self[keyPath:key]=source[keyPath:key]}
        for key in optional where (self[keyPath:key] ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty{self[keyPath:key]=source[keyPath:key]}
    }
    func validate()throws {
        guard (0...5).contains(rating),rows.allSatisfy({$0.1.utf8.count<=65536}) else{throw BookError.limit("book details")}
    }
}
public enum LocalAssetKind:String,Codable,CaseIterable,Sendable {
    case image,font,css,other
    public var label:String {switch self{case .image:"图片";case .font:"字体";case .css:"CSS 样式";case .other:"其他文件"}}
    static func identify(_ ext:String)->Self {
        switch ext.lowercased(){case "png","jpg","jpeg","webp","gif","svg","heic":.image;case "ttf","otf","woff","woff2","ttc":.font;case "css":.css;default:.other}
    }
}
public struct LocalAsset:Codable,Identifiable,Sendable {
    public let id:UUID,name:String,kind:LocalAssetKind,size:Int
}
public struct LocalAssetStore:Sendable {
    public let root:URL
    public init(root:URL){self.root=root}
    private func folder(_ id:UUID)->URL{root.appendingPathComponent(id.uuidString,isDirectory:true)}
    public func list()throws->[LocalAsset] {
        let fm=FileManager.default
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        return try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil).compactMap{url in
            guard let id=UUID(uuidString:url.lastPathComponent) else{return nil}
            let a=try JSONDecoder().decode(LocalAsset.self,from:AutomationQueue.readBounded(url.appendingPathComponent("asset.json"),limit:8192))
            guard a.id==id,AutomationQueue.safeName(a.name),a.size>=0,a.size<=16*1024*1024,fm.fileExists(atPath:try file(a).path) else{throw BookError.invalid("local asset")}
            return a
        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
    }
    public func file(_ a:LocalAsset)throws->URL {
        guard AutomationQueue.safeName(a.name) else{throw BookError.invalid("asset filename")}
        return folder(a.id).appendingPathComponent("data").appendingPathComponent(a.name)
    }
    public func bytes(_ a:LocalAsset)throws->Data{try AutomationQueue.readBounded(file(a),limit:16*1024*1024)}
    public func add(_ url:URL)throws->LocalAsset {
        try add(name:url.lastPathComponent,data:ImportFileAccess.read(url,limit:16*1024*1024))
    }
    public func add(name:String,data:Data)throws->LocalAsset {
        guard AutomationQueue.safeName(name),data.count<=16*1024*1024 else{throw BookError.limit("asset name or size")}
        let existing=try list()
        guard existing.count<500,existing.reduce(data.count,{$0+$1.size})<=256*1024*1024 else{throw BookError.limit("asset library")}
        let a=LocalAsset(id:UUID(),name:name,kind:LocalAssetKind.identify((name as NSString).pathExtension),size:data.count)
        let fm=FileManager.default,dir=folder(a.id)
        do{let target=try file(a);try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true);try data.write(to:target,options:.withoutOverwriting);try JSONEncoder().encode(a).write(to:dir.appendingPathComponent("asset.json"),options:.atomic);return a}
        catch{try? fm.removeItem(at:dir);throw error}
    }
    public func remove(_ a:LocalAsset)throws{guard try list().contains(where:{$0.id==a.id}) else{throw BookError.invalid("asset not found")};try FileManager.default.removeItem(at:folder(a.id))}
}
