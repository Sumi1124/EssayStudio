import Foundation
import AppKit
import SwiftUI

// MARK: - File system helpers

enum FS {
    static let fm = FileManager.default

    static func isEssay(_ url: URL) -> Bool {
        fm.fileExists(atPath: url.appendingPathComponent("meta.json").path)
    }
    static func isDir(_ url: URL) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &d) && d.boolValue
    }
    static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
        var t = s.components(separatedBy: bad).joined(separator: "-").trimmed
        while t.hasPrefix(".") { t.removeFirst() }
        if t.isEmpty { t = "Untitled" }
        return String(t.prefix(80))
    }
    static func uniqueURL(in dir: URL, name: String) -> URL {
        var candidate = dir.appendingPathComponent(name, isDirectory: true)
        var i = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(name) \(i)", isDirectory: true)
            i += 1
        }
        return candidate
    }
    static func subdirs(_ url: URL) -> [URL] {
        let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items.filter { isDir($0) }.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }
    static func contains(_ parent: URL, _ child: URL) -> Bool {
        let p = parent.standardizedFileURL.path, c = child.standardizedFileURL.path
        return c == p || c.hasPrefix(p.hasSuffix("/") ? p : p + "/")
    }
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

func countWords(_ s: String) -> Int {
    s.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
}

// MARK: - Library (folders + essays on disk)

struct FolderNode: Identifiable, Hashable {
    let url: URL
    let name: String
    let isRoot: Bool
    var children: [FolderNode]?
    var id: URL { url }
}

struct EssaySummary: Identifiable, Hashable {
    let url: URL
    var title: String
    var modified: Date
    var words: Int
    var style: CitationStyle
    var wordGoal = 0
    var dueDate: Date? = nil
    var status: EssayStatus = .draft
    var snippet = ""
    var typedShare: Double? = nil
    var daily: [String: Int] = [:]
    var id: URL { url }
    var folder: URL { url.deletingLastPathComponent() }
    var progress: Double? { wordGoal > 0 ? Double(words) / Double(wordGoal) : nil }

    init(url: URL, meta m: EssayMeta, snippet: String = "") {
        self.url = url
        title = m.title; modified = m.modified; words = m.words; style = m.style
        wordGoal = m.wordGoal; dueDate = m.dueDate; status = m.status; daily = m.daily
        self.snippet = snippet
        typedShare = EssaySummary.share(m.origins)
    }

    /// Share of non-citation text that was typed (approximate: counts characters incl. spaces).
    static func share(_ runs: [OriginRun]) -> Double? {
        var typed = 0, other = 0
        for r in runs where r.o != .citation { if r.o == .typed { typed += r.n } else { other += r.n } }
        return typed + other > 0 ? Double(typed) / Double(typed + other) : nil
    }

    static func snippet(_ url: URL) -> String {
        guard let h = FileHandle(forReadingAtPath: EssayDocument.paths(url).text.path) else { return "" }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 600)) ?? Data()
        let s = String(decoding: data, as: UTF8.self)
        return s.split(whereSeparator: \.isNewline).map { String($0).trimmed }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}

enum LibraryPage: Hashable { case home, recent, folder }

final class Library: ObservableObject {
    static let shared = Library()

    @Published private(set) var root: URL
    @Published var tree: [FolderNode] = []
    @Published var selectedFolder: URL? {
        didSet { if oldValue != selectedFolder { refreshEssays() } }
    }
    @Published var essays: [EssaySummary] = []
    @Published var selectedEssay: URL? {
        didSet { if oldValue != selectedEssay { openSelected() } }
    }
    @Published var openDoc: EssayDocument?
    @Published var page: LibraryPage = .home
    @Published var allEssays: [EssaySummary] = []
    @Published var folderColors: [URL: FolderColor] = [:]
    @Published var focusMode = false
    @Published var showTemplates = false
    @Published var showSearch = false

    static var defaultRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Essay Studio", isDirectory: true)
    }

    init() {
        if let p = UserDefaults.standard.string(forKey: "libraryPath"), !p.isEmpty {
            root = URL(fileURLWithPath: p, isDirectory: true)
        } else {
            root = Self.defaultRoot
        }
        bootstrap()
    }

    private func bootstrap() {
        let firstRun = !FS.fm.fileExists(atPath: root.path)
        try? FS.fm.createDirectory(at: root, withIntermediateDirectories: true)
        if firstRun {
            for n in ["My Essays", "Drafts"] {
                try? FS.fm.createDirectory(at: root.appendingPathComponent(n), withIntermediateDirectories: true)
            }
        }
        reloadTree()
        selectedFolder = tree.first?.children?.first?.url ?? root
        page = .home
        refreshEssays()
    }

    func setRoot(_ url: URL) {
        closeDoc()
        UserDefaults.standard.set(url.path, forKey: "libraryPath")
        root = url
        bootstrap()
    }

    var currentFolder: URL { selectedFolder ?? root }

    func reloadTree() {
        func build(_ url: URL, isRoot: Bool) -> FolderNode {
            let kids = FS.subdirs(url).filter { !FS.isEssay($0) }.map { build($0, isRoot: false) }
            return FolderNode(url: url, name: isRoot ? "Library" : url.lastPathComponent, isRoot: isRoot,
                              children: kids.isEmpty ? nil : kids)
        }
        tree = [build(root, isRoot: true)]
        var colors: [URL: FolderColor] = [:]
        func collect(_ n: FolderNode) {
            colors[n.url] = Self.readColor(n.url)
            n.children?.forEach(collect)
        }
        tree.forEach(collect)
        folderColors = colors
        refreshAll()
    }

    // MARK: Folder colours (stored in a hidden .folder.json inside the folder)

    private static func readColor(_ url: URL) -> FolderColor {
        if let d = try? Data(contentsOf: url.appendingPathComponent(".folder.json")),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: String],
           let c = FolderColor(rawValue: j["color"] ?? "") { return c }
        let palette: [FolderColor] = [.indigo, .orange, .green, .violet, .teal, .pink]
        let h = url.lastPathComponent.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return palette[h % palette.count]
    }

    func color(of url: URL) -> FolderColor { folderColors[url] ?? Self.readColor(url) }

    func setColor(_ c: FolderColor, for url: URL) {
        let d = try? JSONSerialization.data(withJSONObject: ["color": c.rawValue])
        try? d?.write(to: url.appendingPathComponent(".folder.json"), options: .atomic)
        folderColors[url] = c
    }

    /// Number of essays inside a folder, including subfolders.
    func essayCount(in url: URL) -> Int {
        allEssays.filter { FS.contains(url, $0.url) }.count
    }

    // MARK: Library-wide index (home dashboard, recent, counts)

    func refreshAll() {
        var out: [EssaySummary] = []
        func walk(_ dir: URL, depth: Int) {
            guard depth < 12 else { return }
            for u in FS.subdirs(dir) {
                if FS.isEssay(u) {
                    if let m = EssayDocument.readMeta(u) { out.append(EssaySummary(url: u, meta: m, snippet: EssaySummary.snippet(u))) }
                } else { walk(u, depth: depth + 1) }
            }
        }
        walk(root, depth: 0)
        allEssays = out.sorted { $0.modified > $1.modified }
    }

    func folderName(_ url: URL) -> String { url == root ? "Library" : url.lastPathComponent }

    /// Net words written per day across the library for the last `n` days (oldest first).
    func wordsPerDay(_ n: Int = 7) -> [Int] {
        let cal = Calendar.current
        return (0..<n).reversed().map { back in
            let key = EssayMeta.dayKey(cal.date(byAdding: .day, value: -back, to: Date())!)
            return max(0, allEssays.reduce(0) { $0 + ($1.daily[key] ?? 0) })
        }
    }

    /// Consecutive days (ending today, or yesterday if nothing yet today) with writing.
    var streak: Int {
        let cal = Calendar.current
        func wrote(_ back: Int) -> Bool {
            let key = EssayMeta.dayKey(cal.date(byAdding: .day, value: -back, to: Date())!)
            return allEssays.contains { ($0.daily[key] ?? 0) > 0 }
        }
        var start = wrote(0) ? 0 : 1
        var n = 0
        while start < 400, wrote(start) { n += 1; start += 1 }
        return n
    }

    func open(_ e: EssaySummary) {
        page = .folder
        selectedFolder = e.folder
        selectedEssay = e.url
    }

    func showHome() {
        openDoc?.save()
        page = .home
    }

    func allFolders() -> [(URL, String)] {
        var out: [(URL, String)] = []
        func walk(_ n: FolderNode, depth: Int) {
            out.append((n.url, String(repeating: "   ", count: depth) + n.name))
            n.children?.forEach { walk($0, depth: depth + 1) }
        }
        tree.forEach { walk($0, depth: 0) }
        return out
    }

    func refreshEssays() {
        guard let f = selectedFolder else { essays = []; return }
        essays = FS.subdirs(f).filter(FS.isEssay).compactMap { url in
            guard let m = EssayDocument.readMeta(url) else { return nil }
            return EssaySummary(url: url, meta: m, snippet: EssaySummary.snippet(url))
        }.sorted { $0.modified > $1.modified }
        refreshAll()
    }

    func essayDidSave(_ doc: EssayDocument) {
        let fresh = EssaySummary(url: doc.url, meta: doc.meta, snippet: EssaySummary.snippet(doc.url))
        if let i = essays.firstIndex(where: { $0.url == doc.url }) { essays[i] = fresh }
        if let i = allEssays.firstIndex(where: { $0.url == doc.url }) { allEssays[i] = fresh } else { allEssays.insert(fresh, at: 0) }
    }

    private func openSelected() {
        openDoc?.save()
        guard let u = selectedEssay else { openDoc = nil; return }
        do {
            let d = try EssayDocument(url: u)
            d.onSaved = { [weak self] doc in self?.essayDidSave(doc) }
            openDoc = d
        } catch {
            openDoc = nil
            Prompt.error("Couldn't open the essay", error)
        }
    }

    func closeDoc() {
        openDoc?.save()
        selectedEssay = nil
        openDoc = nil
    }

    private func closeIfInside(_ url: URL) {
        if let d = openDoc, FS.contains(url, d.url) { closeDoc() }
    }

    // MARK: Actions

    func newEssay() {
        guard let name = Prompt.text("New Essay", "Title for the new essay:", "Untitled Essay") else { return }
        do {
            let u = try EssayDocument.create(in: currentFolder, title: name)
            page = .folder
            refreshEssays()
            selectedEssay = u
        } catch { Prompt.error("Couldn't create the essay", error) }
    }

    func newFolder(parent: URL? = nil) {
        guard let name = Prompt.text("New Folder", "Name for the new folder:", "New Folder") else { return }
        let u = FS.uniqueURL(in: parent ?? currentFolder, name: FS.safeName(name))
        do {
            try FS.fm.createDirectory(at: u, withIntermediateDirectories: true)
            reloadTree()
            page = .folder
            selectedFolder = u
        } catch { Prompt.error("Couldn't create the folder", error) }
    }

    func renameFolder(_ url: URL) {
        guard url != root else { return }
        guard let name = Prompt.text("Rename Folder", "New name:", url.lastPathComponent) else { return }
        let dest = FS.uniqueURL(in: url.deletingLastPathComponent(), name: FS.safeName(name))
        closeIfInside(url)
        do {
            try FS.fm.moveItem(at: url, to: dest)
            reloadTree()
            selectedFolder = dest
        } catch { Prompt.error("Couldn't rename the folder", error) }
    }

    func trash(_ url: URL) {
        guard url != root else { return }
        let isEssay = FS.isEssay(url)
        let what = isEssay ? "essay “\(EssayDocument.readMeta(url)?.title ?? url.lastPathComponent)”"
                           : "folder “\(url.lastPathComponent)” and everything in it"
        guard Prompt.confirm("Move to Trash?", "The \(what) will be moved to the Trash. You can restore it from the Trash in Finder.", ok: "Move to Trash") else { return }
        closeIfInside(url)
        do {
            try FS.fm.trashItem(at: url, resultingItemURL: nil)
            if let sf = selectedFolder, FS.contains(url, sf) { selectedFolder = url.deletingLastPathComponent() }
            reloadTree()
            refreshEssays()
        } catch { Prompt.error("Couldn't move to Trash", error) }
    }

    func renameEssay(_ url: URL) {
        guard var meta = EssayDocument.readMeta(url) else { return }
        guard let name = Prompt.text("Rename Essay", "New title (the essay's folder on disk is renamed too):", meta.title) else { return }
        let wasOpen = openDoc?.url == url
        if wasOpen { closeDoc() }
        var dest = url
        if FS.safeName(name) != url.lastPathComponent {
            dest = FS.uniqueURL(in: url.deletingLastPathComponent(), name: FS.safeName(name))
            do { try FS.fm.moveItem(at: url, to: dest) } catch { Prompt.error("Couldn't rename", error); return }
        }
        meta.title = name
        meta.modified = Date()
        try? FS.encoder.encode(meta).write(to: EssayDocument.paths(dest).meta, options: .atomic)
        refreshEssays()
        if wasOpen { selectedEssay = dest }
    }

    @discardableResult
    func move(_ urls: [URL], to folder: URL) -> Bool {
        var moved = false
        for u in urls where FS.isEssay(u) && u.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL {
            closeIfInside(u)
            let dest = FS.uniqueURL(in: folder, name: u.lastPathComponent)
            if (try? FS.fm.moveItem(at: u, to: dest)) != nil { moved = true }
        }
        if moved { refreshEssays() }
        return moved
    }

    func duplicate(_ url: URL) {
        guard var meta = EssayDocument.readMeta(url) else { return }
        let dest = FS.uniqueURL(in: url.deletingLastPathComponent(), name: url.lastPathComponent + " copy")
        do {
            try FS.fm.copyItem(at: url, to: dest)
            meta.id = UUID()
            meta.title += " (copy)"
            try FS.encoder.encode(meta).write(to: EssayDocument.paths(dest).meta, options: .atomic)
            refreshEssays()
        } catch { Prompt.error("Couldn't duplicate", error) }
    }

    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }

    func addCitation(_ c: Citation, to url: URL) {
        if let d = openDoc, d.url == url { d.upsertCitation(c); d.save(); return }
        let p = EssayDocument.paths(url).cites
        var list = (try? FS.decoder.decode([Citation].self, from: Data(contentsOf: p))) ?? []
        var copy = c
        copy.id = UUID()
        list.append(copy)
        try? FS.encoder.encode(list).write(to: p, options: .atomic)
    }

    func setStatus(_ st: EssayStatus, for url: URL) {
        if let d = openDoc, d.url == url {
            d.meta.status = st
            d.markDirty()
            d.save()
            return
        }
        guard var meta = EssayDocument.readMeta(url) else { return }
        meta.status = st
        try? FS.encoder.encode(meta).write(to: EssayDocument.paths(url).meta, options: .atomic)
        refreshEssays()
    }
}

// MARK: - Essay document

final class EssayDocument: ObservableObject {
    let url: URL
    @Published var meta: EssayMeta
    @Published var citations: [Citation]
    @Published var wordCount = 0
    @Published var statsVersion = 0
    @Published var highlightOrigins = false
    @Published var formatState = FormatState()
    @Published var isSaved = true
    @Published var selectionWords = 0
    @Published var notes = "" {
        didSet { if notes != oldValue { notesDirty = true; markDirty() } }
    }
    private var notesDirty = false
    weak var coordinator: EditorCoordinator?

    let storage = NSTextStorage()
    let log: AuthorshipLog
    weak var textView: TrackingTextView?
    var onSaved: ((EssayDocument) -> Void)?
    private var saveItem: DispatchWorkItem?
    private var dirty = false

    static func paths(_ url: URL) -> (text: URL, meta: URL, cites: URL, log: URL) {
        (url.appendingPathComponent("essay.md"),
         url.appendingPathComponent("meta.json"),
         url.appendingPathComponent("citations.json"),
         url.appendingPathComponent("authorship-log.jsonl"))
    }

    static func formatURL(_ url: URL) -> URL { url.appendingPathComponent("format.json") }
    static func notesURL(_ url: URL) -> URL { url.appendingPathComponent("notes.md") }

    static func readMeta(_ url: URL) -> EssayMeta? {
        guard let d = try? Data(contentsOf: paths(url).meta) else { return nil }
        return try? FS.decoder.decode(EssayMeta.self, from: d)
    }

    static func create(in folder: URL, title: String, text: String = "", origin: TextOrigin = .imported,
                       citations: [Citation] = []) throws -> URL {
        let dir = FS.uniqueURL(in: folder, name: FS.safeName(title))
        try FS.fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let p = paths(dir)
        var meta = EssayMeta(title: title)
        let d = UserDefaults.standard
        meta.authorName = d.string(forKey: "defaultAuthor") ?? ""
        meta.instructor = d.string(forKey: "defaultInstructor") ?? ""
        meta.course = d.string(forKey: "defaultCourse") ?? ""
        meta.style = CitationStyle(rawValue: d.string(forKey: "defaultStyle") ?? "") ?? .mla
        meta.dateLine = CitationFormatter.mlaDate(Date(), abbreviate: false)
        let n = (text as NSString).length
        meta.origins = n > 0 ? [OriginRun(o: origin, n: n)] : []
        meta.words = countWords(text)
        try text.write(to: p.text, atomically: true, encoding: .utf8)
        try FS.encoder.encode(meta).write(to: p.meta, options: .atomic)
        try FS.encoder.encode(citations).write(to: p.cites, options: .atomic)
        let log = AuthorshipLog(url: p.log)
        if n > 0 { log.append(.imported, loc: 0, del: 0, ins: text) }
        log.flush()
        if !FS.fm.fileExists(atPath: p.log.path) { FS.fm.createFile(atPath: p.log.path, contents: nil) }
        return dir
    }

    init(url: URL) throws {
        self.url = url
        let p = Self.paths(url)
        meta = try FS.decoder.decode(EssayMeta.self, from: Data(contentsOf: p.meta))
        let text = (try? String(contentsOf: p.text, encoding: .utf8)) ?? ""
        citations = (try? FS.decoder.decode([Citation].self, from: Data(contentsOf: p.cites))) ?? []
        log = AuthorshipLog(url: p.log)
        let built = NSMutableAttributedString(attributedString: Self.build(text: text, runs: meta.origins))
        if let d = try? Data(contentsOf: Self.formatURL(url)),
           let runs = try? JSONDecoder().decode([FormatRun].self, from: d),
           runs.reduce(0, { $0 + $1.n }) == built.length {
            Formatting.apply(runs, to: built)
        }
        storage.setAttributedString(built)
        wordCount = countWords(text)
        notes = (try? String(contentsOf: Self.notesURL(url), encoding: .utf8)) ?? ""
        notesDirty = false
        log.append(.open)
        log.flush()
    }

    static func build(text: String, runs: [OriginRun]) -> NSAttributedString {
        let m = NSMutableAttributedString(string: text)
        let total = m.length
        var loc = 0
        for r in runs where loc < total {
            let n = min(r.n, total - loc)
            m.addAttribute(.essayOrigin, value: r.o.rawValue, range: NSRange(location: loc, length: n))
            loc += n
        }
        if loc < total {
            m.addAttribute(.essayOrigin, value: TextOrigin.imported.rawValue, range: NSRange(location: loc, length: total - loc))
        }
        return m
    }

    func originRuns() -> [OriginRun] {
        var runs: [OriginRun] = []
        storage.enumerateAttribute(.essayOrigin, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            let o = TextOrigin(rawValue: v as? String ?? "") ?? .typed
            if let last = runs.last, last.o == o { runs[runs.count - 1].n += r.length }
            else { runs.append(OriginRun(o: o, n: r.length)) }
        }
        return runs
    }

    /// Non-whitespace characters per origin in the current text.
    func composition() -> [TextOrigin: Int] {
        var out: [TextOrigin: Int] = [:]
        let ns = storage.string as NSString
        storage.enumerateAttribute(.essayOrigin, in: NSRange(location: 0, length: storage.length)) { v, r, _ in
            let o = TextOrigin(rawValue: v as? String ?? "") ?? .typed
            let n = ns.substring(with: r).filter { !$0.isWhitespace }.count
            out[o, default: 0] += n
        }
        return out
    }

    func snapshot() -> EssaySnapshot {
        let rich = NSMutableAttributedString(string: storage.string)
        let full = NSRange(location: 0, length: storage.length)
        for key in Formatting.semanticKeys {
            storage.enumerateAttribute(key, in: full) { v, r, _ in if let v { rich.addAttribute(key, value: v, range: r) } }
        }
        return EssaySnapshot(meta: meta, text: storage.string, citations: citations, composition: composition(), events: log.events, rich: rich)
    }

    func makeReport() -> AuthorshipReport { AuthorshipAnalyzer.analyze(snapshot()) }

    // MARK: Editing hooks

    func textChanged() {
        dirty = true
        if isSaved { isSaved = false }
        wordCount = countWords(storage.string)
        scheduleSave()
    }

    func markDirty() {
        dirty = true
        if isSaved { isSaved = false }
        scheduleSave()
    }

    func metaBinding<T>(_ kp: WritableKeyPath<EssayMeta, T>) -> Binding<T> {
        Binding(get: { self.meta[keyPath: kp] }, set: { self.meta[keyPath: kp] = $0; self.markDirty() })
    }

    private func scheduleSave() {
        saveItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.save() }
        saveItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
    }

    func save() {
        saveItem?.cancel()
        saveItem = nil
        guard FS.fm.fileExists(atPath: url.path) else { return }
        let p = Self.paths(url)
        if wordCount != meta.words {
            let key = EssayMeta.dayKey()
            meta.daily[key, default: 0] += wordCount - meta.words
            if meta.daily.count > 120 {
                for k in meta.daily.keys.sorted().prefix(meta.daily.count - 120) { meta.daily[k] = nil }
            }
        }
        meta.words = wordCount
        meta.origins = originRuns()
        if dirty { meta.modified = Date() }
        do {
            try storage.string.write(to: p.text, atomically: true, encoding: .utf8)
            try FS.encoder.encode(meta).write(to: p.meta, options: .atomic)
            try FS.encoder.encode(citations).write(to: p.cites, options: .atomic)
            let runs = Formatting.runs(storage)
            let fu = Self.formatURL(url)
            if runs.isEmpty { try? FS.fm.removeItem(at: fu) } else { try JSONEncoder().encode(runs).write(to: fu, options: .atomic) }
            if notesDirty {
                let nu = Self.notesURL(url)
                if notes.isEmpty { try? FS.fm.removeItem(at: nu) } else { try notes.write(to: nu, atomically: true, encoding: .utf8) }
                notesDirty = false
            }
        } catch {
            NSLog("Essay Studio save failed: \(error)")
        }
        log.flush()
        if dirty { dirty = false; onSaved?(self) }
        if !isSaved { isSaved = true }
        statsVersion += 1
    }

    // MARK: Citations

    func upsertCitation(_ c: Citation) {
        if let i = citations.firstIndex(where: { $0.id == c.id }) { citations[i] = c } else { citations.append(c) }
        markDirty()
    }

    func addCitations(_ cs: [Citation]) {
        citations.append(contentsOf: cs)
        markDirty()
    }

    func deleteCitation(_ id: UUID) {
        citations.removeAll { $0.id == id }
        markDirty()
    }

    func ieeeNumber(_ c: Citation) -> Int {
        (citations.firstIndex(where: { $0.id == c.id }) ?? 0) + 1
    }

    /// Inserts text at the cursor, tagged so it's excluded from the authorship score.
    func insertAtCursor(_ s: String, source: InsertSource) {
        guard let tv = textView else { return }
        tv.window?.makeFirstResponder(tv)
        var text = s
        let sel = tv.selectedRange()
        if source == .citation, sel.location > 0 {
            let prev = (storage.string as NSString).character(at: sel.location - 1)
            if let scalar = UnicodeScalar(prev), !CharacterSet.whitespacesAndNewlines.contains(scalar), scalar != "(" {
                text = " " + text
            }
        }
        tv.pendingSource = source
        tv.insertText(text, replacementRange: sel)
        tv.pendingSource = nil
    }
}
