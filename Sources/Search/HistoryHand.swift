import AppKit
import SwiftUI

// What is done with the pages listed in History, whichever way it is asked
// for: a click, the middle button, the keys, the right-click menu or the line
// under the list. Opened as links are, and copied, bookmarked and forgotten
// one at a time or all that are chosen.

extension HistoryListing {
    /// More tabs than this at once are asked about first.
    static let many = 20

    /// A click on a page, or Return. Plain, it goes there in this tab, as in
    /// Chrome's history: Back returns to the list. With ⌘ it opens behind
    /// the list and with ⇧⌘ in front, as Back's own does; ⇧ alone chooses.
    func click(_ trace: History.Trace, _ how: HistoryClick) {
        switch how {
        case .here:
            picking.pick.land(on: trace.key)
            home?.go(to: trace.url)
        case .behind, .front:
            picking.pick.land(on: trace.key)
            open([trace], front: how == .front)
        case .range:
            picking.pick.extend(to: trace.key, in: order)
            takeKeys()
        }
    }

    /// The tick in the site's place: that page alone, or with ⇧ held all of
    /// them from the last one.
    func tick(_ trace: History.Trace, range: Bool) {
        if range { picking.pick.extend(to: trace.key, in: order) } else { picking.pick.toggle(trace.key) }
        takeKeys()
    }

    /// The tab the list is in.
    private var home: Tab? { browser?.pageTab(.history) ?? browser?.active }

    /// Each in a tab of its own beside the list, in its order, and the list
    /// left where it is.
    func open(_ traces: [History.Trace], front: Bool = false) {
        guard let browser, let home, !traces.isEmpty else { return }
        let open = {
            for trace in traces { browser.openFromHistory(trace.url, from: home, foreground: front && traces.count == 1) }
        }
        // At once in a test run, which has nobody to answer.
        guard traces.count > Self.many, !Store.testing else { return open() }
        Question("Open \(traces.count.formatted()) pages?", detail: "Each opens in a tab of its own.", confirm: "Open")
            .ask(over: browser.window) { ok in if ok { open() } }
    }

    /// Their addresses, one to a line, as the column's Copy Addresses.
    func copy(_ traces: [History.Trace], to board: NSPasteboard = Browser.addressBoard) {
        guard !traces.isEmpty else { return }
        board.clearContents()
        board.setString(traces.map(\.url.absoluteString).joined(separator: "\n"), forType: .string)
        browser?.announce(traces.count == 1 ? "Address copied" : "\(traces.count.formatted()) addresses copied")
    }

    /// Bookmarked where the last one was put, as ⇧⌘B does, and said: there is
    /// no page of theirs on screen for the bookmark's card to hang from.
    func bookmark(_ traces: [History.Trace]) {
        guard let browser else { return }
        let shelf = browser.bookmarks
        let folder = shelf.lastFolder
        var made = 0
        for trace in traces {
            guard let new = shelf.add(trace.url, title: trace.name) else { continue }
            if let folder { shelf.move(new.id, into: folder) }
            made += 1
        }
        let place = folder.flatMap { shelf.bookmark($0)?.title }.map { " in \($0)" } ?? ""
        switch made {
        case 0: browser.announce(traces.count == 1 ? "Already a bookmark" : "Already bookmarks")
        case 1: browser.announce("Bookmarked" + place)
        default: browser.announce("\(made.formatted()) pages bookmarked" + place)
        }
    }

    /// Everything from one site, asked first: it takes pages from the whole
    /// history, far more than the list shows.
    func askToForget(site: String) {
        Ask.sure("Forget everything from \(site)?",
                 detail: "Every page you visited there leaves your history. Cookies and sign-ins stay. This can't be undone.",
                 confirm: "Forget") { [weak self] in
            self?.forget(site: site)
        }
    }

    // MARK: - the menu

    /// The pages a right-click on `trace` is about: all that are chosen when
    /// it is one of them, else that one.
    func about(_ trace: History.Trace) -> [History.Trace] {
        picking.pick.chosen.contains(trace.key) ? chosen : [trace]
    }

    /// A right-click's menu, in the bookmarks' own words where it does the
    /// same (BookmarkActions).
    func entries(for trace: History.Trace) -> [BookmarkActions.Entry] {
        let about = about(trace)
        let several = about.count > 1
        let kept = about.allSatisfy { browser?.bookmarks.contains($0.url) ?? false }
        var out: [BookmarkActions.Entry] = [
            .button(several ? "Open in New Tabs" : "Open in New Tab") { [weak self] in
                self?.open(about, front: Rewind.held.contains(.shift))
            },
            .button(several ? "Copy Addresses" : "Copy Address") { [weak self] in self?.copy(about) },
            .button(kept ? (several ? "Already Bookmarks" : "Already a Bookmark") : "Add to Bookmarks", enabled: !kept) { [weak self] in
                self?.bookmark(about)
            },
            .line,
            .button(several ? "Forget \(about.count.formatted()) Pages" : "Forget This Page", destructive: true) { [weak self] in
                self?.forget(Set(about.map(\.key)))
            },
        ]
        // Where they are all of the one site: "this" would not say which.
        let sites = Set(about.map { HistoryQuery.site(of: $0.url) })
        if sites.count == 1, let site = sites.first ?? nil {
            out.append(.button("Forget Everything from This Site…", destructive: true) { [weak self] in
                self?.askToForget(site: site)
            })
        }
        return out
    }

    // MARK: - by the bench

    /// The listing last put on screen, on a test run.
    static weak var bench: HistoryListing?
}

extension History.Trace {
    /// What a page is called in a list: its title, or without one its
    /// address.
    var name: String { title.isEmpty ? Address.withoutWWW(address) : title }
}
