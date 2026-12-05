import SwiftUI
import AppKit

// MARK: - Authorship

struct AuthorshipPanel: View {
    @ObservedObject var doc: EssayDocument
    @State private var report: AuthorshipReport?
    @State private var showReplay = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let r = report {
                    header(r)
                    composition(r)
                    checklist(r)
                    growth(r)
                    stats(r)
                    HStack(spacing: 8) {
                        Button { showReplay = true } label: { Label("Replay writing", systemImage: "play.fill") }
                            .disabled(r.eventCount == 0)
                        Menu {
                            Button("Authorship report (.html)") { Actions.exportReport(doc, pdf: false) }
                            Button("Authorship report (.pdf)") { Actions.exportReport(doc, pdf: true) }
                            Button("Raw tamper-evident log (.jsonl)") { Actions.exportLog(doc) }
                        } label: { Label("Export proof", systemImage: "checkmark.seal") }
                            .fixedSize()
                    }
                    .controlSize(.large)
                    Text("Every keystroke, deletion and paste is recorded on this Mac in a hash-chained log inside the essay's folder. Citations you insert from the Sources tab are tracked separately and never count against you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding(16)
        }
        .task(id: doc.statsVersion) { report = doc.makeReport() }
        .onAppear { doc.save() }
        .sheet(isPresented: $showReplay) { ReplayView(doc: doc) }
    }

    private func color(_ r: AuthorshipReport) -> Color { [Theme.green, Theme.orange, Color.red, Color.secondary][r.level] }

    private func header(_ r: AuthorshipReport) -> some View {
        HStack(spacing: 16) {
            RingGauge(value: r.level == 3 ? 0 : r.humanShare, color: color(r), lineWidth: 9) {
                VStack(spacing: 0) {
                    Text(r.level == 3 ? "–" : "\(Int((r.humanShare * 100).rounded()))%")
                        .font(.system(size: 22, weight: .bold)).monospacedDigit()
                    Text("typed").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 96, height: 96)
            VStack(alignment: .leading, spacing: 4) {
                Text(["Strong evidence", "Moderate evidence", "Weak evidence", "Not enough data"][r.level])
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color(r))
                Text(r.verdict).font(.callout)
                Text("\(r.eventCount.formatted()) recorded edits · \(AuthorshipAnalyzer.fmtDuration(r.activeSeconds)) active · \(r.sessions) session\(r.sessions == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(.secondary)
                Label(r.chainValid ? "Log intact" : "Log tampered", systemImage: r.chainValid ? "lock.fill" : "exclamationmark.lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(r.chainValid ? Theme.green : .red)
            }
        }
    }

    private func composition(_ r: AuthorshipReport) -> some View {
        let total = max(1, TextOrigin.allCases.map { r.composition[$0] ?? 0 }.reduce(0, +))
        return VStack(alignment: .leading, spacing: 7) {
            Text("Where the text came from").font(.subheadline.weight(.semibold))
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(TextOrigin.allCases) { o in
                        let n = r.composition[o] ?? 0
                        if n > 0 {
                            Rectangle().fill(Color(nsColor: o.color))
                                .frame(width: max(3, (geo.size.width - 6) * CGFloat(n) / CGFloat(total)))
                        }
                    }
                }
            }
            .frame(height: 10)
            .background(Theme.fill)
            .clipShape(Capsule())
            HStack(spacing: 12) {
                ForEach(TextOrigin.allCases) { o in
                    HStack(spacing: 4) {
                        Circle().fill(Color(nsColor: o.color)).frame(width: 7, height: 7)
                        Text("\(o == .typed ? "Typed" : o.label) \(Int((Double(r.composition[o] ?? 0) * 100 / Double(total)).rounded()))%")
                    }
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func checklist(_ r: AuthorshipReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Checks").font(.subheadline.weight(.semibold))
            ForEach(r.indicators) { i in
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: i.state == .pass ? "checkmark.circle.fill" : i.state == .warn ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .foregroundStyle(i.state == .pass ? Theme.green : i.state == .warn ? Theme.orange : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(i.title).font(.callout.weight(.medium))
                        Text(i.detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12)
        .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    private func growth(_ r: AuthorshipReport) -> some View {
        let pts = r.progress.map { Double($0.1) }
        let n = 24
        let bars: [Double] = pts.isEmpty ? [] : (1...n).map { i in pts[max(0, min(pts.count - 1, i * pts.count / n - 1))] }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Length over time").font(.subheadline.weight(.semibold))
            if bars.isEmpty {
                Text("Start writing to see how the essay grows.").font(.caption).foregroundStyle(.secondary)
            } else {
                MiniBars(values: bars, color: Theme.accent, height: 54)
                HStack {
                    Text(r.first.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
                    Spacer()
                    Text(r.last.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")
                }
                .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func stats(_ r: AuthorshipReport) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
            stat("Keystrokes", r.keystrokes.formatted())
            stat("Deleted / rewritten", r.deletedChars.formatted())
            stat("Pastes", "\(r.pasteEvents)")
            stat("Writing days", "\(r.days)")
            if let w = r.wpm { stat("Pace", String(format: "%.0f wpm", w)) }
            if let m = r.ikiMedianMs { stat("Typing rhythm", String(format: "%.0f ms", m)) }
        }
    }

    private func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v).font(.system(size: 15, weight: .semibold)).monospacedDigit()
            Text(k).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - Goals & writing stats

struct GoalsPanel: View {
    @ObservedObject var doc: EssayDocument
    @State private var stats = TextStats()

    private var hasDue: Binding<Bool> {
        Binding(get: { doc.meta.dueDate != nil }, set: { on in
            doc.meta.dueDate = on ? (doc.meta.dueDate ?? Calendar.current.date(byAdding: .day, value: 7, to: Date())) : nil
            doc.markDirty()
        })
    }
    private var due: Binding<Date> {
        Binding(get: { doc.meta.dueDate ?? Date() }, set: { doc.meta.dueDate = $0; doc.markDirty() })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                goal
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Status").font(.subheadline.weight(.semibold))
                    Picker("Status", selection: doc.metaBinding(\.status)) {
                        ForEach(EssayStatus.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Due date", isOn: hasDue).font(.subheadline.weight(.semibold))
                    if doc.meta.dueDate != nil {
                        DatePicker("Due", selection: due, displayedComponents: .date)
                            .datePickerStyle(.field)
                            .labelsHidden()
                        if let d = doc.meta.dueDate {
                            let days = DueText.days(until: d)
                            Text(days < 0 ? "Overdue by \(-days) day\(days == -1 ? "" : "s")" : days == 0 ? "Due today" : "\(days) day\(days == 1 ? "" : "s") left" + perDay(days))
                                .font(.caption)
                                .foregroundStyle(DueText.isUrgent(d) ? Theme.orange : .secondary)
                        }
                    }
                }
                Divider()
                week
                Divider()
                readability
            }
            .padding(16)
        }
        .task(id: doc.wordCount) { stats = TextStats(doc.storage.string) }
    }

    private func perDay(_ days: Int) -> String {
        let left = doc.meta.wordGoal - doc.wordCount
        guard left > 0, days > 0 else { return "" }
        return " · about \(Int((Double(left) / Double(days)).rounded(.up))) words a day"
    }

    private var goal: some View {
        let g = doc.meta.wordGoal
        let p = g > 0 ? Double(doc.wordCount) / Double(g) : 0
        return HStack(spacing: 16) {
            RingGauge(value: p, color: p >= 1 ? Theme.green : Theme.accent, lineWidth: 9) {
                VStack(spacing: 0) {
                    Text(g > 0 ? "\(Int((p * 100).rounded()))%" : "–").font(.system(size: 20, weight: .bold)).monospacedDigit()
                    Text("of goal").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 88, height: 88)
            VStack(alignment: .leading, spacing: 6) {
                Text("Word goal").font(.subheadline.weight(.semibold))
                HStack {
                    TextField("e.g. 1500", value: doc.metaBinding(\.wordGoal), format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                    Stepper("", value: doc.metaBinding(\.wordGoal), in: 0...100_000, step: 250).labelsHidden()
                }
                Text(g > 0 ? "\(doc.wordCount.formatted()) of \(g.formatted()) words" + (doc.wordCount >= g ? " — goal reached! 🎉" : "") : "Set a target length for this essay.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var week: some View {
        let cal = Calendar.current
        let vals: [Double] = (0..<7).reversed().map { back in
            Double(max(0, doc.meta.daily[EssayMeta.dayKey(cal.date(byAdding: .day, value: -back, to: Date())!)] ?? 0))
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("This week").font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(vals.reduce(0, +)).formatted()) words").font(.caption).foregroundStyle(.secondary)
            }
            MiniBars(values: vals, color: Theme.accent, labels: lastDaysLabels(), height: 60)
        }
    }

    private var readability: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Writing stats").font(.subheadline.weight(.semibold))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                cell("Sentences", stats.sentences.formatted())
                cell("Paragraphs", stats.paragraphs.formatted())
                cell("Avg. sentence", String(format: "%.1f words", stats.avgSentence))
                cell("Reading level", stats.words > 30 ? stats.gradeLabel : "–")
                cell("Reading ease", stats.words > 30 ? String(format: "%.0f / 100", stats.ease) : "–")
                cell("Characters", stats.characters.formatted())
            }
            if stats.longSentences > 0 {
                Label("\(stats.longSentences) sentence\(stats.longSentences == 1 ? " is" : "s are") over 35 words — consider splitting.", systemImage: "text.badge.minus")
                    .font(.caption).foregroundStyle(Theme.orange)
            }
            if !stats.overused.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Most repeated words").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    FlowRow(items: stats.overused.map { "\($0.0) ×\($0.1)" })
                }
            }
        }
    }

    private func cell(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v).font(.system(size: 14, weight: .semibold)).monospacedDigit()
            Text(k).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.fill.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// Simple wrapping row of small chips.
struct FlowRow: View {
    let items: [String]
    var body: some View {
        // Two-line wrap is enough for a handful of chips.
        let half = (items.count + 1) / 2
        VStack(alignment: .leading, spacing: 5) {
            ForEach([Array(items.prefix(half)), Array(items.dropFirst(half))], id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(row, id: \.self) { Pill(text: $0, color: Theme.accent) }
                }
            }
        }
    }
}

struct TextStats {
    var words = 0, sentences = 0, paragraphs = 0, characters = 0, syllables = 0, longSentences = 0
    var overused: [(String, Int)] = []

    init() {}

    init(_ text: String) {
        characters = text.filter { !$0.isNewline }.count
        paragraphs = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
        let sents = text.split(whereSeparator: { ".!?\n".contains($0) })
            .map { $0.split(whereSeparator: { $0.isWhitespace }).count }
            .filter { $0 > 0 }
        sentences = sents.count
        longSentences = sents.filter { $0 > 35 }.count
        let tokens = text.lowercased().split(whereSeparator: { !$0.isLetter && $0 != "'" }).map(String.init).filter { !$0.isEmpty }
        words = tokens.count
        syllables = tokens.reduce(0) { $0 + Self.syllables($1) }
        var freq: [String: Int] = [:]
        for t in tokens where t.count > 3 && !Self.stop.contains(t) { freq[t, default: 0] += 1 }
        overused = freq.filter { $0.value >= 4 }.sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }.prefix(6).map { ($0.key, $0.value) }
    }

    var avgSentence: Double { sentences > 0 ? Double(words) / Double(sentences) : 0 }
    var ease: Double {
        guard words > 0, sentences > 0 else { return 0 }
        return max(0, min(100, 206.835 - 1.015 * avgSentence - 84.6 * Double(syllables) / Double(words)))
    }
    var grade: Double {
        guard words > 0, sentences > 0 else { return 0 }
        return 0.39 * avgSentence + 11.8 * Double(syllables) / Double(words) - 15.59
    }
    var gradeLabel: String {
        let g = grade
        if g < 6 { return "Easy" }
        if g >= 16 { return "Graduate" }
        if g >= 13 { return "College" }
        return "Grade \(Int(g.rounded()))"
    }

    static func syllables(_ w: String) -> Int {
        let vowels = Set("aeiouy")
        var count = 0, prev = false
        for ch in w { let v = vowels.contains(ch); if v && !prev { count += 1 }; prev = v }
        if w.hasSuffix("e") && !w.hasSuffix("le") && count > 1 { count -= 1 }
        return max(1, count)
    }

    static let stop: Set<String> = ["that", "this", "with", "from", "have", "were", "they", "their", "there", "which", "would", "could", "should", "about", "into", "than", "then", "them", "these", "those", "when", "what", "where", "while", "also", "been", "being", "more", "most", "some", "such", "only", "other", "will", "each", "very", "just", "over", "even", "because", "does", "both", "many", "much", "your", "here", "upon", "between", "through", "after", "before", "where"]
}

// MARK: - Outline

struct OutlinePanel: View {
    @ObservedObject var doc: EssayDocument
    @State private var items: [(range: NSRange, block: BlockStyle, text: String)] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if items.isEmpty {
                ContentUnavailableView {
                    Label("No headings yet", systemImage: "list.bullet.indent")
                } description: {
                    Text("Use the paragraph style menu in the formatting bar (Title, Heading 1, Heading 2) and your headings will appear here. Click one to jump to it.")
                }
                .frame(maxHeight: .infinity)
            } else {
                List {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                        Button { doc.coordinator?.reveal(it.range) } label: {
                            HStack(spacing: 6) {
                                Rectangle().fill(it.block == .h2 ? Theme.border : Theme.accent).frame(width: 2, height: 16)
                                Text(it.text)
                                    .font(it.block == .title ? .headline : it.block == .h1 ? .callout.weight(.semibold) : .callout)
                                    .lineLimit(2)
                            }
                            .padding(.leading, it.block == .h2 ? 14 : 0)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.inset)
            }
        }
        .task(id: doc.wordCount) { items = Formatting.outline(doc.storage) }
        .onReceive(doc.$formatState) { _ in items = Formatting.outline(doc.storage) }
    }
}
