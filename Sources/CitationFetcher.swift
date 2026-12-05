import Foundation

/// Builds a citation from a pasted link or DOI.
/// Goes online only when the user asks: it downloads the pasted page itself
/// (or the DOI record from doi.org) and reads the citation metadata in it.
enum CitationFetcher {
    struct LookupResult {
        var citation: Citation
        var notes: [String]
        var ok: Bool
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    // MARK: - Entry point

    static func lookup(_ raw: String) async -> LookupResult {
        let input = raw.trimmed
        if let doi = extractDOI(input) {
            do {
                var c = try await fromDOI(doi)
                if input.lowercased().hasPrefix("http"), !input.lowercased().contains("doi.org") { c.url = input }
                return LookupResult(citation: c, notes: missingNotes(c), ok: true)
            } catch {
                var c = Citation(); c.type = .journal; c.doi = doi
                return LookupResult(citation: c, notes: [error.localizedDescription], ok: false)
            }
        }
        guard let url = normalizeURL(input) else {
            return LookupResult(citation: Citation(authors: [Person()]), notes: ["That doesn't look like a web link or a DOI."], ok: false)
        }
        do {
            let (html, finalURL) = try await fetchHTML(url)
            var c = parseHTML(html, url: finalURL, original: url)
            if isYouTube(url), let o = try? await youTubeOEmbed(url) {
                if let t = o["title"] as? String, !t.isEmpty { c.title = t }
                if let a = o["author_name"] as? String, !a.isEmpty { c.authors = [Person(first: "", last: a)] }
                c.type = .video
                c.containerTitle = "YouTube"
            }
            // A scholarly page that exposes its DOI: the DOI record is usually more complete.
            if !c.doi.isEmpty, c.authors.isEmpty || c.containerTitle.isEmpty || c.year.isEmpty,
               var better = try? await fromDOI(c.doi) {
                better.url = c.url
                c = better
            }
            return LookupResult(citation: c, notes: missingNotes(c), ok: true)
        } catch {
            var c = Citation()
            c.type = .website
            c.url = cleanURL(url).absoluteString
            c.containerTitle = siteFromHost(url)
            c.accessDate = Date()
            return LookupResult(citation: c, notes: [error.localizedDescription + " Fill in the rest by hand."], ok: false)
        }
    }

    static func missingNotes(_ c: Citation) -> [String] {
        var n: [String] = []
        if c.title.trimmed.isEmpty { n.append("No title was found.") }
        if c.authors.isEmpty { n.append("No author was found. If the page really has none, that's fine; the citation starts with the title.") }
        if c.year.trimmed.isEmpty { n.append("No publication date was found.") }
        return n
    }

    // MARK: - Input handling

    static func extractDOI(_ s: String) -> String? {
        let lower = s.lowercased()
        let looksLikeDOI = lower.hasPrefix("10.") || lower.hasPrefix("doi:") || lower.contains("doi.org/")
        guard looksLikeDOI, let r = s.range(of: #"10\.\d{4,9}/[^\s"'<>]+"#, options: .regularExpression) else { return nil }
        var d = String(s[r])
        while let last = d.last, ".,;)".contains(last) { d.removeLast() }
        return d.removingPercentEncoding ?? d
    }

    static func normalizeURL(_ s: String) -> URL? {
        var t = s
        if !t.lowercased().hasPrefix("http://") && !t.lowercased().hasPrefix("https://") { t = "https://" + t }
        guard let u = URL(string: t), let host = u.host, host.contains(".") else { return nil }
        return u
    }

    /// Removes tracking parameters (utm_*, fbclid, …) from a URL.
    static func cleanURL(_ u: URL) -> URL {
        guard var comps = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        let tracking = ["fbclid", "gclid", "igshid", "mc_cid", "mc_eid", "ref_src", "smid", "si"]
        comps.queryItems = comps.queryItems?.filter { q in
            !q.name.lowercased().hasPrefix("utm_") && !tracking.contains(q.name.lowercased())
        }
        if comps.queryItems?.isEmpty == true { comps.queryItems = nil }
        comps.fragment = nil
        return comps.url ?? u
    }

    static func siteFromHost(_ u: URL) -> String {
        var h = u.host ?? ""
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    static func isYouTube(_ u: URL) -> Bool {
        let h = u.host?.lowercased() ?? ""
        return h.hasSuffix("youtube.com") || h == "youtu.be"
    }

    // MARK: - Network

    static func fetchHTML(_ url: URL) async throws -> (String, URL) {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw Failure(message: "Couldn't reach the site (\(error.localizedDescription)).") }
        guard let http = resp as? HTTPURLResponse else { throw Failure(message: "The site gave no usable answer.") }
        guard (200..<400).contains(http.statusCode) else {
            throw Failure(message: http.statusCode == 403 || http.statusCode == 401
                ? "The site blocked the automatic lookup (error \(http.statusCode))."
                : "The site answered with error \(http.statusCode).")
        }
        if http.mimeType == "application/pdf" {
            throw Failure(message: "That link is a PDF file, which has no citation details to read. If it has a DOI, paste the DOI instead.")
        }
        let slice = data.prefix(4_000_000)
        let html = String(data: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
        return (html, http.url ?? url)
    }

    static func youTubeOEmbed(_ url: URL) async throws -> [String: Any] {
        var comps = URLComponents(string: "https://www.youtube.com/oembed")!
        comps.queryItems = [URLQueryItem(name: "url", value: url.absoluteString), URLQueryItem(name: "format", value: "json")]
        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: req)
        return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Looks up a DOI's record (CSL-JSON) through doi.org.
    static func fromDOI(_ doi: String) async throws -> Citation {
        let bare = CitationFormatter.bareDOI(doi)
        let path = bare.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? bare
        guard let url = URL(string: "https://doi.org/" + path) else { throw Failure(message: "That DOI isn't valid.") }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("application/vnd.citationstyles.csl+json", forHTTPHeaderField: "Accept")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw Failure(message: "Couldn't reach doi.org (\(error.localizedDescription)).") }
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw Failure(message: "No record was found for DOI \(bare).")
        }
        return fromCSL(j, doi: bare)
    }

    static func fromCSL(_ j: [String: Any], doi: String) -> Citation {
        func str(_ k: String) -> String {
            if let s = j[k] as? String { return clean(stripTags(s)) }
            if let a = j[k] as? [String], let s = a.first { return clean(stripTags(s)) }
            if let n = j[k] as? NSNumber { return n.stringValue }
            return ""
        }
        func names(_ k: String) -> [Person] {
            ((j[k] as? [[String: Any]]) ?? []).compactMap { n in
                if let lit = n["literal"] as? String { return Person(first: "", last: lit) }
                let family = (n["family"] as? String) ?? ""
                let given = (n["given"] as? String) ?? ""
                return family.isEmpty && given.isEmpty ? nil : Person(first: given, last: family)
            }
        }
        var c = Citation()
        c.doi = doi
        let container = str("container-title")
        switch (j["type"] as? String) ?? "" {
        case "article-journal", "journal-article": c.type = .journal
        case "book", "monograph", "edited-book": c.type = .book
        case "chapter", "book-chapter", "paper-conference", "proceedings-article": c.type = .bookChapter
        case "article-newspaper": c.type = .newspaper
        case "article-magazine": c.type = .magazine
        case "webpage", "post-weblog", "post": c.type = .website
        default: c.type = container.isEmpty ? .other : .journal
        }
        c.title = str("title")
        c.containerTitle = container
        c.authors = Array(names("author").prefix(25))
        c.editors = names("editor").map(CitationFormatter.firstLast).joined(separator: " and ")
        c.publisher = str("publisher")
        c.place = str("publisher-place")
        c.volume = str("volume")
        c.issue = str("issue")
        c.pages = str("page")
        c.edition = str("edition")
        for key in ["issued", "published-print", "published-online", "created"] {
            if let d = j[key] as? [String: Any], let parts = (d["date-parts"] as? [[Any]])?.first, !parts.isEmpty {
                let nums = parts.compactMap { ($0 as? NSNumber)?.intValue ?? Int("\($0)") }
                if let y = nums.first { c.year = String(y) }
                if nums.count > 1 { c.month = String(nums[1]) }
                if nums.count > 2 && c.type != .journal { c.day = String(nums[2]) }
                break
            }
        }
        return c
    }

    // MARK: - HTML parsing

    static func parseHTML(_ html: String, url: URL, original: URL? = nil) -> Citation {
        let meta = metaTags(html)
        func m(_ keys: String...) -> String? {
            for k in keys { if let v = meta[k]?.first(where: { !$0.trimmed.isEmpty }) { return clean(v) } }
            return nil
        }
        func all(_ k: String) -> [String] { (meta[k] ?? []).map(clean).filter { !$0.isEmpty } }
        let ld = jsonLD(html)

        var c = Citation()
        let cleaned = cleanURL(original ?? url)
        let canonical = m("og:url").flatMap(URL.init(string:)).map(cleanURL)
        c.url = (canonical?.host == cleaned.host ? canonical : nil)?.absoluteString ?? cleaned.absoluteString
        let host = url.host?.lowercased() ?? ""
        let isWiki = host.hasSuffix("wikipedia.org")
        let site = isWiki ? "Wikipedia" : (m("og:site_name", "application-name", "citation_conference_title") ?? siteFromHost(url))

        // Scholarly (Highwire / Google Scholar tags)
        var typeKnown = false
        if let jt = m("citation_journal_title", "prism.publicationname") {
            c.type = .journal; c.containerTitle = jt; typeKnown = true
            c.volume = m("citation_volume", "prism.volume") ?? ""
            c.issue = m("citation_issue", "prism.number") ?? ""
            let fp = m("citation_firstpage", "prism.startingpage") ?? "", lp = m("citation_lastpage", "prism.endingpage") ?? ""
            c.pages = lp.isEmpty ? fp : "\(fp)-\(lp)"
        } else if let bt = m("citation_inbook_title", "citation_book_title") {
            c.type = .bookChapter; c.containerTitle = bt; typeKnown = true
        } else if m("citation_isbn") != nil, m("citation_title") != nil {
            c.type = .book; typeKnown = true
        }

        // Title
        var title = m("citation_title", "dc.title", "og:title") ?? ldString(ld, "headline") ?? m("twitter:title")
            ?? ldString(ld, "name") ?? titleTag(html) ?? ""
        title = stripSiteSuffix(title, site: site, host: host)
        c.title = title

        // Authors
        var people: [Person] = []
        let scholarly = all("citation_author")
        if !scholarly.isEmpty { people = scholarly.map(Person.parse) }
        else if !all("dc.creator").isEmpty { people = all("dc.creator").map(Person.parse) }
        else if let ldPeople = ldAuthorPeople(ld), !ldPeople.isEmpty { people = ldPeople }
        else if let a = m("author", "article:author", "parsely-author", "sailthru.author", "byl", "dc.contributor"),
                !a.lowercased().hasPrefix("http") { people = splitByline(a) }
        var seen = Set<String>()
        people = people.filter { p in
            let key = (p.first + " " + p.last).lowercased().trimmed
            guard !key.isEmpty, !p.last.lowercased().hasPrefix("http"), seen.insert(key).inserted else { return false }
            // A site listed as its own author is left out (MLA: don't repeat it); so are wiki "contributors".
            return key != site.lowercased() && !key.contains("contributors")
        }
        c.authors = Array(people.prefix(25))

        // Date
        let dateString = (isWiki ? ldString(ld, "dateModified") : nil) ?? m("citation_publication_date", "citation_date", "citation_online_date", "dc.date",
                           "dc.date.issued", "prism.publicationdate", "article:published_time", "datepublished")
            ?? ldString(ld, "datePublished") ?? m("date", "pubdate", "publish-date", "parsely-pub-date", "sailthru.date", "uploaddate")
            ?? timeTag(html) ?? ldString(ld, "dateCreated")
        if let ds = dateString, let (y, mo, d) = dateParts(ds) {
            c.year = y; c.month = mo; c.day = d
        }

        // Identifiers / publisher
        if let doi = m("citation_doi", "prism.doi", "dc.identifier", "bepress_citation_doi").flatMap(extractDOIOrBare) { c.doi = doi }
        let publisher = m("citation_publisher", "dc.publisher") ?? ldPublisher(ld) ?? ""

        if !typeKnown {
            let ldTypes = ldTypeNames(ld)
            if ldTypes.contains("videoobject") || ["youtube.com", "youtu.be", "vimeo.com", "dailymotion.com", "tiktok.com"].contains(where: { host.hasSuffix($0) }) || m("og:type")?.hasPrefix("video") == true {
                c.type = .video
            } else if ldTypes.contains("newsarticle") || ldTypes.contains("reportagenewsarticle") {
                c.type = .newspaper
            } else if ldTypes.contains("book") || m("og:type") == "book" {
                c.type = .book
            } else if ldTypes.contains("scholarlyarticle") {
                c.type = .journal
            } else {
                c.type = .website
            }
            if c.type != .book { c.containerTitle = site }
            c.accessDate = Date()
        }
        if c.type == .journal { c.day = "" }
        if c.type == .book || c.type == .bookChapter || c.type == .website || c.type == .other {
            if publisher.lowercased() != c.containerTitle.lowercased() { c.publisher = publisher }
        }
        return c
    }

    // MARK: Parsing helpers

    static func metaTags(_ html: String) -> [String: [String]] {
        var out: [String: [String]] = [:]
        let ns = html as NSString
        guard let tagRx = try? NSRegularExpression(pattern: #"<meta\b[^>]*>"#, options: [.caseInsensitive]),
              let attrRx = try? NSRegularExpression(pattern: #"([a-zA-Z_:.\-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>"']+))"#) else { return out }
        for match in tagRx.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let tag = ns.substring(with: match.range) as NSString
            var attrs: [String: String] = [:]
            for a in attrRx.matches(in: tag as String, range: NSRange(location: 0, length: tag.length)) {
                let name = tag.substring(with: a.range(at: 1)).lowercased()
                var value = ""
                for g in 2...4 where a.range(at: g).location != NSNotFound { value = tag.substring(with: a.range(at: g)); break }
                attrs[name] = value
            }
            guard let content = attrs["content"] else { continue }
            for keyAttr in ["name", "property", "itemprop"] {
                if let k = attrs[keyAttr]?.lowercased(), !k.isEmpty { out[k, default: []].append(content) }
            }
        }
        return out
    }

    static func titleTag(_ html: String) -> String? {
        guard let r = html.range(of: #"<title[^>]*>([\s\S]*?)</title>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let t = clean(stripTags(String(html[r])))
        return t.isEmpty ? nil : t
    }

    static func timeTag(_ html: String) -> String? {
        guard let r = html.range(of: #"<time[^>]*datetime\s*=\s*["']([^"']+)["']"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let tag = String(html[r])
        guard let q = tag.range(of: #"datetime\s*=\s*["']"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        return String(tag[q.upperBound...].dropLast())
    }

    /// The best schema.org object on the page (article-like first).
    static func jsonLD(_ html: String) -> [String: Any]? {
        guard let rx = try? NSRegularExpression(pattern: #"<script[^>]*application/ld\+json[^>]*>([\s\S]*?)</script>"#, options: [.caseInsensitive]) else { return nil }
        let ns = html as NSString
        var objects: [[String: Any]] = []
        func collect(_ any: Any) {
            if let arr = any as? [Any] { arr.forEach(collect) }
            else if let d = any as? [String: Any] {
                if let g = d["@graph"] { collect(g) }
                objects.append(d)
            }
        }
        for m in rx.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let body = ns.substring(with: m.range(at: 1)).trimmed
            if let data = body.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: data) { collect(j) }
        }
        let preferred = ["newsarticle", "reportagenewsarticle", "article", "blogposting", "scholarlyarticle", "videoobject",
                         "book", "report", "techarticle", "analysisnewsarticle", "opinionnewsarticle", "webpage"]
        for p in preferred {
            if let o = objects.first(where: { ldTypeNames($0).contains(p) }) { return o }
        }
        return nil
    }

    static func ldTypeNames(_ o: [String: Any]?) -> [String] {
        guard let t = o?["@type"] else { return [] }
        if let s = t as? String { return [s.lowercased()] }
        return ((t as? [String]) ?? []).map { $0.lowercased() }
    }

    static func ldString(_ o: [String: Any]?, _ key: String) -> String? {
        guard let v = o?[key] else { return nil }
        if let s = v as? String { let c = clean(s); return c.isEmpty ? nil : c }
        if let a = v as? [String], let s = a.first { return clean(s) }
        return nil
    }

    /// Authors from schema.org data: people are split into first/last, organizations kept whole.
    static func ldAuthorPeople(_ o: [String: Any]?) -> [Person]? {
        guard let v = o?["author"] ?? o?["creator"] else { return nil }
        func people(_ x: Any) -> [Person] {
            if let s = x as? String { return splitByline(clean(s)) }
            guard let d = x as? [String: Any], let n = d["name"] as? String else { return [] }
            let name = clean(n)
            let isOrg = ldTypeNames(d).contains { $0.contains("organization") }
            return isOrg ? [Person(first: "", last: name)] : splitByline(name)
        }
        if let arr = v as? [Any] { return arr.flatMap(people) }
        return people(v)
    }

    static func ldAuthors(_ o: [String: Any]?) -> [String]? {
        guard let v = o?["author"] ?? o?["creator"] else { return nil }
        func name(_ x: Any) -> String? {
            if let s = x as? String { return s }
            if let d = x as? [String: Any] { return d["name"] as? String }
            return nil
        }
        if let arr = v as? [Any] { return arr.compactMap(name).map(clean).filter { !$0.isEmpty } }
        return name(v).map { [clean($0)] }
    }

    static func ldPublisher(_ o: [String: Any]?) -> String? {
        guard let p = o?["publisher"] else { return nil }
        if let d = p as? [String: Any], let n = d["name"] as? String { return clean(n) }
        if let a = p as? [[String: Any]], let n = a.first?["name"] as? String { return clean(n) }
        if let s = p as? String { return clean(s) }
        return nil
    }

    /// "By Jane Doe and John Roe" → two people. "Doe, Jane" stays one person.
    static func splitByline(_ s: String) -> [Person] {
        var t = s.trimmed
        if t.lowercased().hasPrefix("by ") { t = String(t.dropFirst(3)) }
        var pieces: [String] = []
        for part in t.components(separatedBy: " and ").flatMap({ $0.components(separatedBy: " & ") }) {
            let p = part.trimmed
            if let comma = p.firstIndex(of: ","), String(p[p.index(after: comma)...]).trimmed.contains(" ") {
                pieces += p.components(separatedBy: ",").map(\.trimmed)
            } else {
                pieces.append(p)
            }
        }
        return pieces.filter { !$0.isEmpty }.map(Person.parse)
    }

    /// "Article Title | Site Name" → "Article Title" when the tail names the site.
    static func stripSiteSuffix(_ title: String, site: String, host: String = "") -> String {
        var t = title
        let labels = host.split(separator: ".").map(String.init)
        let mainLabel = labels.count >= 2 ? labels[labels.count - 2] : (labels.first ?? "")
        for sep in [" | ", " - ", " – ", " — ", " :: ", " · "] {
            if let r = t.range(of: sep, options: .backwards) {
                let tail = t[r.upperBound...].lowercased().trimmingCharacters(in: .whitespaces)
                let s = site.lowercased()
                let matchesSite = !s.isEmpty && (tail.contains(s) || s.contains(tail))
                let matchesHost = mainLabel.count >= 3 && tail.replacingOccurrences(of: " ", with: "").contains(mainLabel)
                if (matchesSite || matchesHost) && !String(t[..<r.lowerBound]).trimmed.isEmpty {
                    t = String(t[..<r.lowerBound])
                }
            }
        }
        return t.trimmed
    }

    static func extractDOIOrBare(_ s: String) -> String? {
        if let d = extractDOI(s) { return d }
        let t = s.trimmed
        return t.hasPrefix("10.") ? t : nil
    }

    static func dateParts(_ s: String) -> (String, String, String)? {
        let t = s.trimmed
        if let r = t.range(of: #"^(\d{4})(?:[-/.](\d{1,2}))?(?:[-/.](\d{1,2}))?"#, options: .regularExpression) {
            let parts = t[r].split(whereSeparator: { "-/.".contains($0) }).map(String.init)
            let y = parts[0]
            let m = parts.count > 1 ? String(Int(parts[1]) ?? 0) : ""
            let d = parts.count > 2 ? String(Int(parts[2]) ?? 0) : ""
            return (y, m == "0" ? "" : m, d == "0" ? "" : d)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["MMMM d, yyyy", "MMM d, yyyy", "MMM. d, yyyy", "d MMMM yyyy", "d MMM yyyy", "EEE, dd MMM yyyy HH:mm:ss Z", "EEEE, MMMM d, yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: t) {
                let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d)
                return (String(c.year!), String(c.month!), String(c.day!))
            }
        }
        if let r = t.range(of: #"\b(19|20)\d{2}\b"#, options: .regularExpression) { return (String(t[r]), "", "") }
        return nil
    }

    static func stripTags(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    static func clean(_ s: String) -> String {
        decodeEntities(s).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmed
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var t = s
        let named: [String: String] = [
            "&quot;": "\"", "&apos;": "'", "&#39;": "'", "&nbsp;": " ", "&ndash;": "–", "&mdash;": "—",
            "&rsquo;": "’", "&lsquo;": "‘", "&rdquo;": "”", "&ldquo;": "“", "&hellip;": "…", "&lt;": "<", "&gt;": ">",
            "&eacute;": "é", "&egrave;": "è", "&aacute;": "á", "&oacute;": "ó", "&uuml;": "ü", "&ouml;": "ö", "&auml;": "ä",
            "&ntilde;": "ñ", "&ccedil;": "ç", "&copy;": "©", "&reg;": "®", "&trade;": "™",
        ]
        for (k, v) in named { t = t.replacingOccurrences(of: k, with: v) }
        if let rx = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]+);"#) {
            let ns = t as NSString
            var result = ""
            var last = 0
            for m in rx.matches(in: t, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = ns.substring(with: m.range(at: 1)) == "x"
                let num = ns.substring(with: m.range(at: 2))
                if let v = UInt32(num, radix: hex ? 16 : 10), let u = UnicodeScalar(v) { result.append(Character(u)) }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            t = result
        }
        return t.replacingOccurrences(of: "&amp;", with: "&")
    }
}
