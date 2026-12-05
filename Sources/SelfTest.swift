import AppKit

/// `EssayStudio --selftest [outputDir]` exercises the core logic without the UI.
enum SelfTest {
    static var failures = 0

    static func check(_ ok: Bool, _ name: String) {
        print((ok ? "PASS " : "FAIL ") + name)
        if !ok { failures += 1 }
    }

    static func run() -> Bool {
        let args = CommandLine.arguments
        let base: URL
        if let i = args.firstIndex(of: "--selftest"), i + 1 < args.count {
            base = URL(fileURLWithPath: args[i + 1], isDirectory: true)
        } else {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("essaystudio-selftest")
        }
        try? FileManager.default.removeItem(at: base)
        let lib = base.appendingPathComponent("Library/English 101", isDirectory: true)
        let out = base.appendingPathComponent("exports", isDirectory: true)
        try? FileManager.default.createDirectory(at: lib, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        // --- Citations
        var book = Citation()
        book.type = .book
        book.authors = [Person(first: "Toni", last: "Morrison")]
        book.title = "Beloved"; book.publisher = "Alfred A. Knopf"; book.place = "New York"; book.year = "1987"
        var article = Citation()
        article.type = .journal
        article.authors = [Person(first: "Ana", last: "Lopez"), Person(first: "Ben J.", last: "Smith"), Person(first: "Cai", last: "Wong")]
        article.title = "Reading in the Digital Age"; article.containerTitle = "Journal of Literacy"
        article.volume = "12"; article.issue = "3"; article.pages = "45-67"; article.year = "2021"; article.doi = "10.1000/jl.2021.003"
        var web = Citation()
        web.type = .website
        web.authors = [Person(first: "", last: "World Health Organization")]
        web.title = "Mental Health of Adolescents"; web.containerTitle = "WHO"; web.year = "2024"; web.month = "10"; web.day = "10"
        web.url = "https://www.who.int/news-room/fact-sheets/detail/adolescent-mental-health"
        web.accessDate = CitationIO.parseISODate("2026-12-01")
        for s in CitationStyle.allCases {
            print("--- \(s.label)")
            for c in [book, article, web] { print("  " + CitationFormatter.entry(c, style: s).markdown) }
            print("  in-text: " + CitationFormatter.inText(article, style: s, page: "50", number: 2))
        }
        check(CitationFormatter.mla(book).plain == "Morrison, Toni. Beloved. Alfred A. Knopf, 1987.", "MLA book")
        check(CitationFormatter.mla(article).plain == "Lopez, Ana, et al. “Reading in the Digital Age.” Journal of Literacy, vol. 12, no. 3, 2021, pp. 45–67, https://doi.org/10.1000/jl.2021.003.", "MLA journal")
        check(CitationFormatter.apa(article).plain == "Lopez, A., Smith, B. J., & Wong, C. (2021). Reading in the Digital Age. Journal of Literacy, 12(3), 45–67. https://doi.org/10.1000/jl.2021.003", "APA journal")
        check(CitationFormatter.inText(article, style: .mla, page: "50", number: 1) == "(Lopez et al. 50)", "MLA in-text")
        check(CitationFormatter.inText(book, style: .apa, page: "", number: 1) == "(Morrison, 1987)", "APA in-text")

        let bib = CitationIO.bibtex([book, article, web])
        let back = CitationIO.parseBibTeX(bib)
        check(back.count == 3 && back[1].authors.count == 3 && back[1].volume == "12", "BibTeX round trip")
        let ris = CitationIO.ris([book, article, web])
        let back2 = CitationIO.parseRIS(ris)
        check(back2.count == 3 && back2[1].pages == "45–67" && back2[2].month == "10", "RIS round trip")
        let scholar = """
        @article{doe2019, title={Climate {Change} and Coastal Cities}, author={Doe, Jane and Roe, Richard}, journal={Nature Climate}, volume={9}, number={2}, pages={101--110}, year={2019}, publisher={Nature}}
        """
        let sc = CitationIO.parseAny(scholar)
        check(sc.count == 1 && sc[0].title == "Climate Change and Coastal Cities" && sc[0].pages == "101–110", "Google Scholar BibTeX paste")

        // --- Link metadata parsing (offline sample pages)
        let newsHTML = """
        <html><head><title>Why Sleep Matters for Teens | The Daily Planet</title>
        <meta property="og:title" content="Why Sleep Matters for Teens">
        <meta property="og:site_name" content="The Daily Planet">
        <meta name="author" content="By Lois Lane and Clark Kent">
        <meta property="article:published_time" content="2025-03-14T09:30:00Z">
        <script type="application/ld+json">{"@context":"https://schema.org","@type":"NewsArticle","headline":"Why Sleep Matters for Teens &amp; Adults","datePublished":"2025-03-14","author":[{"@type":"Person","name":"Lois Lane"},{"@type":"Person","name":"Clark Kent"}],"publisher":{"@type":"Organization","name":"The Daily Planet"}}</script>
        </head><body></body></html>
        """
        let news = CitationFetcher.parseHTML(newsHTML, url: URL(string: "https://www.dailyplanet.example/health/sleep?utm_source=x")!)
        print("news MLA: " + CitationFormatter.mla(news).markdown)
        check(news.type == .newspaper && news.authors.count == 2 && news.authors[1].last == "Kent", "link: news article authors/type")
        check(news.title == "Why Sleep Matters for Teens" && news.year == "2025" && news.month == "3" && news.day == "14", "link: title & date")
        check(news.containerTitle == "The Daily Planet" && !news.url.contains("utm_"), "link: site name & tracking removed")
        let journalHTML = """
        <meta name="citation_title" content="Sleep and Memory Consolidation">
        <meta name="citation_author" content="Walker, Matthew P.">
        <meta name="citation_author" content="Stickgold, Robert">
        <meta name="citation_journal_title" content="Neuron">
        <meta name="citation_volume" content="44"><meta name="citation_issue" content="1">
        <meta name="citation_firstpage" content="121"><meta name="citation_lastpage" content="133">
        <meta name="citation_publication_date" content="2004/09/30">
        <meta name="citation_doi" content="10.1016/j.neuron.2004.08.031">
        """
        let jr = CitationFetcher.parseHTML(journalHTML, url: URL(string: "https://www.cell.com/neuron/fulltext/S0896-6273(04)00540-2")!)
        print("journal MLA: " + CitationFormatter.mla(jr).markdown)
        check(jr.type == .journal && jr.authors.count == 2 && jr.pages == "121-133" && jr.doi == "10.1016/j.neuron.2004.08.031", "link: scholarly meta tags")
        check(CitationFetcher.extractDOI("https://doi.org/10.1038/nature12373") == "10.1038/nature12373", "link: DOI detection")

        // --- Older meta.json (before goals / status existed) still opens
        let legacy = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","title":"Old","created":"2026-01-01T00:00:00Z","modified":"2026-01-02T00:00:00Z","authorName":"A","instructor":"","course":"","dateLine":"","style":"apa","words":3,"origins":[]}"#
        let lm = try? FS.decoder.decode(EssayMeta.self, from: Data(legacy.utf8))
        check(lm?.title == "Old" && lm?.style == .apa && lm?.status == .draft && lm?.wordGoal == 0, "old meta.json decodes with new fields")

        // --- Writing with authorship tracking
        do {
            let url = try EssayDocument.create(in: lib, title: "Test Essay: Memory", citations: [book, article, web])
            let doc = try EssayDocument(url: url)
            let coord = EditorCoordinator(doc: doc)
            let tv = TrackingEditor.makeTextView(doc: doc, coordinator: coord)
            coord.applyStyle(fontSize: 16)
            let sentence = "Memory shapes who we are. Morrison shows this clearly.\nIn her novel the past returns again and again."
            for ch in sentence {
                tv.insertText(String(ch), replacementRange: tv.selectedRange())
                Thread.sleep(forTimeInterval: 0.002)
            }
            tv.deleteBackward(nil)
            tv.insertText(".", replacementRange: tv.selectedRange())
            let pb = NSPasteboard(name: NSPasteboard.Name("essaystudio-selftest-\(UUID().uuidString)"))
            pb.clearContents()
            pb.setString(" PASTED SENTENCE FROM ELSEWHERE.", forType: .string)
            tv.setSelectedRange(NSRange(location: doc.storage.length, length: 0))
            _ = tv.readSelection(from: pb, type: .string)
            tv.setSelectedRange(NSRange(location: 25, length: 0))
            doc.insertAtCursor(CitationFormatter.inText(book, style: .mla, page: "12", number: 1), source: .citation)
            var comp = doc.composition()
            print("composition:", comp.map { "\($0.key.rawValue)=\($0.value)" }.sorted().joined(separator: " "))
            check((comp[.pasted] ?? 0) == "PASTEDSENTENCEFROMELSEWHERE.".count, "paste detected and tagged")
            check((comp[.citation] ?? 0) == "(Morrison12)".count, "citation tagged separately")
            check((comp[.typed] ?? 0) > 60, "typed text tagged")

            // --- Formatting (Docs-style toolbar)
            tv.setSelectedRange(NSRange(location: 0, length: 6))
            coord.toggle(.bold)
            let f0 = doc.storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
            check(Formatting.on(doc.storage.attribute(.fmtBold, at: 0, effectiveRange: nil)) && f0?.fontDescriptor.symbolicTraits.contains(.bold) == true, "bold applied to selection")
            check(doc.formatState.bold, "toolbar shows bold for selection")
            tv.setSelectedRange(NSRange(location: 7, length: 6))
            coord.toggle(.italic)
            check(Formatting.on(doc.storage.attribute(.fmtItalic, at: 8, effectiveRange: nil)), "italic applied")
            let lenBefore = doc.storage.length
            tv.setSelectedRange(NSRange(location: lenBefore, length: 0))
            for t in ["\n", "Key points"] { tv.insertText(t, replacementRange: tv.selectedRange()) }
            coord.setBlock(.h1)
            for t in ["\n", "First idea"] { tv.insertText(t, replacementRange: tv.selectedRange()) }
            let ns = doc.storage.string as NSString
            let hLoc = ns.range(of: "Key points").location
            let pLoc = ns.range(of: "First idea").location
            check(Formatting.block(doc.storage.attributes(at: hLoc, effectiveRange: nil)) == .h1, "heading style applied")
            check(Formatting.block(doc.storage.attributes(at: pLoc, effectiveRange: nil)) == .body, "Enter after a heading returns to normal text")
            coord.setBlock(.bullet)
            for t in ["\n", "Second idea"] { tv.insertText(t, replacementRange: tv.selectedRange()) }
            let p2 = (doc.storage.string as NSString).range(of: "Second idea").location
            check(Formatting.block(doc.storage.attributes(at: p2, effectiveRange: nil)) == .bullet, "lists continue on Enter")
            tv.insertText("\n", replacementRange: tv.selectedRange())
            tv.insertText("\n", replacementRange: tv.selectedRange())
            tv.insertText("Back to prose.", replacementRange: tv.selectedRange())
            let p3 = (doc.storage.string as NSString).range(of: "Back to prose.").location
            check(Formatting.block(doc.storage.attributes(at: p3, effectiveRange: nil)) == .body, "Enter on an empty list item ends the list")
            check(Formatting.outline(doc.storage).map(\.text) == ["Key points"], "outline lists headings")
            comp = doc.composition()
            doc.save()
            print("text:", doc.storage.string)

            let reopened = try EssayDocument(url: url)
            check(reopened.composition() == comp, "origins persist after reopen")
            check(Formatting.on(reopened.storage.attribute(.fmtBold, at: 0, effectiveRange: nil)), "formatting persists after reopen")
            let rh = (reopened.storage.string as NSString).range(of: "Key points").location
            check(Formatting.block(reopened.storage.attributes(at: rh, effectiveRange: nil)) == .h1, "heading persists after reopen")
            check(FileManager.default.fileExists(atPath: EssayDocument.formatURL(url).path), "format.json written")
            let report = reopened.makeReport()
            check(report.chainValid, "hash chain valid")
            check(report.replayMatches, "replay reproduces text")
            check(report.pasteEvents == 1 && report.citationChars > 0, "report counts paste & citation")
            print("verdict:", report.verdict, "humanShare:", report.humanShare)

            // Exports
            let snap = reopened.snapshot()
            for f in EssayFormat.allCases {
                let dest = out.appendingPathComponent("essay.\(f.ext)")
                do {
                    try Exporter.exportEssay(snap, format: f, to: dest)
                    let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? Int) ?? 0
                    check(size > 200, "export \(f.ext) (\(size) bytes)")
                } catch { check(false, "export \(f.ext): \(error)") }
            }
            let md = (try? String(contentsOf: out.appendingPathComponent("essay.md"), encoding: .utf8)) ?? ""
            check(md.contains("**Memory**") && md.contains("## Key points") && md.contains("- First idea\n- Second idea"), "Markdown keeps bold, headings, lists")
            let html = (try? String(contentsOf: out.appendingPathComponent("essay.html"), encoding: .utf8)) ?? ""
            check(html.contains("<b>Memory</b>") && html.contains("<ul>") && html.contains("<i>"), "HTML keeps formatting")
            let unz = base.appendingPathComponent("docx-unzipped")
            try? FileManager.default.createDirectory(at: unz, withIntermediateDirectories: true)
            try? Exporter.unzip(out.appendingPathComponent("essay.docx"), to: unz)
            let xml = (try? String(contentsOf: unz.appendingPathComponent("word/document.xml"), encoding: .utf8)) ?? ""
            check(xml.contains("<w:b/>") && xml.contains("<w:i/>") && xml.contains("•"), "Word export keeps bold, italic, bullets")
            if let pdf = PDFKitCheck.pageCount(out.appendingPathComponent("essay.pdf")) {
                check(pdf >= 2, "PDF has Works Cited on its own page (\(pdf) pages)")
            }
            for f in BibFormat.allCases {
                let dest = out.appendingPathComponent("bibliography.\(f.ext)")
                try CitationIO.export(snap.citations, style: .mla, format: f).write(to: dest)
            }
            try Exporter.exportReport(snap, pdf: false, to: out.appendingPathComponent("report.html"))
            try Exporter.exportReport(snap, pdf: true, to: out.appendingPathComponent("report.pdf"))
            check(FileManager.default.fileExists(atPath: out.appendingPathComponent("report.pdf").path), "authorship report PDF")

            // Import round trip
            let imported = try Exporter.extractText(out.appendingPathComponent("essay.docx"))
            check(imported.contains("Memory shapes who we are"), "import .docx text")
            let pack = out.appendingPathComponent("pack.zip")
            try Exporter.zip(url, to: pack)
            let target = base.appendingPathComponent("Library/Restored", isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            let n = try Exporter.importPack(pack, into: target)
            let restored = FS.subdirs(target).first
            check(n == 1 && restored.map(FS.isEssay) == true, "essay pack export/import")
            if let r = restored, let d = try? EssayDocument(url: r) {
                check(d.makeReport().replayMatches, "restored essay still verifies")
            }

            // Tamper detection
            let logURL = EssayDocument.paths(url).log
            var lines = try String(contentsOf: logURL, encoding: .utf8).components(separatedBy: "\n")
            lines[3] = lines[3].replacingOccurrences(of: "\"ins\":\"m\"", with: "\"ins\":\"M\"")
            try lines.joined(separator: "\n").write(to: logURL, atomically: true, encoding: .utf8)
            let tampered = AuthorshipLog.verify(AuthorshipLog.parse(try Data(contentsOf: logURL)))
            check(!tampered.0, "tampering detected (broken at \(tampered.1 ?? -1))")
        } catch {
            check(false, "writing flow threw \(error)")
        }

        // --- Templates, notes, review, search
        do {
            let folder = base.appendingPathComponent("Library/Templates", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for t in EssayTemplate.all {
                let b = t.body()
                check(b.runs.reduce(0) { $0 + $1.n } == (b.text as NSString).length, "template \(t.id) runs cover text")
            }
            let lab = EssayTemplate.all.first { $0.id == "lab" }!
            let u = try Library.makeEssay(in: folder, title: "Lab 1", template: lab, headings: true)
            let d = try EssayDocument(url: u)
            let heads = Formatting.outline(d.storage).map(\.text)
            check(heads == lab.parts.map(\.heading), "template headings become Heading 1 (\(heads.count))")
            check(d.notes.contains("Hypothesis") && d.notes.contains("If … then"), "template guide saved in notes")
            check((d.composition()[.typed] ?? 0) == 0 && (d.composition()[.imported] ?? 0) > 0, "template headings not counted as typed")
            d.notes += "\nMy own note"
            d.save()
            check((try? String(contentsOf: EssayDocument.notesURL(u), encoding: .utf8))?.hasSuffix("My own note") == true, "notes saved to notes.md")
            check(try EssayDocument(url: u).notes.hasSuffix("My own note"), "notes reload")
            let arg = EssayTemplate.all.first { $0.id == "argumentative" }!
            let u2 = try Library.makeEssay(in: folder, title: "Arg", template: arg, headings: false)
            check(try EssayDocument(url: u2).storage.length == 0, "headings off leaves the page empty")

            var morrison = Citation(); morrison.type = .book; morrison.title = "Beloved"; morrison.year = "1987"
            morrison.authors = [Person(first: "Toni", last: "Morrison")]
            var unused = Citation(); unused.title = "Never Used"; unused.authors = [Person(first: "Ann", last: "Nobody")]
            let sample = NSAttributedString(string: """
            Memory is \"a ghost that returns again and again\" (Morrison 12). The house is \"full of a baby's venom and anger\" in every scene.
            Smith argues the opposite (Smith 40). It's very clear that the the novel was written in grief. I think you will agree.
            """)
            let issues = EssayReviewer.review(sample, citations: [morrison, unused], style: .mla)
            func has(_ k: ReviewKind) -> Int { issues.filter { $0.kind == k }.count }
            check(has(.uncitedQuote) == 1, "review: one quote missing a citation (\(has(.uncitedQuote)))")
            check(has(.unknownCitation) == 1, "review: (Smith 40) matches no source")
            check(has(.unusedSource) == 1, "review: unused source flagged")
            check(has(.doubled) == 1, "review: doubled word")
            check(has(.contraction) == 1, "review: contraction outside quotes only (\(has(.contraction)))")
            check(has(.passive) == 1, "review: passive voice")
            check(has(.informal) == 1, "review: informal word")
            check(has(.person) == 2, "review: first/second person (\(has(.person)))")
            check(EssayReviewer.review(sample, citations: [], style: .mla, disabled: Set(ReviewKind.allCases)).isEmpty, "review: checks can be turned off")

            let summaries = [EssaySummary(url: u, meta: EssayDocument.readMeta(u)!), EssaySummary(url: u2, meta: EssayDocument.readMeta(u2)!)]
            let hits = LibrarySearch.run("hypothesis", in: summaries)
            check(hits.count == 1 && hits[0].essay.url == u && hits[0].count == 1, "search finds text inside essays")
            check(LibrarySearch.run("own note", in: summaries).count == 1, "search finds text in notes")
            check(LibrarySearch.run("zzzz", in: summaries).isEmpty, "search: no false matches")
        } catch {
            check(false, "templates/review flow threw \(error)")
        }

        // --- Automatic backups
        do {
            let libRoot = base.appendingPathComponent("Library", isDirectory: true)
            let bdir = base.appendingPathComponent("Backups", isDirectory: true)
            // (the folder picker only returns folders that exist, so make it first)
            let inside = libRoot.appendingPathComponent("x", isDirectory: true)
            try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: inside) }
            check(BackupManager.problem(with: inside, library: libRoot) != nil, "backup folder inside library rejected")
            check(BackupManager.problem(with: base, library: libRoot) != nil, "backup folder containing library rejected")
            check(BackupManager.problem(with: bdir, library: libRoot) == nil, "separate backup folder accepted")
            let fp1 = BackupManager.fingerprint(libRoot)
            check(fp1 == BackupManager.fingerprint(libRoot), "fingerprint stable when nothing changed")
            let t0 = Date(timeIntervalSince1970: 1_800_000_000)
            for i in 0..<4 { _ = try BackupManager.writeBackup(of: libRoot, into: bdir, date: t0.addingTimeInterval(Double(i) * 300)) }
            var list = BackupManager.list(in: bdir)
            check(list.count == 4 && list.first?.date == t0.addingTimeInterval(900), "backups listed newest first (\(list.count))")
            check(list.allSatisfy { $0.size > 0 }, "backup zips are not empty")
            let hidden = (try? FileManager.default.contentsOfDirectory(atPath: bdir.path))?.filter { $0.hasPrefix(".partial") } ?? []
            check(hidden.isEmpty, "no partial files left behind")
            try "keep me".write(to: bdir.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
            BackupManager.prune(in: bdir, keep: 2)
            list = BackupManager.list(in: bdir)
            check(list.count == 2 && list.first?.date == t0.addingTimeInterval(900), "prune keeps newest 2")
            check(FileManager.default.fileExists(atPath: bdir.appendingPathComponent("notes.txt").path), "prune leaves other files alone")
            try "x".write(to: libRoot.appendingPathComponent("English 101/new.txt"), atomically: true, encoding: .utf8)
            check(fp1 != BackupManager.fingerprint(libRoot), "fingerprint changes after an edit")
            let target = base.appendingPathComponent("RestoreTest", isDirectory: true)
            try BackupManager.restore(zip: list[0].url, to: target)
            let restoredEssays = FileManager.default.enumerator(at: target, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter(FS.isEssay) ?? []
            check(FS.isDir(target.appendingPathComponent("English 101")) && !restoredEssays.isEmpty,
                  "restore brings back folders and essays (\(restoredEssays.count))")
        } catch {
            check(false, "backup flow threw \(error)")
        }

        print(failures == 0 ? "ALL TESTS PASSED" : "\(failures) FAILURE(S)")
        print("output: \(base.path)")
        return failures == 0
    }
}

import PDFKit
enum PDFKitCheck {
    static func pageCount(_ url: URL) -> Int? { PDFDocument(url: url)?.pageCount }
}
