import Foundation
import UniformTypeIdentifiers

// A Markdown list of links, brought in: what Arc's Settings › Advanced ›
// Export Data writes, "Arc Data Export.md". Arc writes it signed out too, so
// it is what is left for someone on a new Mac, or with Arc already deleted.
// Dia writes one as well, and so does anyone who keeps links in a note.
//
//     # Work
//
//     ## Favorites
//     - https://mail.example.com/
//     - https://docs.example.com/
//
//     ## Projects
//     - https://example.com/board
//
//     ### Specs
//     - https://example.com/spec
//
// Each first heading is a space, each heading under it a folder, and every
// page an address with no title. That is the layout as Cra measured it on
// Arc 1.176.1 (crabrowser/cra#1200); no real file has been seen here, so
// nothing more exact is asked of one. "Favorites" holds more than it says: the
// favourites of the space's profile, then the pinned tabs in no folder, then
// today's tabs, with nothing between them (see `spaces`).
//
// Any other list of links comes in as bookmarks, its headings the folders,
// and is read as loosely as people write one. Not with Markdown.swift, which
// draws a page: it stops at six headings deep, as Markdown does, where Arc
// writes one more # for every folder, and it can't be cancelled.

enum MarkdownFile {
    static let endings = ["md", "markdown"]

    /// What the open panel is told, the Mac's own type for the endings and
    /// any an editor made up for them.
    static var types: [UTType] {
        endings.flatMap { UTType.types(tag: $0, tagClass: .filenameExtension, conformingTo: nil) }
    }

    static func reads(_ file: URL) -> Bool { endings.contains(file.pathExtension.lowercased()) }

    /// A size, a number of links and a depth no list anyone kept comes near.
    static let limit = 16 << 20
    static let mostLinks = 20_000
    static let deepest = 64
    /// A line longer than this is no list's, and couldn't be cancelled in.
    static let longest = 1 << 18
    /// As many as Arc's own sidebar gives (see Arc.parse).
    static let mostPages = 5000
    /// How many pages after the favourites are taken for pinned ones.
    static let mostPins = 50

    struct Link: Equatable {
        /// Nil for an address on its own.
        var title: String?
        var url: URL
    }

    /// A heading and what is under it, down to the next one of its level.
    struct Section: Equatable {
        var title = ""
        /// 0 for the file itself, above its first heading.
        var level = 0
        var links: [Link] = []
        var sections: [Section] = []

        var count: Int { sections.reduce(links.count) { $0 + $1.count } }
    }

    /// The file's links as bookmarks, and the same pages as spaces when it is
    /// laid out as Arc lays its own out: which of the two is asked.
    struct Found {
        var bookmarks: [Bookmark] = []
        var spaces: [ArcSidebar.Space] = []
    }

    /// `picked`: chosen by itself, so any list of links is what was meant.
    /// Found in a folder or a ZIP it wasn't pointed at, and a folder is as
    /// likely to hold READMEs and notes: there only a browser's export
    /// counts, known by its layout or by the name Arc and Dia give it. Nil
    /// for a file left alone.
    static func read(
        _ file: URL,
        picked: Bool,
        control: ImportFile.Control,
        progress: (String, Int, Int?) -> Void = { _, _, _ in }
    ) throws -> Found? {
        if let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > limit {
            throw CocoaError(.fileReadTooLarge)
        }
        let data = try ImportFile.readData(file, control: control) { completed, total in
            progress("Reading links", completed, total)
        }
        guard let text = text(data) else { throw CocoaError(.fileReadCorruptFile) }
        let named = file.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains("Data Export")
        // Before the reading, which a folder of ten thousand notes would feel.
        guard picked || named || text.range(of: "## Favo", options: .caseInsensitive) != nil else { return nil }
        let list = try parse(text, control: control, progress: progress)
        let spaces = spaces(list)
        guard picked || named || !spaces.isEmpty else { return nil }
        return Found(bookmarks: bookmarks(list), spaces: spaces)
    }

    /// The file's text, or nil for one that isn't text at all.
    static func text(_ data: Data) -> String? {
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        guard utf16 || !data.contains(0) else { return nil }
        guard var text = String(data: data, encoding: utf16 ? .utf16 : .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
        return text
    }

    // MARK: - what it makes

    /// Every heading with a link somewhere under it a folder, in the file's
    /// order. An address on its own is named as one saved from its page
    /// would be until it is opened (Bookmark.site).
    static func bookmarks(_ list: Section) -> [Bookmark] {
        list.links.map { .site($0.title ?? "", $0.url) } + list.sections.compactMap { section in
            let inside = bookmarks(section)
            return inside.isEmpty ? nil : .folder(section.title.isEmpty ? "Folder" : section.title, inside)
        }
    }

    /// The list as Arc's spaces, or none when it isn't laid out as Arc's:
    /// every first heading a space with a "Favorites" under it, and nothing
    /// outside them.
    ///
    /// What is in "Favorites" is told apart by what Arc repeats. A profile's
    /// favourites come first in every one of its spaces, and the file doesn't
    /// say whose a space is: the ones that start with the same page are taken
    /// for one profile's, and the pages all of those start with are its
    /// favourites. For a space that starts as no other does there is no
    /// telling, and they are pinned pages. The rest are the
    /// pinned tabs and then today's. Few enough, they all come as pins: a
    /// pin too many is easier to see than a page that went missing. Past
    /// `mostPins` they are today's tabs in all likelihood, which nobody
    /// wants a hundred pins of: open tabs, asleep, and the older of very
    /// many in Archived Tabs (ArcSidebar.settleOpen).
    static func spaces(_ list: Section) -> [ArcSidebar.Space] {
        let loose = list.sections.map { space in
            space.sections.firstIndex { $0.level == 2 && ["favorites", "favourites"].contains($0.title.lowercased()) }
        }
        guard list.links.isEmpty, list.count > 0, !loose.contains(nil),
              list.sections.allSatisfy({ $0.level == 1 && $0.links.isEmpty })
        else { return [] }
        let tops = zip(list.sections, loose).map { $0.sections[$1!].links }
        let shared = tops.map { top -> Int in
            guard let first = top.first?.url else { return 0 }
            let same = tops.filter { $0.first?.url == first }
            guard same.count > 1 else { return 0 }
            return top.indices.first { at in !same.allSatisfy { at < $0.count && $0[at].url == top[at].url } } ?? top.count
        }

        var room = mostPages
        func items(_ links: some Sequence<Link>) -> [ArcSidebar.Item] {
            let taken = links.prefix(room).map { ArcSidebar.Item(title: $0.title ?? $0.url.host() ?? $0.url.absoluteString, url: $0.url) }
            room -= taken.count
            return taken
        }
        func folders(_ sections: [Section]) -> [ArcSidebar.Node] {
            sections.compactMap { section in
                let inside = items(section.links).map(ArcSidebar.Node.item) + folders(section.sections)
                return inside.isEmpty ? nil : .folder(.init(title: section.title.isEmpty ? "Folder" : section.title, items: inside))
            }
        }
        return list.sections.indices.map { index in
            let section = list.sections[index]
            let name = section.title.isEmpty ? "Space \(index + 1)" : section.title
            let favorites = items(tops[index].prefix(shared[index]))
            let pinned = items(tops[index].dropFirst(shared[index]).prefix(mostPins))
            // Arc files nothing under Favorites, but what is there comes too.
            var inner = section.sections
            let under = inner.remove(at: loose[index]!).sections
            var space = ArcSidebar.Space(name: name, emoji: nil, symbol: Arc.symbol(emoji: nil, name: name), profile: "Default",
                                         pinned: pinned.map(ArcSidebar.Node.item) + folders(under + inner))
            space.favorites = favorites
            space.open = items(tops[index].dropFirst(shared[index] + mostPins)).map { .init(item: $0, group: nil) }
            return space
        }
    }

    // MARK: - reading it

    /// One pass down the lines. A heading opens a section inside the last
    /// one above its level, so a level left out makes no folder of its own;
    /// a link goes in the section open when it is met.
    static func parse(
        _ text: String,
        control: ImportFile.Control = ImportFile.Control(),
        progress: (String, Int, Int?) -> Void = { _, _, _ in }
    ) throws -> Section {
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // The file, then each heading in the one before it.
        var open = [Section()]
        var room = mostLinks
        var fence: String?

        func close() {
            let done = open.removeLast()
            open[open.count - 1].sections.append(done)
        }
        func start(_ title: String, level: Int) {
            while open.count > 1, open[open.count - 1].level >= level { close() }
            open.append(Section(title: title, level: level))
        }

        for index in lines.indices.dropFirst(frontMatter(lines)) where room > 0 {
            if index % 64 == 0 {
                try control.checkCancellation()
                progress("Finding links", index, lines.count)
            }
            // Four spaces in is code, which only a heading is told from: a
            // list goes in as far as it likes.
            let indented = lines[index].hasPrefix("    ") || lines[index].hasPrefix("\t")
            var line = lines[index].trimmingCharacters(in: .whitespaces)
            if line.hasPrefix(">") { line = String(line.drop { $0 == ">" || $0.isWhitespace }) }

            if let mark = fence {
                if line.hasPrefix(mark), line.allSatisfy({ $0 == mark.first }) { fence = nil }
                continue
            }
            if let mark = fenceMark(line) { fence = mark; continue }
            guard !line.isEmpty, line.utf8.count <= longest else { continue }

            let found: Line
            if !indented, let heading = heading(line) {
                found = links(on: heading.title)
                start(found.words, level: heading.level)
            } else {
                // Underlined, a line of words is a heading. A link alone over
                // a row of dashes is a link, and the dashes a rule.
                let item = unmarked(line)
                let level = item == line && index + 1 < lines.count && underline(lines[index]) == nil ? underline(lines[index + 1]) : nil
                guard level != nil || mayLink(item) else { continue }
                found = links(on: item)
                if let level, !found.words.isEmpty, level == 1 || !found.alone { start(found.words, level: level) }
            }
            let kept = found.links.prefix(room)
            room -= kept.count
            open[open.count - 1].links += kept
        }
        while open.count > 1 { close() }
        try control.checkCancellation()
        progress("Finding links", lines.count, lines.count)
        return open[0]
    }

    struct Line: Equatable {
        var links: [Link] = []
        /// Everything it shows, the links' own words included.
        var words = ""
        /// Links and nothing beside them.
        var alone = false
    }

    /// Whether there is any use looking: most lines of a page that is no
    /// list have no address in them.
    private static func mayLink(_ line: String) -> Bool { line.contains("://") || line.contains("www.") }

    /// The links in a line, as Foundation reads Markdown: with a title, in
    /// angle brackets, or bare. A bare one that is the line's only link is
    /// named by the words before it, or else after it.
    static func links(on line: String) -> Line {
        // An address and nothing else is taken letter for letter, as Arc
        // writes them: Markdown would leave out the full stop at its end.
        if isAddress(line), !line.contains(where: \.isWhitespace), let url = page(line) {
            return Line(links: [Link(url: url)], words: line, alone: true)
        }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)
        // Two that Foundation drops: a link with no words in it, and one kept
        // at the foot of a page for others to name, "[Title]: address".
        var text = line.replacingOccurrences(of: "[](", with: "[\u{A0}](")
        if text.hasPrefix("["), let foot = text.range(of: "]:") { text.replaceSubrange(foot, with: "] :") }
        guard let read = try? AttributedString(markdown: text, options: options) else { return Line(words: line) }

        var links: [Link] = []
        var before = "", after = ""
        for (address, range) in read.runs[\.link] {
            let shown = String(read[range].characters)
            guard let address, let url = page(written(address, in: line)) else {
                if links.isEmpty { before += shown } else { after += shown }
                continue
            }
            let bare = isAddress(shown) || address.absoluteString == "http://" + shown
            links.append(Link(title: bare ? nil : named(shown), url: url))
        }
        if links.count == 1, links[0].title == nil { links[0].title = beside(before) ?? beside(after) }
        return Line(links: links, words: named(String(read.characters)) ?? "", alone: named(before + after) == nil)
    }

    /// Foundation escapes an address that has a letter an address can't hold
    /// (a |, an ø), and escapes the %40 already in it once more: the site is
    /// then sent %2540 (see Address.link). No %25 in the line, none was meant.
    private static func written(_ address: URL, in line: String) -> String {
        line.contains("%25") ? address.absoluteString : address.absoluteString.replacingOccurrences(of: "%25", with: "%")
    }

    /// A web address, its password left behind; nil for any other.
    private static func page(_ text: String) -> URL? {
        guard let url = Address.link(text).flatMap({ Arc.page($0.absoluteString) }), url.host()?.isEmpty == false else { return nil }
        return url
    }

    private static func isAddress(_ text: String) -> Bool {
        let start = text.prefix(8).lowercased()
        return start.hasPrefix("http://") || start.hasPrefix("https://")
    }

    /// Without the mark a picture leaves in the words.
    private static func named(_ text: String) -> String? {
        Arc.named(text.replacingOccurrences(of: "\u{FFFC}", with: ""))
    }

    private static let joints = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-–—:|·•,;[]<>"))

    /// The words next to an address, without what joined them to it:
    /// "Example: ", " - Example", "[Example] (". Nil for a number alone.
    private static func beside(_ words: String) -> String? {
        var words = words.trimmingCharacters(in: joints)
        if words.hasSuffix("(") { words = words.dropLast().trimmingCharacters(in: joints) }
        if words.hasPrefix("("), words.hasSuffix(")") { words = String(words.dropFirst().dropLast()) }
        return words.contains(where: \.isLetter) ? named(words) : nil
    }

    // MARK: - lines

    /// How many lines at the top are the note's own facts, between two rows
    /// of dashes (or pluses): none unless they read as facts, for a list may
    /// start with a rule.
    private static func frontMatter(_ lines: [Substring]) -> Int {
        guard let mark = lines.first?.trimmingCharacters(in: .whitespaces), mark == "---" || mark == "+++",
              let fact = lines.dropFirst().first(where: { !$0.allSatisfy(\.isWhitespace) }),
              fact.range(of: mark == "---" ? #"^[\w-]+:(\s|$)"# : #"^[\w-]+\s*="#, options: .regularExpression) != nil,
              let end = lines.dropFirst().firstIndex(where: {
                  let line = $0.trimmingCharacters(in: .whitespaces)
                  return line == mark || (mark == "---" && line == "...")
              })
        else { return 0 }
        return end + 1
    }

    /// The ``` or ~~~ that starts a block of code, as long as it is written.
    private static func fenceMark(_ line: String) -> String? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let mark = line.prefix { $0 == first }
        guard mark.count >= 3, first == "~" || !line.dropFirst(mark.count).contains("`") else { return nil }
        return String(mark)
    }

    /// "## Work", or "## Work ##". Any number of #: Arc writes one for each
    /// folder down. Without a space after them it is a tag, not a heading.
    private static func heading(_ line: String) -> (level: Int, title: String)? {
        let level = line.prefix { $0 == "#" }.count
        guard level > 0, line.dropFirst(level).first?.isWhitespace ?? true else { return nil }
        var title = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
        if let end = title.lastIndex(where: { $0 != "#" }) {
            if title[end].isWhitespace { title = title[...end].trimmingCharacters(in: .whitespaces) }
        } else { title = "" }
        return (min(level, deepest), title)
    }

    /// The level of the heading above a row of = or -.
    private static func underline(_ line: Substring) -> Int? {
        let line = line.trimmingCharacters(in: .whitespaces)
        guard line.count >= 2, let first = line.first, first == "=" || first == "-", line.allSatisfy({ $0 == first }) else { return nil }
        return first == "=" ? 1 : 2
    }

    /// A list's line without its -, *, + or number, nor its box.
    private static func unmarked(_ line: String) -> String {
        var rest = Substring(line)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }.count
        let mark = digits > 0 ? rest.dropFirst(digits).first.map { $0 == "." || $0 == ")" } ?? false
                              : rest.first.map { "-*+•".contains($0) } ?? false
        if mark, digits < 10, rest.dropFirst(digits + 1).first?.isWhitespace == true { rest = rest.dropFirst(digits + 2) }
        rest = rest.drop(while: \.isWhitespace)
        for box in ["[ ] ", "[x] ", "[X] "] where rest.hasPrefix(box) { return rest.dropFirst(4).trimmingCharacters(in: .whitespaces) }
        return String(rest)
    }
}

// MARK: - the question

extension MarkdownFile {
    /// What to make of a list laid out as spaces.
    enum Answer: String { case spaces, bookmarks, nothing }

    /// Asked with the menu a question already has (LunDialog.swift), not a
    /// third button beside its two: Return and Escape stay what they are in
    /// every other one, and the answer most want is the one it opens on.
    @MainActor
    static func question(_ spaces: [ArcSidebar.Space]) -> Question {
        let one = spaces.count == 1
        var names = spaces.map(\.name)
        if names.count > 4 { names = names.prefix(3) + ["\(names.count - 3) more"] }
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        func pages(_ nodes: [ArcSidebar.Node]) -> [URL] {
            nodes.flatMap { node -> [URL] in
                switch node {
                case .item(let item): [item.url]
                case .folder(let folder): pages(folder.items)
                }
            }
        }
        // The favourites are in every space: counted once.
        let count = Set(spaces.flatMap { ($0.favorites ?? []).map(\.url) + pages($0.pinned) + $0.open.map(\.item.url) }).count
        let folders = spaces.contains { $0.pinned.contains { if case .folder = $0 { true } else { false } } }
        return Question(one ? "Bring in 1 space?" : "Bring in \(spaces.count) spaces?",
                        detail: "\(list): \(count == 1 ? "1 page" : "\(count.formatted()) pages")\(folders ? ", in their folders" : "").",
                        confirm: "Bring In",
                        choice: .init(label: "As:", options: [one ? "A space, with its pins" : "Spaces, with their pins",
                                                              "Bookmarks, in folders"]))
    }
}

extension Browser {
    func askAboutSpaces(_ spaces: [ArcSidebar.Space]) async -> MarkdownFile.Answer {
        let question = MarkdownFile.question(spaces)
        let yes = await withCheckedContinuation { answered in
            question.ask(over: window ?? Links.window) { answered.resume(returning: $0) }
        }
        return !yes ? .nothing : question.choice?.picked == 1 ? .bookmarks : .spaces
    }
}
