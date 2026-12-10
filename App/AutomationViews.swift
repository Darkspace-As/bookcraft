import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Observation
import UniformTypeIdentifiers
import BookCore

@MainActor @Observable final class QueueWorkspace {
    let engine:AutomationQueue
    var batches:[AutomationBatch]=[]
    var schemes:[AutomationScheme]=[]
    var runningID:UUID?
    var error:String?
    var initialized=false
    private var task:Task<Void,Never>?
    init(engine:AutomationQueue){self.engine=engine}
    func initialize() async {guard !initialized else{return};initialized=true;do{try await engine.recover();await refresh()}catch{self.error=UserFacingError.message(error);initialized=false}}
    func refresh() async {do{batches=try await engine.list();schemes=try await engine.schemes()}catch{self.error=UserFacingError.message(error)}}
    func enqueue(_ inputs:[JobInput],template:TemplateRevision?,options:AutomationOptions) async -> AutomationBatch? {
        do{let b=try await engine.enqueue(inputs,template:template,options:options);await refresh();return b}catch{self.error=UserFacingError.message(error);return nil}
    }
    func start(_ id:UUID){guard runningID==nil else{return};runningID=id
        task=Task { defer{runningID=nil;task=nil};do{try await engine.resume(id);await refresh();while !Task.isCancelled {let ran=try await engine.runNext(id);await refresh();if !ran{break}}}catch{self.error=UserFacingError.message(error);try? await engine.pause(id);await refresh()} }
    }
    func pause(_ id:UUID) async {do{try await engine.pause(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func cancel(_ id:UUID) async {do{try await engine.cancel(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func retry(_ id:UUID,job:UUID,confirmed:Bool) async {do{try await engine.retry(id,job:job,confirmChanges:confirmed);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func remove(_ id:UUID) async {do{try await engine.delete(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func saveScheme(_ name:String,template:UUID?,output:BookFormat?) async {do{_ = try await engine.saveScheme(name:name,templateID:template,output:output);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func removeScheme(_ id:UUID) async {do{try await engine.deleteScheme(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func outputURLs(_ id:UUID) async -> [URL] {do{return try await engine.outputs(id)}catch{self.error=UserFacingError.message(error);return []}}
    func archiveURL(_ id:UUID) async -> URL? {do{return try await engine.archiveOutputs(id)}catch{self.error=UserFacingError.message(error);return nil}}
    func reportURL(_ id:UUID) async -> URL? {do{return try await engine.reportFile(id)}catch{self.error=UserFacingError.message(error);return nil}}
}

struct AutomationHome:View {
    let model:Workspace
    var body:some View { List {
        Section("新建任务") {NavigationLink {AutomationSetup(model:model,single:false)}label:{MenuRow("批量转换","square.stack","多选文件或书库项目")};NavigationLink {AutomationSetup(model:model,single:true)}label:{MenuRow("一键排版","wand.and.stars","使用默认或指定模板")};NavigationLink {AutomationSchemesView(model:model)}label:{MenuRow("自动化方案","slider.horizontal.3","保存常用模板与格式")}}
        Section("历史任务") {if model.queue.batches.isEmpty {Text("还没有任务").foregroundStyle(.secondary)};ForEach(model.queue.batches){b in NavigationLink {BatchDetail(model:model,id:b.id)}label:{MenuRow(b.template?.name ?? "原配置转换","tray.full","\(b.completed)/\(b.jobs.count) 成品 · \(b.created.formatted(date:.abbreviated,time:.shortened))")}}}
    }.bookPage("批量任务").task{await model.queue.initialize();await model.queue.refresh()} }
}
struct AutomationSchemesView:View {
    let model:Workspace
    var body:some View {List{Section{NavigationLink{AutomationSetup(model:model,single:false)}label:{MenuRow("新建方案","plus","选择模板和输出格式后保存")}};Section("我的方案"){ForEach(model.queue.schemes){scheme in NavigationLink{AutomationSetup(model:model,single:false,scheme:scheme)}label:{MenuRow(scheme.name,"slider.horizontal.3",scheme.output?.rawValue.uppercased() ?? "按模板输出")}.swipeActions{Button("删除",role:.destructive){Task{await model.queue.removeScheme(scheme.id)}}}}}}.bookPage("自动化方案").task{await model.queue.initialize();await model.queue.refresh()}}
}
struct AutomationSetup:View {
    let model:Workspace;let single:Bool;var scheme:AutomationScheme?=nil
    @State private var stagingDirectory:URL?;@State private var files:[URL]=[];@State private var projects=Set<UUID>();@State private var templates:[TemplateRevision]=[];@State private var selection:UUID?=nil
    @State private var options=AutomationOptions();@State private var encoding:TextEncoding?=nil;@State private var initialized=false;@State private var staging=false;@State private var createdID:UUID?=nil;@State private var showBatch=false;@State private var schemeName=""
    var count:Int{files.count+projects.count}
    var body:some View {Form{
        Section("输入") {Button("选择文件",systemImage:"folder"){model.chooseBooks(multiple:!single,origin:single ? "一键排版":"批量转换"){receiveFiles($0)}};NavigationLink{List{ForEach(model.projects){d in Button{toggle(d.id)}label:{HStack{Text(d.title);Spacer();if projects.contains(d.id){Image(systemName:"checkmark.circle.fill")}}}}}.bookPage("选择书库项目")}label:{MenuRow("书库项目","books.vertical","已选 \(projects.count) 本")};if !files.isEmpty {ForEach(Array(files.enumerated()),id:\.offset){_,url in Text(url.lastPathComponent).font(.caption)};Button("清空文件"){files=[]}};LabeledContent("总数",value:"\(count)")}
        Section("处理方案"){Picker("完整模板",selection:$selection){Text("保留项目配置 / 无模板").tag(nil as UUID?);ForEach(templates){t in Text(t.name).tag(Optional(t.id))}};NavigationLink{Form{Picker("输出格式",selection:$options.output){Text("按模板 / 默认 EPUB").tag(nil as BookFormat?);Text("EPUB").tag(Optional(BookFormat.epub));Text("TXT").tag(Optional(BookFormat.txt))};Picker("TXT 编码",selection:$encoding){Text("自动识别").tag(nil as TextEncoding?);ForEach(TextEncoding.allCases,id:\.rawValue){Text($0.rawValue).tag(Optional($0))}}}.bookPage("格式与编码")}label:{MenuRow("输出与编码","doc.badge.gearshape",options.output?.rawValue.uppercased() ?? "自动")};NavigationLink{Form{Toggle("预先确认模板的文本修改",isOn:$options.confirmChanges);Toggle("允许 EPUB 转 TXT 丢失样式资源",isOn:$options.allowLossy);Toggle("确认字体嵌入授权",isOn:$options.confirmFont);Text("默认不预先同意。需要确认的文本任务将暂停等待审阅；不支持的操作记录为失败。") .font(.caption)}.bookPage("安全与确认")}label:{MenuRow("处理权限","checkmark.shield")}}
        Section("封面"){
            Toggle("保留每本书原封面",isOn:Binding(get:{options.preserveBookCover ?? true},set:{options.preserveBookCover=$0}))
            NavigationLink{BatchCoverLibrary(model:model,covers:Binding(get:{options.matchedCovers ?? [:]},set:{options.matchedCovers=$0;options.preserveBookCover=true}))}label:{MenuRow("封面自动匹配","photo", "\(options.matchedCovers?.count ?? 0) 张")}
        }
        Section("保存常用方案"){TextField("方案名称",text:$schemeName);Button("保存方案"){let n=schemeName,id=selection,f=options.output;Task{await model.queue.saveScheme(n,template:id,output:f);schemeName=""}}.disabled(schemeName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)}
        Section{Button(single ? "开始一键排版":"创建并开始批量任务",systemImage:"play.fill"){create()}.disabled(staging || count==0 || count>50 || (single && count != 1) || !initialized);Text("任务建立时复制输入并冻结模板；暂停、取消在当前书处理完毕后生效。原文件不修改。") .font(.caption).foregroundStyle(.secondary)}
    }.bookPage(single ? "一键排版":"批量配置").disabled(staging).overlay{if staging{ProgressView("建立输入快照…")}}
    .task{guard !initialized else{return};await model.queue.initialize();await model.refresh();do{let c=try model.templates.load();templates=c.latest.filter{$0.kind == .complete};if let scheme{if let id=scheme.templateID,!templates.contains(where:{$0.id==id}){model.queue.error="方案引用的模板已删除，请重新选择。"};selection=templates.contains(where:{$0.id==scheme.templateID}) ? scheme.templateID:nil;options.output=scheme.output}else{selection=c.defaultID};encoding=model.encoding;options.preserveBookCover=true;initialized=true}catch{model.queue.error=String(describing:error)}}
    .navigationDestination(isPresented:$showBatch){if let id=createdID{BatchDetail(model:model,id:id)}} }
    func receiveFiles(_ urls:[URL]){
        guard urls.allSatisfy({["txt","epub"].contains($0.pathExtension.lowercased())}) else{model.error="请选择 TXT 或 EPUB 文件";return}
        guard (single ? urls.count : files.count+projects.count+urls.count)<=50 else{model.error="每批最多 50 本";return}
        let scopes=urls.map{$0.startAccessingSecurityScopedResource()};staging=true
        let dir=stagingDirectory ?? FileManager.default.temporaryDirectory.appendingPathComponent("BookCraft-Import-"+UUID().uuidString,isDirectory:true);stagingDirectory=dir
        Task{defer{staging=false;for (i,url) in urls.enumerated() where scopes[i]{url.stopAccessingSecurityScopedResource()}}
            if let copies=await model.work({_ in var total=0;var output=[URL]();do{for url in urls{let data=try ImportFileAccess.read(url,limit:min(128*1024*1024,512*1024*1024-total));total+=data.count;let folder=dir.appendingPathComponent(UUID().uuidString,isDirectory:true);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true);let target=folder.appendingPathComponent(url.lastPathComponent);try data.write(to:target,options:.withoutOverwriting);output.append(target)};return output}catch{for target in output{try? FileManager.default.removeItem(at:target.deletingLastPathComponent())};throw error}}){if single{projects=[];files=Array(copies.prefix(1))}else{files+=copies};model.log("自动化输入快照完成：\(copies.count) 个") }}
    }
    func toggle(_ id:UUID){if projects.contains(id){projects.remove(id)}else{if single{files=[];projects=[]};if count<50{projects.insert(id)}else{model.queue.error="每批最多 50 本。"}}}
    func create(){staging=true;let inputs=files.map{JobInput.file($0,encoding)}+model.projects.filter{projects.contains($0.id)}.map{JobInput.project($0.id)},template=templates.first{$0.id==selection},o=options
        Task{defer{staging=false};if let b=await model.queue.enqueue(inputs,template:template,options:o){createdID=b.id;showBatch=true;if let dir=stagingDirectory{try? FileManager.default.removeItem(at:dir);stagingDirectory=nil;files=[]};model.queue.start(b.id)}}}
}
struct BatchCoverLibrary:View{
    let model:Workspace
    @Binding var covers:[String:Data]
    @State private var photo:PhotosPickerItem?
    @State private var matchName=""
    @State private var pending:Data?
    var body:some View{List{
        Section{
            PhotosPicker(selection:$photo,matching:.images){Label("从相册导入",systemImage:"photo")}
            Button("从文件导入",systemImage:"folder"){model.chooseFiles(types:[.image],multiple:true,origin:"批量封面"){urls in
                for url in urls.prefix(50){let scope=url.startAccessingSecurityScopedResource();defer{if scope{url.stopAccessingSecurityScopedResource()}};do{try add(ImportFileAccess.read(url,limit:16*1024*1024),name:url.deletingPathExtension().lastPathComponent)}catch{model.error=UserFacingError.message(error)}}
            }}
            NavigationLink{List(model.projects){book in Button{Task{
                if let data=await model.work(queueIfBusy:true,{store in guard let data=try store.coverData(book) else{throw BookError.invalid("no cover")};return data}){do{try add(data,name:book.title)}catch{model.error=UserFacingError.message(error)}}
            }}label:{LibraryBookRow(draft:book,store:model.store)}}.bookPage("从书库提取")}label:{MenuRow("从书库提取封面","books.vertical")}
            NavigationLink{AssetChoice(model:model,kind:.image){asset,data in do{try add(data,name:(asset.name as NSString).deletingPathExtension)}catch{model.error=UserFacingError.message(error)}}}label:{MenuRow("从资源库选择","folder")}
        }
        Section("匹配封面"){
            ForEach(covers.keys.sorted(),id:\.self){key in HStack{
                if let data=covers[key],let image=UIImage(data:data){Image(uiImage:image).resizable().scaledToFit().frame(width:42,height:60)}
                Text(key);Spacer()
            }.swipeActions{Button("移除",role:.destructive){covers[key]=nil}}}
            if covers.isEmpty{Text("暂无匹配图片").foregroundStyle(.secondary)}
        }
    }.bookPage("封面自动匹配").onChange(of:photo){_,item in guard let item else{return};Task{defer{photo=nil};do{guard let data=try await item.loadTransferable(type:Data.self)else{throw BookError.invalid("image")};pending=try CoverImageImport.normalized(data);matchName=""}catch{model.error=UserFacingError.message(error)}}}
    .sheet(isPresented:Binding(get:{pending != nil},set:{if !$0{pending=nil}})){NavigationStack{Form{
        TextField("匹配书名或文件名",text:$matchName)
        Button("加入封面"){if let pending{do{try add(pending,name:matchName);self.pending=nil}catch{model.error=UserFacingError.message(error)}}}.disabled(matchName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
    }.navigationTitle("设置匹配名称").toolbar{ToolbarItem(placement:.cancellationAction){Button("取消"){pending=nil}}}}}}
    func add(_ data:Data,name:String)throws{
        let key=AutomationQueue.coverKey(name),image=try CoverImageImport.normalized(data)
        guard !key.isEmpty,key.utf8.count<=512 else{throw BookError.invalid("cover name")}
        if let old=covers[key],old != image{throw BookError.conflict}
        var next=covers;next[key]=image
        guard next.count<=50,next.values.reduce(0,{$0+$1.count})<=16*1024*1024 else{throw BookError.limit("matched covers")}
        covers=next
    }
}
struct BatchDetail:View {
    let model:Workspace;let id:UUID
    @State private var archive:URL?;@State private var urls:[URL]=[];@State private var report:URL?;@State private var confirmingCancel=false;@State private var confirmingDelete=false
    @Environment(\.dismiss) private var dismiss
    var batch:AutomationBatch?{model.queue.batches.first{$0.id==id}}
    var body:some View {List{if let b=batch{
        Section("进度"){ProgressView(value:Double(b.settled),total:Double(max(1,b.jobs.count)));LabeledContent("成品",value:"\(b.completed)/\(b.jobs.count)");LabeledContent("模板版本",value:b.template.map{"\($0.name) · v\($0.revision)"} ?? "无模板");if model.queue.runningID==id{Text(b.cancelled ? "正在停止当前任务":b.paused ? "当前书完成后暂停":(b.jobs.first{$0.status == .running}?.phase?.label ?? "正在处理当前书…")).foregroundStyle(.secondary)};if !b.cancelled {if model.queue.runningID==id && !b.paused{Button("暂停队列",systemImage:"pause"){Task{await model.queue.pause(id)}}}else if b.jobs.contains(where:{$0.status == .queued}) {Button("开始 / 继续",systemImage:"play"){model.queue.start(id)}.disabled(model.queue.runningID != nil)};if b.jobs.contains(where:{[.queued,.running,.failed,.needsConfirmation].contains($0.status)}){Button("取消剩余及当前任务",role:.destructive){confirmingCancel=true}}}}
        Section("文件任务"){ForEach(b.jobs){j in NavigationLink{JobDetail(model:model,batchID:id,jobID:j.id)}label:{MenuRow(j.name,j.status.symbol,j.status.label+(j.phase.map{" · "+$0.label} ?? "")+" · 尝试 \(j.attempts) 次")}}}
        Section("导出与报告"){Button("刷新成品和报告"){Task{await refreshOutputs()}};if !urls.isEmpty{Button("打包成 ZIP"){Task{archive=await model.queue.archiveURL(id)}};if let archive {ShareLink(item:archive){MenuRow("分享 ZIP 成品包","archivebox")}};ShareLink(items:urls){MenuRow("分享全部成品","square.and.arrow.up","\(urls.count) 本")}};if let report{ShareLink(item:report){MenuRow("分享任务报告","doc.text")}};Text("报告含文件名及处理告警；分享前请确认隐私。") .font(.caption)}
        Section{Button("删除本地任务与成品",role:.destructive){confirmingDelete=true}.disabled(model.queue.runningID==id)}
    }else{ContentUnavailableView("任务不存在",systemImage:"tray")}}.bookPage("任务详情").task{await model.queue.refresh();await refreshOutputs()}.task(id:model.queue.runningID){while model.queue.runningID==id && !Task.isCancelled{try? await Task.sleep(for:.seconds(1));if !Task.isCancelled{await model.queue.refresh()}}}.onChange(of:batch?.settled){Task{await refreshOutputs()}}.confirmationDialog("取消当前及剩余任务？当前书会在安全检查点停止，已完成成品保留。",isPresented:$confirmingCancel){Button("取消队列",role:.destructive){Task{await model.queue.cancel(id)}}}.confirmationDialog("删除此任务、快照与成品？",isPresented:$confirmingDelete){Button("删除",role:.destructive){Task{await model.queue.remove(id);dismiss()}}} }
    func refreshOutputs() async {archive=nil;urls=await model.queue.outputURLs(id);report=await model.queue.reportURL(id)}
}
struct JobDetail:View {
    let model:Workspace;let batchID:UUID;let jobID:UUID
    @State private var confirm=false
    var batch:AutomationBatch?{model.queue.batches.first{$0.id==batchID}}
    var job:AutomationJob?{batch?.jobs.first{$0.id==jobID}}
    var body:some View{List{if let j=job{Section("任务"){LabeledContent("文件",value:j.name);LabeledContent("状态",value:j.status.label);if let phase=j.phase{LabeledContent("处理阶段",value:phase.label)};LabeledContent("尝试次数",value:String(j.attempts));if j.error != nil{Text("本次处理未完成，可检查文件后重试。").foregroundStyle(.secondary)};if let name=j.outputName{LabeledContent("成品",value:name)}};if let r=j.report{Section("整理报告"){LabeledContent("字符",value:"\(r.originalCharacters) → \(r.resultCharacters)");LabeledContent("章节 / 卷",value:"\(r.chapterCount) / \(r.volumeCount)");ForEach(Array(r.changes.enumerated()),id:\.offset){_,c in LabeledContent(c.rule,value:String(c.count))}}};if !j.warnings.isEmpty{Section("警告"){ForEach(Array(j.warnings.enumerated()),id:\.offset){_,w in Text(w)}}};if batch?.cancelled==false && j.staged && [.needsConfirmation,.failed].contains(j.status){Button(j.status == .needsConfirmation ? "确认修改并重新加入队列":"重新加入队列"){if j.status == .needsConfirmation{confirm=true}else{Task{await model.queue.retry(batchID,job:jobID,confirmed:false)}}}};if !j.staged{Text("输入快照未建立，请重新选择该文件建立新任务。") .font(.caption)}}}.bookPage("单本任务").confirmationDialog("允许报告中的文本修改？",isPresented:$confirm){Button("确认并重试"){Task{await model.queue.retry(batchID,job:jobID,confirmed:true)}}} }
}
private extension JobStatus {
    var label:String{switch self{case .queued:"等待";case .running:"处理中";case .needsConfirmation:"待确认";case .failed:"失败";case .completed:"完成";case .completedWithWarnings:"完成，有警告";case .cancelled:"已取消"}}
    var symbol:String{switch self{case .queued:"clock";case .running:"hourglass";case .needsConfirmation:"exclamationmark.bubble";case .failed:"exclamationmark.triangle";case .completed:"checkmark.circle";case .completedWithWarnings:"checkmark.seal";case .cancelled:"xmark.circle"}}
}
