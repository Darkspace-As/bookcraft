import Foundation

/// Generates a safe layout preview from the actual output's text projection.
/// Original EPUB XHTML, links, scripts and remote resources are never executed.
public enum PreviewRenderer {
    public static func html(book:Book, page:Int, design:BookDesign?) throws -> String {
        guard book.chapters.indices.contains(page) else { throw BookError.invalid("preview page") }
        var typography=design?.typography ?? Typography()
        // Font file rendering is deferred to an Apple reader; no untrusted font is loaded here.
        if typography.font == .embedded { typography.font = .serif }
        let css=try typography.css(embedded:nil)
        let chapter=book.chapters[page]
        let limited=String(chapter.text.prefix(30_000))
        let paragraphs=try limited.components(separatedBy:"\n").enumerated().map { index,line in
            let tag=index==0 && line.trimmingCharacters(in:.whitespaces)==chapter.title ? "h1":"p"
            return "<\(tag)>\(try BookEngine.escape(line))</\(tag)>"
        }.joined()
        let pages=design?.frontPages ?? []
        let cls=pages.indices.contains(page) ? "bc-page bc-\((pages[page].theme ?? .classic).rawValue)" : ""
        let truncated=limited.count<chapter.text.count ? "<p>仅预览前 30,000 字符。</p>" : ""
        return "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'\"><style>\(css)</style></head><body class=\"\(cls)\">\(paragraphs)\(truncated)</body></html>"
    }
}
