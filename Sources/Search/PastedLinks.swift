import AppKit

// Several addresses pasted or dropped in the address field, one per line or
// parted by spaces, as a column out of a sheet or a message comes: a row on
// top, "Open 10 Links", opens them all. The field keeps one line, with a
// space where each line ended, so the list is read back out of it.
//
// Return never opens ten tabs by surprise, nor asks a search engine for ten
// addresses: the first press only puts the highlight on the row, and the
// next one opens them.

struct PastedLinks: Equatable, Sendable {
    /// Each once, in the order they stood, the first `most` of them.
    let urls: [URL]
    /// How many there were.
    let total: Int
    /// Not one was written with its https://: names that could be words too
    /// ("node.js vue.js"), so the search for them stays under the row.
    let bare: Bool

    /// As many tabs as are opened at once.
    static let most = 50

    var title: String {
        if total > urls.count { return "Open the First \(urls.count) of \(total) Links" }
        return urls.count == 1 ? "Open Link" : "Open \(urls.count) Links"
    }

    /// The list a text is, two addresses or more and nothing else; nil when
    /// any word of it is something other than a web address.
    init?(_ text: String) {
        let words = Self.words(text)
        guard words.count > 1 else { return nil }
        var seen = Set<String>()
        var found: [URL] = []
        var scheme = false
        for word in words {
            guard let url = Address.url(from: word), ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host()?.isEmpty == false else { return nil }
            scheme = scheme || word.contains("://")
            // Two parts of one page are two links.
            if seen.insert(History.identity(for: url) + "#" + (url.fragment ?? "")).inserted { found.append(url) }
        }
        urls = Array(found.prefix(Self.most))
        total = found.count
        bare = !scheme
    }

    /// What stands between the spaces and the line ends, without the comma a
    /// list out of a sheet or a sentence leaves behind it.
    private static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",;")) }
            .filter { !$0.isEmpty }
    }

    // MARK: - the field

    /// A text of several lines as the one the field has; nil when it is one
    /// already, and goes in as it is.
    static func oneLine(_ text: String) -> String? {
        guard text.contains(where: \.isNewline) else { return nil }
        return text.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// The last list pasted or dropped in an address field, as a number that
    /// says nothing of what was in it.
    @MainActor private static var last: Int?

    /// Asked by the field's editor just before what is on the pasteboard
    /// goes in, however it came: ⌘V, the menu, or let go of over the field.
    @MainActor
    static func note(_ board: NSPasteboard) {
        last = board.string(forType: .string).map { words($0).hashValue }
    }

    /// The list to offer for what is in the field. Bare names only as they
    /// were pasted: typed by hand, "node.js vue.js" is a search, as ever.
    @MainActor
    static func offered(for typed: String) -> PastedLinks? {
        guard typed.contains(where: \.isWhitespace), let list = PastedLinks(typed),
              !list.bare || words(typed).hashValue == last else { return nil }
        return list
    }
}

extension Suggestion {
    /// The links this row opens, if that is what it is.
    var links: PastedLinks? {
        if case .command(.links(let list)) = kind { return list }
        return nil
    }
}

extension Browser {
    /// The whole of the field's list while links are what is in it.
    func linkOffers(for typed: String) -> [Suggestion]? {
        guard let list = PastedLinks.offered(for: typed) else { return nil }
        let row = Suggestion.command(.links(list))
        guard list.bare, let asked = searchURL(for: typed) else { return [row] }
        return [row, Suggestion(key: typed, title: prefs.engine.name(custom: prefs.customEngine), url: asked, kind: .search)]
    }

    /// Return with a list of links in the field: on the row, it opens them;
    /// with no row chosen, it goes to that row, the field keeping what was
    /// pasted. True when the press was for one of them.
    func takesLinks() -> Bool {
        let row = picked.flatMap { offers.indices.contains($0) ? offers[$0] : nil }
        guard let list = (row ?? offers.first)?.links else { return false }
        if row == nil {
            picked = 0
            typing.pickedByTyping = true
        } else {
            open(list)
        }
        return true
    }

    /// The first in front, the rest asleep after it until they are gone to,
    /// in the order they were written: in this window, its space and the
    /// group the first landed in. The page you were on stays as it is; an
    /// empty tab becomes the first of them.
    func open(_ list: PastedLinks) {
        guard let start = list.urls.first else { return }
        let first: Tab
        if let blank = active, blank.isBlank, !launching {
            blank.go(to: start)
            first = blank
        } else {
            first = open(start, foreground: true, from: active, loose: true)
        }
        // From a pop-up they went to the window behind it.
        let browser = Browsers.all.first { $0.tabs.contains { $0.id == first.id } } ?? self
        var last = first
        for url in list.urls.dropFirst() {
            let tab = first.shy
                ? Tab(shy: true, configuration: Web.configuration(shy: true, store: first.store))
                : Tab(configuration: Web.configuration(space: browser.spaceID))
            browser.prepare(tab)
            tab.groupID = first.groupID
            tab.restore(url: url, title: "")
            let place = browser.tabs.firstIndex { $0.id == last.id } ?? browser.tabs.count
            browser.insert(tab, at: place + 1)
            last = tab
        }
        editing = false
        typed = ""
        picked = nil
    }
}
