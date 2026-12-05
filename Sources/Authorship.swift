import Foundation
import AppKit

struct AuthorshipReport {
    struct Indicator: Identifiable {
        enum State { case pass, warn, info }
        let id = UUID()
        let state: State
        let title: String
        let detail: String
    }

    var title = ""
    var author = ""
    var generated = Date()
    var eventCount = 0
    var chainValid = true
    var brokenAt: Int?
    var replayMatches = true
    var composition: [TextOrigin: Int] = [:]
    var typedChars = 0, pastedChars = 0, importedChars = 0, citationChars = 0, deletedChars = 0
    var keystrokes = 0, pasteEvents = 0, undoEvents = 0
    var activeSeconds: Double = 0
    var sessions = 0, days = 0
    var first: Date?, last: Date?
    var ikiMedianMs: Double?, ikiCV: Double?, ikiSamples = 0
    var revisionRatio: Double = 0
    var humanShare: Double = 0
    var words = 0
    var wpm: Double?
    var finalHash = ""
    var chainHead = ""
    var progress: [(Int, Int)] = []      // (event index, document length)
    var pasteMarks: [(Int, Int)] = []
    var daily: [(Date, Double, Int)] = [] // (day, active minutes, edits)
    var indicators: [Indicator] = []
    var verdict = ""
    var level = 0                        // 0 strong, 1 moderate, 2 weak, 3 not enough data

    var activeMinutes: Double { activeSeconds / 60 }
}

enum AuthorshipAnalyzer {
    static func fmtDuration(_ s: Double) -> String {
        let m = Int(s / 60)
        if m < 1 { return "\(Int(s)) s" }
        if m < 60 { return "\(m) min" }
        return "\(m / 60) h \(m % 60) min"
    }

    static func analyze(_ s: EssaySnapshot) -> AuthorshipReport {
        var r = AuthorshipReport()
        r.title = s.meta.title
        r.author = s.meta.authorName
        let events = s.events
        r.eventCount = events.filter(\.isEdit).count
        (r.chainValid, r.brokenAt) = AuthorshipLog.verify(events)
        let (replayed, applied) = AuthorshipLog.replay(events)
        r.replayMatches = applied && replayed == s.text
        r.composition = s.composition
        r.finalHash = sha256Hex(s.text)
        r.chainHead = events.last?.hash ?? AuthorshipLog.genesis
        r.words = countWords(s.text)

        // Tallies
        let human: Set<ProvEvent.Kind> = [.type, .delete, .replace, .paste, .move, .citation, .undo]
        var humanTimes: [Double] = []
        var len = 0
        var idx = 0
        for e in events where e.isEdit {
            let insLen = (e.ins as NSString).length
            switch e.kind {
            case .type, .replace:
                r.typedChars += e.ins.count; r.keystrokes += 1; r.deletedChars += e.del
            case .delete:
                r.keystrokes += 1; r.deletedChars += e.del
            case .paste:
                r.pastedChars += e.ins.count; r.pasteEvents += 1; r.deletedChars += e.del
            case .citation:
                r.citationChars += e.ins.count
            case .imported:
                r.importedChars += e.ins.count
            case .undo:
                r.undoEvents += 1
            case .move, .open:
                break
            }
            if human.contains(e.kind) { humanTimes.append(e.t) }
            len += insLen - e.del
            idx += 1
            r.progress.append((idx, max(0, len)))
            if e.kind == .paste || e.kind == .imported { r.pasteMarks.append((idx, max(0, len))) }
        }
        // Downsample progress to ~300 points
        if r.progress.count > 300 {
            let step = Double(r.progress.count) / 300
            var sampled: [(Int, Int)] = []
            var k = 0.0
            while Int(k) < r.progress.count { sampled.append(r.progress[Int(k)]); k += step }
            if let lastP = r.progress.last { sampled.append(lastP) }
            r.progress = sampled
        }

        // Time
        if let f = humanTimes.first, let l = humanTimes.last {
            r.first = Date(timeIntervalSince1970: f)
            r.last = Date(timeIntervalSince1970: l)
        }
        var dayActive: [Date: (Double, Int)] = [:]
        let cal = Calendar.current
        r.sessions = humanTimes.isEmpty ? 0 : 1
        for (i, t) in humanTimes.enumerated() {
            let day = cal.startOfDay(for: Date(timeIntervalSince1970: t))
            var entry = dayActive[day] ?? (0, 0)
            entry.1 += 1
            if i > 0 {
                let gap = t - humanTimes[i - 1]
                if gap <= 120 { r.activeSeconds += gap; entry.0 += gap }
                if gap > 1800 { r.sessions += 1 }
            }
            dayActive[day] = entry
        }
        r.days = dayActive.count
        r.daily = dayActive.keys.sorted().map { ($0, dayActive[$0]!.0 / 60, dayActive[$0]!.1) }

        // Keystroke rhythm (inter-key intervals between single-character typing events)
        var ikis: [Double] = []
        var prevType: ProvEvent?
        for e in events {
            guard e.kind == .type, (e.ins as NSString).length == 1 else { if e.isEdit { prevType = nil }; continue }
            if let p = prevType {
                let gap = e.t - p.t
                if gap > 0 && gap < 2.0 { ikis.append(gap * 1000) }
            }
            prevType = e
        }
        r.ikiSamples = ikis.count
        if ikis.count >= 10 {
            let sorted = ikis.sorted()
            r.ikiMedianMs = sorted[sorted.count / 2]
            let mean = ikis.reduce(0, +) / Double(ikis.count)
            let variance = ikis.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(ikis.count)
            r.ikiCV = mean > 0 ? sqrt(variance) / mean : 0
        }

        r.revisionRatio = Double(r.deletedChars) / Double(max(r.typedChars, 1))
        let typed = Double(s.composition[.typed] ?? 0)
        let others = Double((s.composition[.pasted] ?? 0) + (s.composition[.imported] ?? 0))
        r.humanShare = typed + others > 0 ? typed / (typed + others) : 0
        if r.activeMinutes >= 1 { r.wpm = Double(r.words) / r.activeMinutes }

        // Indicators
        var ind: [AuthorshipReport.Indicator] = []
        ind.append(r.chainValid
            ? .init(state: .pass, title: "Tamper-evident log intact", detail: "All \(events.count) log entries are linked by an unbroken SHA-256 hash chain.")
            : .init(state: .warn, title: "Log chain broken", detail: "Entry #\(r.brokenAt ?? 0) doesn't match its hash — the log was edited outside Essay Studio."))
        ind.append(r.replayMatches
            ? .init(state: .pass, title: "Log reproduces the essay", detail: "Replaying every recorded edit rebuilds the current text exactly.")
            : .init(state: .warn, title: "Text differs from the log", detail: "The current text can't be rebuilt from the log (it may have been edited outside the app)."))
        let pct = Int((r.humanShare * 100).rounded())
        if r.words == 0 {
            ind.append(.init(state: .info, title: "No text yet", detail: "Start writing to build your authorship record."))
        } else if r.humanShare >= 0.85 {
            ind.append(.init(state: .pass, title: "\(pct)% typed by hand", detail: "Share of the essay body (citations excluded) that was typed in Essay Studio."))
        } else {
            ind.append(.init(state: .warn, title: "Only \(pct)% typed by hand", detail: "The rest of the body was pasted or imported. Citations are not counted."))
        }
        if let w = r.wpm, r.words >= 100 {
            ind.append(w <= 35
                ? .init(state: .pass, title: "Natural composing pace", detail: String(format: "%.1f words per active minute — typical of drafting your own ideas (copy-typing is usually 40+).", w))
                : .init(state: .warn, title: "Very fast composing pace", detail: String(format: "%.1f words per active minute — faster than typical original drafting.", w)))
        } else {
            ind.append(.init(state: .info, title: "Composing pace", detail: "Needs at least 100 words to evaluate."))
        }
        if r.keystrokes >= 200 {
            ind.append(r.revisionRatio >= 0.05
                ? .init(state: .pass, title: "Evidence of revision", detail: String(format: "Deleted or rewrote %.0f%% as much text as was typed.", r.revisionRatio * 100))
                : .init(state: .warn, title: "Almost no revision", detail: "The text was typed nearly straight through with very few corrections."))
        } else {
            ind.append(.init(state: .info, title: "Revision behaviour", detail: "Needs at least 200 keystrokes to evaluate."))
        }
        if let cv = r.ikiCV, let med = r.ikiMedianMs, r.ikiSamples >= 100 {
            ind.append(cv >= 0.5 && med >= 40
                ? .init(state: .pass, title: "Human typing rhythm", detail: String(format: "Keystroke timing varies naturally (median %.0f ms, variation %.2f).", med, cv))
                : .init(state: .warn, title: "Unusually even typing rhythm", detail: String(format: "Keystroke timing is very uniform (median %.0f ms, variation %.2f), which can indicate automated typing.", med, cv)))
        } else {
            ind.append(.init(state: .info, title: "Typing rhythm", detail: "Needs at least 100 keystrokes to evaluate."))
        }
        ind.append(.init(state: .info, title: "Writing timeline",
                         detail: "\(r.sessions) session\(r.sessions == 1 ? "" : "s") over \(r.days) day\(r.days == 1 ? "" : "s"), \(fmtDuration(r.activeSeconds)) of active writing, \(r.pasteEvents) paste\(r.pasteEvents == 1 ? "" : "s")."))
        r.indicators = ind

        let scored = ind.filter { $0.state != .info }
        let passed = scored.filter { $0.state == .pass }.count
        if r.keystrokes < 100 {
            r.level = 3; r.verdict = "Not enough writing recorded yet"
        } else if passed == scored.count && scored.count >= 5 {
            r.level = 0; r.verdict = "Strong evidence of human authorship"
        } else if r.chainValid && r.replayMatches && scored.count - passed <= 2 {
            r.level = 1; r.verdict = "Moderate evidence of human authorship"
        } else {
            r.level = 2; r.verdict = "Weak evidence — review the flagged items"
        }
        return r
    }

    // MARK: - HTML report

    static func reportHTML(_ r: AuthorshipReport, snapshot s: EssaySnapshot, includeChart: Bool = true) -> String {
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        let dayF = DateFormatter(); dayF.dateStyle = .medium; dayF.timeStyle = .none
        let total = max(1, TextOrigin.allCases.map { r.composition[$0] ?? 0 }.reduce(0, +))
        let bar = TextOrigin.allCases.compactMap { o -> String? in
            let n = r.composition[o] ?? 0
            guard n > 0 else { return nil }
            return "<div style=\"width:\(Double(n) * 100 / Double(total))%;background:\(o.hex)\" title=\"\(o.label)\"></div>"
        }.joined()
        let legend = TextOrigin.allCases.map { o in
            "<span class=\"lg\"><i style=\"background:\(o.hex)\"></i>\(o.label): \(r.composition[o] ?? 0) chars</span>"
        }.joined(separator: " ")
        let indicators = r.indicators.map { i -> String in
            let (sym, cls) = i.state == .pass ? ("✓", "pass") : i.state == .warn ? ("!", "warn") : ("i", "info")
            return "<tr><td class=\"\(cls)\">\(sym)</td><td><b>\(htmlEscape(i.title))</b><br><span class=\"muted\">\(htmlEscape(i.detail))</span></td></tr>"
        }.joined(separator: "\n")
        let verdictColor = ["#1e8e3e", "#b26a00", "#c5221f", "#666"][r.level]
        func row(_ k: String, _ v: String) -> String { "<tr><td>\(k)</td><td><b>\(v)</b></td></tr>" }
        let stats = [
            row("Words in essay", "\(r.words)"),
            row("Hand-typed share (citations excluded)", "\(Int((r.humanShare * 100).rounded()))%"),
            row("Recorded edits", "\(r.eventCount)"),
            row("Keystrokes (typing + deleting)", "\(r.keystrokes)"),
            row("Characters typed", "\(r.typedChars)"),
            row("Characters deleted / rewritten", "\(r.deletedChars)"),
            row("Paste events", "\(r.pasteEvents) (\(r.pastedChars) chars)"),
            row("Imported text", "\(r.importedChars) chars"),
            row("Citations inserted (excluded)", "\(r.citationChars) chars"),
            row("Undo / redo", "\(r.undoEvents)"),
            row("Active writing time", fmtDuration(r.activeSeconds)),
            row("Writing sessions", "\(r.sessions) over \(r.days) day(s)"),
            row("First edit", r.first.map { df.string(from: $0) } ?? "—"),
            row("Last edit", r.last.map { df.string(from: $0) } ?? "—"),
            row("Composing pace", r.wpm.map { String(format: "%.1f words / active minute", $0) } ?? "—"),
            row("Keystroke rhythm", r.ikiMedianMs.map { String(format: "median %.0f ms, variation %.2f (%d samples)", $0, r.ikiCV ?? 0, r.ikiSamples) } ?? "—"),
        ].joined(separator: "\n")
        let daily = r.daily.map { "<tr><td>\(dayF.string(from: $0.0))</td><td>\(String(format: "%.0f", $0.1)) min</td><td>\($0.2) edits</td></tr>" }.joined(separator: "\n")

        var chart = ""
        if includeChart, r.progress.count > 1 {
            let W = 640.0, H = 200.0
            let maxX = Double(r.progress.last!.0), maxY = Double(max(1, r.progress.map(\.1).max() ?? 1))
            let pts = r.progress.map { String(format: "%.1f,%.1f", Double($0.0) / maxX * W, H - Double($0.1) / maxY * H) }.joined(separator: " ")
            let marks = r.pasteMarks.prefix(200).map {
                String(format: "<circle cx=\"%.1f\" cy=\"%.1f\" r=\"4\" fill=\"#ff9500\"/>", Double($0.0) / maxX * W, H - Double($0.1) / maxY * H)
            }.joined()
            chart = """
            <h2>How the essay grew</h2>
            <p class="muted">Document length after each recorded edit. Steady climbs with small dips are typical of drafting; orange dots are pastes or imports.</p>
            <svg viewBox="-4 -8 \(Int(W) + 8) \(Int(H) + 16)" width="100%" style="max-width:680px;border:1px solid #ddd;border-radius:6px;background:#fafafa">
            <polyline fill="none" stroke="#34c759" stroke-width="2" points="\(pts)"/>\(marks)</svg>
            """
        }

        return """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>Authorship Report — \(htmlEscape(r.title))</title>
        <style>
        body{font-family:-apple-system,Helvetica,Arial,sans-serif;max-width:760px;margin:40px auto;padding:0 20px;color:#222;line-height:1.45}
        h1{font-size:22px;margin-bottom:2px} h2{font-size:16px;margin-top:28px;border-bottom:1px solid #eee;padding-bottom:4px}
        .muted{color:#666;font-size:13px} .verdict{font-size:18px;font-weight:600;color:\(verdictColor);padding:12px 14px;border:2px solid \(verdictColor);border-radius:8px;margin:16px 0}
        table{border-collapse:collapse;width:100%} td{padding:6px 8px;border-bottom:1px solid #f0f0f0;vertical-align:top;font-size:14px}
        td.pass{color:#1e8e3e;font-weight:bold;width:20px} td.warn{color:#c5221f;font-weight:bold;width:20px} td.info{color:#888;font-weight:bold;width:20px}
        .bar{display:flex;height:16px;border-radius:8px;overflow:hidden;background:#eee;margin:8px 0} .bar div{height:100%}
        .lg{font-size:13px;margin-right:12px;white-space:nowrap} .lg i{display:inline-block;width:10px;height:10px;border-radius:2px;margin-right:4px}
        code{font-size:11px;word-break:break-all;background:#f5f5f5;padding:2px 4px;border-radius:3px}
        </style></head><body>
        <h1>Authorship Report</h1>
        <div class="muted">“\(htmlEscape(r.title))”\(r.author.isEmpty ? "" : " by " + htmlEscape(r.author)) · generated \(df.string(from: r.generated)) by Essay Studio (offline)</div>
        <div class="verdict">\(htmlEscape(r.verdict))</div>
        <h2>Where the text came from</h2>
        <div class="bar">\(bar)</div>
        <div>\(legend)</div>
        <p class="muted">Citations inserted from the source list are tracked separately and are not counted against the author.</p>
        <h2>Indicators</h2>
        <table>\(indicators)</table>
        \(chart)
        <h2>Writing statistics</h2>
        <table>\(stats)</table>
        <h2>Activity by day</h2>
        <table>\(daily.isEmpty ? "<tr><td>No edits recorded yet.</td></tr>" : daily)</table>
        <h2>Verification</h2>
        <p class="muted">Every keystroke, deletion, paste and import is written to <code>authorship-log.jsonl</code> in the essay's folder. Each entry contains the SHA-256 hash of the previous one, so editing or removing any entry breaks the chain. Anyone with Essay Studio can open the log via <b>Essay ▸ Verify Authorship Log…</b>, which re-checks the chain and replays every edit to rebuild the essay.</p>
        <table>
        \(row("SHA-256 of essay text", "<code>\(r.finalHash)</code>"))
        \(row("Final log hash (chain head)", "<code>\(r.chainHead)</code>"))
        \(row("Hash chain", r.chainValid ? "valid" : "BROKEN at entry \(r.brokenAt ?? 0)"))
        \(row("Replay reproduces text", r.replayMatches ? "yes" : "no"))
        </table>
        <p class="muted" style="margin-top:24px">This report summarizes how the essay was written inside Essay Studio. It is strong evidence of an authentic writing process, but like any process record it cannot by itself rule out every form of outside help (for example, someone retyping text by hand). Reviewers can replay the full log to see the essay being written.</p>
        </body></html>
        """
    }
}
