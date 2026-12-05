import SwiftUI
import AppKit

// MARK: - Home dashboard

struct HomeView: View {
    @EnvironmentObject var library: Library
    @AppStorage("defaultAuthor") private var author = ""
    @State private var showCite = false

    private var active: [EssaySummary] { library.allEssays.filter { $0.status != .final } }
    private var continueItems: [EssaySummary] { Array((active.isEmpty ? library.allEssays : active).prefix(4)) }
    private var upcoming: [EssaySummary] {
        library.allEssays.filter { $0.dueDate != nil && $0.status != .final && DueText.days(until: $0.dueDate!) >= -3 }
            .sorted { $0.dueDate! < $1.dueDate! }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header
                statCards
                HStack(alignment: .top, spacing: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        sectionTitle("Continue writing")
                        if continueItems.isEmpty {
                            Card {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("No essays yet").font(.headline)
                                    Text("Create your first essay, or import a Word / PDF / text document. Everything stays in folders on this Mac.")
                                        .font(.callout).foregroundStyle(.secondary)
                                    Button("New Essay") { library.page = .folder; library.newEssay() }
                                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                                }
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                                ForEach(continueItems) { e in ContinueCard(e: e).onTapGesture { library.open(e) } }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 12) {
                        sectionTitle("Coming up")
                        Card {
                            if upcoming.isEmpty {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: "calendar").font(.title2).foregroundStyle(.secondary)
                                    Text("No deadlines").font(.callout.weight(.semibold))
                                    Text("Add a due date in an essay's Goals tab and it shows up here.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 0) {
                                    ForEach(Array(upcoming.prefix(6).enumerated()), id: \.element.id) { i, e in
                                        if i > 0 { Divider().padding(.vertical, 8) }
                                        DeadlineRow(e: e).contentShape(Rectangle()).onTapGesture { library.open(e) }
                                    }
                                }
                            }
                        }
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Label("Verify a classmate's log", systemImage: "checkmark.shield")
                                    .font(.callout.weight(.semibold))
                                Text("Open an exported authorship log (.jsonl) to check its hash chain and see how the essay was written.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Button("Verify Log…") { Actions.verifyLog() }
                            }
                        }
                    }
                    .frame(width: 300)
                }
            }
            .padding(.horizontal, 34)
            .padding(.vertical, 28)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Home")
        .sheet(isPresented: $showCite) { QuickCiteSheet() }
        .onAppear { library.refreshAll() }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let part = h < 12 ? "Good morning" : h < 18 ? "Good afternoon" : "Good evening"
        let first = author.split(separator: " ").first.map(String.init) ?? ""
        return first.isEmpty ? part : "\(part), \(first)"
    }

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Date().formatted(.dateTime.weekday(.wide).month(.wide).day()).uppercased())
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(greeting).font(Theme.serif(30, weight: .semibold))
            }
            Spacer()
            HStack(spacing: 8) {
                Button { library.showSearch = true } label: { Label("Search", systemImage: "magnifyingglass") }
                    .help("Search the text of every essay (⇧⌘F)")
                Button { Actions.importDocuments() } label: { Label("Import", systemImage: "square.and.arrow.down") }
                Button { showCite = true } label: { Label("Cite a link", systemImage: "link") }
                Button { library.showTemplates = true } label: { Label("New essay", systemImage: "square.and.pencil") }
                    .buttonStyle(.borderedProminent).tint(Theme.accent)
            }
            .controlSize(.large)
        }
    }

    private var statCards: some View {
        let week = library.wordsPerDay(7)
        let total = week.reduce(0, +)
        let shares = library.allEssays.compactMap(\.typedShare)
        let avg = shares.isEmpty ? nil : shares.reduce(0, +) / Double(shares.count)
        let streak = library.streak
        return HStack(spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    statLabel("Words this week")
                    Text(total.formatted()).font(.system(size: 26, weight: .bold)).monospacedDigit()
                    MiniBars(values: week.map(Double.init), labels: lastDaysLabels(), height: 34)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    statLabel("Writing streak")
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(streak)").font(.system(size: 26, weight: .bold)).monospacedDigit()
                        Text(streak == 1 ? "day" : "days").foregroundStyle(.secondary)
                    }
                    Text(streak > 0 ? "Keep it going — write a little today." : "Write a few sentences to start a streak.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    statLabel("In progress")
                    Text("\(active.count)").font(.system(size: 26, weight: .bold)).monospacedDigit()
                    let due = upcoming.filter { DueText.days(until: $0.dueDate!) <= 7 }.count
                    Text(due > 0 ? "\(due) due in the next 7 days" : "\(library.allEssays.count) essays in your library")
                        .font(.caption).foregroundStyle(due > 0 ? Theme.orange : .secondary)
                    Spacer(minLength: 0)
                }
            }
            Card {
                HStack(spacing: 12) {
                    RingGauge(value: avg ?? 0, color: Theme.green, lineWidth: 7) {
                        Text(avg.map { "\(Int(($0 * 100).rounded()))%" } ?? "–").font(.system(size: 14, weight: .bold))
                    }
                    .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        statLabel("Typed by you")
                        Text("Average across your essays, citations excluded.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func statLabel(_ s: String) -> some View {
        Text(s.uppercased()).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.title3.weight(.semibold))
    }
}

struct ContinueCard: View {
    @EnvironmentObject var library: Library
    let e: EssaySummary
    @State private var hover = false

    var body: some View {
        Card(highlighted: hover) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2).fill(library.color(of: e.folder).color).frame(width: 9, height: 9)
                    Text(library.folderName(e.folder)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    if let d = e.dueDate { Pill(text: DueText.short(d), color: DueText.isUrgent(d) ? Theme.orange : .gray) }
                    else { Pill(text: e.status.label, color: e.status.color) }
                }
                Text(e.title).font(Theme.serif(17, weight: .semibold)).lineLimit(2)
                Text(e.snippet.isEmpty ? "Empty — start writing." : e.snippet)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(3)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                if let p = e.progress {
                    ProgressBar(value: p, color: p >= 1 ? Theme.green : Theme.accent)
                }
                HStack {
                    Text(e.wordGoal > 0 ? "\(e.words.formatted()) / \(e.wordGoal.formatted()) words" : "\(e.words.formatted()) words")
                    Spacer()
                    Text(e.modified, format: .relative(presentation: .named))
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onHover { hover = $0 }
        .contentShape(Rectangle())
    }
}

struct DeadlineRow: View {
    @EnvironmentObject var library: Library
    let e: EssaySummary
    var body: some View {
        let d = e.dueDate ?? Date()
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                Text(d.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.system(size: 9, weight: .bold))
                Text(d.formatted(.dateTime.day())).font(.system(size: 17, weight: .bold))
            }
            .foregroundStyle(DueText.isUrgent(d) ? Theme.orange : Theme.accent)
            .frame(width: 40, height: 40)
            .background((DueText.isUrgent(d) ? Theme.orange : Theme.accent).opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(.callout.weight(.medium)).lineLimit(1)
                Text("\(DueText.short(d)) · \(library.folderName(e.folder))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let p = e.progress {
                Text("\(Int(min(1, p) * 100))%").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Quick cite (paste a link without opening an essay)

struct QuickCiteSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @AppStorage("defaultStyle") private var styleRaw = CitationStyle.mla.rawValue
    @State private var link = ""
    @State private var looking = false
    @State private var result: Citation?
    @State private var notes: [String] = []
    @State private var editing: Citation?
    @State private var added: String?

    private var style: CitationStyle { CitationStyle(rawValue: styleRaw) ?? .mla }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Cite a link", systemImage: "link").font(.title3.weight(.semibold))
                Spacer()
                Picker("", selection: $styleRaw) {
                    ForEach(CitationStyle.allCases) { Text($0.short).tag($0.rawValue) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 290)
            }
            HStack(spacing: 8) {
                TextField("Paste a web address or DOI…", text: $link)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.large)
                    .onSubmit { lookup() }
                if looking { ProgressView().controlSize(.small).frame(width: 60) }
                else {
                    Button("Cite") { lookup() }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                        .controlSize(.large)
                        .disabled(link.trimmed.isEmpty)
                }
            }
            if let c = result {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notes, id: \.self) { n in
                        Label(n, systemImage: n.hasPrefix("Filled in") ? "checkmark.circle.fill" : "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(n.hasPrefix("Filled in") ? Theme.green : Theme.orange)
                    }
                    HStack(spacing: 6) {
                        Pill(text: c.type.shortLabel, color: c.type.tint)
                        if !c.year.isEmpty { Pill(text: c.year, color: .gray) }
                    }
                    Text(CitationFormatter.entry(c, style: style).swiftUI)
                        .font(.system(size: 14, design: .serif))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
                    HStack(spacing: 6) {
                        Text("In-text:").foregroundStyle(.secondary)
                        Text(CitationFormatter.inText(c, style: style, page: "", number: 1)).font(.system(.callout, design: .serif))
                    }
                    .font(.callout)
                    HStack {
                        Button { copy(c) } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { editing = c } label: { Label("Edit details…", systemImage: "pencil") }
                        Menu {
                            ForEach(library.allEssays) { e in
                                Button(e.title) { library.addCitation(c, to: e.url); added = e.title }
                            }
                        } label: { Label("Add to essay", systemImage: "plus.circle") }
                            .fixedSize()
                            .disabled(library.allEssays.isEmpty)
                        Spacer()
                        if let a = added { Text("Added to “\(a)”").font(.caption).foregroundStyle(Theme.green) }
                    }
                }
            } else {
                Text("Works with news sites, journals (or any DOI), Wikipedia, YouTube and most web pages. Only the page you paste is downloaded — nothing else leaves this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 620, height: result == nil ? 230 : 470)
        .sheet(item: $editing) { c in
            CitationEditor(initial: c, notes: []) { result = $0 }
        }
    }

    private func lookup() {
        let input = link.trimmed
        guard !input.isEmpty, !looking else { return }
        looking = true
        added = nil
        Task {
            let r = await CitationFetcher.lookup(input)
            looking = false
            notes = (r.ok ? ["Filled in from the page. Check the details before you submit."] : []) + r.notes
            result = r.citation
        }
    }

    private func copy(_ c: Citation) {
        let e = CitationFormatter.entry(c, style: style)
        let pb = NSPasteboard.general
        pb.clearContents()
        let a = e.attributed(font: NSFont(name: "Times New Roman", size: 12) ?? .systemFont(ofSize: 12), color: .black)
        if let rtf = try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
        pb.setString(e.plain, forType: .string)
    }
}
