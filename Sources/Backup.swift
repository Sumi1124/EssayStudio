import Foundation
import AppKit
import SwiftUI

// MARK: - Appearance (System / Light / Dark)

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
    static let key = "appearance"
    static var current: AppAppearance {
        AppAppearance(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .system
    }
    static func apply(_ a: AppAppearance = current) {
        switch a {
        case .system: NSApp?.appearance = nil
        case .light: NSApp?.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp?.appearance = NSAppearance(named: .darkAqua)
        }
    }
    static func set(_ a: AppAppearance) {
        UserDefaults.standard.set(a.rawValue, forKey: key)
        apply(a)
    }
}

// MARK: - Automatic backups
//
// Every N minutes (if anything in the library changed) the whole library is zipped into
// "<backup folder>/Essay Studio Backup YYYY-MM-DD HH.mm.ss.zip". The backup folder is
// separate from the library and can be anywhere (another drive, a USB stick…).

final class BackupManager: ObservableObject {
    static let shared = BackupManager()

    static let intervals = [0, 5, 15, 30, 60]          // minutes; 0 = off
    static let keepOptions = [10, 25, 50, 100, 0]       // 0 = keep all
    static let filePrefix = "Essay Studio Backup "

    @Published private(set) var lastBackup: Date?
    private var lastCheck: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var isRunning = false
    @Published private(set) var backups: [BackupFile] = []

    @Published var intervalMinutes: Int {
        didSet { UserDefaults.standard.set(intervalMinutes, forKey: "backupInterval"); reschedule() }
    }
    @Published var keepCount: Int {
        didSet { UserDefaults.standard.set(keepCount, forKey: "backupKeep"); prune() }
    }
    @Published private(set) var folder: URL

    struct BackupFile: Identifiable, Hashable {
        let url: URL
        let date: Date
        let size: Int64
        var id: URL { url }
    }

    private var timer: Timer?
    private var lastFingerprint: String?
    private let queue = DispatchQueue(label: "essaystudio.backup", qos: .utility)

    static var defaultFolder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Essay Studio Backups", isDirectory: true)
    }

    init() {
        let d = UserDefaults.standard
        intervalMinutes = d.object(forKey: "backupInterval") as? Int ?? 15
        keepCount = d.object(forKey: "backupKeep") as? Int ?? 50
        if let p = d.string(forKey: "backupPath"), !p.isEmpty {
            folder = URL(fileURLWithPath: p, isDirectory: true)
        } else {
            folder = Self.defaultFolder
        }
        lastFingerprint = d.string(forKey: "backupFingerprint")
        refreshList()
        lastBackup = backups.first?.date
    }

    /// Starts the timer. Called once at launch.
    func start() {
        reschedule()
    }

    private func reschedule() {
        timer?.invalidate()
        timer = nil
        guard intervalMinutes > 0 else { return }
        // Check once a minute whether a backup is due; cheap and survives sleep/wake.
        let t = Timer(timeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        t.tolerance = 10
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    private func tick() {
        guard intervalMinutes > 0, !isRunning else { return }
        let due = (lastCheck ?? lastBackup).map { Date().timeIntervalSince($0) >= Double(intervalMinutes * 60) - 5 } ?? true
        if due { backUp(force: false) }
    }

    var nextBackup: Date? {
        guard intervalMinutes > 0 else { return nil }
        return (lastCheck ?? lastBackup ?? Date()).addingTimeInterval(Double(intervalMinutes * 60))
    }

    // MARK: Folder

    /// Returns an error message if `url` can't be used as the backup folder.
    static func problem(with url: URL, library: URL) -> String? {
        if FS.contains(library, url) { return "The backup folder can't be inside your library — choose a separate folder." }
        if FS.contains(url, library) { return "The backup folder can't contain your library — choose a separate folder." }
        return nil
    }

    func setFolder(_ url: URL) -> String? {
        if let p = Self.problem(with: url, library: Library.shared.root) { return p }
        UserDefaults.standard.set(url.path, forKey: "backupPath")
        folder = url
        lastFingerprint = nil
        refreshList()
        return nil
    }

    // MARK: Back up

    /// Zips the library into the backup folder. Unless `force` is set, nothing happens if the
    /// library hasn't changed since the last backup.
    func backUp(force: Bool, completion: ((Result<URL?, Error>) -> Void)? = nil) {
        guard !isRunning else { completion?(.success(nil)); return }
        let lib = Library.shared
        lib.openDoc?.save()
        let root = lib.root
        let dest = folder
        if let p = Self.problem(with: dest, library: root) {
            lastError = p
            completion?(.failure(ExportError(message: p)))
            return
        }
        isRunning = true
        let previous = lastFingerprint
        queue.async { [weak self] in
            let fp = Self.fingerprint(root)
            if !force, fp == previous {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isRunning = false
                    self.lastCheck = Date()      // nothing changed; check again next interval
                    completion?(.success(nil))
                }
                return
            }
            do {
                let url = try Self.writeBackup(of: root, into: dest)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isRunning = false
                    self.lastError = nil
                    self.lastBackup = Date()
                    self.lastCheck = self.lastBackup
                    self.lastFingerprint = fp
                    UserDefaults.standard.set(fp, forKey: "backupFingerprint")
                    self.prune()
                    self.refreshList()
                    completion?(.success(url))
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isRunning = false
                    self.lastError = error.localizedDescription
                    completion?(.failure(error))
                }
            }
        }
    }

    static func fileName(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return filePrefix + f.string(from: date) + ".zip"
    }

    static func date(fromFileName name: String) -> Date? {
        guard name.hasPrefix(filePrefix), name.hasSuffix(".zip") else { return nil }
        let core = String(name.dropFirst(filePrefix.count).dropLast(4))
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.date(from: core)
    }

    /// Zips `root` into `dir`, writing to a temporary name first so a half-written zip never
    /// looks like a finished backup.
    static func writeBackup(of root: URL, into dir: URL, date: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let final = dir.appendingPathComponent(fileName(for: date))
        let partial = dir.appendingPathComponent(".partial-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: partial) }
        try Exporter.zip(root, to: partial)
        try? FileManager.default.removeItem(at: final)
        try FileManager.default.moveItem(at: partial, to: final)
        return final
    }

    /// A cheap summary of the library's contents: number of files plus newest modification
    /// time plus total size. Changes whenever an essay, folder or citation is touched.
    static func fingerprint(_ root: URL) -> String {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return "" }
        var count = 0, size = 0
        var newest = 0.0
        var names = 0
        for case let u as URL in en {
            guard let v = try? u.resourceValues(forKeys: Set(keys)) else { continue }
            for b in u.path.utf8 { names = (names &* 31 &+ Int(b)) & 0x7FFF_FFFF }
            if v.isRegularFile == true {
                count += 1
                size += v.fileSize ?? 0
                newest = max(newest, v.contentModificationDate?.timeIntervalSince1970 ?? 0)
            }
        }
        return "\(count)-\(size)-\(Int(newest * 1000))-\(names)"
    }

    // MARK: List / prune

    func refreshList() {
        backups = Self.list(in: folder)
    }

    static func list(in dir: URL) -> [BackupFile] {
        let items = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
        return items.compactMap { u in
            guard let d = date(fromFileName: u.lastPathComponent) else { return nil }
            let s = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return BackupFile(url: u, date: d, size: Int64(s ?? 0))
        }
        .sorted { $0.date > $1.date }
    }

    /// Moves backups beyond `keepCount` to the Trash (oldest first). Only files whose names
    /// match the backup pattern are ever touched.
    func prune() {
        Self.prune(in: folder, keep: keepCount)
        refreshList()
    }

    static func prune(in dir: URL, keep: Int) {
        guard keep > 0 else { return }
        let all = list(in: dir)
        guard all.count > keep else { return }
        for b in all.dropFirst(keep) {
            if (try? FileManager.default.trashItem(at: b.url, resultingItemURL: nil)) == nil {
                try? FileManager.default.removeItem(at: b.url)
            }
        }
    }

    var totalSize: Int64 { backups.reduce(0) { $0 + $1.size } }

    // MARK: Restore (never overwrites — the backup is added as a new folder in the library)

    @discardableResult
    func restore(_ b: BackupFile) -> URL? {
        let lib = Library.shared
        lib.openDoc?.save()
        let f = DateFormatter()
        f.dateFormat = "MMM d, h.mm a"
        let target = FS.uniqueURL(in: lib.root, name: "Restored " + f.string(from: b.date))
        do {
            try Self.restore(zip: b.url, to: target)
            lib.reloadTree()
            lib.selectedFolder = target
            lib.page = .folder
            lib.refreshEssays()
            return target
        } catch {
            Prompt.error("Couldn't restore that backup", error)
            return nil
        }
    }

    /// Unzips a library backup and puts its contents (folders and essays) into `target`.
    static func restore(zip: URL, to target: URL) throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("essaystudio-restore-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }
        try Exporter.unzip(zip, to: tmp)
        let tops = FS.subdirs(tmp).filter { $0.lastPathComponent != "__MACOSX" }
        // A library zip has one top folder (the library itself); open it up.
        let source = (tops.count == 1 && !FS.isEssay(tops[0])) ? tops[0] : tmp
        let items = FS.subdirs(source).filter { $0.lastPathComponent != "__MACOSX" }
        if items.isEmpty { throw ExportError(message: "That backup doesn't contain any folders or essays.") }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        for item in items {
            try fm.moveItem(at: item, to: FS.uniqueURL(in: target, name: item.lastPathComponent))
        }
    }
}

// MARK: - Wording

enum BackupText {
    static func ago(_ d: Date?) -> String {
        guard let d else { return "Not backed up yet" }
        let s = Int(Date().timeIntervalSince(d))
        if s < 60 { return "Backed up just now" }
        if s < 3600 { return "Backed up \(s / 60) min ago" }
        if Calendar.current.isDateInToday(d) { return "Backed up at " + d.formatted(date: .omitted, time: .shortened) }
        return "Backed up " + d.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
    static func interval(_ m: Int) -> String {
        m == 0 ? "Off" : m < 60 ? "Every \(m) minutes" : "Every hour"
    }
    static func keep(_ n: Int) -> String { n == 0 ? "Keep all" : "Keep last \(n)" }
    static func size(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }
}

// MARK: - Settings section + restore sheet

struct BackupSettingsSection: View {
    @ObservedObject var backup = BackupManager.shared
    @State private var message: String?
    @State private var showRestore = false

    var body: some View {
        Section("Automatic backup") {
            Picker("Back up", selection: $backup.intervalMinutes) {
                ForEach(BackupManager.intervals, id: \.self) { Text(BackupText.interval($0)).tag($0) }
            }
            Picker("Old backups", selection: $backup.keepCount) {
                ForEach(BackupManager.keepOptions, id: \.self) { Text(BackupText.keep($0)).tag($0) }
            }
            LabeledContent("Backup folder") {
                Text(backup.folder.path).font(.caption).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
            }
            LabeledContent("Status") {
                HStack(spacing: 6) {
                    if backup.isRunning { ProgressView().controlSize(.small) }
                    Text(backup.isRunning ? "Backing up…" : BackupText.ago(backup.lastBackup))
                    Text("· \(backup.backups.count) saved (\(BackupText.size(backup.totalSize)))").foregroundStyle(.secondary)
                }
                .font(.caption)
            }
            if let e = backup.lastError ?? message {
                Text(e).font(.caption).foregroundStyle(Theme.orange)
            }
            HStack {
                Button("Back Up Now") {
                    message = nil
                    backup.backUp(force: true) { r in if case .failure(let e) = r { message = e.localizedDescription } }
                }
                .disabled(backup.isRunning)
                Button("Restore…") { showRestore = true }.disabled(backup.backups.isEmpty)
                Button("Change Folder…") {
                    let p = NSOpenPanel()
                    p.canChooseDirectories = true
                    p.canChooseFiles = false
                    p.canCreateDirectories = true
                    p.message = "Choose where Essay Studio keeps its backups (not inside your library)."
                    if p.runModal() == .OK, let u = p.url { message = backup.setFolder(u) }
                }
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: backup.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([backup.backups.first?.url ?? backup.folder])
                }
            }
            Text("Each backup is a separate .zip file of your whole library, saved outside the library folder. A backup is only made when something changed. Old backups beyond the limit go to the Trash.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showRestore) { RestoreSheet() }
    }
}

struct RestoreSheet: View {
    @ObservedObject var backup = BackupManager.shared
    @Environment(\.dismiss) private var envDismiss
    @State private var selection: BackupManager.BackupFile?
    var onClose: (() -> Void)? = nil
    private func dismiss() { if let onClose { onClose() } else { envDismiss() } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Restore from a backup").font(.title3.weight(.semibold))
            Text("The backup is added to your library as a new folder named “Restored …”. Nothing you have now is replaced.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(backup.backups, selection: $selection) { b in
                HStack {
                    Image(systemName: "archivebox").foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.date.formatted(date: .abbreviated, time: .shortened))
                        Text(b.url.lastPathComponent).font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(BackupText.size(b.size)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                .tag(b)
            }
            .frame(minHeight: 240)
            HStack {
                Button("Show in Finder") {
                    if let s = selection { NSWorkspace.shared.activateFileViewerSelecting([s.url]) }
                }
                .disabled(selection == nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Restore") {
                    if let s = selection { backup.restore(s) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 480, height: 420)
        .onAppear { backup.refreshList(); selection = backup.backups.first }
    }
}

struct AppearanceSettingsSection: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system.rawValue
    var body: some View {
        Section("Appearance") {
            Picker("Theme", selection: $appearance) {
                ForEach(AppAppearance.allCases) { a in Label(a.label, systemImage: a.icon).tag(a.rawValue) }
            }
            .pickerStyle(.segmented)
            .onChange(of: appearance) { _, v in AppAppearance.apply(AppAppearance(rawValue: v) ?? .system) }
        }
    }
}
