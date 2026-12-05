import SwiftUI
import AppKit

struct CitationsPanel: View {
    @ObservedObject var doc: EssayDocument
    @State private var editing: Citation?
    @State private var selection: UUID?
    @State private var page = ""
    @State private var showPaste = false
    @State private var link = ""
    @State private var looking = false
    @State private var editorNotes: [String] = []
    @State private var lookupError: String?

    private var style: CitationStyle { doc.meta.style }
    private var ordered: [Citation] { CitationFormatter.ordered(doc.citations, style: style) }
    private var selected: Citation? { doc.citations.first { $0.id == selection } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(style.bibliographyHeading).font(.headline)
                Text("(\(style.label))").foregroundStyle(.secondary).font(.caption)
                Spacer()
                Menu {
                    Button("Paste BibTeX / RIS…") { showPaste = true }
                    Button("Import .bib / .ris / .json…") { Actions.importCitations(doc) }
                    Divider()
                    ForEach(BibFormat.allCases) { f in
                        Button("Export \(f.label)") { Actions.exportBibliography(doc, f) }
                    }
                    Divider()
                    Button("Copy Whole \(style.bibliographyHeading)") { copyAll() }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                Button { editorNotes = []; editing = Citation(authors: [Person()]) } label: { Image(systemName: "plus") }
                    .help("Add a source by hand")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "link").foregroundStyle(.secondary)
                    TextField("Paste a link or DOI to cite it…", text: $link)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { generate() }
                        .disabled(looking)
                    if looking {
                        ProgressView().controlSize(.small).frame(width: 44)
                    } else {
                        Button("Cite") { generate() }
                            .buttonStyle(.borderedProminent)
                            .disabled(link.trimmed.isEmpty)
                    }
                }
                if let e = lookupError {
                    Text(e).font(.caption).foregroundStyle(.orange)
                } else {
                    Text("Reads the title, author, date and site from the page (or the DOI record) and formats it in \(style.label). Only that page is downloaded.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            if doc.citations.isEmpty {
                ContentUnavailableView {
                    Label("No sources yet", systemImage: "quote.opening")
                } description: {
                    Text("Paste a link above, or add a book, article or web page by hand. It is formatted in \(style.label) automatically.")
                } actions: {
                    Button("Add Source by Hand") { editorNotes = []; editing = Citation(authors: [Person()]) }
                    Button("Paste BibTeX / RIS…") { showPaste = true }
                }
                .frame(maxHeight: .infinity)
            } else {
                List(selection: $selection) {
                    ForEach(ordered) { c in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 5) {
                                Pill(text: c.type.shortLabel, color: c.type.tint)
                                if !c.year.isEmpty { Text(c.year).font(.caption).foregroundStyle(.secondary) }
                                Spacer()
                                let n = citedCount(c)
                                Text(n == 0 ? "not cited yet" : "cited \(n)×")
                                    .font(.caption)
                                    .foregroundStyle(n == 0 ? Theme.orange : .secondary)
                            }
                            Text(entry(c).swiftUI)
                                .font(.system(size: 12.5, design: .serif))
                                .fixedSize(horizontal: false, vertical: true)
                            if selection == c.id {
                                HStack(spacing: 6) {
                                    TextField("Page", text: $page)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 64)
                                        .help("Page number(s) for the in-text citation (optional)")
                                    Button { insert(c) } label: {
                                        Text("Insert \(CitationFormatter.inText(c, style: style, page: page, number: doc.ieeeNumber(c)))").lineLimit(1)
                                    }
                                    .buttonStyle(.borderedProminent).tint(Theme.accent)
                                    .controlSize(.small)
                                    .keyboardShortcut("k", modifiers: [.command, .shift])
                                    Spacer(minLength: 0)
                                    Button { editorNotes = []; editing = c } label: { Image(systemName: "pencil") }
                                        .buttonStyle(.borderless).help("Edit source")
                                }
                            }
                        }
                        .padding(.vertical, 5)
                        .tag(c.id)
                    }
                }
                .contextMenu(forSelectionType: UUID.self) { ids in
                    if let id = ids.first, let c = doc.citations.first(where: { $0.id == id }) {
                        Button("Edit…") { editorNotes = []; editing = c }
                        Button("Insert In-Text Citation") { insert(c) }
                        Button("Copy Entry") { copy(entry(c).plain) }
                        Divider()
                        Button("Delete", role: .destructive) { doc.deleteCitation(id) }
                    }
                } primaryAction: { ids in
                    if let id = ids.first, let c = doc.citations.first(where: { $0.id == id }) { editorNotes = []; editing = c }
                }

                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(selected == nil ? "Select a source to insert an in-text citation at the cursor. Double-click to edit." : "Inserted citations are tagged separately and never count against your authorship score.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button { copyAll() } label: { Label("Copy \(style.bibliographyHeading)", systemImage: "doc.on.doc") }
                        Spacer()
                        Menu {
                            ForEach(BibFormat.allCases) { f in Button(f.label) { Actions.exportBibliography(doc, f) } }
                        } label: { Text("Export") }
                            .fixedSize()
                    }
                    .controlSize(.small)
                }
                .padding(12)
            }
        }
        .sheet(item: $editing) { c in
            CitationEditor(initial: c, notes: editorNotes) { doc.upsertCitation($0); selection = $0.id }
        }
        .sheet(isPresented: $showPaste) {
            PasteCitationSheet { doc.addCitations($0) }
        }
    }

    private func generate() {
        let input = link.trimmed
        guard !input.isEmpty, !looking else { return }
        looking = true
        lookupError = nil
        Task {
            let r = await CitationFetcher.lookup(input)
            looking = false
            if !r.ok && r.citation.url.isEmpty && r.citation.doi.isEmpty {
                lookupError = r.notes.first
                return
            }
            link = ""
            var c = r.citation
            if c.authors.isEmpty { c.authors = [Person()] }
            editorNotes = (r.ok ? ["Filled in from \(input.count > 60 ? String(input.prefix(60)) + "…" : input). Check the details, then click Save Source."] : []) + r.notes
            editing = c
        }
    }

    /// How many times this source is cited in the essay (counts inserted citation text).
    private func citedCount(_ c: Citation) -> Int {
        let ts = doc.storage
        var cited = ""
        ts.enumerateAttribute(.essayOrigin, in: NSRange(location: 0, length: ts.length)) { v, r, _ in
            if (v as? String) == TextOrigin.citation.rawValue { cited += (ts.string as NSString).substring(with: r) + "\n" }
        }
        guard !cited.isEmpty else { return 0 }
        let key: String
        if style == .ieee { key = "[\(doc.ieeeNumber(c))]" }
        else if let a = c.authors.first(where: { !$0.last.trimmed.isEmpty }) { key = a.last.trimmed }
        else { key = String(c.title.trimmed.prefix(18)) }
        guard !key.isEmpty else { return 0 }
        return cited.components(separatedBy: key).count - 1
    }

    private func entry(_ c: Citation) -> Rich {
        style == .ieee ? [Seg(text: "[\(doc.ieeeNumber(c))] ")] + CitationFormatter.ieee(c) : CitationFormatter.entry(c, style: style)
    }

    private func insert(_ c: Citation) {
        doc.insertAtCursor(CitationFormatter.inText(c, style: style, page: page, number: doc.ieeeNumber(c)), source: .citation)
        page = ""
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }

    private func copyAll() {
        let entries = CitationFormatter.bibliography(doc.citations, style: style)
        let pb = NSPasteboard.general
        pb.clearContents()
        let font = NSFont(name: "Times New Roman", size: 12) ?? .systemFont(ofSize: 12)
        let a = NSMutableAttributedString()
        for e in entries { a.append(e.attributed(font: font, color: .black)); a.append(NSAttributedString(string: "\n")) }
        if let rtf = try? a.data(from: NSRange(location: 0, length: a.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            pb.setData(rtf, forType: .rtf)
        }
        pb.setString(entries.map(\.plain).joined(separator: "\n"), forType: .string)
    }
}

// MARK: - Source editor

struct CitationEditor: View {
    @State private var c: Citation
    let notes: [String]
    let onSave: (Citation) -> Void
    @Environment(\.dismiss) private var dismiss

    init(initial: Citation, notes: [String] = [], onSave: @escaping (Citation) -> Void) {
        _c = State(initialValue: initial)
        self.notes = notes
        self.onSave = onSave
    }

    private var hasAccess: Binding<Bool> {
        Binding(get: { c.accessDate != nil }, set: { c.accessDate = $0 ? (c.accessDate ?? Date()) : nil })
    }
    private var accessDate: Binding<Date> {
        Binding(get: { c.accessDate ?? Date() }, set: { c.accessDate = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(notes, id: \.self) { n in
                        Label(n, systemImage: n.hasPrefix("Filled in") ? "wand.and.stars" : "exclamationmark.circle")
                            .font(.caption)
                            .foregroundStyle(n.hasPrefix("Filled in") ? Color.primary : Color.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.accentColor.opacity(0.08))
                Divider()
            }
            Form {
                Section {
                    Picker("Source type", selection: $c.type) {
                        ForEach(SourceType.allCases) { t in Label(t.label, systemImage: t.icon).tag(t) }
                    }
                }
                Section {
                    ForEach($c.authors) { $p in
                        HStack {
                            TextField("First name", text: $p.first)
                            TextField("Last name or organization", text: $p.last)
                            Button { c.authors.removeAll { $0.id == p.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button { c.authors.append(Person()) } label: { Label("Add author", systemImage: "plus") }
                        .buttonStyle(.borderless)
                } header: {
                    Text("Authors")
                } footer: {
                    Text("For a group author (e.g. World Health Organization) leave the first name empty.").font(.caption).foregroundStyle(.secondary)
                }
                Section("Work") {
                    TextField(c.type == .bookChapter ? "Chapter title" : c.type == .website ? "Page title" : "Title", text: $c.title)
                    if let label = c.type.containerLabel { TextField(label, text: $c.containerTitle) }
                    if c.type == .bookChapter { TextField("Editor(s), e.g. Jane Doe and Sam Lee", text: $c.editors) }
                    if [.book, .bookChapter, .other].contains(c.type) { TextField("Edition (e.g. 2)", text: $c.edition) }
                    if [.journal, .magazine, .newspaper].contains(c.type) {
                        HStack {
                            TextField("Volume", text: $c.volume)
                            TextField("Issue", text: $c.issue)
                        }
                    }
                    if [.journal, .magazine, .newspaper, .bookChapter].contains(c.type) {
                        TextField("Pages (e.g. 45-67)", text: $c.pages)
                    }
                }
                Section("Publication") {
                    if [.book, .bookChapter, .website, .other, .video].contains(c.type) {
                        TextField("Publisher", text: $c.publisher)
                    }
                    if [.book, .bookChapter, .other].contains(c.type) {
                        TextField("City (Chicago / Harvard / IEEE)", text: $c.place)
                    }
                    HStack {
                        TextField("Year", text: $c.year)
                        TextField("Month", text: $c.month)
                        TextField("Day", text: $c.day)
                    }
                }
                Section("Online") {
                    TextField("DOI", text: $c.doi)
                    TextField("URL", text: $c.url)
                    Toggle("Include date accessed", isOn: hasAccess)
                    if c.accessDate != nil {
                        DatePicker("Date accessed", selection: accessDate, displayedComponents: .date)
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Preview").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(CitationStyle.allCases) { s in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.label).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                            Text(CitationFormatter.entry(cleaned, style: s).swiftUI)
                                .font(.callout)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 190)
            .background(Color(nsColor: .textBackgroundColor))

            Divider()
            HStack {
                Text("Tip: APA uses sentence case for article and book titles.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Source") { onSave(cleaned); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(c.title.trimmed.isEmpty)
            }
            .padding(12)
        }
        .frame(width: 600, height: 760)
    }

    private var cleaned: Citation {
        var x = c
        x.authors = x.authors.filter { !$0.isEmpty }
        return x
    }
}

// MARK: - Paste BibTeX / RIS

struct PasteCitationSheet: View {
    let onAdd: ([Citation]) -> Void
    @State private var text = ""
    @Environment(\.dismiss) private var dismiss

    private var parsed: [Citation] { CitationIO.parseAny(text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste BibTeX or RIS").font(.headline)
            Text("Copy a citation from Google Scholar, Zotero, Mendeley, EndNote or a library catalogue (BibTeX or RIS format) and paste it below. Nothing is sent online.")
                .font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(.body, design: .monospaced))
                .frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
            Text(text.trimmed.isEmpty ? " " : "\(parsed.count) source\(parsed.count == 1 ? "" : "s") recognised")
                .font(.caption)
                .foregroundStyle(parsed.isEmpty ? .orange : .green)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add Sources") { onAdd(parsed); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(parsed.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 560, height: 420)
    }
}
