import SwiftUI
import AppKit
import AVFoundation

// MARK: - Notes tab (private notes per essay, saved as notes.md; never counted)

struct NotesPanel: View {
    @ObservedObject var doc: EssayDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Notes").font(.headline)
                    Spacer(minLength: 8)
                    Text("\(countWords(doc.notes)) words")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(1).fixedSize()
                }
                Text("Research notes, outline, reminders. Not part of the essay, word count or authorship.")
                    .font(.caption).foregroundStyle(.secondary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            Divider()
            TextEditor(text: $doc.notes)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 0, maxHeight: .infinity)
                .background(Theme.card)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Writing sprint timer

final class SprintTimer: ObservableObject {
    static let shared = SprintTimer()
    static let options = [5, 10, 15, 25, 45, 60]

    @Published private(set) var endsAt: Date?
    @Published private(set) var minutes = 0
    @Published private(set) var startWords = 0
    @Published private(set) var now = Date()
    @Published private(set) var lastResult: String?
    private weak var doc: EssayDocument?
    private var timer: Timer?

    var running: Bool { endsAt != nil }
    var remaining: TimeInterval { max(0, (endsAt ?? now).timeIntervalSince(now)) }
    var wordsWritten: Int { max(0, (doc?.wordCount ?? startWords) - startWords) }
    var progress: Double { minutes > 0 ? 1 - remaining / Double(minutes * 60) : 0 }

    func start(_ m: Int, doc: EssayDocument) {
        self.doc = doc
        minutes = m
        startWords = doc.wordCount
        now = Date()
        endsAt = now.addingTimeInterval(Double(m * 60))
        lastResult = nil
        timer?.invalidate()
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { finish(early: true) }

    private func tick() {
        now = Date()
        if let e = endsAt, now >= e { finish(early: false) }
    }

    private func finish(early: Bool) {
        timer?.invalidate()
        timer = nil
        guard endsAt != nil else { return }
        let words = wordsWritten
        let mins = max(1, Int((Double(minutes * 60) - remaining) / 60 + 0.5))
        endsAt = nil
        lastResult = "\(words) words in \(mins) min"
        if !early {
            NSSound(named: "Glass")?.play()
            NSApp.requestUserAttention(.informationalRequest)
            let a = NSAlert()
            a.messageText = "Sprint finished!"
            a.informativeText = "You wrote \(words) word\(words == 1 ? "" : "s") in \(minutes) minutes\(words > 0 ? " — about \(words / max(1, minutes)) per minute." : ".")"
            a.addButton(withTitle: "Nice")
            a.runModal()
        }
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct SprintControl: View {
    @ObservedObject var doc: EssayDocument
    @ObservedObject var sprint = SprintTimer.shared

    var body: some View {
        if sprint.running {
            HStack(spacing: 6) {
                RingGauge(value: sprint.progress, lineWidth: 2.5) { EmptyView() }.frame(width: 14, height: 14)
                Text(SprintTimer.clock(sprint.remaining)).monospacedDigit().foregroundStyle(Theme.accent)
                Text("+\(sprint.wordsWritten)").monospacedDigit()
                Button { sprint.stop() } label: { Image(systemName: "stop.fill") }
                    .buttonStyle(.plain)
                    .help("Stop the sprint")
            }
            .fixedSize()
        } else {
            Menu {
                Section("Write without stopping for…") {
                    ForEach(SprintTimer.options, id: \.self) { m in
                        Button("\(m) minutes") { sprint.start(m, doc: doc) }
                    }
                }
                if let r = sprint.lastResult { Section("Last sprint") { Text(r) } }
            } label: {
                Label("Sprint", systemImage: "timer")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .controlSize(.small)
            .font(.caption)
            .fixedSize()
            .help("Start a timed writing sprint")
        }
    }
}

// MARK: - Read aloud (macOS voices, on device)

final class ReadAloud: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = ReadAloud()
    @Published private(set) var speaking = false
    private let synth = AVSpeechSynthesizer()
    private weak var tv: NSTextView?
    private var base = 0
    private var lastRange: NSRange?

    override init() {
        super.init()
        synth.delegate = self
    }

    static let rateKey = "speechRate"

    func toggle(_ doc: EssayDocument?) {
        if speaking { stop(); return }
        guard let doc, let tv = doc.textView else { return }
        let s = doc.storage.string as NSString
        var r = tv.selectedRange()
        if r.length == 0 {
            if r.location >= s.length { r.location = 0 }
            r = NSRange(location: r.location, length: s.length - r.location)
        }
        let text = s.substring(with: r)
        guard !text.trimmed.isEmpty else { NSSound.beep(); return }
        self.tv = tv
        base = r.location
        let u = AVSpeechUtterance(string: text)
        let saved = UserDefaults.standard.double(forKey: Self.rateKey)
        u.rate = Float(saved > 0 ? saved : Double(AVSpeechUtteranceDefaultSpeechRate))
        if let lang = Locale.preferredLanguages.first, let v = AVSpeechSynthesisVoice(language: lang) { u.voice = v }
        speaking = true
        synth.speak(u)
    }

    func stop() {
        synth.stopSpeaking(at: .immediate)
        clear()
        speaking = false
    }

    private func clear() {
        if let r = lastRange, let lm = tv?.layoutManager, NSMaxRange(r) <= (tv?.textStorage?.length ?? 0) {
            lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: r)
            lm.removeTemporaryAttribute(.underlineColor, forCharacterRange: r)
        }
        lastRange = nil
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [self] in
            clear()
            guard let tv, let lm = tv.layoutManager else { return }
            let r = NSRange(location: base + characterRange.location, length: characterRange.length)
            guard NSMaxRange(r) <= (tv.textStorage?.length ?? 0) else { return }
            lm.addTemporaryAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue, .underlineColor: Theme.nsAccent], forCharacterRange: r)
            lastRange = r
            tv.scrollRangeToVisible(r)
        }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.clear(); self.speaking = false }
    }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { self.clear(); self.speaking = false }
    }
}

// MARK: - Editor preferences (spelling, grammar, smart quotes)

enum EditorPrefs {
    static let spell = "spellCheck", grammar = "grammarCheck", autocorrect = "autoCorrect", smart = "smartQuotes"

    static func bool(_ k: String, _ def: Bool) -> Bool {
        UserDefaults.standard.object(forKey: k) as? Bool ?? def
    }

    static func apply(to tv: NSTextView) {
        tv.isContinuousSpellCheckingEnabled = bool(spell, true)
        tv.isGrammarCheckingEnabled = bool(grammar, false)
        tv.isAutomaticSpellingCorrectionEnabled = bool(autocorrect, false)
        let sq = bool(smart, false)
        tv.isAutomaticQuoteSubstitutionEnabled = sq
        tv.isAutomaticDashSubstitutionEnabled = sq
    }

    static func applyToOpenEssay() {
        if let tv = Library.shared.openDoc?.textView { apply(to: tv) }
    }
}

struct WritingSettingsSection: View {
    @AppStorage(EditorPrefs.spell) private var spell = true
    @AppStorage(EditorPrefs.grammar) private var grammar = false
    @AppStorage(EditorPrefs.autocorrect) private var autocorrect = false
    @AppStorage(EditorPrefs.smart) private var smart = false
    @AppStorage(ReadAloud.rateKey) private var rate = Double(AVSpeechUtteranceDefaultSpeechRate)

    var body: some View {
        Section("Writing") {
            Toggle("Check spelling as you type", isOn: $spell)
            Toggle("Check grammar as you type", isOn: $grammar)
            Toggle("Correct spelling automatically", isOn: $autocorrect)
            Toggle("Smart quotes and dashes (“ ” —)", isOn: $smart)
            LabeledContent("Read-aloud speed") {
                Slider(value: $rate, in: Double(AVSpeechUtteranceMinimumSpeechRate + 0.2)...Double(AVSpeechUtteranceMaximumSpeechRate - 0.2)) {
                    EmptyView()
                } minimumValueLabel: { Image(systemName: "tortoise") } maximumValueLabel: { Image(systemName: "hare") }
            }
            Text("Spelling and grammar use the dictionaries built into macOS — nothing leaves your Mac.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .onChange(of: spell) { EditorPrefs.applyToOpenEssay() }
        .onChange(of: grammar) { EditorPrefs.applyToOpenEssay() }
        .onChange(of: autocorrect) { EditorPrefs.applyToOpenEssay() }
        .onChange(of: smart) { EditorPrefs.applyToOpenEssay() }
    }
}

// MARK: - Search inside every essay

struct SearchHit: Identifiable {
    let essay: EssaySummary
    let count: Int
    let context: String
    let titleMatch: Bool
    var id: URL { essay.url }
}

enum LibrarySearch {
    static func run(_ q: String, in essays: [EssaySummary]) -> [SearchHit] {
        let q = q.trimmed
        guard q.count >= 2 else { return [] }
        var hits: [SearchHit] = []
        for e in essays {
            let text = (try? String(contentsOf: EssayDocument.paths(e.url).text, encoding: .utf8)) ?? ""
            let notes = (try? String(contentsOf: EssayDocument.notesURL(e.url), encoding: .utf8)) ?? ""
            let ns = text as NSString
            var count = 0
            var first: NSRange?
            var r = NSRange(location: 0, length: ns.length)
            while true {
                let f = ns.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: r)
                if f.location == NSNotFound { break }
                if first == nil { first = f }
                count += 1
                r = NSRange(location: NSMaxRange(f), length: ns.length - NSMaxRange(f))
            }
            let inNotes = notes.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let titleMatch = e.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            guard count > 0 || titleMatch || inNotes else { continue }
            let ctx = first.map { EssayReviewer.context(ns, $0) } ?? (inNotes ? "Found in notes" : e.snippet)
            hits.append(SearchHit(essay: e, count: count, context: ctx, titleMatch: titleMatch))
        }
        return hits.sorted { ($0.titleMatch ? 1 : 0, $0.count) > ($1.titleMatch ? 1 : 0, $1.count) }
    }
}

struct SearchAllSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search the text of every essay", text: $query)
                    .textFieldStyle(.plain).font(.title3)
                    .focused($focused)
                    .onSubmit { if let h = hits.first { open(h) } }
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(14)
            Divider()
            if hits.isEmpty {
                ContentUnavailableView {
                    Label(query.trimmed.count < 2 ? "Search all essays" : "No matches", systemImage: "doc.text.magnifyingglass")
                } description: {
                    Text(query.trimmed.count < 2 ? "Finds words in essay titles, text and notes across your whole library." : "Nothing in your library contains “\(query.trimmed)”.")
                }
                .frame(maxHeight: .infinity)
            } else {
                List(hits) { h in
                    Button { open(h) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(h.essay.title).font(.headline)
                                Text(library.folderName(h.essay.folder)).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                if h.count > 0 { Text("\(h.count) match\(h.count == 1 ? "" : "es")").font(.caption).foregroundStyle(.secondary) }
                            }
                            Text(h.context).font(.system(size: 12, design: .serif)).foregroundStyle(.secondary).lineLimit(2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 620, height: 460)
        .onAppear { focused = true; library.refreshAll() }
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 180_000_000)
            let q = query, essays = library.allEssays
            hits = await Task.detached { LibrarySearch.run(q, in: essays) }.value
        }
    }

    private func open(_ h: SearchHit) {
        let q = query.trimmed
        dismiss()
        library.open(h.essay)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard let doc = library.openDoc, doc.url == h.essay.url else { return }
            let r = (doc.storage.string as NSString).range(of: q, options: [.caseInsensitive, .diacriticInsensitive])
            if r.location != NSNotFound { doc.coordinator?.reveal(r, select: true) }
        }
    }
}
