import Foundation
import BookCore
let args=Array(CommandLine.arguments.dropFirst())
func fail(_ message:String) -> Never { print(message); exit(2) }
guard args.count>=2 else { fail("Usage: bookcraft INPUT OUTPUT [--front-page] [--allow-lossy] [--encoding=utf8|gb18030|gbk|big5|utf16LE|utf16BE] [--plan=plan.json] [--confirm-changes]") }
var template=Template(), encoding:TextEncoding?, plan:TextPlan?, allowLossy=false, confirm=false
do {
    for arg in args.dropFirst(2) {
        if arg=="--front-page" { template.frontPage=true }
        else if arg=="--allow-lossy" { allowLossy=true }
        else if arg=="--confirm-changes" { confirm=true }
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
    try BookEngine.save(book,to:destination,protecting:source,template:template,allowLossy:allowLossy)
    print("Exported \(args[1])")
} catch { print("Conversion failed: \(error)"); exit(1) }
