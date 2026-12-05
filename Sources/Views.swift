import SwiftUI
import AppKit

// MARK: - Main window

struct ContentView: View {
    @EnvironmentObject var library: Library
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        Group {
            if library.page == .home {
                NavigationSplitView(columnVisibility: $columns) {
                    Sidebar().navigationSplitViewColumnWidth(min: 200, ideal: 236)
                } detail: {
                    HomeView()
                }
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    Sidebar().navigationSplitViewColumnWidth(min: 200, ideal: 236)
                } content: {
                    EssayListView().navigationSplitViewColumnWidth(min: 260, ideal: 300)
                } detail: {
                    if let doc = library.openDoc {
                        EditorScreen(doc: doc).id(doc.url)
                    } else {
                        ContentUnavailableView {
                            Label("No essay open", systemImage: "doc.text")
                        } description: {
                            Text("Pick an essay from the list, or create a new one.\nEverything you write stays on this Mac.")
                        } actions: {
                            Button("New Essay") { library.showTemplates = true }
                            Button("Import a Document…") { Actions.importDocuments() }
                        }
                    }
                }
            }
        }
        .onChange(of: library.focusMode) { _, focus in
            withAnimation(.easeInOut(duration: 0.25)) { columns = focus ? .detailOnly : .all }
        }
        .onChange(of: library.openDoc == nil) { _, none in if none { library.focusMode = false } }
        .sheet(isPresented: $library.showTemplates) { TemplatePicker().environmentObject(library) }
        .sheet(isPresented: $library.showSearch) { SearchAllSheet().environmentObject(library) }
    }
}

// MARK: - Sidebar

enum SidebarItem: Hashable { case home, recent, folder(URL) }

struct Sidebar: View {
    @EnvironmentObject var library: Library

    private var selection: Binding<SidebarItem?> {
        Binding(get: {
            switch library.page {
            case .home: return .home
            case .recent: return .recent
            case .folder: return library.selectedFolder.map { .folder($0) }
            }
        }, set: { v in
            switch v {
            case .home: library.showHome()
            case .recent: library.page = .recent
            case .folder(let u):
                library.page = .folder
                library.selectedFolder = u
            case nil: break
            }
        })
    }

    var body: some View {
        List(selection: selection) {
            Label("Home", systemImage: "house").tag(SidebarItem.home)
            Label("Recent", systemImage: "clock")
                .badge(library.allEssays.count)
                .tag(SidebarItem.recent)
            Section("Folders") {
                OutlineGroup(library.tree, children: \.children) { node in
                    FolderRow(node: node)
                        .tag(SidebarItem.folder(node.url))
                        .dropDestination(for: URL.self) { urls, _ in library.move(urls, to: node.url) }
                        .contextMenu { folderMenu(node) }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Essay Studio")
        .toolbar {
            ToolbarItem {
                Button { library.newFolder() } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    .help("New folder inside the selected folder")
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Button { library.newFolder() } label: {
                    Label("New folder", systemImage: "plus")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "lock.shield.fill").foregroundStyle(Theme.green)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Stored on this Mac").font(.caption.weight(.semibold))
                        Text("No account, no cloud").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                BackupStatusRow()
                DarkModeRow()
            }
            .font(.callout)
            .padding(12)
        }
    }

    @ViewBuilder private func folderMenu(_ node: FolderNode) -> some View {
        Button("New Essay Here") { library.page = .folder; library.selectedFolder = node.url; library.newEssay() }
        Button("New Subfolder…") { library.newFolder(parent: node.url) }
        if !node.isRoot {
            Button("Rename…") { library.renameFolder(node.url) }
            Menu("Color") {
                ForEach(FolderColor.allCases) { c in
                    Button {
                        library.setColor(c, for: node.url)
                    } label: {
                        Label(c.label, systemImage: library.color(of: node.url) == c ? "checkmark.circle.fill" : "circle.fill")
                    }
                }
            }
        }
        Divider()
        Button("Export Folder (.zip)…") { Actions.exportPack(node.url, label: "Essay Studio folder") }
        Button("Reveal in Finder") { library.reveal(node.url) }
        if !node.isRoot {
            Divider()
            Button("Move to Trash…", role: .destructive) { library.trash(node.url) }
        }
    }
}

struct FolderRow: View {
    @EnvironmentObject var library: Library
    let node: FolderNode
    var body: some View {
        HStack(spacing: 7) {
            if node.isRoot {
                Image(systemName: "books.vertical.fill").foregroundStyle(.secondary)
            } else {
                RoundedRectangle(cornerRadius: 3)
                    .fill(library.color(of: node.url).color)
                    .frame(width: 11, height: 11)
                    .padding(.horizontal, 2)
            }
            Text(node.name).lineLimit(1)
            Spacer(minLength: 4)
            let n = library.essayCount(in: node.url)
            if n > 0 { Text("\(n)").font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        }
    }
}

// MARK: - Essay list (folder or recent)

struct EssayListView: View {
    @EnvironmentObject var library: Library
    @State private var search = ""
    @State private var filter: Filter = .all

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", active = "In progress", due = "Due soon", final = "Final"
        var id: String { rawValue }
    }

    private var isRecent: Bool { library.page == .recent }
    private var source: [EssaySummary] { isRecent ? Array(library.allEssays.prefix(60)) : library.essays }
    private var shown: [EssaySummary] {
        source.filter { e in
            switch filter {
            case .all: return true
            case .active: return e.status != .final
            case .due: return e.dueDate.map { DueText.days(until: $0) <= 7 } ?? false
            case .final: return e.status == .final
            }
        }.filter { e in
            let q = search.trimmed
            return q.isEmpty || e.title.localizedCaseInsensitiveContains(q) || e.snippet.localizedCaseInsensitiveContains(q)
        }
    }
    private var title: String {
        isRecent ? "Recent" : library.selectedFolder.map { library.folderName($0) } ?? "Essays"
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search essays", text: $search).textFieldStyle(.plain)
                    if !search.isEmpty {
                        Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Theme.fill, in: RoundedRectangle(cornerRadius: 7))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Filter.allCases) { f in
                            Button { filter = f } label: {
                                Text(f.rawValue)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .padding(.horizontal, 9).padding(.vertical, 3)
                                    .background(filter == f ? Theme.accent : Theme.fill, in: Capsule())
                                    .foregroundStyle(filter == f ? Color.white : Color.primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Divider()
            List(selection: $library.selectedEssay) {
                ForEach(shown) { e in
                    EssayRow(e: e, showFolder: isRecent)
                        .tag(e.url)
                        .draggable(e.url)
                        .contextMenu { essayMenu(e) }
                }
            }
            .listStyle(.inset)
            .overlay {
                if shown.isEmpty {
                    if source.isEmpty {
                        ContentUnavailableView {
                            Label("No essays here", systemImage: "folder")
                        } description: {
                            Text("Create an essay or drag one onto a folder in the sidebar.")
                        } actions: {
                            Button("New Essay") { library.showTemplates = true }
                        }
                    } else {
                        ContentUnavailableView.search(text: search.isEmpty ? filter.rawValue : search)
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup {
                Button { library.newEssay() } label: { Label("New Essay", systemImage: "square.and.pencil") }
                    .help("New essay in this folder")
                Menu {
                    Button("Document (Word, PDF, RTF, text…)…") { Actions.importDocuments() }
                    Button("Essay Studio Pack (.zip)…") { Actions.importPack() }
                } label: { Label("Import", systemImage: "square.and.arrow.down") }
                    .help("Import into this folder")
            }
        }
    }

    @ViewBuilder private func essayMenu(_ e: EssaySummary) -> some View {
        Button("Rename…") { library.renameEssay(e.url) }
        Button("Duplicate") { library.duplicate(e.url) }
        Menu("Status") {
            ForEach(EssayStatus.allCases) { s in Button(s.label) { library.setStatus(s, for: e.url) } }
        }
        Menu("Move to Folder") {
            ForEach(library.allFolders(), id: \.0) { f in
                Button(f.1) { library.move([e.url], to: f.0) }
            }
        }
        Divider()
        Button("Export Essay Pack (.zip)…") { Actions.exportPack(e.url, label: "Essay Studio essay") }
        Button("Reveal in Finder") { library.reveal(e.url) }
        Divider()
        Button("Move to Trash…", role: .destructive) { library.trash(e.url) }
    }
}

struct EssayRow: View {
    @EnvironmentObject var library: Library
    let e: EssaySummary
    var showFolder = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(e.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
                Spacer(minLength: 4)
                Pill(text: e.status.label, color: e.status.color)
            }
            if !e.snippet.isEmpty {
                Text(e.snippet).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
            }
            if let p = e.progress {
                ProgressBar(value: p, color: p >= 1 ? Theme.green : Theme.accent, height: 4)
            }
            HStack(spacing: 6) {
                if showFolder {
                    RoundedRectangle(cornerRadius: 2).fill(library.color(of: e.folder).color).frame(width: 8, height: 8)
                    Text(library.folderName(e.folder)).lineLimit(1)
                    Text("·")
                }
                Text(e.wordGoal > 0 ? "\(e.words.formatted()) / \(e.wordGoal.formatted())" : "\(e.words.formatted()) words")
                Spacer(minLength: 4)
                if let d = e.dueDate, e.status != .final {
                    Text(DueText.short(d))
                        .foregroundStyle(DueText.isUrgent(d) ? Theme.orange : .secondary)
                        .fontWeight(DueText.isUrgent(d) ? .semibold : .regular)
                } else {
                    Text(e.modified, format: .relative(presentation: .named))
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 5)
    }
}

// MARK: - Editor screen

enum InspectorTab: String, CaseIterable, Identifiable {
    case sources = "Sources", authorship = "Authorship", review = "Review", goals = "Goals", outline = "Outline", notes = "Notes", details = "Details"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .sources: return "quote.opening"
        case .authorship: return "checkmark.seal"
        case .review: return "text.badge.checkmark"
        case .goals: return "target"
        case .outline: return "list.bullet.indent"
        case .notes: return "note.text"
        case .details: return "info.circle"
        }
    }
}

extension CitationStyle {
    var short: String { label.split(separator: " ").first.map(String.init) ?? label }
}

struct EditorScreen: View {
    @ObservedObject var doc: EssayDocument
    @EnvironmentObject var library: Library
    @State private var showInspector = true
    @State private var tab: InspectorTab = .sources
    @State private var typedShare: Double?
    @AppStorage("editorFontSize") private var fontSize: Double = 17

    private var inspectorShown: Binding<Bool> {
        Binding(get: { showInspector && !library.focusMode }, set: { showInspector = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            FormatBar(doc: doc, fontSize: $fontSize)
            Divider()
            TrackingEditor(doc: doc, fontSize: CGFloat(fontSize))
            Divider()
            statusBar
        }
        .navigationTitle(doc.meta.title)
        .navigationSubtitle(subtitle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Citation style", selection: doc.metaBinding(\.style)) {
                    ForEach(CitationStyle.allCases) { Text($0.short).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Citation style for this essay")
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    library.focusMode = false
                    showInspector = true
                    tab = .authorship
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.seal.fill")
                        Text(typedShare.map { "\(Int(($0 * 100).rounded()))% typed by you" } ?? "Authorship")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .foregroundStyle(badgeColor)
                    .background(badgeColor.opacity(0.13), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Share of the essay (not counting citations) that was typed here by hand")

                Button { library.focusMode.toggle() } label: {
                    Label("Focus", systemImage: library.focusMode ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                .help(library.focusMode ? "Leave focus mode (Esc)" : "Focus mode: hide everything but the page")

                Menu {
                    ExportMenuItems(doc: doc)
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .help("Export essay, bibliography, or proof of authorship")

                Button { showInspector.toggle(); if showInspector { library.focusMode = false } } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Show or hide sources, authorship and goals")
            }
        }
        .inspector(isPresented: inspectorShown) {
            InspectorView(doc: doc, tab: $tab)
                .inspectorColumnWidth(min: 330, ideal: 380, max: 560)
        }
        .onExitCommand { if library.focusMode { library.focusMode = false } }
        .onReceive(NotificationCenter.default.publisher(for: .init("RenderInspectorTab"))) { n in
            if let t = InspectorTab.allCases.first(where: { $0.rawValue.lowercased() == (n.object as? String) }) {
                tab = t
                showInspector = true
                library.focusMode = false
            }
        }
        .task(id: doc.wordCount) { typedShare = share() }
    }

    private var subtitle: String {
        var parts = [doc.meta.style.label, doc.meta.status.label]
        if let d = doc.meta.dueDate { parts.append(DueText.short(d)) }
        return parts.joined(separator: " · ")
    }

    private var badgeColor: Color {
        guard let s = typedShare else { return .secondary }
        return s >= 0.9 ? Theme.green : s >= 0.7 ? Theme.orange : .red
    }

    private func share() -> Double? {
        let c = doc.composition()
        let typed = c[.typed] ?? 0
        let other = (c[.pasted] ?? 0) + (c[.imported] ?? 0)
        return typed + other > 0 ? Double(typed) / Double(typed + other) : nil
    }

    private var statusBar: some View {
        let words = doc.wordCount
        let goal = doc.meta.wordGoal
        return HStack(spacing: 16) {
            if goal > 0 {
                HStack(spacing: 7) {
                    ProgressBar(value: Double(words) / Double(goal), color: words >= goal ? Theme.green : Theme.accent, height: 5)
                        .frame(width: 90)
                    Text("\(words.formatted()) / \(goal.formatted()) words").monospacedDigit().fixedSize()
                }
            } else {
                Text("\(words.formatted()) words").monospacedDigit()
            }
            if doc.selectionWords > 0 {
                Text("\(doc.selectionWords.formatted()) selected").monospacedDigit().foregroundStyle(Theme.accent).fixedSize()
            }
            Text("\(max(1, Int((Double(words) / 238).rounded(.up)))) min read").fixedSize()
            SprintControl(doc: doc)
            Label("\(doc.citations.count) source\(doc.citations.count == 1 ? "" : "s")", systemImage: "quote.opening")
            if let d = doc.meta.dueDate {
                Label(DueText.short(d), systemImage: "calendar")
                    .foregroundStyle(DueText.isUrgent(d) ? Theme.orange : .secondary)
            }
            Spacer()
            Toggle("Tint non-typed", isOn: $doc.highlightOrigins)
                .toggleStyle(.checkbox)
                .fixedSize()
                .help("Tints pasted, imported and citation text")
            Label(doc.isSaved ? "Saved" : "Editing…", systemImage: doc.isSaved ? "checkmark.circle" : "pencil.circle")
                .foregroundStyle(doc.isSaved ? Theme.green : .secondary)
                .fixedSize()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }
}

// MARK: - Docs-style formatting bar

struct FormatBar: View {
    @ObservedObject var doc: EssayDocument
    @Binding var fontSize: Double

    private var st: FormatState { doc.formatState }
    private var c: EditorCoordinator? { doc.coordinator }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                tool("arrow.uturn.backward", "Undo (⌘Z)") { doc.textView?.undoManager?.undo() }
                tool("arrow.uturn.forward", "Redo (⇧⌘Z)") { doc.textView?.undoManager?.redo() }
                sep
                Menu {
                    ForEach([BlockStyle.body, .title, .h1, .h2, .quote]) { b in
                        Button { c?.setBlock(b) } label: {
                            if st.block == b { Label(b.label, systemImage: "checkmark") } else { Text(b.label) }
                        }
                    }
                } label: {
                    Text(st.block.isList ? "List" : st.block.label)
                        .font(.system(size: 12))
                        .frame(width: 92, alignment: .leading)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Paragraph style")
                sep
                tool("minus", "Smaller text") { fontSize = max(11, fontSize - 1) }
                Text("\(Int(fontSize))")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .frame(width: 26, height: 20)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.border))
                tool("plus", "Larger text") { fontSize = min(32, fontSize + 1) }
                sep
                tool("bold", "Bold (⌘B)", on: st.bold) { c?.toggle(.bold) }
                tool("italic", "Italic (⌘I)", on: st.italic) { c?.toggle(.italic) }
                tool("underline", "Underline (⌘U)", on: st.underline) { c?.toggle(.underline) }
                tool("strikethrough", "Strikethrough (⇧⌘X)", on: st.strike) { c?.toggle(.strike) }
                tool("highlighter", "Highlight", on: st.highlight) { c?.toggle(.highlight) }
                sep
                ForEach(TextAlign.allCases) { a in
                    tool(a.icon, a.label, on: st.align == a) { c?.setAlign(a) }
                }
                sep
                tool("list.bullet", "Bulleted list (⇧⌘8)", on: st.block == .bullet) { c?.setBlock(.bullet) }
                tool("list.number", "Numbered list (⇧⌘7)", on: st.block == .number) { c?.setBlock(.number) }
                tool("text.quote", "Block quote", on: st.block == .quote) { c?.setBlock(.quote) }
                sep
                tool("eraser", "Clear formatting (⌘\\)") { c?.clearFormatting() }
                ReadAloudButton(doc: doc)
                tool("magnifyingglass", "Find and replace (⌘F)") {
                    let item = NSMenuItem()
                    item.tag = NSTextFinder.Action.showReplaceInterface.rawValue
                    doc.textView?.performTextFinderAction(item)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
        }
        .background(.bar)
    }

    private var sep: some View {
        Rectangle().fill(Theme.border).frame(width: 1, height: 18).padding(.horizontal, 5)
    }

    private func tool(_ icon: String, _ help: String, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: on ? .semibold : .regular))
                .frame(width: 26, height: 22)
                .foregroundStyle(on ? Theme.accent : Color.primary)
                .background(on ? Theme.accent.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct ExportMenuItems: View {
    let doc: EssayDocument
    var body: some View {
        Section("Essay with \(doc.meta.style.bibliographyHeading)") {
            ForEach(EssayFormat.allCases) { f in Button(f.label) { Actions.exportEssay(doc, f) } }
        }
        Section("Bibliography only") {
            ForEach(BibFormat.allCases) { f in Button(f.label) { Actions.exportBibliography(doc, f) } }
        }
        Section("Proof of authorship") {
            Button("Authorship report (.html)") { Actions.exportReport(doc, pdf: false) }
            Button("Authorship report (.pdf)") { Actions.exportReport(doc, pdf: true) }
            Button("Raw tamper-evident log (.jsonl)") { Actions.exportLog(doc) }
        }
        Section("Backup") {
            Button("Essay pack — everything (.zip)") { Actions.exportPack(doc.url, label: "Essay Studio essay") }
        }
    }
}

// MARK: - Inspector

struct InspectorView: View {
    @ObservedObject var doc: EssayDocument
    @Binding var tab: InspectorTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(InspectorTab.allCases) { t in
                    Image(systemName: t.icon).help(t.rawValue).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 10)
            .padding(.top, 10)
            Text(tab.rawValue.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.vertical, 5)
            Divider()
            switch tab {
            case .sources: CitationsPanel(doc: doc)
            case .authorship: AuthorshipPanel(doc: doc)
            case .review: ReviewPanel(doc: doc)
            case .notes: NotesPanel(doc: doc)
            case .goals: GoalsPanel(doc: doc)
            case .outline: OutlinePanel(doc: doc)
            case .details: DetailsPanel(doc: doc)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Replay

struct ReplayView: View {
    let title: String
    let events: [ProvEvent]
    let snapshots: [String]
    let step = 200
    @State private var position: Double
    @State private var playing = false
    @State private var speed = 5.0
    @Environment(\.dismiss) private var dismiss
    private let timer = Timer.publish(every: 0.03, on: .main, in: .common).autoconnect()

    init(doc: EssayDocument) {
        title = doc.meta.title
        events = doc.log.events.filter(\.isEdit)
        var snaps: [String] = [""]
        let s = NSMutableString()
        for (i, e) in events.enumerated() {
            if e.loc + e.del <= s.length { s.replaceCharacters(in: NSRange(location: e.loc, length: e.del), with: e.ins) }
            if (i + 1) % 200 == 0 { snaps.append(s as String) }
        }
        snapshots = snaps
        _position = State(initialValue: Double(events.count))
    }

    private func text(at n: Int) -> String {
        let k = min(n / step, snapshots.count - 1)
        let s = NSMutableString(string: snapshots[k])
        for e in events[(k * step)..<n] where e.loc + e.del <= s.length {
            s.replaceCharacters(in: NSRange(location: e.loc, length: e.del), with: e.ins)
        }
        return s as String
    }

    var body: some View {
        let n = Int(position)
        let current = n > 0 ? events[n - 1] : nil
        VStack(spacing: 0) {
            HStack {
                Text("Replay: \(title)").font(.headline)
                Spacer()
                if let c = current {
                    Text(c.date.formatted(date: .abbreviated, time: .standard)).monospacedDigit()
                    Text(label(c.kind))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(color(c.kind).opacity(0.2), in: Capsule())
                }
            }
            .padding()
            Divider()
            ScrollView {
                Text(text(at: n))
                    .font(.system(size: 15, design: .serif))
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                    .textSelection(.enabled)
            }
            .background(Color(nsColor: .textBackgroundColor))
            Divider()
            HStack(spacing: 12) {
                Button {
                    if position >= Double(events.count) { position = 0 }
                    playing.toggle()
                } label: { Image(systemName: playing ? "pause.fill" : "play.fill") }
                    .keyboardShortcut(.space, modifiers: [])
                Slider(value: $position, in: 0...Double(max(events.count, 1)), step: 1)
                Text("\(n) / \(events.count)").monospacedDigit().frame(width: 110, alignment: .trailing)
                Picker("Speed", selection: $speed) {
                    Text("1×").tag(1.0); Text("5×").tag(5.0); Text("25×").tag(25.0); Text("100×").tag(100.0)
                }
                .pickerStyle(.segmented)
                .frame(width: 200)
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 820, height: 620)
        .onReceive(timer) { _ in
            guard playing else { return }
            position = min(Double(events.count), position + speed)
            if position >= Double(events.count) { playing = false }
        }
    }

    private func label(_ k: ProvEvent.Kind) -> String {
        switch k {
        case .type: return "typing"
        case .delete: return "deleting"
        case .replace: return "replacing"
        case .paste: return "paste"
        case .move: return "moved own text"
        case .citation: return "citation"
        case .imported: return "import"
        case .undo: return "undo / redo"
        case .open: return "opened"
        }
    }

    private func color(_ k: ProvEvent.Kind) -> Color {
        switch k {
        case .paste: return .orange
        case .imported: return .purple
        case .citation: return .blue
        case .delete: return .red
        default: return .green
        }
    }
}

// MARK: - Details

struct DetailsPanel: View {
    @ObservedObject var doc: EssayDocument

    var body: some View {
        Form {
            Section("Essay") {
                LabeledContent("Title") {
                    HStack {
                        Text(doc.meta.title).lineLimit(2)
                        Spacer()
                        Button("Rename…") { Library.shared.renameEssay(doc.url) }
                    }
                }
                Picker("Citation style", selection: doc.metaBinding(\.style)) {
                    ForEach(CitationStyle.allCases) { Text($0.label).tag($0) }
                }
            }
            Section {
                TextField("Your name", text: doc.metaBinding(\.authorName))
                TextField("Instructor", text: doc.metaBinding(\.instructor))
                TextField("Course", text: doc.metaBinding(\.course))
                TextField("Date", text: doc.metaBinding(\.dateLine))
            } header: {
                Text("Heading")
            } footer: {
                Text("Used for the MLA heading (or the title page in APA, Chicago, Harvard and IEEE) when you export.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Storage") {
                LabeledContent("Folder", value: doc.url.deletingLastPathComponent().lastPathComponent)
                LabeledContent("Created", value: doc.meta.created.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Modified", value: doc.meta.modified.formatted(date: .abbreviated, time: .shortened))
                Button("Reveal Essay Folder in Finder") { Library.shared.reveal(doc.url) }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var library: Library
    @AppStorage("defaultAuthor") private var author = ""
    @AppStorage("defaultInstructor") private var instructor = ""
    @AppStorage("defaultCourse") private var course = ""
    @AppStorage("defaultStyle") private var style = CitationStyle.mla.rawValue

    var body: some View {
        Form {
            AppearanceSettingsSection()
            WritingSettingsSection()
            Section("Defaults for new essays") {
                TextField("Your name", text: $author)
                TextField("Instructor", text: $instructor)
                TextField("Course", text: $course)
                Picker("Citation style", selection: $style) {
                    ForEach(CitationStyle.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            Section("Library") {
                LabeledContent("Location") {
                    Text(library.root.path).font(.caption).textSelection(.enabled).lineLimit(3)
                }
                HStack {
                    Button("Change Location…") {
                        let p = NSOpenPanel()
                        p.canChooseDirectories = true
                        p.canChooseFiles = false
                        p.canCreateDirectories = true
                        p.message = "Choose a folder for your Essay Studio library."
                        if p.runModal() == .OK, let u = p.url { library.setRoot(u) }
                    }
                    Button("Reveal in Finder") { library.reveal(library.root) }
                    Button("Export as .zip…") { Actions.backupLibrary() }
                }
                Text("Each folder you create is a real folder on disk, and each essay is its own folder containing essay.md, citations.json, meta.json and authorship-log.jsonl. Essay Studio only goes online when you paste a link or DOI to cite, and then it downloads just that page.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            BackupSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 600, height: 760)
    }
}

/// Sidebar footer line: "Backed up 3 min ago" — click to back up now.
struct BackupStatusRow: View {
    @ObservedObject var backup = BackupManager.shared
    @State private var tick = Date()
    private let clock = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        Button { Actions.backupNow() } label: {
            HStack(spacing: 6) {
                Image(systemName: backup.lastError != nil ? "exclamationmark.triangle.fill"
                      : backup.intervalMinutes == 0 ? "clock.badge.xmark" : "clock.arrow.circlepath")
                    .foregroundStyle(backup.lastError != nil ? Theme.orange : Theme.accent)
                VStack(alignment: .leading, spacing: 0) {
                    Text(backup.isRunning ? "Backing up…" : BackupText.ago(backup.lastBackup))
                        .font(.caption.weight(.semibold))
                    Text(backup.lastError != nil ? "Backup failed — click to retry"
                         : backup.intervalMinutes == 0 ? "Auto backup off" : "Auto backup " + BackupText.interval(backup.intervalMinutes).lowercased())
                        .font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Back up now (⌃⌘B). Change how often in Settings.")
        .id(tick)
        .onReceive(clock) { tick = $0 }
    }
}

struct ReadAloudButton: View {
    @ObservedObject var doc: EssayDocument
    @ObservedObject var reader = ReadAloud.shared
    var body: some View {
        Button { reader.toggle(doc) } label: {
            Image(systemName: reader.speaking ? "stop.circle.fill" : "speaker.wave.2")
                .font(.system(size: 13))
                .frame(width: 28, height: 24)
                .foregroundStyle(reader.speaking ? Theme.accent : Color.primary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(reader.speaking ? "Stop reading" : "Read aloud — the selection, or from the cursor (⌃⌘S)")
    }
}

/// Sidebar footer switch: Dark mode on / off.
struct DarkModeRow: View {
    @AppStorage(AppAppearance.key) private var raw = AppAppearance.system.rawValue
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: scheme == .dark ? "moon.fill" : "sun.max.fill")
                .foregroundStyle(scheme == .dark ? Theme.accent : Theme.orange)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text("Dark mode").font(.caption.weight(.semibold))
                Text(raw == AppAppearance.system.rawValue ? "Matching your Mac" : "⌃⌘D to switch")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle("Dark mode", isOn: Binding(get: { scheme == .dark },
                                              set: { AppAppearance.set($0 ? .dark : .light) }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .help("Switch between light and dark. Choose “Match System” in Settings to follow your Mac.")
    }
}
