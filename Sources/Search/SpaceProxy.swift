import AppKit
import WebKit

// A proxy per space (#1654): some spaces through a VPN's proxy, others not,
// with nothing to switch by hand.
//
// WebKit has one proxy setting, and it is the cookie store's
// (WKWebsiteDataStore.proxyConfigurations), so the route goes with the
// store. A space signed out of the others has a store of its own, and a
// route of its own (`space.<id>`); a space signed in with the others shares
// its profile's store, and so shares one route with them (`profile.<id>`).
// That is also the only split that hides who you are: spaces sharing
// cookies are tied together by them whatever way they go out.
//
// Kept on this Mac only: in its settings and its keychain, never on Space,
// which goes to iCloud. A route chosen here means a proxy reachable from
// here, and its password is this Mac's.

/// A space's or profile's own way out. "Same as Settings" is no route at
/// all: the key is simply not kept.
enum SpaceProxyRoute: Codable, Equatable {
    /// No proxy of Lun's, whatever Settings or an extension says. The Mac's
    /// own network settings still apply, as they do with no proxy set.
    case direct
    /// A proxy of its own, set and checked as Settings' is.
    case custom(ProxySettingsValue)
}

@MainActor
enum SpaceProxy {
    nonisolated static func key(space id: UUID) -> String { "space.\(id.uuidString)" }
    nonisolated static func key(profile id: UUID) -> String { "profile.\(id.uuidString)" }

    /// The key of the store a space's tabs use: its own, or its profile's.
    static func key(for space: UUID) -> String {
        Spaces.ownsStore(space) ? key(space: space) : key(profile: Spaces.profile(of: space))
    }

    /// The other spaces a change to SPACE's route changes too: those signed
    /// in with it, which share its store.
    static func sharing(with space: UUID) -> [Space] {
        guard !Spaces.ownsStore(space) else { return [] }
        return Spaces.listed(profile: Spaces.profile(of: space))
            .filter { $0.id != space && !Spaces.ownsStore($0.id) }
    }

    /// "Home", "Home and Reading", "Home, Work and Reading".
    static func names(_ spaces: [Space]) -> String {
        let quoted = spaces.map { "“\($0.name)”" }
        guard quoted.count > 1 else { return quoted.first ?? "" }
        return quoted.dropLast().joined(separator: ", ") + " and " + quoted[quoted.count - 1]
    }

    /// Where a proxy is, as typed: an IPv6 address in brackets.
    static func address(_ value: ProxySettingsValue) -> String {
        let host = value.bare ?? value.host
        return (host.contains(":") ? "[\(host)]" : host) + ":" + value.port
    }

    /// The menu's line for a proxy of the space's own: "SOCKS5 · host:port".
    static func title(_ value: ProxySettingsValue) -> String {
        "\(value.mode.title) · \(address(value))"
    }

    // MARK: - when it can't be reached

    /// What WebKit ends a load with when a space's own proxy doesn't
    /// answer, measured against a proxy that was stopped
    /// (Tests/space_proxy_live.py): -1004, HTTP and SOCKS5 alike. Only that:
    /// a site that is down behind a proxy that is up ends otherwise (-1005
    /// through HTTP, -1000 through SOCKS5), and is the site's to own. Nor a
    /// timeout, which a slow site gives as readily as a far-off proxy.
    static let unreachable: Set<Int> = [NSURLErrorCannotConnectToHost]

    /// What a page that didn't load says, when the store it was in goes
    /// through a proxy of its space's own that couldn't be reached: the
    /// proxy, not the site, and that nothing went around it.
    static func failure(_ code: Int, in store: WKWebsiteDataStore) -> String? {
        let proxy = BrowserProxy.shared
        guard unreachable.contains(code), let key = proxy.route(of: store),
              case .custom(let own)? = proxy.routes[key] else { return nil }
        return "Couldn't reach this space's proxy (\(address(own))). Nothing was sent around it."
    }

    // MARK: - Custom Proxy…

    /// What the sheet says under its title.
    static func detail(for space: Space, key: String) -> String {
        var lines = ["""
            Pages in this space go through it. If it can't be reached they \
            fail, rather than going around it. A video call is the exception: \
            WebRTC sends its own traffic over UDP, which goes around it. This \
            Mac and .local names stay direct.
            """]
        let others = sharing(with: space.id)
        if !others.isEmpty {
            lines.append("Also used by \(names(others)), which share this space's sign-ins.")
        }
        if key == self.key(profile: Profile.personalID) {
            lines.append("Extensions' pages share these sign-ins too, so they go this way as well.")
        }
        lines.append("A user name and password reach the proxy as typed. The password stays in this Mac's keychain.")
        return lines.joined(separator: "\n\n")
    }

    /// Type, host, port and sign-in, checked as Settings checks its own.
    /// Something wrong asks again, with what was typed and why.
    static func ask(for space: Space, key: String, problem: String? = nil,
                    draft: ProxySettingsValue? = nil, password: String? = nil) {
        let proxy = BrowserProxy.shared
        var now = ProxySettingsValue(mode: .socks5)
        if let draft { now = draft } else if case .custom(let own)? = proxy.routes[key] { now = own }
        let modes: [ProxySettingsValue.Mode] = [.socks5, .http]
        let question = Question(
            "Proxy for “\(space.name)”",
            detail: [problem, detail(for: space, key: key)].compactMap { $0 }.joined(separator: "\n\n"),
            confirm: "Use Proxy",
            fields: [.init(placeholder: "Host, such as 127.0.0.1", initial: now.host),
                     .init(placeholder: "Port, such as 1080", initial: now.port),
                     .init(placeholder: "User name, if the proxy asks for one", initial: now.username),
                     .init(placeholder: "Password, if the proxy asks for one",
                           initial: password ?? proxy.routePassword(key), secret: true)],
            choice: .init(label: "Type:", options: modes.map(\.title), picked: modes.firstIndex(of: now.mode) ?? 0))
        question.ask(over: Links.window) { ok in
            guard ok else { return }
            let texts = question.texts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let picked = question.choice?.picked ?? 0
            let value = ProxySettingsValue(mode: modes.indices.contains(picked) ? modes[picked] : .socks5,
                                           host: texts[0], port: texts[1], username: texts[2])
            // The password as typed: spaces may be part of it.
            let secret = question.texts[3]
            if let wrong = value.validation {
                DispatchQueue.main.async { ask(for: space, key: key, problem: wrong, draft: value, password: secret) }
                return
            }
            do {
                try proxy.setRoute(.custom(value), for: key, password: secret)
            } catch {
                DispatchQueue.main.async { Ask.tell("The proxy wasn't set", detail: error.localizedDescription) }
            }
        }
    }
}
