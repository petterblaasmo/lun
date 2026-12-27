import AppKit
import SwiftUI
import WebKit

// Developer Mode, site by site (byearc's "developer view", Cra's Developer
// Mode): a status line under the page (DevStatus.swift) with its whole
// address, what went wrong in it, and the tools you reach for while
// building a site — Web Inspector, a reload that skips the cache, and a
// cache kept off for the site's reloads.
//
// On by itself for a site on this Mac — localhost, 127.0.0.1, [::1], and
// names ending in .localhost or .test — and for a Webflow staging site
// (name.webflow.io), unless Settings › Agents & Developer says otherwise;
// turned on or off for any site from its site card or with
// ⇧⌥⌘I, and remembered for that site. Nothing changes for any other site:
// someone who never opens one of these never sees it.
//
// × on the line turns it off for the site.

@MainActor
final class DevMode: ObservableObject {
    static let shared = DevMode()

    /// The settings key for the choices made site by site.
    nonisolated static let sitesKey = "developer.sites"
    /// The settings key for local sites turning it on by themselves.
    nonisolated static let localKey = "developer.local"

    /// Sites turned on (true) or off (false) by hand, by host.
    @Published private(set) var sites: [String: Bool]
    /// The same for private tabs, which remember nothing: for as long as
    /// Lun runs.
    @Published private var shySites: [String: Bool] = [:]
    /// Sites whose reloads skip the cache, until Lun quits: a switch you
    /// flip while working, not a setting to find again weeks later.
    @Published private(set) var cacheOff: Set<String> = []
    /// The panel open over a tab's status line, and at what (DevPanel):
    /// for as long as Lun runs.
    @Published private(set) var panels: [Tab.ID: DevPanel.Kind] = [:]
    /// What a tab in it emulates (DevEmulation): for as long as Lun runs.
    @Published private(set) var emulations: [Tab.ID: DevEmulation] = [:]

    init(store: UserDefaults = Store.settings) {
        self.store = store
        sites = store.dictionary(forKey: Self.sitesKey) as? [String: Bool] ?? [:]
    }

    private let store: UserDefaults

    /// Whether a site on this Mac turns it on by itself (Settings › Agents &
    /// Developer). Set here only by unit tests.
    var localOverride: Bool?
    var local: Bool { localOverride ?? Shared.prefs.developerLocal }

    /// The host as kept: lowercased, without IPv6's brackets.
    static func host(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty
        else { return nil }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        return host
    }

    /// A name or address that only ever means this Mac, or one a developer
    /// gave a site of their own: localhost and its subdomains, the loopback
    /// addresses, and .test, which is never a real site (RFC 6761).
    static func isLocal(_ host: String) -> Bool {
        var host = host.lowercased()
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host == "::1" || host == "0.0.0.0" { return true }
        if host.hasSuffix(".localhost") || host.hasSuffix(".test") { return true }
        // 127.0.0.0/8, written out in full.
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127"
            && parts.allSatisfy { part in !part.isEmpty && part.count <= 3 && part.allSatisfy(\.isASCII) && UInt8(part) != nil }
    }

    /// A site's staging address, published to while it is being built:
    /// Webflow's name.webflow.io. Not local: it is on the web, so agents
    /// and the dev tab recorder treat it as any other site (DevServer).
    static func isStaging(_ host: String) -> Bool {
        var host = host.lowercased()
        if host.hasSuffix(".") { host.removeLast() }
        let name = host.dropLast(".webflow.io".count)
        return host.hasSuffix(".webflow.io") && !name.isEmpty && name != "www"
    }

    /// Whether a site is in Developer Mode until you say otherwise.
    private func byItself(_ host: String) -> Bool { local && (Self.isLocal(host) || Self.isStaging(host)) }

    /// Whether the page at `url` is in Developer Mode.
    func isOn(_ url: URL?, shy: Bool) -> Bool {
        guard let host = Self.host(of: url) else { return false }
        if shy, let chosen = shySites[host] { return chosen }
        if let chosen = sites[host] { return chosen }
        return byItself(host)
    }

    func isOn(_ tab: Tab) -> Bool { isOn(tab.pageAddress, shy: tab.shy) }

    /// Turned on or off for the site at `url`. Back to what it would be by
    /// itself, nothing is kept.
    func set(_ on: Bool, for url: URL?, shy: Bool) {
        guard let host = Self.host(of: url) else { return }
        if shy {
            shySites[host] = on
            return
        }
        if on == byItself(host) { sites[host] = nil } else { sites[host] = on }
        if sites.isEmpty { store.removeObject(forKey: Self.sitesKey) } else { store.set(sites, forKey: Self.sitesKey) }
    }

    func toggle(_ tab: Tab) { set(!isOn(tab), for: tab.pageAddress, shy: tab.shy) }

    func panel(for tab: Tab) -> DevPanel.Kind? { panels[tab.id] }

    /// The panel opened at `kind` over a tab's line, or closed with nil.
    func show(_ kind: DevPanel.Kind?, for tab: Tab) { panels[tab.id] = kind }

    func emulation(for tab: Tab) -> DevEmulation { emulations[tab.id] ?? DevEmulation() }

    /// What `tab` emulates from now: put to its page at once, through its
    /// recorder's inspector, and again each time that connects anew.
    func emulate(_ emulation: DevEmulation, for tab: Tab) {
        emulations[tab.id] = emulation == DevEmulation() ? nil : emulation
        emulation.apply(to: tab)
    }

    /// The size a page's view is laid out at on the stage, for a tab in
    /// Developer Mode emulating a device; nil to fill the stage.
    func device(for web: WKWebView) -> CGSize? {
        guard !emulations.isEmpty,
              let tab = Browsers.all.lazy.flatMap(\.tabs).first(where: { $0.built === web }), isOn(tab) else { return nil }
        return emulations[tab.id]?.size
    }

    /// Whether reloads of the site at `url` skip the cache.
    func skipsCache(_ url: URL?) -> Bool {
        guard let host = Self.host(of: url) else { return false }
        return cacheOff.contains(host)
    }

    func setSkipsCache(_ on: Bool, for url: URL?) {
        guard let host = Self.host(of: url) else { return }
        if on { cacheOff.insert(host) } else { cacheOff.remove(host) }
    }
}

extension Browser {
    /// ⇧⌥⌘I, and the site card's switch: Developer Mode for the site in front.
    func toggleDeveloperMode() {
        guard let tab = active, DevMode.host(of: tab.pageAddress) != nil else { return }
        DevMode.shared.toggle(tab)
    }
}
