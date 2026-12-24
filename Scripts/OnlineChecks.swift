// Explicit opt-in only. No personal book, history or settings are read.
import Foundation
import BookCore

@main struct OnlineChecks {
    static func main()async throws{
        let root=FileManager.default.temporaryDirectory.appendingPathComponent("bookcraft-online-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer{try? FileManager.default.removeItem(at:root)}
        for name in ["clean-txt","paper"]{
            let base="https://raw.githubusercontent.com/Darkspace-As/bookcraft/1bb02c06e4ebf7e694228b64aa94f73c54597ee2/Examples/"
            let remote=try await ConfigurationImport.download(URL(string:base+name+".json")!)
            let local=try ConfigurationImport.file(URL(fileURLWithPath:"Examples/"+name+".json"))
            let pasted=Data(String(decoding:local,as:UTF8.self).utf8)
            for data in [remote,local,pasted]{
                guard let json=try JSONSerialization.jsonObject(with:data) as? NSDictionary,
                      try json.isEqual(JSONSerialization.jsonObject(with:local)) else{throw BookError.conflict}
                let item=try ConfigurationImport.check(data)
                print(name,item.formats,item.rule?.presets.map(\.rawValue) ?? [],item.template?.recipe.design?.edition?.title ?? "")
            }
        }
        let store=ProjectStore(root:root)
        let file=root.appendingPathComponent("sample.txt")
        let source=Data("第一章 山间\n明月松间，清风四起。\n第二章 路上\n天地辽阔。".utf8)
        try source.write(to:file)
        let links:[(BookSource,String)]=[(.fanqie,"7661542101108149273"),(.weRead,"8e0321c0718a6c928e0ab0e"),(.douban,"1201620")]
        var failures=0
        for (provider,id) in links {
            do{
                let link=try provider.link(id)
                let c=try await BookLookup.shared.lookup(link)
                if CommandLine.arguments.contains("--covers"),c.values[.cover] != nil {
                    // Probe the optional resource separately. Do not save, log the signed URL or redistribute it.
                    do {
                        let bytes=try await BookLookup.shared.cover(c)
                        let prefix=Array(bytes.prefix(12))
                        let kind:String
                        if prefix.starts(with:[137,80,78,71,13,10,26,10]){kind="PNG"}
                        else if prefix.starts(with:[255,216,255]){kind="JPEG"}
                        else if prefix.starts(with:"RIFF".utf8),prefix.suffix(4).elementsEqual("WEBP".utf8){kind="WebP"}
                        else{throw BookError.invalid("unknown cover type")}
                        print(provider.title,"cover",kind,bytes.count)
                    }catch{print(provider.title,"cover unavailable",error)}
                }
                let cached=try await BookLookup.shared.lookup(link)
                guard c.fetched==cached.fetched,c.values[.title] != nil else{throw BookError.conflict}
                var d=try store.importFile(file)
                d.plan=TextPlan()
                let selected=Set(c.values.keys.filter{$0 != .cover})
                var next=try store.supplement(d,candidate:c,fields:selected)
                next.useAuthorFilename=true
                let layout=SourceLayout(rawValue:provider.rawValue)
                let proof=try store.proof(Edition.paper.template(layout:layout),book:next)
                let info=try proof.publication.chapter(2)
                guard info.text.contains(c.name),info.text.contains(next.author) else{throw BookError.invalid("front binding")}
                let ready=try store.prepareEPUB(proof.draft)
                let saved=try store.savePrepared(ready,for:proof.draft)
                let reopened=try store.read(saved.id)
                let output=try BookEngine.load(ready.url)
                guard try Data(contentsOf:file)==source,output.title==c.name,reopened.origins?["author"] != nil,
                      output.author==c.values[.author],ready.url.lastPathComponent==next.outputStem+".epub" else{throw BookError.conflict}
                print(provider.title,"passed",c.values.keys.map(\.rawValue).sorted(),ready.publication.documentCount)
            }catch{print(provider.title,error);failures+=1}
        }
        do{
            let a=try await BookLookup.shared.search(isbn:"9780140328721")
            let b=try await BookLookup.shared.search(title:"Matilda",author:"Roald Dahl")
            guard a.first?.values[.isbn]=="9780140328721",!b.isEmpty else{throw BookError.conflict}
            print("Open Library ISBN and title/author",a.count,b.count)
        }catch{print("Open Library",error);failures+=1}
        guard failures==0 else{throw BookError.invalid("online checks failed")}
    }
}
