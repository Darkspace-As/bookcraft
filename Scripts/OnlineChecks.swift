// Explicit opt-in. Only fixed public detail pages and original fixtures. Never log signed image URLs.
import Foundation
import BookCore
#if canImport(ImageIO)
import ImageIO
#endif

@main struct OnlineChecks {
    static let works:[(BookSource,String,String,String)]=[
        (.fanqie,"7661542101108149273","女频现代文","无9910"),
        (.weRead,"8e0321c0718a6c928e0ab0e","人类群星闪耀时（果麦经典）","[奥]斯蒂芬·茨威格"),
        (.douban,"1201620","人类群星闪耀时","斯蒂芬·茨威格"),
        (.qidian,"1010868264","诡秘之主","爱潜水的乌贼"),
        (.fanqie,"7143038691944959011","十日终焉","杀虫队队员"),
        (.weRead,"b7a3257071ac4e26b7ad35b","美顺与长生（刘浩存、黄轩主演同名影视原著）","毛建军"),
        (.douban,"25862578","解忧杂货店","[日] 东野圭吾"),
        (.qidian,"1209977","斗破苍穹","天蚕土豆"),
        (.fanqie,"7069948840148732967","部族荣光","丧狐"),
        (.weRead,"05932c307272caf70596235","奥勃洛莫夫","冈察洛夫"),
        (.douban,"6781808","杀死一只知更鸟","[美] 哈珀·李"),
        (.qidian,"1019664125","大奉打更人","卖报小郎君")
    ]
    static let cats:[(BookSource,String,String,String)]=[
        (.qimao,"1809361","逍遥四公子","修果"),
        (.qimao,"1879266","封总，太太想跟你离婚很久了","云中觅"),
        (.qimao,"195958","盖世神医","狐颜乱语")
    ]
    static func main()async {
        do{try await run()}catch{print("Checks failed",message(error));exit(1)}
    }
    static func message(_ error:Error)->String {
        if let failure=error as? URLError{return "Network error \(failure.errorCode)"}
        return (error as? ConfigurationIssue)?.errorDescription ?? String(describing:error)
    }
    static func run()async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("bookcraft-online-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer{try? FileManager.default.removeItem(at:root)}
        var failures=0
        for name in ["clean-txt","paper"] {
            do {
                let commit="1bb02c06e4ebf7e694228b64aa94f73c54597ee2"
                let remote:Data
                do{
                    remote=try await ConfigurationImport.download(URL(string:"https://raw.githubusercontent.com/Darkspace-As/bookcraft/"+commit+"/Examples/"+name+".json")!)
                }catch let issue as ConfigurationIssue where issue.reason.contains("（503）"){
                    print(name,"GitHub Raw 503, checking the same revision via jsDelivr")
                    remote=try await ConfigurationImport.download(URL(string:"https://cdn.jsdelivr.net/gh/Darkspace-As/bookcraft@"+commit+"/Examples/"+name+".json")!)
                }
                let local=try ConfigurationImport.file(URL(fileURLWithPath:"Examples/"+name+".json"))
                let pasted=Data(String(decoding:local,as:UTF8.self).utf8)
                for data in [remote,local,pasted]{
                    guard let json=try JSONSerialization.jsonObject(with:data) as? NSDictionary,
                          try json.isEqual(JSONSerialization.jsonObject(with:local)) else{throw BookError.conflict}
                    let item=try ConfigurationImport.check(data)
                    print(name,item.formats,item.rule?.presets.map(\.rawValue) ?? [],item.template?.recipe.design?.edition?.title ?? "")
                }
            }catch{failures+=1;print(name,"failed",message(error))}
        }
        let store=ProjectStore(root:root)
        let file=root.appendingPathComponent("sample.txt")
        let source=Data("第一章 山间\n明月松间，清风四起。\n第二章 路上\n天地辽阔。".utf8)
        try source.write(to:file)
        let args=CommandLine.arguments
        let links=(args.contains("--expanded") ? works:Array(works.prefix(4))) + (args.contains("--qimao") ? cats:[])
        for (provider,id,title,author) in links {
            do{
                try await Task.sleep(for:.seconds(1))
                let link=try provider.link(id)
                let c=try await BookLookup.shared.lookup(link)
                let cached=try await BookLookup.shared.lookup(link)
                guard c.fetched==cached.fetched,c.name==title,c.values[.platformID]==id,
                      author.isEmpty || c.values[.author]==author else{throw BookError.invalid("identity")}
                if provider == .qidian {
                    guard c.values[.updated] != nil,c.values[.listedDate] != nil,c.values[.published]==nil,
                          c.values[.sourceWords] != nil else{throw BookError.invalid("dates or count")}
                }
                var cover:Data?
                if args.contains("--covers") {
                    do{
                        let bytes=try await BookLookup.shared.cover(c)
                        guard FrontPageRenderer.acceptsImage(bytes) else{throw BookError.invalid("cover requires conversion")}
                        #if canImport(ImageIO)
                        guard let src=CGImageSourceCreateWithData(bytes as CFData,nil),
                              CGImageSourceCreateImageAtIndex(src,0,nil) != nil else{throw BookError.invalid("cover decode")}
                        #endif
                        cover=bytes
                        print(provider.title,id,"cover",bytes.starts(with:[137,80,78,71]) ? "PNG":"JPEG",bytes.count)
                    }catch{failures+=1;print(provider.title,id,"cover unavailable",message(error))}
                }
                var d=try store.importFile(file)
                d.plan=TextPlan()
                let selected=Set(c.values.keys.filter{$0 != .cover || cover != nil})
                var next=try store.supplement(d,candidate:c,fields:selected,cover:cover)
                next.useAuthorFilename=true
                let layout=SourceLayout(rawValue:provider.rawValue)
                let proof=try store.proof(Edition.paper.template(layout:layout),book:next)
                let info=try proof.publication.chapter(2)
                guard info.text.contains(c.name),info.text.contains(next.author) else{throw BookError.invalid("front binding")}
                let ready=try store.prepareEPUB(proof.draft)
                let saved=try store.savePrepared(ready,for:proof.draft)
                let reopened=try store.read(saved.id)
                let output=try BookEngine.load(ready.url)
                guard try Data(contentsOf:file)==source,output.title==c.name,reopened.origins?["author"]?.source==link.absoluteString,
                      output.author==c.values[.author],ready.url.lastPathComponent==next.outputStem+".epub",
                      ready.report.missing.isEmpty else{throw BookError.conflict}
                if let cover {
                    guard reopened.design?.coverImage==cover,output.resourcePaths.contains(where:{output.resourceData(at:$0)==cover})
                    else{throw BookError.invalid("cover not retained")}
                }
                if let path=ProcessInfo.processInfo.environment["BOOKCRAFT_CHECK_PRODUCTS"] {
                    let dest=URL(fileURLWithPath:path).appendingPathComponent(provider.rawValue+"-"+id+".epub")
                    try FileManager.default.copyItem(at:ready.url,to:dest)
                }
                print(provider.title,id,"passed",c.values.keys.map(\.rawValue).sorted(),ready.publication.documentCount)
            }catch{print(provider.title,id,"failed",message(error));failures+=1}
        }
        do{
            let a=try await BookLookup.shared.search(isbn:"9780140328721")
            let b=try await BookLookup.shared.search(title:"Matilda",author:"Roald Dahl")
            guard a.first?.values[.isbn]=="9780140328721",!b.isEmpty else{throw BookError.conflict}
            print("Open Library ISBN and title/author",a.count,b.count)
        }catch{print("Open Library",message(error));failures+=1}
        guard failures==0 else{throw BookError.invalid("\(failures) online checks failed")}
    }
}
