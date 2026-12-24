import BookCore
import Foundation
let root=FileManager.default.temporaryDirectory.appendingPathComponent("BookCraft-compare-"+UUID().uuidString)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer{try? FileManager.default.removeItem(at:root)}
let store=ProjectStore(root:root)
let file=root.appendingPathComponent("bench.txt")
let words=String(repeating:"远山慢慢地变蓝，鹭鸟沿着河堤缓缓地向南飞去。",count:5)
let paragraph=String(repeating:words+"\n",count:18)
let body=(1...250).map{"第\($0)章 山间\n"+paragraph}.joined()
try Data(body.utf8).write(to:file)
var draft=try store.importFile(file)
draft.plan=TextPlan()
let design=Edition.paper.template(layout:.weRead)
let epub=try store.export(draft,format:.epub)
let other=try store.importFile(epub)
print("chars",body.count)
for example in [draft,other]{
    for _ in 0..<3{
        let start=Date()
        let result=try store.proof(design,book:example)
        let elapsed=Date().timeIntervalSince(start)
        precondition(result.publication.documentCount==254)
        print(example.format,result.publication.documentCount,elapsed)
    }
}
