import Foundation
import BookCore
let args=Array(CommandLine.arguments.dropFirst())
func fail(_ message:String) -> Never { print(message); exit(2) }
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
