import Foundation
import AppKit
import SwiftUI

// MARK: - Rich text segments (so titles can be italic in every export format)

struct Seg: Hashable { var text: String; var italic = false }
typealias Rich = [Seg]

func htmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

extension Array where Element == Seg {
    mutating func add(_ s: String, italic: Bool = false) {
        if !s.isEmpty { append(Seg(text: s, italic: italic)) }
    }
    var plain: String { map(\.text).joined() }
    var markdown: String { map { $0.italic ? "*\($0.text)*" : $0.text }.joined() }
    var html: String { map { $0.italic ? "<i>\(htmlEscape($0.text))</i>" : htmlEscape($0.text) }.joined() }
    var swiftUI: AttributedString {
        var a = AttributedString()
        for s in self {
            var p = AttributedString(s.text)
            if s.italic { p.inlinePresentationIntent = .emphasized }
            a += p
        }
        return a
    }
    func attributed(font: NSFont, color: NSColor) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        let italicFont = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
        for s in self {
            out.append(NSAttributedString(string: s.text, attributes: [.font: s.italic ? italicFont : font, .foregroundColor: color]))
        }
        return out
    }
    /// Collapses stray double spaces / doubled periods inside plain segments and trims the end.
    func tidy() -> Rich {
        var r = self.map { seg -> Seg in
            guard !seg.italic else { return seg }
            var t = seg.text
            while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
            t = t.replacingOccurrences(of: " .", with: ".").replacingOccurrences(of: " ,", with: ",")
            if !t.contains("...") && !t.contains(". . .") { t = t.replacingOccurrences(of: "..", with: ".") }
            return Seg(text: t, italic: false)
        }
        if var last = r.last {
            last.text = last.text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
            r[r.count - 1] = last
        }
        return r.filter { !$0.text.isEmpty }
    }
}

// MARK: - Formatter

enum CitationFormatter {
    static let monthsFull = ["January", "February", "March", "April", "May", "June", "July",
                             "August", "September", "October", "November", "December"]
    static let monthsMLA = ["Jan.", "Feb.", "Mar.", "Apr.", "May", "June", "July", "Aug.", "Sept.", "Oct.", "Nov.", "Dec."]
    static let monthsIEEE = ["Jan.", "Feb.", "Mar.", "Apr.", "May", "Jun.", "Jul.", "Aug.", "Sep.", "Oct.", "Nov.", "Dec."]

    // MARK: helpers

    static func monthIndex(_ m: String) -> Int? {
        let t = m.trimmed.lowercased()
        if t.isEmpty { return nil }
        if let n = Int(t), (1...12).contains(n) { return n }
        guard t.count >= 3 else { return nil }
        for (i, name) in monthsFull.enumerated() where name.lowercased().hasPrefix(String(t.prefix(3))) { return i + 1 }
        return nil
    }
    static func ends(_ s: String) -> Bool {
        guard let l = s.trimmed.last else { return true }
        return ".?!".contains(l)
    }
    static func period(_ s: String) -> String {
        let t = s.trimmed
        return t.isEmpty || ends(t) ? t : t + "."
    }
    static func addPeriod(_ r: inout Rich) {
        if !ends(r.plain) { r.add(".") }
    }
    static func ordinal(_ s: String) -> String {
        let t = s.trimmed
        guard let n = Int(t) else { return t }
        let suffix: String
        switch n % 100 {
        case 11, 12, 13: suffix = "th"
        default:
            switch n % 10 { case 1: suffix = "st"; case 2: suffix = "nd"; case 3: suffix = "rd"; default: suffix = "th" }
        }
        return "\(n)\(suffix)"
    }
    static func editionText(_ s: String) -> String {
        var t = s.trimmed
        for suffix in [" edition", " Edition", " ed.", " ed", " edn."] where t.hasSuffix(suffix) {
            t = String(t.dropLast(suffix.count))
        }
        return ordinal(t)
    }
    static func pagesClean(_ p: String) -> String {
        p.trimmed.replacingOccurrences(of: "--", with: "–").replacingOccurrences(of: "-", with: "–")
    }
    static func isRange(_ p: String) -> Bool { p.contains("–") || p.contains("-") || p.contains(",") }
    static func stripScheme(_ u: String) -> String {
        var t = u.trimmed
        for p in ["https://", "http://"] where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        return t
    }
    static func bareDOI(_ d: String) -> String {
        var t = d.trimmed
        for p in ["https://doi.org/", "http://doi.org/", "https://dx.doi.org/", "http://dx.doi.org/", "doi:"]
        where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)).trimmed }
        return t
    }
    static func doiURL(_ d: String) -> String { "https://doi.org/" + bareDOI(d) }

    static func people(_ c: Citation) -> [Person] {
        c.authors.filter { !$0.isEmpty }.map { p in
            p.last.trimmed.isEmpty ? Person(id: p.id, first: "", last: p.first.trimmed) : p
        }
    }
    static func initials(_ first: String) -> String {
        first.split(separator: " ").map { part in
            part.split(separator: "-").map { "\($0.prefix(1).uppercased())." }.joined(separator: "-")
        }.joined(separator: " ")
    }
    static func lastFirst(_ p: Person) -> String { p.first.trimmed.isEmpty ? p.last.trimmed : "\(p.last.trimmed), \(p.first.trimmed)" }
    static func firstLast(_ p: Person) -> String { p.first.trimmed.isEmpty ? p.last.trimmed : "\(p.first.trimmed) \(p.last.trimmed)" }
    static func lastInit(_ p: Person) -> String {
        let i = initials(p.first.trimmed)
        return i.isEmpty ? p.last.trimmed : "\(p.last.trimmed), \(i)"
    }
    static func initLast(_ p: Person) -> String {
        let i = initials(p.first.trimmed)
        return i.isEmpty ? p.last.trimmed : "\(i) \(p.last.trimmed)"
    }
    static func serialList(_ n: [String], conj: String, oxford: Bool) -> String {
        switch n.count {
        case 0: return ""
        case 1: return n[0]
        case 2: return "\(n[0]) \(conj) \(n[1])"
        default: return n.dropLast().joined(separator: ", ") + (oxford ? ", " : " ") + "\(conj) " + n.last!
        }
    }

    // MARK: authors per style

    static func mlaAuthors(_ ps: [Person]) -> String {
        switch ps.count {
        case 0: return ""
        case 1: return lastFirst(ps[0])
        case 2: return "\(lastFirst(ps[0])), and \(firstLast(ps[1]))"
        default: return "\(lastFirst(ps[0])), et al."
        }
    }
    static func apaAuthors(_ ps: [Person]) -> String {
        let n = ps.map(lastInit)
        switch n.count {
        case 0: return ""
        case 1: return n[0]
        case 2: return "\(n[0]), & \(n[1])"
        case 3...20: return n.dropLast().joined(separator: ", ") + ", & " + n.last!
        default: return n.prefix(19).joined(separator: ", ") + ", . . . " + n.last!
        }
    }
    static func chicagoAuthors(_ ps: [Person]) -> String {
        if ps.isEmpty { return "" }
        let list = ps.count > 10 ? Array(ps.prefix(7)) : ps
        let names = list.enumerated().map { $0.offset == 0 ? lastFirst($0.element) : firstLast($0.element) }
        if ps.count > 10 { return names.joined(separator: ", ") + ", et al." }
        if names.count == 2 { return "\(names[0]), and \(names[1])" }
        return serialList(names, conj: "and", oxford: true)
    }
    static func harvardAuthors(_ ps: [Person]) -> String {
        let n = ps.map(lastInit)
        if n.count >= 4 { return "\(n[0]) et al." }
        return serialList(n, conj: "and", oxford: false)
    }
    static func ieeeAuthors(_ ps: [Person]) -> String {
        let n = ps.map(initLast)
        if n.count > 6 { return "\(n[0]) et al." }
        return serialList(n, conj: "and", oxford: true)
    }

    // MARK: dates

    static func mlaDate(_ c: Citation) -> String {
        var parts: [String] = []
        let m = monthIndex(c.month)
        if let m = m {
            if let d = Int(c.day.trimmed) { parts.append("\(d)") }
            parts.append(monthsMLA[m - 1])
        }
        if !c.year.trimmed.isEmpty { parts.append(c.year.trimmed) }
        return parts.joined(separator: " ")
    }
    static func mlaDate(_ d: Date, abbreviate: Bool = true) -> String {
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.day, .month, .year], from: d)
        let month = abbreviate ? monthsMLA[c.month! - 1] : monthsFull[c.month! - 1]
        return "\(c.day!) \(month) \(c.year!)"
    }
    static func usDate(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: d)
        return "\(monthsFull[c.month! - 1]) \(c.day!), \(c.year!)"
    }
    static func dmyDate(_ d: Date) -> String { mlaDate(d, abbreviate: false) }
    static func usDate(_ c: Citation) -> String {
        let y = c.year.trimmed
        guard let m = monthIndex(c.month) else { return y }
        if let d = Int(c.day.trimmed) { return "\(monthsFull[m - 1]) \(d)" + (y.isEmpty ? "" : ", \(y)") }
        return "\(monthsFull[m - 1]) \(y)".trimmed
    }
    static func ieeeDate(_ c: Citation) -> String {
        let y = c.year.trimmed
        guard let m = monthIndex(c.month) else { return y }
        return "\(monthsIEEE[m - 1]) \(y)".trimmed
    }
    static func ieeeDate(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: d)
        return "\(monthsIEEE[c.month! - 1]) \(c.day!), \(c.year!)"
    }
    static func apaDate(_ c: Citation) -> String {
        let y = c.year.trimmed
        guard !y.isEmpty else { return "(n.d.)." }
        let dated: Set<SourceType> = [.website, .newspaper, .magazine, .video, .interview]
        if dated.contains(c.type), let m = monthIndex(c.month) {
            let d = Int(c.day.trimmed).map { " \($0)" } ?? ""
            return "(\(y), \(monthsFull[m - 1])\(d))."
        }
        return "(\(y))."
    }

    private static func isQuotedTitle(_ c: Citation) -> Bool {
        let container = !c.containerTitle.trimmed.isEmpty
        switch c.type {
        case .journal, .newspaper, .magazine, .bookChapter: return true
        case .website, .video, .other: return container
        case .book, .interview: return false
        }
    }
    private static func pubPlace(_ c: Citation) -> String {
        let place = c.place.trimmed, pub = c.publisher.trimmed
        if !place.isEmpty && !pub.isEmpty { return "\(place): \(pub)" }
        return place + pub
    }

    // MARK: MLA 9

    static func mla(_ c: Citation) -> Rich {
        var r = Rich()
        let a = mlaAuthors(people(c))
        if !a.isEmpty { r.add(period(a) + " ") }
        let title = c.title.trimmed, container = c.containerTitle.trimmed
        let quoted = isQuotedTitle(c)
        if !title.isEmpty {
            if quoted { r.add("“\(period(title))” ") }
            else { r.add(title, italic: true); r.add((ends(title) ? "" : ".") + " ") }
        } else if c.type == .interview {
            r.add("Personal interview. ")
        }
        var els: [Rich] = []
        func p(_ s: String) { if !s.trimmed.isEmpty { els.append([Seg(text: s.trimmed)]) } }
        if quoted && !container.isEmpty { els.append([Seg(text: container, italic: true)]) }
        if c.type == .bookChapter && !c.editors.trimmed.isEmpty { p("edited by \(c.editors.trimmed)") }
        if !c.edition.trimmed.isEmpty { p("\(editionText(c.edition)) ed.") }
        if !c.volume.trimmed.isEmpty { p("vol. \(c.volume.trimmed)") }
        if !c.issue.trimmed.isEmpty { p("no. \(c.issue.trimmed)") }
        let pub = c.publisher.trimmed
        if !pub.isEmpty && pub != container && ![.journal, .newspaper, .magazine].contains(c.type) { p(pub) }
        p(mlaDate(c))
        if !c.pages.trimmed.isEmpty { let pg = pagesClean(c.pages); p((isRange(pg) ? "pp. " : "p. ") + pg) }
        if !c.doi.trimmed.isEmpty { p(doiURL(c.doi)) } else if !c.url.trimmed.isEmpty { p(stripScheme(c.url)) }
        for (i, e) in els.enumerated() {
            if i > 0 { r.add(", ") }
            r += e
        }
        if !els.isEmpty { addPeriod(&r) }
        if let ad = c.accessDate { r.add(" Accessed \(mlaDate(ad)).") }
        return r.tidy()
    }

    // MARK: APA 7

    static func apa(_ c: Citation) -> Rich {
        var r = Rich()
        let a = apaAuthors(people(c))
        let date = apaDate(c)
        let title = c.title.trimmed, container = c.containerTitle.trimmed, pub = c.publisher.trimmed
        let italicTitle: Set<SourceType> = [.book, .website, .video, .other, .interview]
        var t = Rich()
        if !title.isEmpty {
            if italicTitle.contains(c.type) {
                t.add(title, italic: true)
                if c.type == .book && !c.edition.trimmed.isEmpty { t.add(" (\(editionText(c.edition)) ed.)") }
                if c.type == .video { t.add(" [Video]") }
                if c.type == .interview { t.add(" [Interview]") }
                addPeriod(&t)
            } else {
                t.add(period(title))
            }
        }
        if !a.isEmpty {
            r.add(period(a) + " " + date)
            if !t.isEmpty { r.add(" "); r += t }
        } else if !t.isEmpty {
            r += t; r.add(" " + date)
        } else {
            r.add(date)
        }
        switch c.type {
        case .journal, .newspaper, .magazine:
            if !container.isEmpty {
                r.add(" "); r.add(container, italic: true)
                if !c.volume.trimmed.isEmpty { r.add(", "); r.add(c.volume.trimmed, italic: true) }
                if !c.issue.trimmed.isEmpty { r.add("(\(c.issue.trimmed))") }
                if !c.pages.trimmed.isEmpty { r.add(", " + pagesClean(c.pages)) }
                r.add(".")
            }
        case .bookChapter:
            if !container.isEmpty {
                r.add(" In ")
                let eds = c.editors.trimmed
                if !eds.isEmpty {
                    let plural = eds.contains(" and ") || eds.contains("&") || eds.contains(",")
                    r.add("\(eds) (\(plural ? "Eds." : "Ed.")), ")
                }
                r.add(container, italic: true)
                if !c.pages.trimmed.isEmpty {
                    let pg = pagesClean(c.pages)
                    r.add(" (\(isRange(pg) ? "pp." : "p.") \(pg))")
                }
                r.add(".")
            }
            if !pub.isEmpty { r.add(" " + period(pub)) }
        case .book:
            if !pub.isEmpty { r.add(" " + period(pub)) }
        case .other:
            let src = pub.isEmpty ? container : pub
            if !src.isEmpty { r.add(" " + period(src)) }
        case .website, .video:
            let site = container.isEmpty ? pub : container
            if !site.isEmpty && site != a { r.add(" " + period(site)) }
        case .interview:
            break
        }
        if !c.doi.trimmed.isEmpty { r.add(" " + doiURL(c.doi)) }
        else if !c.url.trimmed.isEmpty { r.add(" " + c.url.trimmed) }
        return r
    }

    // MARK: Chicago 17 (bibliography)

    static func chicago(_ c: Citation) -> Rich {
        var r = Rich()
        let a = chicagoAuthors(people(c))
        if !a.isEmpty { r.add(period(a) + " ") }
        let title = c.title.trimmed, container = c.containerTitle.trimmed
        if !title.isEmpty {
            if isQuotedTitle(c) { r.add("“\(period(title))” ") }
            else { r.add(title, italic: true); r.add((ends(title) ? "" : ".") + " ") }
        }
        let fd = usDate(c)
        let pubLine = [pubPlace(c), c.year.trimmed].filter { !$0.isEmpty }.joined(separator: ", ")
        switch c.type {
        case .book, .other:
            if !c.edition.trimmed.isEmpty { r.add("\(editionText(c.edition)) ed. ") }
            if c.type == .other && !container.isEmpty { r.add(container, italic: true); r.add(". ") }
            if !pubLine.isEmpty { r.add(period(pubLine) + " ") }
        case .bookChapter:
            if !container.isEmpty {
                r.add("In "); r.add(container, italic: true)
                if !c.editors.trimmed.isEmpty { r.add(", edited by \(c.editors.trimmed)") }
                if !c.pages.trimmed.isEmpty { r.add(", \(pagesClean(c.pages))") }
                r.add(". ")
            }
            if !pubLine.isEmpty { r.add(period(pubLine) + " ") }
        case .journal:
            if !container.isEmpty { r.add(container, italic: true) }
            if !c.volume.trimmed.isEmpty { r.add(" \(c.volume.trimmed)") }
            if !c.issue.trimmed.isEmpty { r.add(", no. \(c.issue.trimmed)") }
            if !c.year.trimmed.isEmpty {
                let m = monthIndex(c.month).map { monthsFull[$0 - 1] + " " } ?? ""
                r.add(" (\(m)\(c.year.trimmed))")
            }
            if !c.pages.trimmed.isEmpty { r.add(": \(pagesClean(c.pages))") }
            r.add(". ")
        case .newspaper, .magazine:
            if !container.isEmpty { r.add(container, italic: true) }
            if !fd.isEmpty { r.add(", \(fd)") }
            r.add(". ")
        case .website, .video:
            if !container.isEmpty { r.add(period(container) + " ") }
            if !fd.isEmpty { r.add(period(fd) + " ") }
            else if let ad = c.accessDate { r.add("Accessed \(usDate(ad)). ") }
        case .interview:
            r.add("Interview by the author. ")
            if !fd.isEmpty { r.add(period(fd) + " ") }
        }
        if !c.doi.trimmed.isEmpty { r.add(period(doiURL(c.doi))) }
        else if !c.url.trimmed.isEmpty { r.add(period(c.url.trimmed)) }
        return r.tidy()
    }

    // MARK: Harvard (Cite Them Right)

    static func harvard(_ c: Citation) -> Rich {
        var r = Rich()
        let a = harvardAuthors(people(c))
        let y = c.year.trimmed.isEmpty ? "no date" : c.year.trimmed
        let title = c.title.trimmed, container = c.containerTitle.trimmed
        let italicTitle: Set<SourceType> = [.book, .website, .video, .other, .interview]
        func addTitle() {
            if italicTitle.contains(c.type) { r.add(title, italic: true) } else { r.add("‘\(title)’") }
        }
        if !a.isEmpty { r.add("\(a) (\(y)) "); addTitle() }
        else { addTitle(); r.add(" (\(y))") }
        switch c.type {
        case .book, .other:
            r.add(". ")
            if !c.edition.trimmed.isEmpty { r.add("\(editionText(c.edition)) edn. ") }
            let pl = pubPlace(c)
            if !pl.isEmpty { r.add(period(pl)) }
        case .journal:
            r.add(", "); r.add(container, italic: true)
            if !c.volume.trimmed.isEmpty { r.add(", \(c.volume.trimmed)") }
            if !c.issue.trimmed.isEmpty { r.add("(\(c.issue.trimmed))") }
            if !c.pages.trimmed.isEmpty { let pg = pagesClean(c.pages); r.add(", \(isRange(pg) ? "pp." : "p.") \(pg)") }
            r.add(".")
        case .newspaper, .magazine:
            r.add(", "); r.add(container, italic: true)
            if let m = monthIndex(c.month) {
                let d = Int(c.day.trimmed).map { "\($0) " } ?? ""
                r.add(", \(d)\(monthsFull[m - 1])")
            }
            if !c.pages.trimmed.isEmpty { r.add(", p. \(pagesClean(c.pages))") }
            r.add(".")
        case .bookChapter:
            r.add(", in ")
            if !c.editors.trimmed.isEmpty { r.add("\(c.editors.trimmed) (ed.) ") }
            r.add(container, italic: true); r.add(". ")
            let pl = pubPlace(c)
            if !pl.isEmpty { r.add(pl) }
            if !c.pages.trimmed.isEmpty { r.add(", pp. \(pagesClean(c.pages))") }
            r.add(".")
        case .website, .video:
            r.add(". ")
            if !container.isEmpty { r.add(period(container)) }
        case .interview:
            r.add(".")
        }
        if !c.doi.trimmed.isEmpty {
            r.add(" doi: \(bareDOI(c.doi)).")
        } else if !c.url.trimmed.isEmpty {
            r.add(" Available at: \(c.url.trimmed)")
            if let ad = c.accessDate { r.add(" (Accessed: \(dmyDate(ad)))") }
            r.add(".")
        }
        return r.tidy()
    }

    // MARK: IEEE

    static func ieee(_ c: Citation) -> Rich {
        var r = Rich()
        let a = ieeeAuthors(people(c))
        if !a.isEmpty { r.add(a + ", ") }
        let title = c.title.trimmed, container = c.containerTitle.trimmed
        let pl = pubPlace(c), y = c.year.trimmed
        switch c.type {
        case .book, .other:
            r.add(title, italic: true)
            if !c.edition.trimmed.isEmpty { r.add(", \(editionText(c.edition)) ed") }
            r.add(". ")
            let tail = [pl, y].filter { !$0.isEmpty }.joined(separator: ", ")
            if !tail.isEmpty { r.add(period(tail)) }
            if !c.doi.trimmed.isEmpty { r.add(" doi: \(bareDOI(c.doi)).") }
            else if !c.url.trimmed.isEmpty { r.add(" [Online]. Available: \(c.url.trimmed)") }
        case .bookChapter:
            r.add("“\(title),” in "); r.add(container, italic: true)
            if !c.editors.trimmed.isEmpty { r.add(", \(c.editors.trimmed), Ed") }
            r.add(". ")
            let tail = [pl, y].filter { !$0.isEmpty }.joined(separator: ", ")
            r.add(tail)
            if !c.pages.trimmed.isEmpty { r.add(", pp. \(pagesClean(c.pages))") }
            r.add(".")
        case .journal, .newspaper, .magazine:
            r.add("“\(title),” "); r.add(container, italic: true)
            if !c.volume.trimmed.isEmpty { r.add(", vol. \(c.volume.trimmed)") }
            if !c.issue.trimmed.isEmpty { r.add(", no. \(c.issue.trimmed)") }
            if !c.pages.trimmed.isEmpty { let pg = pagesClean(c.pages); r.add(", \(isRange(pg) ? "pp." : "p.") \(pg)") }
            let d = ieeeDate(c)
            if !d.isEmpty { r.add(", \(d)") }
            if !c.doi.trimmed.isEmpty { r.add(", doi: \(bareDOI(c.doi))") }
            r.add(".")
            if c.doi.trimmed.isEmpty && !c.url.trimmed.isEmpty { r.add(" [Online]. Available: \(c.url.trimmed)") }
        case .website, .video, .interview:
            r.add("“\(title).” ")
            if !container.isEmpty { r.add(period(container) + " ") }
            if let ad = c.accessDate { r.add("Accessed: \(ieeeDate(ad)). ") }
            if !c.url.trimmed.isEmpty { r.add("[Online]. Available: \(c.url.trimmed)") }
        }
        return r.tidy()
    }

    // MARK: public API

    static func entry(_ c: Citation, style: CitationStyle) -> Rich {
        switch style {
        case .mla: return mla(c)
        case .apa: return apa(c)
        case .chicago: return chicago(c)
        case .harvard: return harvard(c)
        case .ieee: return ieee(c)
        }
    }

    static func sortKey(_ r: Rich) -> String {
        r.plain.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .trimmingCharacters(in: CharacterSet(charactersIn: "“”\"‘’' "))
    }

    /// Ordered citations as they appear in the bibliography (alphabetical, or numbered for IEEE).
    static func ordered(_ cs: [Citation], style: CitationStyle) -> [Citation] {
        if style == .ieee { return cs }
        return cs.map { ($0, sortKey(entry($0, style: style))) }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    static func bibliography(_ cs: [Citation], style: CitationStyle) -> [Rich] {
        if style == .ieee {
            return cs.enumerated().map { [Seg(text: "[\($0.offset + 1)] ")] + ieee($0.element) }
        }
        return ordered(cs, style: style).map { entry($0, style: style) }
    }

    static func inText(_ c: Citation, style: CitationStyle, page: String, number: Int) -> String {
        let lasts = people(c).map { $0.last.trimmed }
        let y = c.year.trimmed
        let pg = page.trimmed
        let shortTitle = "“" + c.title.split(separator: " ").prefix(4).joined(separator: " ") + "”"
        switch style {
        case .mla:
            let who: String
            switch lasts.count {
            case 0: who = shortTitle
            case 1: who = lasts[0]
            case 2: who = "\(lasts[0]) and \(lasts[1])"
            default: who = "\(lasts[0]) et al."
            }
            return "(" + [who, pg].filter { !$0.isEmpty }.joined(separator: " ") + ")"
        case .apa, .harvard:
            let amp = style == .apa ? "&" : "and"
            let who: String
            switch lasts.count {
            case 0: who = shortTitle
            case 1: who = lasts[0]
            case 2: who = "\(lasts[0]) \(amp) \(lasts[1])"
            default: who = "\(lasts[0]) et al."
            }
            var parts = [who, y.isEmpty ? (style == .apa ? "n.d." : "no date") : y]
            if !pg.isEmpty { parts.append((isRange(pg) ? "pp. " : "p. ") + pg) }
            return "(" + parts.joined(separator: ", ") + ")"
        case .chicago:
            let who: String
            switch lasts.count {
            case 0: who = shortTitle
            case 1: who = lasts[0]
            case 2: who = "\(lasts[0]) and \(lasts[1])"
            case 3: who = "\(lasts[0]), \(lasts[1]), and \(lasts[2])"
            default: who = "\(lasts[0]) et al."
            }
            return "(" + [who, y].filter { !$0.isEmpty }.joined(separator: " ") + (pg.isEmpty ? "" : ", \(pg)") + ")"
        case .ieee:
            return "[\(number)]"
        }
    }
}

// MARK: - BibTeX / RIS / JSON import & export

enum BibFormat: String, CaseIterable, Identifiable {
    case bibtex, ris, json, txt, html
    var id: String { rawValue }
    var label: String {
        switch self {
        case .bibtex: return "BibTeX (.bib)"
        case .ris: return "RIS — Zotero / EndNote / Mendeley (.ris)"
        case .json: return "JSON (.json)"
        case .txt: return "Formatted text (.txt)"
        case .html: return "Formatted web page (.html)"
        }
    }
    var ext: String {
        switch self {
        case .bibtex: return "bib"
        case .ris: return "ris"
        case .json: return "json"
        case .txt: return "txt"
        case .html: return "html"
        }
    }
}

enum CitationIO {
    static func parseAny(_ text: String) -> [Citation] {
        let t = text.trimmed
        if t.contains("@") && t.contains("{") {
            let r = parseBibTeX(t)
            if !r.isEmpty { return r }
        }
        if t.range(of: #"(?m)^TY  -"#, options: .regularExpression) != nil { return parseRIS(t) }
        if let d = t.data(using: .utf8) {
            if let arr = try? FS.decoder.decode([Citation].self, from: d) { return arr.map { var c = $0; c.id = UUID(); return c } }
            if var one = try? FS.decoder.decode(Citation.self, from: d) { one.id = UUID(); return [one] }
        }
        return []
    }

    // MARK: BibTeX

    static func cleanTeX(_ s: String) -> String {
        var t = s
        let accents: [(String, String)] = [
            ("\\\"a", "ä"), ("\\\"o", "ö"), ("\\\"u", "ü"), ("\\\"A", "Ä"), ("\\\"O", "Ö"), ("\\\"U", "Ü"),
            ("\\'e", "é"), ("\\'a", "á"), ("\\'i", "í"), ("\\'o", "ó"), ("\\'u", "ú"), ("\\'E", "É"),
            ("\\`e", "è"), ("\\`a", "à"), ("\\^e", "ê"), ("\\~n", "ñ"), ("\\c{c}", "ç"), ("\\c c", "ç"), ("\\ss", "ß"),
        ]
        t = t.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        for (k, v) in accents { t = t.replacingOccurrences(of: k, with: v) }
        t = t.replacingOccurrences(of: "\\&", with: "&").replacingOccurrences(of: "\\%", with: "%")
            .replacingOccurrences(of: "\\_", with: "_").replacingOccurrences(of: "---", with: "—")
            .replacingOccurrences(of: "--", with: "–").replacingOccurrences(of: "~", with: " ")
        t = t.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        return t.trimmed
    }

    static func splitNames(_ s: String) -> [Person] {
        s.components(separatedBy: " and ").map { $0.trimmed }.filter { !$0.isEmpty }.map(Person.parse)
    }

    static func parseBibTeX(_ s: String) -> [Citation] {
        let ch = Array(s)
        var i = 0
        var out: [Citation] = []
        while i < ch.count {
            guard ch[i] == "@" else { i += 1; continue }
            i += 1
            var type = ""
            while i < ch.count, ch[i] != "{", ch[i] != "(" { type.append(ch[i]); i += 1 }
            guard i < ch.count else { break }
            let close: Character = ch[i] == "{" ? "}" : ")"
            i += 1
            type = type.trimmed.lowercased()
            if ["comment", "string", "preamble"].contains(type) {
                var depth = 1
                while i < ch.count, depth > 0 {
                    if ch[i] == "{" || ch[i] == "(" { depth += 1 } else if ch[i] == "}" || ch[i] == ")" { depth -= 1 }
                    i += 1
                }
                continue
            }
            while i < ch.count, ch[i] != ",", ch[i] != close { i += 1 }
            if i < ch.count, ch[i] == "," { i += 1 }
            var fields: [String: String] = [:]
            fieldLoop: while i < ch.count {
                while i < ch.count, ch[i].isWhitespace || ch[i] == "," { i += 1 }
                guard i < ch.count else { break }
                if ch[i] == close { i += 1; break }
                var name = ""
                while i < ch.count, ch[i] != "=", ch[i] != close { name.append(ch[i]); i += 1 }
                guard i < ch.count, ch[i] == "=" else { if i < ch.count { i += 1 }; break fieldLoop }
                i += 1
                var value = ""
                while true {
                    while i < ch.count, ch[i].isWhitespace { i += 1 }
                    guard i < ch.count else { break }
                    if ch[i] == "{" {
                        var depth = 1
                        i += 1
                        while i < ch.count {
                            if ch[i] == "{" { depth += 1 }
                            else if ch[i] == "}" { depth -= 1; if depth == 0 { i += 1; break } }
                            value.append(ch[i]); i += 1
                        }
                    } else if ch[i] == "\"" {
                        i += 1
                        var depth = 0
                        while i < ch.count {
                            let c = ch[i]
                            if c == "{" { depth += 1 } else if c == "}" { depth -= 1 }
                            else if c == "\"" && depth == 0 { i += 1; break }
                            value.append(c); i += 1
                        }
                    } else {
                        while i < ch.count, ch[i] != ",", ch[i] != close, ch[i] != "#", !ch[i].isWhitespace { value.append(ch[i]); i += 1 }
                    }
                    while i < ch.count, ch[i].isWhitespace { i += 1 }
                    if i < ch.count, ch[i] == "#" { i += 1; continue }
                    break
                }
                fields[name.trimmed.lowercased()] = cleanTeX(value)
            }
            out.append(citationFromBib(type: type, fields))
        }
        return out
    }

    private static func citationFromBib(type: String, _ f: [String: String]) -> Citation {
        var c = Citation()
        switch type {
        case "article": c.type = .journal
        case "book": c.type = .book
        case "incollection", "inbook", "inproceedings", "conference": c.type = .bookChapter
        case "online", "electronic", "webpage", "www": c.type = .website
        case "misc": c.type = f["url"] != nil ? .website : .other
        default: c.type = .other
        }
        c.title = f["title"] ?? ""
        c.authors = splitNames(f["author"] ?? "")
        c.containerTitle = f["journal"] ?? f["journaltitle"] ?? f["booktitle"] ?? ""
        c.publisher = f["publisher"] ?? f["organization"] ?? f["institution"] ?? ""
        c.place = f["address"] ?? f["location"] ?? ""
        c.editors = (f["editor"] ?? "").components(separatedBy: " and ").map { firstLastFrom($0) }.filter { !$0.isEmpty }.joined(separator: " and ")
        c.edition = f["edition"] ?? ""
        c.volume = f["volume"] ?? ""
        c.issue = f["number"] ?? f["issue"] ?? ""
        c.pages = f["pages"] ?? ""
        c.doi = f["doi"] ?? ""
        c.url = f["url"] ?? ""
        if let y = f["year"] { c.year = y }
        if let date = f["date"] {
            let parts = date.split(separator: "-").map(String.init)
            if c.year.isEmpty, let y = parts.first { c.year = y }
            if parts.count > 1 { c.month = parts[1] }
            if parts.count > 2 { c.day = parts[2] }
        }
        if let m = f["month"] { c.month = m }
        if let ud = f["urldate"] { c.accessDate = parseISODate(ud) }
        c.note = f["note"] ?? ""
        return c
    }

    static func firstLastFrom(_ s: String) -> String {
        let p = Person.parse(s)
        return CitationFormatter.firstLast(p)
    }

    static func parseISODate(_ s: String) -> Date? {
        let parts = s.split(whereSeparator: { $0 == "-" || $0 == "/" }).compactMap { Int($0) }
        guard parts.count >= 3 else { return nil }
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    static func isoDay(_ d: Date) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    static func bibtex(_ cs: [Citation]) -> String {
        var used = Set<String>()
        func esc(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "\\&").replacingOccurrences(of: "%", with: "\\%") }
        return cs.map { c -> String in
            let type: String
            switch c.type {
            case .journal, .newspaper, .magazine: type = "article"
            case .book: type = "book"
            case .bookChapter: type = "incollection"
            case .website: type = "online"
            default: type = "misc"
            }
            let ps = CitationFormatter.people(c)
            var key = (ps.first?.last ?? "anon").lowercased().filter { $0.isLetter }
            key += c.year.filter { $0.isNumber }
            key += (c.title.split(separator: " ").first.map { String($0).lowercased().filter { $0.isLetter } } ?? "")
            if key.isEmpty { key = "ref" }
            var k = key, n = 1
            while used.contains(k) { n += 1; k = key + String(UnicodeScalar(96 + min(n, 26))!) }
            used.insert(k)
            var f: [(String, String)] = []
            func add(_ name: String, _ v: String) { if !v.trimmed.isEmpty { f.append((name, v.trimmed)) } }
            add("author", ps.map(CitationFormatter.lastFirst).joined(separator: " and "))
            add("title", c.title)
            switch c.type {
            case .journal, .newspaper, .magazine: add("journal", c.containerTitle)
            case .bookChapter: add("booktitle", c.containerTitle)
            case .website, .video: add("howpublished", c.containerTitle)
            default: add("note", c.containerTitle)
            }
            add("editor", c.editors)
            add("edition", c.edition)
            add("publisher", c.publisher)
            add("address", c.place)
            add("volume", c.volume)
            add("number", c.issue)
            add("pages", c.pages.replacingOccurrences(of: "–", with: "--"))
            add("year", c.year)
            if let m = CitationFormatter.monthIndex(c.month) { add("month", String(m)) }
            add("doi", CitationFormatter.bareDOI(c.doi))
            add("url", c.url)
            if let ad = c.accessDate { add("urldate", isoDay(ad)) }
            let body = f.map { "  \($0.0) = {\(esc($0.1))}" }.joined(separator: ",\n")
            return "@\(type){\(k),\n\(body)\n}"
        }.joined(separator: "\n\n") + "\n"
    }

    // MARK: RIS

    static func parseRIS(_ s: String) -> [Citation] {
        var out: [Citation] = []
        var cur: Citation?
        var sp = "", ep = ""
        func finish() {
            guard var c = cur else { return }
            if !sp.isEmpty { c.pages = ep.isEmpty ? sp : "\(sp)–\(ep)" }
            out.append(c)
            cur = nil; sp = ""; ep = ""
        }
        for raw in s.components(separatedBy: .newlines) {
            guard raw.count >= 5 else { continue }
            let tag = String(raw.prefix(2))
            let rest = raw.dropFirst(2)
            guard rest.hasPrefix("  -") else { continue }
            let val = String(rest.dropFirst(3)).trimmed
            if tag == "TY" {
                finish()
                var c = Citation()
                switch val.uppercased() {
                case "BOOK", "EBOOK": c.type = .book
                case "CHAP", "ECHAP": c.type = .bookChapter
                case "JOUR", "EJOUR", "JFULL": c.type = .journal
                case "ELEC", "WEB", "BLOG": c.type = .website
                case "NEWS": c.type = .newspaper
                case "MGZN": c.type = .magazine
                case "VIDEO", "MPCT": c.type = .video
                case "PCOMM": c.type = .interview
                default: c.type = .other
                }
                cur = c
                continue
            }
            guard cur != nil else { continue }
            switch tag {
            case "AU", "A1": cur!.authors.append(Person.parse(val))
            case "A2", "ED":
                let name = firstLastFrom(val)
                cur!.editors = cur!.editors.isEmpty ? name : cur!.editors + " and " + name
            case "TI", "T1": cur!.title = val
            case "T2", "JO", "JF", "JA", "BT":
                if cur!.containerTitle.isEmpty { cur!.containerTitle = val }
            case "PB": cur!.publisher = val
            case "CY": cur!.place = val
            case "ET": cur!.edition = val
            case "VL": cur!.volume = val
            case "IS": cur!.issue = val
            case "SP": sp = val
            case "EP": ep = val
            case "PY", "Y1", "DA":
                let parts = val.split(whereSeparator: { $0 == "/" || $0 == "-" }).map(String.init)
                if let y = parts.first, cur!.year.isEmpty || tag == "DA" { if !y.isEmpty { cur!.year = y } }
                if parts.count > 1, !parts[1].isEmpty { cur!.month = parts[1] }
                if parts.count > 2, !parts[2].isEmpty { cur!.day = parts[2] }
            case "Y2": cur!.accessDate = parseISODate(val)
            case "DO": cur!.doi = val
            case "UR", "L2": if cur!.url.isEmpty { cur!.url = val }
            case "N1": cur!.note = val
            case "ER": finish()
            default: break
            }
        }
        finish()
        return out
    }

    static func ris(_ cs: [Citation]) -> String {
        cs.map { c -> String in
            var lines: [String] = []
            func add(_ tag: String, _ v: String) { if !v.trimmed.isEmpty { lines.append("\(tag)  - \(v.trimmed)") } }
            let ty: String
            switch c.type {
            case .book: ty = "BOOK"
            case .bookChapter: ty = "CHAP"
            case .journal: ty = "JOUR"
            case .website: ty = "ELEC"
            case .newspaper: ty = "NEWS"
            case .magazine: ty = "MGZN"
            case .video: ty = "VIDEO"
            case .interview: ty = "PCOMM"
            case .other: ty = "GEN"
            }
            add("TY", ty)
            for p in CitationFormatter.people(c) { add("AU", CitationFormatter.lastFirst(p)) }
            add("TI", c.title)
            add("T2", c.containerTitle)
            for e in c.editors.components(separatedBy: " and ") { add("ED", e) }
            add("PB", c.publisher)
            add("CY", c.place)
            add("ET", c.edition)
            add("VL", c.volume)
            add("IS", c.issue)
            let pg = c.pages.replacingOccurrences(of: "–", with: "-").split(separator: "-").map(String.init)
            if let s = pg.first { add("SP", s) }
            if pg.count > 1 { add("EP", pg[1]) }
            add("PY", c.year)
            if let m = CitationFormatter.monthIndex(c.month) {
                add("DA", String(format: "%@/%02d/%@", c.year, m, c.day.isEmpty ? "" : String(format: "%02d", Int(c.day) ?? 1)))
            }
            if let ad = c.accessDate { add("Y2", isoDay(ad).replacingOccurrences(of: "-", with: "/")) }
            add("DO", CitationFormatter.bareDOI(c.doi))
            add("UR", c.url)
            add("N1", c.note)
            lines.append("ER  - ")
            return lines.joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    static func export(_ cs: [Citation], style: CitationStyle, format: BibFormat) throws -> Data {
        switch format {
        case .bibtex: return Data(bibtex(cs).utf8)
        case .ris: return Data(ris(cs).utf8)
        case .json: return try FS.encoder.encode(cs)
        case .txt:
            let entries = CitationFormatter.bibliography(cs, style: style).map(\.plain)
            return Data((style.bibliographyHeading + "\n\n" + entries.joined(separator: "\n\n") + "\n").utf8)
        case .html:
            let entries = CitationFormatter.bibliography(cs, style: style).map { "<p class=\"hang\">\($0.html)</p>" }
            let html = """
            <!DOCTYPE html><html><head><meta charset="utf-8"><title>\(style.bibliographyHeading)</title>
            <style>body{font-family:"Times New Roman",Times,serif;font-size:12pt;line-height:2;max-width:6.5in;margin:1in auto}
            h1{font-size:12pt;font-weight:normal;text-align:center}.hang{padding-left:.5in;text-indent:-.5in;margin:0}</style></head>
            <body><h1>\(style.bibliographyHeading)</h1>
            \(entries.joined(separator: "\n"))
            </body></html>
            """
            return Data(html.utf8)
        }
    }
}
