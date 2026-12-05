import SwiftUI
import AppKit

@main
enum Main {
    static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--cite"), i + 1 < CommandLine.arguments.count {
            let input = CommandLine.arguments[i + 1]
            let sem = DispatchSemaphore(value: 0)
            Task.detached {
                let r = await CitationFetcher.lookup(input)
                print("ok:", r.ok, "type:", r.citation.type.rawValue)
                for n in r.notes { print("note:", n) }
                for s in CitationStyle.allCases { print("\(s.label): " + CitationFormatter.entry(r.citation, style: s).markdown) }
                sem.signal()
            }
            sem.wait()
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--render"), i + 1 < CommandLine.arguments.count {
            Renderer.run(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            return
        }
        if CommandLine.arguments.contains("--selftest") {
            _ = NSApplication.shared
            exit(SelfTest.run() ? 0 : 1)
        }
        EssayStudioApp.main()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppAppearance.apply()
        BackupManager.shared.start()
    }
    func applicationWillTerminate(_ notification: Notification) { Library.shared.openDoc?.save() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillResignActive(_ notification: Notification) { Library.shared.openDoc?.save() }
}

struct EssayStudioApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @ObservedObject private var library = Library.shared

    var body: some Scene {
        WindowGroup("Essay Studio") {
            ContentView()
                .environmentObject(library)
                .frame(minWidth: 1050, minHeight: 650)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Essay") { library.newEssay() }.keyboardShortcut("n")
                Button("New Essay from Template…") { library.showTemplates = true }.keyboardShortcut("n", modifiers: [.command, .option])
                Button("New Folder") { library.newFolder() }.keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button("Import Document…") { Actions.importDocuments() }.keyboardShortcut("o")
                Button("Import Essay Studio Pack (.zip)…") { Actions.importPack() }
                Divider()
                Button("Back Up Now") { Actions.backupNow() }.keyboardShortcut("b", modifiers: [.command, .control])
                Button("Restore from Backup…") { Actions.showRestore() }
                Button("Export Library as .zip…") { Actions.backupLibrary() }
            }
            CommandGroup(replacing: .saveItem) {
                Button("Save") { library.openDoc?.save() }.keyboardShortcut("s")
            }
            CommandMenu("Format") {
                let c = library.openDoc?.coordinator
                Button("Bold") { c?.toggle(.bold) }.keyboardShortcut("b")
                Button("Italic") { c?.toggle(.italic) }.keyboardShortcut("i")
                Button("Underline") { c?.toggle(.underline) }.keyboardShortcut("u")
                Button("Strikethrough") { c?.toggle(.strike) }.keyboardShortcut("x", modifiers: [.command, .shift])
                Button("Highlight") { c?.toggle(.highlight) }.keyboardShortcut("y", modifiers: [.command, .shift])
                Divider()
                Button("Normal Text") { c?.setBlock(.body) }.keyboardShortcut("0", modifiers: [.command, .option])
                Button("Title") { c?.setBlock(.title) }
                Button("Heading 1") { c?.setBlock(.h1) }.keyboardShortcut("1", modifiers: [.command, .option])
                Button("Heading 2") { c?.setBlock(.h2) }.keyboardShortcut("2", modifiers: [.command, .option])
                Button("Block Quote") { c?.setBlock(.quote) }.keyboardShortcut("9", modifiers: [.command, .shift])
                Button("Bulleted List") { c?.setBlock(.bullet) }.keyboardShortcut("8", modifiers: [.command, .shift])
                Button("Numbered List") { c?.setBlock(.number) }.keyboardShortcut("7", modifiers: [.command, .shift])
                Divider()
                Button("Align Left") { c?.setAlign(.left) }.keyboardShortcut("l", modifiers: [.command, .shift])
                Button("Center") { c?.setAlign(.center) }.keyboardShortcut("e", modifiers: [.command, .shift])
                Button("Align Right") { c?.setAlign(.right) }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Justify") { c?.setAlign(.justified) }.keyboardShortcut("j", modifiers: [.command, .shift])
                Divider()
                Button("Clear Formatting") { c?.clearFormatting() }.keyboardShortcut("\\")
            }
            CommandGroup(after: .sidebar) {
                Button(library.focusMode ? "Leave Focus Mode" : "Focus Mode") { library.focusMode.toggle() }
                    .keyboardShortcut("f", modifiers: [.command, .control])
                    .disabled(library.openDoc == nil)
                Button("Home") { library.showHome() }.keyboardShortcut("1", modifiers: [.command, .control])
                Button("Search All Essays…") { library.showSearch = true }.keyboardShortcut("f", modifiers: [.command, .shift])
                Picker("Appearance", selection: Binding(get: { AppAppearance.current }, set: { AppAppearance.set($0) })) {
                    ForEach(AppAppearance.allCases) { Text($0.label).tag($0) }
                }
                Button("Toggle Dark Mode") {
                    let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    AppAppearance.set(dark ? .light : .dark)
                }
                .keyboardShortcut("d", modifiers: [.command, .control])
                Divider()
            }
            CommandMenu("Essay") {
                if let doc = library.openDoc {
                    Menu("Export Essay") {
                        ForEach(EssayFormat.allCases) { f in Button(f.label) { Actions.exportEssay(doc, f) } }
                    }
                    Menu("Export Bibliography") {
                        ForEach(BibFormat.allCases) { f in Button(f.label) { Actions.exportBibliography(doc, f) } }
                    }
                    Menu("Export Proof of Authorship") {
                        Button("Report (.html)") { Actions.exportReport(doc, pdf: false) }
                        Button("Report (.pdf)") { Actions.exportReport(doc, pdf: true) }
                        Button("Raw log (.jsonl)") { Actions.exportLog(doc) }
                    }
                    Button("Import Sources (.bib / .ris / .json)…") { Actions.importCitations(doc) }
                    Divider()
                    Button("Review Essay") { Actions.showTab("review") }.keyboardShortcut("k", modifiers: [.command, .shift])
                    Button("Notes") { Actions.showTab("notes") }
                    Button("Read Aloud / Stop") { ReadAloud.shared.toggle(doc) }
                        .keyboardShortcut("s", modifiers: [.command, .control])
                    Menu("Writing Sprint") {
                        ForEach(SprintTimer.options, id: \.self) { m in Button("\(m) minutes") { SprintTimer.shared.start(m, doc: doc) } }
                        Divider()
                        Button("Stop Sprint") { SprintTimer.shared.stop() }
                    }
                    Divider()
                    Button(doc.highlightOrigins ? "Hide Pasted / Imported Highlighting" : "Highlight Pasted / Imported Text") {
                        doc.highlightOrigins.toggle()
                    }.keyboardShortcut("h", modifiers: [.command, .shift])
                    Divider()
                }
                Button("Verify Authorship Log…") { Actions.verifyLog() }
            }
        }
        Settings {
            SettingsView().environmentObject(library)
        }
    }
}


/// Draws the main window offscreen into PNGs (used to check the layout without a visible screen).
enum Renderer {
    static func run(to dir: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--dark") { app.appearance = NSAppearance(named: .darkAqua) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lib = Library.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1440, height: 900),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ContentView().environmentObject(lib))
        window.setFrame(NSRect(x: 0, y: 0, width: 1440, height: 900), display: true)
        window.orderFrontRegardless()
        func shot(_ name: String) {
            guard let v = window.contentView?.superview ?? window.contentView else { return }
            v.layoutSubtreeIfNeeded()
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
            }
        }
        var steps: [(Double, () -> Void)] = [
            (2.5, { shot("1-home") }),
            (0.1, { if let e = lib.allEssays.first(where: { $0.title.contains("Memory") }) ?? lib.allEssays.first { lib.open(e) } }),
            (2.5, { shot("2-editor") }),
            (0.1, { NotificationCenter.default.post(name: .init("RenderInspectorTab"), object: "authorship") }),
            (1.5, { shot("3-authorship") }),
            (0.1, { NotificationCenter.default.post(name: .init("RenderInspectorTab"), object: "goals") }),
            (1.5, { shot("4-goals") }),
            (0.1, { NotificationCenter.default.post(name: .init("RenderInspectorTab"), object: "review") }),
            (1.5, { shot("6-review") }),
            (0.1, { NotificationCenter.default.post(name: .init("RenderInspectorTab"), object: "notes") }),
            (1.5, { shot("7-notes") }),
            (0.1, { lib.focusMode = true }),
            (1.5, { shot("5-focus"); exit(0) }),
        ]
        func next() {
            guard !steps.isEmpty else { return }
            let (delay, f) = steps.removeFirst()
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { f(); next() }
        }
        next()
        app.run()
    }
}
