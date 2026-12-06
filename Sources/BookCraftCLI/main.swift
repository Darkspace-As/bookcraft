import Foundation
import BookCore
let args=Array(CommandLine.arguments.dropFirst())
guard args.count>=2, args.dropFirst(2).allSatisfy({ ["--front-page","--allow-lossy"].contains($0) }) else {
    print("Usage: bookcraft INPUT.txt|epub OUTPUT.txt|epub [--front-page] [--allow-lossy]"); exit(2)
}
var template=Template(); template.frontPage=args.contains("--front-page")
do { try BookEngine.convert(from:URL(fileURLWithPath:args[0]),to:URL(fileURLWithPath:args[1]),template:template,allowLossy:args.contains("--allow-lossy")); print("Exported \(args[1])") }
catch { print("Conversion failed: \(error)"); exit(1) }
