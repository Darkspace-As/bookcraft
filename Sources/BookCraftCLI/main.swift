import Foundation
import BookCore
let args=Array(CommandLine.arguments.dropFirst())
func fail(_ message:String) -> Never { print(message); exit(2) }
if args.count==2,args[0]=="--inspect-index"{
    do{
        let start=Date(),p=try IndexedPublication.open(URL(fileURLWithPath:args[1]),verifyAll:true)
        let indexed=Date(),outline=try p.outline(),report=try ResourceAudit.inspect(p)
        let graph=try PublicationGraph.inspect(p)
        if p.documentCount>0{_=try p.previewHTML(page:0,design:nil);_=try p.previewHTML(page:p.documentCount-1,design:nil)}
        print("documents=\(p.documentCount) characters=\(p.characterCount) words=\(p.wordCount) resources=\(p.resourcePaths.count)")
        print("toc=\(outline.toc.count) edges=\(graph.edges.count) warnings=\(graph.warningCount) missing=\(report.missing.count)")
        print("index_seconds=\(indexed.timeIntervalSince(start)) total_seconds=\(Date().timeIntervalSince(start))")
        exit(0)
    }catch{fail("Index inspection failed: \(error)")}
}
if args.count==2,args[0]=="--catalog-benchmark",let count=Int(args[1]),(1...1000).contains(count){
    let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent("BookCraft-catalog-"+UUID().uuidString)
    do{
        try fm.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? fm.removeItem(at:root)}
        let source=root.appendingPathComponent("sample.txt");try Data("合成文本".utf8).write(to:source)
        let store=ProjectStore(root:root.appendingPathComponent("projects")),start=Date()
        for _ in 0..<count{_=try store.importFile(source)}
        let imported=Date(),inventory=try store.summaryInventory(),listed=Date()
        guard inventory.projects.count==count,inventory.unreadable.isEmpty else{fail("Catalog inventory mismatch")}
        _=try store.read(inventory.projects[0].id)
        print("projects=\(count) import_seconds=\(imported.timeIntervalSince(start)) list_seconds=\(listed.timeIntervalSince(imported)) open_seconds=\(Date().timeIntervalSince(listed))")
    }catch{fail("Catalog benchmark failed: \(error)")}
    exit(0)
}
guard args.count>=2 else { fail("Usage: bookcraft INPUT OUTPUT [--front-page] [--allow-lossy] [--encoding=utf8|gb18030|gbk|big5|utf16LE|utf16BE] [--plan=plan.json] [--confirm-changes] [--design=design.json] [--cover=cover.png] [--font=font.otf --font-authorized]") }
var template=Template(), encoding:TextEncoding?, plan:TextPlan?, allowLossy=false, confirm=false, design:BookDesign?, cover:Data?, font:Data?, fontAuthorized=false
func readLimited(_ path:String,_ limit:Int) throws -> Data {
    let url=URL(fileURLWithPath:path); guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=limit else { throw BookError.limit("asset size") }; let data=try Data(contentsOf:url); guard data.count<=limit else { throw BookError.limit("asset size") }; return data
}
do {
    for arg in args.dropFirst(2) {
        if arg=="--front-page" { template.frontPage=true }
        else if arg=="--allow-lossy" { allowLossy=true }
        else if arg=="--confirm-changes" { confirm=true }
        else if arg=="--font-authorized" { fontAuthorized=true }
        else if arg.hasPrefix("--design=") { design=try JSONDecoder().decode(BookDesign.self,from:readLimited(String(arg.dropFirst(9)),65536)) }
        else if arg.hasPrefix("--cover=") { cover=try readLimited(String(arg.dropFirst(8)),16*1024*1024) }
        else if arg.hasPrefix("--font=") { font=try readLimited(String(arg.dropFirst(7)),16*1024*1024) }
        else if arg.hasPrefix("--encoding=") { guard let value=TextEncoding(rawValue:String(arg.dropFirst(11))) else { fail("Unknown encoding") }; encoding=value }
        else if arg.hasPrefix("--plan=") { let url=URL(fileURLWithPath:String(arg.dropFirst(7))); guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max)<=65536 else { fail("Plan too large") }; plan=try JSONDecoder().decode(TextPlan.self,from:Data(contentsOf:url)) }
        else { fail("Unknown option: \(arg)") }
    }
    let source=URL(fileURLWithPath:args[0]), destination=URL(fileURLWithPath:args[1])
    let original=try BookEngine.load(source,encoding:encoding)
    var book=original
    if let plan {
        let preview=try TextTransform.preview(original,plan:plan)
        let encoder=JSONEncoder(); encoder.outputFormatting=[.prettyPrinted,.sortedKeys]; print(String(decoding:try encoder.encode(preview.report),as:UTF8.self))
        if preview.report.requiresConfirmation && !confirm { print("Preview only; re-run with --confirm-changes to export."); exit(0) }
        book=try preview.accept(confirmChanges:confirm)
    }
    if cover != nil || font != nil { if design == nil { design=BookDesign() }; if let cover { design?.coverImage=cover }; if let font { design?.fontData=font; design?.fontEmbeddingAuthorized=fontAuthorized } }
    try BookEngine.save(book,to:destination,protecting:source,template:template,allowLossy:allowLossy,design:design)
    print("Exported \(args[1])")
} catch { print("Conversion failed: \(error)"); exit(1) }
