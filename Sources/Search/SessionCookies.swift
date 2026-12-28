import AppKit
import Foundation
import WebKit

// A sign-in kept as a session cookie (no expiry) lasts until the browser
// quits — in WebKit's network process, in memory only: nothing of it reaches
// the disk, so every relaunch signed you out of every site that keeps its
// sign-in that way, with the tabs coming back on their pages. Chrome and
// Safari bring session cookies back with the tabs they restore; so does
// Lun now.
//
// What is kept: each store's session cookies, as they stand a moment after
// the last change, in a file of their own in Lun's folder (readable by
// this user alone, left out of backups, never synced). What is brought back:
// the same cookies, as session cookies still, before the first page is
// loaded into the store (Store.network; a page asked for meanwhile waits,
// see CookieGate). Private tabs have no store on disk and keep nothing;
// "Sign out of everything" and a deleted space or profile take the file with
// the cookies, a site cleared in Site Information takes its own.
//
// Not kept: partitioned cookies (a site framed in another: HTTPCookie lists
// them with a "StoragePartition" property), cookies the store would refuse
// (a Secure cookie for a plain http page), anything saved more than two
// weeks ago, and nothing at all while Lun starts with a fresh window.

struct SavedCookie: Codable, Equatable {
    var name: String
    var value: String
    var domain: String
    var path: String
    var secure: Bool
    var httpOnly: Bool
    var sameSite: String?

    /// A session cookie worth keeping, or nil: one with an expiry is the
    /// store's own to keep, a partitioned one can't be set back as it was.
    init?(_ cookie: HTTPCookie) {
        guard cookie.isSessionOnly, cookie.expiresDate == nil,
              !Self.partitioned(cookie), !cookie.name.isEmpty else { return nil }
        name = cookie.name
        value = cookie.value
        domain = cookie.domain
        path = cookie.path
        secure = cookie.isSecure
        httpOnly = cookie.isHTTPOnly
        sameSite = cookie.sameSitePolicy?.rawValue
    }

    /// Set by a site framed in another, for there alone.
    static func partitioned(_ cookie: HTTPCookie) -> Bool {
        cookie.properties?[HTTPCookiePropertyKey("StoragePartition")] != nil
            || cookie.properties?[HTTPCookiePropertyKey("Partitioned")] != nil
    }

    /// The cookie again, a session cookie as it was.
    var cookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: path.isEmpty ? "/" : path,
        ]
        if secure { properties[.secure] = "TRUE" }
        if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { properties[.sameSitePolicy] = sameSite }
        return HTTPCookie(properties: properties)
    }
}

struct SavedCookies: Codable, Equatable {
    var saved: Date
    var cookies: [SavedCookie]

    /// Two weeks: a file nothing has changed for longer than that is from a
    /// browser nobody has used, and what it holds is for the next sign-in.
    static let keepFor: TimeInterval = 14 * 24 * 3600

    /// What to keep of a store's cookies now: the session ones, in a stable
    /// order, so an unchanged jar is an unchanged file.
    static func keeping(_ all: [HTTPCookie], at date: Date = Date()) -> SavedCookies {
        let mine = all.compactMap(SavedCookie.init)
            .sorted { ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name) }
        return SavedCookies(saved: date, cookies: mine)
    }

    /// What to bring back: nothing from a file older than two weeks or dated
    /// ahead of now.
    func fresh(at date: Date = Date()) -> [HTTPCookie] {
        let age = date.timeIntervalSince(saved)
        guard age >= -60, age <= SavedCookies.keepFor else { return [] }
        return cookies.compactMap(\.cookie)
    }

    func same(as other: SavedCookies) -> Bool { cookies == other.cookies }

    /// What to set back of `back` in a jar that already holds `present`:
    /// only the cookies it has none of the same name for that would go out
    /// with them. One already there was set this run, or kept with an
    /// expiry, and is newer than the file. Set back beside it, the old value
    /// is sent too, and first when its path is the longer one: Google took
    /// it for a stale session and signed you out. A partitioned cookie is
    /// another cookie, sent only where the site is framed in another.
    static func missing(_ back: [HTTPCookie], from present: [HTTPCookie]) -> [HTTPCookie] {
        let there = Dictionary(grouping: present.filter { !SavedCookie.partitioned($0) }, by: \.name)
        return back.filter { cookie in !(there[cookie.name] ?? []).contains { sentTogether($0, cookie) } }
    }

    /// Whether any one request would be sent both, whatever their names: a
    /// host both are for, and a path both are for (RFC 6265, 5.1.3 and 5.1.4).
    static func sentTogether(_ a: HTTPCookie, _ b: HTTPCookie) -> Bool {
        // A domain with a dot before it is for every host under it too;
        // without one, for that host alone. So `www.example.com` and
        // `example.com` never meet, and either meets `.example.com`.
        func meets(_ one: HTTPCookie, _ other: HTTPCookie) -> Bool {
            let wide = one.domain.lowercased(), host = bare(other.domain)
            return bare(wide) == host || wide.hasPrefix(".") && host.hasSuffix(wide)
        }
        // `/app` is for /app and what is under it, not /application.
        func folder(_ c: HTTPCookie) -> String {
            let path = c.path.hasPrefix("/") ? c.path : "/"
            return path.hasSuffix("/") ? path : path + "/"
        }
        let one = folder(a), other = folder(b)
        return (meets(a, b) || meets(b, a)) && (one.hasPrefix(other) || other.hasPrefix(one))
    }

    /// What stays once `site` (a registrable domain) is cleared: nothing of
    /// its own nor of a host under it, as WebKit clears the live jar.
    func without(_ site: String) -> SavedCookies {
        SavedCookies(saved: saved, cookies: cookies.filter { !Browser.siteOwns(Self.bare($0.domain), host: site) })
    }

    private static func bare(_ domain: String) -> String {
        let domain = domain.lowercased()
        return domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
    }
}

/// When a store's cookies are looked at again without being told: WebKit
/// announces no change in a store made by identifier (a space's or a
/// profile's own), and none at all for a cookie a page's fetch or XHR set,
/// which a single-page app's sign-in is. So after anything that can set one
/// — a page committed or finished, a redirect, a click or a key in Lun —
/// the store is read every few seconds for a minute, and written only if
/// its session cookies changed. Left alone, nothing is read: a browser at
/// rest wakes no process for this. Quitting reads every store once more.
struct CookiePolls: Equatable {
    /// How long after the last sign of activity a store is still read.
    static let window: TimeInterval = 60
    /// How often, meanwhile.
    static let every: TimeInterval = 5

    private(set) var until: [String: Date] = [:]

    /// Something happened in this store: read it for a minute from now.
    mutating func arm(_ key: String, at now: Date = Date()) {
        until[key] = max(until[key] ?? .distantPast, now.addingTimeInterval(Self.window))
    }

    mutating func disarm(_ key: String) { until[key] = nil }

    /// The stores to read now, the ones whose minute is up dropped.
    mutating func due(at now: Date = Date()) -> [String] {
        until = until.filter { $0.value > now }
        return until.keys.sorted()
    }

    var idle: Bool { until.isEmpty }

    /// A scroll is a stream of events, a hundred a second: it arms the
    /// stores once a second at most. A feed scrolled for minutes fetches
    /// all along, and what those fetches set (a sign-in a site renews as
    /// you use it) is read every few seconds meanwhile, not only at quit
    /// (#700).
    static let scrollEvery: TimeInterval = 1

    static func scrollArms(last: Date?, now: Date) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) >= scrollEvery || now < last
    }
}

/// Writes of a store's file that failed in a row (a full disk), and how
/// long to wait before the next try: 5 s, then twice as long each time,
/// five minutes at most. A disk that stays full doesn't have the store read
/// every few seconds for as long as Lun runs; one write that works, or
/// the store forgotten, starts over (#700). Lun's other files wait the same
/// way (Disk).
struct CookieWriteRetries: Equatable {
    static let first: TimeInterval = 5
    static let most: TimeInterval = 300

    private(set) var failures: [String: Int] = [:]

    static func delay(after failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let doubled = first * pow(2, Double(min(failures - 1, 16)))
        return min(doubled, most)
    }

    /// One more write failed: how long until the next try.
    mutating func failed(_ key: String) -> TimeInterval {
        let n = (failures[key] ?? 0) + 1
        failures[key] = n
        return Self.delay(after: n)
    }

    mutating func succeeded(_ key: String) { failures[key] = nil }
}

/// Stores whose session cookies are being set back, at launch or after
/// their network process started again (#700). Meanwhile a read of the jar
/// finds it still empty, and saving that would write the sign-ins out of the
/// file the restore is reading from.
struct CookieRestores: Equatable {
    /// The longest a restore holds a page up.
    static let most: TimeInterval = 1

    private(set) var under: [String: Int] = [:]
    /// When each store's restore began, the first of those under way.
    private var since: [String: Date] = [:]

    mutating func begin(_ key: String, at now: Date = Date()) {
        if under[key] == nil { since[key] = now }
        under[key, default: 0] += 1
    }

    mutating func end(_ key: String) {
        guard let n = under[key] else { return }
        under[key] = n > 1 ? n - 1 : nil
        if n == 1 { since[key] = nil }
    }

    func busy(_ key: String) -> Bool { under[key] != nil }

    /// How long a page asked for `now` waits: what is left of `most` since
    /// the restore began, not a second of its own, and nothing with none
    /// under way.
    func wait(_ key: String, at now: Date = Date()) -> TimeInterval {
        guard let since = since[key] else { return 0 }
        return min(max(Self.most - now.timeIntervalSince(since), 0), Self.most)
    }
}

/// Where the pages of a store wait while its session cookies are set back:
/// loaded before them, the first page after a launch was asked for signed
/// out, and what its answer set could then be set back over with the file's
/// older one.
@MainActor
final class CookieGate {
    private var restores = CookieRestores()
    private var held: [String: [@MainActor () -> Void]] = [:]
    /// Restores under way that a page went ahead of, their second gone.
    private var late: Set<String> = []
    /// The clock and its timer, a test's own in the tests.
    private let now: () -> Date
    private let after: (TimeInterval, @escaping @MainActor () -> Void) -> Void

    init(now: @escaping () -> Date = { Date() },
         after: @escaping (TimeInterval, @escaping @MainActor () -> Void) -> Void = { delay, run in
             DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { run() } }
         }) {
        self.now = now
        self.after = after
    }

    func begin(_ key: String) { restores.begin(key, at: now()) }

    func end(_ key: String) {
        restores.end(key)
        guard !restores.busy(key) else { return }
        late.remove(key)
        held.removeValue(forKey: key)?.forEach { $0() }
    }

    func busy(_ key: String) -> Bool { restores.busy(key) }

    /// Whether the restore has taken so long that a page went ahead of it.
    func passed(_ key: String) -> Bool { late.contains(key) }

    /// `go`, once: now with no restore under way, else when it is over or
    /// has had its second, whichever comes first.
    func pass(_ key: String, _ go: @escaping @MainActor () -> Void) {
        guard restores.busy(key) else { return go() }
        var gone = false
        let once: @MainActor () -> Void = {
            guard !gone else { return }
            gone = true
            go()
        }
        let expire: @MainActor () -> Void = { [weak self] in
            if !gone { self?.late.insert(key) }
            once()
        }
        let left = restores.wait(key, at: now())
        guard left > 0 else { return expire() }
        held[key, default: []].append(once)
        after(left, expire)
    }

    /// Back when no restore is under way, however long that takes.
    func over(_ key: String) async {
        while restores.busy(key) {
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                held[key, default: []].append { done.resume() }
            }
        }
    }
}

@MainActor
final class SessionCookies: NSObject, WKHTTPCookieStoreObserver {
    private static let shared = SessionCookies()

    /// The stores watched, by the file they are kept in.
    private var watched: [String: WKWebsiteDataStore] = [:]
    private var waiting: [String: Task<Void, Never>] = [:]
    /// What each file holds, so a jar that changed only in its other cookies
    /// writes nothing.
    private var written: [String: SavedCookies] = [:]

    /// The longest the read at quit holds the quit up. It takes a few ms;
    /// a Mac short of memory, swapping onto a nearly full disk, took longer
    /// than the one second it had, and the quit went ahead on the file as
    /// it was, without what had changed since the last look (#700).
    nonisolated static let quitLimit: TimeInterval = 3

    /// A moment after a change: sites set cookies in bursts (see changed).
    private static let quiet: Duration = .milliseconds(400)

    /// Stores read again every few seconds after activity (CookiePolls).
    private var polls = CookiePolls()
    private var polling: Task<Void, Never>?
    /// A click or a key anywhere in Lun: a single-page app signs in on
    /// one with no page load after it.
    private var input: Any?
    /// When a scroll last armed the stores (CookiePolls.scrollArms).
    private var scrolled: Date?
    /// Raised by forget: a read begun before it writes nothing after it.
    private var generation: [String: Int] = [:]
    /// The last save at quit, begun or done.
    private var quitSave = false
    /// The network process each store was last seen with (its pid; 0 while
    /// none runs), so one that has ended and been started again is noticed.
    private var networkSeen: [String: Int32] = [:]
    /// Restores under way: nothing is saved for their stores meanwhile, and
    /// their pages wait.
    private let gate = CookieGate()
    static var gate: CookieGate { shared.gate }
    /// Stores a site is being cleared from: nothing is saved meanwhile, as
    /// a read may still find it.
    private var clearing: [String: Int] = [:]
    /// Failed writes in a row, and the one try waiting for each store.
    private var retries = CookieWriteRetries()
    private var retrying: [String: Task<Void, Never>] = [:]

    static func key(_ store: WKWebsiteDataStore) -> String {
        store.identifier?.uuidString.lowercased() ?? "default"
    }

    nonisolated static func file(_ key: String) -> URL { Store.file("session-cookies-\(key).json") }

    /// A store of tabs that stay: its session cookies come back now, and are
    /// kept from here on. Called when the store is first told something
    /// (Store.followCookies), which is before anything is loaded into it.
    static func keep(_ store: WKWebsiteDataStore) {
        guard store.isPersistent else { return }
        shared.watch(store)
    }

    /// A page has come in: what it set may not have been announced (WebKit
    /// tells a store made by identifier nothing of the changes in its
    /// cookies), so the store's session cookies are looked at again.
    static func pageFinished(in store: WKWebsiteDataStore) {
        guard store.isPersistent else { return }
        shared.changed(Self.key(store))
        shared.arm(Self.key(store))
    }

    /// A response has come in (a page committed, a redirect followed): it
    /// may have set cookies, and the page's own scripts may be about to.
    static func activity(in store: WKWebsiteDataStore) {
        guard store.isPersistent else { return }
        shared.arm(Self.key(store))
    }

    /// A page about to load into this store: after the session cookies of
    /// the last run, while they are still being set back at launch. And if
    /// the network process they lived in has ended since (a crash, or the
    /// system taking it back under memory pressure, more likely with many
    /// tabs asleep), they come back first, as at a launch (#700). A second
    /// at most either way (CookieGate).
    /// At once, and nothing asked of WebKit, with none to wait for.
    static func beforeLoad(in store: WKWebsiteDataStore, _ go: @escaping @MainActor () -> Void) {
        guard store.isPersistent else { return go() }
        shared.bringBackIfRestarted(Self.key(store), then: go)
    }

    /// How a copy into a new space's store went.
    enum Copied: Equatable {
        /// There, and the sites its cookies are for.
        case copied(Set<String>)
        /// Not there: the space starts signed out.
        case failed
        /// Forgotten before it was through, so it isn't to be there.
        case stopped
    }

    /// The new space's `store` given a copy of what `source` is signed in
    /// with (SignInCopy.swift), its pages waiting meanwhile from this very
    /// step on, as at a launch and no longer (CookieGate).
    static func copy(from source: WKWebsiteDataStore, to store: WKWebsiteDataStore,
                     then done: @escaping @MainActor (Copied) -> Void) {
        shared.copy(from: source, to: store, then: done)
    }

    /// Lun is quitting: every store watched is read once more and what
    /// changed written, `done` called once that is over or after
    /// `quitLimit` at most. False, and `done` never called, if there is
    /// nothing to read.
    static func saveBeforeQuit(within limit: TimeInterval = quitLimit, then done: @escaping @MainActor () -> Void) -> Bool {
        shared.saveAll(within: limit, then: done)
    }

    /// A store's cookies gone, in Settings or with its space or profile: the
    /// file goes too, and nothing is brought back at the next launch.
    static func forget(_ store: WKWebsiteDataStore) {
        shared.drop(Self.key(store))
    }

    /// The same, once the store has been emptied: a read that was on its way
    /// when it was asked to forget can't put the file back.
    static func forgotten(_ store: WKWebsiteDataStore) {
        shared.drop(Self.key(store))
    }

    /// One site's data going from the store (Site Information), the live
    /// jar's by `clear`. The file's copy goes first: written again only once
    /// the jar was read, it brought the sign-in back when Lun ended in
    /// between (a crash, a quit).
    static func clearing(_ site: String, in store: WKWebsiteDataStore, _ clear: () async -> Void) async {
        guard store.isPersistent else { return await clear() }
        await shared.clearing(site, Self.key(store), clear)
    }

    private func clearing(_ site: String, _ key: String, _ clear: () async -> Void) async {
        if let saved = written[key] ?? Self.read(key) { written[key] = Self.take(site, outOf: saved, at: Self.file(key)) }
        clearing[key, default: 0] += 1
        // A restore under way sets this site's back too, to go with the
        // rest below; stopped halfway, it would sign you out of the others.
        await gate.over(key)
        generation[key, default: 0] += 1
        await clear()
        let left = clearing[key, default: 1] - 1
        clearing[key] = left > 0 ? left : nil
        await save(key)
    }

    /// A deleted space's or profile's store, by its id, opened this run or not.
    static func forget(identifier: UUID) {
        shared.drop(identifier.uuidString.lowercased(), erased: true)
    }

    /// "Start with a fresh window": the tabs don't come back, nor do the
    /// sign-ins they held. Nothing is kept while it is on.
    private static var startsFresh: Bool { Store.settings.bool(forKey: Preferences.freshKey) }

    private func watch(_ store: WKWebsiteDataStore) {
        let key = Self.key(store)
        guard watched[key] == nil else { return }
        watched[key] = store
        Self.clearLeftovers(Self.file(key))
        if Self.startsFresh { Self.remove(key) }
        let saved = Self.startsFresh ? nil : Self.read(key)
        if let saved { written[key] = saved }
        let back = saved?.fresh() ?? []
        if !back.isEmpty {
            restore(key, back)
        } else if saved != nil {
            // Too old to bring back: not kept either.
            Self.remove(key)
            written[key] = nil
        }
        store.httpCookieStore.add(self)
        watchInput()
    }

    private func watchInput() {
        guard input == nil, NSApp != nil else { return }
        input = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyUp, .scrollWheel]) { event in
            let scroll = event.type == .scrollWheel
            MainActor.assumeIsolated { SessionCookies.shared.acted(scroll: scroll) }
            return event
        }
    }

    /// A click or a key: every store watched is read for a minute. Only a
    /// date is changed here, on every key; the reading is the timer's.
    private func acted(scroll: Bool = false) {
        let now = Date()
        if scroll {
            guard CookiePolls.scrollArms(last: scrolled, now: now) else { return }
            scrolled = now
        }
        for key in watched.keys { polls.arm(key, at: now) }
        poll()
    }

    private func arm(_ key: String) {
        guard watched[key] != nil else { return }
        polls.arm(key)
        poll()
    }

    /// One loop for every store, while any is armed; gone when none is.
    private func poll() {
        guard polling == nil, !polls.idle else { return }
        polling = Task { @MainActor [weak self] in
            while let self {
                try? await Task.sleep(for: .seconds(CookiePolls.every))
                if Task.isCancelled { return }
                let due = self.polls.due()
                if due.isEmpty { self.polling = nil; return }
                for key in due { await self.save(key) }
            }
        }
    }

    private func saveAll(within limit: TimeInterval, then done: @escaping @MainActor () -> Void) -> Bool {
        guard !quitSave, !watched.isEmpty else { return false }
        quitSave = true
        polling?.cancel(); polling = nil
        for task in waiting.values { task.cancel() }
        waiting.removeAll()
        for task in retrying.values { task.cancel() }
        retrying.removeAll()
        var answered = false
        let answer: @MainActor () -> Void = {
            guard !answered else { return }
            answered = true
            done()
        }
        // A network process that doesn't answer doesn't keep Lun open.
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { MainActor.assumeIsolated { answer() } }
        let keys = watched.keys.sorted()
        Task { @MainActor [weak self] in
            await withTaskGroup(of: Void.self) { group in
                for key in keys { group.addTask { @MainActor in await self?.save(key) } }
            }
            answer()
        }
        return true
    }

    /// `erased`: the store is gone for good (a deleted space or profile), so
    /// it isn't held or read again; otherwise it lives on, emptied.
    private func drop(_ key: String, erased: Bool = false) {
        if erased, let store = watched.removeValue(forKey: key) {
            store.httpCookieStore.remove(self)
        }
        waiting[key]?.cancel()
        waiting[key] = nil
        retrying[key]?.cancel()
        retrying[key] = nil
        retries.succeeded(key)
        written[key] = nil
        polls.disarm(key)
        generation[key, default: 0] += 1
        Self.remove(key)
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        MainActor.assumeIsolated {
            guard let key = watched.first(where: { $0.value.httpCookieStore === cookieStore })?.key else { return }
            changed(key)
        }
    }

    /// A moment after the first change, not the last: WebKit tells the
    /// default store of every cookie a page sets, and one still loading
    /// sets them more often than `quiet`. Waiting for the last put the
    /// save off until the next poll, and Lun ended meanwhile (a crash, a
    /// TERM) lost the sign-in (#700). A change during the save asks for
    /// another.
    private func changed(_ key: String) {
        guard watched[key] != nil, waiting[key] == nil else { return }
        waiting[key] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.quiet)
            guard !Task.isCancelled, let self else { return }
            self.waiting[key] = nil
            await self.save(key)
        }
    }

    private func save(_ key: String) async {
        guard let store = watched[key] else { return }
        let asked = generation[key, default: 0]
        let all = await store.httpCookieStore.allCookies()
        // Forgotten meanwhile: what was read is what was being cleared.
        guard !Task.isCancelled, generation[key, default: 0] == asked else { return }
        // Being filled again from the file: what was read may be the jar
        // before that, and isn't written over it. Nor is one a site is
        // going from, which may hold it still.
        if gate.busy(key) || clearing[key] != nil { return }
        // Read from a network process started since the last look: its jar
        // lost every session cookie with the old one. Not written over the
        // file; what the file holds is put back instead.
        if restarted(key) {
            if let back = written[key]?.fresh(), !back.isEmpty { restore(key, back) }
            return
        }
        if Self.startsFresh {
            written[key] = nil
            Self.remove(key)
            return
        }
        let now = SavedCookies.keeping(all)
        if let before = written[key], before.same(as: now) { return }
        if now.cookies.isEmpty {
            Self.remove(key)
            written[key] = now
            return
        }
        // Only what reached the disk counts as written: a write that failed
        // (a full disk) is tried again, rather than taken as done until the
        // jar changes again; later and later while it keeps failing
        // (CookieWriteRetries, #700).
        if Self.write(now, key) {
            written[key] = now
            retries.succeeded(key)
            retrying[key]?.cancel()
            retrying[key] = nil
        } else if !quitSave {
            retry(key, after: retries.failed(key))
        }
    }

    /// One read and write of this store after `delay`, replacing any try
    /// already waiting.
    private func retry(_ key: String, after delay: TimeInterval) {
        retrying[key]?.cancel()
        retrying[key] = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.retrying[key] = nil
            await self.save(key)
        }
    }

    // MARK: - a network process started again

    nonisolated static func networkProcess(of store: WKWebsiteDataStore) -> Int32 {
        let ask = NSSelectorFromString("_networkProcessIdentifier")
        guard store.responds(to: ask) else { return 0 }
        typealias Get = @convention(c) (AnyObject, Selector) -> Int32
        return unsafeBitCast(store.method(for: ask), to: Get.self)(store, ask)
    }

    /// Whether the store's network process is another than the one last
    /// seen running (none running counts as another); notes the one now.
    /// Nothing to compare with the first time, or while none was seen yet.
    private func restarted(_ key: String) -> Bool {
        guard let store = watched[key] else { return false }
        let now = Self.networkProcess(of: store)
        let before = networkSeen[key] ?? 0
        if now != 0 { networkSeen[key] = now }
        return before != 0 && now != before
    }

    private func bringBackIfRestarted(_ key: String, then go: @escaping @MainActor () -> Void) {
        if watched[key] != nil, restarted(key), let back = written[key]?.fresh(), !back.isEmpty { restore(key, back) }
        gate.pass(key, go)
    }

    /// `back`, those of it the store has nothing newer of, set back, and the
    /// process they now live in noted; the store's pages wait meanwhile.
    /// Not once anything has been forgotten since: "Sign out of everything"
    /// or a deleted space in the middle stops it there.
    /// `then`: once they are set, or there was nothing to set.
    private func restore(_ key: String, _ back: [HTTPCookie], then: (@MainActor () -> Void)? = nil) {
        guard let store = watched[key] else { then?(); return }
        let jar = store.httpCookieStore
        // What to set back, and the generation it belongs to, taken now:
        // a save meanwhile can't empty it, a forget meanwhile ends it.
        let asked = generation[key, default: 0]
        gate.begin(key)
        let fill: @MainActor ([HTTPCookie]) -> Void = { [weak self] present in
            guard let self else { return }
            let still = self.generation[key, default: 0] == asked && self.watched[key] === store
            let missing = still ? SavedCookies.missing(back, from: present) : []
            var left = missing.count
            let done: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                let now = Self.networkProcess(of: store)
                if now != 0 { self.networkSeen[key] = now }
                self.gate.end(key)
                then?()
            }
            guard left > 0 else { return done() }
            for cookie in missing {
                jar.setCookie(cookie) {
                    left -= 1
                    if left == 0 { done() }
                }
            }
        }
        // WebKit's network process first, started if none runs, as at a
        // launch: without one the jar says it is empty, whatever is on the
        // disk, and the old cookies went back in beside the newer ones.
        // Asking for its number starts it, and the read then waits for it.
        _ = Self.networkProcess(of: store)
        // Asked now, and the cookies sent in the step the answer comes in,
        // with no turn of the main thread in between: on a Mac so busy
        // starting up that the pages' second runs out first, they are still
        // ahead of the page.
        jar.getAllCookies { [weak self] present in
            // Pages did go ahead: what they have set since is newer than
            // the file, so the jar is read again.
            if self?.gate.passed(key) == true { jar.getAllCookies(fill) } else { fill(present) }
        }
    }

    // MARK: - a copy for a new space

    /// One copy on its way: the sites it has brought, and whether it is over.
    @MainActor
    private final class CopyRun {
        var brought: Set<String>?
        var over = false
    }

    private func copy(from source: WKWebsiteDataStore, to store: WKWebsiteDataStore,
                      then done: @escaping @MainActor (Copied) -> Void) {
        let from = Self.key(source), to = Self.key(store)
        // Only ever between two stores that stay and are followed here: a
        // private window's is neither.
        guard from != to, watched[from] === source, watched[to] === store else { return done(.failed) }
        gate.begin(to)
        let run = CopyRun(), asked = generation[to, default: 0]
        // Signed out of everything since, or the space deleted: what was
        // read is what was being cleared, and none of it goes in after.
        let wanted: @MainActor () -> Bool = { [weak self] in
            self?.watched[to] === store && self?.generation[to, default: 0] == asked
        }
        let finish: @MainActor (Copied) -> Void = { [weak self] outcome in
            guard let self, !run.over else { return }
            run.over = true
            let stopped = !wanted()
            // Given up on: what is still on its way isn't put in later either.
            if outcome == .failed, !stopped { generation[to, default: 0] += 1 }
            gate.end(to)
            // Into the file for the next launch: WebKit announces no change
            // in a store like this one.
            changed(to)
            arm(to)
            done(stopped ? .stopped : outcome)
        }
        // A network process that doesn't answer doesn't leave the space
        // waiting for it.
        DispatchQueue.main.asyncAfter(deadline: .now() + SignInCopy.limit) {
            MainActor.assumeIsolated { finish(run.brought.map(Copied.copied) ?? .failed) }
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            // The session cookies of the last run may still be on their way
            // into the one copied from.
            bringBackIfRestarted(from) {}
            await gate.over(from)
            let clean = generation[from, default: 0]
            async let storage = SignInCopy.storage(of: source)
            let cookies = SignInCopy.cookies(of: await source.httpCookieStore.allCookies())
            // A site cleared there meanwhile isn't brought here.
            guard generation[from, default: 0] == clean, clearing[from] == nil else { return finish(.failed) }
            // Nor anything into a space signed out of or deleted while the
            // cookies were read, or given up on by then: `restore` below only
            // knows of a forget that comes after it has begun.
            guard wanted() else { return finish(.stopped) }
            // As at a launch: nothing over what a page has set here since.
            await withCheckedContinuation { (set: CheckedContinuation<Void, Never>) in
                self.restore(to, cookies) { set.resume() }
            }
            guard SignInCopy.arrived(cookies, in: await store.httpCookieStore.allCookies()) else { return finish(.failed) }
            run.brought = SignInCopy.sites(of: cookies)
            for data in await storage {
                guard !run.over, wanted() else { break }
                await SignInCopy.put(data, in: store)
            }
            finish(.copied(run.brought ?? []))
        }
    }

    // MARK: - the file

    nonisolated private static func read(_ key: String) -> SavedCookies? {
        guard let data = try? Data(contentsOf: file(key)) else { return nil }
        return try? JSONDecoder().decode(SavedCookies.self, from: data)
    }

    nonisolated private static func remove(_ key: String) { remove(file(key)) }

    nonisolated private static func remove(_ target: URL) {
        try? FileManager.default.removeItem(at: target)
        clearLeftovers(target)
    }

    /// `site`'s cookies out of the file at `target`, which holds `saved`:
    /// what it holds now, or nil once it is gone. One that can't be written
    /// again goes whole: the other sites' are in the jar still, to be saved
    /// from there, and this one's must not come back.
    nonisolated static func take(_ site: String, outOf saved: SavedCookies, at target: URL) -> SavedCookies? {
        let rest = saved.without(site)
        if rest.same(as: saved) { return saved }
        if !rest.cookies.isEmpty, write(rest, to: target) { return rest }
        remove(target)
        return nil
    }

    /// A half-written copy a crash left beside the file holds the cookies
    /// too: it goes with the file, and at the next launch.
    nonisolated private static func clearLeftovers(_ target: URL) {
        let folder = target.deletingLastPathComponent()
        let prefix = ".\(target.lastPathComponent)."
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else { return }
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(".writing") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    /// Written beside it, for this user alone from the first byte, and put in
    /// its place; never in a backup.
    /// True once the file holds `saved`; false if it couldn't be written
    /// (a full disk), the file left as it was and nothing beside it.
    @discardableResult
    nonisolated private static func write(_ saved: SavedCookies, _ key: String) -> Bool {
        write(saved, to: file(key))
    }

    nonisolated static func write(_ saved: SavedCookies, to target: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(saved) else { return false }
        let folder = target.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let aside = folder.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).writing")
        // createFile writes the bytes and closes; a short write on a full
        // disk fails it, and leaves the half-written copy, which goes.
        guard FileManager.default.createFile(atPath: aside.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            try? FileManager.default.removeItem(at: aside)
            return false
        }
        var url = aside
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        guard rename(aside.path, target.path) == 0 else {
            try? FileManager.default.removeItem(at: aside)
            return false
        }
        return true
    }
}
