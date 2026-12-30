import Network
import Security
import SwiftUI
import WebKit

// Settings › Privacy › Proxy, off unless turned on: an HTTP CONNECT or SOCKS5
// proxy that everything Search fetches goes through, pages and the browser's
// own requests alike. A proxy that only covered pages would be worse than
// none, since the address of every site you open would still be read by
// whoever you were avoiding, through a favicon or a search suggestion.
//
// So the configuration is kept in one place and stamped on both halves: each
// WKWebsiteDataStore as it is made (pages), and every URLSession Search makes
// itself (favicons, Copy Image, suggestions, extensions, the Web Store,
// developer tools packages, the updater). This Mac and .local names are left direct, or a
// proxy would cut you off from them. A router or NAS reached by its address
// (192.168.…) goes through the proxy like any other address.
//
// A space can go its own way instead (SpaceProxy.swift): its store, and what
// Search fetches for its pages, are given that route rather than this one.
//
// The password is the one secret here. It lives in the data-protection
// keychain under Search's own item, is read only when a proxy
// with a username is set, and is deleted when the proxy is turned off.

struct ProxySettingsValue: Codable, Equatable {
    enum Mode: String, Codable, CaseIterable, Identifiable {
        case system, http, socks5
        var id: String { rawValue }
        var title: String {
            switch self {
            case .system: return "Off, or the Mac's own"
            case .http: return "HTTP"
            case .socks5: return "SOCKS5"
            }
        }
    }

    var mode: Mode = .system
    var host = ""
    var port = ""
    var username = ""

    /// Kept direct whatever the proxy says: this Mac and .local (Bonjour)
    /// names. A proxy that swallowed these would leave a local server or a
    /// Bonjour name unreachable while it was on, which
    /// looks like the browser being broken rather than the proxy working.
    static let direct = ["localhost", "127.0.0.1", "::1", "local"]

    /// The host as typed, in the form NWEndpoint wants. An IPv6 address is
    /// written in brackets in an address bar but bare here, and a port
    /// smuggled into this field ("localhost:8080") used to pass every check
    /// and then resolve to nothing at all, so a colon is refused unless what
    /// it is part of really is an IPv6 address.
    var bare: String? {
        var text = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("["), text.hasSuffix("]") { text = String(text.dropFirst().dropLast()) }
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace }),
              !text.contains("://"), !text.contains("/"), !text.contains("@")
        else { return nil }
        if text.contains(":"), IPv6Address(text) == nil { return nil }
        return text
    }

    /// What Settings says under the fields, or nil when it is ready to save.
    var validation: String? {
        guard mode != .system else { return nil }
        guard bare != nil else {
            return "Enter a host name or IP address on its own, without a scheme, a port or a path."
        }
        guard let number = UInt16(port), number > 0 else { return "Enter a port from 1 to 65535." }
        return nil
    }

    /// Nil when nothing should be proxied, which is also what a half-filled
    /// setting gives: a proxy is either whole and used, or absent.
    func configuration(password: String) -> ProxyConfiguration? {
        guard mode != .system, validation == nil,
              let host = bare, let number = UInt16(port), let port = NWEndpoint.Port(rawValue: number)
        else { return nil }
        let endpoint = NWEndpoint.hostPort(host: .init(host), port: port)
        var proxy = mode == .http
            ? ProxyConfiguration(httpCONNECTProxy: endpoint)
            : ProxyConfiguration(socksv5Proxy: endpoint)
        // A proxy that cannot be reached must fail, not quietly send the
        // request straight out: whoever turned it on did so to be sure.
        proxy.allowFailover = false
        // Honoured by WebKit's stores and by the sessions Search makes
        // itself: a local address is reached with a proxy on even when the
        // proxy itself is dead, and a host off the list is not. Measured,
        // because the setter never reads back (it answers [] whatever it is
        // given), so the list cannot be checked in a unit test.
        proxy.excludedDomains = Self.direct
        if !username.isEmpty { proxy.applyCredential(username: username, password: password) }
        return proxy
    }
}

/// The proxy password, in the data-protection keychain under Search's own
/// item: never in the settings file, a published
/// value, a log line or an error. A test run keeps it in memory and leaves
/// the real keychain alone.
///
/// One item per proxy: Settings' under "global", and each space's or
/// profile's own under its route's key (SpaceProxy.key), so taking one
/// away never touches another's.
enum ProxySecret {
    private static let service = "com.lunbrowser.lun.proxy"
    static let global = "global"
    /// A test run's, gone when it quits.
    nonisolated(unsafe) private static var rehearsal: [String: String] = [:]

    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecUseDataProtectionKeychain as String: true,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    /// Read only when a proxy with a username is set, so a browser with no
    /// proxy never touches the keychain at launch. A keychain that can't be
    /// read gives "", which a proxy that wants a password refuses: nothing
    /// goes direct for want of one.
    static func read(_ account: String = global) -> String {
        if Store.testing { return rehearsal[account] ?? "" }
        var asked = query(account)
        asked[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(asked as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    static func write(_ password: String, account: String = global) throws {
        guard !password.isEmpty else { forget(account); return }
        if Store.testing { rehearsal[account] = password; return }
        SecItemDelete(query(account) as CFDictionary)
        var item = query(account)
        item[kSecValueData as String] = Data(password.utf8)
        // This Mac's only: a space's route never follows it to another.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecAttrSynchronizable as String] = false
        item[kSecAttrLabel as String] = account == global ? "Lun — proxy password" : "Lun — a space's proxy password"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [
                NSLocalizedDescriptionKey: status == errSecMissingEntitlement
                    ? "This copy of Lun can't keep a password in the keychain."
                    : "The proxy password couldn't be kept in the keychain (\(status)).",
            ])
        }
    }

    /// Gone when the proxy is turned off, so nothing is left behind for a
    /// setting that is no longer there.
    static func forget(_ account: String = global) {
        rehearsal[account] = nil
        guard !Store.testing else { return }
        SecItemDelete(query(account) as CFDictionary)
    }

    /// Whether a test run holds a password for `account`, for the tests
    /// that check one is taken away.
    static func rehearsed(_ account: String) -> Bool { rehearsal[account] != nil }
}

/// What the proxy is, for the requests Search makes itself. Read from any
/// thread, so a favicon fetched off the main actor can be stamped without
/// hopping: the value is small, copied under a lock, and changes only when
/// Settings saves.
enum ProxyNetwork {
    nonisolated(unsafe) private static var current: ProxyConfiguration?
    private static let lock = NSLock()

    static var configuration: ProxyConfiguration? {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    /// The routes of their own that spaces and profiles have (SpaceProxy),
    /// by key: a proxy, or nil for No Proxy. A key not here goes the
    /// browser's way.
    nonisolated(unsafe) private static var routed: [String: ProxyConfiguration?] = [:]

    /// What a fetch made on a page's behalf in the store with route KEY
    /// goes through: that space's own, or the browser's.
    static func configuration(route key: String?) -> ProxyConfiguration? {
        lock.lock()
        defer { lock.unlock() }
        if let key, let own = routed[key] { return own }
        return current
    }

    /// KEY where that space or profile has a route of its own, nil where it
    /// goes the browser's way: what is kept by route is kept once for all
    /// of those.
    static func own(_ key: String?) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return key.flatMap { routed[$0] == nil ? nil : $0 }
    }

    /// Bumped whenever what a session would be made with changes. Sessions
    /// are kept against this rather than against the proxies themselves: a
    /// change of password alone leaves a ProxyConfiguration describing itself
    /// exactly as before, so the old session, with the old credential, would
    /// have been handed back.
    nonisolated(unsafe) private static var generation = 0

    fileprivate static func keep(_ proxy: ProxyConfiguration?, routes: [String: ProxyConfiguration?] = [:]) {
        lock.lock()
        current = proxy
        routed = routes
        generation += 1
        lock.unlock()
    }

    /// A test's stand-in for the network. `URLSession.shared` consulted every
    /// class given to `URLProtocol.registerClass`; a session made from a
    /// configuration consults only the classes that configuration names, so
    /// a test that stands in for what Search fetches itself says so here.
    /// Only a test world
    /// can set it, so a shipping run is left with nothing of this.
    nonisolated(unsafe) private static var stand: [AnyClass] = []

    static var testProtocols: [AnyClass] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stand
        }
        set {
            guard Store.testing else { return }
            lock.lock()
            stand = newValue
            generation += 1
            lock.unlock()
        }
    }

    /// Stamped on a configuration before its session is made. WebKit's own
    /// requests go through the stores instead (see BrowserProxy.attach).
    /// `route`: the key of the space whose page this is fetched for
    /// (BrowserProxy.route(of:)), so a favicon goes the way its page did.
    static func stamp(_ configuration: URLSessionConfiguration, route: String? = nil) {
        configuration.proxyConfigurations = [Self.configuration(route: route)].compactMap { $0 }
        let stand = Self.testProtocols
        if !stand.isEmpty {
            configuration.protocolClasses = stand + (configuration.protocolClasses ?? [])
        }
    }

    /// A session Search keeps for one purpose, by name. A URLSession holds
    /// the configuration it was born with, so one made once and kept as a
    /// `static let` would go on fetching directly for the rest of the run
    /// after a proxy was turned on. These are made again, once, the first
    /// time they are asked for after the proxy changed.
    nonisolated(unsafe) private static var kept: [String: (mark: Int, session: URLSession)] = [:]

    ///
    /// `route`: as for stamp, which `make` is then to stamp with too. A
    /// space going the browser's way shares the browser's session.
    static func kept(_ purpose: String, route: String? = nil, make: () -> URLSession) -> URLSession {
        lock.lock()
        let mark = generation
        let purpose = route.map { routed[$0] != nil ? "\(purpose) \($0)" : purpose } ?? purpose
        if let had = kept[purpose], had.mark == mark {
            lock.unlock()
            return had.session
        }
        lock.unlock()
        // Made outside the lock, so the call site may call stamp while it
        // builds its own session.
        let session = make()
        lock.lock()
        // Another thread asked meanwhile, and its session is in: that one is
        // for both, and this one, which nobody has, goes. Put in its place,
        // this one had it shut down under a caller about to use it, and a
        // request made on a session shut down ends Lun.
        if let had = kept[purpose], had.mark >= mark {
            lock.unlock()
            session.invalidateAndCancel()
            return had.session
        }
        let older = kept[purpose]?.session
        kept[purpose] = (mark, session)
        lock.unlock()
        // The one from before the proxy changed isn't shut down at once
        // either, for the same reason: it may just have been handed out. Nor
        // left to itself, as its connections would stay open.
        if let older {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) { older.finishTasksAndInvalidate() }
        }
        return session
    }

    /// From a session being handed out to its request being made, and a good
    /// deal more: every caller asks for its session at each fetch.
    private static let grace: TimeInterval = 60

    /// For the places that reached for `URLSession.shared`, which takes no
    /// configuration at all and so could never be proxied. One session, made
    /// again when the proxy changes.
    ///
    /// No cookies: GitHub answers the look for a newer Lun with an ID that
    /// lasts a year, and the default configuration would hand it back at
    /// every look after.
    static var session: URLSession {
        kept("shared") {
            let configuration = URLSessionConfiguration.default
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            stamp(configuration)
            return URLSession(configuration: configuration)
        }
    }

}

/// Settings' side of it, and what the stores are given.
@MainActor
final class BrowserProxy: ObservableObject {
    static let shared = BrowserProxy()

    @Published private(set) var value: ProxySettingsValue
    private var password: String
    private let defaults: UserDefaults
    private let keep: (String) throws -> Void
    private let forget: () -> Void
    /// Every store the proxy has been put on, weakly: a private tab's store
    /// is nobody else's and must not be kept alive past the tab, and a
    /// space's store is held by Spaces. Spaces.everyStore is not enough on
    /// its own, since a private tab's is left out of it on purpose.
    private let stores = NSHashTable<WKWebsiteDataStore>.weakObjects()
    /// Those of them that are a private tab's.
    private let privateStores = NSHashTable<WKWebsiteDataStore>.weakObjects()
    private static let key = "network.proxy"

    /// The routes spaces and profiles have of their own, by key
    /// (SpaceProxy.key): No Proxy, or a proxy of their own. A key that
    /// isn't here goes the browser's way. Kept in this Mac's settings,
    /// never on Space, which syncs.
    @Published private(set) var routes: [String: SpaceProxyRoute] = [:]
    /// Their passwords, read from the keychain at launch for a route that
    /// names a user.
    private var routePasswords: [String: String] = [:]
    /// Which route each store takes, by the key it was attached with.
    private let routeKeys = NSMapTable<WKWebsiteDataStore, NSString>.weakToStrongObjects()
    private let keepRoute: (String, String) throws -> Void
    private let forgetRoute: (String) -> Void
    static let routesKey = "network.proxy.spaces"

    /// The extension whose chrome.proxy settings are followed, through the
    /// relay (ExtensionProxy.swift). Only while nothing is set here: the
    /// proxy typed into Settings wins.
    @Published private(set) var extensionInControl: String?
    /// Its name, for Settings.
    @Published private(set) var extensionName: String?
    private var relay: ExtensionProxyRelay?
    private var relayPort: UInt16?
    /// The holder and what it set, as last acted on, so a change to any
    /// other setting doesn't start the relay over.
    private var followed: (id: String, value: NSObject?, goesPrivate: Bool)?
    /// The extension in control is let into private tabs.
    private var goesPrivate = false

    init(defaults: UserDefaults = Store.settings,
         password: String? = nil,
         keep: @escaping (String) throws -> Void = { try ProxySecret.write($0) },
         forget: @escaping () -> Void = { ProxySecret.forget() },
         keepRoute: @escaping (String, String) throws -> Void = { try ProxySecret.write($1, account: $0) },
         forgetRoute: @escaping (String) -> Void = { ProxySecret.forget($0) },
         readRoute: (String) -> String = { ProxySecret.read($0) }) {
        self.defaults = defaults
        self.keep = keep
        self.forget = forget
        self.keepRoute = keepRoute
        self.forgetRoute = forgetRoute
        let value = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(ProxySettingsValue.self, from: $0) } ?? .init()
        self.value = value
        // The keychain is asked only for a proxy that names a user.
        self.password = password ?? (value.mode != .system && !value.username.isEmpty ? ProxySecret.read() : "")
        // Read here, before any store is made, so the first page of a
        // space with a route of its own already goes that way.
        let routes = defaults.data(forKey: Self.routesKey)
            .flatMap { try? JSONDecoder().decode([String: SpaceProxyRoute].self, from: $0) } ?? [:]
        self.routes = routes
        for (key, route) in routes {
            if case .custom(let own) = route, !own.username.isEmpty { routePasswords[key] = readRoute(key) }
        }
        ProxyNetwork.keep(value.configuration(password: self.password), routes: routedNow())
    }

    /// What stores and sessions are given: the proxy set here, else the
    /// relay while an extension holds the proxy, else nothing. A private
    /// tab's store gets the relay only when the extension is let into
    /// private tabs; otherwise it goes as if no extension had set a proxy,
    /// as Chrome's incognito does.
    func effective(private inPrivate: Bool = false) -> ProxyConfiguration? {
        if let mine = value.configuration(password: password) { return mine }
        guard extensionInControl != nil, !inPrivate || goesPrivate else { return nil }
        // Until the relay listens (at launch, or if it can't), port 1,
        // which refuses: nothing goes around a VPN's rules meanwhile.
        let port = relayPort.flatMap { NWEndpoint.Port(rawValue: $0) } ?? 1
        var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
        if let relay {
            proxy.applyCredential(username: ExtensionProxyRelay.username, password: inPrivate ? relay.privateSecret : relay.secret)
        }
        // The relay down means the extension's rules can't be followed:
        // a page fails rather than going around a VPN's proxy.
        proxy.allowFailover = false
        proxy.excludedDomains = ProxySettingsValue.direct
        return proxy
    }

    /// What a store with route KEY is given: its space's or profile's own
    /// proxy, nothing for No Proxy, else what every other store is given.
    func effective(route key: String?, private inPrivate: Bool = false) -> ProxyConfiguration? {
        guard let key, let route = routes[key] else { return effective(private: inPrivate) }
        switch route {
        case .direct:
            return nil
        case .custom(let own):
            // Built with failover off (configuration(password:)). One that
            // can't be built after all is a refusal, never the way out.
            return own.configuration(password: routePasswords[key] ?? "") ?? Self.refusing
        }
    }

    /// A proxy nothing answers at: for a route of its own that can't be
    /// followed, so its pages fail rather than go direct.
    static var refusing: ProxyConfiguration {
        var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: 1))
        proxy.allowFailover = false
        proxy.excludedDomains = ProxySettingsValue.direct
        return proxy
    }

    /// The routes of their own, for Search's own fetches (ProxyNetwork).
    private func routedNow() -> [String: ProxyConfiguration?] {
        Dictionary(uniqueKeysWithValues: routes.keys.map { ($0, effective(route: $0)) })
    }

    /// Whether the relay is listening, and on which port, for tests.
    var relayListening: UInt16? { relayPort }

    private func apply() {
        ProxyNetwork.keep(effective(), routes: routedNow())
        for store in stores.allObjects {
            let key = routeKeys.object(forKey: store) as String?
            Self.put([effective(route: key, private: privateStores.contains(store))].compactMap { $0 }, on: store)
        }
    }

    /// A store with no proxy, given none, is left alone: setting even an
    /// empty list starts WebKit's network process (see attach), and this
    /// runs at launch whether or not an extension holds the proxy.
    private static func put(_ configurations: [ProxyConfiguration], on store: WKWebsiteDataStore) {
        guard !configurations.isEmpty || !store.proxyConfigurations.isEmpty else { return }
        store.proxyConfigurations = configurations
    }

    /// The extension, on, installed last of those that set a proxy Lun can
    /// follow, as Chrome gives the proxy to the most recently installed.
    @available(macOS 15.4, *)
    static func controller(among installed: [Installed],
                           settings: @MainActor (String) -> [String: Any] = { Extensions.shared.settings(for: $0) }) -> String? {
        installed.last { item in
            guard item.enabled, allowed(item), let set = settings(item.id)["proxy.settings"] else { return false }
            return (try? ExtensionProxyRules.read(set)) != nil
        }?.id
    }

    /// Whether the person who added an extension was told it can send what
    /// they browse through a proxy: "proxy" was in what they said yes to,
    /// when it was installed, updated, or asked about since (`askAboutProxy`).
    /// One added before Lun asked has its setting kept, and not followed.
    nonisolated static func allowed(_ item: Installed) -> Bool {
        item.permissions.contains("search:proxy")
    }

    /// Whose the proxy setting is, as Chrome tells an extension: the proxy
    /// typed into Settings, which no extension overrides, or the extension
    /// installed last of those that set one.
    nonisolated static func levelOfControl(set: Bool, by id: String, typed: Bool, holder: String?) -> String {
        if typed { return "not_controllable" }
        if let holder, holder != id { return "controlled_by_other_extensions" }
        return set ? "controlled_by_this_extension" : "controllable_by_this_extension"
    }

    /// Extensions asked this launch, so a no isn't asked again every time
    /// the extension sets its proxy anew. The next launch asks again.
    private var askedAboutProxy: Set<String> = []

    /// An extension that holds a proxy setting it was never asked about: one
    /// added before Lun showed the proxy permission. Asked once, and
    /// followed only on a yes.
    @available(macOS 15.4, *)
    private func askAboutProxy(_ owner: Extensions) {
        let waiting = owner.installed.filter { item in
            guard item.enabled, !Self.allowed(item), !askedAboutProxy.contains(item.id),
                  let set = owner.settings(for: item.id)["proxy.settings"] else { return false }
            return (try? ExtensionProxyRules.read(set)) != nil
        }
        for item in waiting {
            askedAboutProxy.insert(item.id)
            Task { @MainActor [weak owner, weak self] in
                guard let owner, await owner.ask(proxy: item.name, id: item.id) else { return }
                owner.allowProxy(item.id)
                self?.extensionsChanged(owner)
            }
        }
    }

    /// Looked at again whenever an extension sets or clears the proxy, is
    /// turned on or off, let into private tabs, or removed.
    @available(macOS 15.4, *)
    func extensionsChanged(_ owner: Extensions) {
        // One relay for every store: only Personal's extensions hold it, so
        // another profile's never sends Personal's pages its way.
        guard owner.profile == Profile.personalID else { return }
        askAboutProxy(owner)
        let holder = Self.controller(among: owner.installed) { owner.settings(for: $0) }
        let set = holder.flatMap { owner.settings(for: $0)["proxy.settings"] } as? NSObject
        // At launch the extension isn't loaded yet: what was chosen for it
        // in Settings stands until it is.
        let goes = holder.map { id in owner.contexts[id].map(owner.mayGoPrivate)
            ?? owner.defaults.bool(forKey: "extensions.private.\(id)") } ?? false
        follow(holder, value: set, goesPrivate: goes, name: owner.installed.first { $0.id == holder }?.name) {
            await ExtensionProxyAuth.ask($0, controller: BrowserProxy.shared.extensionInControl)
        }
    }

    /// Points every store and session at the relay running `value`'s rules
    /// for `holder`, or takes the relay away when there is none.
    func follow(_ holder: String?, value set: NSObject?, goesPrivate goes: Bool, name: String?,
                authenticate: @escaping @Sendable (ProxyChallenge) async -> ProxyCredentials?) {
        if followed?.id == holder, followed?.value == set, followed?.goesPrivate == goes { return }
        if followed?.id != holder { relay?.forgetSignIns() }
        followed = holder.map { ($0, set, goes) }
        goesPrivate = goes
        extensionName = holder == nil ? nil : name
        guard let holder, let rules = try? ExtensionProxyRules.read(set) else {
            extensionInControl = nil
            relay?.stop()
            relay = nil
            relayPort = nil
            apply()
            return
        }
        extensionInControl = holder
        if let relay {
            relay.rules = rules
            apply()
            return
        }
        let made = ExtensionProxyRelay(authenticate: authenticate)
        made.rules = rules
        relay = made
        // Pointed at the refusing port at once, then at the relay once it
        // listens.
        apply()
        made.start { [weak self] port in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.relay === made else { return }
                    self.relayPort = port
                    self.apply()
                }
            }
        }
    }

    /// Called where a store is made, not where one is read: `Store.websites`
    /// hands out WebKit's default store on every read, and attaching there
    /// meant hopping to the main actor inside a getter that is read off it.
    ///
    /// With no proxy, a store is left as WebKit makes it, with none: setting
    /// even an empty list starts WebKit's network process, and Search at
    /// rest on a new tab ran it for nothing (5.7 MB). `save` still reaches
    /// every store attached here.
    ///
    /// `route`: the key of the space or profile whose store it is
    /// (SpaceProxy.key), or for a private tab the space it was opened in;
    /// nil for a store that goes the browser's way whatever a space says
    /// (an agent's headless pages).
    func attach(_ store: WKWebsiteDataStore, private inPrivate: Bool = false, route key: String? = nil) {
        guard !stores.contains(store) else { return }
        stores.add(store)
        if inPrivate { privateStores.add(store) }
        if let key { routeKeys.setObject(key as NSString, forKey: store) }
        Self.put([effective(route: key, private: inPrivate)].compactMap { $0 }, on: store)
    }

    /// The route a store was attached with, for what Lun fetches on its
    /// pages' behalf (ProxyNetwork.stamp).
    func route(of store: WKWebsiteDataStore) -> String? {
        routeKeys.object(forKey: store) as String?
    }

    /// A space's or profile's route: nil to go the browser's way again.
    /// The password goes in the keychain first, as save's does: one it
    /// won't keep leaves the route as it was.
    func setRoute(_ route: SpaceProxyRoute?, for key: String, password: String = "") throws {
        var secret = ""
        if case .custom(let own)? = route {
            if let message = own.mode == .system ? "Choose SOCKS5 or HTTP." : own.validation {
                throw NSError(domain: "SearchProxy", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            }
            secret = own.username.isEmpty ? "" : password
            try keepRoute(key, secret)
        } else {
            forgetRoute(key)
        }
        var next = routes
        next[key] = route
        defaults.set(try JSONEncoder().encode(next), forKey: Self.routesKey)
        routePasswords[key] = secret.isEmpty ? nil : secret
        routes = next
        apply()
    }

    /// A space or profile deleted: its route and its password go with it.
    func forget(route key: String) {
        forgetRoute(key)
        routePasswords[key] = nil
        guard routes[key] != nil else { return }
        routes[key] = nil
        if let data = try? JSONEncoder().encode(routes) { defaults.set(data, forKey: Self.routesKey) }
        apply()
    }

    /// A route's saved password, for its sheet to show as dots.
    func routePassword(_ key: String) -> String { routePasswords[key] ?? "" }

    func save(_ proposed: ProxySettingsValue, password: String) throws {
        if let message = proposed.validation {
            throw NSError(domain: "SearchProxy", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
        }
        let secret = proposed.mode == .system || proposed.username.isEmpty ? "" : password
        // The secret first: a keychain that refuses leaves the proxy as it
        // was rather than running with a password it cannot keep.
        if proposed.mode == .system { forget() } else { try keep(secret) }
        defaults.set(try JSONEncoder().encode(proposed), forKey: Self.key)
        self.password = secret
        value = proposed
        apply()
    }

    var savedPassword: String { password }
}

/// Settings › Privacy › Proxy. Built on the pane in #510 (@standby2025),
/// with the review's two lines added: what actually goes through it, and
/// that a password reaches a proxy in the clear.
struct ProxySettings: View {
    @ObservedObject private var proxy = BrowserProxy.shared
    @State private var draft = BrowserProxy.shared.value
    @State private var password = BrowserProxy.shared.savedPassword
    @State private var message: String?

    private var note: String {
        """
        What Lun fetches goes through it: pages, favicons, search \
        suggestions, copied pictures, extensions and the Web Store, ad \
        lists, developer tools and Lun's own updates. A video call is the exception: \
        WebRTC sends its own traffic over UDP, which a proxy tunnel doesn't \
        carry, so a call can still show a site your address. This Mac and \
        .local names stay direct, so a local server still opens; a router \
        or NAS reached by its address goes through the proxy. A proxy that \
        can't be reached fails \
        rather than going direct.
        """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Line("Send everything through a proxy", draft.mode != .system ? note
                 : proxy.extensionName.map { "Off: \($0) sets the proxy, as an extension can. A video call goes around it: WebRTC sends its own traffic over UDP, so a call can still show a site your address. Turning one on here takes over from it." }
                 ?? "Off: Lun follows the Mac's own network settings.") {
                PopUp("Proxy", shows: draft.mode.title, selection: $draft.mode) {
                    ForEach(ProxySettingsValue.Mode.allCases) { Text($0.title).tag($0) }
                }
            }
            if draft.mode != .system {
                Rule()
                TextField("Host, such as 127.0.0.1", text: $draft.host)
                TextField("Port, such as 7890", text: $draft.port)
                TextField("User name, if the proxy asks for one", text: $draft.username)
                SecureField("Password, if the proxy asks for one", text: $password)
                small(draft.mode == .http
                    ? "HTTP proxies are reached with CONNECT, so the proxy has to allow tunnelling."
                    : "SOCKS5, as an SSH tunnel or a local client offers.")
                if !draft.username.isEmpty {
                    small("The user name and password are sent to the proxy as they are, which anyone between this Mac and the proxy can read. For a proxy that isn't on this Mac or your own network, prefer one that needs no password. The password itself is kept in the keychain, and removed when the proxy is turned off.")
                }
            }
            if let validation = draft.validation { small(validation) }
            HStack(spacing: 10) {
                Pill("Apply", filled: true) {
                    do {
                        try proxy.save(draft, password: password)
                        message = draft.mode == .system ? "Proxy turned off." : "Proxy applied. Reload a page to fetch it through the proxy."
                    } catch {
                        message = error.localizedDescription
                    }
                }
                .disabled(draft.validation != nil)
                if let message { small(message) }
            }
        }
        .textFieldStyle(.roundedBorder)
        .onChange(of: proxy.value) { _, saved in
            draft = saved
            password = proxy.savedPassword
        }
    }

    private func small(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
    }
}
