# Essay Studio

A Mac app for writing essays. It formats citations (MLA, APA, Chicago, Harvard, IEEE) and records proof that you typed the essay yourself. Everything stays on your Mac: no account, no cloud.

![Writing window](docs/editor.png)

## Download

Download [`dist/Essay Studio.dmg`](dist/Essay%20Studio.dmg), open it and drag **Essay Studio** into Applications.
The app isn't notarized, so the first time you open it, right-click it and choose **Open**. It needs macOS 14 or later and runs on Apple silicon and Intel Macs.

## Features

**Writing**
- Docs-style toolbar: bold, italic, underline, strikethrough, highlight, headings, lists, block quotes, alignment, find & replace
- Templates: argumentative, five-paragraph, compare & contrast, literary analysis, research paper, lab report, personal narrative
- Focus mode, writing sprints with a timer, read aloud, word goals and due dates
- Dark mode (sidebar switch or ⌃⌘D)

**Citations**
- Paste a link or DOI to make a citation; only that one page is downloaded
- MLA 9, APA 7, Chicago 17, Harvard and IEEE; in-text citations and a Works Cited / References list
- Imports BibTeX, RIS and JSON; exports bibliographies

**Proof of authorship**
- Every edit goes into a SHA-256 hash-chained log, so the essay can be replayed keystroke by keystroke
- Shows the share of the essay typed by hand, with pasted and imported text tracked separately and citations not counted
- Exports an authorship report (HTML/PDF) and the raw log; anyone can check a log with **Verify Log**

**Review** (rule-based checks that run on your Mac, no AI)
- Quotes with no citation, citations that match no source, sources you never cite
- Long sentences, passive voice, contractions, informal words, first/second person

**Library, import and export**
- Real folders on disk; each essay is a folder of plain files (`essay.md`, `meta.json`, `citations.json`, `authorship-log.jsonl`, `notes.md`)
- Export to Word (.docx), PDF, RTF, ODT, HTML, Markdown and plain text; import .docx, .pdf, .rtf, .odt, .html, .md, .txt and .pages
- Automatic backups every 5–60 minutes as dated .zip files in a separate folder, with one-click restore
- Search across every essay

| Home | Review | Dark mode |
|---|---|---|
| ![Home](docs/home.png) | ![Review](docs/review-tab.png) | ![Dark](docs/dark-editor.png) |

## Build from source

You need Xcode command-line tools (Swift 5.9+). No Xcode project and no dependencies.

```bash
./build.sh                     # makes build/Essay Studio.app and dist/Essay Studio.dmg
"build/Essay Studio.app/Contents/MacOS/EssayStudio" --selftest   # runs the built-in tests
```

The source is SwiftUI + AppKit, in `Sources/`.
