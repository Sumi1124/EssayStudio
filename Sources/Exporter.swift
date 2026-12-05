import Foundation
import AppKit
import PDFKit
import UniformTypeIdentifiers

enum EssayFormat: String, CaseIterable, Identifiable {
    case docx, pdf, rtf, odt, html, md, txt
    var id: String { rawValue }
    var ext: String { rawValue }
    var label: String {
        switch self {
        case .docx: return "Word document (.docx)"
        case .pdf: return "PDF (.pdf)"
        case .rtf: return "Rich Text (.rtf)"
        case .odt: return "OpenDocument (.odt)"
        case .html: return "Web page (.html)"
        case .md: return "Markdown (.md)"
        case .txt: return "Plain text (.txt)"
        }
    }
}

struct ExportError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum Exporter {
    static var bodyFont: NSFont {
        NSFont(name: "Times New Roman", size: 12) ?? NSFont(name: "Times", size: 12) ?? .systemFont(ofSize: 12)
    }

    static func headerLines(_ m: EssayMeta) -> [String] {
        [m.authorName, m.instructor, m.course, m.dateLine].map(\.trimmed).filter { !$0.isEmpty }
    }

    static func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map(\.trimmed).filter { !$0.isEmpty }
    }

    /// One exported paragraph: its text (with formatting attributes), block style and alignment.
    struct Block {
        var text: NSAttributedString
        var style: BlockStyle
        var align: TextAlign
        var plain: String { text.string }
    }

    /// Non-empty paragraphs of the essay. Older essays without formatting still treat "# Heading" lines as headings.
    static func blocks(_ s: EssaySnapshot) -> [Block] {
        let a = s.rich ?? NSAttributedString(string: s.text)
        var out: [Block] = []
        for p in Formatting.paragraphs(a) {
            var sub = NSMutableAttributedString(attributedString: a.attributedSubstring(from: p.range))
            // trim surrounding whitespace
            while sub.length > 0, sub.string.first?.isWhitespace == true { sub.deleteCharacters(in: NSRange(location: 0, length: 1)) }
            while sub.length > 0, sub.string.last?.isWhitespace == true { sub.deleteCharacters(in: NSRange(location: sub.length - 1, length: 1)) }
            guard sub.length > 0 else { continue }
            var style = p.block
            if style == .body, sub.string.hasPrefix("#") {
                let hashes = sub.string.prefix(while: { $0 == "#" }).count
                let rest = String(sub.string.dropFirst(hashes)).trimmed
                sub = NSMutableAttributedString(string: rest)
                style = hashes == 1 ? .h1 : .h2
                if rest.isEmpty { continue }
            }
            out.append(Block(text: sub, style: style, align: p.align))
        }
        return out
    }

    static func runningHead(_ m: EssayMeta) -> ((Int) -> String) {
        let last = m.authorName.split(separator: " ").last.map(String.init) ?? ""
        return { page in m.style == .mla && !last.isEmpty ? "\(last) \(page)" : "\(page)" }
    }

    // MARK: Academic attributed document (used for DOCX / RTF / ODT / PDF)

    static func academic(_ s: EssaySnapshot) -> NSAttributedString {
        let m = s.meta
        let font = bodyFont
        let bold = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
        let out = NSMutableAttributedString()
        func ps(_ align: NSTextAlignment = .left, first: CGFloat = 0, head: CGFloat = 0) -> NSParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.alignment = align
            p.firstLineHeadIndent = first
            p.headIndent = head
            p.lineHeightMultiple = 2.0
            return p
        }
        func line(_ str: String, _ style: NSParagraphStyle, _ f: NSFont? = nil) {
            out.append(NSAttributedString(string: str + "\n", attributes: [.font: f ?? font, .foregroundColor: NSColor.black, .paragraphStyle: style]))
        }
        let title = m.title.trimmed

        if m.style == .mla {
            for h in headerLines(m) { line(h, ps()) }
            line(title, ps(.center))
        } else {
            // Title page (APA / Chicago / Harvard / IEEE student paper)
            for _ in 0..<3 { line("", ps(.center)) }
            line(title, ps(.center), bold)
            line("", ps(.center))
            for h in headerLines(m) { line(h, ps(.center)) }
            line("\u{0C}" + title, ps(.center), bold)
        }
        var number = 0
        for b in blocks(s) {
            number = b.style == .number ? number + 1 : 0
            let body = Formatting.printable(b.text, font: font)
            var style: NSParagraphStyle
            switch b.style {
            case .title, .h1:
                body.applyFontTraits(.boldFontMask, range: NSRange(location: 0, length: body.length))
                style = ps(b.align == .left ? .center : b.align.ns)
            case .h2:
                body.applyFontTraits(.boldFontMask, range: NSRange(location: 0, length: body.length))
                style = ps(b.align.ns)
            case .quote:
                style = ps(b.align.ns, first: 36, head: 36)
            case .bullet, .number:
                let marker = b.style == .bullet ? "•\t" : "\(number).\t"
                body.insert(NSAttributedString(string: marker, attributes: [.font: font, .foregroundColor: NSColor.black]), at: 0)
                let p = NSMutableParagraphStyle()
                p.setParagraphStyle(ps(b.align.ns, first: 36, head: 54))
                p.tabStops = [NSTextTab(textAlignment: .left, location: 54)]
                style = p
            case .body:
                style = ps(b.align.ns, first: b.align == .left || b.align == .justified ? 36 : 0)
            }
            body.append(NSAttributedString(string: "\n", attributes: [.font: font]))
            body.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: body.length))
            out.append(body)
        }
        if !s.citations.isEmpty {
            let headingFont = m.style == .mla ? font : bold
            line("\u{0C}" + m.style.bibliographyHeading, ps(.center), headingFont)
            for e in CitationFormatter.bibliography(s.citations, style: m.style) {
                let a = e.attributed(font: font, color: .black)
                a.append(NSAttributedString(string: "\n", attributes: [.font: font]))
                a.addAttribute(.paragraphStyle, value: ps(.left, first: 0, head: 36), range: NSRange(location: 0, length: a.length))
                out.append(a)
            }
        }
        return out
    }

    // MARK: Paginated PDF (1-inch margins, US Letter, running head)

    static func renderPDF(_ attr: NSAttributedString, to url: URL, header: ((Int) -> String)?) throws {
        let page = NSSize(width: 612, height: 792)
        let margin: CGFloat = 72
        let storage = NSTextStorage(attributedString: attr)
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let size = NSSize(width: page.width - 2 * margin, height: page.height - 2 * margin)
        var containers: [NSTextContainer] = []
        repeat {
            let tc = NSTextContainer(size: size)
            tc.lineFragmentPadding = 0
            lm.addTextContainer(tc)
            containers.append(tc)
            _ = lm.glyphRange(for: tc)
        } while NSMaxRange(lm.glyphRange(for: containers.last!)) < lm.numberOfGlyphs && containers.count < 2000

        var box = CGRect(origin: .zero, size: page)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw ExportError(message: "Couldn't create the PDF file.") }
        for (i, tc) in containers.enumerated() {
            let gr = lm.glyphRange(for: tc)
            if gr.length == 0 && i > 0 { continue }
            ctx.beginPDFPage(nil)
            ctx.saveGState()
            ctx.translateBy(x: 0, y: page.height)
            ctx.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            if gr.length > 0 {
                lm.drawBackground(forGlyphRange: gr, at: NSPoint(x: margin, y: margin))
                lm.drawGlyphs(forGlyphRange: gr, at: NSPoint(x: margin, y: margin))
            }
            if let h = header?(i + 1) {
                let a = NSAttributedString(string: h, attributes: [.font: bodyFont, .foregroundColor: NSColor.black])
                a.draw(at: NSPoint(x: page.width - margin - a.size().width, y: 36))
            }
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    // MARK: HTML / Markdown / text

    static func html(_ s: EssaySnapshot) -> String {
        let m = s.meta
        var body = ""
        if m.style == .mla {
            body += headerLines(m).map { "<p class=\"plain\">\(htmlEscape($0))</p>" }.joined(separator: "\n")
            body += "\n<p class=\"center\">\(htmlEscape(m.title))</p>\n"
        } else {
            body += "<div class=\"titlepage\"><p class=\"center\"><b>\(htmlEscape(m.title))</b></p><br>"
            body += headerLines(m).map { "<p class=\"center\">\(htmlEscape($0))</p>" }.joined()
            body += "</div>\n<p class=\"center pb\"><b>\(htmlEscape(m.title))</b></p>\n"
        }
        var inList: BlockStyle? = nil
        for b in blocks(s) {
            if inList != nil && inList != b.style { body += inList == .bullet ? "</ul>\n" : "</ol>\n"; inList = nil }
            let inner = Formatting.html(b.text, range: NSRange(location: 0, length: b.text.length))
            let align = b.align == .left ? "" : " style=\"text-align:\(["left", "center", "right", "justify"][b.align.rawValue]);text-indent:0\""
            switch b.style {
            case .title, .h1: body += "<p class=\"center\"\(align)><b>\(inner)</b></p>\n"
            case .h2: body += "<p class=\"plain\"\(align)><b>\(inner)</b></p>\n"
            case .quote: body += "<blockquote\(align)>\(inner)</blockquote>\n"
            case .bullet, .number:
                if inList == nil { body += b.style == .bullet ? "<ul>\n" : "<ol>\n"; inList = b.style }
                body += "<li\(align)>\(inner)</li>\n"
            case .body: body += "<p\(align)>\(inner)</p>\n"
            }
        }
        if let l = inList { body += l == .bullet ? "</ul>\n" : "</ol>\n" }
        if !s.citations.isEmpty {
            let h = m.style == .mla ? htmlEscape(m.style.bibliographyHeading) : "<b>\(htmlEscape(m.style.bibliographyHeading))</b>"
            body += "<p class=\"center pb\">\(h)</p>\n"
            body += CitationFormatter.bibliography(s.citations, style: m.style).map { "<p class=\"hang\">\($0.html)</p>" }.joined(separator: "\n")
        }
        return """
        <!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>\(htmlEscape(m.title))</title>
        <meta name="author" content="\(htmlEscape(m.authorName))">
        <style>
        body{font-family:"Times New Roman",Times,serif;font-size:12pt;line-height:2;max-width:6.5in;margin:1in auto;color:#000}
        p{margin:0;text-indent:.5in} p.plain,p.center{text-indent:0} .center{text-align:center}
        .hang{padding-left:.5in;text-indent:-.5in} .pb{page-break-before:always;margin-top:2em}
        .titlepage{margin-top:2in;margin-bottom:2in}
        blockquote{margin:0 0 0 .5in} ul,ol{margin:0;padding-left:.75in} mark{background:#fff59d}
        @page{size:letter;margin:1in}
        </style></head><body>
        \(body)
        </body></html>
        """
    }

    static func markdown(_ s: EssaySnapshot, plain: Bool) -> String {
        let m = s.meta
        var out = ""
        for h in headerLines(m) { out += h + (plain ? "\n" : "  \n") }
        if !headerLines(m).isEmpty { out += "\n" }
        out += (plain ? m.title : "# " + m.title) + "\n\n"
        var number = 0
        var parts: [String] = []
        for b in blocks(s) {
            number = b.style == .number ? number + 1 : 0
            let t = plain ? b.plain : Formatting.markdown(b.text, range: NSRange(location: 0, length: b.text.length))
            switch b.style {
            case .title, .h1: parts.append(plain ? t : "## " + t)
            case .h2: parts.append(plain ? t : "### " + t)
            case .quote: parts.append(plain ? "    " + t : "> " + t)
            case .bullet: parts.append((plain ? "• " : "- ") + t)
            case .number: parts.append("\(number). " + t)
            case .body: parts.append(t)
            }
        }
        // Keep list items together; separate everything else with a blank line.
        var joined = ""
        var prevList = false
        for (i, part) in parts.enumerated() {
            let isList = part.hasPrefix("- ") || part.hasPrefix("• ") || part.range(of: #"^\d+\. "#, options: .regularExpression) != nil
            if i > 0 { joined += (isList && prevList) ? "\n" : "\n\n" }
            joined += part
            prevList = isList
        }
        out += joined + "\n"
        if !s.citations.isEmpty {
            out += "\n" + (plain ? m.style.bibliographyHeading : "## " + m.style.bibliographyHeading) + "\n\n"
            out += CitationFormatter.bibliography(s.citations, style: m.style).map { plain ? $0.plain : $0.markdown }.joined(separator: "\n\n") + "\n"
        }
        return out
    }

    // MARK: Entry points

    static func exportEssay(_ s: EssaySnapshot, format: EssayFormat, to url: URL) throws {
        switch format {
        case .txt: try markdown(s, plain: true).write(to: url, atomically: true, encoding: .utf8)
        case .md: try markdown(s, plain: false).write(to: url, atomically: true, encoding: .utf8)
        case .html: try html(s).write(to: url, atomically: true, encoding: .utf8)
        case .pdf: try renderPDF(academic(s), to: url, header: runningHead(s.meta))
        case .docx, .rtf, .odt:
            let a = academic(s)
            let type: NSAttributedString.DocumentType = format == .docx ? .officeOpenXML : format == .rtf ? .rtf : .openDocument
            let attrs: [NSAttributedString.DocumentAttributeKey: Any] = [
                .documentType: type,
                .paperSize: NSSize(width: 612, height: 792),
                .leftMargin: 72.0, .rightMargin: 72.0, .topMargin: 72.0, .bottomMargin: 72.0,
                .title: s.meta.title,
                .author: s.meta.authorName,
            ]
            let data = try a.data(from: NSRange(location: 0, length: a.length), documentAttributes: attrs)
            try data.write(to: url, options: .atomic)
        }
    }

    static func exportReport(_ s: EssaySnapshot, pdf: Bool, to url: URL) throws {
        let r = AuthorshipAnalyzer.analyze(s)
        if !pdf {
            try AuthorshipAnalyzer.reportHTML(r, snapshot: s).write(to: url, atomically: true, encoding: .utf8)
            return
        }
        let html = AuthorshipAnalyzer.reportHTML(r, snapshot: s, includeChart: false)
        guard let a = NSAttributedString(html: Data(html.utf8), options: [.characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil) else {
            throw ExportError(message: "Couldn't render the report.")
        }
        let m = NSMutableAttributedString(attributedString: a)
        // Make sure page text is black-on-white regardless of dark mode.
        m.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: m.length)) { v, r, _ in
            if v == nil { m.addAttribute(.foregroundColor, value: NSColor.black, range: r) }
        }
        try renderPDF(m, to: url, header: { "Authorship report · \($0)" })
    }

    // MARK: Zip packs (essay / folder / whole library)

    static func zip(_ src: URL, to dest: URL) throws {
        try? FileManager.default.removeItem(at: dest)
        try runDitto(["-c", "-k", "--sequesterRsrc", "--keepParent", src.path, dest.path])
    }

    static func unzip(_ src: URL, to dir: URL) throws {
        try runDitto(["-x", "-k", src.path, dir.path])
    }

    private static func runDitto(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = args
        try p.run()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw ExportError(message: "Archive tool failed (code \(p.terminationStatus)).") }
    }

    // MARK: Import

    static let importableExtensions = ["txt", "text", "md", "markdown", "rtf", "rtfd", "docx", "doc", "odt", "html", "htm", "pdf", "pages"]

    static func extractText(_ url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        var text: String
        switch ext {
        case "txt", "text", "md", "markdown":
            if let u = try? String(contentsOf: url, encoding: .utf8) { text = u } else { text = try String(contentsOf: url, encoding: .isoLatin1) }
        case "pdf":
            guard let d = PDFDocument(url: url), let s = d.string else { throw ExportError(message: "No text could be read from this PDF.") }
            text = s
        case "pages":
            throw ExportError(message: "Pages files can't be read directly. In Pages choose File ▸ Export To ▸ Word, then import the .docx.")
        default:
            let a = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
            text = a.string
        }
        text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{2029}", with: "\n")
            .replacingOccurrences(of: "\u{0C}", with: "\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Imports a zip made by Essay Studio (an essay, a folder, or a library backup) into `folder`.
    static func importPack(_ zipURL: URL, into folder: URL) throws -> Int {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("essaystudio-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        try unzip(zipURL, to: tmp)
        var count = 0
        for item in FS.subdirs(tmp) where item.lastPathComponent != "__MACOSX" {
            let dest = FS.uniqueURL(in: folder, name: item.lastPathComponent)
            try FileManager.default.moveItem(at: item, to: dest)
            count += 1
        }
        if count == 0 { throw ExportError(message: "That archive doesn't contain any Essay Studio folders or essays.") }
        return count
    }
}
