import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Simple modal prompts

enum Prompt {
    static func text(_ title: String, _ message: String, _ defaultValue: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        tf.stringValue = defaultValue
        a.accessoryView = tf
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = tf
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let v = tf.stringValue.trimmed
        return v.isEmpty ? nil : v
    }

    static func confirm(_ title: String, _ message: String, ok: String) -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.alertStyle = .warning
        a.addButton(withTitle: ok)
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    static func error(_ title: String, _ error: Error) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = error.localizedDescription
        a.alertStyle = .warning
        a.runModal()
    }

    static func info(_ title: String, _ message: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        a.runModal()
    }
}

// MARK: - File panel actions

enum Actions {
    static func savePanel(name: String, ext: String) -> URL? {
        let p = NSSavePanel()
        p.nameFieldStringValue = name + "." + ext
        if let t = UTType(filenameExtension: ext) { p.allowedContentTypes = [t] }
        p.canCreateDirectories = true
        p.isExtensionHidden = false
        return p.runModal() == .OK ? p.url : nil
    }

    static func openPanel(exts: [String], multiple: Bool, message: String) -> [URL] {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = multiple
        p.canChooseDirectories = false
        p.message = message
        p.allowedContentTypes = exts.compactMap { UTType(filenameExtension: $0) }
        return p.runModal() == .OK ? p.urls : []
    }

    private static func done(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func exportEssay(_ doc: EssayDocument, _ f: EssayFormat) {
        doc.save()
        guard let url = savePanel(name: FS.safeName(doc.meta.title), ext: f.ext) else { return }
        do { try Exporter.exportEssay(doc.snapshot(), format: f, to: url); done(url) }
        catch { Prompt.error("Export failed", error) }
    }

    static func exportBibliography(_ doc: EssayDocument, _ f: BibFormat) {
        guard !doc.citations.isEmpty else { Prompt.info("No sources", "Add some sources to this essay first."); return }
        guard let url = savePanel(name: FS.safeName(doc.meta.title) + " – " + doc.meta.style.bibliographyHeading, ext: f.ext) else { return }
        do { try CitationIO.export(doc.citations, style: doc.meta.style, format: f).write(to: url, options: .atomic); done(url) }
        catch { Prompt.error("Export failed", error) }
    }

    static func exportReport(_ doc: EssayDocument, pdf: Bool) {
        doc.save()
        guard let url = savePanel(name: FS.safeName(doc.meta.title) + " – Authorship Report", ext: pdf ? "pdf" : "html") else { return }
        do { try Exporter.exportReport(doc.snapshot(), pdf: pdf, to: url); done(url) }
        catch { Prompt.error("Export failed", error) }
    }

    static func exportLog(_ doc: EssayDocument) {
        doc.save()
        guard let url = savePanel(name: FS.safeName(doc.meta.title) + " – authorship-log", ext: "jsonl") else { return }
        do {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.copyItem(at: doc.log.url, to: url)
            done(url)
        } catch { Prompt.error("Export failed", error) }
    }

    static func exportPack(_ url: URL, label: String) {
        Library.shared.openDoc?.save()
        guard let dest = savePanel(name: url.lastPathComponent + " (\(label))", ext: "zip") else { return }
        do { try Exporter.zip(url, to: dest); done(dest) }
        catch { Prompt.error("Export failed", error) }
    }

    static func importDocuments() {
        let lib = Library.shared
        let urls = openPanel(exts: Exporter.importableExtensions, multiple: true,
                             message: "Choose documents to import. Each becomes a new essay in “\(lib.currentFolder.lastPathComponent)”. Imported text is marked as not typed in Essay Studio.")
        var last: URL?
        for u in urls {
            do {
                let text = try Exporter.extractText(u)
                last = try EssayDocument.create(in: lib.currentFolder, title: u.deletingPathExtension().lastPathComponent,
                                                text: text, origin: .imported)
            } catch { Prompt.error("Couldn't import \(u.lastPathComponent)", error) }
        }
        lib.refreshEssays()
        if let l = last { lib.selectedEssay = l }
    }

    static func importPack() {
        let lib = Library.shared
        let urls = openPanel(exts: ["zip"], multiple: true,
                             message: "Choose an Essay Studio pack (.zip) — an essay, a folder, or a library backup. It will be added to “\(lib.currentFolder.lastPathComponent)”.")
        var total = 0
        for u in urls {
            do { total += try Exporter.importPack(u, into: lib.currentFolder) }
            catch { Prompt.error("Couldn't import \(u.lastPathComponent)", error) }
        }
        if total > 0 {
            lib.reloadTree()
            lib.refreshEssays()
        }
    }

    static func importCitations(_ doc: EssayDocument) {
        let urls = openPanel(exts: ["bib", "ris", "json", "txt"], multiple: true, message: "Choose BibTeX, RIS or JSON files exported from Zotero, Mendeley, EndNote or Essay Studio.")
        var added = 0
        for u in urls {
            if let s = try? String(contentsOf: u, encoding: .utf8) {
                let cs = CitationIO.parseAny(s)
                doc.addCitations(cs)
                added += cs.count
            }
        }
        if !urls.isEmpty { Prompt.info("Imported \(added) source\(added == 1 ? "" : "s")", added == 0 ? "No citations were recognised in those files." : "They now appear in this essay's source list.") }
    }

    static func verifyLog() {
        guard let u = openPanel(exts: ["jsonl"], multiple: false, message: "Choose an authorship-log.jsonl file to verify.").first,
              let data = try? Data(contentsOf: u) else { return }
        let events = AuthorshipLog.parse(data)
        let (valid, bad) = AuthorshipLog.verify(events)
        let (text, applied) = AuthorshipLog.replay(events)
        let df = DateFormatter(); df.dateStyle = .medium; df.timeStyle = .short
        let edits = events.filter(\.isEdit)
        var msg = """
        Entries: \(events.count) (\(edits.count) edits)
        Hash chain: \(valid ? "VALID ✓" : "BROKEN at entry \(bad ?? 0) ✗")
        Replay: \(applied ? "all edits applied ✓" : "some edits could not be applied ✗")
        Rebuilt text: \(countWords(text)) words
        SHA-256 of rebuilt text:
        \(sha256Hex(text))
        """
        if let f = edits.first, let l = edits.last { msg += "\n\nWritten between \(df.string(from: f.date)) and \(df.string(from: l.date))." }
        msg += "\n\nCompare the SHA-256 above with the one printed in the student's Authorship Report."
        let a = NSAlert()
        a.messageText = valid && applied ? "Authorship log verified" : "Authorship log failed verification"
        a.informativeText = msg
        a.alertStyle = valid && applied ? .informational : .critical
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Save Rebuilt Text…")
        if a.runModal() == .alertSecondButtonReturn, let dest = savePanel(name: "Rebuilt essay", ext: "txt") {
            try? text.write(to: dest, atomically: true, encoding: .utf8)
        }
    }

    static func backupLibrary() {
        exportPack(Library.shared.root, label: "Library backup \(CitationIO.isoDay(Date()))")
    }

    static func backupNow() {
        let b = BackupManager.shared
        b.backUp(force: true) { r in
            switch r {
            case .success(let u?):
                Prompt.info("Library backed up", "Saved \(u.lastPathComponent) in \(u.deletingLastPathComponent().path).")
            case .success(nil): break
            case .failure(let e): Prompt.error("Backup failed", e)
            }
        }
    }

    static func showRestore() {
        BackupManager.shared.refreshList()
        let host = NSHostingController(rootView: RestoreSheet(onClose: { restoreWindow?.close(); restoreWindow = nil }))
        let w = NSWindow(contentViewController: host)
        w.title = "Restore from Backup"
        w.styleMask = [.titled, .closable]
        let ctl = NSWindowController(window: w)
        restoreWindow = ctl
        ctl.showWindow(nil)
        w.center()
    }
    private static var restoreWindow: NSWindowController?

    static func showTab(_ name: String) {
        NotificationCenter.default.post(name: .init("RenderInspectorTab"), object: name)
    }
}
