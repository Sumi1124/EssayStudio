import Foundation
import AppKit
import CryptoKit

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

func sha256Hex(_ s: String) -> String {
    SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
}

extension NSAttributedString.Key {
    /// Records where each character came from (typed / pasted / imported / citation).
    static let essayOrigin = NSAttributedString.Key("com.local.essaystudio.origin")
}

// MARK: - Text origin

enum TextOrigin: String, Codable, CaseIterable, Identifiable {
    case typed, pasted, imported, citation
    var id: String { rawValue }
    var label: String {
        switch self {
        case .typed: return "Typed by hand"
        case .pasted: return "Pasted"
        case .imported: return "Imported"
        case .citation: return "Citations"
        }
    }
    var color: NSColor {
        switch self {
        case .typed: return .systemGreen
        case .pasted: return .systemOrange
        case .imported: return .systemPurple
        case .citation: return .systemBlue
        }
    }
    var hex: String {
        switch self {
        case .typed: return "#34c759"
        case .pasted: return "#ff9500"
        case .imported: return "#af52de"
        case .citation: return "#007aff"
        }
    }
}

struct OriginRun: Codable, Equatable {
    var o: TextOrigin
    var n: Int
}

// MARK: - Citation model

enum CitationStyle: String, Codable, CaseIterable, Identifiable {
    case mla, apa, chicago, harvard, ieee
    var id: String { rawValue }
    var label: String {
        switch self {
        case .mla: return "MLA 9"
        case .apa: return "APA 7"
        case .chicago: return "Chicago 17"
        case .harvard: return "Harvard"
        case .ieee: return "IEEE"
        }
    }
    var bibliographyHeading: String {
        switch self {
        case .mla: return "Works Cited"
        case .apa: return "References"
        case .chicago: return "Bibliography"
        case .harvard: return "Reference List"
        case .ieee: return "References"
        }
    }
}

enum SourceType: String, Codable, CaseIterable, Identifiable {
    case book, bookChapter, journal, website, newspaper, magazine, video, interview, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .book: return "Book"
        case .bookChapter: return "Chapter in a book"
        case .journal: return "Journal article"
        case .website: return "Web page"
        case .newspaper: return "Newspaper article"
        case .magazine: return "Magazine article"
        case .video: return "Video / film"
        case .interview: return "Interview"
        case .other: return "Other"
        }
    }
    var icon: String {
        switch self {
        case .book, .bookChapter: return "book.closed"
        case .journal: return "doc.text"
        case .website: return "globe"
        case .newspaper, .magazine: return "newspaper"
        case .video: return "play.rectangle"
        case .interview: return "person.wave.2"
        case .other: return "doc"
        }
    }
    var containerLabel: String? {
        switch self {
        case .journal: return "Journal name"
        case .website: return "Website name"
        case .newspaper: return "Newspaper name"
        case .magazine: return "Magazine name"
        case .bookChapter: return "Book title"
        case .video: return "Platform / site (e.g. YouTube)"
        case .other: return "Container (optional)"
        case .book, .interview: return nil
        }
    }
}

struct Person: Codable, Hashable, Identifiable {
    var id = UUID()
    var first = ""
    var last = ""
    var isEmpty: Bool { first.trimmed.isEmpty && last.trimmed.isEmpty }

    /// Parses "Last, First" or "First Middle Last".
    static func parse(_ raw: String) -> Person {
        let t = raw.trimmed
        if let comma = t.firstIndex(of: ",") {
            return Person(first: String(t[t.index(after: comma)...]).trimmed, last: String(t[..<comma]).trimmed)
        }
        let parts = t.split(separator: " ")
        if parts.count <= 1 { return Person(first: "", last: t) }
        return Person(first: parts.dropLast().joined(separator: " "), last: String(parts.last!))
    }
}

struct Citation: Codable, Identifiable, Hashable {
    var id = UUID()
    var type: SourceType = .book
    var authors: [Person] = []
    var title = ""
    var containerTitle = ""
    var publisher = ""
    var place = ""
    var editors = ""
    var edition = ""
    var volume = ""
    var issue = ""
    var pages = ""
    var year = ""
    var month = ""
    var day = ""
    var url = ""
    var doi = ""
    var accessDate: Date? = nil
    var note = ""
    var created = Date()
}

// MARK: - Essay metadata

struct EssayMeta: Codable {
    var id = UUID()
    var title: String
    var created = Date()
    var modified = Date()
    var authorName = ""
    var instructor = ""
    var course = ""
    var dateLine = ""
    var style: CitationStyle = .mla
    var words = 0
    var origins: [OriginRun] = []
    var wordGoal = 0
    var dueDate: Date? = nil
    var status: EssayStatus = .draft
    /// Words written per day ("yyyy-MM-dd" -> net words added that day).
    var daily: [String: Int] = [:]

    init(title: String) { self.title = title }

    enum CodingKeys: String, CodingKey {
        case id, title, created, modified, authorName, instructor, course, dateLine, style, words, origins
        case wordGoal, dueDate, status, daily
    }

    // Every field is optional on decode so older meta.json files still open.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        title = (try? c.decode(String.self, forKey: .title)) ?? "Untitled"
        created = (try? c.decode(Date.self, forKey: .created)) ?? Date()
        modified = (try? c.decode(Date.self, forKey: .modified)) ?? created
        authorName = (try? c.decode(String.self, forKey: .authorName)) ?? ""
        instructor = (try? c.decode(String.self, forKey: .instructor)) ?? ""
        course = (try? c.decode(String.self, forKey: .course)) ?? ""
        dateLine = (try? c.decode(String.self, forKey: .dateLine)) ?? ""
        style = (try? c.decode(CitationStyle.self, forKey: .style)) ?? .mla
        words = (try? c.decode(Int.self, forKey: .words)) ?? 0
        origins = (try? c.decode([OriginRun].self, forKey: .origins)) ?? []
        wordGoal = (try? c.decode(Int.self, forKey: .wordGoal)) ?? 0
        dueDate = try? c.decode(Date.self, forKey: .dueDate)
        status = (try? c.decode(EssayStatus.self, forKey: .status)) ?? .draft
        daily = (try? c.decode([String: Int].self, forKey: .daily)) ?? [:]
    }

    static func dayKey(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}

enum EssayStatus: String, Codable, CaseIterable, Identifiable {
    case idea, draft, revising, final
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// A value copy of an essay, used for exporting and reports.
struct EssaySnapshot {
    var meta: EssayMeta
    var text: String
    var citations: [Citation]
    var composition: [TextOrigin: Int]
    var events: [ProvEvent]
    /// The essay text carrying formatting attributes (bold, headings, lists…), if any.
    var rich: NSAttributedString? = nil
}

// MARK: - Authorship log (tamper-evident hash chain)

struct ProvEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case open, type, delete, replace, paste, move, citation, imported = "import", undo
    }
    var seq: Int
    var t: Double
    var kind: Kind
    var loc: Int
    var del: Int
    var ins: String
    var hash: String

    var date: Date { Date(timeIntervalSince1970: t) }
    var isEdit: Bool { kind != .open }
}

final class AuthorshipLog {
    static let genesis = String(repeating: "0", count: 64)
    let url: URL
    private(set) var events: [ProvEvent] = []
    private var flushedCount = 0
    var head: String { events.last?.hash ?? Self.genesis }

    init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url) { events = Self.parse(data) }
        flushedCount = events.count
    }

    @discardableResult
    func append(_ kind: ProvEvent.Kind, loc: Int = 0, del: Int = 0, ins: String = "") -> ProvEvent {
        let seq = events.count
        let t = (Date().timeIntervalSince1970 * 1000).rounded() / 1000
        let h = Self.hash(prev: head, seq: seq, t: t, kind: kind, loc: loc, del: del, ins: ins)
        let e = ProvEvent(seq: seq, t: t, kind: kind, loc: loc, del: del, ins: ins, hash: h)
        events.append(e)
        return e
    }

    func flush() {
        guard flushedCount < events.count else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var chunk = Data()
        for e in events[flushedCount...] {
            if let d = try? enc.encode(e) { chunk.append(d); chunk.append(0x0A) }
        }
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { fm.createFile(atPath: url.path, contents: nil) }
        if let fh = try? FileHandle(forWritingTo: url) {
            defer { try? fh.close() }
            _ = try? fh.seekToEnd()
            try? fh.write(contentsOf: chunk)
            flushedCount = events.count
        }
    }

    static func parse(_ data: Data) -> [ProvEvent] {
        let dec = JSONDecoder()
        var out: [ProvEvent] = []
        for line in data.split(separator: 0x0A) where !line.isEmpty {
            if let e = try? dec.decode(ProvEvent.self, from: Data(line)) { out.append(e) }
        }
        return out
    }

    static func hash(prev: String, seq: Int, t: Double, kind: ProvEvent.Kind, loc: Int, del: Int, ins: String) -> String {
        sha256Hex("\(prev)|\(seq)|\(String(format: "%.3f", t))|\(kind.rawValue)|\(loc)|\(del)|\(ins)")
    }

    /// Returns (valid, index of first bad event).
    static func verify(_ events: [ProvEvent]) -> (Bool, Int?) {
        var prev = genesis
        for (i, e) in events.enumerated() {
            let h = hash(prev: prev, seq: e.seq, t: e.t, kind: e.kind, loc: e.loc, del: e.del, ins: e.ins)
            if e.seq != i || e.hash != h { return (false, i) }
            prev = e.hash
        }
        return (true, nil)
    }

    /// Re-applies every recorded edit to rebuild the text. Returns (text, allEditsApplied).
    static func replay<S: Sequence>(_ events: S, onto start: String = "") -> (String, Bool) where S.Element == ProvEvent {
        let s = NSMutableString(string: start)
        var ok = true
        for e in events where e.isEdit {
            guard e.loc >= 0, e.del >= 0, e.loc + e.del <= s.length else { ok = false; continue }
            s.replaceCharacters(in: NSRange(location: e.loc, length: e.del), with: e.ins)
        }
        return (s as String, ok)
    }
}
