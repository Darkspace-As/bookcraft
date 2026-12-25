import Foundation

public enum BibliographicField:String,CaseIterable,Codable,Sendable {
    case title,subtitle,author,translator,cover,synopsis,category,tags,language,serialStatus,sourceWords
    case publisher,published,listedDate,updated,isbn,platformID,asin,sourceURL,sourceName
    public var label:String{
        switch self{
        case .title:"书名";case .subtitle:"副标题";case .author:"作者";case .translator:"译者";case .cover:"封面"
        case .synopsis:"简介";case .category:"类型";case .tags:"标签";case .language:"语言";case .serialStatus:"连载状态"
        case .sourceWords:"来源字数";case .publisher:"出版社";case .published:"出版时间";case .listedDate:"上架日期"
        case .updated:"内容更新";case .isbn:"ISBN";case .platformID:"平台 ID";case .asin:"ASIN";case .sourceURL:"来源链接";case .sourceName:"来源"
        }
    }
}
public struct FieldOrigin:Codable,Equatable,Sendable {
    public let source:String, fetched:Date, manual:Bool
    public let indexChecked:String?
    public let archiveDate:String?
    init(source:String,fetched:Date,manual:Bool,indexChecked:String?=nil,archiveDate:String?=nil){
        self.source=source;self.fetched=fetched;self.manual=manual;self.indexChecked=indexChecked;self.archiveDate=archiveDate
    }
}
public struct BookCandidate:Sendable,Identifiable {
    public let id:URL, values:[BibliographicField:String], fetched:Date
    public let isCopied:Bool
    public let indexChecked:String?
    public let archiveDate:String?
    init(id:URL,values:[BibliographicField:String],fetched:Date,isCopied:Bool=false,indexChecked:String?=nil,archiveDate:String?=nil){
        self.id=id;self.values=values;self.fetched=fetched;self.isCopied=isCopied;self.indexChecked=indexChecked;self.archiveDate=archiveDate
    }
    public var name:String{values[.title] ?? values[.asin] ?? values[.platformID] ?? ""}
    public func conflicts(with draft:ProjectDraft)->[BibliographicField] {
        let identity:[BibliographicField]=[.title,.author,.translator,.isbn,.publisher,.published,.asin,.sourceURL,.platformID]
        return identity.filter{field in
            let a=draft.metadata(field),b=values[field] ?? ""
            guard !a.isEmpty,!b.isEmpty else{return false}
            if field == .title && draft.isFilenameTitle{return false}
            if field == .sourceURL && BookSource.sameWork(a,b) {return false}
            if field == .isbn {return Bibliography.isbn(a) != Bibliography.isbn(b)}
            if field == .published {
                let x=Bibliography.precision(a) ?? a,y=Bibliography.precision(b) ?? b
                return !(x.hasPrefix(y) || y.hasPrefix(x))
            }
            return a.caseInsensitiveCompare(b) != .orderedSame
        }
    }
    public func missingFields(in draft:ProjectDraft)->Set<BibliographicField>{
        Set(values.keys.filter{field in
            field != .cover && !draft.locked(field) &&
                (draft.metadata(field).isEmpty || (field == .title && draft.isFilenameTitle))
        })
    }
    public func suggested(for draft:ProjectDraft)->Set<BibliographicField>{
        guard !isCopied else{return []}
        let matches=conflicts(with:draft).isEmpty
        let exact=draft.metadata(.sourceURL)==id.absoluteString || BookSource.sameWork(draft.metadata(.sourceURL),id.absoluteString)
        let isbn=values[.isbn].flatMap(Bibliography.isbn)
        let sameISBN=isbn != nil && isbn==Bibliography.isbn(draft.metadata(.isbn))
        let sameAuthor=values[.author]==draft.author && !draft.author.isEmpty && values[.title]==draft.title
        guard matches,(exact || sameISBN || sameAuthor) else{return []}
        return missingFields(in:draft)
    }
}

extension ProjectDraft {
    public func metadata(_ field:BibliographicField)->String{
        switch field {
        case .title:return title
        case .author:return author
        case .cover:return design?.coverImage==nil ? "":"项目封面"
        default:return details?.rows.first{$0.0==field.label}?.1 ?? ""
        }
    }
    public func locked(_ field:BibliographicField)->Bool{origins?[field.rawValue]?.manual==true}
    var isFilenameTitle:Bool{title==(filename as NSString).deletingPathExtension && !locked(.title)}
    public mutating func recordManualChanges(from old:ProjectDraft){
        for field in BibliographicField.allCases {
            let change=field == .cover ? design?.coverImage != old.design?.coverImage:metadata(field) != old.metadata(field)
            if change{
                if origins==nil{origins=[:]}
                origins?[field.rawValue]=FieldOrigin(source:"手动填写",fetched:Date(),manual:true)
            }
        }
    }
    public var outputStem:String{
        let full=useAuthorFilename==true && !author.isEmpty ? title+" — "+author:title
        let raw=full.unicodeScalars.map{CharacterSet.controlCharacters.contains($0) || "/\\:*?\"<>|".unicodeScalars.contains($0) ? "_":String($0)}.joined()
        var name=String(raw.prefix(80)).trimmingCharacters(in:.whitespacesAndNewlines)
        while name.utf8.count>235{name.removeLast()}
        return name.isEmpty || name=="." || name==".." ? "BookCraft":name
    }
}

extension BookDetails {
    mutating func apply(_ field:BibliographicField,_ value:String){
        switch field{
        case .title,.author,.cover:break
        case .subtitle:subtitle=value
        case .translator:translator=value
        case .synopsis:synopsis=value
        case .category:category=value
        case .tags:tags=value
        case .language:language=value
        case .serialStatus:serialStatus=value
        case .sourceWords:sourceWords=value
        case .publisher:publisher=value
        case .published:published=value
        case .listedDate:listedDate=value
        case .updated:updated=value
        case .isbn:isbn=value
        case .platformID:platformID=value
        case .asin:asin=value
        case .sourceURL:sourceURL=value
        case .sourceName:sourceName=value
        }
    }
}

extension ProjectStore {
    public func supplement(_ draft:ProjectDraft,candidate:BookCandidate,fields:Set<BibliographicField>,cover:Data?=nil)throws->ProjectDraft {
        guard !fields.isEmpty,fields.isSubset(of:candidate.values.keys),fields.allSatisfy({!draft.locked($0)}) else {throw BookError.conflict}
        let conflicts=candidate.conflicts(with:draft)
        guard conflicts.isEmpty else{throw ConfigurationIssue("版本","书名、作者、来源或版本不一致，请核对书籍资料后再补全。")}
        var next=draft,info=draft.details ?? BookDetails()
        let title=fields.contains(.title) ? candidate.name:draft.title
        let author=fields.contains(.author) ? candidate.values[.author] ?? draft.author:draft.author
        if draft.format=="epub" && (title != draft.title || author != draft.author){
            next=try edit(draft,operation:.metadata(title:title,author:author))
        }else{next.title=title;next.author=author}
        var sources=draft.origins ?? [:]
        for field in fields {
            guard let value=candidate.values[field],!value.isEmpty,value.utf8.count<=65536 else{throw BookError.invalid("invalid metadata")}
            if field == .cover {
                guard let cover,FrontPageRenderer.acceptsImage(cover) else{throw BookError.invalid("cover")}
                var design=next.design ?? BookDesign();design.coverImage=cover;design.savedCoverComposition=nil;next.design=design
            }else{
                if value==draft.metadata(field){continue}
                info.apply(field,value)
            }
            sources[field.rawValue]=FieldOrigin(source:candidate.id.absoluteString,fetched:candidate.fetched,manual:candidate.isCopied,indexChecked:candidate.indexChecked,archiveDate:candidate.archiveDate)
        }
        try info.validate()
        next.details=info;next.origins=sources;next.metadataRecognitionVersion=1
        if next.design?.infoPage==nil && next.includeDetails==nil{next.includeDetails=true}
        return next
    }
}

public enum Bibliography {
    public static func isbn(_ raw:String)->String?{
        let s=raw.lowercased().replacingOccurrences(of:"urn:isbn:",with:"").filter{!$0.isWhitespace && $0 != "-"}.uppercased()
        let digits=s.compactMap{$0.wholeNumberValue}
        if s.count==13,digits.count==13,(s.hasPrefix("978") || s.hasPrefix("979")),
           digits.enumerated().reduce(0,{$0+$1.element*($1.offset%2==0 ? 1:3)})%10==0{return s}
        if s.count==10,s.dropLast().allSatisfy({$0.isNumber}),let last=s.last,let check=last=="X" ? 10:last.wholeNumberValue {
            guard digits.count>=9,(digits.prefix(9).enumerated().reduce(check,{$0+$1.element*(10-$1.offset)}))%11==0 else{return nil}
            let base="978"+s.dropLast(),sum=base.compactMap{$0.wholeNumberValue}.enumerated().reduce(0,{$0+$1.element*($1.offset%2==0 ? 1:3)})
            return String(base)+String((10-sum%10)%10)
        }
        return nil
    }
    /// Preserve the precision of the public field. Ignore implementation timestamps.
    public static func precision(_ raw:String)->String?{
        let clean=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard clean.range(of:#"^[0-9]{4}([年./-][0-9]{1,2}([月./-][0-9]{1,2}日?|月)?|年)?$"#,options:.regularExpression) != nil else{return nil}
        let p=clean.split(whereSeparator:{!$0.isNumber}).compactMap{Int($0)}
        guard let year=p.first,year>0 else{return nil}
        if p.count>1 && !(1...12).contains(p[1]){return nil}
        if p.count==3 {
            let calendar=Calendar(identifier:.gregorian)
            guard let date=calendar.date(from:.init(year:year,month:p[1],day:p[2])),calendar.component(.day,from:date)==p[2] else{return nil}
        }
        return p.enumerated().map{String(format:$0.offset==0 ? "%04d":"%02d",$0.element)}.joined(separator:"-")
    }
}

extension Bibliography {
    static func opf(_ d:BookDetails,metadata:XMLNode,prefix:String)throws->String{
        var addition=""
        func append(_ tag:String,_ raw:String?,id:String?=nil)throws{
            guard let raw,!raw.isEmpty,!metadata.children.contains(where:{$0.name==tag && $0.text==raw}) else{return}
            let attr=id.map{" id=\"\($0)\""} ?? ""
            addition+="<dc:\(tag) xmlns:dc=\"http://purl.org/dc/elements/1.1/\"\(attr)>\(try BookEngine.escape(raw))</dc:\(tag)>"
        }
        if metadata.all("description").isEmpty{try append("description",d.synopsis)}
        if metadata.all("publisher").isEmpty{try append("publisher",d.publisher)}
        if metadata.all("date").isEmpty{try append("date",precision(d.published))}
        try append("subject",d.category)
        try append("source",d.sourceURL)
        if let code=d.isbn.flatMap(isbn),!metadata.all("identifier").contains(where:{isbn($0.text)==code}){
            try append("identifier","urn:isbn:"+code)
        }
        if !d.translator.isEmpty,!metadata.all("contributor").contains(where:{$0.text==d.translator}) {
            try append("contributor",d.translator,id:prefix+"-translator")
            addition+="<meta refines=\"#\(prefix)-translator\" property=\"role\" scheme=\"marc:relators\">trl</meta>"
        }
        if let subtitle=d.subtitle,!subtitle.isEmpty,!metadata.all("title").contains(where:{$0.text==subtitle}){
            try append("title",subtitle,id:prefix+"-subtitle")
            addition+="<meta refines=\"#\(prefix)-subtitle\" property=\"title-type\">subtitle</meta>"
        }
        return addition
    }
}
