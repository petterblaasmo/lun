import AppKit
import Foundation
import WebKit
import XCTest
@testable import Search

/// A sign-in kept as a session cookie comes back with the tabs after a
/// relaunch (SessionCookies.swift): which cookies are kept, what the file
/// holds, what is brought back and when it is too old.
final class SessionCookiesTests: XCTestCase {
    private func cookie(_ name: String, expires: Date? = nil, secure: Bool = false, httpOnly: Bool = false,
                        domain: String = "example.com", path: String = "/", sameSite: String? = nil) -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: "v-\(name)", .domain: domain, .path: path]
        if let expires { properties[.expires] = expires }
        if secure { properties[.secure] = "TRUE" }
        if httpOnly { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let sameSite { properties[.sameSitePolicy] = sameSite }
        return HTTPCookie(properties: properties)!
    }

    /// Google's rotating sign-in cookies (__Secure-1PSIDTS, SIDCC) carry an
    /// expiry: never kept, so an old copy can't be put back over the one
    /// the site just rotated in, which signs you out (#700). A session
    /// cookie rotated this run is in the jar already and stays as it is.
    func testARotatedCookieIsNeverPutBackStale() {
        let year = Date().addingTimeInterval(365 * 86400)
        let jar = [cookie("__Secure-1PSIDTS", expires: year, secure: true, domain: ".google.com"),
                   cookie("SIDCC", expires: year, domain: ".google.com"), cookie("sid")]
        XCTAssertEqual(SavedCookies.keeping(jar).cookies.map(\.name), ["sid"])
        let stale = HTTPCookie(properties: [.name: "sid", .value: "old", .domain: "example.com", .path: "/"])!
        XCTAssertTrue(SavedCookies.missing([stale], from: [cookie("sid")]).isEmpty, "the fresh value stays")
    }

    func testOnlySessionCookiesAreKept() {
        let all = [cookie("session"), cookie("week", expires: Date().addingTimeInterval(7 * 86400))]
        let kept = SavedCookies.keeping(all)
        XCTAssertEqual(kept.cookies.map(\.name), ["session"], "a cookie with an expiry is the store's own to keep")
    }

    /// A partitioned cookie (a site framed in another) can't be set back
    /// with its partition: it isn't kept, or it would follow the frame to
    /// every site after a relaunch.
    func testAPartitionedCookieIsNotKept() {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: "p", .value: "v", .domain: "tracker.example", .path: "/"]
        properties[HTTPCookiePropertyKey("StoragePartition")] = "site.example"
        let partitioned = HTTPCookie(properties: properties)!
        XCTAssertNotNil(partitioned.properties?[HTTPCookiePropertyKey("StoragePartition")], "HTTPCookie keeps the partition")
        XCTAssertNil(SavedCookie(partitioned))
        XCTAssertNotNil(SavedCookie(cookie("first")))
    }

    func testACookieComesBackAsItWas() throws {
        let original = cookie("sid", secure: true, httpOnly: true, domain: ".example.com", path: "/app", sameSite: "strict")
        let saved = try XCTUnwrap(SavedCookie(original))
        let data = try JSONEncoder().encode(SavedCookies(saved: Date(), cookies: [saved]))
        let back = try XCTUnwrap(JSONDecoder().decode(SavedCookies.self, from: data).fresh().first)
        XCTAssertEqual(back.name, "sid")
        XCTAssertEqual(back.value, "v-sid")
        XCTAssertEqual(back.domain, ".example.com")
        XCTAssertEqual(back.path, "/app")
        XCTAssertTrue(back.isSecure)
        XCTAssertTrue(back.isHTTPOnly)
        XCTAssertTrue(back.isSessionOnly, "brought back as a session cookie, not made to last")
        XCTAssertNil(back.expiresDate)
        XCTAssertEqual(back.sameSitePolicy?.rawValue.lowercased(), "strict")
    }

    func testAnUnchangedJarIsAnUnchangedFile() {
        let one = SavedCookies.keeping([cookie("b"), cookie("a")], at: Date(timeIntervalSince1970: 100))
        let two = SavedCookies.keeping([cookie("a"), cookie("b")], at: Date(timeIntervalSince1970: 900))
        XCTAssertTrue(one.same(as: two), "the order the store lists them in is not a change")
        XCTAssertEqual(one.cookies.map(\.name), ["a", "b"])
    }

    func testNothingOlderThanTwoWeeksComesBack() {
        let now = Date()
        let saved = SavedCookie(cookie("sid"))!
        XCTAssertEqual(SavedCookies(saved: now.addingTimeInterval(-13 * 86400), cookies: [saved]).fresh(at: now).count, 1)
        XCTAssertTrue(SavedCookies(saved: now.addingTimeInterval(-15 * 86400), cookies: [saved]).fresh(at: now).isEmpty)
        XCTAssertTrue(SavedCookies(saved: now.addingTimeInterval(3600), cookies: [saved]).fresh(at: now).isEmpty,
                      "a file dated ahead of now is not trusted")
    }

    func testOnlyCookiesTheStoreLacksAreSetBack() {
        let back = [cookie("sid"), cookie("theme"), cookie("sid", path: "/app"), cookie("sid", domain: "other.com")]
        // Set this run already, or kept by WebKit with an expiry: newer than the file.
        let present = [cookie("sid", expires: Date().addingTimeInterval(86400)), cookie("theme", domain: "EXAMPLE.com")]
        let restored = SavedCookies.missing(back, from: present)
        // The one on /app would go out beside the jar's on /.
        XCTAssertEqual(restored.map(place), ["sid@other.com/"])
        XCTAssertEqual(SavedCookies.missing(back, from: []).count, back.count, "an empty jar takes everything back")
    }

    private func place(_ cookie: HTTPCookie) -> String { "\(cookie.name)@\(cookie.domain)\(cookie.path)" }

    /// A sign-in a site rotates is in the jar with an expiry. The file's
    /// session copy of the same name, on another spelling of the same site
    /// or a path under it, went out beside it with the older value, and
    /// Google took that for a stale session.
    func testAStaleCopyIsNotSetBackBesideTheJarsOwn() {
        let later = Date().addingTimeInterval(400 * 86400)
        let present = [cookie("ROT", expires: later, secure: true, domain: ".video.test"),
                       cookie("SEEN", expires: later, domain: ".accounts.test"),
                       cookie("pref", expires: later, domain: "shop.test")]
        let back = [
            cookie("ROT", secure: true, domain: "video.test"),            // the site's own host
            cookie("ROT", secure: true, domain: "www.video.test"),        // a host under the jar's domain
            cookie("ROT", domain: ".m.video.test"),                       // a domain under it
            cookie("SEEN", domain: ".accounts.test", path: "/signin"),    // a path under the jar's
            cookie("SEEN", domain: ".ACCOUNTS.test"),                     // its case
            cookie("pref", domain: ".shop.test"),                         // a domain over the jar's host
            cookie("ROT", domain: "othervideo.test"),                     // ends the same: another site
            cookie("pref", domain: "www.shop.test"),                      // the jar's is for shop.test alone
            cookie("visit", domain: ".video.test"),                       // a name the jar hasn't
        ]
        XCTAssertEqual(SavedCookies.missing(back, from: present).map(place),
                       ["ROT@othervideo.test/", "pref@www.shop.test/", "visit@.video.test/"])
    }

    /// A host's own cookie goes to that host alone, a domain's to every host
    /// under it (RFC 6265, 5.1.3), whichever of the two is asked about first.
    func testHostsTwoCookiesAreBothSentTo() {
        let cases: [(String, String, Bool)] = [
            ("example.com", "example.com", true), ("example.com", "EXAMPLE.com", true),
            ("example.com", ".example.com", true), ("www.example.com", ".example.com", true),
            (".www.example.com", ".example.com", true), ("a.b.example.com", ".example.com", true),
            // Each for its own host, or for one the other isn't for.
            ("www.example.com", "example.com", false), ("www.example.com", "app.example.com", false),
            (".www.example.com", ".app.example.com", false), (".www.example.com", "app.example.com", false),
            (".www.example.com", "example.com", false),
            ("notexample.com", ".example.com", false), (".example.com", ".example.com.test", false),
            ("127.0.0.1", "127.0.0.1", true), ("127.0.0.1", "10.0.0.1", false),
        ]
        for (one, other, both) in cases {
            XCTAssertEqual(SavedCookies.sentTogether(cookie("a", domain: one), cookie("a", domain: other)), both, "\(one) and \(other)")
            XCTAssertEqual(SavedCookies.sentTogether(cookie("a", domain: other), cookie("a", domain: one)), both, "\(other) and \(one)")
        }
    }

    /// A path is for itself and what is under it (RFC 6265, 5.1.4).
    func testPathsTwoCookiesAreBothSentTo() {
        let cases = [("/", "/app", true), ("/app", "/app", true), ("/app", "/app/", true), ("/app", "/app/inbox", true),
                     ("", "/app", true), ("/app", "/application", false), ("/one", "/two", false), ("/app/one", "/app/two", false)]
        for (one, other, both) in cases {
            XCTAssertEqual(SavedCookies.sentTogether(cookie("a", path: one), cookie("a", path: other)), both, "\(one) and \(other)")
            XCTAssertEqual(SavedCookies.sentTogether(cookie("a", path: other), cookie("a", path: one)), both, "\(other) and \(one)")
        }
    }

    /// The jar's copy for a site framed in another isn't the site's own
    /// sign-in, which still comes back.
    func testAPartitionedCookieKeepsNoSignInOut() {
        let framed = HTTPCookie(properties: [.name: "sid", .value: "v", .domain: "example.com", .path: "/",
                                             HTTPCookiePropertyKey("StoragePartition"): "site.example"])!
        XCTAssertEqual(SavedCookies.missing([cookie("sid")], from: [framed]).map(place), ["sid@example.com/"])
    }

    // MARK: - a site cleared

    /// As WebKit clears the jar: every host of the site, and no other site.
    func testAClearedSiteLeavesWhatIsKept() {
        let kept = SavedCookies.keeping([
            cookie("a", domain: "example.com"), cookie("b", domain: ".example.com"), cookie("c", domain: "mail.Example.com"),
            cookie("d", domain: "notexample.com"), cookie("e", domain: "example.com.test"), cookie("f", domain: "other.org"),
        ], at: Date(timeIntervalSince1970: 100))
        let rest = kept.without("example.com")
        XCTAssertEqual(rest.cookies.map(\.name).sorted(), ["d", "e", "f"])
        XCTAssertEqual(rest.saved, kept.saved, "clearing one site doesn't keep the others any longer")
    }

    func testAClearedSiteLeavesTheFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("session-cookies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let target = folder.appendingPathComponent("session-cookies-test.json")
        func onDisk() throws -> SavedCookies { try JSONDecoder().decode(SavedCookies.self, from: Data(contentsOf: target)) }
        let both = SavedCookies.keeping([cookie("sid"), cookie("sid", domain: "other.org")], at: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(SessionCookies.write(both, to: target))

        let rest = try XCTUnwrap(SessionCookies.take("example.com", outOf: both, at: target))
        XCTAssertEqual(rest.cookies.map(\.domain), ["other.org"])
        XCTAssertEqual(try onDisk(), rest)
        XCTAssertEqual(SessionCookies.take("example.com", outOf: rest, at: target), rest, "nothing of the site's: as it was")
        XCTAssertNil(SessionCookies.take("other.org", outOf: rest, at: target))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "the last site's go with the file")
    }

    /// The file's copy is gone before the live data starts going, so that
    /// Lun ended in the middle can't bring the sign-in back. And with a
    /// restore still under way, that is over first: the other sites' cookies
    /// aren't lost with it.
    @MainActor
    func testTheFileForgetsAClearedSiteBeforeTheJarDoes() async throws {
        TestWorld.enter()
        let id = UUID()
        let store = WKWebsiteDataStore(forIdentifier: id)
        let key = SessionCookies.key(store), file = SessionCookies.file(key)
        XCTAssertTrue(SessionCookies.write(SavedCookies.keeping([cookie("sid"), cookie("sid", domain: "other.org")]), to: file))
        defer { SessionCookies.forget(identifier: id) }

        SessionCookies.gate.begin(key)
        var cleared = false
        let clearing = Task { @MainActor in
            await SessionCookies.clearing("example.com", in: store) { cleared = true }
        }
        for _ in 0..<5 { await Task.yield() }
        let kept = try JSONDecoder().decode(SavedCookies.self, from: Data(contentsOf: file))
        XCTAssertEqual(kept.cookies.map(\.domain), ["other.org"], "at once")
        XCTAssertFalse(cleared, "the jar waits for what is still being set back in it")
        SessionCookies.gate.end(key)
        await clearing.value
        XCTAssertTrue(cleared)
    }

    // MARK: - a page waits

    /// A gate on a clock of the test's own, and the timers it set.
    @MainActor
    private final class Clock {
        private struct Timer {
            let at: Date
            let run: @MainActor () -> Void
        }

        var now = Date(timeIntervalSince1970: 1_000)
        private var timers: [Timer] = []
        private(set) var timersSet = 0
        lazy var gate = CookieGate(now: { self.now }, after: { delay, run in
            self.timersSet += 1
            self.timers.append(Timer(at: self.now.addingTimeInterval(delay), run: run))
        })

        func pass(_ seconds: TimeInterval) {
            now += seconds
            let set = timers
            timers = []
            for timer in set {
                if timer.at > now { timers.append(timer) } else { timer.run() }
            }
        }
    }

    @MainActor
    func testWithNothingToSetBackAPageLoadsInTheSameStep() {
        let clock = Clock()
        var loads = 0
        clock.gate.begin("other")
        clock.gate.pass("a") { loads += 1 }
        XCTAssertEqual(loads, 1, "another store's restore is not its own")
        XCTAssertEqual(clock.timersSet, 0, "and no timer")
    }

    @MainActor
    func testAPageLoadsOnceTheCookiesAreBack() {
        let clock = Clock()
        var order: [String] = []
        clock.gate.begin("a")
        clock.gate.pass("a") { order.append("first") }
        clock.gate.pass("a") { order.append("second") }
        clock.pass(0.2)
        XCTAssertEqual(order, [])
        clock.gate.end("a")
        XCTAssertEqual(order, ["first", "second"], "in the order they were asked for")
        XCTAssertFalse(clock.gate.passed("a"))
        clock.pass(5)
        XCTAssertEqual(order, ["first", "second"], "the second running out later loads nothing again")
        clock.gate.pass("a") { order.append("third") }
        XCTAssertEqual(order, ["first", "second", "third"], "after it, at once")
    }

    @MainActor
    func testAPageWaitsASecondAtMostAndLoadsOnce() {
        let clock = Clock()
        var loads: [String] = []
        clock.gate.begin("a")
        clock.gate.pass("a") { loads.append("early") }
        clock.pass(0.75)
        clock.gate.pass("a") { loads.append("later") }
        XCTAssertEqual(loads, [])
        XCTAssertFalse(clock.gate.passed("a"))
        clock.pass(0.25)
        XCTAssertEqual(loads, ["early", "later"], "what is left of the restore's second, not one of its own")
        XCTAssertTrue(clock.gate.passed("a"), "pages went ahead of the restore, which reads the jar again")
        clock.gate.pass("a") { loads.append("last") }
        XCTAssertEqual(loads, ["early", "later", "last"], "a restore past its second holds nothing up")
        XCTAssertTrue(clock.gate.busy("a"), "and still nothing is saved")
        clock.gate.end("a")
        XCTAssertEqual(loads, ["early", "later", "last"], "each of them once")
        XCTAssertFalse(clock.gate.passed("a"))
    }

    /// The network process gone again in the middle: two restores at once.
    @MainActor
    func testAPageWaitsForTheLastOfTwoRestores() {
        let clock = Clock()
        var loads = 0
        clock.gate.begin("a")
        clock.gate.pass("a") { loads += 1 }
        clock.gate.begin("a")
        clock.gate.end("a")
        XCTAssertEqual(loads, 0)
        clock.gate.end("a")
        XCTAssertEqual(loads, 1)
    }

    func testTheSecondIsCountedFromWhenTheRestoreBegan() {
        let start = Date(timeIntervalSince1970: 1_000)
        var restores = CookieRestores()
        XCTAssertEqual(restores.wait("a", at: start), 0, "none under way")
        restores.begin("a", at: start)
        restores.begin("a", at: start.addingTimeInterval(0.5))
        XCTAssertEqual(restores.wait("a", at: start), CookieRestores.most)
        XCTAssertEqual(restores.wait("a", at: start.addingTimeInterval(0.75)), 0.25, accuracy: 0.001)
        XCTAssertEqual(restores.wait("a", at: start.addingTimeInterval(60)), 0)
        XCTAssertEqual(restores.wait("a", at: start.addingTimeInterval(-60)), CookieRestores.most, "a clock set back: a second at most")
        XCTAssertLessThanOrEqual(CookieRestores.most, 1)
    }

    func testAStoreIsReadForAMinuteAfterActivity() {
        let start = Date(timeIntervalSince1970: 1_000)
        var polls = CookiePolls()
        XCTAssertTrue(polls.idle, "nothing read until something happens")
        polls.arm("a", at: start)
        XCTAssertEqual(polls.due(at: start.addingTimeInterval(CookiePolls.every)), ["a"])
        XCTAssertEqual(polls.due(at: start.addingTimeInterval(59)), ["a"])
        XCTAssertEqual(polls.due(at: start.addingTimeInterval(61)), [], "a minute after the last activity, it stops")
        XCTAssertTrue(polls.idle, "and the loop with it")
    }

    func testActivityKeepsAStoreArmed() {
        let start = Date(timeIntervalSince1970: 1_000)
        var polls = CookiePolls()
        polls.arm("a", at: start)
        polls.arm("b", at: start)
        polls.arm("a", at: start.addingTimeInterval(50))
        // An earlier date never shortens what a later one asked for.
        polls.arm("a", at: start.addingTimeInterval(10))
        XCTAssertEqual(polls.due(at: start.addingTimeInterval(70)), ["a"])
        polls.disarm("a")
        XCTAssertEqual(polls.due(at: start.addingTimeInterval(70)), [], "a forgotten store isn't read again")
    }

    func testPollingIsLowFrequency() {
        XCTAssertGreaterThanOrEqual(CookiePolls.every, 5, "a store is read no more than every five seconds")
        XCTAssertLessThanOrEqual(CookiePolls.window, 60)
    }

    /// Two restores of one store at once (a slept tab woken while a poll
    /// noticed the new network process): saving stays off until both are
    /// over, and another store is never held up (#700).
    func testARestoreHoldsSavesForItsStoreUntilItEnds() {
        var restores = CookieRestores()
        XCTAssertFalse(restores.busy("a"))
        restores.begin("a")
        restores.begin("a")
        XCTAssertTrue(restores.busy("a"))
        XCTAssertFalse(restores.busy("b"), "only the store being filled again")
        restores.end("a")
        XCTAssertTrue(restores.busy("a"), "the other restore is still setting cookies")
        restores.end("a")
        XCTAssertFalse(restores.busy("a"))
        restores.end("a")
        XCTAssertEqual(restores, CookieRestores(), "an extra end leaves nothing behind")
    }

    /// A scroll arms the stores once a second at most, however many events
    /// it sends; a clock set back doesn't stop it (#700).
    func testAScrollArmsOnceASecond() {
        let start = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(CookiePolls.scrollArms(last: nil, now: start))
        XCTAssertFalse(CookiePolls.scrollArms(last: start, now: start.addingTimeInterval(0.01)))
        XCTAssertFalse(CookiePolls.scrollArms(last: start, now: start.addingTimeInterval(0.99)))
        XCTAssertTrue(CookiePolls.scrollArms(last: start, now: start.addingTimeInterval(CookiePolls.scrollEvery)))
        XCTAssertTrue(CookiePolls.scrollArms(last: start, now: start.addingTimeInterval(-5)))
    }

    /// The read at quit has longer than a second on a slow Mac, and still
    /// can't keep Lun open for long (#700).
    func testTheQuitReadWaitsAFewSecondsAtMost() {
        XCTAssertGreaterThanOrEqual(SessionCookies.quitLimit, 2)
        XCTAssertLessThanOrEqual(SessionCookies.quitLimit, 5)
    }

    /// A write that can't be made says so, leaves the file as it was and
    /// nothing half-written beside it; one that can puts the file in place
    /// for this user alone (#700).
    func testAFailedWriteIsReportedAndLeavesNothing() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("session-cookies-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        let target = folder.appendingPathComponent("session-cookies-test.json")
        let one = SavedCookies.keeping([cookie("sid")], at: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(SessionCookies.write(one, to: target))
        let mode = try FileManager.default.attributesOfItem(atPath: target.path)[.posixPermissions] as? Int
        XCTAssertEqual(mode, 0o600)
        XCTAssertEqual(try JSONDecoder().decode(SavedCookies.self, from: Data(contentsOf: target)), one)

        // The folder can't be written to, as a full disk can't.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        let two = SavedCookies.keeping([cookie("sid"), cookie("other")], at: Date(timeIntervalSince1970: 200))
        XCTAssertFalse(SessionCookies.write(two, to: target), "a failed write is not taken as written")
        XCTAssertEqual(try JSONDecoder().decode(SavedCookies.self, from: Data(contentsOf: target)), one, "the file is as it was")
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names, ["session-cookies-test.json"], "nothing half-written beside it")
    }

    /// A write that keeps failing is tried later and later, five minutes
    /// apart at most, not every 5 s for as long as Lun runs; one that
    /// works starts over, for that store alone (#700).
    func testFailedWritesBackOff() {
        var retries = CookieWriteRetries()
        let delays = (0..<10).map { _ in retries.failed("a") }
        XCTAssertEqual(Array(delays.prefix(4)), [5, 10, 20, 40])
        XCTAssertEqual(delays.last, CookieWriteRetries.most)
        XCTAssertEqual(delays, delays.sorted(), "never sooner than the try before")
        XCTAssertLessThanOrEqual(delays.max() ?? 0, 300)
        XCTAssertEqual(CookieWriteRetries.delay(after: 10_000), CookieWriteRetries.most, "no overflow however long the disk stays full")

        XCTAssertEqual(retries.failed("b"), 5, "another store starts at the first delay")
        retries.succeeded("a")
        XCTAssertEqual(retries.failed("a"), 5, "a write that worked starts over")
        retries.succeeded("a")
        retries.succeeded("b")
        XCTAssertEqual(retries, CookieWriteRetries(), "nothing left behind")
    }
}

/// A tab's page and the session cookies of the last run: real tabs, and a
/// restore held open by the test.
@MainActor
final class SignedInLoadTests: XCTestCase {
    private var browser: Browser!
    private var server: TurnsServer!
    private var key = ""

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUpWithError() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        server = try TurnsServer()
        server.reply = { .init(body: "<!doctype html><title>\($0)</title>") }
        // The store told of the network, and whatever it had to set back over.
        let warm = browser.open(server.url("/warm"), foreground: true)
        spin(for: 30) { warm.title == "/warm" && !warm.loading }
        XCTAssertEqual(warm.title, "/warm")
        key = SessionCookies.key(warm.store)
        XCTAssertFalse(SessionCookies.gate.busy(key))
    }

    override func tearDown() {
        while SessionCookies.gate.busy(key) { SessionCookies.gate.end(key) }
        server.stop()
        browser.closeAll()
        browser = nil
        server = nil
    }

    /// Sent elsewhere, stopped, closed or shown again meanwhile: what
    /// waited loads only if it is still what is wanted, and once.
    func testAPageThatWaitedLoadsOnlyIfItIsStillWanted() {
        SessionCookies.gate.begin(key)
        let kept = browser.open(server.url("/kept"), foreground: false)
        let moved = browser.open(server.url("/moved-from"), foreground: false)
        let stopped = browser.open(server.url("/stopped"), foreground: false)
        let closed = browser.open(server.url("/closed"), foreground: false)
        let shown = browser.open(server.url("/shown"), foreground: true)
        XCTAssertTrue(kept.loading, "it says it is loading while it waits")
        XCTAssertNil(kept.built?.url)
        moved.go(to: server.url("/moved-to"))
        stopped.stop()
        browser.close(closed)
        shown.revive()
        kept.reload()
        XCTAssertFalse(stopped.loading)
        for tab in [kept, moved, shown] { XCTAssertNil(tab.built?.url, "none has asked for its page") }

        SessionCookies.gate.end(key)
        spin(for: 30) { kept.title == "/kept" && moved.title == "/moved-to" && shown.title == "/shown" }
        // Time for one asked for by mistake to arrive.
        spin(for: 0.5) { false }
        for path in ["/kept", "/moved-to", "/shown"] { XCTAssertEqual(server.requests(path), 1, path) }
        for path in ["/moved-from", "/stopped", "/closed"] { XCTAssertEqual(server.requests(path), 0, path) }
    }

    /// A restore that never ends holds the page up a second, and its end
    /// after all doesn't load the page again.
    func testAPageLoadsWithoutARestoreThatHangs() {
        SessionCookies.gate.begin(key)
        let tab = browser.open(server.url("/slow"), foreground: true)
        spin(for: 30) { tab.title == "/slow" }
        XCTAssertEqual(tab.title, "/slow")
        XCTAssertTrue(SessionCookies.gate.busy(key))
        SessionCookies.gate.end(key)
        spin(for: 0.5) { false }
        XCTAssertEqual(server.requests("/slow"), 1)
    }

    private func spin(for seconds: TimeInterval, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    }
}
