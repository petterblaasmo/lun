import Foundation

// EasyList's and EasyPrivacy's rules, turned into the ones WebKit enforces
// itself (FilterLists.swift gives them to Shield). Plain text in, JSON out:
// nothing here reads a file, asks the network or knows a page.
//
// What became of each rule was decided by how WebKit works (its
// Source/WebCore/contentextensions), and by timing it:
//
// - Every rule's address goes into one big state machine, so a hundred
//   thousand hosts cost a request next to nothing. A rule for every address
//   (`.*`) with a condition of its own is instead looked at again for every
//   request, so a site's own hiding rules name the site as the address of the
//   document, not as a condition. Ten thousand conditions were the slow shape.
// - "||host^" gets a short pattern. A long one, exact about names and
//   passwords in an address, compiles and matches many times slower, which
//   Search found out (#2083); only exceptions keep it, so that none lets
//   `allowed:x@tracker` through.
// - An exception undoes the rules before it in its own list only, so each
//   part that blocks carries all of them.
// - A block for no kind in particular means what a page loads, never the
//   page: without a rule of its own to say so, WebKit would refuse the page
//   itself, and a link to a tracker's own site would lead nowhere.
//
// The reading of a filter began as Search's FilterRules (driceroland/Search,
// MIT, #1747, #2083 and #2097); what it became is different enough that a
// fix there has to be read, not merged.
enum FilterRules {
    /// Part of what a compiled list is known by: raise it when the same text
    /// comes out as other rules, and every Mac compiles again, once.
    static let version = 1

    /// WebKit refuses a list of more rules than this.
    static let limit = 150_000

    /// Why a rule isn't used. Counted, so a list that starts to use something
    /// new is seen in a test rather than missed quietly.
    enum Skipped: String, CaseIterable {
        /// Finds an element by its words or its looks: needs a script.
        case procedural
        /// Changes a page's styles or runs a script in it.
        case snippet
        /// Answers a request with something else.
        case substitute
        /// Adds a rule to the page's own security policy.
        case policy
        /// Another option WebKit has nothing for.
        case option
        /// For some sites, but not for a part of one of them.
        case mixedSites
        /// A regular expression outside what WebKit reads.
        case expression
        /// An address, a selector or a site that can't be right.
        case malformed
    }

    struct Report: Equatable {
        /// Lines read that are a rule at all.
        var rules = 0
        var blocks = 0
        var pages = 0
        var exceptions = 0
        var hiding = 0
        var hidingExceptions = 0
        var skipped: [Skipped: Int] = [:]

        var used: Int { blocks + pages + exceptions + hiding + hidingExceptions }
        var left: Int { skipped.values.reduce(0, +) }
    }

    /// One list for WebKit: its JSON, and how many rules are in it.
    struct Part {
        let json: String
        let count: Int
    }

    struct Converted {
        /// What blocks requests, in as many parts as asked for, then what
        /// hides elements.
        let parts: [Part]
        let report: Report
    }

    /// Lun's own rules, in WebKit's form.
    struct Own {
        /// Ones the lists' exceptions may undo.
        var first: [[String: Any]] = []
        /// Ones with the last word, in every part.
        var last: [[String: Any]] = []
    }

    /// The text of the lists, in order, as WebKit's rules.
    /// `blocksPerPart`: how many blocks go in one part, without the
    /// exceptions each repeats. Nil as many as WebKit takes.
    static func convert(_ texts: [String], own: Own = Own(), blocksPerPart: Int? = nil) -> Converted {
        var reading = Reading()
        // Room at once for what the blocks come to. Grown into, it leaves as
        // much again behind it, which macOS is slow to take back.
        reading.blocks.bytes.reserveCapacity(texts.reduce(0) { $0 + $1.utf8.count } * 9 / 2)
        for text in texts {
            // One line at a time from the text's bytes: as Characters, four
            // megabytes take seconds.
            for line in text.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
                reading.read(Substring(line).trimmed)
            }
        }
        return reading.finish(own: own, blocksPerPart: blocksPerPart)
    }

    // MARK: - Reading

    /// Rules already written as JSON, each with a comma after it.
    private struct Rules {
        var bytes: [UInt8] = []
        var count = 0

        mutating func add(_ rule: Rule) {
            rule.write(to: &bytes)
            count += 1
        }

        mutating func add(_ other: Rules) {
            bytes += other.bytes
            count += other.count
        }

        mutating func add(_ rules: [[String: Any]]) {
            for rule in rules {
                guard let data = try? JSONSerialization.data(withJSONObject: rule, options: [.sortedKeys]) else { continue }
                bytes += data
                bytes.append(UInt8(ascii: ","))
                count += 1
            }
        }
    }

    private struct Rule {
        enum Action { case block, allow, hide(String) }
        enum Condition: String {
            case ifSite = "if-domain", unlessSite = "unless-domain"
            case ifTop = "if-top-url", unlessTop = "unless-top-url", ifFrame = "if-frame-url"
        }
        var pattern: String
        var action: Action
        var matchesCase = false
        var kinds: [String] = []
        var party: String?
        var condition: (Condition, [String])?

        func write(to bytes: inout [UInt8]) {
            bytes += "{\"trigger\":{\"url-filter\":".utf8
            FilterRules.quote(pattern, to: &bytes)
            if matchesCase { bytes += ",\"url-filter-is-case-sensitive\":true".utf8 }
            if !kinds.isEmpty { bytes += ",\"resource-type\":".utf8; list(kinds, to: &bytes) }
            if let party { bytes += ",\"load-type\":[\"\(party)\"]".utf8 }
            if let (condition, values) = condition {
                bytes += ",\"\(condition.rawValue)\":".utf8
                list(values, to: &bytes)
            }
            bytes += "},\"action\":{\"type\":".utf8
            switch action {
            case .block: bytes += "\"block\"".utf8
            case .allow: bytes += "\"ignore-previous-rules\"".utf8
            case .hide(let selector):
                bytes += "\"css-display-none\",\"selector\":".utf8
                FilterRules.quote(selector, to: &bytes)
            }
            bytes += "}},".utf8
        }

        private func list(_ values: [String], to bytes: inout [UInt8]) {
            bytes.append(UInt8(ascii: "["))
            for (index, value) in values.enumerated() {
                if index > 0 { bytes.append(UInt8(ascii: ",")) }
                FilterRules.quote(value, to: &bytes)
            }
            bytes.append(UInt8(ascii: "]"))
        }
    }

    /// Rules one after the other, as the array WebKit reads: written once, in
    /// the text itself. Each ends in a comma, and the last one's closes it.
    private static func text(_ rules: [ArraySlice<UInt8>]) -> String {
        let size = 1 + rules.reduce(0) { $0 + $1.count }
        return String(unsafeUninitializedCapacity: size) { out in
            out[0] = UInt8(ascii: "[")
            var at = 1
            for some in rules { at = out[at...].update(fromContentsOf: some) }
            out[at - 1] = UInt8(ascii: "]")
            return at
        }
    }

    /// Text as JSON's, in ASCII: WebKit keeps the source beside what it
    /// compiled, at two bytes a letter if a single one isn't Latin.
    private static func quote(_ text: String, to bytes: inout [UInt8]) {
        bytes.append(UInt8(ascii: "\""))
        for unit in text.utf16 {
            switch unit {
            case 0x22, 0x5C:
                bytes.append(UInt8(ascii: "\\"))
                bytes.append(UInt8(unit))
            case 0x20..<0x7F:
                bytes.append(UInt8(unit))
            default:
                let hex = String(unit, radix: 16)
                bytes += "\\u".utf8
                bytes += String(repeating: "0", count: 4 - hex.count).utf8
                bytes += hex.utf8
            }
        }
        bytes.append(UInt8(ascii: "\""))
    }

    /// The sites after `domain=`, or before a hiding rule's `##`.
    private struct Sites {
        var on: [Substring] = []
        var off: [Substring] = []

        init?(_ text: Substring, separator: Character) {
            for item in text.split(separator: separator, omittingEmptySubsequences: false) {
                let negated = item.hasPrefix("~")
                let site = negated ? item.dropFirst() : item
                guard FilterRules.isSite(site) else { return nil }
                if negated { off.append(site) } else { on.append(site) }
            }
        }
    }

    private struct Reading {
        var report = Report()
        var blocks = Rules()
        /// Where a part may end: how many bytes each thousand blocks take.
        var marks: [(count: Int, bytes: Int)] = []
        var important = Rules()
        var exceptions = Rules()
        /// Pages and pop-up windows, blocked by name only.
        var pages = Rules()
        var pageExceptions = Rules()
        /// Whole sites let through, as addresses of the page.
        var allowedPages: [String] = []
        var unhiddenPages: [String] = []
        var plainPages: [String] = []
        /// Hiding rules wait for the exceptions, which may come after them.
        var everywhere: [(selector: Substring, off: [Substring])] = []
        var onSites: [(selector: Substring, sites: Sites)] = []
        var unhidden: [Substring: [Substring]] = [:]

        mutating func skip(_ reason: Skipped) { report.skipped[reason, default: 0] += 1 }

        mutating func read(_ line: Substring) {
            guard let first = line.utf8.first, first != UInt8(ascii: "!") else { return }
            if first == UInt8(ascii: "["), line.lowercased().hasPrefix("[adblock") { return }
            report.rules += 1
            if let hiding = FilterRules.hiding(line) { return readHiding(hiding) }
            readRequest(line)
        }

        // MARK: Hiding

        mutating func readHiding(_ rule: (sites: Substring, mark: Substring, selector: Substring)) {
            guard rule.mark == "##" || rule.mark == "#@#" || rule.mark == "#?#" else { return skip(.snippet) }
            guard let selector = FilterRules.plainSelector(rule.selector) else { return skip(.procedural) }
            var sites: Sites?
            if !rule.sites.isEmpty {
                sites = Sites(rule.sites.contains(where: \.isUppercase) ? Substring(rule.sites.lowercased()) : rule.sites, separator: ",")
                guard sites != nil else { return skip(.malformed) }
            }
            if rule.mark == "#@#" {
                unhidden[selector, default: []] += sites?.on ?? [""]
                report.hidingExceptions += 1
                return
            }
            report.hiding += 1
            if let sites, !sites.on.isEmpty {
                onSites.append((selector, sites))
            } else {
                everywhere.append((selector, sites?.off ?? []))
            }
        }

        /// A site's own rules in the order they were read, those for every
        /// page first, and what undoes them between the two.
        func hidingRules(own: Own) -> Rules {
            var rules = Rules()
            rules.add(own.first.filter { FilterRules.hides($0) })
            var except: [(Substring, [Substring])] = []
            for (selector, off) in everywhere {
                let undone = off + (unhidden[selector] ?? [])
                if undone.contains("") { continue }
                // With no condition WebKit makes one style sheet of them, read
                // once for each process and shared by its pages.
                if undone.isEmpty { rules.add(Rule(pattern: ".*", action: .hide(String(selector)))) } else { except.append((selector, undone)) }
            }
            for (selector, sites) in except {
                rules.add(Rule(pattern: ".*", action: .hide(String(selector)), kinds: ["document"],
                               condition: FilterRules.condition(sites, .unlessSite, .unlessTop)))
            }
            if !plainPages.isEmpty { FilterRules.allow(plainPages, in: &rules) }
            for (selector, sites) in onSites {
                let undone = sites.off + (unhidden[selector] ?? [])
                for site in sites.on where !undone.contains(where: { FilterRules.site(site, isIn: $0) }) {
                    // The document's own address, a frame's too, as the lists
                    // mean it. Not a condition: see the top of the file.
                    let inside = undone.filter { FilterRules.site($0, isIn: site) }
                    rules.add(Rule(pattern: FilterRules.pattern(site: site), action: .hide(String(selector)), kinds: ["document"],
                                   condition: inside.isEmpty ? nil : FilterRules.condition(inside, .unlessSite, .unlessTop)))
                }
            }
            if !unhiddenPages.isEmpty { FilterRules.allow(unhiddenPages, in: &rules) }
            if !allowedPages.isEmpty { FilterRules.allow(allowedPages, in: &rules) }
            rules.add(own.last.filter { FilterRules.hides($0) })
            return rules
        }

        // MARK: Requests

        mutating func readRequest(_ line: Substring) {
            let excepts = line.hasPrefix("@@")
            let (filter, options) = FilterRules.parts(excepts ? line.dropFirst(2) : line)
            var rule = Rule(pattern: "", action: excepts ? .allow : .block)
            var kinds: Set<String> = [], notKinds: Set<String> = []
            var pages: Set<String> = []
            var sites: Sites?
            var beats = false
            var whole: WritableKeyPath<Reading, [String]>?
            var unknown = false
            for option in options {
                let name = option.prefix { $0 != "=" }.lowercased()
                switch name {
                case "third-party", "3p", "~first-party", "~1p": rule.party = "third-party"
                case "~third-party", "~3p", "first-party", "1p": rule.party = "first-party"
                case "match-case": rule.matchesCase = true
                case "important": beats = true
                case "domain":
                    guard let named = Sites(Substring(option.dropFirst(7).lowercased()), separator: "|") else { return skip(.malformed) }
                    guard named.on.isEmpty || named.off.isEmpty else { return skip(.mixedSites) }
                    sites = named
                case "popup": pages.insert("popup")
                case "document", "doc":
                    if excepts { whole = \.allowedPages } else { pages.insert("top-document") }
                case "elemhide", "ehide":
                    guard excepts else { return skip(.option) }
                    whole = \.unhiddenPages
                case "generichide", "ghide":
                    guard excepts else { return skip(.option) }
                    whole = \.plainPages
                case "~document", "~popup", "~elemhide", "~generichide":
                    break // Never part of a rule that doesn't ask for it.
                case "redirect", "redirect-rule", "rewrite", "empty", "mp4": return skip(.substitute)
                case "csp", "permissions": return skip(.policy)
                default:
                    if let kind = FilterRules.kinds[name] { kinds.formUnion(kind) }
                    else if name.hasPrefix("~"), let kind = FilterRules.kinds[String(name.dropFirst())] { notKinds.formUnion(kind) }
                    else if name == "object" { unknown = true } // Plug-ins, which WebKit has none of.
                    else if name != "~object" { return skip(.option) }
                }
            }
            if let whole {
                // For the page rather than a request: its address is the
                // condition, or the sites named when it says no more.
                let named = filter.isEmpty ? sites?.on.map(FilterRules.pattern(site:)) ?? [] : FilterRules.patterns(filter, exact: true) ?? []
                guard !named.isEmpty else { return skip(.malformed) }
                self[keyPath: whole] += named
                if kinds.isEmpty {
                    report.exceptions += 1
                    return
                }
            }
            if unknown, kinds.isEmpty, pages.isEmpty { return skip(.option) }
            let patterns: [String]
            if filter.isEmpty || filter == "*" {
                // Every address, of some kind or on some sites: "$popup,
                // third-party,domain=…" is most of what stops a streaming
                // site's pop-ups. Never of every kind everywhere.
                guard !kinds.isEmpty || !pages.isEmpty || sites?.on.isEmpty == false else { return skip(.malformed) }
                // "$ping,third-party" is every beacon there is. To WebKit that
                // is "other", and so are a page's live updates (EventSource)
                // from another host: a link's own ping is all it can mean here.
                if !excepts, !options.contains(where: { $0.lowercased() == "other" }) { kinds.remove("other") }
                patterns = [".*"]
            } else if FilterRules.isExpression(filter) {
                guard let some = FilterRules.expressions(filter.dropFirst().dropLast()) else { return skip(.expression) }
                patterns = some
            } else {
                guard let some = FilterRules.patterns(filter, exact: excepts) else { return skip(.malformed) }
                patterns = some
            }

            if !notKinds.isEmpty, kinds.isEmpty { kinds = FilterRules.everyKind.subtracting(notKinds) }
            if excepts { report.exceptions += 1 } else if kinds.isEmpty, !pages.isEmpty { report.pages += 1 } else { report.blocks += 1 }
            // WebKit knows a page by its window's address or by its frame's;
            // a rule for some sites means the frame's, which is the window's
            // until a player or a form sits in somebody else's page. It takes
            // one condition a rule, so such a rule is written twice.
            var conditions: [(Rule.Condition, [String])?] = [nil]
            if let sites {
                conditions = sites.on.isEmpty ? [FilterRules.condition(sites.off, .unlessSite, .unlessTop)]
                    : [FilterRules.condition(sites.on, .ifSite, .ifTop), (.ifFrame, sites.on.map(FilterRules.pattern(site:)))]
            }
            for pattern in patterns {
                rule.pattern = pattern
                for condition in conditions {
                    rule.condition = condition
                    if !pages.isEmpty {
                        var page = rule
                        page.kinds = pages.sorted()
                        // A page is never a third party to itself.
                        if page.kinds == ["top-document"] { page.party = nil }
                        if excepts { pageExceptions.add(page) } else { self.pages.add(page) }
                        if kinds.isEmpty { continue }
                    }
                    rule.kinds = kinds.sorted()
                    if excepts { exceptions.add(rule) } else if beats { important.add(rule) } else {
                        blocks.add(rule)
                        if blocks.count % 1000 == 0 { marks.append((blocks.count, blocks.bytes.count)) }
                    }
                }
            }
        }

        func finish(own: Own, blocksPerPart: Int?) -> Converted {
            var first = Rules()
            first.add(own.first.filter { !FilterRules.hides($0) })
            var after = exceptions
            after.add(important)
            // Not the page itself, nor a window: only what is said of those,
            // below, is about them.
            after.add(Rule(pattern: ".*", action: .allow, kinds: ["popup", "top-document"]))
            // Nor what a page made itself. WebKit asks about those too, as if
            // another site's, and the lists are written for blockers that
            // never see them: a page that can't read its own file breaks.
            for own in ["^blob:", "^data:"] { after.add(Rule(pattern: own, action: .allow)) }
            after.add(pages)
            after.add(pageExceptions)
            if !allowedPages.isEmpty { FilterRules.allow(allowedPages, in: &after) }
            after.add(own.last.filter { !FilterRules.hides($0) })

            // Cut at a thousand, and no part over what WebKit takes.
            let room = max(1000, min(blocksPerPart ?? .max, FilterRules.limit - after.count - first.count))
            var parts: [Part] = []
            var start = (count: 0, bytes: 0)
            repeat {
                let end = blocks.count - start.count <= room ? (count: blocks.count, bytes: blocks.bytes.count)
                    : marks.last { $0.count <= start.count + room } ?? (count: blocks.count, bytes: blocks.bytes.count)
                let json = FilterRules.text([first.bytes[...], blocks.bytes[start.bytes..<end.bytes], after.bytes[...]])
                parts.append(Part(json: json, count: first.count + end.count - start.count + after.count))
                start = end
            } while start.count < blocks.count
            let hiding = hidingRules(own: own)
            if hiding.count > 0 { parts.append(Part(json: FilterRules.text([hiding.bytes[...]]), count: hiding.count)) }
            return Converted(parts: parts, report: report)
        }
    }

    private static func hides(_ rule: [String: Any]) -> Bool {
        (rule["action"] as? [String: Any])?["type"] as? String == "css-display-none"
    }

    /// Everything before it undone on these pages: one rule for all of them,
    /// as each rule for every address is a cost to every request. Once for the
    /// window's page and once for a frame's.
    private static func allow(_ pages: [String], in rules: inout Rules) {
        rules.add(Rule(pattern: ".*", action: .allow, condition: (.ifTop, pages)))
        rules.add(Rule(pattern: ".*", action: .allow, condition: (.ifFrame, pages)))
        // A frame's own document is asked for while the frame is still blank.
        for page in pages { rules.add(Rule(pattern: page, action: .allow, kinds: ["child-document"])) }
    }

    // MARK: - Sites

    /// `example.com`, or `example.*` for whatever it ends in.
    private static func isSite(_ site: Substring) -> Bool {
        let name = site.hasSuffix(".*") ? site.dropLast(2) : site
        return !name.isEmpty && !name.hasPrefix(".") && !name.hasSuffix(".") && name.utf8.allSatisfy {
            (97...122).contains($0) || (48...57).contains($0) || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-") || $0 == UInt8(ascii: "_")
        }
    }

    private static func site(_ site: Substring, isIn parent: Substring) -> Bool {
        parent.isEmpty || site == parent || (site.hasSuffix(parent) && site.dropLast(parent.count).hasSuffix("."))
    }

    /// Any address on a site or a part of it.
    private static func pattern(site: Substring) -> String {
        var pattern = "^[a-z]+://([^/]+\\.)?"
        let open = site.hasSuffix(".*")
        for character in open ? site.dropLast(2) : site {
            if character == "." { pattern += "\\" }
            pattern.append(character)
        }
        return pattern + (open ? "\\.[a-z.]+[/:]" : "[/:]")
    }

    /// WebKit's own way to name a site, `*` for its subdomains too, or an
    /// address when one of them has an open end, which that way can't say.
    private static func condition(_ sites: [Substring], _ named: Rule.Condition, _ address: Rule.Condition) -> (Rule.Condition, [String]) {
        sites.contains { $0.hasSuffix(".*") } ? (address, sites.map(pattern(site:))) : (named, sites.map { "*" + $0 })
    }

    // MARK: - Selectors

    /// A line that hides something: the sites, the mark between, the selector.
    private static func hiding(_ line: Substring) -> (sites: Substring, mark: Substring, selector: Substring)? {
        guard let hash = line.firstIndex(of: "#") else { return nil }
        let sites = line[..<hash]
        guard !sites.utf8.contains(where: { $0 == UInt8(ascii: "/") || $0 == UInt8(ascii: "|") || $0 == UInt8(ascii: "@") || $0 == UInt8(ascii: "$") }) else { return nil }
        let rest = line[line.index(after: hash)...]
        // At most three signs before the second #: ##, #@#, #?#, #$#, #@$?#.
        guard let second = rest.prefix(4).firstIndex(of: "#"), rest[..<second].allSatisfy({ "@?$%".contains($0) }) else { return nil }
        let after = line.index(after: second)
        return after == line.endIndex ? nil : (sites, line[hash..<after], line[after...].trimmed)
    }

    /// Selectors no style sheet has, in the lists' own words or uBlock's.
    private static let procedural = [
        ":-abp-", ":has-text(", ":contains(", ":matches-", ":upward(", ":xpath(", ":min-text-length(", ":watch-attr(",
        ":remove(", ":style(", ":nth-ancestor(", ":others(", ":if(", ":if-not(", "+js(", "^script", "{",
    ]

    private static func plainSelector(_ selector: Substring) -> Substring? {
        // The lists' older word for what every browser has now.
        let plain = selector.contains(":-abp-has(") ? Substring(selector.replacingOccurrences(of: ":-abp-has(", with: ":has(")) : selector
        guard plain.contains(where: { $0 == ":" || $0 == "+" || $0 == "^" || $0 == "{" }) else { return plain }
        return procedural.contains { plain.contains($0) } || nestsHas(plain) ? nil : plain
    }

    /// `:has()` inside `:has()`, which no browser reads: WebKit would drop the
    /// rule without a word.
    private static func nestsHas(_ selector: Substring) -> Bool {
        guard let first = selector.range(of: ":has(") else { return false }
        var depth = 1
        var end = first.upperBound
        while end < selector.endIndex, depth > 0 {
            if selector[end] == "(" { depth += 1 } else if selector[end] == ")" { depth -= 1 }
            end = selector.index(after: end)
        }
        return selector[first.upperBound..<end].contains(":has(") || nestsHas(selector[end...])
    }

    // MARK: - Addresses

    /// A filter's address, and its options after the last `$` that starts some.
    private static func parts(_ filter: Substring) -> (filter: Substring, options: [Substring]) {
        guard let dollar = filter.lastIndex(of: "$") else { return (filter, []) }
        let options = filter[filter.index(after: dollar)...].split(separator: ",", omittingEmptySubsequences: false)
        let known = options.allSatisfy { option in
            let name = (option.hasPrefix("~") ? option.dropFirst() : option).prefix { $0 != "=" }
            return !name.isEmpty && name.utf8.allSatisfy {
                (97...122).contains($0 | 0x20) || (48...57).contains($0) || $0 == UInt8(ascii: "-")
            }
        }
        // `$csp=` takes a policy with commas and quotes in it.
        if !known, let policy = filter.range(of: "$csp=") { return (filter[..<policy.lowerBound], ["csp"]) }
        return known ? (filter[..<dollar], options) : (filter, [])
    }

    /// The lists' kinds of request, as WebKit names them.
    private static let kinds: [String: [String]] = [
        "script": ["script"], "stylesheet": ["style-sheet"], "css": ["style-sheet"],
        "image": ["image", "svg-document"], "font": ["font"], "media": ["media"],
        "xmlhttprequest": ["fetch"], "xhr": ["fetch"], "websocket": ["websocket"],
        "subdocument": ["child-document"], "frame": ["child-document"],
        // sendBeacon is WebKit's "other", a link's own ping its "ping".
        "ping": ["ping", "other"], "beacon": ["ping", "other"], "other": ["other"],
    ]
    private static let everyKind = Set(kinds.values.joined())

    private static func isExpression(_ filter: Substring) -> Bool {
        filter.utf8.count > 2 && filter.hasPrefix("/") && filter.hasSuffix("/")
    }

    /// `exact`: for an exception, which must never match more than it says.
    private static func patterns(_ filter: Substring, exact: Bool) -> [String]? {
        guard filter.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        var rest = filter
        var pattern = ""
        var inHost = false
        if rest.hasPrefix("||") {
            rest = rest.dropFirst(2)
            guard let first = rest.first, first.isLetter || first.isNumber || first == "*" || first == "_" else { return nil }
            pattern = exact ? "^[a-z]+://([^/?#@]+@)?([^/:?#@]+\\.)?" : "^[a-z]+://([^/]+\\.)?"
            inHost = true
        } else if rest.hasPrefix("|") {
            rest = rest.dropFirst()
            pattern = "^"
        }
        let ends = rest.hasSuffix("|")
        if ends { rest = rest.dropLast() }
        while pattern.isEmpty, rest.hasPrefix("*") { rest = rest.dropFirst() }
        if !ends { while rest.hasSuffix("*") { rest = rest.dropLast() } }
        let separates = rest.hasSuffix("^")
        if separates { rest = rest.dropLast() }
        // At least something to find: "*" and "^" alone are every address.
        guard !rest.contains("|"), rest.contains(where: { $0 != "*" && $0 != "^" }) else { return nil }
        let separator = "[^a-z0-9_.%-]"
        for character in rest {
            switch character {
            case "*":
                if !pattern.hasSuffix("*") { pattern += inHost ? "[^/]*" : ".*" }
            case "^":
                pattern += inHost ? "[/:]" : separator
                inHost = false
            default:
                if character == "/" || character == ":" || character == "?" { inHost = false }
                if "\\.[]{}()+?$".contains(character) { pattern += "\\" }
                pattern.append(character)
            }
        }
        // An exception's site ends at its path, never at a colon: before an @
        // it would be a name and not a site. With a port the exception is not
        // said: an optional part gives each such rule a state machine of its
        // own in WebKit, run for every request, and there are two hundred.
        if separates, inHost { return [pattern + (exact ? "/" : "[/:]")] }
        // WebKit reads no alternation: a separator, or the end of the address.
        return separates ? [pattern + separator + (ends ? "$" : ""), pattern + "$"] : [pattern + (ends ? "$" : "")]
    }

    // MARK: - Regular expressions

    /// A regular expression in the few words WebKit reads: `\d` and counts
    /// written out, and one rule for each of a group's alternatives. Two dozen
    /// rules, but they are the ones against pop-ups whose address changes.
    static func expressions(_ text: Substring) -> [String]? {
        var reader = Expression(rest: text)
        guard let all = reader.alternatives(), reader.rest.isEmpty else { return nil }
        let patterns = all.map { pattern -> String in
            var pattern = pattern
            while pattern.hasSuffix(".*"), !pattern.hasSuffix("\\.*") { pattern.removeLast(2) }
            return pattern
        }
        // An end inside, or nothing left to find.
        guard patterns.allSatisfy({ !$0.isEmpty && $0 != "^" && !$0.dropLast().replacingOccurrences(of: "\\$", with: "").contains("$") }) else { return nil }
        return patterns
    }

    private struct Expression {
        var rest: Substring
        /// More rules than this for one expression isn't worth it.
        let most = 40

        mutating func alternatives() -> [String]? {
            var all: [String] = []
            while true {
                guard let some = sequence() else { return nil }
                all += some
                guard all.count <= most else { return nil }
                guard rest.first == "|" else { return all }
                rest.removeFirst()
            }
        }

        private mutating func sequence() -> [String]? {
            var all = [""]
            while let next = rest.first, next != "|", next != ")" {
                rest.removeFirst()
                var atoms: [String]
                switch next {
                case "(":
                    if rest.hasPrefix("?:") { rest = rest.dropFirst(2) } else if rest.hasPrefix("?") { return nil }
                    guard let inner = alternatives(), rest.first == ")" else { return nil }
                    rest.removeFirst()
                    atoms = inner.count == 1 ? ["(" + inner[0] + ")"] : inner
                case "[":
                    guard let some = set() else { return nil }
                    atoms = [some]
                case "\\":
                    guard let some = escape() else { return nil }
                    atoms = [some.isEmpty ? "" : (some.count > 2 ? "[" + some + "]" : some)]
                case "^":
                    guard all == [""] else { return nil }
                    atoms = ["^"]
                case "*", "+", "?", "{", "}", "]": return nil
                default: atoms = [String(next)]
                }
                guard let counted = count(atoms) else { return nil }
                all = all.flatMap { start in counted.map { start + $0 } }
                guard all.count <= most else { return nil }
            }
            return all
        }

        /// The atom as often as the count after it says.
        private mutating func count(_ atoms: [String]) -> [String]? {
            guard let sign = rest.first, "*+?{".contains(sign) else { return atoms }
            guard atoms.count == 1, atoms[0] != "^" else { return nil }
            let atom = atoms[0]
            rest.removeFirst()
            var counted = atom + String(sign)
            if sign == "{" {
                guard let end = rest.firstIndex(of: "}") else { return nil }
                let bounds = rest[..<end].split(separator: ",", omittingEmptySubsequences: false)
                rest = rest[rest.index(after: end)...]
                guard bounds.count <= 2, let least = Int(bounds[0]), least <= 50, atom != "." else { return nil }
                counted = String(repeating: atom, count: least)
                if bounds.count == 2 {
                    if bounds[1].isEmpty { counted += atom + "*" } else {
                        guard let highest = Int(bounds[1]), highest >= least, highest <= 50 else { return nil }
                        counted += String(repeating: atom + "?", count: highest - least)
                    }
                }
            }
            if let more = rest.first, "*+?{".contains(more) { return nil }
            return [counted]
        }

        /// What follows a backslash: a sign as itself, or what a letter means.
        private mutating func escape() -> String? {
            guard let next = rest.popFirst() else { return nil }
            if next == "d" { return "0-9" }
            if next == "w" { return "A-Za-z0-9_" }
            return next.isLetter || next.isNumber ? nil : ("\\.[]{}()+?*$^|".contains(next) ? "\\" + String(next) : String(next))
        }

        private mutating func set() -> String? {
            var set = "["
            if rest.first == "^" { set += "^"; rest.removeFirst() }
            while let next = rest.popFirst() {
                if next == "]" { return set.hasSuffix("[") || set.hasSuffix("[^") ? nil : set + "]" }
                if next == "\\" { guard let some = escape() else { return nil }; set += some } else { set.append(next) }
            }
            return nil
        }
    }
}

private extension Substring {
    var trimmed: Substring {
        var text = self
        while let first = text.utf8.first, first == 32 || first == 9 { text = text.dropFirst() }
        while let last = text.utf8.last, last == 32 || last == 9 { text = text.dropLast() }
        return text
    }
}
