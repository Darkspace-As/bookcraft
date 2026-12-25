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
        (.qidian,"1019664125","大奉打更人","卖报小郎君"),
        (.fanqie,"7276384138653862966","我不是戏神","三九音域"),
        (.weRead,"a57325c05c8ed3a57224187","明朝那些事儿（全集）","当年明月"),
        (.douban,"1007305","红楼梦","(清)曹雪芹、(清)无名氏"),
        (.qidian,"1004608738","圣墟","辰东"),
        (.fanqie,"7081535608648109069","异兽迷城","彭湃"),
        (.weRead,"8b9329607186dc198b9bdab","被讨厌的勇气：“自我启发之父”阿德勒的哲学课","[日]岸见一郎 [日]古贺史健"),
        (.douban,"1084336","小王子","[法] 安东尼·德·圣-埃克苏佩里"),
        (.qidian,"1031940621","灵境行者","卖报小郎君"),
        (.fanqie,"7062515643416841252","我在精神病院打卡签到","大橘晚成"),
        (.weRead,"7c632ef05a49197c62b53f0","沧浪之水","阎真"),
        (.douban,"4913064","活着","余华"),
        (.qidian,"1013562540","第一序列","会说话的肘子"),
        (.weRead,"8b832b5071979d0b8b86c0d","你当像鸟飞往你的山","[美]塔拉·韦斯特弗"),
        (.weRead,"3a2326105cb8723a270783d","送你一颗子弹（微信读书特别版）","刘瑜"),
        (.douban,"1082154","活着","余华"),
        (.douban,"1858513","月亮和六便士","[英] 毛姆"),
        (.qidian,"1639199","吞噬星空","我吃西红柿"),
        (.qidian,"1018027842","万族之劫","老鹰吃小鸡"),
        (.fanqie,"7523877140610173976","斩神：我是三九音域代理人","木羽毛"),
        (.fanqie,"7131546654393502720","异兽迷城","一口吧唧"),
        (.qidian,"1010400217","黎明之剑","远瞳"),
        (.qidian,"2952453","完美世界","辰东"),
        (.douban,"1008145","围城","钱锺书"),
        (.douban,"1085799","白鹿原","陈忠实")
    ]
    static let cats:[(BookSource,String,String,String)]=[
        (.qimao,"1809361","逍遥四公子","修果"),
        (.qimao,"1879266","封总，太太想跟你离婚很久了","云中觅"),
        (.qimao,"195958","盖世神医","狐颜乱语")
    ]
    // Expected identities only. Never supplied to the lookup or bundled in the app.
    static let outside:[(BookSource,String,String,String)]=[
        (.qimao,"222767","离婚后她惊艳了世界","明婳"),
        (.qimao,"1803283","皇叔借点功德，王妃把符画猛了","安卿心"),
        (.qimao,"1672986","玉奴娇","白玉城"),
        (.qimao,"1803136","第一凤女","十二妖"),
        (.qimao,"213822","夺凤台","杨酒七"),
        (.qimao,"1747899","无敌六皇子","梁山老鬼"),
        (.qimao,"151583","灵宠创造模拟器","夜刃")
    ]
    // Public page metadata recorded 2026-12-25. No live detail claim for
    // this path. The image itself is requested from the site's live CDN.
    static let headers:[String:(String,String)]=[
        "1809361":("逍遥四公子 9.3分\n完结 签约作品 历史 架空历史\n作者： 修果 主角： 宁宸\n635.11万字","520/1558519_360x480.jpg?time=1719540912"),
        "1879266":("封总，太太想跟你离婚很久了 9.2分\n连载中 签约作品 现代言情 总裁豪门\n作者： 云中觅\n102.12万字","625/1873260_360x480.jpg?time=1733737290"),
        "195958":("盖世神医 9.3分\n连载中 签约作品 都市 都市高武\n作者： 狐颜乱语\n956.3万字","68/203050_360x480.jpg?time=1607394498")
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
        enum PathKind {case direct,recorded,index,outside}
        var trials=links.map{($0,PathKind.direct)}
        if args.contains("--qimao-covers"){trials += cats.map{($0,.recorded)}}
        if args.contains("--qimao-outside"){trials += outside.map{($0,.outside)}}
        let indexClient=BookLookup()
        var indexBooks=[URL:BookCandidate]()
        if args.contains("--qimao-index"){
            do{
                let online=try await indexClient.qimaoBooks()
                let local=try Data(contentsOf:URL(fileURLWithPath:"Catalog/qimao-v1.json"))
                guard let json=try JSONSerialization.jsonObject(with:local) as? [String:Any],
                      let expected=json["items"] as? [[String:String]],online.count==expected.count,!online.isEmpty else{throw BookError.conflict}
                for item in expected {
                    guard let id=item["id"],let title=item["title"],let author=item["author"],
                          let url=URL(string:item["url"] ?? ""),let book=online.first(where:{$0.id==url}),
                          book.values[.cover]==item["cover"],book.indexChecked==item["checked"],
                          book.values[.category]==item["category"] else{throw BookError.conflict}
                    indexBooks[url]=book
                    trials.append(((.qimao,id,title,author),.index))
                }
            }catch{failures+=1;print("BookCraft index failed",message(error))}
        }
        var editions=[String:ProjectDraft]()
        for ((provider,id,title,author),kind) in trials {
            let recorded=kind == .recorded
            let label=provider.title+(recorded ? " (recorded header, live CDN)":kind == .index ? " (online index)":kind == .outside ? " (outside index)":"")
            do{
                try await Task.sleep(for:.seconds(1))
                let link=try provider.link(id)
                let client=BookLookup()
                let c:BookCandidate
                if kind == .index {
                    guard let hit=indexBooks[link] else{throw BookError.conflict}
                    c=hit
                    if cats.contains(where:{$0.1==id}){
                        let automatic=try await indexClient.lookupWithIndex(link)
                        guard automatic.id==link,automatic.name==title,automatic.values[.author]==author,
                              automatic.values[.cover] != nil,
                              automatic.indexChecked == nil || automatic.values[.cover]==hit.values[.cover] else{throw BookError.conflict}
                        print("Automatic",id,automatic.indexChecked == nil ? "official":"index",automatic.id==link)
                    }
                }else if kind == .outside {
                    c=try await indexClient.lookupWithIndex(link,includeArchive:true)
                    guard c.id==link,!c.isCopied,c.indexChecked==nil,c.values[.cover] != nil else{throw BookError.conflict}
                    if let date=c.archiveDate {
                        let cached=try await indexClient.archivedQimao(link)
                        guard cached.fetched==c.fetched,c.values[.updated]==nil,c.values[.serialStatus]==nil,
                              c.values[.sourceWords]==nil,c.values[.published]==nil else{throw BookError.conflict}
                        print("Automatic",id,"archive",date)
                    }else{print("Automatic",id,"official")}
                }else if recorded {
                    guard let (header,path)=headers[id] else{throw BookError.conflict}
                    let fields=["location":link.absoluteString,"header":header,"title":title+"免费阅读",
                                "image":"https://cdn.qimao.com/bookimg/zww/upload/readerCover/"+path]
                    c=try await client.recognizeQimao(for:link,displayed:link,fields:fields)
                }else{
                    c=try await client.lookup(link)
                }
                let cached:BookCandidate?
                switch kind {
                case .outside: cached=try await indexClient.lookupWithIndex(link,includeArchive:true)
                case .index: cached=try await indexClient.qimaoBooks().first(where:{$0.id==link})
                default: cached=try await client.lookup(link)
                }
                guard c.fetched==cached?.fetched,c.name==title,c.values[.platformID]==id,
                      author.isEmpty || c.values[.author]==author else{throw BookError.invalid("identity")}
                if provider == .qidian {
                    guard c.values[.updated] != nil,c.values[.listedDate] != nil,c.values[.published]==nil,
                          c.values[.sourceWords] != nil else{throw BookError.invalid("dates or count")}
                }
                var cover:Data?
                if kind != .direct || args.contains("--covers") {
                    do{
                        let bytes=try await BookLookup.shared.cover(c)
                        guard FrontPageRenderer.acceptsImage(bytes) else{throw BookError.invalid("cover requires conversion")}
                        #if canImport(ImageIO)
                        guard let src=CGImageSourceCreateWithData(bytes as CFData,nil),
                              CGImageSourceCreateImageAtIndex(src,0,nil) != nil else{throw BookError.invalid("cover decode")}
                        #endif
                        cover=bytes
                        print(label,id,"cover",bytes.starts(with:[137,80,78,71]) ? "PNG":"JPEG",bytes.count)
                    }catch{print(label,id,"cover unavailable",message(error));throw error}
                }
                var d=try store.importFile(file)
                d.plan=TextPlan()
                let selected=Set(c.values.keys.filter{$0 != .cover || cover != nil})
                var next=try store.supplement(d,candidate:c,fields:selected,cover:cover)
                if provider == .douban || provider == .fanqie {
                    let key=provider.rawValue+title
                    if let previous=editions[key] {
                        let mismatch:BibliographicField=provider == .douban ? .isbn:.author
                        guard c.conflicts(with:previous).contains(mismatch),c.suggested(for:previous).isEmpty else{throw BookError.conflict}
                        do {
                            _=try store.supplement(previous,candidate:c,fields:[.author])
                            throw BookError.conflict
                        }catch let issue as ConfigurationIssue where issue.path=="版本" {
                            print("Refused conflicting",provider.title,id,mismatch.rawValue)
                        }
                    }
                    editions[key]=next
                }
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
                if kind == .index {
                    guard let checked=c.indexChecked,reopened.origins?["author"]?.indexChecked==checked,
                          reopened.origins?["cover"]?.indexChecked==checked,reopened.details?.published.isEmpty==true else{throw BookError.conflict}
                }
                if let date=c.archiveDate {
                    guard reopened.origins?["author"]?.archiveDate==date,
                          reopened.origins?["cover"]?.archiveDate==date,
                          reopened.details?.published.isEmpty==true else{throw BookError.conflict}
                }
                if let cover {
                    guard reopened.design?.coverImage==cover,output.resourcePaths.contains(where:{output.resourceData(at:$0)==cover})
                    else{throw BookError.invalid("cover not retained")}
                }
                if let path=ProcessInfo.processInfo.environment["BOOKCRAFT_CHECK_PRODUCTS"] {
                    let dest=URL(fileURLWithPath:path).appendingPathComponent(provider.rawValue+(recorded ? "-cdn-":kind == .index ? "-index-":kind == .outside ? "-outside-":"-")+id+".epub")
                    try FileManager.default.copyItem(at:ready.url,to:dest)
                }
                print(label,id,"passed",c.values.keys.map(\.rawValue).sorted(),ready.publication.documentCount)
            }catch{print(label,id,"failed",message(error));failures+=1}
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
