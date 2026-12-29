import AppKit
import CryptoKit
import SwiftUI
import UserNotifications
import WebKit

// Watch This…: a part of a page you point at, a price, a "Sold out", the
// state of a build, and a notification when its words change.
//
// Every quarter of an hour while Lun runs, and never in Low Power Mode, the
// page is opened out of sight (WatchLook), one at a time, the part's words
// read and the page let go of again. Nothing leaves the Mac but the page's
// own requests, and no words are read but the part's.
//
// Signed out wherever that will do: the first look is with no cookies at
// all. Only when the page shows something else that way does it ask whether
// to look as you, saying what that means. Never from a private window.
//
// Ten at most, each for a month: a page nobody waits for any more isn't
// opened for ever. View › Watched Pages lists them, with what each said
// last, and stops them; a page's own menu stops the ones on it.
//
// Kept in watches.json, with the last words of each part.

/// One part of one page, and what it said last.
struct PageWatch: Codable, Identifiable, Equatable {
    var id = UUID()
    let address: URL
    let title: String
    /// Where it is on the page: a selector, and one more for each open
    /// shadow root it is inside.
    let path: [String]
    /// How wide the page was laid out when it was picked, in its own points.
    let width: Double
    /// Whose proxy it goes by, and whose sign-in with `signedIn`.
    let space: UUID
    let signedIn: Bool
    let since: Date
    /// The start of its words, for the menu and for saying what changed.
    var said: String
    /// Of all its words, so a long part's end counts too.
    var digest: String
    var looked: Date
    var changed: Date?
    /// Looks in a row that found the page and not the part, and looks in a
    /// row that got no page.
    var misses = 0
    var failures = 0
    /// When the page last came, while it doesn't.
    var opened: Date?
    /// Told that the part is gone, or that the sign-in ran out: said once.
    var told = false

    /// Kept of its words.
    static let keeps = 2000
    static let every: TimeInterval = 15 * 60
    static let lasts: TimeInterval = 30 * 86_400

    static func digest(_ words: String) -> String {
        SHA256.hash(data: Data(words.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    var ends: Date { since.addingTimeInterval(Self.lasts) }

    /// When it is looked at next. A page that doesn't open is left alone for
    /// longer each time, four hours at most: a site that turns Lun away
    /// isn't asked again and again.
    var due: Date { looked.addingTimeInterval(Self.every * pow(2, Double(min(failures, 4)))) }

    /// "“1 290 kr”", its words cut short.
    var quoted: String { "“\(Self.short(said, 40))”" }

    var site: String { Address.withoutWWW(address.host() ?? Address.editable(address)) }

    static func short(_ words: String, _ most: Int) -> String {
        words.count > most ? words.prefix(most - 1).trimmingCharacters(in: .whitespaces) + "…" : words
    }

    // MARK: - what a look found

    enum Found: Equatable {
        /// The part's words, their spaces made one.
        case said(String)
        /// The page came and the part isn't on it. `door`: it is a page to
        /// sign in on.
        case missing(door: Bool)
        /// No page: no answer, or an error from the site.
        case failed
    }

    enum News: Equatable {
        case changed(was: String, now: String), gone, back, signedOut
    }

    /// Looks in a row without the part before it counts as gone: one page
    /// that came half built isn't news.
    static let gone = 2

    /// What a look changed, and what of it is worth a notification.
    mutating func take(_ found: Found, at now: Date) -> News? {
        if found == .failed, failures == 0 { opened = looked }
        looked = now
        switch found {
        case .failed:
            failures += 1
            return nil
        case .missing(let door):
            failures = 0
            misses += 1
            guard misses >= Self.gone, !told else { return nil }
            told = true
            changed = now
            return door && signedIn ? .signedOut : .gone
        case .said(let words):
            let was = said, same = Self.digest(words) == digest, wasGone = told
            failures = 0
            misses = 0
            told = false
            guard !same else {
                if wasGone { changed = now }
                return wasGone ? .back : nil
            }
            said = String(words.prefix(Self.keeps))
            digest = Self.digest(words)
            changed = now
            return .changed(was: was, now: said)
        }
    }

    /// What a change was, in a line: only the words that differ, so a long
    /// part's one new word isn't lost in it.
    static func line(was: String, now: String) -> String {
        let old = was.split(separator: " "), new = now.split(separator: " ")
        var start = 0
        while start < min(old.count, new.count), old[start] == new[start] { start += 1 }
        var end = 0
        while end < min(old.count, new.count) - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
        let out = old[start..<(old.count - end)].joined(separator: " ")
        let into = new[start..<(new.count - end)].joined(separator: " ")
        if out.isEmpty, into.isEmpty { return "Further down than the words Lun keeps." }
        if out.isEmpty { return "New: “\(short(into, 160))”" }
        if into.isEmpty { return "Gone: “\(short(out, 160))”" }
        return "Was “\(short(out, 80))”, now “\(short(into, 80))”"
    }
}

// MARK: - the list

@MainActor
final class PageWatches: ObservableObject {
    static let shared = PageWatches()

    /// Oldest first.
    @Published private(set) var all: [PageWatch] = []
    /// The page being looked at now: one at a time.
    private(set) var looking: UUID?

    nonisolated static let most = 10
    private static var file: URL { Store.file("watches.json") }
    private var timer: Timer?
    /// No look before this: a moment after launch and after sleep, while
    /// the network comes.
    private var rests = Date.distantPast

    // MARK: - over time

    /// At launch. With nothing watched there is no timer at all.
    static func start() { shared.begin() }

    private func begin() {
        all = Store.read(Self.file) { try? JSONDecoder().decode([PageWatch].self, from: $0) } ?? []
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { Self.shared.rest() } }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Self.shared.plan() }
        }
        guard !all.isEmpty else { return }
        // For a click on what was said before the last quit, and its button.
        SiteNotifications.shared.authorize()
        rest()
    }

    private func rest() {
        rests = Date().addingTimeInterval(30)
        plan()
    }

    private var saving: Bool { Motion.testLowPower ?? ProcessInfo.processInfo.isLowPowerModeEnabled }

    /// One timer, for the next one due.
    private func plan() {
        timer?.invalidate()
        timer = nil
        guard looking == nil, !saving, let next = all.map({ min($0.due, $0.ends) }).min() else { return }
        let timer = Timer(timeInterval: max(1, max(next, rests).timeIntervalSinceNow), repeats: false) { _ in
            MainActor.assumeIsolated { Self.shared.round() }
        }
        timer.tolerance = 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// The one waiting longest, and then the next.
    private func round() {
        let now = Date()
        for watch in all where watch.ends <= now { end(watch) }
        guard looking == nil, !saving,
              let next = all.filter({ $0.due <= now.addingTimeInterval(60) }).min(by: { $0.due < $1.due }) else { return plan() }
        look(at: next.id)
    }

    /// A month gone by: said, since something was still being waited for.
    private func end(_ watch: PageWatch) {
        post(watch, title: "No longer watching “\(watch.name)”", body: "A month has passed. It still says \(watch.quoted).")
        remove(watch.id)
    }

    /// Looks at one now. Its last look only counts from when it is done.
    func look(at id: UUID, then done: ((PageWatch.Found?) -> Void)? = nil) {
        guard looking == nil, let watch = all.first(where: { $0.id == id }) else { done?(nil); return }
        // Its space deleted: nobody's sign-in and nobody's proxy to go by.
        guard Spaces.known[watch.space] != nil || !Shared.prefs.usesSpaces else {
            remove(id)
            done?(nil)
            return
        }
        looking = id
        Task {
            let found = await WatchLook(watch.address, path: watch.path, width: watch.width, space: watch.space,
                                        signedIn: watch.signedIn).run()
            looking = nil
            // Stopped while the page was opening: nothing to say.
            if let at = all.firstIndex(where: { $0.id == id }) {
                var after = all[at]
                let news = after.take(found, at: Date())
                all[at] = after
                save()
                if let news { tell(news, of: after) }
            }
            plan()
            done?(found)
        }
    }

    // MARK: - made and stopped

    /// The ones on a page, whichever part of it.
    func on(_ url: URL?) -> [PageWatch] {
        guard let url else { return [] }
        return all.filter { $0.address == url }
    }

    func add(_ watch: PageWatch) {
        guard all.count < Self.most else { return }
        all.append(watch)
        save()
        plan()
    }

    func remove(_ id: UUID) {
        guard all.contains(where: { $0.id == id }) else { return }
        all.removeAll { $0.id == id }
        save()
        plan()
    }

    func removeAll() { all.map(\.id).forEach(remove) }

    private func save() {
        let snapshot = all
        let file = Self.file
        guard !Store.held(file) else { return }
        Disk.write(file) { try? JSONEncoder().encode(snapshot) }
    }

    /// The bench's: every watch as it would be so many seconds from now, and
    /// when the next look is.
    func age(_ seconds: TimeInterval) {
        rests = .distantPast
        all = all.map { watch in
            var older = PageWatch(id: watch.id, address: watch.address, title: watch.title, path: watch.path, width: watch.width,
                                  space: watch.space, signedIn: watch.signedIn, since: watch.since.addingTimeInterval(-seconds),
                                  said: watch.said, digest: watch.digest, looked: watch.looked.addingTimeInterval(-seconds))
            (older.changed, older.misses, older.failures, older.told) = (watch.changed, watch.misses, watch.failures, watch.told)
            older.opened = watch.opened?.addingTimeInterval(-seconds)
            return older
        }
        plan()
    }

    var planned: Date? { timer?.fireDate }

    // MARK: - said

    nonisolated static let kind = "watch"
    nonisolated static let key = "search.watch"
    nonisolated static let stops = "watch.stop"

    /// Its notification's button.
    nonisolated static var category: UNNotificationCategory {
        UNNotificationCategory(identifier: kind, actions: [UNNotificationAction(identifier: stops, title: "Stop Watching")],
                               intentIdentifiers: [])
    }

    private func tell(_ news: PageWatch.News, of watch: PageWatch) {
        switch news {
        case .changed(let was, let now): post(watch, title: "“\(watch.name)” changed", body: PageWatch.line(was: was, now: now))
        case .gone: post(watch, title: "“\(watch.name)” changed", body: "\(watch.quoted) is no longer on the page.")
        case .back: post(watch, title: "“\(watch.name)” changed", body: "\(watch.quoted) is back on the page.")
        case .signedOut:
            post(watch, title: "Sign in again to keep watching", body: "\(watch.site) has signed you out, so Lun can’t see \(watch.quoted).")
        }
    }

    private func post(_ watch: PageWatch, title: String, body: String) {
        let origin = Browser.origin(watch.address.scheme ?? "https", watch.address.host() ?? "", watch.address.port ?? 0)
        // One each: what a part says now takes the place of what it said.
        SiteNotifications.shared.post(id: UUID().uuidString, title: title, body: body, origin: origin, tag: watch.id.uuidString,
                                      info: ["search.kind": Self.kind, Self.key: watch.id.uuidString, "search.origin": origin,
                                             "search.address": watch.address.absoluteString, "search.space": watch.space.uuidString])
    }

    /// A notification's button. False for anything else pressed on one.
    static func answered(_ action: String, _ info: [AnyHashable: Any]) -> Bool {
        guard action == stops else { return false }
        if let id = (info[key] as? String).flatMap(UUID.init(uuidString:)) { shared.remove(id) }
        return true
    }

    /// Clicked: the page, though its watch may have ended since.
    static func clicked(_ info: [AnyHashable: Any]) {
        if let id = (info[key] as? String).flatMap(UUID.init(uuidString:)), let watch = shared.all.first(where: { $0.id == id }) {
            return shared.open(watch)
        }
        guard let url = (info["search.address"] as? String).flatMap({ URL(string: $0) }) else { return }
        shared.open(url, space: (info["search.space"] as? String).flatMap(UUID.init(uuidString:)))
    }

    /// Its page, in the space it was picked in, at the part.
    func open(_ watch: PageWatch) {
        guard let tab = open(watch.address, space: watch.space) else { return }
        Task { await WatchPicker.show(watch, in: tab) }
    }

    @discardableResult
    private func open(_ url: URL, space: UUID?) -> Tab? {
        let browser = space.flatMap { Browsers.window(showing: $0) } ?? Browsers.frontBrowser
        defer { Browsers.show(browser) }
        // Open already: that tab, with the page as it is now, unless
        // something is typed in it.
        if let tab = browser.tabs.first(where: { $0.address == url && !$0.shy && !$0.holdsTyped }) {
            browser.select(tab)
            tab.reload()
            return tab
        }
        return browser.open(url, foreground: true, loose: true)
    }
}

extension PageWatch {
    /// Its page by name.
    var name: String { Self.short(title.isEmpty ? site : title, 60) }

    /// Where it stands, for the menu.
    var state: String {
        func when(_ date: Date) -> String {
            Calendar.current.isDateInToday(date) ? "at \(date.formatted(date: .omitted, time: .shortened))"
                : "on \(date.formatted(.dateTime.day().month(.wide)))"
        }
        if failures > 1 {
            let last = opened ?? looked
            return "The page hasn’t opened since " + (Calendar.current.isDateInToday(last) ? last.formatted(date: .omitted, time: .shortened)
                : last.formatted(.dateTime.day().month(.wide)))
        }
        if told { return signedIn ? "Not found; you may be signed out" : "No longer on the page" }
        if let changed { return "Changed \(when(changed))" }
        return "The same \(when(looked))"
    }
}

// MARK: - the menus

/// View › Watch Part of This Page…, and Watched Pages once there are any.
struct WatchMenu: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var watches = PageWatches.shared

    var body: some View {
        Button("Watch Part of This Page…") { WatchPicker.start(in: browser) }
            .shortcut("view.watch")
            .disabled(!WatchPicker.can(browser.active))
        if !watches.all.isEmpty {
            Menu("Watched Pages") {
                ForEach(watches.all) { watch in
                    Menu("\(watch.quoted) on \(watch.site)") {
                        Text(watch.state)
                        Text(watch.signedIn ? "Looked at as you, until \(day(watch.ends))" : "Watched until \(day(watch.ends))")
                        Divider()
                        Button("Open Page") { watches.open(watch) }
                        Button("Look Now") { watches.look(at: watch.id) }
                        Button("Stop Watching") { watches.remove(watch.id) }
                    }
                }
                if watches.all.count > 1 {
                    Divider()
                    Button("Stop Watching All") { watches.removeAll() }
                }
            }
        }
    }

    private func day(_ date: Date) -> String { date.formatted(.dateTime.day().month(.wide)) }
}

extension PageWatches {
    /// In a page's right-click menu, over Inspect Element: Watch This…, on
    /// what was clicked, and a way to stop each one on this page.
    static func offer(in menu: NSMenu, for page: PageView) {
        guard let (browser, tab) = Browsers.all.lazy.compactMap({ browser in
            browser.tabs.first { $0.built === page }.map { (browser, $0) }
        }).first, WatchPicker.can(tab) else { return }
        // Not over a field: its menu is for what is typed there.
        guard !menu.items.contains(where: { $0.identifier?.rawValue == "WKMenuItemIdentifierPaste" }) else { return }
        var items: [NSMenuItem] = [Item("Watch This…") { WatchPicker.start(in: browser, clicked: tab) }]
        for watch in shared.on(tab.address) {
            items.append(Item("Stop Watching \(watch.quoted)") { shared.remove(watch.id) })
        }
        let at = menu.items.firstIndex { $0.identifier?.rawValue == "WKMenuItemIdentifierInspectElement" } ?? menu.items.count
        if at < menu.items.count { items.append(.separator()) }
        if at > 0, !menu.items[at - 1].isSeparatorItem { items.insert(.separator(), at: 0) }
        for item in items.reversed() { menu.insertItem(item, at: at) }
    }

    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(_ title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(go), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

        @objc private func go() { run() }
    }
}
