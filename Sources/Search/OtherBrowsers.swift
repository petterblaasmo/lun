import SwiftUI
import WebKit

/// Another browser on this Mac for one web address: the same choices in a
/// tab's and a bookmark's menu, the File menu and WebKit's own link menu.
/// Never from a private tab, and never for an address with a name or a
/// password in it: both would leave a trace where nobody looks for one.
@MainActor
struct OtherBrowsers {
    struct App: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let path: URL
    }

    let url: URL
    let apps: [App]

    /// Nil when there is nothing to choose, so the menu has no such line.
    init?(_ url: URL?, from tab: Tab?, installed: @MainActor () -> [App] = { InstalledBrowsers.shared.current }) {
        guard let tab, !tab.shy, tab.store.isPersistent,
              let url, ["https", "http"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        var seen = Set<String>()
        let choices = installed().filter {
            // Lun itself, and copies of it built for trying things out.
            $0.id != Bundle.main.bundleIdentifier && !$0.id.hasPrefix("com.lunbrowser.lun")
                && seen.insert($0.id).inserted
        }
        guard !choices.isEmpty else { return nil }
        self.url = url
        apps = choices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    fileprivate func open(_ app: App) {
        // A probe writes the choice down and starts nothing.
        if getenv("SEARCH_PROBE") != nil {
            Browser.handedOff.append("browser: \(app.id) \(url.absoluteString)")
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: app.path, configuration: NSWorkspace.OpenConfiguration())
    }

    // MARK: - in the menus

    fileprivate static let title = "Open in Another Browser"

    /// Among a bookmark's lines, nothing or one.
    static func entries(_ url: URL, in browser: Browser) -> [BookmarkActions.Entry] {
        guard let browsers = OtherBrowsers(url, from: browser.active) else { return [] }
        return [.menu(title, browsers.apps.map { app in .button(app.name) { browsers.open(app) } })]
    }

    var linkItem: NSMenuItem {
        let item = NSMenuItem(title: "Open Link in Another Browser", action: nil, keyEquivalent: "")
        let menu = NSMenu()
        for app in apps { menu.addItem(Pick(app.name) { open(app) }) }
        item.submenu = menu
        return item
    }

    /// In a page's menu on a link, under the lines that open it here. WebKit
    /// tells a menu nothing of the link it is for, so it is the one the
    /// press that brought the menu was on (PopupGestureRelay).
    static func offer(in menu: NSMenu, after index: Int, for page: PageView) {
        let link = page.pressedLink
        page.pressedLink = nil
        guard let link, Date().timeIntervalSince(link.at) < 2,
              let browsers = OtherBrowsers(link.url, from: PopupGestureRelay.tab(for: page)) else { return }
        var at = index + 1
        while at < menu.items.count,
              menu.items[at].isAlternate || menu.items[at].identifier?.rawValue.hasPrefix("SearchOpenLinkIn") == true { at += 1 }
        menu.insertItem(browsers.linkItem, at: at)
    }

    private final class Pick: NSMenuItem {
        private let run: () -> Void

        init(_ title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(pick), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError() }

        @objc private func pick() { run() }
    }
}

/// The same in a SwiftUI menu, a tab's or the File menu's, drawn again when
/// macOS has answered which browsers there are.
struct OtherBrowsersMenu: View {
    private let tab: Tab?
    // Kept beside the tab: an empty tab gone to a page is the same tab, and
    // the File menu would go on without the line.
    private let url: URL?
    @ObservedObject private var installed = InstalledBrowsers.shared

    init(_ tab: Tab?) {
        self.tab = tab
        url = tab?.address
    }

    var body: some View {
        if let browsers = OtherBrowsers(url, from: tab) {
            if browsers.apps.count == 1, let app = browsers.apps.first {
                // Never a submenu of one thing.
                Button("Open in \(app.name)") { open(app) }
            } else {
                Menu(OtherBrowsers.title) {
                    ForEach(browsers.apps) { app in Button(app.name) { open(app) } }
                }
            }
        }
    }

    /// The page there is when it is chosen: the menu bar isn't drawn again
    /// for every page a tab goes on to.
    private func open(_ app: OtherBrowsers.App) { OtherBrowsers(tab?.address, from: tab)?.open(app) }
}

/// The apps macOS opens web addresses with. Asked for off the main thread
/// and kept: the first question takes up to 50 ms and the next ones 4,
/// time no menu should wait for. Asked again when a menu wants them and the
/// answer is a minute old, so a browser installed today is in the next one.
@MainActor
final class InstalledBrowsers: ObservableObject {
    static let shared = InstalledBrowsers()

    @Published private(set) var apps: [OtherBrowsers.App] = []
    private var asked: TimeInterval?
    /// A test's own, in place of what this Mac has.
    var staged: [OtherBrowsers.App]?

    var current: [OtherBrowsers.App] {
        if let staged { return staged }
        let now = ProcessInfo.processInfo.systemUptime
        if asked.map({ now - $0 > 60 }) ?? true {
            asked = now
            Task.detached(priority: .utility) {
                let found = Self.look()
                await MainActor.run { if self.apps != found { self.apps = found } }
            }
        }
        return apps
    }

    /// Asked about a plain web address, so an app that takes only its own
    /// site's links isn't one of them.
    nonisolated static func look() -> [OtherBrowsers.App] {
        let probe = URL(string: "https://example.com")!
        return NSWorkspace.shared.urlsForApplications(toOpen: probe).compactMap { path in
            guard let id = Bundle(url: path)?.bundleIdentifier else { return nil }
            let name = FileManager.default.displayName(atPath: path.path).replacingOccurrences(of: ".app", with: "")
            return OtherBrowsers.App(id: id, name: name, path: path)
        }
    }
}
