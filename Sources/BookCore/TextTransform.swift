import Foundation

public enum ScriptConversion: String, Codable, Sendable { case none, simplified, traditional }
public struct ReplaceRule: Codable, Sendable {
    public var pattern: String
    public var replacement: String
    public var regex: Bool
    public init(_ pattern: String, _ replacement: String, regex: Bool = false) { self.pattern=pattern; self.replacement=replacement; self.regex=regex }
}
public struct TextPlan: Codable, Sendable {
    public var detectChapters = true
    public var chaptersPerVolume: Int? = nil
    public var charactersPerVolume: Int? = nil
    public var trimTrailingWhitespace = false
    public var collapseBlankLines = false
    public var joinWrappedLines = false
    public var replacements: [ReplaceRule] = []
    public var script: ScriptConversion = .none
    public init() {}
}
public struct TextChange: Codable, Sendable, Equatable {
    public let rule: String
    public let count: Int
}
public struct TextReport: Codable, Sendable {
    public let originalCharacters: Int
    public let resultCharacters: Int
    public let chapterCount: Int
    public let volumeCount: Int
    public let changes: [TextChange]
    public let warnings: [String]
    public let requiresConfirmation: Bool
}
public struct TextPreview: Sendable {
    public let original: Book
    public let proposed: Book
    public let report: TextReport
    public func accept(confirmChanges: Bool = false) throws -> Book {
        guard !report.requiresConfirmation || confirmChanges else { throw BookError.invalid("confirm text changes") }
        return proposed
    }
}
public enum TextTransform {
    private static let heading = try! NSRegularExpression(pattern: #"^\s*(?:第[零〇一二三四五六七八九十百千万两兩0-9]{1,12}[章节節回卷部篇](?:\s*[^。！？!?；;]{0,64})?|(?:序章|楔子|前言|后记|後記|尾声|尾聲|番外)(?:\s*[^。！？!?；;]{0,48})?)\s*$"#)
    private static let volume = try! NSRegularExpression(pattern: #"^\s*第[零〇一二三四五六七八九十百千万两兩0-9]{1,12}[卷部]"#)
    private static let number = try! NSRegularExpression(pattern: #"^第([零〇一二三四五六七八九十百千万两兩0-9]{1,12})[章节節回]"#)
    static func chapterNumber(_ raw:String)->Int? {
        if let n=Int(raw) {return n}
        let digits:[Character:Int]=["零":0,"〇":0,"一":1,"二":2,"两":2,"兩":2,"三":3,"四":4,"五":5,"六":6,"七":7,"八":8,"九":9]
        let units:[Character:Int]=["十":10,"百":100,"千":1000]
        if raw.allSatisfy({digits[$0] != nil}) {return raw.reduce(0){$0*10+digits[$1]!}}
        func section(_ s:Substring)->Int? {
            if s.isEmpty{return 0};var sum=0,pending:Int?,lastUnit=10_000
            for c in s {if let d=digits[c] {if pending != nil && pending != 0 {return nil};pending=d}
                else if let u=units[c],u<lastUnit {guard pending != 0, pending != nil || (u==10 && sum==0) else{return nil};sum+=(pending ?? 1)*u;pending=nil;lastUnit=u}
                else{return nil}}
            return sum+(pending ?? 0)
        }
        let parts=raw.split(separator:"万",omittingEmptySubsequences:false)
        if parts.count==1{return section(parts[0])}
        if parts.count==2,let high=section(parts[0]),high>0,let low=section(parts[1]){return high*10_000+low};return nil
    }
    static func match(_ regex: NSRegularExpression,_ s: String) -> Bool { regex.firstMatch(in:s,range:NSRange(s.startIndex...,in:s)) != nil }
    static func isHeading(_ s: String) -> Bool { s.utf16.count<=100 && match(heading,s) }
    static func isVolumeHeading(_ s: String) -> Bool { match(volume, s) }
    static func numberedChapter(_ s: String) -> Int? {
        guard let result = number.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let range = Range(result.range(at: 1), in: s) else { return nil }
        return chapterNumber(String(s[range]))
    }
    // Conservative regex subset: no groups, alternation, escapes with backreferences,
    // or multiple quantifiers. Limit each line and total input before ICU evaluation.
    static func replacement(_ rule: ReplaceRule, in text: String) throws -> (String,Int) {
        guard !rule.pattern.isEmpty, rule.pattern.utf8.count<=256, rule.replacement.utf8.count<=4096, !rule.replacement.contains("\0") else { throw BookError.invalid("replacement rule") }
        if !rule.regex {
            var count=0, cursor=text.startIndex, bytes=0, result=""
            while let range=text.range(of:rule.pattern,options:.literal,range:cursor..<text.endIndex) {
                let part=text[cursor..<range.lowerBound]; bytes += part.utf8.count+rule.replacement.utf8.count
                guard bytes<=ZIP.entryLimit, count<200_000 else { throw BookError.limit("replacement expansion") }
                result += part; result += rule.replacement; count += 1; cursor=range.upperBound
            }
            let tail=text[cursor...]; guard bytes+tail.utf8.count<=ZIP.entryLimit else { throw BookError.limit("replacement size") }; result += tail
            return (result,count)
        }
        guard text.utf8.count<=2*1024*1024, !rule.pattern.contains(where:{ "(){}|\\".contains($0) }), rule.pattern.filter({ "*+?".contains($0) }).count<=1 else { throw BookError.unsupported("regex outside bounded subset") }
        let regex=try NSRegularExpression(pattern:rule.pattern); var count=0, bytes=0, output=[String]()
        for line in text.components(separatedBy:"\n") {
            guard line.utf16.count<=2048 else { throw BookError.limit("regex line length") }
            let range=NSRange(line.startIndex...,in:line), n=regex.numberOfMatches(in:line,range:range)
            guard count+n<=200_000, bytes+line.utf8.count+n*rule.replacement.utf8.count+1<=ZIP.entryLimit else { throw BookError.limit("regex expansion") }
            let value=regex.stringByReplacingMatches(in:line,range:range,withTemplate:NSRegularExpression.escapedTemplate(for:rule.replacement)); count += n; bytes += value.utf8.count+1; output.append(value)
        }
        return (output.joined(separator:"\n"),count)
    }
    public static func preview(_ book: Book, plan: TextPlan = TextPlan()) throws -> TextPreview {
        guard book.format == .txt else { throw BookError.unsupported("EPUB text transformation requires explicit TXT projection") }
        guard plan.replacements.count<=32, (plan.chaptersPerVolume.map({ (1...10000).contains($0) }) ?? true), (plan.charactersPerVolume.map({ (1000...10_000_000).contains($0) }) ?? true), plan.chaptersPerVolume==nil || plan.charactersPerVolume==nil else { throw BookError.invalid("text plan") }
        let original=book.chapters.map(\.text).joined(separator:"\n"); var text=original, changes=[TextChange](), warnings=[String]()
        guard text.utf8.count<=ZIP.entryLimit else { throw BookError.limit("text size") }
        func record(_ name:String,_ count:Int) { if count>0 { changes.append(TextChange(rule:name,count:count)) } }
        if plan.trimTrailingWhitespace {
            var n=0; text=text.components(separatedBy:"\n").map { line in var v=line; while let c=v.last, c==" " || c=="\t" || c=="　" { v.removeLast() }; if v != line { n += 1 }; return v }.joined(separator:"\n"); record("trim trailing whitespace (lines)",n)
        }
        if plan.collapseBlankLines || plan.joinWrappedLines {
            var lines=[String](), blanks=0, joins=0, bounded=0
            for line in text.components(separatedBy:"\n") {
                if plan.collapseBlankLines, line.isEmpty, lines.last=="" { blanks += 1; continue }
                if plan.joinWrappedLines, let last=lines.last, !last.isEmpty, !line.isEmpty, !isHeading(last), !isHeading(line), last.utf8.count<=4096, last.count>=20, let end=last.last, !"。！？!?；;：:….”’」』".contains(end), let first=line.first, !first.isWhitespace { lines[lines.count-1] += line; joins += 1 } else { if plan.joinWrappedLines, (lines.last?.utf8.count ?? 0)>4096 {bounded+=1};lines.append(line) }
            }
            text=lines.joined(separator:"\n"); record("blank lines removed",blanks); record("heuristic line joins",joins)
            if bounded>0 {warnings.append("Long joined paragraphs capped at a 4096-byte join boundary; review remaining breaks.")}
            if joins>0 { warnings.append("Review heuristic line joins; paragraph boundaries may change.") }
        }
        for (i,rule) in plan.replacements.enumerated() { let (v,n)=try replacement(rule,in:text); text=v; record("replacement \(i+1) matches",n) }
        if plan.script != .none {
            let transform=StringTransform(plan.script == .simplified ? "Traditional-Simplified" : "Simplified-Traditional")
            guard let converted=text.applyingTransform(transform,reverse:false) else { throw BookError.unsupported("script conversion") }
            if converted != text { text=converted; record("script conversion (document)",1); warnings.append("ICU script conversion is not context-aware OpenCC; review names and ambiguous words.") }
        }
        guard text.utf8.count<=ZIP.entryLimit else { throw BookError.limit("transformed text size") }
        var chapters=[Chapter](), buffer=[String](), title=book.title, currentVolume:String?=nil, seen=Set<String>(), previous:Int?=nil, headingCount=0
        func flush() { if !buffer.isEmpty { chapters.append(Chapter(title:title,text:buffer.joined(separator:"\n"),volume:currentVolume)); buffer.removeAll(keepingCapacity:true) } }
        for line in text.components(separatedBy:"\n") {
            if plan.detectChapters && isHeading(line) {
                flush(); title=line.trimmingCharacters(in:.whitespaces); headingCount += 1
                guard headingCount<ZIP.countLimit-8 else { throw BookError.limit("chapter count") }
                if match(volume,title) { currentVolume=title; previous=nil; seen.removeAll() }
                else {
                    if !seen.insert(title).inserted && warnings.count<100 { warnings.append("Duplicate heading: \(title)") }
                    if let m=number.firstMatch(in:title,range:NSRange(title.startIndex...,in:title)), let r=Range(m.range(at:1),in:title), let value=chapterNumber(String(title[r])) {
                        if let p=previous, value != p+1, warnings.count<100 { warnings.append("Chapter sequence: \(p) → \(value)") }; previous=value
                    } else { previous=nil }
                }
            }
            buffer.append(line)
        }
        flush()
        if headingCount==0 && plan.detectChapters { warnings.append("No recognized chapter headings; retained as one section.") }
        if let size=plan.chaptersPerVolume {
            var index=0
            chapters=chapters.map { c in if c.volume != nil { return c }; defer { index += 1 }; return Chapter(title:c.title,text:c.text,volume:"第\(index/size+1)卷（自动）") }
        }
        if let size=plan.charactersPerVolume {
            var volume=1,used=0
            chapters=chapters.map { c in
                guard c.volume==nil else{return c};let count=c.text.count
                if used>0 && used+count>size {volume+=1;used=0};used+=count
                if count>size && warnings.count<100 {warnings.append("Chapter exceeds volume target: \(c.title)")}
                return Chapter(title:c.title,text:c.text,volume:"第\(volume)卷（自动）")
            }
        }
        let proposed=Book(title:book.title,author:book.author,chapters:chapters,format:.txt,source:book.source,resources:book.resources,details:book.details)
        let reconstructed=chapters.map(\.text).joined(separator:"\n")
        guard reconstructed==text else { throw BookError.invalid("chapter split changed text") }
        return TextPreview(original:book,proposed:proposed,report:TextReport(originalCharacters:original.count,resultCharacters:text.count,chapterCount:chapters.count,volumeCount:Set(chapters.compactMap(\.volume)).count,changes:changes,warnings:warnings,requiresConfirmation:original != text || headingCount>0 || plan.chaptersPerVolume != nil || plan.charactersPerVolume != nil))
    }
}
