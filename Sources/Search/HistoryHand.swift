import AppKit
import SwiftUI

// What is done with the pages listed in History, whichever way it is asked
// for: a click, the middle button, the keys, the right-click menu or the line
// under the list. Opened as links are, and copied, bookmarked and forgotten
// one at a time or all that are chosen.

extension HistoryListing {
    /// More tabs than this at once are asked about first, and more pages
    /// out of the history.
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

    /// Those pages out of the history. Many of them are asked about first:
    /// ⌘A and Delete would take all that is listed, with no way back.
    func remove(_ traces: [History.Trace]) {
        let keys = Set(traces.map(\.key))
        guard traces.count > Self.many else { return forget(keys) }
        Ask.sure("Forget \(traces.count.formatted()) pages?", detail: "They leave your history. This can't be undone.",
                 confirm: "Forget") { [weak self] in
            self?.forget(keys)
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
            .button(several ? "Forget \(about.count.formatted()) Pages" + (about.count > Self.many ? "…" : "") : "Forget This Page",
                    destructive: true) { [weak self] in
                self?.remove(about)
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

    /// What a hand does to a row, by its place down the list: "tick" and
    /// "click", with "held" ("cmd", "shift"), and "menu", whose titles come
    /// back, or with "pick" the one of that title chosen; "all" is Edit ›
    /// Select All, sent to what has the window's keys. Then what the page
    /// shows. The keys go through `press`, as the keyboard's do.
    func benched(_ request: [String: Any]) -> [String: Any] {
        func row(_ name: String) -> History.Trace? {
            (request[name] as? Int).flatMap { order.indices.contains($0) ? traces[order[$0]] : nil }
        }
        let held = request["held"] as? [String] ?? []
        if let trace = row("tick") { tick(trace, range: held.contains("shift")) }
        if let trace = row("click") {
            var flags: NSEvent.ModifierFlags = []
            if held.contains("cmd") { flags.insert(.command) }
            if held.contains("shift") { flags.insert(.shift) }
            click(trace, HistoryClick(flags))
        }
        if request["all"] as? Bool == true {
            keys?.window?.firstResponder?.tryToPerform(#selector(NSResponder.selectAll(_:)), with: nil)
        }
        var menu: [String] = []
        if let trace = row("menu") {
            let entries = entries(for: trace)
            for case .button(let title, destructive: _, enabled: let enabled, run: let run) in entries {
                menu.append(enabled ? title : title + " (off)")
                if enabled, title == request["pick"] as? String { run() }
            }
        }
        return [
            "rows": lines.prefix(60).map { line -> [String: Any] in
                switch line.kind {
                case .day(let name, let date): ["day": name, "date": date]
                case .trace(let trace): ["title": trace.name, "chosen": picking.pick.chosen.contains(trace.key)]
                }
            },
            "listed": order.count, "all": settled, "chosen": chosen.map(\.name), "keys": picking.hasKeys,
            "on": picking.pick.cursor.flatMap { traces[$0]?.name } ?? "", "menu": menu,
            "counts": Dictionary(uniqueKeysWithValues: counts.map { ($0.key.title, $0.value) }),
            "most": most.map(\.host), "said": browser?.announcement ?? "", "asked": Ask.asked,
        ]
    }
}

extension History.Trace {
    /// What a page is called in a list: its title, or without one its
    /// address.
    var name: String { title.isEmpty ? Address.withoutWWW(address) : title }
}
