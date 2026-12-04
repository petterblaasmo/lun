import Foundation
import WebKit

// Keep Open: the Agent Lab kept as a hub for working on a site, between
// agents. While it is pinned the Lab stays when the last agent goes, and
// so do that agent's headless tabs; the next agent let in (asked as ever)
// is given them. Their cookies and storage are one lasting store of the
// hub's own, the same on every launch, so a sign-in to a dev server stays
// signed in. You can browse in them yourself while no agent is working,
// and an agent can ask where you are (view_state). Unpinned, the hub's
// tabs close as an agent's do when it ends.
//
// The pin is remembered across launches: a preference, no Settings row.

@MainActor
final class AgentHub {
    static let shared = AgentHub()

    /// Where the pin is kept.
    static let key = "agentLab.keepOpen"
    /// The hub's store on this Mac, always the same one. A test world has a
    /// store of its own, which its wipe removes with the world's others.
    static let lasting = UUID(uuidString: "4C554E48-5542-4000-8000-000000000001")!
    static var storeID: UUID { Store.testing ? Store.probeStore(3) : lasting }
    /// What view_state calls a page in the hub's store.
    static let profileName = "hub"

    private var made: WKWebsiteDataStore?
    /// The tabs it holds, kept when their agent went; weak, as the window
    /// they are in holds them.
    private var held: [WeakTab] = []

    private struct WeakTab {
        weak var tab: Tab?
    }

    var pinned: Bool {
        get { Store.settings.bool(forKey: Self.key) }
        set { Store.settings.set(newValue, forKey: Self.key) }
    }

    /// The hub's lasting store, made the first time it is needed.
    var store: WKWebsiteDataStore {
        if let made { return made }
        let store = WKWebsiteDataStore(forIdentifier: Self.storeID)
        BrowserProxy.shared.attach(store)
        made = store
        return store
    }

    /// Whether a store is the hub's.
    static func isHub(_ store: WKWebsiteDataStore) -> Bool {
        store.identifier == storeID
    }

    /// The tabs it holds that are still open.
    var tabs: [Tab] {
        let open = Set(Browsers.all.flatMap(\.agentPages).map(\.id))
        held.removeAll { $0.tab.map { !open.contains($0.id) } ?? true }
        return held.compactMap(\.tab)
    }

    func holds(_ id: Tab.ID) -> Bool { tabs.contains { $0.id == id } }

    /// An agent's headless tabs, kept as its connection ends.
    func keep(_ kept: [Tab]) {
        for tab in kept where !holds(tab.id) { held.append(WeakTab(tab: tab)) }
    }

    /// No longer held: unpinned, or closed.
    func forget() {
        held.removeAll()
    }

    /// Which of an agent's tabs stay when it ends: all of its headless
    /// ones while pinned, none otherwise.
    static func staying(_ headless: [Tab.ID], pinned: Bool) -> Set<Tab.ID> {
        pinned ? Set(headless) : []
    }
}

/// A page served from this Mac or the local network, as a dev server is:
/// localhost, 127.0.0.1, [::1] and *.local. The address field badges it.
enum LabDevHost {
    static func matches(_ url: URL?) -> Bool {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" { return true }
        if host.hasSuffix(".local"), host.count > ".local".count { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { part in
            guard let number = Int(part), part.count <= 3 else { return false }
            return (0...255).contains(number)
        }
    }
}

extension PageScripts {
    /// Where you last clicked in a page: the element at that point, kept in
    /// Search's own world, where the page can't read or fake it. Taken as
    /// the click comes in, from the click itself, so an agent's own clicks
    /// are never yours.
    static func youClicked(x: Double, y: Double) -> String {
        call(#"""
        (function (x, y) {
          var el = document.elementFromPoint(x, y);
          while (el && el.shadowRoot) {
            var deeper = el.shadowRoot.elementFromPoint(x, y);
            if (!deeper || deeper === el) break;
            el = deeper;
          }
          var target = el && el.closest ? (el.closest(SEL) || el) : el;
          globalThis.__lunYou = target ? { role: role(target), name: name(target), at: Date.now() } : null;
          return JSON.stringify({ ok: true });
        })
        """#, [x, y])
    }

    /// view_state's page part: the viewport, the scroll, and you: your last
    /// click, what you have selected and what has the keys. A secret
    /// field's text is never given, nor what is selected in it.
    static func viewState() -> String {
        call(#"""
        (function () {
          var you = globalThis.__lunYou || null, click = null;
          if (you) click = { role: you.role, name: you.name, ago: Math.max(0, Math.round((Date.now() - you.at) / 1000)) };
          var el = document.activeElement, selection = null, focused = null;
          if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA')) {
            if (!secret(el)) {
              try {
                var from = el.selectionStart, to = el.selectionEnd;
                if (from != null && to > from) selection = String(el.value).slice(from, to).slice(0, 500);
              } catch (e) {}
            }
          } else {
            var text = String(getSelection() || '').trim();
            if (text) selection = text.slice(0, 500);
          }
          if (el && el !== document.body && el !== document.documentElement) {
            focused = { role: role(el), name: name(el) };
            if (secret(el)) focused.secret = true;
          }
          var root = document.documentElement;
          return JSON.stringify({
            viewport: { width: innerWidth, height: innerHeight },
            scroll: { x: Math.round(scrollX), y: Math.round(scrollY), height: root ? root.scrollHeight : 0 },
            you: { last_click: click, selection: selection, focused: focused }
          });
        })
        """#, [])
    }
}
