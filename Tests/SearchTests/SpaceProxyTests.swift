import Network
import WebKit
import XCTest
@testable import Search

/// A proxy per space (#1654), without a proxy running: which route each
/// store takes, the keys a route is kept under, the password taken away
/// with it, and that nothing of it reaches iCloud. That a route really
/// carries a space's pages, and fails closed, is proven against a running
/// proxy instead (Tests/space_proxy_live.py).
@MainActor
final class SpaceProxyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // The in-memory keychain: a test binary is refused the real one.
        TestWorld.enter()
    }

    private func settings(_ name: String = #function) throws -> (UserDefaults, String) {
        let suite = "SearchSpaceProxyTests.\(name).\(UUID())"
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    private let socks = ProxySettingsValue(mode: .socks5, host: "127.0.0.1", port: "1080")
    private let http = ProxySettingsValue(mode: .http, host: "127.0.0.1", port: "7890")

    // MARK: - keys

    func testARouteIsKeptByTheStoreItsSpaceUses() {
        let id = UUID()
        XCTAssertEqual(SpaceProxy.key(space: id), "space.\(id.uuidString)")
        XCTAssertEqual(SpaceProxy.key(profile: id), "profile.\(id.uuidString)")
        // The first space is signed in where its profile is: it shares
        // Personal's store, and so Personal's route.
        XCTAssertEqual(SpaceProxy.key(for: Space.firstID), SpaceProxy.key(profile: Profile.personalID))
        XCTAssertTrue(SpaceProxy.sharing(with: Space.firstID).allSatisfy { !Spaces.ownsStore($0.id) })
    }

    func testTheSpacesARouteCoversAreNamedInOrder() {
        let named = ["Home", "Reading", "Work"].map { Space(id: UUID(), name: $0, colour: 0) }
        XCTAssertEqual(SpaceProxy.names(Array(named.prefix(1))), "“Home”")
        XCTAssertEqual(SpaceProxy.names(Array(named.prefix(2))), "“Home” and “Reading”")
        XCTAssertEqual(SpaceProxy.names(named), "“Home”, “Reading” and “Work”")
        XCTAssertEqual(SpaceProxy.title(socks), "SOCKS5 · 127.0.0.1:1080")
        XCTAssertEqual(SpaceProxy.title(ProxySettingsValue(mode: .http, host: "::1", port: "8080")), "HTTP · [::1]:8080")
    }

    // MARK: - routes

    func testEachStoreTakesItsOwnRouteOrTheBrowsers() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let work = SpaceProxy.key(space: UUID()), home = SpaceProxy.key(space: UUID())
        let workStore = WKWebsiteDataStore(forIdentifier: UUID())
        let homeStore = WKWebsiteDataStore(forIdentifier: UUID())
        let plain = WKWebsiteDataStore(forIdentifier: UUID())
        proxy.attach(workStore, route: work)
        proxy.attach(homeStore, route: home)
        proxy.attach(plain)
        XCTAssertEqual(proxy.route(of: workStore), work)
        XCTAssertNil(proxy.route(of: plain))

        try proxy.save(http, password: "")
        try proxy.setRoute(.custom(socks), for: work)
        try proxy.setRoute(.direct, for: home)
        XCTAssertEqual(workStore.proxyConfigurations.count, 1)
        XCTAssertTrue(homeStore.proxyConfigurations.isEmpty, "No Proxy: none of Lun's, Settings' included")
        XCTAssertEqual(plain.proxyConfigurations.count, 1, "a store with no route goes the browser's way")

        // Fails closed: a space's proxy never lets a load go around it.
        // Asked of what the store is given, as a store's list doesn't
        // read back all it was set with (ProxyTests).
        XCTAssertEqual(proxy.effective(route: work)?.allowFailover, false)

        // Same as Settings again: back to the browser's proxy, and with
        // that off, to none.
        try proxy.setRoute(nil, for: work)
        XCTAssertEqual(workStore.proxyConfigurations.count, 1)
        try proxy.save(ProxySettingsValue(mode: .system), password: "")
        XCTAssertTrue(workStore.proxyConfigurations.isEmpty)
        XCTAssertTrue(homeStore.proxyConfigurations.isEmpty)
    }

    func testASpacesProxyStandsWithNothingSetInSettings() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let key = SpaceProxy.key(space: UUID())
        try proxy.setRoute(.custom(http), for: key)
        // A store made later, and a private tab opened in that space, take
        // the route the moment they are attached: before any page loads.
        let later = WKWebsiteDataStore(forIdentifier: UUID())
        let shy = WKWebsiteDataStore.nonPersistent()
        proxy.attach(later, route: key)
        proxy.attach(shy, private: true, route: key)
        XCTAssertEqual(later.proxyConfigurations.count, 1)
        XCTAssertEqual(shy.proxyConfigurations.count, 1)
        XCTAssertEqual(proxy.effective(route: key, private: true)?.allowFailover, false)
        XCTAssertNil(proxy.effective(), "the browser's own way is unchanged")
        XCTAssertNotNil(proxy.effective(route: key))
        XCTAssertNil(proxy.effective(route: SpaceProxy.key(space: UUID())), "another space goes the browser's way")
    }

    func testAHalfFilledRouteIsRefusedAndTheOldOneStands() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let key = SpaceProxy.key(space: UUID())
        try proxy.setRoute(.direct, for: key)
        for wrong in [ProxySettingsValue(mode: .system, host: "127.0.0.1", port: "1080"),
                      ProxySettingsValue(mode: .socks5, host: "127.0.0.1:1080", port: "1080"),
                      ProxySettingsValue(mode: .http, host: "127.0.0.1", port: "0")] {
            XCTAssertThrowsError(try proxy.setRoute(.custom(wrong), for: key), "\(wrong)")
            XCTAssertEqual(proxy.routes[key], .direct)
        }
    }

    func testRoutesComeBackAtLaunchWithTheirPasswords() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        var keychain: [String: String] = [:]
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { keychain[$0] = $1 }, forgetRoute: { keychain[$0] = nil },
                                 readRoute: { keychain[$0] ?? "" })
        let work = SpaceProxy.key(space: UUID()), profile = SpaceProxy.key(profile: UUID())
        var named = socks
        named.username = "me"
        try proxy.setRoute(.custom(named), for: work, password: "secret")
        try proxy.setRoute(.direct, for: profile)

        var asked: [String] = []
        let again = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in },
                                 readRoute: { asked.append($0); return keychain[$0] ?? "" })
        XCTAssertEqual(again.routes, [work: .custom(named), profile: .direct])
        XCTAssertEqual(again.routePassword(work), "secret")
        XCTAssertEqual(asked, [work], "the keychain is asked only for a route that names a user")
        // Never the password in the settings themselves.
        let saved = try XCTUnwrap(defaults.data(forKey: BrowserProxy.routesKey))
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains("secret"))
    }

    func testAKeychainThatCantBeReadSendsNoPasswordRatherThanGoingDirect() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = SpaceProxy.key(space: UUID())
        var named = http
        named.username = "me"
        defaults.set(try JSONEncoder().encode([key: SpaceProxyRoute.custom(named)]), forKey: BrowserProxy.routesKey)
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let store = WKWebsiteDataStore(forIdentifier: UUID())
        proxy.attach(store, route: key)
        XCTAssertEqual(store.proxyConfigurations.count, 1, "still the proxy, which refuses the empty password")
        XCTAssertEqual(proxy.effective(route: key)?.allowFailover, false)
    }

    // MARK: - the password

    func testThePasswordGoesWithTheRoute() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        var kept: [String: String] = [:]
        var forgotten: [String] = []
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { kept[$0] = $1 }, forgetRoute: { forgotten.append($0) },
                                 readRoute: { _ in "" })
        let key = SpaceProxy.key(space: UUID())
        var named = socks
        named.username = "me"
        try proxy.setRoute(.custom(named), for: key, password: "secret")
        XCTAssertEqual(kept[key], "secret")

        // No user: nothing to keep, however much was typed.
        try proxy.setRoute(.custom(socks), for: key, password: "typed")
        XCTAssertEqual(kept[key], "")
        XCTAssertEqual(proxy.routePassword(key), "")

        // Same as Settings, No Proxy, and the space deleted: each takes it away.
        try proxy.setRoute(.custom(named), for: key, password: "secret")
        try proxy.setRoute(nil, for: key)
        try proxy.setRoute(.direct, for: key)
        proxy.forget(route: key)
        XCTAssertEqual(forgotten, [key, key, key])
        XCTAssertNil(proxy.routes[key])
        let saved = try XCTUnwrap(defaults.data(forKey: BrowserProxy.routesKey))
        XCTAssertEqual(try JSONDecoder().decode([String: SpaceProxyRoute].self, from: saved), [:])
    }

    func testAKeychainThatRefusesLeavesTheRouteAsItWas() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in throw CocoaError(.fileWriteUnknown) }, forgetRoute: { _ in },
                                 readRoute: { _ in "" })
        let key = SpaceProxy.key(space: UUID())
        let store = WKWebsiteDataStore(forIdentifier: UUID())
        proxy.attach(store, route: key)
        var named = http
        named.username = "me"
        XCTAssertThrowsError(try proxy.setRoute(.custom(named), for: key, password: "secret"))
        XCTAssertNil(proxy.routes[key])
        XCTAssertTrue(store.proxyConfigurations.isEmpty)
        XCTAssertNil(defaults.data(forKey: BrowserProxy.routesKey))
    }

    func testEachRoutesPasswordIsAnItemOfItsOwn() throws {
        XCTAssertTrue(Store.testing, "these tests run with SEARCH_PROBE set")
        let work = SpaceProxy.key(space: UUID()), home = SpaceProxy.key(space: UUID())
        defer { ProxySecret.forget(); ProxySecret.forget(work); ProxySecret.forget(home) }
        try ProxySecret.write("global")
        try ProxySecret.write("one", account: work)
        try ProxySecret.write("two", account: home)
        XCTAssertEqual(ProxySecret.read(work), "one")
        XCTAssertEqual(ProxySecret.read(home), "two")

        ProxySecret.forget(work)
        XCTAssertFalse(ProxySecret.rehearsed(work))
        XCTAssertEqual(ProxySecret.read(home), "two", "another space's stays")
        XCTAssertEqual(ProxySecret.read(), "global", "and Settings' stays")
        // An empty password is no item at all.
        try ProxySecret.write("", account: home)
        XCTAssertFalse(ProxySecret.rehearsed(home))
    }

    func testDeletingASpaceTakesItsRouteAway() throws {
        let proxy = BrowserProxy.shared
        let id = UUID()
        let key = SpaceProxy.key(space: id)
        var named = socks
        named.username = "me"
        try proxy.setRoute(.custom(named), for: key, password: "secret")
        XCTAssertTrue(ProxySecret.rehearsed(key))
        Spaces.erase(id)
        XCTAssertNil(proxy.routes[key])
        XCTAssertFalse(ProxySecret.rehearsed(key))
    }

    // MARK: - Search's own fetches

    func testAPagesOwnFetchesGoItsSpacesWay() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let work = SpaceProxy.key(space: UUID()), home = SpaceProxy.key(space: UUID())
        defer {
            try? proxy.setRoute(nil, for: work)
            try? proxy.setRoute(nil, for: home)
            try? proxy.save(ProxySettingsValue(mode: .system), password: "")
        }
        try proxy.save(http, password: "")
        try proxy.setRoute(.custom(socks), for: work)
        try proxy.setRoute(.direct, for: home)

        func stamped(_ route: String?) -> Int {
            let configuration = URLSessionConfiguration.ephemeral
            ProxyNetwork.stamp(configuration, route: route)
            return configuration.proxyConfigurations.count
        }
        XCTAssertEqual(stamped(work), 1)
        XCTAssertEqual(stamped(home), 0, "No Proxy: a favicon goes as its page did")
        XCTAssertEqual(stamped(nil), 1)
        XCTAssertEqual(stamped(SpaceProxy.key(space: UUID())), 1, "a space with no route of its own: the browser's")

        // A kept session is one per route of its own; spaces going the
        // browser's way share the browser's.
        let make = { URLSession(configuration: .ephemeral) }
        let browsers = ProxyNetwork.kept("space-proxy-test", make: make)
        XCTAssertTrue(ProxyNetwork.kept("space-proxy-test", route: SpaceProxy.key(space: UUID()), make: make) === browsers)
        let works = ProxyNetwork.kept("space-proxy-test", route: work, make: make)
        XCTAssertFalse(works === browsers)
        XCTAssertTrue(ProxyNetwork.kept("space-proxy-test", route: work, make: make) === works)
    }

    /// Asked for from several threads at once, there is one session for all
    /// of them. Each made its own, and the last one in had the others shut
    /// down: a request made on one of those is an exception that ends Lun.
    nonisolated func testThreadsAskingAtOnceGetTheSameSession() {
        for round in 0..<50 {
            let got = Got()
            DispatchQueue.concurrentPerform(iterations: 8) { _ in
                got.add(ProxyNetwork.kept("at-once-test-\(round)") { URLSession(configuration: .ephemeral) })
            }
            XCTAssertEqual(Set(got.sessions.map(ObjectIdentifier.init)).count, 1, "round \(round)")
        }
    }

    /// The session from before the proxy changed still takes the request of
    /// a caller that had just been handed it.
    func testASessionJustHandedOutOutlivesAProxyChange() throws {
        let make = { URLSession(configuration: .ephemeral) }
        let before = ProxyNetwork.kept("handed-out-test", make: make)
        // Counts as a change of what sessions are made with.
        let stand = ProxyNetwork.testProtocols
        ProxyNetwork.testProtocols = stand
        XCTAssertFalse(ProxyNetwork.kept("handed-out-test", make: make) === before, "made again after the change")
        // Shut down already, this would end the test run.
        before.dataTask(with: try XCTUnwrap(URL(string: "http://127.0.0.1:9/"))).cancel()
    }

    private final class Got: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var sessions: [URLSession] = []
        func add(_ session: URLSession) {
            lock.lock()
            sessions.append(session)
            lock.unlock()
        }
    }

    /// A live folder's feed goes its space's way, its session is made again
    /// when the proxy changes, and it never falls back to going direct.
    func testALiveFoldersFeedGoesItsSpacesWay() throws {
        let (defaults, suite) = try settings()
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let work = SpaceProxy.key(space: UUID()), home = SpaceProxy.key(space: UUID()), other = SpaceProxy.key(space: UUID())
        defer {
            try? proxy.setRoute(nil, for: work)
            try? proxy.setRoute(nil, for: home)
            try? proxy.save(ProxySettingsValue(mode: .system), password: "")
        }
        let direct = Feed.session(route: work)
        XCTAssertTrue(direct.configuration.proxyConfigurations.isEmpty, "no proxy anywhere")

        try proxy.setRoute(.custom(socks), for: work)
        try proxy.setRoute(.direct, for: home)
        XCTAssertFalse(Feed.session(route: work) === direct, "one made before the proxy isn't used after it")
        XCTAssertEqual(Feed.session(route: work).configuration.proxyConfigurations.count, 1)
        XCTAssertTrue(Feed.session(route: work) === Feed.session(route: work))
        XCTAssertTrue(Feed.session(route: other).configuration.proxyConfigurations.isEmpty, "nothing set for that space, nor in Settings")

        try proxy.save(http, password: "")
        XCTAssertEqual(Feed.session(route: other).configuration.proxyConfigurations.count, 1)
        XCTAssertEqual(Feed.session(route: work).configuration.proxyConfigurations.count, 1)
        XCTAssertTrue(Feed.session(route: home).configuration.proxyConfigurations.isEmpty, "No Proxy in that space")
        XCTAssertEqual(ProxyNetwork.own(work), work)
        XCTAssertNil(ProxyNetwork.own(other), "it goes the browser's way, and shares what is kept for it")
        XCTAssertNil(ProxyNetwork.own(nil))
        XCTAssertEqual(proxy.effective(route: work)?.allowFailover, false, "one that can't be reached fails")
    }

    // MARK: - an extension's own requests

    /// What an extension asks for goes the way of the store whose cookies go
    /// with it, and with that not known, its own profile's: never with no
    /// route, which went around a space's proxy with the space's sign-in.
    func testAnExtensionsRequestsGoTheWayOfTheStoreOrItsProfile() throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        let proxy = BrowserProxy.shared
        let profile = UUID(), space = SpaceProxy.key(space: UUID())
        let spaces = WKWebsiteDataStore(forIdentifier: UUID()), unattached = WKWebsiteDataStore.nonPersistent()
        proxy.attach(spaces, route: space)
        XCTAssertEqual(ExtensionFetch.route(for: spaces, profile: profile), space)
        XCTAssertEqual(ExtensionFetch.route(for: nil, profile: profile), SpaceProxy.key(profile: profile))
        XCTAssertEqual(ExtensionFetch.route(for: unattached, profile: profile), SpaceProxy.key(profile: profile))
    }

    /// With a proxy on a space and nothing in Settings, both of an
    /// extension's ways out from here take it, and a socket's kept session
    /// is made again when it changes.
    func testAnExtensionsFetchAndSocketTakeTheRoute() throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        let proxy = BrowserProxy.shared
        let work = SpaceProxy.key(space: UUID()), direct = SpaceProxy.key(space: UUID()), plain = SpaceProxy.key(space: UUID())
        defer {
            proxy.forget(route: work)
            proxy.forget(route: direct)
        }
        XCTAssertNil(proxy.effective(), "nothing in Settings")
        try proxy.setRoute(.custom(socks), for: work)
        try proxy.setRoute(.direct, for: direct)
        XCTAssertEqual(ExtensionFetch.configuration(route: work).proxyConfigurations.count, 1)
        XCTAssertTrue(ExtensionFetch.configuration(route: direct).proxyConfigurations.isEmpty)
        XCTAssertTrue(ExtensionFetch.configuration(route: plain).proxyConfigurations.isEmpty)

        let works = ExtensionSocket.session(route: work)
        XCTAssertEqual(works.configuration.proxyConfigurations.count, 1)
        XCTAssertTrue(ExtensionSocket.session(route: work) === works, "kept for the next socket")
        XCTAssertFalse(ExtensionSocket.session(route: plain) === works)
        XCTAssertTrue(ExtensionSocket.session(route: plain).configuration.proxyConfigurations.isEmpty)
        try proxy.setRoute(.direct, for: work)
        XCTAssertFalse(ExtensionSocket.session(route: work) === works, "never the old way after a change")
        XCTAssertTrue(ExtensionSocket.session(route: work).configuration.proxyConfigurations.isEmpty)
    }

    // MARK: - never synced

    func testNothingOfARouteGoesInTheSpacesListOrToICloud() throws {
        let proxy = BrowserProxy.shared
        let space = Space(id: UUID(), name: "Work", colour: 2, sharesSignIns: false)
        let key = SpaceProxy.key(space: space.id)
        defer { proxy.forget(route: key) }
        var named = socks
        named.username = "me"
        try proxy.setRoute(.custom(named), for: key, password: "secret")

        for value in [space, ICloudMerge.forCloud(space)] {
            let text = String(decoding: try JSONEncoder().encode([value]), as: UTF8.self).lowercased()
            for word in ["proxy", "socks", "1080", "secret", "\"me\""] {
                XCTAssertFalse(text.contains(word), "\(word) in \(text)")
            }
        }
        XCTAssertFalse(Mirror(reflecting: space).children.contains { $0.label?.lowercased().contains("proxy") == true },
                       "no field on Space: spaces.json and iCloud's `spaces` never hear of it")
        XCTAssertFalse(Mirror(reflecting: SharedSettings()).children.contains { $0.label?.lowercased().contains("proxy") == true })
        XCTAssertFalse(SettingsFile.keys.contains(BrowserProxy.routesKey), "nor in an exported settings file")
    }

    // MARK: - the menu

    func testTheSpacesMenuHasItsProxyBesideDownloads() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        let key = SpaceProxy.key(for: browser.spaceID)
        defer {
            try? BrowserProxy.shared.setRoute(nil, for: key)
            browser.closeAll()
        }
        func items() throws -> [NSMenuItem] {
            let menu = SpaceMenu.menu(for: browser)
            let titles = menu.items.map(\.title)
            let at = try XCTUnwrap(titles.firstIndex(of: "Proxy"))
            XCTAssertEqual(titles[at - 1], "Downloads", "beside the space's Downloads")
            return try XCTUnwrap(menu.items[at].submenu).items
        }
        func ticked() throws -> [String] { try items().filter { $0.state == .on }.map(\.title) }

        let first = try items()
        XCTAssertEqual(Array(first.map(\.title).prefix(5)),
                       ["Same as Settings", "No Proxy", "", "Custom Proxy…", "Reload This Space's Tabs"])
        XCTAssertEqual(try ticked(), ["Same as Settings"])
        XCTAssertTrue(first[1].toolTip?.contains("The Mac's own network settings still apply") == true)

        try BrowserProxy.shared.setRoute(.direct, for: key)
        XCTAssertEqual(try ticked(), ["No Proxy"])

        try BrowserProxy.shared.setRoute(.custom(socks), for: key)
        XCTAssertEqual(try ticked(), ["SOCKS5 · 127.0.0.1:1080"])
        XCTAssertTrue(try items().contains { $0.title == "Custom Proxy…" })

        // Signed in with others, it says which spaces share the route.
        let others = SpaceProxy.sharing(with: browser.spaceID)
        let shared = try items().first { $0.title.hasPrefix("Also used by") }
        XCTAssertEqual(shared?.title, others.isEmpty ? nil : "Also used by \(SpaceProxy.names(others))")
        XCTAssertNil(shared?.action, "a note, not something to choose")
    }
}
