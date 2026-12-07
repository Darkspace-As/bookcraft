import Foundation

/// Read-only EPUB snapshot: archive bytes may be mapped from a private file;
/// only chapter headings and paths are retained, never all uncompressed resources.
public struct IndexedPublication:Sendable{
    let archive:ZIP.ArchiveIndex
    let metadata:Book
    public let wordCount:Int,characterCount:Int
    public var title:String{metadata.title}
    public var author:String{metadata.author}
    public var details:BookDetails?{metadata.details}
    public var documentCount:Int{metadata.documentPaths.count}
    public var documentPaths:[String]{metadata.documentPaths}
    public var navigation:[NavigationEntry]{metadata.navigation}
    public var resourcePaths:[String]{archive.entries.filter{!$0.value.directory}.keys.sorted()}
    public func chapterTitle(_ index:Int)->String{metadata.chapters.indices.contains(index) ? metadata.chapters[index].title:""}
    public func resourceSize(at path:String)->Int?{guard let entry=archive.entries[path],!entry.directory else{return nil};return entry.size}
    public func resourceData(at path:String,limit:Int=32*1024*1024)throws->Data?{try archive.resource(path,limit:limit)}
    public static func open(_ file:URL,verifyAll:Bool=true)throws->Self{
        try build(ZIP.index(file:file),title:file.deletingPathExtension().lastPathComponent,verifyAll:verifyAll)
    }
    static func build(_ archive:ZIP.ArchiveIndex,title:String,verifyAll:Bool)throws->Self{
        if verifyAll{try archive.verifyAll()}
        let scanned=try BookEngine.scanEPUB(title:title,read:{try archive.resource($0)},exists:{archive.entries[$0]?.directory==false},retainText:false)
        return Self(archive:archive,metadata:scanned.book,wordCount:scanned.wordCount,characterCount:scanned.characterCount)
    }
    public func chapter(_ index:Int)throws->Chapter{
        guard documentPaths.indices.contains(index),let data=try archive.resource(documentPaths[index])else{throw BookError.invalid("document index")}
        let root=try XMLReader.parse(data,file:documentPaths[index])
        guard let body=root.all("body").first else{throw BookError.invalid("XHTML body")}
        return Chapter(title:chapterTitle(index),text:body.plain)
    }
    public func outline()throws->PublicationOutline{
        try PublicationOutline.build(metadata,read:{try archive.resource($0)},size:{resourceSize(at:$0)})
    }
    public func previewHTML(page:Int,design:BookDesign?,anchor:String?=nil)throws->String{
        let c=try chapter(page)
        return try PreviewRenderer.html(book:metadata,page:page,design:design,anchor:anchor,chapter:c,read:{path,limit in
            guard let size=resourceSize(at:path),size<=limit else{return nil}
            return try archive.resource(path,limit:limit)
        },validateLinkTargets:false)
    }
    public func destination(_ url:URL)->PreviewDestination?{
        PreviewRenderer.destination(url,book:metadata,read:{path,limit in
            guard let size=resourceSize(at:path),size<=limit else{return nil}
            return try archive.resource(path,limit:limit)
        })
    }
    /// Explicit fallback for existing structural editors. Do not use for a reader page.
    public func materialize()throws->Book{try BookEngine.parse(archive.data,format:.epub,title:title)}
}
