import AppKit
import SwiftUI

// Formatting is stored as *semantic* attributes (bold, heading, list…), saved to
// format.json beside essay.md, and turned into fonts/paragraph styles when displayed
// or exported. The authorship tags (.essayOrigin) are untouched by formatting.

extension NSAttributedString.Key {
    static let fmtBold = NSAttributedString.Key("es.bold")
    static let fmtItalic = NSAttributedString.Key("es.italic")
    static let fmtUnderline = NSAttributedString.Key("es.underline")
    static let fmtStrike = NSAttributedString.Key("es.strike")
    static let fmtHighlight = NSAttributedString.Key("es.highlight")
    static let fmtBlock = NSAttributedString.Key("es.block")
    static let fmtAlign = NSAttributedString.Key("es.align")
}

enum BlockStyle: String, CaseIterable, Identifiable {
    case body, title, h1, h2, quote, bullet, number
    var id: String { rawValue }
    var label: String {
        switch self {
        case .body: return "Normal text"
        case .title: return "Title"
        case .h1: return "Heading 1"
        case .h2: return "Heading 2"
        case .quote: return "Block quote"
        case .bullet: return "Bulleted list"
        case .number: return "Numbered list"
        }
    }
    var isHeading: Bool { self == .title || self == .h1 || self == .h2 }
    var isList: Bool { self == .bullet || self == .number }
    var scale: CGFloat {
        switch self {
        case .title: return 1.85
        case .h1: return 1.42
        case .h2: return 1.17
        default: return 1
        }
    }
}

enum TextAlign: Int, CaseIterable, Identifiable {
    case left = 0, center, right, justified
    var id: Int { rawValue }
    var ns: NSTextAlignment {
        switch self { case .left: return .natural; case .center: return .center; case .right: return .right; case .justified: return .justified }
    }
    var icon: String {
        switch self { case .left: return "text.alignleft"; case .center: return "text.aligncenter"; case .right: return "text.alignright"; case .justified: return "text.justify" }
    }
    var label: String {
        switch self { case .left: return "Align left"; case .center: return "Center"; case .right: return "Align right"; case .justified: return "Justify" }
    }
}

enum CharStyle: CaseIterable {
    case bold, italic, underline, strike, highlight
    var key: NSAttributedString.Key {
        switch self {
        case .bold: return .fmtBold
        case .italic: return .fmtItalic
        case .underline: return .fmtUnderline
        case .strike: return .fmtStrike
        case .highlight: return .fmtHighlight
        }
    }
}

/// One run of identical formatting, as saved in format.json.
struct FormatRun: Codable, Equatable {
    var n: Int
    var b: Bool? = nil
    var i: Bool? = nil
    var u: Bool? = nil
    var s: Bool? = nil
    var h: Bool? = nil
    var k: String? = nil   // block style (nil = body)
    var a: Int? = nil      // alignment (nil = left)

    var isPlain: Bool { b == nil && i == nil && u == nil && s == nil && h == nil && k == nil && a == nil }
}

/// What the formatting toolbar shows for the current selection.
struct FormatState: Equatable {
    var bold = false, italic = false, underline = false, strike = false, highlight = false
    var block: BlockStyle = .body
    var align: TextAlign = .left

    func has(_ c: CharStyle) -> Bool {
        switch c {
        case .bold: return bold
        case .italic: return italic
        case .underline: return underline
        case .strike: return strike
        case .highlight: return highlight
        }
    }
}

enum Formatting {
    static let semanticKeys: [NSAttributedString.Key] = [.fmtBold, .fmtItalic, .fmtUnderline, .fmtStrike, .fmtHighlight, .fmtBlock, .fmtAlign]

    static func on(_ v: Any?) -> Bool { (v as? Bool) ?? ((v as? NSNumber)?.boolValue ?? false) }

    static func block(_ attrs: [NSAttributedString.Key: Any]) -> BlockStyle {
        BlockStyle(rawValue: attrs[.fmtBlock] as? String ?? "") ?? .body
    }
    static func align(_ attrs: [NSAttributedString.Key: Any]) -> TextAlign {
        TextAlign(rawValue: (attrs[.fmtAlign] as? Int) ?? 0) ?? .left
    }

    static func state(_ attrs: [NSAttributedString.Key: Any]) -> FormatState {
        FormatState(bold: on(attrs[.fmtBold]), italic: on(attrs[.fmtItalic]), underline: on(attrs[.fmtUnderline]),
                    strike: on(attrs[.fmtStrike]), highlight: on(attrs[.fmtHighlight]),
                    block: block(attrs), align: align(attrs))
    }

    // MARK: Save / load

    static func runs(_ a: NSAttributedString) -> [FormatRun] {
        var out: [FormatRun] = []
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attrs, r, _ in
            var f = FormatRun(n: r.length)
            if on(attrs[.fmtBold]) { f.b = true }
            if on(attrs[.fmtItalic]) { f.i = true }
            if on(attrs[.fmtUnderline]) { f.u = true }
            if on(attrs[.fmtStrike]) { f.s = true }
            if on(attrs[.fmtHighlight]) { f.h = true }
            let k = block(attrs); if k != .body { f.k = k.rawValue }
            let al = align(attrs); if al != .left { f.a = al.rawValue }
            if var last = out.last, FormatRun(n: 0, b: last.b, i: last.i, u: last.u, s: last.s, h: last.h, k: last.k, a: last.a) == FormatRun(n: 0, b: f.b, i: f.i, u: f.u, s: f.s, h: f.h, k: f.k, a: f.a) {
                last.n += f.n
                out[out.count - 1] = last
            } else {
                out.append(f)
            }
        }
        if out.count == 1, out[0].isPlain { return [] }
        return out
    }

    static func apply(_ runs: [FormatRun], to m: NSMutableAttributedString) {
        var loc = 0
        let total = m.length
        for f in runs where loc < total {
            let r = NSRange(location: loc, length: min(f.n, total - loc))
            if f.b == true { m.addAttribute(.fmtBold, value: true, range: r) }
            if f.i == true { m.addAttribute(.fmtItalic, value: true, range: r) }
            if f.u == true { m.addAttribute(.fmtUnderline, value: true, range: r) }
            if f.s == true { m.addAttribute(.fmtStrike, value: true, range: r) }
            if f.h == true { m.addAttribute(.fmtHighlight, value: true, range: r) }
            if let k = f.k { m.addAttribute(.fmtBlock, value: k, range: r) }
            if let a = f.a { m.addAttribute(.fmtAlign, value: a, range: r) }
            loc += f.n
        }
    }

    /// Plain text + saved runs → an attributed string carrying only semantic attributes.
    static func semantic(text: String, runs: [FormatRun]) -> NSAttributedString {
        let m = NSMutableAttributedString(string: text)
        apply(runs, to: m)
        return m
    }

    // MARK: Fonts

    static func editorFont(_ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size)
        if let d = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
        return NSFont(name: "Georgia", size: size) ?? base
    }

    static func font(base: NSFont, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        var f = NSFont(descriptor: base.fontDescriptor, size: size) ?? base
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        if !traits.isEmpty {
            let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(traits))
            if let g = NSFont(descriptor: d, size: size) { f = g }
            // Some families need the font manager to find the italic face.
            if italic, !f.fontDescriptor.symbolicTraits.contains(.italic) {
                f = NSFontManager.shared.convert(f, toHaveTrait: .italicFontMask)
            }
            if bold, !f.fontDescriptor.symbolicTraits.contains(.bold) {
                f = NSFontManager.shared.convert(f, toHaveTrait: .boldFontMask)
            }
        }
        return f
    }

    // MARK: Editor display attributes

    static let listIndent: CGFloat = 30

    static func paragraphStyle(block: BlockStyle, align: TextAlign, size: CGFloat) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = align.ns
        switch block {
        case .title, .h1, .h2:
            p.lineHeightMultiple = 1.15
            p.paragraphSpacingBefore = size * (block == .h2 ? 0.5 : 0.8)
            p.paragraphSpacing = size * 0.45
        case .quote:
            p.lineHeightMultiple = 1.4
            p.headIndent = 36
            p.firstLineHeadIndent = 36
            p.tailIndent = -36
            p.paragraphSpacing = size * 0.6
        case .bullet, .number:
            p.lineHeightMultiple = 1.4
            p.headIndent = listIndent
            p.firstLineHeadIndent = listIndent
            p.paragraphSpacing = size * 0.25
        case .body:
            p.lineHeightMultiple = 1.45
            p.paragraphSpacing = size * 0.6
        }
        return p
    }

    static func displayAttributes(_ sem: [NSAttributedString.Key: Any], size: CGFloat) -> [NSAttributedString.Key: Any] {
        let blk = block(sem)
        let bold = on(sem[.fmtBold]) || blk.isHeading
        let italic = on(sem[.fmtItalic])
        let fsize = (size * blk.scale).rounded()
        var out: [NSAttributedString.Key: Any] = [
            .font: font(base: editorFont(size), size: fsize, bold: bold, italic: italic),
            .foregroundColor: blk == .quote ? NSColor.secondaryLabelColor : NSColor.textColor,
            .paragraphStyle: paragraphStyle(block: blk, align: align(sem), size: size),
        ]
        if on(sem[.fmtUnderline]) { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if on(sem[.fmtStrike]) { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if on(sem[.fmtHighlight]) { out[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.38) }
        return out
    }

    /// Recomputes fonts / paragraph styles for `range` from its semantic attributes.
    static func restyle(_ ts: NSMutableAttributedString, range: NSRange, size: CGFloat) {
        guard range.length > 0, NSMaxRange(range) <= ts.length else { return }
        ts.removeAttribute(.underlineStyle, range: range)
        ts.removeAttribute(.strikethroughStyle, range: range)
        ts.removeAttribute(.backgroundColor, range: range)
        ts.enumerateAttributes(in: range) { attrs, r, _ in
            ts.addAttributes(displayAttributes(attrs, size: size), range: r)
        }
    }

    /// Makes block style and alignment uniform across each paragraph touching `range`.
    /// Returns the full paragraph range that was normalised.
    @discardableResult
    static func normalizeParagraphs(_ ts: NSMutableAttributedString, around range: NSRange, inserted: NSRange? = nil) -> NSRange {
        let ns = ts.string as NSString
        guard ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let safe = NSRange(location: min(range.location, ns.length), length: min(range.length, ns.length - min(range.location, ns.length)))
        let full = ns.paragraphRange(for: safe)
        var loc = full.location
        while loc < NSMaxRange(full) {
            let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            // Take the paragraph's style from text that was already there, not from what was just typed.
            var ref = p.location
            if let ins = inserted, ins.length > 0 {
                var i = p.location
                while i < NSMaxRange(p), NSLocationInRange(i, ins) { i += 1 }
                if i < NSMaxRange(p) { ref = i }
            }
            let a = ts.attributes(at: ref, effectiveRange: nil)
            if let k = a[.fmtBlock] { ts.addAttribute(.fmtBlock, value: k, range: p) } else { ts.removeAttribute(.fmtBlock, range: p) }
            if let al = a[.fmtAlign] { ts.addAttribute(.fmtAlign, value: al, range: p) } else { ts.removeAttribute(.fmtAlign, range: p) }
            loc = max(NSMaxRange(p), loc + 1)
        }
        return full
    }

    /// Paragraph ranges (without the trailing newline) with their block style, in order.
    static func paragraphs(_ a: NSAttributedString) -> [(range: NSRange, block: BlockStyle, align: TextAlign)] {
        let ns = a.string as NSString
        var out: [(NSRange, BlockStyle, TextAlign)] = []
        var loc = 0
        while loc < ns.length {
            let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            var content = p
            while content.length > 0, let sc = UnicodeScalar(ns.character(at: NSMaxRange(content) - 1)),
                  CharacterSet.newlines.contains(sc) { content.length -= 1 }
            let attrs = a.attributes(at: p.location, effectiveRange: nil)
            out.append((content, block(attrs), align(attrs)))
            loc = max(NSMaxRange(p), loc + 1)
        }
        return out
    }

    /// Outline entries for the Outline tab.
    static func outline(_ a: NSAttributedString) -> [(range: NSRange, block: BlockStyle, text: String)] {
        let ns = a.string as NSString
        return paragraphs(a).filter { $0.block.isHeading && $0.range.length > 0 }.map {
            ($0.range, $0.block, ns.substring(with: $0.range).trimmed)
        }
    }

    // MARK: Export helpers

    /// Converts semantic attributes in `a` into fonts for printing (Times New Roman etc.).
    static func printable(_ a: NSAttributedString, font: NSFont) -> NSMutableAttributedString {
        let m = NSMutableAttributedString(string: a.string)
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attrs, r, _ in
            var out: [NSAttributedString.Key: Any] = [
                .font: Formatting.font(base: font, size: font.pointSize, bold: on(attrs[.fmtBold]), italic: on(attrs[.fmtItalic])),
                .foregroundColor: NSColor.black,
            ]
            if on(attrs[.fmtUnderline]) { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if on(attrs[.fmtStrike]) { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if on(attrs[.fmtHighlight]) { out[.backgroundColor] = NSColor.yellow }
            m.addAttributes(out, range: r)
        }
        return m
    }

    static func html(_ a: NSAttributedString, range: NSRange) -> String {
        var out = ""
        a.enumerateAttributes(in: range) { attrs, r, _ in
            var t = htmlEscape((a.string as NSString).substring(with: r))
            if on(attrs[.fmtHighlight]) { t = "<mark>\(t)</mark>" }
            if on(attrs[.fmtStrike]) { t = "<s>\(t)</s>" }
            if on(attrs[.fmtUnderline]) { t = "<u>\(t)</u>" }
            if on(attrs[.fmtItalic]) { t = "<i>\(t)</i>" }
            if on(attrs[.fmtBold]) { t = "<b>\(t)</b>" }
            out += t
        }
        return out
    }

    static func markdown(_ a: NSAttributedString, range: NSRange) -> String {
        var out = ""
        a.enumerateAttributes(in: range) { attrs, r, _ in
            let raw = (a.string as NSString).substring(with: r)
            // Keep surrounding spaces outside the markers so Markdown parses them.
            let lead = raw.prefix(while: { $0 == " " }), trail = String(raw.reversed().prefix(while: { $0 == " " }))
            var t = raw.trimmingCharacters(in: .whitespaces)
            guard !t.isEmpty else { out += raw; return }
            if on(attrs[.fmtHighlight]) { t = "<mark>\(t)</mark>" }
            if on(attrs[.fmtUnderline]) { t = "<u>\(t)</u>" }
            if on(attrs[.fmtStrike]) { t = "~~\(t)~~" }
            if on(attrs[.fmtItalic]) { t = "*\(t)*" }
            if on(attrs[.fmtBold]) { t = "**\(t)**" }
            out += String(lead) + t + trail
        }
        return out
    }
}

// MARK: - Layout manager that draws list bullets and numbers

final class ListLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let ts = textStorage, ts.length > 0 else { return }
        let ns = ts.string as NSString
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        var loc = ns.paragraphRange(for: NSRange(location: chars.location, length: 0)).location
        while loc < NSMaxRange(chars) && loc < ns.length {
            let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            let attrs = ts.attributes(at: p.location, effectiveRange: nil)
            let blk = Formatting.block(attrs)
            if blk.isList {
                let marker: String
                if blk == .bullet { marker = "•" }
                else {
                    var n = 1
                    var prev = p.location
                    while prev > 0 {
                        let pp = ns.paragraphRange(for: NSRange(location: prev - 1, length: 0))
                        if Formatting.block(ts.attributes(at: pp.location, effectiveRange: nil)) == .number { n += 1; prev = pp.location } else { break }
                    }
                    marker = "\(n)."
                }
                let g = glyphIndexForCharacter(at: p.location)
                if g < numberOfGlyphs {
                    let line = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                    let font = (attrs[.font] as? NSFont) ?? Formatting.editorFont(17)
                    let pad = textContainer(forGlyphAt: g, effectiveRange: nil)?.lineFragmentPadding ?? 5
                    let a = NSAttributedString(string: marker, attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor])
                    // location(forGlyphAt:) gives the baseline position inside the line fragment.
                    let baselineY = origin.y + line.minY + location(forGlyphAt: g).y
                    let x = origin.x + line.minX + pad + Formatting.listIndent - 10 - a.size().width
                    let y = baselineY - font.ascender
                    a.draw(at: NSPoint(x: x, y: y))
                }
            }
            loc = max(NSMaxRange(p), loc + 1)
        }
    }
}
