import SwiftUI
import AppKit

// MARK: - Essay templates
//
// A template gives a new essay (optionally) its section headings, and puts a writing guide
// for each section in the essay's private Notes. Headings placed on the page are tagged as
// "imported" — they weren't typed by the student — so the authorship score stays honest.

struct EssayTemplate: Identifiable {
    struct Part {
        let heading: String
        let tip: String
    }
    let id: String
    let name: String
    let icon: String
    let blurb: String
    let headingsByDefault: Bool
    let parts: [Part]
    let tips: [String]

    var isBlank: Bool { parts.isEmpty }

    /// Plain text + formatting runs for the page when headings are added.
    func body() -> (text: String, runs: [FormatRun]) {
        guard !parts.isEmpty else { return ("", []) }
        var lines: [String] = []
        for p in parts { lines.append(p.heading); lines.append("") }
        let text = lines.joined(separator: "\n")
        var runs: [FormatRun] = []
        for (i, l) in lines.enumerated() {
            let n = (l as NSString).length + (i < lines.count - 1 ? 1 : 0)
            guard n > 0 else { continue }
            runs.append(FormatRun(n: n, k: l.isEmpty ? nil : BlockStyle.h1.rawValue))
        }
        return (text, runs)
    }

    /// The writing guide saved into notes.md.
    func guide() -> String {
        guard !parts.isEmpty else { return "" }
        var s = "\(name) — writing guide\n\n"
        for p in parts { s += "▸ \(p.heading)\n   \(p.tip)\n\n" }
        if !tips.isEmpty {
            s += "Tips\n"
            for t in tips { s += "• \(t)\n" }
        }
        return s
    }

    static let all: [EssayTemplate] = [
        EssayTemplate(id: "blank", name: "Blank", icon: "doc", blurb: "An empty page.", headingsByDefault: false, parts: [], tips: []),
        EssayTemplate(
            id: "argumentative", name: "Argumentative", icon: "scale.3d",
            blurb: "Take a position and defend it with evidence.", headingsByDefault: false,
            parts: [
                .init(heading: "Introduction", tip: "Hook the reader, give context, and end with a one-sentence thesis that states your position."),
                .init(heading: "Reason 1", tip: "Topic sentence → evidence (quote or data, cited) → explain how it supports the thesis."),
                .init(heading: "Reason 2", tip: "A second, different reason. Same pattern: claim, evidence, analysis."),
                .init(heading: "Reason 3", tip: "Your strongest reason often goes last."),
                .init(heading: "Counterargument", tip: "State the best opposing view fairly, then rebut it with evidence."),
                .init(heading: "Conclusion", tip: "Restate the thesis in new words, sum up the reasons, and say why it matters."),
            ],
            tips: ["Every quote needs an in-text citation.", "Avoid “I think” — state your claim directly.", "Use transitions between paragraphs."]),
        EssayTemplate(
            id: "five", name: "Five-paragraph", icon: "rectangle.split.3x1",
            blurb: "Classic intro, three body paragraphs, conclusion.", headingsByDefault: false,
            parts: [
                .init(heading: "Introduction", tip: "Hook, background, thesis listing your three main points."),
                .init(heading: "Body paragraph 1", tip: "First point: topic sentence, evidence, explanation, transition."),
                .init(heading: "Body paragraph 2", tip: "Second point, same structure."),
                .init(heading: "Body paragraph 3", tip: "Third point, same structure."),
                .init(heading: "Conclusion", tip: "Restate thesis, summarise the three points, end with a closing thought."),
            ],
            tips: ["Keep each body paragraph about one idea.", "Your thesis should preview the three points in order."]),
        EssayTemplate(
            id: "compare", name: "Compare & contrast", icon: "arrow.left.arrow.right",
            blurb: "Weigh two subjects side by side.", headingsByDefault: false,
            parts: [
                .init(heading: "Introduction", tip: "Introduce both subjects and a thesis about how they relate."),
                .init(heading: "Similarities", tip: "Point-by-point: what they share, with evidence for each."),
                .init(heading: "Differences", tip: "Point-by-point: where they differ and why that matters."),
                .init(heading: "Analysis", tip: "What does the comparison reveal that looking at one alone would not?"),
                .init(heading: "Conclusion", tip: "Return to the thesis and its significance."),
            ],
            tips: ["Use the same criteria for both subjects.", "Transitions: similarly, likewise, in contrast, whereas, however."]),
        EssayTemplate(
            id: "literary", name: "Literary analysis", icon: "book",
            blurb: "Interpret a text with close reading.", headingsByDefault: false,
            parts: [
                .init(heading: "Introduction", tip: "Title and author, a brief summary, and an interpretive thesis (not a plot fact)."),
                .init(heading: "Close reading 1", tip: "Quote a passage, cite the page, then analyse word choice, imagery or structure."),
                .init(heading: "Close reading 2", tip: "Another passage that develops the thesis further."),
                .init(heading: "Close reading 3", tip: "A passage that complicates or deepens the argument."),
                .init(heading: "Conclusion", tip: "What the reading shows about the work as a whole."),
            ],
            tips: ["Write about literature in the present tense.", "Analyse more than you summarise.", "MLA: (Author page), e.g. (Morrison 12)."]),
        EssayTemplate(
            id: "research", name: "Research paper", icon: "magnifyingglass",
            blurb: "Sections for a sourced research paper.", headingsByDefault: true,
            parts: [
                .init(heading: "Introduction", tip: "Topic, why it matters, research question, and thesis."),
                .init(heading: "Background", tip: "What the reader needs to know; key terms and history."),
                .init(heading: "Literature Review", tip: "What other researchers found — group sources by theme, not one by one."),
                .init(heading: "Discussion", tip: "Your argument, supported and cited."),
                .init(heading: "Conclusion", tip: "Answer the research question; limits and next steps."),
            ],
            tips: ["Add each source in the Sources tab as you go.", "Paraphrases need citations too, not just quotes."]),
        EssayTemplate(
            id: "lab", name: "Lab report", icon: "flask",
            blurb: "Purpose, method, results, analysis.", headingsByDefault: true,
            parts: [
                .init(heading: "Purpose", tip: "What question does the experiment answer?"),
                .init(heading: "Hypothesis", tip: "A testable prediction: If … then … because …"),
                .init(heading: "Materials and Methods", tip: "What you used and exactly what you did, in past tense."),
                .init(heading: "Results", tip: "Data and observations only — no interpretation yet."),
                .init(heading: "Analysis", tip: "What the results mean; sources of error."),
                .init(heading: "Conclusion", tip: "Was the hypothesis supported? What would you change?"),
            ],
            tips: ["Use past tense and precise units.", "Label every table and figure."]),
        EssayTemplate(
            id: "narrative", name: "Personal narrative", icon: "person.crop.circle",
            blurb: "A story from your life and what it meant.", headingsByDefault: false,
            parts: [
                .init(heading: "Opening scene", tip: "Start in the middle of a moment — sights, sounds, dialogue."),
                .init(heading: "Rising action", tip: "What happened, and what was at stake for you?"),
                .init(heading: "Turning point", tip: "The moment something changed."),
                .init(heading: "Reflection", tip: "What you learned or how you see things differently now."),
            ],
            tips: ["First person is expected here.", "Show, don't tell — use specific details."]),
    ]
}

// MARK: - Picker sheet

struct TemplatePicker: View {
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var selected = "blank"
    @State private var title = "Untitled Essay"
    @State private var headings = false

    private var template: EssayTemplate { EssayTemplate.all.first { $0.id == selected } ?? EssayTemplate.all[0] }
    private let cols = [GridItem(.adaptive(minimum: 150), spacing: 10)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New essay").font(Theme.serif(22, weight: .semibold))
            TextField("Title", text: $title).textFieldStyle(.roundedBorder).font(.title3)
            LazyVGrid(columns: cols, spacing: 10) {
                ForEach(EssayTemplate.all) { t in
                    Button {
                        selected = t.id
                        headings = t.headingsByDefault
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: t.icon).font(.title2).foregroundStyle(Theme.accent)
                            Text(t.name).font(.headline)
                            Text(t.blurb).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .stroke(selected == t.id ? Theme.accent : Theme.border, lineWidth: selected == t.id ? 2 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if !template.isBlank {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sections: " + template.parts.map(\.heading).joined(separator: " → "))
                        .font(.callout)
                    Toggle("Put the section headings on the page", isOn: $headings)
                    Text(headings
                         ? "Headings are marked as not typed by you (they're a few words, so your score barely changes). The full writing guide goes in the Notes tab."
                         : "The page starts empty. The section-by-section writing guide goes in the Notes tab.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Text("Saved in “\(library.folderName(library.currentFolder))”").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create") {
                    library.createEssay(title: title.trimmed.isEmpty ? "Untitled Essay" : title.trimmed, template: template, headings: headings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent).tint(Theme.accent)
            }
        }
        .padding(22)
        .frame(width: 660)
    }
}

extension Library {
    func createEssay(title: String, template: EssayTemplate, headings: Bool) {
        do {
            let u = try Self.makeEssay(in: currentFolder, title: title, template: template, headings: headings)
            page = .folder
            refreshEssays()
            selectedEssay = u
        } catch { Prompt.error("Couldn't create the essay", error) }
    }

    static func makeEssay(in folder: URL, title: String, template: EssayTemplate, headings: Bool) throws -> URL {
        let b: (text: String, runs: [FormatRun]) = headings ? template.body() : ("", [])
        let u = try EssayDocument.create(in: folder, title: title, text: b.text, origin: .imported)
        if !b.runs.isEmpty {
            try JSONEncoder().encode(b.runs).write(to: EssayDocument.formatURL(u), options: .atomic)
        }
        let g = template.guide()
        if !g.isEmpty { try g.write(to: EssayDocument.notesURL(u), atomically: true, encoding: .utf8) }
        return u
    }
}
