import AppKit
import SwiftUI

/// Where an insertion came from. Decides how it is logged and how the text is tagged.
enum InsertSource: Equatable {
    case typed, pasted, citation, imported
    case internalCopy(NSAttributedString)
    case undo

    var origin: TextOrigin? {
        switch self {
        case .typed: return .typed
        case .pasted: return .pasted
        case .citation: return .citation
        case .imported: return .imported
        case .internalCopy, .undo: return nil
        }
    }
}

/// Text view that knows whether text arrived by typing, pasting, or the citation tool.
final class TrackingTextView: NSTextView {
    var pendingSource: InsertSource?
    private var internalClip: NSAttributedString?

    override func copy(_ sender: Any?) { captureClip(); super.copy(sender) }
    override func cut(_ sender: Any?) { captureClip(); super.cut(sender) }

    private func captureClip() {
        let r = selectedRange()
        if r.length > 0, let ts = textStorage { internalClip = ts.attributedSubstring(from: r) }
    }

    /// Decides whether pasteboard text is the writer's own text being moved, or outside text.
    func classify(_ pboard: NSPasteboard) -> InsertSource {
        let incoming = pboard.string(forType: .string) ?? ""
        guard !incoming.isEmpty else { return .pasted }
        if let clip = internalClip, clip.string == incoming {
            // Moving your own words around keeps their original origin.
            return .internalCopy(clip)
        }
        if let ts = textStorage {
            let r = (ts.string as NSString).range(of: incoming)
            if r.location != NSNotFound { return .internalCopy(ts.attributedSubstring(from: r)) }
        }
        return .pasted
    }

    private func withSource(_ pboard: NSPasteboard, _ body: () -> Void) {
        let previous = pendingSource
        if previous == nil { pendingSource = classify(pboard) }
        body()
        pendingSource = previous
    }

    override func paste(_ sender: Any?) { withSource(.general) { super.paste(sender) } }
    override func pasteAsPlainText(_ sender: Any?) { withSource(.general) { super.pasteAsPlainText(sender) } }
    override func pasteAsRichText(_ sender: Any?) { withSource(.general) { super.pasteAsRichText(sender) } }

    /// Outside text always arrives as plain text and takes on the formatting at the cursor.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    /// Width of the writing column; the rest of the view is the page margin.
    var columnWidth: CGFloat = 680

    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        // Fill the visible area so the page reaches the bottom of the window.
        if let visible = enclosingScrollView?.contentSize.height, size.height < visible { size.height = visible }
        super.setFrameSize(size)
        recentre()
    }

    func recentre() {
        let side = max(36, (frame.width - columnWidth) / 2)
        if abs(textContainerInset.width - side) > 0.5 {
            textContainerInset = NSSize(width: side, height: 44)
        }
    }

    static let ground = NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 0.13, alpha: 1) : NSColor(red: 0.965, green: 0.961, blue: 0.980, alpha: 1)
    }

    override func drawBackground(in rect: NSRect) {
        Self.ground.setFill()
        rect.fill()
        let side = textContainerInset.width
        let page = NSRect(x: max(8, side - 44), y: 14, width: min(bounds.width - 16, columnWidth + 88), height: max(bounds.height - 14, 400))
        NSColor.textBackgroundColor.setFill()
        let path = NSBezierPath(roundedRect: page, xRadius: 6, yRadius: 6)
        path.fill()
        NSColor.separatorColor.withAlphaComponent(0.5).setStroke()
        path.lineWidth = 1
        path.stroke()
    }

    /// Called for drag-and-drop and Services (and sometimes paste).
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        var ok = false
        withSource(pboard) { ok = super.readSelection(from: pboard, type: type) }
        return ok
    }
}

/// Logs every change, tags inserted characters with their origin, and keeps highlights fresh.
final class EditorCoordinator: NSObject, NSTextViewDelegate, NSTextStorageDelegate {
    let doc: EssayDocument
    weak var textView: TrackingTextView?
    var lastFontSize: CGFloat = 0
    var lastHighlight = false
    private var pending: (loc: Int, len: Int, src: InsertSource)?
    private var lastEdit: (loc: Int, len: Int, ins: String)?

    init(doc: EssayDocument) { self.doc = doc }

    func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString s: String?) -> Bool {
        guard let s = s else { return true }
        let tv = textView as? TrackingTextView
        let um = textView.undoManager
        let undoing = (um?.isUndoing ?? false) || (um?.isRedoing ?? false)
        if undoing, NSMaxRange(range) <= (textView.string as NSString).length,
           (textView.string as NSString).substring(with: range) == s {
            return true // undoing a formatting change: same text, nothing to log
        }
        let src: InsertSource = undoing ? .undo : (tv?.pendingSource ?? .typed)
        let kind: ProvEvent.Kind
        switch src {
        case .undo: kind = .undo
        case .pasted: kind = .paste
        case .internalCopy: kind = .move
        case .citation: kind = .citation
        case .imported: kind = .imported
        case .typed: kind = s.isEmpty ? .delete : (range.length > 0 ? .replace : .type)
        }
        doc.log.append(kind, loc: range.location, del: range.length, ins: s)
        pending = (range.location, (s as NSString).length, src)
        lastEdit = (range.location, (s as NSString).length, s)
        return true
    }

    func textStorage(_ ts: NSTextStorage, didProcessEditing mask: NSTextStorageEditActions, range: NSRange, changeInLength delta: Int) {
        guard mask.contains(.editedCharacters), let p = pending else { return }
        pending = nil
        guard p.len > 0, p.loc + p.len <= ts.length else { return }
        let r = NSRange(location: p.loc, length: p.len)
        switch p.src {
        case .undo:
            break // undo restores the original tags itself
        case .internalCopy(let clip):
            if clip.length == p.len {
                clip.enumerateAttribute(.essayOrigin, in: NSRange(location: 0, length: clip.length)) { v, sub, _ in
                    ts.addAttribute(.essayOrigin, value: (v as? String) ?? TextOrigin.typed.rawValue,
                                    range: NSRange(location: p.loc + sub.location, length: sub.length))
                }
                // Your own text keeps its bold / italic etc. when moved.
                for key in [NSAttributedString.Key.fmtBold, .fmtItalic, .fmtUnderline, .fmtStrike, .fmtHighlight] {
                    ts.removeAttribute(key, range: r)
                    clip.enumerateAttribute(key, in: NSRange(location: 0, length: clip.length)) { v, sub, _ in
                        if let v { ts.addAttribute(key, value: v, range: NSRange(location: p.loc + sub.location, length: sub.length)) }
                    }
                }
            } else {
                ts.addAttribute(.essayOrigin, value: TextOrigin.typed.rawValue, range: r)
            }
        default:
            ts.addAttribute(.essayOrigin, value: (p.src.origin ?? .typed).rawValue, range: r)
        }
    }

    func textDidChange(_ notification: Notification) {
        if let e = lastEdit { lastEdit = nil; afterEdit(e) }
        doc.textChanged()
        if doc.highlightOrigins { refreshHighlight() }
        updateFormatState()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        fixTypingAtEnd()
        updateFormatState()
        if let tv = textView {
            let r = tv.selectedRange()
            let n = r.length > 0 ? countWords((doc.storage.string as NSString).substring(with: r)) : 0
            if n != doc.selectionWords { doc.selectionWords = n }
        }
    }

    // MARK: Formatting

    private var size: CGFloat { lastFontSize > 0 ? lastFontSize : 17 }

    /// Keeps paragraph formatting consistent after typing, and gives Enter the behaviour people expect
    /// from Google Docs / Word (a heading is followed by normal text; Enter on an empty list item ends the list).
    private func afterEdit(_ e: (loc: Int, len: Int, ins: String)) {
        let ts = doc.storage
        guard ts.length > 0 else { return }
        let ns = ts.string as NSString
        ts.beginEditing()
        var resetTyping = false
        if e.ins == "\n", e.loc < ns.length {
            let prev = ns.paragraphRange(for: NSRange(location: e.loc, length: 0))
            let prevBlock = Formatting.block(ts.attributes(at: prev.location, effectiveRange: nil))
            let newStart = e.loc + 1
            let newPara: NSRange? = newStart < ns.length ? ns.paragraphRange(for: NSRange(location: newStart, length: 0)) : nil
            let newIsEmpty = newPara.map { ns.substring(with: $0).trimmingCharacters(in: .newlines).isEmpty } ?? true
            let prevIsEmpty = ns.substring(with: prev).trimmingCharacters(in: .newlines).isEmpty
            if prevBlock.isHeading && newIsEmpty {
                if let np = newPara { ts.removeAttribute(.fmtBlock, range: np) }
                resetTyping = true
            } else if prevBlock.isList && prevIsEmpty {
                ts.removeAttribute(.fmtBlock, range: prev)
                if let np = newPara { ts.removeAttribute(.fmtBlock, range: np) }
                resetTyping = true
            }
        }
        let full = Formatting.normalizeParagraphs(ts, around: NSRange(location: e.loc, length: e.len), inserted: NSRange(location: e.loc, length: e.len))
        Formatting.restyle(ts, range: full, size: size)
        ts.endEditing()
        if resetTyping { setTyping(block: .body) }
    }

    /// At the very end of the text after a newline, there is no character to take formatting from.
    private func fixTypingAtEnd() {
        guard let tv = textView else { return }
        let sel = tv.selectedRange()
        let ns = doc.storage.string as NSString
        guard sel.length == 0, sel.location == ns.length, sel.location > 0, ns.character(at: sel.location - 1) == 10 else { return }
        let prev = ns.paragraphRange(for: NSRange(location: sel.location - 1, length: 0))
        let blk = Formatting.block(doc.storage.attributes(at: prev.location, effectiveRange: nil))
        let isEmptyPrev = ns.substring(with: prev).trimmingCharacters(in: .newlines).isEmpty
        setTyping(block: blk.isHeading || (blk.isList && isEmptyPrev) ? .body : blk)
    }

    private func setTyping(block: BlockStyle? = nil, align: TextAlign? = nil, toggle: CharStyle? = nil) {
        guard let tv = textView else { return }
        var sem: [NSAttributedString.Key: Any] = [:]
        for k in Formatting.semanticKeys { if let v = tv.typingAttributes[k] { sem[k] = v } }
        if let b = block { if b == .body { sem[.fmtBlock] = nil } else { sem[.fmtBlock] = b.rawValue } }
        if let a = align { if a == .left { sem[.fmtAlign] = nil } else { sem[.fmtAlign] = a.rawValue } }
        if let c = toggle { sem[c.key] = Formatting.on(sem[c.key]) ? nil : true }
        var attrs = Formatting.displayAttributes(sem, size: size)
        for (k, v) in sem { attrs[k] = v }
        if let o = tv.typingAttributes[.essayOrigin] { attrs[.essayOrigin] = o }
        tv.typingAttributes = attrs
    }

    func updateFormatState() {
        guard let tv = textView else { return }
        let sel = tv.selectedRange()
        let st: FormatState
        if sel.length > 0, sel.location < doc.storage.length {
            var s = Formatting.state(doc.storage.attributes(at: sel.location, effectiveRange: nil))
            for c in CharStyle.allCases where s.has(c) && !all(c, in: sel) {
                switch c {
                case .bold: s.bold = false
                case .italic: s.italic = false
                case .underline: s.underline = false
                case .strike: s.strike = false
                case .highlight: s.highlight = false
                }
            }
            st = s
        } else {
            st = Formatting.state(tv.typingAttributes)
        }
        if doc.formatState != st { doc.formatState = st }
    }

    private func all(_ c: CharStyle, in r: NSRange) -> Bool {
        var yes = true
        doc.storage.enumerateAttribute(c.key, in: r) { v, _, stop in
            if !Formatting.on(v) { yes = false; stop.pointee = true }
        }
        return yes
    }

    /// Applies an attribute-only change through the text view so it can be undone.
    private func change(_ r: NSRange, _ body: (NSTextStorage) -> Void) {
        guard let tv = textView, r.length > 0, NSMaxRange(r) <= doc.storage.length else { return }
        guard tv.shouldChangeText(in: r, replacementString: nil) else { return }
        let ts = doc.storage
        ts.beginEditing()
        body(ts)
        Formatting.restyle(ts, range: r, size: size)
        ts.endEditing()
        tv.didChangeText()
        if doc.highlightOrigins { refreshHighlight() }
    }

    private var selectedParagraphs: NSRange {
        let ns = doc.storage.string as NSString
        guard let tv = textView, ns.length > 0 else { return NSRange(location: 0, length: 0) }
        let sel = tv.selectedRange()
        return ns.paragraphRange(for: NSRange(location: min(sel.location, ns.length), length: min(sel.length, ns.length - min(sel.location, ns.length))))
    }

    func toggle(_ c: CharStyle) {
        guard let tv = textView else { return }
        let sel = tv.selectedRange()
        if sel.length == 0 {
            setTyping(toggle: c)
        } else {
            let turnOff = all(c, in: sel)
            change(sel) { ts in
                if turnOff { ts.removeAttribute(c.key, range: sel) } else { ts.addAttribute(c.key, value: true, range: sel) }
            }
        }
        updateFormatState()
        tv.window?.makeFirstResponder(tv)
    }

    func setBlock(_ b: BlockStyle) {
        guard let tv = textView else { return }
        let target: BlockStyle = (b.isList || b == .quote) && doc.formatState.block == b ? .body : b
        let r = selectedParagraphs
        if r.length > 0 {
            change(r) { ts in
                if target == .body { ts.removeAttribute(.fmtBlock, range: r) } else { ts.addAttribute(.fmtBlock, value: target.rawValue, range: r) }
            }
        }
        if r.length == 0 || tv.selectedRange().location >= doc.storage.length { setTyping(block: target) }
        updateFormatState()
        tv.window?.makeFirstResponder(tv)
    }

    func setAlign(_ a: TextAlign) {
        guard let tv = textView else { return }
        let r = selectedParagraphs
        if r.length > 0 {
            change(r) { ts in
                if a == .left { ts.removeAttribute(.fmtAlign, range: r) } else { ts.addAttribute(.fmtAlign, value: a.rawValue, range: r) }
            }
        }
        if r.length == 0 || tv.selectedRange().location >= doc.storage.length { setTyping(align: a) }
        updateFormatState()
        tv.window?.makeFirstResponder(tv)
    }

    func clearFormatting() {
        guard let tv = textView else { return }
        let sel = tv.selectedRange()
        if sel.length > 0 {
            change(sel) { ts in for c in CharStyle.allCases { ts.removeAttribute(c.key, range: sel) } }
        } else {
            var sem = tv.typingAttributes
            for c in CharStyle.allCases { sem[c.key] = nil }
            tv.typingAttributes = sem
            setTyping()
        }
        updateFormatState()
        tv.window?.makeFirstResponder(tv)
    }

    /// Scrolls to and selects a range (used by the Outline tab).
    func reveal(_ r: NSRange, select: Bool = false) {
        guard let tv = textView, NSMaxRange(r) <= doc.storage.length else { return }
        tv.window?.makeFirstResponder(tv)
        tv.setSelectedRange(select ? r : NSRange(location: r.location, length: 0))
        tv.scrollRangeToVisible(r)
        tv.showFindIndicator(for: r)
    }

    func refreshHighlight() {
        guard let lm = textView?.layoutManager else { return }
        let full = NSRange(location: 0, length: doc.storage.length)
        lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: full)
        lastHighlight = doc.highlightOrigins
        guard doc.highlightOrigins else { return }
        doc.storage.enumerateAttribute(.essayOrigin, in: full) { v, r, _ in
            let o = TextOrigin(rawValue: v as? String ?? "") ?? .typed
            if o != .typed {
                lm.addTemporaryAttribute(.backgroundColor, value: o.color.withAlphaComponent(0.28), forCharacterRange: r)
            }
        }
    }

    func applyStyle(fontSize: CGFloat) {
        guard let tv = textView else { return }
        lastFontSize = fontSize
        tv.defaultParagraphStyle = Formatting.paragraphStyle(block: .body, align: .left, size: fontSize)
        tv.columnWidth = max(520, fontSize * 40)
        tv.recentre()
        if doc.storage.length > 0 {
            doc.storage.beginEditing()
            Formatting.restyle(doc.storage, range: NSRange(location: 0, length: doc.storage.length), size: fontSize)
            doc.storage.endEditing()
        }
        if doc.storage.length > 0 {
            let at = min(max(0, tv.selectedRange().location - 1), doc.storage.length - 1)
            let a = doc.storage.attributes(at: at, effectiveRange: nil)
            tv.typingAttributes = a
        } else {
            setTyping(block: .body)
        }
        fixTypingAtEnd()
        updateFormatState()
    }
}

struct TrackingEditor: NSViewRepresentable {
    @ObservedObject var doc: EssayDocument
    var fontSize: CGFloat

    func makeCoordinator() -> EditorCoordinator { EditorCoordinator(doc: doc) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = Self.makeTextView(doc: doc, coordinator: context.coordinator)
        context.coordinator.applyStyle(fontSize: fontSize)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = TrackingTextView.ground
        scroll.documentView = tv
        context.coordinator.refreshHighlight()
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    /// Builds a TextKit 1 text view that shares the document's text storage.
    static func makeTextView(doc: EssayDocument, coordinator: EditorCoordinator) -> TrackingTextView {
        let lm = ListLayoutManager()
        doc.storage.addLayoutManager(lm)
        let tc = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        tc.widthTracksTextView = true
        lm.addTextContainer(tc)
        let tv = TrackingTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: tc)
        tv.isRichText = true
        tv.usesFontPanel = false
        tv.usesRuler = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticTextReplacementEnabled = false
        EditorPrefs.apply(to: tv)
        tv.minSize = .zero
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = false
        tv.autoresizingMask = [.width]
        tv.textContainerInset = NSSize(width: 56, height: 44)
        tv.drawsBackground = true
        tv.backgroundColor = .textBackgroundColor
        tv.insertionPointColor = .controlAccentColor
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.delegate = coordinator
        doc.storage.delegate = coordinator
        coordinator.textView = tv
        doc.textView = tv
        doc.coordinator = coordinator
        return tv
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        if context.coordinator.lastFontSize != fontSize { context.coordinator.applyStyle(fontSize: fontSize) }
        if context.coordinator.lastHighlight != doc.highlightOrigins { context.coordinator.refreshHighlight() }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: EditorCoordinator) {
        if let lm = coordinator.textView?.layoutManager { coordinator.doc.storage.removeLayoutManager(lm) }
        if coordinator.doc.storage.delegate === coordinator { coordinator.doc.storage.delegate = nil }
        coordinator.doc.save()
    }
}
