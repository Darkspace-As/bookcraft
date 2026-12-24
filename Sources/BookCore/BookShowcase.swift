import Foundation

/// Shared original sample, including real links, notes and a small original landscape.
public enum BookShowcase {
    public static let title="山海之间", author="书匠示例"
    static let landscape=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAANgAAABgCAYAAAB/ubz1AAAAAXNSR0IArs4c6QAAAARnQU1BAACxjwv8YQUAAAAJcEhZcwAADsMAAA7DAcdvqGQAAAMESURBVHhe7dPRbRUxEEDRdEQpaSA9pR4kWqAESqAGEEiRkqtkn7074x3b9+P8IOWtmZn79PvX9z+ScjzxHyTFMTApkYFJiQxMSmRgUiIDkxIZmJTIwKREBiYlMjApkYFJiQxMSmRgUiIDkxIZmIb5+fLSjH87KwNTOsbTg781GwNTKgZzBn9zJgamFIwkAr8xAwNTOIYRid+qzsAUjlFE4reqMzCFYhAZ+M3KDExhGEImfrsqA1MYRpCJ367KwBSCAYzAN1RkYArB4x+Bb6jIwBSCxz8C31CRgSkEj38EvqEiA1MIHv8IfENFBqbLePij8B0VGZhC8PhH4BsqMjCF4PGPwDdUZGAKweMfgW+oyMAUgsc/At9QkYEpBI9/BL6hIgNTGAaQid+uysAUhhFk4rerMjCFYggZ+M3KDEzhGEQkfqs6A1M4RhGJ36rOwJSCYUTgN2awfGCvP15L4jtXxUjO4G/OZPrAeLir4P9zZgymB39rNtMExgPcFecyE8ZzhH87q5KB8ah0jPNTHbcHxmNRDM5Z97glMB6DcnH+GmdIYFy47sX9KE9aYFyqauLeFCs0MC5Pc+E+dd3lwLgkrYF71jmnA+NCtCbuXX26AuPwtRfegx5rCoyD1t54H/raYWAcrPQe7+XNt+fn8vjmLJ8GxkFKxINdCXu44kNgHKLE49sZ42nxPzAOVfvhMakdo/oQGAetPfBIFMfANsQj0BgGtjAuW+MZ2EK4XN3PwCbHhaoWA5sUF6maDGwiXJ7qM7AJcGmah4EVxmVpPgZWDBekuRlYEVyM1mBgN+NCtBYDuxGXofUY2A24BK3LwAbi8LU+AxuEg9ceDCwZB669GFgiDlv7MbAEHLL2ZWDBOGDtzcACcbiSgQXhYKV/DCwAhyq9MbCLOFDpPQO7gMOUyMBO4iClzxjYCRyi9BUD68QBSkcMrBMHKB0xsA4cnvSIgTXi4KQWBtaIg5NaGFgDDk1qZWANODSplYE9wIFJPQzsAQ5M6mFgBzgsqZeBHeCwpF5/ASpqZwEocH/HAAAAAElFTkSuQmCC")!
    public static func sample() throws -> Data {
        let chapters = [
            Chapter(title:"第一卷 远山",text:"第一卷 远山\n沿着山脊，寻找海风的来路。"),
            Chapter(title:"第一章 山口",text:"第一章 山口\n风沿着草坡走来，带着一点咸味。指北针上的 N 指向云层，地图上标着 12 km 的小路在这里转弯。\n我把那张地图展开，又仔细看了一遍。",volume:"第一卷 远山"),
            Chapter(title:"第二章 渡口",text:"第二章 渡口\n夜里，岸边亮起了第一盏灯。",volume:"第一卷 远山")
        ]
        let book=Book(title:title,author:author,chapters:chapters,format:.txt,source:Data(),resources:[:])
        var template=Template();template.semanticTags=true
        var f=try ZIP.read(BookEngine.export(book,as:.epub,template:template))
        func insert(_ path:String,_ markup:String,before end:String)throws {
            guard let bytes=f[path],let xml=String(data:bytes,encoding:.utf8),xml.contains(end) else {throw BookError.invalid("sample")}
            f[path]=Data(xml.replacingOccurrences(of:end,with:markup+end).utf8)
        }
        f["EPUB/hills.png"]=landscape
        try insert("EPUB/book.opf",#"<item id="hills" href="hills.png" media-type="image/png"/>"#,before:"</manifest>")
        try insert("EPUB/c2.xhtml","""
        <blockquote>向海的路，要从山口走起。</blockquote>
        <div class="poem">山风掀开纸页，<br/>潮水写下一行。</div><hr/>
        <figure><img alt="夕阳落在两座青山之间" src="hills.png"/><figcaption>图一　向晚的山谷</figcaption></figure>
        <p>在垭口<a role="doc-noteref" id="ref" href="c3.xhtml#note">[1]</a>，能听到海浪。</p>
        <aside class="comment">章评　山与海在这里相遇。</aside>
        """,before:"</body>")
        try insert("EPUB/c3.xhtml","""
        <aside id="note" role="doc-footnote">[1] 垭口指山脊间较低的地方。<a role="doc-backlink" href="c2.xhtml#ref">返回正文</a></aside>
        """,before:"</body>")
        return try ZIP.write((["mimetype"]+f.keys.filter{$0 != "mimetype"}.sorted()).map{($0,f[$0]!)})
    }

    static let original=Result {try BookEngine.parse(sample(),format:.epub)}
    public static func quick(_ style:Typography,volume:Bool=false,notes:Bool=false, font:Data?=nil)throws->String {
        var design=BookDesign();design.typography=style;design.fontData=font
        return try PreviewRenderer.html(book:original.get(),page:volume ? 0:notes ? 2:1,design:design)
    }
    public static func thumbnail(_ edition:Edition)throws->String {
        var jacket=edition.jacket
        jacket.blocks?.removeAll{$0.kind == .cover}
        // Let WebKit lay out the jacket at reading width without enlarging the List row.
        return try FrontPageRenderer.preview(jacket,context:.init(title:title,author:author))
            .replacingOccurrences(of:"width=device-width,initial-scale=1",with:"width=270,initial-scale=0.34")
    }
}

public struct TemplateProof:Sendable {
    public let original:ProjectDraft, draft:ProjectDraft, publication:IndexedPublication
    public let warnings:[String]
}

extension ProjectDraft {
    public func matches(_ other:ProjectDraft)->Bool {
        guard id==other.id,revision==other.revision else{return false}
        do {return try SmartRefinement.digest(self)==SmartRefinement.digest(other)}catch{return false}
    }
}

extension ProjectStore {
    public func proof(_ template:TemplateRevision?,book:ProjectDraft?,before:Bool=false)throws->TemplateProof {
        let lease=try PreviewArchiveLease(prefix:"bookcraft-style-")
        let base:ProjectDraft, store:ProjectStore
        if let book {base=book;store=self}
        else {
            let file=lease.directory.appendingPathComponent(BookShowcase.title+".epub")
            try BookShowcase.sample().write(to:file)
            store=ProjectStore(root:lease.directory.appendingPathComponent("projects"))
            base=try store.importFile(file)
        }
        if !before,let template {
            let (change,ready)=try TemplateEngine.prepare(template,for:base,store:store) {
                try store.prepareEPUB($0,lease:lease)
            }
            return TemplateProof(original:base,draft:change.draft,publication:ready.publication,warnings:change.warnings)
        }
        try Task.checkCancellation()
        let ready=try store.prepareEPUB(base,lease:lease)
        return TemplateProof(original:base,draft:base,publication:ready.publication,warnings:[])
    }
}
