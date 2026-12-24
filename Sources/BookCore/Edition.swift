import Foundation

public enum Ornament: String, CaseIterable, Codable, Sendable { case line, stars, space }
public struct ReadingStyle: Codable, Sendable {
    public var mixed = true, opening = true, numbered = true, ornateVolume = true
    public var quoteRule = true, verse = true, captionAbove = false, backlinks = true
    public var quoteIndent = 1.5, quoteScale = 0.94, pictureWidth = 88.0, captionScale = 0.85
    public var volumeSpace = 18.0
    public var pictureAlignment = TextAlignment.center
    public var separator = Ornament.line
    public init() {}
    func css() throws -> String {
        for (v, range) in [(quoteIndent,0...5),(quoteScale,0.6...1.6),(pictureWidth,20...100),(captionScale,0.6...1.5),(volumeSpace,0...40)] {
            guard v.isFinite, range.contains(v) else { throw BookError.invalid("reading style") }
        }
        guard pictureAlignment != .justify else { throw BookError.invalid("picture alignment") }
        var s = "blockquote{margin-inline:\(quoteIndent)em;font-size:\(quoteScale)em;padding-inline-start:0.8em;"
        s += quoteRule ? "border-inline-start:0.15em solid currentColor;}" : "border-inline-start:none;}"
        if mixed { s += "body{line-break:strict;word-break:normal;overflow-wrap:break-word;text-autospace:normal;}" }
        if opening { s += "h1+p,h2+p{text-indent:0;}h1+p::first-letter{font-size:1.4em;}" }
        if numbered { s += ".bc-number{display:block;font-size:0.68em;letter-spacing:0.16em;margin-bottom:0.65em;}" }
        s += "h1.bc-volume,.volume-title{margin-top:\(volumeSpace)%;text-align:center;break-before:page;}"
        if ornateVolume { s += ".bc-volume::after,.volume-title::after{display:block;content:'◇';font-size:0.7em;margin-top:1.6em;}" }
        if verse { s += ".poem,.verse,.stanza,.bc-verse,.poem p,.verse p{white-space:pre-wrap;text-indent:0;line-height:2;}.bc-verse:empty{min-height:2em;margin:0;}" }
        s += "hr,.bc-scene{border:0;margin:2em auto;width:33%;text-align:center;text-indent:0;}"
        switch separator {
        case .line: s += "hr,.bc-scene{border-top:1px solid currentColor;}"
        case .stars: s += "hr::after,.bc-scene:empty::after{content:'⁕　⁕　⁕';}"
        case .space: s += "hr,.bc-scene{margin:3em auto;}"
        }
        let a = pictureAlignment
        s += "figure img,p>img:only-child{display:block;width:\(pictureWidth)%;max-width:100%;height:auto;margin-left:\(a == .left ? "0":"auto");margin-right:\(a == .right ? "0":"auto");}"
        s += "figcaption{font-size:\(captionScale)em;text-align:\(a.rawValue);line-height:1.6;}"
        if captionAbove { s += "figure{display:flex;flex-direction:column;}figcaption{order:-1;}" }
        if backlinks { s += "a[role=doc-backlink],.bc-backlink,aside a{font-size:0.9em;text-decoration:underline;font-weight:bold;}a[role=doc-noteref],.bc-ref{font-size:0.78em;vertical-align:super;}" }
        return s
    }
}

public enum SourceLayout: String, CaseIterable, Codable, Sendable {
    case qidian, fanqie, qimao, weRead, douban, kindle
    public var title: String {
        switch self {case .qidian:"起点";case .fanqie:"番茄";case .qimao:"七猫";case .weRead:"微信读书";case .douban:"豆瓣读书";case .kindle:"亚马逊 / Kindle"}
    }
    // Use the edition's ink and paper. These are editorial layouts, not source attribution.
    var headingStyle: String {
        switch self {
        case .qidian: "font-size:1.45em;text-align:center;letter-spacing:0.2em"
        case .fanqie: "font-size:1.6em;text-align:left;font-family:sans-serif"
        case .qimao: "font-size:1.3em;text-align:center;border:1px solid currentColor;padding:0.6em"
        case .weRead: "font-size:1.2em;text-align:left;letter-spacing:0.1em;font-family:sans-serif"
        case .douban: "font-size:1.5em;text-align:left;font-family:serif;border-top:3px double currentColor;padding:0.5em 0"
        case .kindle: "font-size:1.35em;text-align:center;font-family:serif;font-weight:400"
        }
    }
    func rowStyle(_ field: InfoField) -> String {
        let lead = field == .title || field == .author || field == .subtitle
        var rules = "text-indent:0;white-space:pre-wrap;line-height:1.65;"
        rules += lead && (self == .qidian || self == .kindle || self == .qimao) ? "text-align:center;" : "text-align:left;"
        if field == .title { rules += "font-size:1.15em;font-weight:600;" }
        if field == .synopsis { return rules + "border-top:1px solid currentColor;padding:1em 0;margin:1.5em 0;" }
        switch self {
        case .qidian: return rules + "margin:0.65em 0;"
        case .qimao: return rules + "margin:0.5em 0;padding:0 0.6em;"
        case .fanqie: return rules + (field == .serialStatus || field == .category ? "font-weight:700;" : "margin:0.75em 0;")
        case .weRead: return rules + "font-family:sans-serif;margin:0.9em 0;"
        case .douban: return rules + "font-family:serif;margin:0.35em 0;"
        case .kindle: return rules + (field == .asin || field == .isbn ? "font-family:monospace;" : "margin:0.8em 0;")
        }
    }

    public var page: InfoPage {
        var fields: [InfoField] = [.title,.subtitle,.author]
        switch self {
        case .qidian: fields += [.category,.wordCount,.chapterCount,.serialStatus,.listedDate,.tags,.platformID]
        case .fanqie: fields += [.tags,.category,.serialStatus,.wordCount,.updated,.platformID]
        case .qimao: fields += [.category,.serialStatus,.listedDate,.updated,.wordCount,.chapterCount,.platformID]
        case .weRead: fields += [.translator,.publisher,.published,.language,.platformID,.isbn]
        case .douban: fields += [.translator,.publisher,.published,.isbn,.rating,.ratingCount,.tags]
        case .kindle: fields += [.translator,.asin,.isbn,.language,.published,.publisher]
        }
        fields += [.source,.sourceURL,.synopsis]
        var result = InfoPage()
        result.items = fields.map { InfoItem($0) }
        result.layout = self
        return result
    }
}

public enum Edition: String, Codable, Sendable, CaseIterable {
    case serial, song, modern, large, paper, notes
    public var title: String {
        switch self {case .serial:"清爽网文";case .song:"经典宋体";case .modern:"现代简约";case .large:"大字舒读";case .paper:"纸感典藏";case .notes:"资料批注"}
    }
    private var index:Int { Self.allCases.firstIndex(of:self)! }
    public var typography: Typography {
        let i = index
        var t = Typography(), r = ReadingStyle()
        t.font = [.system,.serif,.sansSerif,.system,.serif,.serif][i]
        t.sizeEm = [1.02,1,1,1.36,1.06,1][i]
        t.lineHeight = [1.8,1.86,1.55,1.95,1.92,1.72][i]
        t.paragraphSpacing = [0.56,0.4,0.8,0.75,0.46,0.65][i]
        t.indent = [2,2,0,1.5,2,0][i]
        t.marginEm = [1,1.45,1.2,0.75,1.8,1.3][i]
        t.headingSizeEm = [1.42,1.55,1.65,1.42,1.58,1.35][i]
        t.headingAlignment = self == .modern || self == .notes ? .left : .center
        t.headingWeight = self == .song ? 500 : 700
        t.headingBefore = [1.5,2.5,0.7,1,3,1.3][i]
        t.headingAfter = [1.2,1.4,1,1,1.8,0.8][i]
        t.headingFont = self == .notes ? .sansSerif : t.font
        t.headingKeepNext = true; t.widows = 2; t.orphans = 2
        t.notes = .subtle; t.comments = .subtle
        if self == .paper { t.background = "#FAF4E6"; t.foreground = "#3E3028"; t.headingColor = "#803C2A" }
        if self == .song { t.letterSpacingEm = 0.04 }
        r.numbered = self != .modern
        r.ornateVolume = self == .paper || self == .song
        r.separator = self == .serial ? .stars : self == .modern ? .space : .line
        r.pictureWidth = [90,82,100,100,76,94][i]
        r.captionScale = self == .large ? 1 : 0.86
        r.quoteRule = self != .song
        r.quoteIndent = self == .notes ? 0.7 : 1.5
        r.quoteScale = self == .large ? 1 : 0.93
        r.volumeSpace = [14,18,10,12,24,8][i]
        t.reading = r
        return t
    }
    public var jacket: FrontPage {
        var page = FrontPage()
        page.foreground = ["#19483F","#472E19","#173049","#20352E","#69392F","#18304D"][index]
        page.background = ["#DDEDE5","#F6EDDC","#E6F0F9","#F6F7EC","#F3E1BF","#E0E6F0"][index]
        page.paddingTop = [12,18,10,14,18,9][index]
        page.horizontalPadding = 9
        var title = FrontBlock(.text,name:"书名",value:.init(.title))
        title.size = [2,2.1,2.4,2.5,2.1,1.9][index]
        title.font = typography.font ?? .serif
        title.weight = self == .song ? 500 : 700
        title.alignment = typography.headingAlignment ?? .center
        title.letterSpacing = self == .paper ? 0.12 : 0.04
        var author = FrontBlock(.text,name:"作者",value:.init(.author))
        author.alignment = title.alignment; author.font = title.font
        var rule = FrontBlock.make(.divider)
        rule.width = [30,46,90,25,35,100][index]
        rule.color = page.foreground; rule.rule = [.solid,.double,.solid,.dotted,.wave,.dashed][index]
        var picture = FrontBlock.make(.cover); picture.width = 38
        page.blocks = [picture,title,rule,author]
        return page
    }
    public func template(layout: SourceLayout? = nil) -> TemplateRevision {
        var design = BookDesign(), recipe = TemplateRecipe()
        design.edition = self
        design.typography = typography
        var front = jacket
        front.background = self == .paper ? "#FAF4E6" : "#FFFFFF"
        front.blocks?.removeFirst()
        front.blocks?[0].size = 1.65
        var translator = FrontBlock(.text,name:"译者",value:.init(.translator,prefix:"译者　"))
        translator.size = 0.9
        front.blocks?.append(translator)
        if self == .paper { front.blocks?.append(.make(.seal)) }
        design.frontPages = [front]
        var info = InfoPage()
        info.items = [InfoField.title,.subtitle,.author,.translator,.publisher,.published,.category,.source,.sourceURL,.synopsis,.chapterCount,.wordCount].map { InfoItem($0) }
        design.infoPage = layout?.page ?? info
        recipe.design = design; recipe.output = .epub
        return TemplateRevision(id:UUID(uuidString:"e7100000-0000-4000-8000-00000000000\(index)")!,revision:1,
            name:title,kind:.complete,recipe:recipe,created:Date(timeIntervalSince1970:0))
    }
}

extension TemplateRevision {
    public static func preview(name:String, recipe:TemplateRecipe, kind:TemplateKind = .complete) -> Self {
        .init(id:UUID(),revision:1,name:name,kind:kind,recipe:recipe,created:Date())
    }
}

extension BookEngine {
    static func paragraphs(_ text:String,title:String,semantic:Bool=true)throws->String {
        var poem=false, html=""
        for (index,line) in text.components(separatedBy:"\n").enumerated() {
            let value=try escape(line)
            if index == 0 && line.trimmingCharacters(in:.whitespaces)==title {
                if semantic && TextTransform.isVolumeHeading(title) {
                    html += "<h1 class=\"bc-volume\">\(value)</h1>"
                } else if semantic, let r=line.range(of:#"^\s*第[零〇一二三四五六七八九十百千万两0-9]+[章节回](?=.+)"#,options:.regularExpression) {
                    html += "<h1><span class=\"bc-number\">\(try escape(String(line[r])))</span>\(try escape(String(line[r.upperBound...])))</h1>"
                } else { html += "<h1>\(value)</h1>" }
            } else {
                if line == "【诗歌】" { poem=true }
                let attr = !semantic ? "" : poem ? " class=\"bc-verse\"" : (line == "***" || line == "* * *" ? " class=\"bc-scene\"" : "")
                html += "<p\(attr)>\(value)</p>"
                if line == "【诗歌结束】" { poem=false }
            }
        }
        return html
    }
}
