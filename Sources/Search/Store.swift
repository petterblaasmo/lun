import AppKit
import CryptoKit
import Foundation
import WebKit

// Where everything this browser keeps is kept.
//
// One place, and one rule: a run started for testing never touches the folder
// or the settings of the browser somebody is actually using. Sharing them once
// cost a person their pinned tabs, which is not a mistake worth being able to
// make twice.

enum Store {
    /// A run is a test run if it says so, or if it is being run straight out
    /// of the build folder rather than from an installed app. The second half
    /// is not belt and braces: a development build launched from a terminal
    /// once wrote over somebody's real session, and asking a person to
    /// remember a flag is not a safeguard.
    ///
    /// Asked a hundred thousand times in a launch's first seconds with
    /// hundreds of tabs: read with getenv, not ProcessInfo's environment,
    /// which is a fresh dictionary of every variable at each call (13 MB
    /// allocated and freed again in ten seconds at 400 tabs), and still
    /// read each time, as a unit test sets SEARCH_PROBE before its world.
    ///
    /// A dev build is one too, however it is opened: see `devBuild`.
    static var testing: Bool { getenv("SEARCH_PROBE") != nil || fromBuildFolder || devBuild }
    private static let fromBuildFolder = Bundle.main.executablePath?.contains("/.build/") == true

    /// Lun's own identifier: only a release's build has it (build.sh).
    static let ownIdentifier = "com.lunbrowser.lun"
    /// Every other build's. An app of its own to macOS, which then never
    /// hands it a link meant for the Lun in Applications.
    static let devIdentifier = "com.lunbrowser.lun.dev"
    /// A dev build: never the browser somebody is using. Opened with no
    /// world named (a double-click in the Finder) it is in the world "dev",
    /// where ./dev.sh keeps its own, and not in the real Lun's folder.
    static let devBuild = Bundle.main.bundleIdentifier == devIdentifier

    /// The world for what SEARCH_PROBE asks: nothing, 1 and "test" are the
    /// test world, or "dev" in a dev build nobody named a world for.
    static func world(asked: String?, dev: Bool) -> String {
        let name = (asked ?? "").lowercased()
            .filter { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "-" }
        if asked == nil, dev { return "dev" }
        return name.isEmpty || name == "1" || name == "test" ? "test" : name
    }

    /// Which test world a test run lives in. SEARCH_PROBE=1, or a run from
    /// the build folder, is the test world, "Lun (test)". SEARCH_PROBE=
    /// <name> is a world of its own, "Lun (<name>)", with settings and
    /// WebKit stores of its own: two sessions testing at once, or a
    /// measurement that needs a browser nobody has installed anything in,
    /// never borrow each other's. Nil for the browser somebody is using.
    static let world: String? = {
        guard testing else { return nil }
        return world(asked: ProcessInfo.processInfo.environment["SEARCH_PROBE"], dev: devBuild)
    }()

    /// A test run there to be weighed and timed rather than driven
    /// (SEARCH_MEASURE beside SEARCH_PROBE). It keeps what the shipped
    /// browser does where test runs otherwise differ — hidden pages slowed
    /// the way WebKit slows them, App Nap left to macOS — so what gets
    /// measured is what people get.
    static var measuring: Bool {
        testing && getenv("SEARCH_MEASURE") != nil
    }

    /// Cookies, sign-ins, caches. WebKit keeps its default store per bundle,
    /// not per folder, so a test run got every site already signed in — and
    /// "sign out of everything" in a test run signed the real browser out.
    /// A test run gets a store of its own, under a fixed name so it persists
    /// between probes the way the real one does. Wiping the test store is
    /// then as safe as wiping its folder.
    /// A folder of its own (--user-data-dir) has a store of its own too,
    /// whatever the run: WebKit's default one is every folder's.
    static var websites: WKWebsiteDataStore {
        if userDataDirectory != nil { return WKWebsiteDataStore(forIdentifier: webKitID(probeStore(1))) }
        guard testing, !ownContainer else { return .default() }
        return WKWebsiteDataStore(forIdentifier: probeStore(1))
    }

    /// The folder named with --user-data-dir (UserDataDirectory.swift), nil
    /// for the usual one. Read before anything else is (SearchApp.init); a
    /// folder that can't be used stops the launch with what was wrong,
    /// rather than falling back to the usual one without a word.
    static let userDataDirectory: URL? = {
        do {
            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            guard let asked = try UserDataDirectory.parse(CommandLine.arguments, workingDirectory: cwd) else { return nil }
            return try UserDataDirectory.prepare(asked)
        } catch {
            fputs("Lun: \(error)\n", stderr)
            exit(EXIT_FAILURE)
        }
    }()

    /// The identifier WebKit keeps a store under. WebKit keeps every
    /// store of this app in one place whatever the folder, so with a
    /// folder of its own each identifier — a profile's, a space's — is
    /// mixed with the folder's path: two folders never share sign-ins,
    /// though both have a first space with the same id. Without one,
    /// unchanged, so nobody's stores move.
    static func webKitID(_ id: UUID, root: URL? = userDataDirectory) -> UUID {
        guard let root else { return id }
        let input = Data("\(root.path)|\(id.uuidString.lowercased())".utf8)
        var bytes = Array(SHA256.hash(data: input).prefix(16))
        // A version 5 (name-based) UUID, as RFC 4122 lays them out.
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// Settings › Privacy › Prevent cross-site tracking, turned off. WebKit's
    /// tracking prevention, as in Safari, clears what a site it has seen
    /// redirect you — a sign-in through Google or Apple, say — left in local
    /// storage once you haven't opened it for a week or a month of use, and a
    /// site it counts as a tracker loses its cookies too: you are signed out.
    /// Turned off, that stops, and so does the rest of it: a site framed in
    /// another gets its cookies again, so trackers can follow you across
    /// sites, as in Chrome. On unless turned off; until then its flag is not
    /// touched.
    @MainActor static var keepsSignIns = false {
        didSet {
            guard keepsSignIns != oldValue else { return }
            Spaces.everyStore.forEach(followSignIns)
        }
    }

    /// The switch through a name outside the public framework — Safari's
    /// "Prevent cross-site tracking" is the same one.
    @MainActor static func followSignIns(_ store: WKWebsiteDataStore) {
        guard networking else { owedSignIns.add(store); return }
        followCookies(store)
        let set = NSSelectorFromString("_setResourceLoadStatisticsEnabled:")
        guard store.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(store.method(for: set), to: Setter.self)(store, set, !keepsSignIns)
    }

    /// Something done to a page through Search's own controls on its behalf
    /// — the floating video's play, pause and skip, the player at the foot
    /// of the sidebar, ⇧⌘M — counted as using the site, as a click on the
    /// page is. Tracking prevention (above) wipes a site it counts as a
    /// tracker once nobody has used it for 30 days, and youtube.com, framed
    /// on every other site, is one: someone who only ever watched, pausing
    /// from the floating video, was signed out every few weeks. A script
    /// run in the page never counts, even with the gesture WebKit lends it
    /// (measured), so it is told so through a name outside the public
    /// framework, the one Safari's own testing uses. Only for a site's own
    /// http(s) page, and only while tracking prevention is on.
    @MainActor static func interacted(with web: WKWebView) {
        guard !keepsSignIns, let url = web.url else { return }
        interacted(with: url, in: web.configuration.websiteDataStore)
    }

    @MainActor static func interacted(with url: URL, in store: WKWebsiteDataStore, done: @escaping () -> Void = {}) {
        let log = NSSelectorFromString("_logUserInteraction:completionHandler:")
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host() != nil,
              store.responds(to: log) else { return done() }
        typealias Log = @convention(c) (AnyObject, Selector, NSURL, @escaping @convention(block) () -> Void) -> Void
        unsafeBitCast(store.method(for: log), to: Log.self)(store, log, url as NSURL, done)
    }

    /// Off, the store's cookie policy is Always too: left as it was, it took
    /// cookies only from the page's own site, and a site framed in another —
    /// a Kaltura video in a Brightspace course — still got none. WebKit keeps
    /// the policy with the store, so it is set back when the switch is on, and
    /// at launch for every store, which an earlier run may have left at Always.
    @MainActor static func followCookies(_ store: WKWebsiteDataStore) {
        guard networking else { owedCookies.add(store); return }
        // Its session cookies from the last run, before the first page is
        // loaded into it (SessionCookies.swift).
        SessionCookies.keep(store)
        let jar = store.httpCookieStore
        let policy = NSSelectorFromString("_setCookieAcceptPolicy:completionHandler:")
        guard jar.responds(to: policy) else { return }
        typealias Policy = @convention(c) (AnyObject, Selector, UInt, @escaping @convention(block) () -> Void) -> Void
        let accept: HTTPCookie.AcceptPolicy = keepsSignIns ? .always : .onlyFromMainDocumentDomain
        unsafeBitCast(jar.method(for: policy), to: Policy.self)(jar, policy, accept.rawValue) {}
    }

    /// Whether anything has needed WebKit's network process yet. Telling a
    /// store its cookie policy starts that process, and it was told at
    /// launch: a browser at rest on a new tab ran com.apple.WebKit.Networking
    /// (5.7 MB) for nothing. Until a page is restored at launch, the first
    /// click or key (`networkOnFirstInput`), a link from another app, the
    /// first page view, an extension's loading or a download (`network()`),
    /// what the stores are to be told waits here, and is told then, before
    /// anything loads into them.
    @MainActor private(set) static var networking = false
    @MainActor private static let owedCookies = NSHashTable<WKWebsiteDataStore>.weakObjects()
    @MainActor private static let owedSignIns = NSHashTable<WKWebsiteDataStore>.weakObjects()

    /// Called before anything is loaded into a website store: from then on
    /// stores are told at once, and those that waited are told now.
    @MainActor static func network() {
        guard !networking else { return }
        networking = true
        SameOwnerSites.install()
        if let monitor = firstInput { NSEvent.removeMonitor(monitor) }
        firstInput = nil
        let signIns = owedSignIns.allObjects
        let cookies = owedCookies.allObjects.filter { !owedSignIns.contains($0) }
        owedSignIns.removeAllObjects()
        owedCookies.removeAllObjects()
        signIns.forEach(followSignIns)
        cookies.forEach(followCookies)
        // Every store there is, not only those still waiting above: their
        // session cookies from the last run come back before the page loads.
        Spaces.everyStore.forEach(SessionCookies.keep)
    }

    /// Started cold with the first page, WebKit's network process held it
    /// back about 110 ms (the page's own process waits for it before it can
    /// start), so it is started at the first sign of one coming: a click or
    /// a key anywhere in Search, ahead of the button's release or the Return
    /// that loads it. A browser left alone on its new tab never starts it.
    /// Measured (Tests/mem_at_rest.py --page): typed into the new tab, the
    /// first page is as quick as before; asked for with no click or key
    /// first (a link from another app, an agent), it is ~110 ms later, once.
    @MainActor private static var firstInput: Any?

    @MainActor static func networkOnFirstInput() {
        guard !networking, firstInput == nil else { return }
        firstInput = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { event in
            MainActor.assumeIsolated { network() }
            return event
        }
    }

    /// A test copy of the app under a bundle id of its own has a WebKit
    /// container of its own too, so it can use WebKit's default store and
    /// extension configuration — the ones the real browser uses, which
    /// differ from stores made by identifier in how long extension workers
    /// are let live. Not a dev build, whose worlds all share its container
    /// and so keep stores of their own in it, as they did under Lun's own.
    static var ownContainer: Bool { ownContainer(Bundle.main.bundleIdentifier) }

    static func ownContainer(_ identifier: String?) -> Bool {
        identifier != ownIdentifier && identifier != devIdentifier
    }

    /// The fixed identifiers of a test world's WebKit stores: 1 for websites,
    /// 2 for extensions. The test world's are 5E4C0000-0000-4000-8000-00000000000k,
    /// the ones fresh.sh wipes; a named world puts a hash of its name (FNV-1a,
    /// 32 bits) in place of the second and third groups of zeros, so each
    /// keeps its own from one run to the next.
    static func probeStore(_ kind: UInt32) -> UUID {
        var hash: UInt32 = 0
        if let world, world != "test" {
            hash = 2_166_136_261
            for byte in world.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        }
        let text = String(format: "5E4C%04X-%04X-4000-8000-%012X", hash >> 16, hash & 0xFFFF, kind)
        return UUID(uuidString: text)!
    }

    /// Lun's own, never Search's: the two run beside each other, so nothing
    /// is moved or copied here from the browser it came from.
    static let folder: URL = {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let root = userDataDirectory
            ?? support.appendingPathComponent(world.map { "Lun (\($0))" } ?? "Lun", isDirectory: true)
        // Before anything in it is read: one Lun per folder (InstanceLock).
        // Not for a test world, whose probes start and stop Luns of their own
        // and never a person's; a folder named on purpose is held even then.
        if holdsLock(testing: testing, named: userDataDirectory != nil) { InstanceLock.hold(root) }
        return root
    }()

    static func holdsLock(testing: Bool, named: Bool) -> Bool { named || !testing }

    static func file(_ name: String) -> URL {
        folder.appendingPathComponent(name)
    }

    /// A file that didn't decode is set aside rather than overwritten the
    /// next time something is saved over it — bookmarks, history and a
    /// session are the kind of thing nobody wants to lose to a bad read with
    /// no trace of what was there. Failing to move it is fine: the read
    /// already came back empty either way, and there's nothing further to
    /// do about a folder that won't take a rename.
    static func quarantine(_ file: URL) {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        var stamp = Int(Date().timeIntervalSince1970)
        func aside() -> URL {
            file.deletingLastPathComponent()
                .appendingPathComponent("\(file.deletingPathExtension().lastPathComponent).unreadable-\(stamp).json")
        }
        // Two of one file in the same second: neither takes the other's name.
        while FileManager.default.fileExists(atPath: aside().path) { stamp += 1 }
        try? FileManager.default.moveItem(at: file, to: aside())
    }

    /// A list read whole at launch and written whole at every change: what
    /// `decode` makes of it, or nil when there is nothing to read. One that
    /// is there but doesn't read is set aside (quarantine) before anything
    /// is saved: read as empty and written over at the next change, it took
    /// everything it held with it. If it can't be set aside it is `held`,
    /// until a save finds that it can (mayWrite). An empty file has nothing
    /// to keep, and is as good as none.
    ///
    /// For one of the files that hold the shape of the browser there are
    /// copies (Backups): the newest that reads takes its place, and is what
    /// is read. Held, it is what is read all the same.
    ///
    /// A file that wouldn't open is not a file that is damaged. With every
    /// file open that Lun may have, or the Mac, there is one kept back for
    /// this (Spare), and it is tried for half a second, a wait there is only
    /// then. After that it is set aside as any other, whole as it is: left
    /// where it was for the next launch, nothing of this run could be saved,
    /// and a day of tabs would go for one bad moment. Anything else (no
    /// permission, a disk error) will be the same in a moment, and is set
    /// aside at once, which asks nothing of what is in the file.
    ///
    /// `open` is how the file is read, for a test or the history's own.
    static func read<T>(_ file: URL, _ decode: (Data) -> T?, from open: (URL) throws -> Data = { try Data(contentsOf: $0) }) -> T? {
        // As it was last saved: when that save is still on its way it lands
        // first, and when the disk was full it is the save, not the older
        // file (see Disk).
        if let kept = Disk.waiting(for: file).flatMap(decode) { return kept }
        // From the first list a launch reads, while there still is one.
        let spare = spare
        // With no lock held: the history is read this way beside everything
        // else a launch reads, and takes a good part of a second.
        var found = look(at: file, decode, open)
        for pause: useconds_t in [0, 10_000, 40_000, 150_000, 300_000] {
            guard case .shut(let why) = found, passing(why) else { break }
            usleep(pause)
            found = spare.lent { look(at: file, decode, open) }
        }
        if case .kept(let value) = found { return value }
        reading.lock()
        defer { reading.unlock() }
        // Once more, now that nobody else is at it: another thread may have
        // set the same file aside since, and a new one be in its place.
        found = spare.lent { look(at: file, decode, open) }
        switch found {
        case .kept(let value): return value
        case .missing:
            stuck.remove(file)
            return nil
        case .empty, .damaged, .shut: break
        }
        // Found before the file is moved, so there is no moment with neither.
        let copy = spare.lent { Backups.newest(of: file, decode) }
        if synced.contains(file.lastPathComponent), !misread.contains(file.lastPathComponent) {
            misread.append(file.lastPathComponent)
        }
        if case .empty = found {
            if copy == nil { return nil }
        } else {
            // Read again and again in a run, and tried once: from then on by
            // the saves.
            guard !stuck.contains(file) else { return copy?.value }
            quarantine(file)
            let moved = !FileManager.default.fileExists(atPath: file.path)
            if !moved { stuck.insert(file) }
            NSLog("Lun: %@ didn't read; %@", file.lastPathComponent,
                  moved ? "set aside" : "it couldn't be set aside, and isn't written over")
        }
        if let copy, !stuck.contains(file) {
            let data = copy.data
            Disk.write(file, now: true) { data }
            NSLog("Lun: %@ is back as its newest copy has it", file.lastPathComponent)
        }
        return copy?.value
    }

    /// The lists both syncs carry that didn't read, until a sync has met
    /// them (Sync.pass, ICloudSync.recover). One that is back as an older
    /// copy has it, or isn't back at all, lacks what this Mac had since; a
    /// sync that took that for deleted here would delete it on every other
    /// Mac. In the settings, as Lun can quit before a sync has run.
    static var misread: [String] {
        get { settings.stringArray(forKey: "lists.misread") ?? [] }
        set { settings.set(newValue.isEmpty ? nil : newValue, forKey: "lists.misread") }
    }
    private static let synced = ["spaces.json", "pins.json", "pin-folders.json", SpaceTrail.name]

    private enum Found<T> {
        case missing, empty, kept(T), damaged
        /// There, and wouldn't open: the system's word for why, if it gave one.
        case shut(Int32?)
    }

    private static func look<T>(at file: URL, _ decode: (Data) -> T?, _ open: (URL) throws -> Data) -> Found<T> {
        guard FileManager.default.fileExists(atPath: file.path) else { return .missing }
        do {
            let data = try open(file)
            if let kept = decode(data) { return .kept(kept) }
            return data.isEmpty ? .empty : .damaged
        } catch {
            let error = error as NSError
            let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError ?? error
            return .shut(cause.domain == NSPOSIXErrorDomain ? Int32(cause.code) : nil)
        }
    }

    /// Whether a file that wouldn't open says nothing about the file.
    private static func passing(_ why: Int32?) -> Bool {
        why.map { [EMFILE, ENFILE, ENOMEM, EINTR, EAGAIN].contains($0) } ?? false
    }

    /// Whether a file `read` couldn't read nor set aside is still there:
    /// nothing is written over it then (mayWrite), and it isn't removed.
    /// What it would have held may be used as it is in memory meanwhile.
    static func held(_ file: URL) -> Bool {
        reading.lock()
        defer { reading.unlock() }
        guard stuck.contains(file) else { return false }
        if FileManager.default.fileExists(atPath: file.path) { return true }
        // Gone since, by hand or with what it was for: the next one written
        // in its place is this run's own.
        stuck.remove(file)
        return false
    }

    /// Asked before a list is saved. The list in memory came from not reading
    /// the file that is held, so it is never put over it; but nothing of a
    /// run would be saved while it lay there. So each save tries once more to
    /// set it aside, and the first that can goes on. What is there by then
    /// may read well, mended by hand or by the disk's own coming back: it is
    /// set aside all the same, as this list was made without it.
    static func mayWrite(_ file: URL) -> Bool {
        reading.lock()
        defer { reading.unlock() }
        guard held(file) else { return true }
        quarantine(file)
        guard !held(file) else { return false }
        NSLog("Lun: %@ could be set aside after all, and is saved again", file.lastPathComponent)
        return true
    }

    /// Nothing held, as at a launch: a test's.
    static func holdNothing() {
        reading.lock()
        defer { reading.unlock() }
        stuck = []
    }

    /// Taken again by its own thread: `read` may write a file as it reads it.
    private static let reading = NSRecursiveLock()
    nonisolated(unsafe) private static var stuck: Set<URL> = []

    /// One file open from the start, let go of for as long as it takes to
    /// read or write another. An app may have 256 open, as macOS starts it;
    /// at that, nothing opens, and every list there is would read as damaged
    /// and every save go nowhere, for as long as it lasts.
    final class Spare: @unchecked Sendable {
        /// -1 with none, lent or not to be had. Under `reading`.
        private var descriptor = Spare.take()

        private static func take() -> Int32 { Darwin.open("/dev/null", O_RDONLY | O_CLOEXEC) }

        func lent<T>(_ work: () -> T) -> T {
            reading.lock()
            defer { reading.unlock() }
            if descriptor >= 0 { close(descriptor) }
            descriptor = -1
            defer { if descriptor < 0 { descriptor = Spare.take() } }
            return work()
        }
    }
    static let spare = Spare()

    /// Settings live apart too: a test that changes what the tabs wear or
    /// where the tabs go must not change yours.
    /// A folder of its own (--user-data-dir) has settings of its own,
    /// named after the folder, so it opens with the same ones next time.
    static let settings: UserDefaults = {
        if let userDataDirectory {
            guard let own = suite(settingsSuite(for: userDataDirectory)) else {
                fputs("Lun: couldn't make settings for \(userDataDirectory.path)\n", stderr)
                exit(EXIT_FAILURE)
            }
            return own
        }
        guard testing else { return .standard }
        return suite(world == "test" ? "com.lunbrowser.lun.test" : "com.lunbrowser.lun.test.\(world ?? "")") ?? .standard
    }()

    /// Settings kept apart from the browser's own, by their name. The unit
    /// tests put a store in memory here (TestWorld.enter), before anything
    /// is read: a run of them then leaves no settings file, and takes no
    /// place in macOS's settings service, which has 512 for every app.
    nonisolated(unsafe) static var suite: (String) -> UserDefaults? = { UserDefaults(suiteName: $0) }

    static func settingsSuite(for root: URL) -> String {
        let digest = SHA256.hash(data: Data(root.path.utf8)).map { String(format: "%02x", $0) }.joined()
        return "com.lunbrowser.lun.data.\(digest)"
    }
}

/// Files written in the background, one at a time and the newest last.
///
/// Each save used to go to a concurrent queue on its own: two saves of the
/// same file a moment apart could land in either order, and the session
/// written at quit could be overwritten by an older one still on its way —
/// yesterday's tabs coming back instead of today's. Here every write joins
/// a serial queue, and a write that a newer one of the same file has
/// overtaken is dropped, including when the newer one was written at once
/// on the way out.
///
/// What holds, whichever thread asks and whichever queue writes
/// (DiskTests):
/// - the newest write asked for of a file is the one left on disk;
/// - a file that didn't read is never written over: it is set aside first,
///   and with that not to be done nothing is written (Store.mayWrite);
/// - a write overtaken before its turn is never encoded;
/// - the file is whole at every moment, the old one or the new: each write
///   is made beside it and renamed into its place, so a crash halfway
///   through leaves the old file as it was;
/// - a read after `settle` finds the write this thread last asked for.
///
/// A write that fails (a full disk, nearly always) takes what it got down
/// away again, leaves the old file as it was, and waits here to be tried
/// again, 5 s later and then more and more slowly (`owed`), until it lands or
/// a newer one of the same file takes its place. Meanwhile the disk has the
/// older file, so a read in this run asks `contents`, which is the write
/// that waits: a space gone back to has the tabs it was left with, not the
/// ones from when there was last room. While tries keep failing the windows
/// say so (`trouble`, SavingLine.swift).
enum Disk {
    private static let queue = DispatchQueue(label: "search.disk", qos: .utility)
    /// The rows of tabs and the windows: small, asked for at every tab
    /// closed or moved, and wanted on disk within the moment. A queue of
    /// their own, so they are never behind the history or the bookmarks,
    /// which can take a good part of a second.
    private static let brisk = DispatchQueue(label: "search.disk.brisk", qos: .userInitiated)
    private static let lock = NSLock()
    /// The newest write asked for, by file.
    nonisolated(unsafe) private static var newest: [URL: Int] = [:]
    nonisolated(unsafe) private static var count = 0
    /// The newest write of a file, or its removal, while it is still on a
    /// queue: which one, and on which queue (see settle).
    nonisolated(unsafe) private static var unwritten: [URL: (turn: Int, brisk: Bool)] = [:]

    /// A write that failed, to be tried again: what `write` was asked for,
    /// and its `put`.
    private struct Owed {
        let turn: Int
        let brisk: Bool
        let behind: Bool
        let encode: @Sendable () -> Data?
        let put: @Sendable () -> Void
        /// Said of one that only waits for another, too, whose own is there.
        var why = Trouble.other
    }
    /// The newest write of each file that failed, until it lands or is
    /// overtaken.
    nonisolated(unsafe) private static var owed: [URL: Owed] = [:]
    /// How often each file's writes have failed since one landed, by path.
    nonisolated(unsafe) private static var retries = CookieWriteRetries()
    /// The try each file waits for, by number: one at a time, however many
    /// writes of it fail meanwhile. One called off finds another number here.
    nonisolated(unsafe) private static var clocks: [URL: Int] = [:]
    /// Files whose first try again failed too, and why.
    nonisolated(unsafe) private static var failing: [URL: Trouble] = [:]
    /// The waits between tries, cut short by the tests.
    nonisolated(unsafe) static var pace: Double = 1

    /// Why nothing can be saved.
    enum Trouble: Equatable {
        case full, other

        init(_ code: Int32) { self = code == ENOSPC || code == EDQUOT ? .full : .other }
    }

    /// What keeps files from being saved, once a try again has failed too: a
    /// disk with no room for a moment is nothing to tell anyone. Nil again
    /// when every file has landed.
    static var trouble: Trouble? {
        lock.lock()
        defer { lock.unlock() }
        return failing.values.contains(.full) ? .full : failing.values.first
    }
    /// Set on both queues: a read from inside a write has nothing to wait for.
    private static let onQueue: DispatchSpecificKey<Bool> = {
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        brisk.setSpecific(key: key, value: true)
        return key
    }()

    /// `encode` runs where the write does. `now` writes on the calling
    /// thread: quitting doesn't wait for a queue. `brisk`, for a small file
    /// wanted on disk within the moment (see the queue). `behind`, for one
    /// that speaks of what is in the others: it isn't written while a save of
    /// any of those has failed and waits, but after them.
    static func write(_ file: URL, now: Bool = false, brisk: Bool = false, behind: Bool = false, _ encode: @escaping @Sendable () -> Data?) {
        // One that is there and didn't read, nor could be set aside: here,
        // for every list there is, rather than remembered by each of them.
        guard Store.mayWrite(file) else { return }
        lock.lock()
        count += 1
        let turn = count
        newest[file] = turn
        unwritten[file] = now ? nil : (turn, brisk)
        owed[file] = nil
        lock.unlock()
        // Overtaken: something newer of this file was asked for since.
        let current: @Sendable () -> Bool = {
            lock.lock()
            defer { lock.unlock() }
            return newest[file] == turn
        }
        @Sendable func put() {
            guard current() else { return }
            let owing = Owed(turn: turn, brisk: brisk, behind: behind, encode: encode, put: put)
            if behind, waits(file, owing) { return }
            guard let data = encode() else { return }
            // Written beside it with no lock held, and only put in its place
            // under the lock: held for the whole write, a write at once on the
            // main thread waited for whatever was being written in the
            // background — the whole history, say.
            let folder = file.deletingLastPathComponent()
            let aside = folder.appendingPathComponent(".\(file.lastPathComponent).\(turn).writing")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let first = lay(data, at: aside, barrier: brisk)
            let refused = first == EMFILE || first == ENFILE ? Store.spare.lent { lay(data, at: aside, barrier: brisk) } : first
            // Its copies, with no lock held: the last runs after the rename.
            if refused == nil { Backups.before(replacing: file, with: data.count) }
            defer { if refused == nil { Backups.wrote(file, data.count) } }
            lock.lock()
            defer { lock.unlock() }
            if refused == nil, newest[file] == turn, rename(aside.path, file.path) == 0 {
                // Written.
                landed(file)
                return
            }
            let code = refused ?? errno
            // Overtaken, or failed: either way nothing is left beside it.
            try? FileManager.default.removeItem(at: aside)
            if newest[file] == turn {
                // Failed.
                missed(file, owing, code, now: now)
            }
        }
        if now {
            put()
        } else {
            (brisk ? Disk.brisk : queue).async {
                put()
                lock.lock()
                if unwritten[file]?.turn == turn { unwritten[file] = nil }
                lock.unlock()
            }
        }
    }

    /// `data` whole in a file of its own at `aside`: nil, or why not, with
    /// what there was room for still there.
    ///
    /// `barrier`: for the rows of tabs and the windows. The bytes are on
    /// their way to the disk before anything written after them, the rename
    /// among it: without it, nothing says a power cut can't leave the new
    /// name on a file whose contents never came. Far cheaper than waiting
    /// for the disk to have it all (F_FULLFSYNC), and off the main thread but
    /// for the last save of a quit. A volume that doesn't know it does
    /// without.
    private static func lay(_ data: Data, at aside: URL, barrier: Bool) -> Int32? {
        let descriptor = open(aside.path, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, mode_t(0o666))
        guard descriptor >= 0 else { return errno }
        var refused: Int32? = data.withUnsafeBytes { bytes in
            var written = 0
            while written < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + written, min(bytes.count - written, 1 << 30))
                if count > 0 { written += count } else if count == 0 { return EIO } else if errno != EINTR { return errno }
            }
            return nil
        }
        if refused == nil, barrier, fcntl(descriptor, F_BARRIERFSYNC) != 0, [ENOSPC, EDQUOT, EIO].contains(errno) { refused = errno }
        // Some volumes only say here that there was no room.
        if close(descriptor) != 0, refused == nil, errno != EINTR { refused = errno }
        return refused
    }

    /// Whether a write that goes `behind` the others has to wait for one:
    /// it is then tried as soon as that one has landed.
    private static func waits(_ file: URL, _ write: Owed) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard newest[file] == write.turn, owed.contains(where: { $0.key != file && !$0.value.behind }) else { return false }
        owed[file] = write
        return true
    }

    // MARK: writes that failed (all with the lock held)

    /// A write of `file` is on disk, or the file is to go: nothing of it
    /// waits any more. If it had been failing there may be room again, so
    /// what else waits is tried now, and not up to five minutes from now with
    /// the line still up.
    private static func landed(_ file: URL) {
        owed[file] = nil
        guard retries.failures[file.path] != nil else { return }
        retries.succeeded(file.path)
        clocks[file] = nil
        if failing.removeValue(forKey: file) != nil { tell() }
        for other in owed.keys { tryAgain(other, after: 0) }
        if retries.failures.isEmpty { NSLog("Lun: nothing waits to be saved any more") }
    }

    private static func missed(_ file: URL, _ write: Owed, _ code: Int32, now: Bool) {
        // Said once, not for each file and each try: a full disk takes them
        // all. And for a write at once, which may be the last of a quit.
        if retries.failures.isEmpty || (now && owed[file]?.turn != write.turn) {
            NSLog("Lun: couldn't save %@: %@ (%d)", file.lastPathComponent, String(cString: strerror(code)), code)
        }
        var write = write
        write.why = Trouble(code)
        owed[file] = write
        // Another write of a file that is waiting for its next try already:
        // that try is this one's now, no sooner and no later.
        guard clocks[file] == nil else { return }
        let wait = retries.failed(file.path)
        if retries.failures[file.path] ?? 0 > 1, failing.updateValue(Trouble(code), forKey: file) != Trouble(code) { tell() }
        tryAgain(file, after: wait)
    }

    private static func tryAgain(_ file: URL, after wait: TimeInterval) {
        guard let write = owed[file] else { return }
        count += 1
        let clock = count
        clocks[file] = clock
        // Holding on to the file's name only: the write itself, a whole
        // history perhaps, goes when a newer one takes its place.
        (write.brisk ? brisk : queue).asyncAfter(deadline: .now() + wait * pace) {
            lock.lock()
            guard clocks[file] == clock else { return lock.unlock() }
            clocks[file] = nil
            let write = owed[file]
            lock.unlock()
            write?.put()
        }
    }

    /// The windows hear what `trouble` is now.
    private static func tell() {
        DispatchQueue.main.async { MainActor.assumeIsolated { SavingTrouble.shared.follow(trouble) } }
    }

    // MARK: -

    /// What was last saved of a file: on disk, or while the newest write of it
    /// waits to be tried again, that write. Nil when there is neither.
    static func contents(of file: URL) -> Data? {
        waiting(for: file) ?? (try? Data(contentsOf: file))
    }

    /// The newest write of a file that failed and waits for its next try.
    static func waiting(for file: URL) -> Data? {
        settle(file)
        lock.lock()
        let write = owed[file]
        lock.unlock()
        return write?.encode()
    }

    /// Before a file is read: the newest write of it, if that one is still
    /// on a queue, lands first, so what is read is what was last saved (or
    /// nothing, after `remove`). With nothing of it waiting, which is nearly
    /// always, this returns at once. One that failed is not on the disk after
    /// this either: read `contents`.
    static func settle(_ file: URL) {
        _ = onQueue
        guard DispatchQueue.getSpecific(key: onQueue) == nil else { return }
        lock.lock()
        let waiting = unwritten[file]
        lock.unlock()
        guard let waiting else { return }
        (waiting.brisk ? brisk : queue).sync {}
    }

    /// The file gone, after any write of it already asked for — and none
    /// asked for before this lands it again. `now`, on the calling thread.
    static func remove(_ file: URL, now: Bool = false) {
        lock.lock()
        count += 1
        let turn = count
        newest[file] = turn
        unwritten[file] = now ? nil : (turn, false)
        landed(file)
        lock.unlock()
        let take: @Sendable () -> Void = {
            lock.lock()
            defer { lock.unlock() }
            if unwritten[file]?.turn == turn { unwritten[file] = nil }
            guard newest[file] == turn else { return }
            try? FileManager.default.removeItem(at: file)
        }
        if now { take() } else { queue.async(execute: take) }
    }

    /// Everything asked for so far, written — for the way out. What failed
    /// before and still waits is tried once more, on its own queue, as every
    /// try of one write is: two at a time would write to the same file.
    static func drain() {
        queue.sync {}
        brisk.sync {}
        lock.lock()
        let left = owed.values.sorted { $0.turn < $1.turn }
        lock.unlock()
        for write in left { (write.brisk ? brisk : queue).sync { write.put() } }
    }

    /// Why some of it can't be saved, tried once more first: asked before Lun
    /// quits, which ends the tries (Links.shouldQuit). Nil at once with
    /// nothing that failed, which is nearly always.
    static func unsaved() -> Trouble? {
        func waiting() -> [Trouble] {
            lock.lock()
            defer { lock.unlock() }
            return owed.values.map(\.why)
        }
        guard !waiting().isEmpty else { return nil }
        drain()
        let left = waiting()
        return left.contains(.full) ? .full : left.first
    }

    /// The rows of tabs and the windows asked for so far, written: for the
    /// bench, whose scripts read those files themselves.
    static func drainRows() {
        brisk.sync {}
    }

    /// What a run that died in the middle of a write left beside its files,
    /// half a history perhaps, taken away at the next launch. Only by the
    /// name `write` gives it, turn and all, and only once a minute old:
    /// another Lun may be in the middle of one (a test world has no lock).
    static func clearLeftovers(in folder: URL, now: Date = Date()) {
        let files = FileManager.default
        guard let all = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]) else { return }
        for file in all where file.lastPathComponent.wholeMatch(of: #/\..+\.[0-9]+\.writing/#) != nil {
            guard let known = try? file.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]), known.isRegularFile == true,
                  let written = known.contentModificationDate, now.timeIntervalSince(written) > 60 else { continue }
            try? files.removeItem(at: file)
        }
    }
}
