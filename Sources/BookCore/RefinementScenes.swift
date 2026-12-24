import Foundation

public struct RefinementScene: Identifiable, Sendable {
    public let recipe: RefinementRecipe
    public var id: UUID { recipe.id }
    public let purpose: String
    public let example: String
    public let review: String
    public let version = 1
    private init(_ number: Int, _ title: String, _ rules: [RefinementPreset], _ use: String, _ example: String, _ review: String) {
        let key = UUID(uuidString:"b4a10000-0000-4000-8000-00000000000\(number)")!
        recipe = try! RefinementRecipe(name:title, presets:rules, id:key)
        self.purpose = use
        self.example = example
        self.review = review
    }
    public static let all: [Self] = [
        .init(1,"TXT 基础净化",[.proseClean],"清除行尾空白、零宽空格，连续空行保留一行。","江水··↵↵↵归船 → 江水↵↵归船","核对有意留白，标记的诗歌和后记保留。"),
        .init(2,"网文残留整理",[.downloadHints],"仅处理独占整行的已知翻页与下载提示。","本章未完，点击下一页 → 删除提示行","集中核对删除内容。带网址的句子和后记保留。其他提示可逐处审核。"),
        .init(3,"段落断行修复",[.proseJoin],"合并疑似被硬换行截断的长中文句。","……划过沉静的河↵面，终于靠岸。 → ……划过沉静的河面，终于靠岸。","核对长对白、无标记诗句和列表。"),
        .init(4,"章节与分卷整理",[.outline],"按已有卷名和章名生成目录，保留重复标题。","第一卷 春 → 第一章 雨 → 第二章 晴","只拆分未分章正文，不覆盖已有章节结构。"),
        .init(5,"繁简与文字规范",[.simplify],"将正文繁体转为简体，也可在规则页切换方向。","風過山林 → 风过山林","逐书核对人名、地名、引文和异体字。"),
        .init(6,"EPUB 保守精修",[.zeroWidthSpace,.epubAudit],"仅移除可编辑正文零宽空格并核对链接。","晚⟦零宽空格⟧风 → 晚风","核对资源诊断、目录和原有排版。"),
        .init(7,"图文与注释保留",[.zeroWidthSpace,.illustrationAudit],"核对插图、脚注引用、回链和资源风险，清理普通段落零宽空格。","正文移除零宽空格，图片与脚注仍在原位","核对无明确标记的评论和缺少回链的注释。"),
        .init(8,"诗歌散文保留",[.zeroWidthSpace],"仅清理零宽空格，保留空行、缩进和诗节。","月⟦零宽空格⟧白↵↵潮生 → 月白↵↵潮生","零宽空格可能有断词用途，请预览后确认。")
    ]
    public static func recommended(_ report: RefinementReport) -> Self {
        if report.isEPUB { return all[5] }
        if report.findings.contains(where: { $0.issue == .possibleNotice }) { return all[1] }
        if report.findings.contains(where: { $0.issue == .wrappedLine }) { return all[2] }
        return all[0]
    }
}

extension RefinementRecipe {
    public var formats: String {
        supports(.txt) ? (supports(.epub) ? "TXT / EPUB" : "TXT") : "EPUB"
    }
}

extension RefinementPreset {
    var isAudit: Bool { self == .epubAudit || self == .illustrationAudit }
}

enum SceneText {
    static let notices = Set(["本章未完，点击下一页","本章未完，點擊下一頁","本章未完，点击下一页继续阅读","请下载本站客户端继续阅读","请下载客户端继续阅读"])
    static func transform(_ preset: RefinementPreset, _ text: String, removed: (Int,String) -> Void = { _,_ in }) throws -> (String,Int) {
        guard text.utf8.count <= ZIP.entryLimit else { throw BookError.limit("scene text") }
        var chunks = [String](), editable = [String](), count = 0, protected = false
        func flush(beforeBoundary: Bool = false) throws {
            guard !editable.isEmpty else { return }
            var result = editable.joined(separator:"\n")
            editable.removeAll(keepingCapacity:true)
            switch preset {
            case .proseClean:
                for op: EditorOperation in [.refineText(.trailingWhitespace),.refineLiteral(.init("\u{200B}","")),.refineText(.extraBlankLines)] {
                    let next = try SmartRefinement.transform(op,in:result)
                    result = next.0; count += next.1
                }
                // A protected line is joined to this run with its own LF.
                if beforeBoundary, result.hasSuffix("\n\n") {
                    result.removeLast()
                    count += 1
                }
            case .proseJoin:
                let pair = try TextQualityHints.joinWrapped(result)
                result = pair.0; count += pair.1
            case .simplify, .traditionalize:
                let transform = StringTransform(preset == .simplify ? "Traditional-Simplified" : "Simplified-Traditional")
                guard let converted = result.applyingTransform(transform,reverse:false) else { throw BookError.unsupported("script conversion") }
                if result != converted { count += 1; result = converted }
            case .downloadHints: break
            default: throw BookError.invalid("scene operation")
            }
            chunks.append(result)
        }
        for (i,line) in text.components(separatedBy:"\n").enumerated() {
            if i.isMultiple(of:256) { try Task.checkCancellation() }
            let key = line.trimmingCharacters(in:.whitespaces)
            if TextTransform.isHeading(key) { protected = false }
            let marker = key.trimmingCharacters(in:CharacterSet(charactersIn:"【】[]"))
            if ["作者后记","作者後記","后记","後記","作者的话","书评","章评","段评","诗歌","诗词","诗节"].contains(where:{ marker.hasPrefix($0) }) {
                protected = true
            }
            if ["诗歌结束","诗词结束","后记结束","书评结束","正文"].contains(marker) { protected = false }
            let list = key.range(of:#"^(?:[•·*—\-“「『]|[（(]?[0-9一二三四五六七八九十]+[）).、])"#,options:.regularExpression) != nil
            if protected || AnnotationMarkers.textKind(key) != nil || TextTransform.isHeading(key) ||
               (preset == .proseJoin && (list || key.contains("”") || key.contains("」"))) {
                try flush(beforeBoundary:true)
                chunks.append(line)
            } else if preset == .downloadHints && notices.contains(key) {
                removed(i,key)
                count += 1
            } else { editable.append(line) }
        }
        try flush()
        return (chunks.joined(separator:"\n"), count)
    }

    static func outline(_ c: Chapter) throws -> [Chapter] {
        let source = Book(title:c.title,author:"",chapters:[c],format:.txt,source:Data(),resources:[:])
        return try TextTransform.preview(source,plan:TextPlan()).proposed.chapters
    }
}
