import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers
import Observation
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
    var unavailable = Set<UUID>()
    var interrupted: [UUID: Int] = [:]
    private var recoveryFailures = Set<UUID>()
    var checking = false

    func initialize() async {
        guard !initialized else { return }
        initialized = true
        await checkInterrupted()
    }

    func checkInterrupted() async {
        guard runningID == nil, !checking else { return }
        checking = true
        defer { checking = false }
        do {
            let result = try await engine.recover()
            interrupted.merge(result.resumedAsPaused) { _, new in new }
            recoveryFailures = Set(result.unavailable)
            await refresh()
        } catch is CancellationError {
            initialized = false
        } catch {
            self.error = UserFacingError.message(error)
            initialized = false
        }
    }

    func refresh() async {
        do {
            let inventory = try await engine.inventory()
            batches = inventory.batches
            unavailable = Set(inventory.unavailable).union(recoveryFailures)
            schemes = try await engine.schemes()
        } catch is CancellationError {
        } catch { self.error = UserFacingError.message(error) }
    }
    func enqueue(_ inputs:[JobInput],template:TemplateRevision?,options:AutomationOptions) async -> AutomationBatch? {
        do{let b=try await engine.enqueue(inputs,template:template,options:options);await refresh();return b}catch{self.error=UserFacingError.message(error);return nil}
    }
    func start(_ id:UUID){guard runningID==nil, !checking else{return};runningID=id
        task=Task { defer{runningID=nil;task=nil};do{try await engine.resume(id);interrupted[id]=nil;recoveryFailures.remove(id);await refresh();while !Task.isCancelled {let ran=try await engine.runNext(id);await refresh();if !ran{break}}}catch{self.error=UserFacingError.message(error);try? await engine.pause(id);await refresh()} }
    }
    func pause(_ id:UUID) async {do{try await engine.pause(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func cancel(_ id:UUID) async {do{try await engine.cancel(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func retry(_ id:UUID,job:UUID,confirmed:Bool) async {do{try await engine.retry(id,job:job,confirmChanges:confirmed);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func remove(_ id:UUID) async {do{try await engine.delete(id);interrupted[id]=nil;recoveryFailures.remove(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func saveScheme(_ name:String,template:UUID?,output:BookFormat?) async {do{_ = try await engine.saveScheme(name:name,templateID:template,output:output);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func removeScheme(_ id:UUID) async {do{try await engine.deleteScheme(id);await refresh()}catch{self.error=UserFacingError.message(error)}}
    func outputURLs(_ id:UUID) async -> [URL] {do{return try await engine.outputs(id)}catch{self.error=UserFacingError.message(error);return []}}
    func archiveURL(_ id:UUID) async -> URL? {do{return try await engine.archiveOutputs(id)}catch{self.error=UserFacingError.message(error);return nil}}
    func reportURL(_ id:UUID) async -> URL? {do{return try await engine.reportFile(id)}catch{self.error=UserFacingError.message(error);return nil}}
}

struct AutomationHome:View{
    let model:Workspace
    var body:some View{List{
        NavigationLink{AutomationSetup(model:model,single:true)}label:{MenuRow("单本转换","book")}
        NavigationLink{AutomationSetup(model:model,single:false)}label:{MenuRow("批量转换","square.stack")}
        NavigationLink{AutomationSetup(model:model,single:false,refinementMode:true)}label:{MenuRow("批量智能精修","wand.and.stars")}
        NavigationLink{TaskHistoryView(model:model)}label:{MenuRow("历史任务","clock.arrow.circlepath")}
    }.bookPage("转换")}
}
struct AutomationSetup:View{
    let model:Workspace
    let single:Bool
    var refinementMode:Bool = false
    var initialProject: UUID? = nil
    @AppStorage("BookCraft.refinementRecipes.v1") private var storedRecipes = Data()
    @State private var projects=Set<UUID>()
    @State private var templates:[TemplateRevision]=[]
    @State private var selection:UUID?=nil
    @State private var options=AutomationOptions()
    @State private var initialized=false
    @State private var staging=false
    @State private var createdID:UUID?
    @State private var showBatch=false
    var count:Int{projects.count}
    private var incompatibleInput: Bool {
        guard let recipe = options.refinement else { return false }
        return model.projects.contains { projects.contains($0.id) && !(BookFormat(rawValue: $0.format).map { recipe.supports($0) } ?? false) }
    }
    var body:some View{Form{
        Section {
            NavigationLink {
                CombinedRefinementPlansView(templates: templates, currentTemplate: templates.first { $0.id == selection }, options: options) { plan in
                    do {
                        let template = try plan.resolve(in: templates)
                        let next = try plan.options()
                        selection = template?.id; options = next
                    } catch { model.queue.error = "方案引用的模板已变更，请重新配置并保存。" }
                }
            } label: { PrimaryMenuRow("完整精修方案", "square.stack.3d.up", "复用清洗、排版与封面设置", expanded: true) }
            .disabled(!initialized)
        }
        Section("输入"){
            NavigationLink{ConversionProjectPicker(model:model,single:single,projects:$projects)}label:{
                HStack{MenuRow("输入项目","books.vertical");Text("\(count) 本").foregroundStyle(.secondary).monospacedDigit()}
            }
        }
        Section{
            NavigationLink{ConversionTemplatePicker(templates:templates,selection:$selection)}label:{
                HStack{MenuRow("完整模板","rectangle.stack");Text(templates.first{$0.id==selection}?.name ?? "不使用").foregroundStyle(.secondary).lineLimit(1)}
            }
        }
        Section("智能精修") {
            NavigationLink {
                BatchRefinementPicker(selection: $options.refinement, recipes: try? RefinementRecipeCatalog.decode(storedRecipes), required: refinementMode)
            } label: {
                HStack {
                    MenuRow("精修方案", "wand.and.stars")
                    Text(options.refinement?.name ?? "不使用").foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let recipe = options.refinement {
                let incompatible = model.projects.filter { project in
                    projects.contains(project.id) && !(BookFormat(rawValue: project.format).map { recipe.supports($0) } ?? false)
                }.count
                if incompatible > 0 {
                    Text("\(incompatible) 本格式不兼容，请更换方案或调整输入。").font(.footnote).foregroundStyle(.orange)
                }
                Text("正文有修改的书籍将逐本等待确认。").font(.footnote).foregroundStyle(.secondary)
            }
        }
        Section("处理方案"){
            NavigationLink{Form{
                Picker("输出格式",selection:$options.output){Text("按模板 / 默认 EPUB").tag(nil as BookFormat?);Text("EPUB").tag(Optional(BookFormat.epub));Text("TXT").tag(Optional(BookFormat.txt))}
            }.bookPage("输出格式")}label:{HStack{MenuRow("输出格式","doc.badge.gearshape");Text(options.output?.rawValue.uppercased() ?? "自动").foregroundStyle(.secondary)}}
            NavigationLink{Form{
                Toggle("预先确认模板的文本修改",isOn:$options.confirmChanges)
                Toggle("允许 EPUB 转 TXT 丢失样式资源",isOn:$options.allowLossy)
            }.bookPage("安全与确认")}label:{MenuRow("处理权限","checkmark.shield")}
        }
        Section("封面"){
            Toggle("保留每本书原封面",isOn:Binding(get:{options.preserveBookCover ?? true},set:{options.preserveBookCover=$0}))
            NavigationLink{BatchCoverLibrary(model:model,covers:Binding(get:{options.matchedCovers ?? [:]},set:{options.matchedCovers=$0;options.preserveBookCover=true}))}label:{HStack{MenuRow("封面自动匹配","photo");Text("\(options.matchedCovers?.count ?? 0) 张").foregroundStyle(.secondary)}}
        }
        Section{
            Button(refinementMode ? (single ? "开始精修" : "开始批量精修") : (single ? "开始转换":"开始批量转换"),systemImage:"play.fill"){create()}.disabled(staging || count==0 || count>50 || (single && count != 1) || !initialized || (refinementMode && options.refinement == nil) || incompatibleInput)
        }
    }.bookPage(refinementMode ? (single ? "一键精修成品" : "批量智能精修") : (single ? "单本转换":"批量转换")).disabled(staging).overlay{if staging{ProgressView("建立输入快照…")}}
    .task{guard !initialized else{return};await model.queue.initialize();await model.refresh();do{let c=try model.templates.load();templates=c.latest.filter{$0.kind == .complete} + Edition.allCases.map{$0.template()};selection=refinementMode ? nil:c.defaultID;options.preserveBookCover=true;if refinementMode{options.output = .epub};if let initialProject, model.projects.contains(where:{$0.id==initialProject}){projects=[initialProject]};initialized=true}catch{model.queue.error=UserFacingError.message(error)}}
    .navigationDestination(isPresented:$showBatch){if let id=createdID{BatchDetail(model:model,id:id)}}}
    func create(){
        staging=true
        let inputs=model.projects.filter{projects.contains($0.id)}.map{JobInput.project($0.id)},template=templates.first{$0.id==selection},o=options
        Task{defer{staging=false};if let b=await model.queue.enqueue(inputs,template:template,options:o){createdID=b.id;showBatch=true;model.queue.start(b.id)}}
    }
}
private struct CombinedRefinementPlansView: View {
    let templates: [TemplateRevision]
    let currentTemplate: TemplateRevision?
    let options: AutomationOptions
    let select: (CombinedRefinementPlan) -> Void
    @AppStorage("BookCraft.combinedRefinementPlans.v1") private var stored = Data()
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var error: String?
    private var plans: [CombinedRefinementPlan]? { try? CombinedRefinementCatalog.decode(stored) }

    var body: some View {
        List {
            if let plans {
                Section("已保存方案") {
                    if plans.isEmpty { Text("暂无方案").foregroundStyle(.secondary) }
                    ForEach(plans) { plan in
                        let available = (try? plan.validateForSelection(templates)) == true
                        Button {
                            select(plan); dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(plan.name).foregroundStyle(.primary)
                                Text(plan.refinement.name + " · " + (plan.templateName ?? "保留原设计"))
                                    .font(.caption).foregroundStyle(.secondary)
                                if !available { Text("模板已更新或删除").font(.caption).foregroundStyle(.secondary) }
                            }
                        }.disabled(!available)
                    }.onDelete { offsets in
                        var values = plans; values.remove(atOffsets: offsets); write(values)
                    }
                }
                Section("保存当前组合") {
                    LabeledContent("清洗规则", value: options.refinement?.name ?? "未选择")
                    LabeledContent("完整模板", value: currentTemplate?.name ?? "不使用")
                    LabeledContent("封面", value: options.preserveBookCover == true ? "保留原封面" : "按模板")
                    TextField("方案名称", text: $name)
                    Button("保存 EPUB 精修方案") { save(plans) }
                        .disabled(options.refinement == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                ContentUnavailableView("方案无法读取", systemImage: "exclamationmark.triangle",
                                       description: Text("已保存数据保持不变。"))
            }
        }.bookPage("完整精修方案")
            .alert("无法保存方案", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("好", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
    }
    private func save(_ plans: [CombinedRefinementPlan]) {
        guard let recipe = options.refinement else { return }
        do {
            let plan = try CombinedRefinementPlan(name: name, refinement: recipe,
                template: currentTemplate, preserveCover: options.preserveBookCover == true)
            write(plans + [plan])
            if error == nil { name = "" }
        } catch { self.error = "请检查方案名称和配置。" }
    }
    private func write(_ values: [CombinedRefinementPlan]) {
        do { stored = try CombinedRefinementCatalog.encode(values) }
        catch { self.error = "名称重复或超出方案限制，原数据未修改。" }
    }
}
private extension CombinedRefinementPlan {
    func validateForSelection(_ templates: [TemplateRevision]) throws -> Bool {
        _ = try resolve(in: templates); return true
    }
}

private struct BatchRefinementPicker: View {
    @Binding var selection: RefinementRecipe?
    let recipes: [RefinementRecipe]?
    let required: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if !required {
                Button { selection = nil; dismiss() } label: {
                    HStack { Text("不使用精修方案"); Spacer(); if selection == nil { Image(systemName: "checkmark") } }
                }
            }
            SceneChoices { recipe in selection = recipe; dismiss() }
            Section("我的方案") {
            if let recipes {
                if recipes.isEmpty {
                    ContentUnavailableView("暂无已保存方案", systemImage: "wand.and.stars",
                        description: Text("在任意书籍的智能精修中保存常用规则。"))
                }
                ForEach(recipes) { recipe in
                    Button { selection = recipe; dismiss() } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(recipe.name).foregroundStyle(.primary)
                                Text(recipe.formats).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selection?.id == recipe.id { Image(systemName: "checkmark") }
                        }
                    }
                }
            } else { Text("无法读取方案，原有数据仍保留。").foregroundStyle(.secondary) }
            }
        }.bookPage("选择精修方案")
    }
}
struct ConversionProjectPicker:View{
    let model:Workspace
    let single:Bool
    @Binding var projects:Set<UUID>
    @State private var query=""
    var entries:[ProjectSummary]{model.projects.filter{query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.author.localizedCaseInsensitiveContains(query)}}
    var body:some View{List{
        if entries.isEmpty{ContentUnavailableView("暂无书籍",systemImage:"books.vertical")}
        ForEach(entries){book in
            Button{if projects.contains(book.id){projects.remove(book.id)}else if single{projects=[book.id]}else if projects.count<50{projects.insert(book.id)}else{model.error="每批最多 50 本。"}}label:{
                HStack{LibraryBookRow(draft:book,store:model.store);Image(systemName:projects.contains(book.id) ? "checkmark.circle.fill":"circle").foregroundStyle(projects.contains(book.id) ? Color.accentColor:Color.secondary)}
            }.buttonStyle(.plain)
        }
    }.bookPage("选择项目").searchable(text:$query).toolbar{if !single{Menu{Button("全选当前结果"){for entry in entries where projects.count<50{projects.insert(entry.id)}};Button("清空选择"){projects=[]}}label:{Image(systemName:"ellipsis.circle")}}}}
}
struct ConversionTemplatePicker:View{
    let templates:[TemplateRevision]
    @Binding var selection:UUID?
    @Environment(\.dismiss) private var dismiss
    var body:some View{List{
        Button{selection=nil;dismiss()}label:{HStack{Text("不使用模板");Spacer();if selection==nil{Image(systemName:"checkmark")}}}
        ForEach(templates){template in Button{selection=template.id;dismiss()}label:{HStack{Text(template.name);Spacer();if selection==template.id{Image(systemName:"checkmark")}}}}
    }.bookPage("完整模板")}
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
        if let count = model.queue.interrupted[id], !b.cancelled {
            Section {
                Label("上次有 \(count) 本处理中断，已暂停", systemImage: "pause.circle")
                Text("继续后会从中断的书重新处理。已完成的成品和待确认的修改都会保留。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        Section("进度"){ProgressView(value:Double(b.settled),total:Double(max(1,b.jobs.count)));LabeledContent("成品",value:"\(b.completed)/\(b.jobs.count)");LabeledContent("模板版本",value:b.template.map{"\($0.name) · v\($0.revision)"} ?? "无模板");if let recipe=b.options.refinement{LabeledContent("精修方案",value:recipe.name)};if model.queue.runningID==id{Text(b.cancelled ? "正在停止当前任务":b.paused ? "当前书完成后暂停":(b.jobs.first{$0.status == .running}?.phase?.label ?? "正在处理当前书…")).foregroundStyle(.secondary)};if !b.cancelled {if model.queue.runningID==id && !b.paused{Button("暂停队列",systemImage:"pause"){Task{await model.queue.pause(id)}}}else if b.jobs.contains(where:{$0.status == .queued || $0.status == .running}) {Button("开始 / 继续",systemImage:"play"){model.queue.start(id)}.disabled(model.queue.runningID != nil || model.queue.checking)};if b.jobs.contains(where:{[.queued,.running,.failed,.needsConfirmation].contains($0.status)}){Button("取消剩余及当前任务",role:.destructive){confirmingCancel=true}}}}
        if b.jobs.contains(where:{$0.status == .needsConfirmation}) {
            Section {
                NavigationLink{BatchPendingReview(model:model,id:id)}label:{
                    PrimaryMenuRow("待审核书籍","checkmark.bubble","\(b.jobs.filter{$0.status == .needsConfirmation}.count) 本",expanded:true)
                }
            }
        }
        Section("文件任务"){ForEach(b.jobs){j in NavigationLink{JobDetail(model:model,batchID:id,jobID:j.id)}label:{MenuRow(j.name,j.status.symbol,j.status.label+(j.phase.map{" · "+$0.label} ?? "")+" · 尝试 \(j.attempts) 次")}}}
        Section("导出与报告"){Button("刷新成品和报告"){Task{await refreshOutputs()}};if !urls.isEmpty{Button("打包成 ZIP"){Task{archive=await model.queue.archiveURL(id)}};if let archive {ShareLink(item:archive){MenuRow("分享 ZIP 成品包","archivebox")}};ShareLink(items:urls){MenuRow("分享全部成品","square.and.arrow.up","\(urls.count) 本")}};if let report{ShareLink(item:report){MenuRow("分享任务报告","doc.text")}};Text("报告含文件名及处理告警；分享前请确认隐私。") .font(.caption)}
        Section{Button("删除本地任务与成品",role:.destructive){confirmingDelete=true}.disabled(model.queue.runningID==id)}
    }else{ContentUnavailableView("任务不存在",systemImage:"tray")}}.bookPage("任务详情").task{await model.queue.refresh();await refreshOutputs()}.task(id:model.queue.runningID){while model.queue.runningID==id && !Task.isCancelled{try? await Task.sleep(for:.seconds(1));if !Task.isCancelled{await model.queue.refresh()}}}.onChange(of:batch?.settled){Task{await refreshOutputs()}}.confirmationDialog("取消当前及剩余任务？当前书会在安全检查点停止，已完成成品保留。",isPresented:$confirmingCancel){Button("取消队列",role:.destructive){Task{await model.queue.cancel(id)}}}.confirmationDialog("删除此任务、快照与成品？",isPresented:$confirmingDelete){Button("删除",role:.destructive){Task{await model.queue.remove(id);dismiss()}}} }
    func refreshOutputs() async {archive=nil;urls=await model.queue.outputURLs(id);report=await model.queue.reportURL(id)}
}
private struct BatchPendingReview: View {
    let model: Workspace
    let id: UUID
    private var pending: [AutomationJob] {
        model.queue.batches.first(where: { $0.id == id })?.jobs.filter { $0.status == .needsConfirmation } ?? []
    }
    var body: some View {
        List {
            if pending.isEmpty {
                ContentUnavailableView("暂无待审核书籍", systemImage: "checkmark.circle")
            }
            ForEach(pending) { job in
                NavigationLink { JobDetail(model: model, batchID: id, jobID: job.id) } label: {
                    MenuRow(job.name, "book", job.refinementReport.map { "\($0.changedUnits) 个变化单元" } ?? "待确认")
                }
            }
        }.bookPage("待审核书籍").task { await model.queue.refresh() }
    }
}
struct JobDetail:View {
    let model:Workspace;let batchID:UUID;let jobID:UUID
    @State private var confirm=false
    var batch:AutomationBatch?{model.queue.batches.first{$0.id==batchID}}
    var job:AutomationJob?{batch?.jobs.first{$0.id==jobID}}
    var body:some View{List{if let j=job{Section("任务"){LabeledContent("文件",value:j.name);LabeledContent("状态",value:j.status.label);if let phase=j.phase{LabeledContent("处理阶段",value:phase.label)};LabeledContent("尝试次数",value:String(j.attempts));if j.error != nil{Text("本次处理未完成，可检查文件后重试。").foregroundStyle(.secondary)};if let name=j.outputName{LabeledContent("成品",value:name)}};if let r=j.report{Section("整理报告"){LabeledContent("字符",value:"\(r.originalCharacters) → \(r.resultCharacters)");LabeledContent("章节 / 卷",value:"\(r.chapterCount) / \(r.volumeCount)");ForEach(Array(r.changes.enumerated()),id:\.offset){_,c in LabeledContent(c.rule,value:String(c.count))}}};if let refinement=j.refinementReport {
            Section("精修结果"){
                LabeledContent("方案",value:refinement.recipeName)
                LabeledContent(refinement.isEPUB ? "变化段落":"变化章节",value:String(refinement.changedUnits))
                ForEach(refinement.rules){rule in LabeledContent(rule.title,value:"\(rule.matches) 次匹配")}
                if !refinement.examples.isEmpty {
                    NavigationLink{BatchRefinementExamples(report:refinement)}label:{MenuRow("修改前后","rectangle.split.2x1")}
                }
            }
        };if let name=j.outputName,name.lowercased().hasSuffix(".epub"),j.outputDigest != nil,
            [.completed,.completedWithWarnings].contains(j.status){
            Section("成品"){NavigationLink{BatchOutputReader(model:model,batchID:batchID,jobID:jobID)}label:{MenuRow("阅读实际成品","book")}}
        };if !j.warnings.isEmpty{Section("警告"){ForEach(Array(j.warnings.enumerated()),id:\.offset){_,w in Text(w)}}};if batch?.cancelled==false && j.staged && [.needsConfirmation,.failed].contains(j.status){Button(j.status == .needsConfirmation ? "确认修改并重新加入队列":"重新加入队列"){if j.status == .needsConfirmation{confirm=true}else{Task{await model.queue.retry(batchID,job:jobID,confirmed:false)}}}};if !j.staged{Text("输入快照未建立，请重新选择该文件建立新任务。") .font(.caption)}}}.bookPage("单本任务").confirmationDialog("允许报告中的文本修改？",isPresented:$confirm){Button("确认并重试"){Task{await model.queue.retry(batchID,job:jobID,confirmed:true)}}} }
}
private struct BatchRefinementExamples: View {
    let report: AutomationRefinementReport
    var body: some View {
        List {
            ForEach(report.examples) { example in
                Section(example.title) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("修改前").font(.caption).foregroundStyle(.secondary)
                        Text(example.before).textSelection(.enabled)
                        Divider()
                        Text("修改后").font(.caption).foregroundStyle(.secondary)
                        Text(example.after).textSelection(.enabled)
                    }.padding(.vertical, 4)
                }
            }
            Section { Text("最多展示二十个变化单元的首处差异。·、□、⇥、↵ 表示空白字符。").font(.footnote).foregroundStyle(.secondary) }
        }.bookPage("修改前后")
    }
}

private struct BatchOutputReader: View {
    let model: Workspace
    let batchID: UUID
    let jobID: UUID
    @State private var publication: IndexedPublication?
    @State private var failed = false

    var body: some View {
        Group {
            if let publication { OutputPreview(publication: publication) }
            else if failed { ContentUnavailableView("成品无法读取", systemImage: "exclamationmark.triangle") }
            else { ProgressView("正在验证成品") }
        }.task {
            do { publication = try await model.queue.engine.previewOutput(batchID, job: jobID) }
            catch { failed = true; model.queue.error = UserFacingError.message(error) }
        }
    }
}

private extension JobStatus {
    var label:String{switch self{case .queued:"等待";case .running:"处理中";case .needsConfirmation:"待确认";case .failed:"失败";case .completed:"完成";case .completedWithWarnings:"完成，有警告";case .cancelled:"已取消"}}
    var symbol:String{switch self{case .queued:"clock";case .running:"hourglass";case .needsConfirmation:"exclamationmark.bubble";case .failed:"exclamationmark.triangle";case .completed:"checkmark.circle";case .completedWithWarnings:"checkmark.seal";case .cancelled:"xmark.circle"}}
}
