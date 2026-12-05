import SwiftUI
import AppKit
import NaturalLanguage

// MARK: - Essay review (runs entirely on this Mac; simple rules, no AI)

enum ReviewKind: String, CaseIterable, Identifiable {
    case uncitedQuote, unknownCitation, unusedSource, doubled, spacing,
         longSentence, longParagraph, openers, passive, informal, contraction, person
    var id: String { rawValue }

    /// 0 = likely problem, 1 = suggestion, 2 = note
    var level: Int {
        switch self {
        case .uncitedQuote, .unknownCitation, .unusedSource, .doubled, .spacing: return 0
        case .longSentence, .longParagraph, .openers, .passive, .informal, .contraction: return 1
        case .person: return 2
        }
    }
    var title: String {
        switch self {
        case .uncitedQuote: return "Quote without a citation"
        case .unknownCitation: return "Citation doesn't match a source"
        case .unusedSource: return "Source never cited"
        case .doubled: return "Repeated word"
        case .spacing: return "Spacing"
        case .longSentence: return "Very long sentence"
        case .longParagraph: return "Very long paragraph"
        case .openers: return "Same sentence opening"
        case .passive: return "Possible passive voice"
        case .informal: return "Informal or vague word"
        case .contraction: return "Contraction"
        case .person: return "First / second person"
        }
    }
    var advice: String {
        switch self {
        case .uncitedQuote: return "Add an in-text citation after the quotation, e.g. (Morrison 12)."
        case .unknownCitation: return "No source in your list matches this name. Add the source or fix the spelling."
        case .unusedSource: return "This source is in your list but never cited in the essay."
        case .doubled: return "The same word appears twice in a row."
        case .spacing: return "Extra space between words, or a space before punctuation."
        case .longSentence: return "Over 35 words. Consider splitting it."
        case .longParagraph: return "Over 220 words. Consider breaking it into two paragraphs."
        case .openers: return "Three sentences in a row begin with the same word."
        case .passive: return "Active voice is usually clearer: say who did what."
        case .informal: return "Words like “very”, “a lot” or “stuff” weaken academic writing."
        case .contraction: return "Most academic essays spell contractions out (do not, it is)."
        case .person: return "Fine for personal essays; many academic essays avoid I / we / you."
        }
    }
    var icon: String {
        switch self {
        case .uncitedQuote, .unknownCitation, .unusedSource: return "quote.bubble"
        case .doubled, .spacing: return "textformat.abc"
        case .longSentence, .longParagraph, .openers: return "text.alignleft"
        case .passive, .informal, .contraction, .person: return "character.cursor.ibeam"
        }
    }
}

struct ReviewIssue: Identifiable {
    let id = UUID()
    let kind: ReviewKind
    let range: NSRange
    let excerpt: String
}

enum EssayReviewer {
    static let longSentenceWords = 35
    static let longParagraphWords = 220

    static func review(_ a: NSAttributedString, citations: [Citation], style: CitationStyle,
                       disabled: Set<ReviewKind> = []) -> [ReviewIssue] {
        let s = a.string as NSString
        let text = a.string
        let full = NSRange(location: 0, length: s.length)
        var out: [ReviewIssue] = []
        var perKind: [ReviewKind: Int] = [:]

        func add(_ k: ReviewKind, _ r: NSRange, excerpt: String? = nil) {
            guard !disabled.contains(k), perKind[k, default: 0] < 200 else { return }
            perKind[k, default: 0] += 1
            out.append(ReviewIssue(kind: k, range: r, excerpt: excerpt ?? context(s, r)))
        }
        func matches(_ pattern: String, _ opts: NSRegularExpression.Options = []) -> [NSTextCheckingResult] {
            guard let re = try? NSRegularExpression(pattern: pattern, options: opts) else { return [] }
            return re.matches(in: text, range: full)
        }

        // Text the style checks should skip: quotations, block quotes, citations.
        var skip = IndexSet()
        let quotes = matches("[“\"]([^”\"\\n]{2,}?)[”\"]")
        for q in quotes { skip.insert(integersIn: Range(q.range)!) }
        a.enumerateAttribute(.essayOrigin, in: full) { v, r, _ in
            if (v as? String) == TextOrigin.citation.rawValue { skip.insert(integersIn: Range(r)!) }
        }
        var paragraphs: [(NSRange, BlockStyle)] = []
        s.enumerateSubstrings(in: full, options: [.byParagraphs, .substringNotRequired]) { _, r, _, _ in
            let blk = r.length > 0 ? Formatting.block(a.attributes(at: r.location, effectiveRange: nil)) : .body
            paragraphs.append((r, blk))
            if blk == .quote { skip.insert(integersIn: Range(r)!) }
        }
        func skipped(_ r: NSRange) -> Bool { skip.intersects(integersIn: Range(r)!) }

        // 1. Quotations without a citation
        let citeRE = try? NSRegularExpression(pattern: "\\([^()\\n]*[A-Za-z0-9][^()\\n]*\\)|\\[\\d+(?:\\s*[,–-]\\s*\\d+)*\\]")
        for q in quotes {
            let inner = s.substring(with: q.range(at: 1))
            guard countWords(inner) >= 4 else { continue }
            let start = NSMaxRange(q.range)
            var end = start
            while end < s.length, end - start < 120, s.character(at: end) != 10 { end += 1 }
            let tail = s.substring(with: NSRange(location: start, length: end - start)) as NSString
            let term = tail.rangeOfCharacter(from: CharacterSet(charactersIn: ".!?;")).location
            let limit = term == NSNotFound ? tail.length : term
            let cited = citeRE?.firstMatch(in: tail as String, range: NSRange(location: 0, length: tail.length)).map { $0.range.location <= limit } ?? false
            if !cited { add(.uncitedQuote, q.range) }
        }

        // 2. Parenthetical citations that don't match any source
        if style == .ieee {
            for m in matches("\\[(\\d+)\\]") {
                if let n = Int(s.substring(with: m.range(at: 1))), n < 1 || n > citations.count { add(.unknownCitation, m.range) }
            }
        } else {
            let ignore: Set<String> = ["see", "figure", "fig", "table", "appendix", "chapter", "page", "p", "pp", "ibid", "ibid.", "ed", "eds", "vol", "line", "lines", "act", "scene", "par", "para", "n.d", "cf"]
            for m in matches("\\(([A-Z][\\p{L}'’\\-]+)[^()\\n]*?\\d[^()\\n]*\\)") {
                let name = s.substring(with: m.range(at: 1))
                if ignore.contains(name.lowercased()) { continue }
                if !citations.contains(where: { matchesSource(name, $0) }) { add(.unknownCitation, m.range) }
            }
        }

        // 3. Sources never cited
        for (i, c) in citations.enumerated() {
            let used: Bool
            if style == .ieee { used = text.contains("[\(i + 1)]") }
            else if let a = c.authors.first(where: { !$0.last.trimmed.isEmpty }) {
                used = text.contains(String(a.last.trimmed.split(separator: " ").first ?? ""))
            } else {
                let t = c.title.trimmed
                used = !t.isEmpty && text.localizedCaseInsensitiveContains(String(t.prefix(18)))
            }
            if !used {
                let label = c.authors.first.map { $0.last.isEmpty ? $0.first : $0.last } ?? c.title
                add(.unusedSource, NSRange(location: NSNotFound, length: 0), excerpt: "\(label.isEmpty ? "Untitled" : label) — \(c.title)")
            }
        }

        // 4. Repeated words and spacing
        for m in matches("\\b(\\p{L}+)\\s+\\1\\b", [.caseInsensitive]) {
            let w = s.substring(with: m.range(at: 1)).lowercased()
            if w == "had" || w == "that" { continue }
            add(.doubled, m.range)
        }
        for m in matches("(?<=\\S) {2,}(?=\\S)| +(?=[,.;:!?](?:\\s|$))") where !skipped(m.range) { add(.spacing, m.range) }

        // 5. Sentences: length and repeated openers
        var openerRun: (String, Int) = ("", 0)
        for (r, blk) in paragraphs where !blk.isHeading && blk != .quote && r.length > 0 {
            let para = s.substring(with: r)
            let tok = NLTokenizer(unit: .sentence)
            tok.string = para
            openerRun = ("", 0)
            tok.enumerateTokens(in: para.startIndex..<para.endIndex) { sr, _ in
                let sentence = String(para[sr])
                let local = NSRange(sr, in: para)
                let range = NSRange(location: r.location + local.location, length: local.length)
                if countWords(sentence) > longSentenceWords { add(.longSentence, range, excerpt: excerpt(sentence)) }
                let first = sentence.split(whereSeparator: { !$0.isLetter && $0 != "'" }).first.map { $0.lowercased() } ?? ""
                if !first.isEmpty, first == openerRun.0 {
                    openerRun.1 += 1
                    if openerRun.1 == 3 { add(.openers, range, excerpt: excerpt(sentence)) }
                } else { openerRun = (first, 1) }
                return true
            }
            if blk == .body, countWords(para) > longParagraphWords {
                add(.longParagraph, NSRange(location: r.location, length: min(r.length, 80)), excerpt: excerpt(para))
            }
        }

        // 6. Style
        let participles = "\\w+ed|written|taken|given|shown|made|known|seen|done|found|held|told|built|chosen|driven|broken|spoken|thought|brought|bought|caught|taught|sent|kept|lost|paid|said|understood|forgotten|begun|drawn|eaten|grown|hidden|stolen|thrown|worn|born|beaten|bitten|forbidden|frozen|hurt|led|meant|sold|sung|torn|won"
        for m in matches("\\b(am|is|are|was|were|be|been|being)\\s+(\(participles))\\b", [.caseInsensitive]) where !skipped(m.range) {
            add(.passive, m.range)
        }
        for m in matches("\\b(very|really|a lot|lots of|stuff|kind of|sort of|basically|literally|totally|pretty much|gonna|wanna|gotta|okay|super)\\b", [.caseInsensitive]) where !skipped(m.range) {
            add(.informal, m.range)
        }
        for m in matches("\\b\\p{L}+(?:n['’]t|['’](?:re|ve|ll|m|d))\\b|\\b(?:it|that|there|what|who|here|he|she|let|where|how)['’]s\\b", [.caseInsensitive]) where !skipped(m.range) {
            add(.contraction, m.range)
        }
        for m in matches("\\bI\\b|\\b(?:me|my|mine|myself|we|our|ours|ourselves|you|your|yours|yourself|yourselves)\\b|\\bus\\b", [.caseInsensitive]) where !skipped(m.range) {
            let w = s.substring(with: m.range)
            if w == "US" || w == "i" { continue }
            add(.person, m.range)
        }

        return out.sorted { ($0.kind.level, $0.range.location) < ($1.kind.level, $1.range.location) }
    }

    static func matchesSource(_ name: String, _ c: Citation) -> Bool {
        let n = name.lowercased()
        for a in c.authors {
            let last = a.last.trimmed.lowercased()
            let first = a.first.trimmed.lowercased()
            if !last.isEmpty, last == n || last.hasPrefix(n + " ") || last.split(separator: " ").contains(Substring(n)) { return true }
            if last.isEmpty, !first.isEmpty, first.hasPrefix(n) { return true }
        }
        let skip: Set<String> = ["the", "a", "an"]
        let words = c.title.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init).filter { !skip.contains($0) }
        if let w = words.first, w == n { return true }
        return c.title.lowercased().contains(n) && n.count >= 4
    }

    static func context(_ s: NSString, _ r: NSRange) -> String {
        guard r.location != NSNotFound, NSMaxRange(r) <= s.length else { return "" }
        let a = max(0, r.location - 28)
        let b = min(s.length, NSMaxRange(r) + 28)
        var t = s.substring(with: NSRange(location: a, length: b - a)).replacingOccurrences(of: "\n", with: " ")
        if a > 0 { t = "…" + t }
        if b < s.length { t += "…" }
        return t
    }

    static func excerpt(_ s: String) -> String {
        let t = s.trimmed.replacingOccurrences(of: "\n", with: " ")
        return t.count > 90 ? String(t.prefix(90)) + "…" : t
    }
}

// MARK: - Review tab

struct ReviewPanel: View {
    @ObservedObject var doc: EssayDocument
    @State private var issues: [ReviewIssue] = []
    @State private var expanded: Set<ReviewKind> = []
    @AppStorage("reviewDisabled") private var disabledRaw = ""

    private var disabled: Set<ReviewKind> {
        Set(disabledRaw.split(separator: ",").compactMap { ReviewKind(rawValue: String($0)) })
    }
    private func setEnabled(_ k: ReviewKind, _ on: Bool) {
        var d = disabled
        if on { d.remove(k) } else { d.insert(k) }
        disabledRaw = d.map(\.rawValue).sorted().joined(separator: ",")
    }

    private var grouped: [(ReviewKind, [ReviewIssue])] {
        let g = Dictionary(grouping: issues, by: \.kind)
        return ReviewKind.allCases.compactMap { k in g[k].map { (k, $0) } }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                let problems = issues.filter { $0.kind.level == 0 }.count
                let other = issues.count - problems
                VStack(alignment: .leading, spacing: 2) {
                    Text(issues.isEmpty ? "Looks good" : "\(problems) to fix · \(other) suggestion\(other == 1 ? "" : "s")")
                        .font(.headline)
                    Text("Checked on this Mac — nothing is sent anywhere.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Menu {
                    ForEach(ReviewKind.allCases) { k in
                        Toggle(k.title, isOn: Binding(get: { !disabled.contains(k) }, set: { setEnabled(k, $0) }))
                    }
                } label: { Image(systemName: "slider.horizontal.3") }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Choose which checks to run")
            }
            .padding(12)
            Divider()
            if issues.isEmpty {
                ContentUnavailableView {
                    Label("No issues found", systemImage: "checkmark.seal")
                } description: {
                    Text("Checks quotes have citations, citations match your sources, and flags long sentences, passive voice, contractions and informal words.")
                }
            } else {
                List {
                    ForEach(grouped, id: \.0) { kind, list in
                        DisclosureGroup(isExpanded: Binding(get: { expanded.contains(kind) },
                                                            set: { if $0 { expanded.insert(kind) } else { expanded.remove(kind) } })) {
                            Text(kind.advice).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            ForEach(list) { i in
                                Button { jump(i) } label: {
                                    Text(highlighted(i))
                                        .font(.system(size: 12, design: .serif))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(i.range.location == NSNotFound)
                                .help(i.range.location == NSNotFound ? "" : "Show in the essay")
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(color(kind)).frame(width: 7, height: 7)
                                Text(kind.title).font(.callout.weight(.medium))
                                Spacer()
                                Text("\(list.count)").font(.caption.weight(.semibold)).monospacedDigit()
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(color(kind).opacity(0.15), in: Capsule())
                            }
                        }
                    }
                }
                .listStyle(.sidebar)
            }
        }
        .task(id: "\(doc.statsVersion)-\(doc.citations.count)-\(doc.meta.style.rawValue)-\(disabledRaw)") { run() }
    }

    private func run() {
        issues = EssayReviewer.review(doc.storage, citations: doc.citations, style: doc.meta.style, disabled: disabled)
        if expanded.isEmpty, let first = grouped.first?.0 { expanded.insert(first) }
    }

    private func color(_ k: ReviewKind) -> Color {
        k.level == 0 ? .red : k.level == 1 ? Theme.orange : .secondary
    }

    private func highlighted(_ i: ReviewIssue) -> AttributedString {
        var a = AttributedString(i.excerpt)
        if i.range.location != NSNotFound {
            let word = (doc.storage.string as NSString).substring(with: NSRange(location: i.range.location, length: min(i.range.length, 60)))
            if let r = a.range(of: word.replacingOccurrences(of: "\n", with: " ")) {
                a[r].backgroundColor = color(i.kind).opacity(0.22)
            }
        }
        return a
    }

    private func jump(_ i: ReviewIssue) {
        guard i.range.location != NSNotFound, NSMaxRange(i.range) <= doc.storage.length else { return }
        doc.coordinator?.reveal(i.range, select: true)
    }
}
