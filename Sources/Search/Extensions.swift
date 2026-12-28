import AppKit
import SwiftUI
import WebKit
import Combine

// Chrome extensions, on WebKit.
//
// The engine is Apple's: WKWebExtension, the same one Safari runs its
// extensions on, reading the same manifest.json a Chrome extension ships.
// What is here is the browser's half of the contract — which tabs exist and
// which one is in front, what a new tab or a popup means in this window, who
// is asked for a permission and how — plus the Chrome Web Store install
// (Crx.swift) and the APIs WebKit doesn't have, filled in natively
// (ExtensionShims.swift, ExtensionNative.swift, ExtensionSocket.swift).
//
// Tab is a Swift class and the protocols are Objective-C ones, so each tab
// is represented to WebKit by a small adapter kept here. A tab can be in the
// row with no web view at all — asleep, or put down — and is reported with
// none; `built` is read, never `web`, which would make one.

/// One installed extension, as the list in Settings shows it.
struct Installed: Codable, Identifiable, Equatable {
    /// The Chrome Web Store id, or for one loaded from a folder the id
    /// Chrome would give it ("local-…" in lists written before that).
    let id: String
    var name: String
    var version: String
    var enabled: Bool
    var fromStore: Bool
    /// The permissions it was installed with, so an update that asks for more
    /// is asked about rather than slipped through.
    var permissions: [String]
    /// Kept in the row beside the menu rather than only in it. Optional, so
    /// a list written before there was pinning still reads.
    var pinned: Bool? = nil
    /// For one loaded from a folder: where that folder is, so Reload can
    /// bring the author's latest edits in. Kept with its links resolved:
    /// the path its id was worked out from.
    var source: String? = nil
    /// For one added from Settings › Extensions › From Safari apps: the app
    /// it came in. Reload then copies only while that app's signature still
    /// holds (SafariApps.still).
    var fromApp: String? = nil
    /// A store update waiting for an OK to more access (or a different
    /// description of it): its version. Shown in Settings › Extensions until
    /// it is taken in, so one held can't go unseen (idea 1147).
    var heldUpdate: String? = nil
    /// Switched off by Lun, as it was stuck in a loop: how many times a
    /// second it asked Lun for something (ExtensionCosts). Kept, so its row
    /// still says why after a relaunch, until it is switched on again.
    var paused: Int? = nil

    /// Whether Reload may copy from `source` under this id: a link put on
    /// the way since would bring in another folder, which has another id.
    /// "local-…" ids came from no path, and reload as they always did.
    var sourceKeepsID: Bool {
        guard let source, !fromStore, !id.hasPrefix("local-") else { return true }
        return Crx.unpackedID(for: URL(fileURLWithPath: source, isDirectory: true)) == id
    }
}

/// installed.json: the list of installed extensions, read at launch and
/// written on every change. One that is there but doesn't read is set aside
/// as installed.unreadable-<stamp>.json (Store.read)
/// before anything is saved: read as empty and written over at the next
/// change, it took every extension with it, and nothing on the disk said
/// which they had been. While it can't be set aside, it isn't written over.
enum InstalledList {
    /// The extensions the file lists: none with no file (the first launch).
    static func read(_ file: URL) -> [Installed] {
        Store.read(file) { try? JSONDecoder().decode([Installed].self, from: $0) } ?? []
    }

    static func write(_ items: [Installed], to file: URL) {
        guard Store.mayWrite(file) else {
            NSLog("Extensions: installed.json didn't read and couldn't be set aside; not written over")
            return
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: file, options: .atomic)
    }
}

@available(macOS 15.4, *)
@MainActor
final class Extensions: NSObject, ObservableObject {
    // Bound once: a running web view can't change its extension controller.
    // Lun: always, with no switch (upstream's "profiles.extensions"); those
    // there were before are copied to each profile once (ProfileExtensionsMove).
    static let separate = true
    private static var owners: [UUID: Extensions] = [:]
    static var shared: Extensions { of(Profile.personalID) }
    static var front: Extensions { of(Browsers.front?.profileID ?? Profile.personalID) }

    static func of(_ profile: UUID) -> Extensions {
        let id = separate ? profile : Profile.personalID
        if let owner = owners[id] { return owner }
        ProfileExtensionsMove.runOnce()
        let owner = Extensions(profile: id)
        owners[id] = owner
        return owner
    }

    /// A choice belongs to this import only. A deleted destination must
    /// never silently install into Personal or the front window.
    static func importTarget(_ choice: UUID?, from current: UUID) -> Extensions? {
        guard separate else { return shared }
        let id = choice ?? current
        guard Profiles.shared.list.contains(where: { $0.id == id }) else { return nil }
        return of(id)
    }

    static func owner(of context: WKWebExtensionContext) -> Extensions? {
        context.webExtensionController?.delegate as? Extensions
    }

    static func owner(of view: WKWebView?) -> Extensions? {
        view?.configuration.webExtensionController?.delegate as? Extensions
    }

    let profile: UUID
    let defaults: UserDefaults
    let recovery = ExtensionWorkerRecovery()
    /// What each one costs, and the brake on one stuck in a loop.
    let costs = ExtensionCosts()
    // A group change should only wake workers that can see that group.
    lazy var groupWatch = GroupWatch(
        read: { [weak self] in
            Set((self?.browsers ?? []).flatMap(ExtensionShims.listedGroups).map {
                GroupWatch.Shape(id: $0.id, name: $0.name, collapsed: $0.collapsed)
            })
        },
        soon: { work in DispatchQueue.main.async { MainActor.assumeIsolated { work() } } })
    /// This profile's downloads, for its extensions that listen.
    lazy var downloadWatch = DownloadWatch(
        read: { [weak self] in self.map { ExtensionDownload.going(for: $0) } ?? [] },
        kept: { ExtensionDownload.kept($0) },
        soon: { work in DispatchQueue.main.async { MainActor.assumeIsolated { work() } } },
        signals: { DownloadWatch.signals($0) })
    var askedDownloads: [URL: String] = [:]
    var ownDownloads: [String: Set<String>] = [:]
    private var startingUp = false
    private var retired = false
    private let websites: WKWebsiteDataStore
    var browsers: [Browser] {
        Self.separate ? Browsers.all.filter { $0.profileID == profile } : Browsers.all
    }

    func scoped(_ id: String) -> String {
        profile == Profile.personalID ? id : profile.uuidString + ":" + id
    }

    func attach(_ configuration: WKWebViewConfiguration) {
        configuration.webExtensionController = controller
        recovery.attach(configuration.userContentController)
    }

    let controller: WKWebExtensionController
    /// When `controller` was made: WebKit counts its first five seconds as
    /// the browser starting (see `installReason`).
    private let controllerMade: Date
    @Published private(set) var installed: [Installed] = []
    /// The loaded ones, by id.
    @Published private(set) var contexts: [String: WKWebExtensionContext] = [:]
    /// Bumped when any extension's button changes — icon, badge, enabled.
    @Published private(set) var actionsChanged = 0
    /// Store ids being fetched and installed right now.
    @Published private(set) var busy: Set<String> = []
    /// Errors an extension's pages and worker ran into, newest last, a few
    /// dozen at most per extension.
    @Published private(set) var errors: [String: [String]] = [:]
    /// Why each extension that is switched on isn't running: WebKit's own
    /// words from the last time it was taken up, until it next starts or
    /// is switched off. Settings › Extensions shows it in place of a row
    /// that looked like any other (#1208).
    @Published private(set) var notStarted: [String: String] = [:]
    /// The ones Lun has stopped restarting (see standsDown), with the line
    /// their row in Settings › Extensions says it in.
    @Published private(set) var stoodDown: [String: String] = [:]

    /// Something an extension's button or its row shows changed outside
    /// this file (where it runs, ExtensionSiteAccess.swift).
    func buttonsChanged() { actionsChanged += 1 }

    func noteError(_ text: String, for id: String) {
        var list = errors[id] ?? []
        list.append(text)
        errors[id] = Array(list.suffix(40))
    }

    /// The browser to act in when an extension opens something or is told
    /// something: the window in front's (see Windows.swift).
    var browser: Browser? {
        if let front = Browsers.front, !Self.separate || front.profileID == profile { return front }
        return browsers.first { !$0.isPrivate } ?? browsers.first
    }
    private var adapters: [Tab.ID: ExtensionTab] = [:] {
        // A tab's adapter came, went or was replaced: lists of them are old.
        didSet { for kept in shown.values { kept.adapters = nil } }
    }
    /// Each window's row as WebKit last heard it, by browser.
    private var orders: [ObjectIdentifier: [Tab.ID]] = [:]
    private var watching: [Tab.ID: [AnyCancellable]] = [:]
    /// Sites a click on its button gave each extension, by tab, while its
    /// "Runs on" isn't every site (ExtensionSiteAccess.swift).
    var clickGrants: [String: [Tab.ID: ClickGrant]] = [:]
    /// Pages you see that are in no window's row (see openedAside).
    private var aside: Set<Tab.ID> = []
    /// The one over each window's row, in the place of its tab in front
    /// (see settle), by window.
    private var forward: [ObjectIdentifier: Forward] = [:]
    private struct Forward {
        weak var tab: Tab?
        weak var browser: Browser?
    }
    /// The agent's page you took over, and the window whose stage shows it:
    /// there is one stage.
    private static weak var taken: Tab?
    private static weak var takenIn: Browser?
    /// The tab settle() just told these extensions is in front, by window.
    private var settledOn: [ObjectIdentifier: (tab: Tab.ID, extensions: Set<String>)] = [:]
    /// The small windows, each a window of its own, by its tab.
    private var littles: [Tab.ID: ExtensionWindow] = [:]
    /// Each window's adapter, by browser.
    private var windows: [ObjectIdentifier: ExtensionWindow] = [:]
    /// Each window's subscriptions to its row and its tab in front.
    private var following: [ObjectIdentifier: [AnyCancellable]] = [:]
    /// A tab gone from one window's row into another's, and where it was.
    private var inTransit: [Tab.ID: (window: ObjectIdentifier, orders: [String: [Tab.ID]])] = [:]
    /// Every extension switched on has loaded, at launch.
    private(set) var started = false
    /// Waiting for that (see whenStarted).
    private var onStarted: [() -> Void] = []
    /// The window in front's adapter.
    var window: ExtensionWindow? { browser.map(window(of:)) }

    func window(of browser: Browser) -> ExtensionWindow {
        let key = ObjectIdentifier(browser)
        if let known = windows[key] { return known }
        let made = ExtensionWindow(owner: self, browser: browser)
        windows[key] = made
        return made
    }
    /// Where each extension's button is on screen, for its popup to hang from,
    /// by window. All the copies there are, the newest last: a change of
    /// layout has the old one's and the new one's at once, and one of them
    /// may be drawn where nobody sees it.
    var anchors: [ObjectIdentifier: [String: [WeakView]]] = [:]

    func registerAnchor(_ view: NSView, for id: String, in browser: Browser) {
        let key = ObjectIdentifier(browser)
        anchors[key, default: [:]][id, default: []].removeAll { $0.view == nil }
        anchors[key, default: [:]][id, default: []].append(WeakView(view))
    }

    func isOwnButton(_ view: NSView?, for id: String) -> Bool {
        guard let view else { return false }
        return anchors.values.contains { $0[id]?.contains { $0.view === view } == true }
    }

    static var folder: URL { Store.folder.appendingPathComponent("Extensions", isDirectory: true) }

    /// An extension's pages are served from chrome-extension://<id>/, the
    /// address they have in Chrome — Search uses the same ids. Servers allow
    /// their own extension in by that origin (Raindrop's refuses any other),
    /// and sites look for an extension at it. WebKit's own
    /// webkit-extension:// is what Search used before; addresses kept from
    /// then are read as the new ones.
    static let scheme = "chrome-extension"
    static let formerScheme = "webkit-extension"

    static func current(_ url: URL) -> URL {
        guard url.scheme == formerScheme, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = scheme
        return parts.url ?? url
    }
    static func root(_ profile: UUID) -> URL {
        profile == Profile.personalID ? folder : Store.folder
            .appendingPathComponent("ProfileExtensions", isDirectory: true)
            .appendingPathComponent(profile.uuidString, isDirectory: true)
    }

    static func suite(_ profile: UUID) -> String {
        Store.ownIdentifier + ".extensions." + (Store.world ?? "main") + "." + Store.webKitID(profile).uuidString
    }

    private var list: URL { Self.root(profile).appendingPathComponent("installed.json") }
    static func folder(for id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }
    func package(_ id: String) -> URL { Self.root(profile).appendingPathComponent(id, isDirectory: true) }
    private func stagingFolder(for id: String) -> URL {
        Self.root(profile).appendingPathComponent(".staging-\(id)-\(UUID().uuidString)", isDirectory: true)
    }

    static func forgetProfile(_ profile: UUID) {
        guard profile != Profile.personalID else { return }
        let existing = owners.removeValue(forKey: profile)
        guard existing != nil || FileManager.default.fileExists(atPath: root(profile).path) else { return }
        if let owner = existing {
            owner.retired = true
            owner.updateClock?.invalidate()
            owner.updateRound?.cancel()
            for id in Array(owner.contexts.keys) { owner.unload(id) }
        }
        Store.suite(suite(profile))?.removePersistentDomain(forName: suite(profile))
        try? FileManager.default.removeItem(at: root(profile))
        // The profile's website store is erased by Profiles.delete. WebKit
        // keeps extension local storage in a separate, identified store.
        Task {
            let controller = existing?.controller ?? WKWebExtensionController(configuration: .init(identifier: Store.webKitID(profile)))
            let types = WKWebExtensionController.allExtensionDataTypes
            let records = await controller.dataRecords(ofTypes: types)
            if !records.isEmpty { await controller.removeData(ofTypes: types, from: records) }
        }
    }

    /// One loaded from a folder is copied in links and all, and both WebKit,
    /// serving its files, and the shim, rewriting its pages, go where a link
    /// points. So a link stays only if what it names is there and inside the
    /// package; one leading anywhere else, or nowhere, is taken out. (A
    /// package from the store with any link in it is refused whole: see
    /// Crx.) Throws if one couldn't be taken out.
    nonisolated static func unlinkOutside(_ root: URL) throws {
        guard let base = realpath(root.path, nil) else { return }
        let inside = String(cString: base) + "/"
        free(base)
        let files = FileManager.default
        let found = files.enumerator(at: root, includingPropertiesForKeys: [.isSymbolicLinkKey])
        while let item = found?.nextObject() as? URL {
            guard (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true else { continue }
            var kept = false
            if let real = realpath(item.path, nil) {
                kept = String(cString: real).hasPrefix(inside)
                free(real)
            }
            if !kept { try files.removeItem(at: item) }
        }
    }

    private static let registerScheme: Void = WKWebExtension.MatchPattern.registerCustomURLScheme(Extensions.scheme)

    private init(profile: UUID) {
        _ = Self.registerScheme
        self.profile = profile
        let personal = profile == Profile.personalID
        guard let settings = personal ? Store.settings : Store.suite(Self.suite(profile)) else {
            preconditionFailure("Could not open the profile's extension settings")
        }
        defaults = settings
        // The profile's own store, with its proxy route on it already
        // (Profiles.store, SpaceProxy): extensions' pages go the way that
        // profile's spaces' do, from their first fetch.
        websites = Profiles.store(profile)
        // Another profile's extensions keep their storage under its own
        // identifier. A test run keeps Personal's apart, as it does its
        // cookies and passwords; so does a folder of its own (--user-data-dir).
        let configuration: WKWebExtensionController.Configuration
        if !personal { configuration = .init(identifier: Store.webKitID(profile)) }
        else if Store.userDataDirectory != nil || Store.testing && !Store.ownContainer {
            configuration = .init(identifier: Store.webKitID(Store.probeStore(2)))
        } else { configuration = .default() }
        configuration.defaultWebsiteDataStore = websites
        let views = configuration.webViewConfiguration ?? WKWebViewConfiguration()
        // Its own configuration starts with WebKit's default store; an
        // extension's pages keep what they store where the browser does —
        // and a test run's apart from the real one's.
        views.websiteDataStore = websites
        // The tabs' pool (see Web.pool). Without it each background page
        // WebKit makes for a worker got a pool of its own, started cold on
        // the main thread as the worker woke, the window stuck meanwhile.
        views.processPool = Web.pool
        // The same user agent as the web tabs, to the letter. WebKit gives
        // workers the user agent of the last page that loaded and, when it
        // differs, stops the running workers to apply it — and extension
        // workers it then never starts again: every page that opened killed
        // the extensions. Extensions are told they run in Chrome by the shim
        // instead (navigator.userAgent in their pages and workers).
        views.applicationNameForUserAgent = Web.userAgentName
        // A test run sits behind other windows, where WebKit slows its views
        // to a crawl and messages between an extension's popup and its
        // worker stop arriving. Not what anyone is testing.
        if Store.testing, !Store.measuring { views.preferences.inactiveSchedulingPolicy = .none }
        // Screen recording: an extension's pages ask Search through this,
        // which knows which page is asking (see ExtensionCapture).
        views.userContentController.addScriptMessageHandler(ExtensionCapture.shared, contentWorld: .page, name: ExtensionCapture.channel)
        pageScripts = views.userContentController
        if personal { Extensions.pages = views.userContentController }
        recovery.attach(views.userContentController)
        ExtensionCapture.mockDevices(views.preferences)
        Web.backspaceStays(views.preferences)
        SoundBuffer.keepShort(views.preferences)
        configuration.webViewConfiguration = views
        controller = WKWebExtensionController(configuration: configuration)
        controllerMade = Date()
        super.init()
        controller.delegate = self
        costs.owner = self
        recovery.started = { [weak self] in self?.costs.started($0) }
        recovery.opened = { [weak self] in self?.costs.asked($0, from: $1) }
        recovery.injected = { [weak self] in self?.costs.injected($0, $1, into: $2) }
        installed = InstalledList.read(list)
        // An extension that held the proxy when Lun quit holds it again
        // from the first page, as in Chrome (ExtensionProxy.swift); its
        // worker is woken when a proxy asks it for a sign-in.
        if personal { ExtensionProxyAuth.wake = { [weak self] id in self?.contexts[id]?.loadBackgroundContent { _ in } } }
        BrowserProxy.shared.extensionsChanged(self)
    }

    // MARK: - starting

    func start(for browser: Browser) {
        attach(browser)
        // None of them after two launches that died as they opened: one of
        // them may be why (LaunchMark.swift). They start at the next launch.
        guard !Launch.careful else { return }
        guard !startingUp, !started, !retired else { return }
        startingUp = true
        let begin: @MainActor () -> Void = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !retired else { return }
                await forgetWorkersIfChanged()
                await forgetLeftOver()
                // One after another, each once the worker before it is up:
                // started all at once, WebKit fails some of their workers and
                // never tries them again.
                let enabled = await wantedFirst(installed.filter(\.enabled))
                for (n, item) in enabled.enumerated() {
                    // Installed or switched on since, and so loaded already:
                    // WebKit refuses a second at the same address, and one
                    // that runs was then listed as not started.
                    guard contexts[item.id] == nil, loadTickets[item.id] == nil else { continue }
                    await load(item)
                    if n < enabled.count - 1 { await settle(item.id) }
                }
                guard !retired else { return }
                markStarted()
                // Their rules, built as they loaded (Trim.swift).
                Trim.rulesBuilt()
                checkForUpdates()
            }
        }
        // Once the window is up: loading one takes the main thread for tens
        // of milliseconds (uBlock Origin Lite, 45), and the first frame
        // waited behind it. A launch started hidden has no frame to wait
        // for, and waited a second or so for a window that doesn't show
        // while the page it restored loaded without its extensions (#199).
        if NSApp.isHidden { begin() } else { Links.onceShown(begin) }
    }

    /// The order they start in: what you would miss first, first. A password
    /// manager, those with a script for a page on screen now, those with a
    /// button showing, then the rest, each as installed. With eight of them
    /// the last one was ready seconds after the window.
    private func wantedFirst(_ items: [Installed]) async -> [Installed] {
        let pages = browsers.flatMap { browser in
            browser.tabs.filter { browser.visibleTabIDs.contains($0.id) }.compactMap(\.pageAddress)
        }
        let access = Dictionary(items.map { ($0.id, siteAccess($0.id)) }, uniquingKeysWith: { first, _ in first })
        let folders = items.map { ($0.id, package($0.id)) }
        // Their manifests are read away from the main thread.
        let here = await Task.detached(priority: .userInitiated) {
            Set(folders.filter { id, folder in
                let seen = pages.filter { page in page.host().map { access[id]?.covers($0) ?? true } ?? false }
                guard !seen.isEmpty, let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
                      let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
                return seen.contains { ExtensionPageScript.mayScript($0, manifest: manifest, hasScripting: false) }
            }.map(\.0))
        }.value
        let managers = Set(items.filter { SiteAccess.needsEverySite(name: $0.name, said: settings(for: $0.id)) }.map(\.id))
        return Extensions.wantedFirst(items, managers: managers, here: here)
    }

    nonisolated static func wantedFirst(_ items: [Installed], managers: Set<String>, here: Set<String>) -> [Installed] {
        let groups = Dictionary(grouping: items) { item in
            if managers.contains(item.id) { return 0 }
            if here.contains(item.id) { return 1 }
            return item.pinned == true ? 2 : 3
        }
        return groups.sorted { $0.key < $1.key }.flatMap(\.value)
    }

    /// Waits for the worker WebKit is starting for this one to be up, or to
    /// have failed; no longer than the pause every one of them used to take
    /// in full, up or not.
    private func settle(_ id: String) async {
        guard let context = contexts[id], context.webExtension.hasBackgroundContent else { return }
        _ = await Extensions.startBackground(of: context, within: 0.4)
    }

    /// Whether a page loaded now would miss extensions still to load.
    var starting: Bool { !started && installed.contains(where: \.enabled) }

    /// Runs once every extension switched on has loaded, or after `limit`
    /// seconds, whichever comes first — for a page that should have its
    /// extensions' early scripts, and shouldn't wait forever for them.
    func whenStarted(within limit: TimeInterval, _ then: @escaping () -> Void) {
        guard starting else { return then() }
        var done = false
        let once: @MainActor () -> Void = {
            guard !done else { return }
            done = true
            then()
        }
        onStarted.append(once)
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { MainActor.assumeIsolated { once() } }
    }

    private func markStarted() {
        started = true
        let waiting = onStarted
        onStarted = []
        waiting.forEach { $0() }
    }

    // MARK: - workers WebKit remembers

    /// WebKit keeps each extension's service worker registered from one
    /// launch to the next, with the scripts it fetched then, and may start
    /// that copy rather than what is on disk now. A copy from another build
    /// of the shim or another version of the extension can leave the worker
    /// dead for good — reinstalling, reloading and restarting all bring the
    /// same stale copy back (Vimium's keys stopped working, for one). WebKit
    /// lists no records for extension origins, so there is no clearing one
    /// extension's alone; clearing them all stops the workers that run. So
    /// it is done at launch, before any extension loads, and only when what
    /// they would run has changed since. Websites' workers go with them and
    /// are registered again on the next visit.
    private static let workersKey = "extensions.workers"

    private var workers: String {
        ([ExtensionShims.version] + installed.map { "\($0.id) \($0.version)" }.sorted()).joined(separator: "\n")
    }

    private func forgetWorkersIfChanged() async {
        guard defaults.string(forKey: Extensions.workersKey) != workers else { return }
        // With no extension there is no stale copy to clear, only the sites'
        // own workers to lose. The list holds the shim's version, which
        // changes with nearly every update, so every update cost everyone
        // the workers of Google Docs, Gmail, X, YouTube…: each site started
        // from the network again and registered and filled its worker anew,
        // and the first days after an update felt slower (idea 446).
        if !installed.isEmpty {
            await websites.removeData(ofTypes: [WKWebsiteDataTypeServiceWorkerRegistrations], modifiedSince: .distantPast)
        }
        defaults.set(workers, forKey: Extensions.workersKey)
    }

    /// An extension put in again, reloaded or found with its worker dead:
    /// the version alone doesn't tell, so the next launch clears regardless.
    private func workersChanged() {
        defaults.removeObject(forKey: Extensions.workersKey)
    }

    // MARK: - the row, as WebKit sees it

    func adapter(for tab: Tab) -> ExtensionTab {
        if let known = adapters[tab.id] { return known }
        let made = ExtensionTab(tab: tab, owner: self)
        adapters[tab.id] = made
        return made
    }

    /// Private tabs keep nothing and show nothing to an extension you haven't
    /// let in (Settings › Extensions). Even to one you have, only the ones
    /// made since some extension was let in carry the controller; one made
    /// before has no page an extension could reach.
    private func seen(_ tab: Tab) -> Bool { !tab.shy || tab.carriesExtensions }
    func seen(_ tab: Tab, for context: WKWebExtensionContext) -> Bool {
        seen(tab) && (!tab.shy || context.hasAccessToPrivateData)
    }

    /// A window's row looked up once for as long as the turn of the run loop
    /// lasts. For every port an extension opens and every message it sends,
    /// WebKit asks which tab that was, and goes through all of them each
    /// time, each asked for its window and its place: with 200 tabs, most of
    /// what a connection cost Lun (#1785).
    ///
    /// It is never out of date, whatever changes in the same turn. `row` is
    /// the browser's own array, held here: a change to the row can then only
    /// make another array, and every read looks whether it is still this one
    /// (`same`). A row with a private tab is worked out each time, as who
    /// may see that one differs, and so is one with a page over it.
    @MainActor private final class Shown {
        let row: [Tab]
        private(set) lazy var places = Dictionary(row.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        /// No private tab in it: the same to every extension.
        private(set) lazy var open = !row.contains(where: \.shy)
        var adapters: [any WKWebExtensionTab]?
        init(_ row: [Tab]) { self.row = row }
    }
    private var shown: [ObjectIdentifier: Shown] = [:]

    private func shown(in browser: Browser) -> Shown {
        let key = ObjectIdentifier(browser), row = browser.tabs
        if let kept = shown[key], Self.same(kept.row, row) { return kept }
        let made = Shown(row)
        // Let go when the turn is over: it would keep a closed tab alive.
        if shown.isEmpty { DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.shown = [:] } } }
        shown[key] = made
        return made
    }

    /// Whether two rows are one array, without looking at a tab: not merely
    /// equal, but the same storage, which can't have changed while held.
    nonisolated static func same(_ one: [Tab], _ other: [Tab]) -> Bool {
        one.count == other.count && one.withUnsafeBufferPointer { a in
            other.withUnsafeBufferPointer { b in a.baseAddress == b.baseAddress }
        }
    }

    /// The same tabs, as WebKit takes them.
    func visibleAdapters(of browser: Browser, for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        let kept = shown(in: browser)
        guard kept.open, broughtForward(in: browser) == nil else {
            return visibleTabs(of: browser, for: context).map(adapter(for:))
        }
        if let adapters = kept.adapters { return adapters }
        let made: [any WKWebExtensionTab] = kept.row.map(adapter(for:))
        kept.adapters = made
        return made
    }

    /// A window's tabs as this extension sees them, after them the page over
    /// them, if one is (see settle). WebKit's indices and the shim's places
    /// both count in this list.
    func visibleTabs(of browser: Browser, for context: WKWebExtensionContext) -> [Tab] {
        let row = rowTabs(of: browser, for: context)
        // One just kept is in the row already, a moment before follow().
        guard let over = broughtForward(in: browser), seen(over, for: context),
              !row.contains(where: { $0 === over }) else { return row }
        return row + [over]
    }

    /// Only those in its row.
    func rowTabs(of browser: Browser, for context: WKWebExtensionContext) -> [Tab] {
        let kept = shown(in: browser)
        return kept.open ? kept.row : kept.row.filter { seen($0, for: context) }
    }

    /// The first window's: what a bare tab index means.
    func visibleTabs(for context: WKWebExtensionContext) -> [Tab] {
        browsers.first { !$0.isPrivate }.map { visibleTabs(of: $0, for: context) } ?? []
    }

    /// Each extension's view of a row, from what WebKit has told it: a move's
    /// old index counts only the tabs that extension knew of.
    private func visibleOrders(_ order: [Tab.ID]) -> [String: [Tab.ID]] {
        contexts.mapValues { context in
            let open = context.openTabs
            return order.filter { id in adapters[id].map { open.contains($0) } ?? false }
        }
    }

    /// The tab at `index` of the window an extension sees with this frame —
    /// `left, top, width, height` from windows.getAll(), whose order is
    /// WebKit's (the window in front first), not registration order. WebKit
    /// turns the window's frame over by the height of the screen it gives
    /// for the window (screenFrame(for:): the window's own screen), not the
    /// first one: with the window on another display the two differ, and
    /// no tab was found. It is turned back here, give or take two points.
    /// Two windows with one frame (one made over another, or profiles in
    /// one window) are told apart by the tab's address at that place, when
    /// the extension gave it (#872); still two, it is neither.
    func tab(windowFrame frame: CGRect, index: Int, address: String? = nil, for context: WKWebExtensionContext) -> Tab? {
        let places = browsers.map { (window: $0.window, tabs: visibleTabs(of: $0, for: context)) }
            + littleWindows(for: context).compactMap(\.little).map { (window: $0.window, tabs: [$0.tab]) }
        let match = places.filter { place in
            guard let nsWindow = place.window else { return false }
            let window = nsWindow.frame
            let height = (nsWindow.screen ?? NSScreen.main)?.frame.height ?? 0
            return abs(window.minX - frame.minX) <= 2 && abs((height - window.maxY) - frame.minY) <= 2
                && abs(window.width - frame.width) <= 2 && abs(window.height - frame.height) <= 2
        }
        let found = match.compactMap { $0.tabs.indices.contains(index) ? $0.tabs[index] : nil }
        if found.count == 1 { return found[0] }
        guard found.count > 1, let address else { return nil }
        let blank = address.isEmpty || address == "about:blank"
        let same = found.filter { blank ? $0.isBlank : $0.address?.absoluteString == address }
        return same.count == 1 ? same[0] : nil
    }

    /// The window a tab is in, when it is in one's row.
    func browser(of tab: Tab) -> Browser? {
        if batch != nil {
            if batch?.homes == nil {
                var homes: [Tab.ID: Browser] = [:]
                for browser in browsers { for each in browser.tabs where homes[each.id] == nil { homes[each.id] = browser } }
                batch?.homes = homes
            }
            return batch?.homes?[tab.id]
        }
        return browsers.first { shown(in: $0).places[tab.id] != nil }
    }

    /// While follow() tells WebKit of a whole row at once, what WebKit asks
    /// back of every tab (its window, its index) looked up rather than
    /// found by walking every row. Walked each time, a space of a thousand
    /// pins was asked about a million times over and the window hung for
    /// seconds on the switch. Nothing moves a tab while it runs.
    private struct Batch {
        var homes: [Tab.ID: Browser]?
        var places: [ObjectIdentifier: [String: [Tab.ID: Int]]] = [:]
    }
    private var batch: Batch?

    /// The tab's place among those an extension sees in its window.
    func visibleIndex(of tab: Tab, in browser: Browser, for context: WKWebExtensionContext) -> Int {
        guard batch != nil else {
            let kept = shown(in: browser)
            if kept.open, let place = kept.places[tab.id] { return place }
            return visibleTabs(of: browser, for: context).firstIndex { $0.id == tab.id } ?? NSNotFound
        }
        let window = ObjectIdentifier(browser), name = context.uniqueIdentifier
        if let places = batch?.places[window]?[name] { return places[tab.id] ?? NSNotFound }
        var places: [Tab.ID: Int] = [:]
        for (index, each) in visibleTabs(of: browser, for: context).enumerated() where places[each.id] == nil {
            places[each.id] = index
        }
        batch?.places[window, default: [:]][name] = places
        return places[tab.id] ?? NSNotFound
    }

    func activeAdapter(for context: WKWebExtensionContext) -> ExtensionTab? {
        browser.flatMap { activeAdapter(of: $0, for: context) }
    }

    /// The tab in front of a window, as an extension may see it. A private
    /// one it may not see: the window's last one it may, as Chrome answers,
    /// rather than none — with none, WebKit dropped the whole window, and
    /// tabs.query({}) came back empty (found by Security).
    func activeAdapter(of browser: Browser, for context: WKWebExtensionContext) -> ExtensionTab? {
        if let over = broughtForward(in: browser), seen(over, for: context) { return adapter(for: over) }
        if let tab = browser.active, seen(tab, for: context) { return adapter(for: tab) }
        let last = rowTabs(of: browser, for: context).max { $0.touched < $1.touched }
        return last.map(adapter(for:))
    }

    // MARK: - every window, followed

    /// A window's browser, told to WebKit and followed: its row and its
    /// tab in front.
    func attach(_ browser: Browser) {
        guard !Self.separate || browser.profileID == profile else { return }
        let key = ObjectIdentifier(browser)
        guard following[key] == nil else { return }
        controller.didOpenWindow(window(of: browser))
        following[key] = [
            browser.$tabs
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak browser] tabs in
                    guard let self, let browser else { return }
                    follow(tabs, in: browser)
                },
            browser.$activeID
                .removeDuplicates()
                .scan((nil, nil)) { ($0.1, $1) }
                .receive(on: DispatchQueue.main)
                .sink { [weak self, weak browser] pair in
                    guard let self, let browser else { return }
                    activated(from: pair.0, to: pair.1, in: browser)
                },
            // A group made, renamed, folded, moved or removed: the extensions
            // listening for tab groups are told, where they used to ask.
            browser.$tabGroups
                .dropFirst()
                .sink { [weak self] _ in self?.groupWatch.changed() },
        ]
    }

    /// Its window closed for good: its tabs, then the window, gone for WebKit.
    func detach(_ browser: Browser) {
        let key = ObjectIdentifier(browser)
        anchors.removeValue(forKey: key)
        guard following.removeValue(forKey: key) != nil else { return }
        settle(browser)
        settledOn[key] = nil
        for id in orders.removeValue(forKey: key) ?? [] {
            if let adapter = adapters[id] {
                for context in contexts.values where context.openTabs.contains(adapter) {
                    context.didCloseTab(adapter, windowIsClosing: true)
                }
            }
            adapters[id] = nil
            watching[id] = nil
            leftSite(id, to: nil)
        }
        if let window = windows.removeValue(forKey: key) { controller.didCloseWindow(window) }
        groupWatch.changed()
    }

    /// A window came to the front (windows.onFocusChanged).
    func focused(_ browser: Browser) {
        guard following[ObjectIdentifier(browser)] != nil else { return }
        controller.didFocusWindow(window(of: browser))
    }

    private func follow(_ tabs: [Tab], in browser: Browser) {
        let outer = batch == nil
        if outer { batch = Batch() }
        defer { if outer { batch = nil } }
        let key = ObjectIdentifier(browser)
        let order = orders[key] ?? []
        let oldOrders = visibleOrders(order)
        let now = tabs.filter(seen)
        let ids = now.map(\.id)
        let kept = Set(ids)
        let gone = order.filter { !kept.contains($0) }
        // Each extension's open tabs, asked of WebKit once: it builds the
        // set afresh on every ask, and asked per tab gone, a thousand tabs
        // leaving with a space cost a thousand sets each.
        let openBefore = contexts.values.map { ($0, $0.openTabs) }
        for id in gone {
            // Moved to another window rather than closed: that window says
            // so when it takes it (see below).
            if browsers.contains(where: { $0 !== browser && $0.tabs.contains { $0.id == id } }) {
                inTransit[id] = (key, oldOrders)
                continue
            }
            // Lifted into a small window (Little.swift): the same tab, moved
            // into that window, once the row has let it go.
            if let little = LittleWindow.holding(id) {
                openedInSmallWindow(little, moved: (browser, oldOrders.compactMapValues { $0.firstIndex(of: id) }))
                continue
            }
            if let adapter = adapters[id] {
                for (context, open) in openBefore where open.contains(adapter) {
                    context.didCloseTab(adapter, windowIsClosing: false)
                }
            }
            adapters[id] = nil
            watching[id] = nil
            leftSite(id, to: nil)
        }
        let before = Set(order)
        for tab in now where !before.contains(tab.id) {
            // Kept from a peek or a small window: the same tab, moved into
            // the row. An agent's page you never had in front is a new tab,
            // and the windowless one they had goes without a word, as an
            // offscreen document does (the shim drops a window -1 onRemoved).
            if aside.contains(tab.id), tookIn(tab, in: browser, after: oldOrders.mapValues(\.count)) {
                aside.remove(tab.id)
                continue
            }
            if aside.remove(tab.id) != nil, let was = adapters.removeValue(forKey: tab.id) {
                for context in contexts.values where context.openTabs.contains(was) {
                    context.didCloseTab(was, windowIsClosing: false)
                }
                watching[tab.id] = nil
            }
            let from = inTransit.removeValue(forKey: tab.id)
                ?? orders.first(where: { $0.key != key && $0.value.contains(tab.id) })
                    .map { ($0.key, visibleOrders($0.value)) }
            if let from, let other = windows[from.0] {
                // From another window: a move between windows, as WebKit has it.
                for context in contexts.values where seen(tab, for: context) {
                    if let index = from.1[context.uniqueIdentifier]?.firstIndex(of: tab.id) {
                        context.didMoveTab(adapter(for: tab), from: index, in: other)
                    }
                }
                orders[from.0]?.removeAll { $0 == tab.id }
                continue
            }
            for context in contexts.values where seen(tab, for: context) {
                context.didOpenTab(adapter(for: tab))
            }
            watch(tab)
        }
        // Moves: anything whose position changed among the ones that stayed,
        // in each extension's own count.
        let present = Set(ids)
        for context in contexts.values {
            let oldOrder = oldOrders[context.uniqueIdentifier] ?? []
            let stayed = oldOrder.filter(present.contains)
            let current = visibleTabs(of: browser, for: context).map(\.id)
            let kept = Set(stayed)
            for (id, now) in zip(stayed, current.filter(kept.contains)) where id != now {
                if let adapter = adapters[id], let oldIndex = oldOrder.firstIndex(of: id), current.firstIndex(of: id) != oldIndex {
                    context.didMoveTab(adapter, from: oldIndex, in: window(of: browser))
                }
            }
        }
        orders[key] = ids
        // A tab opened or closed can make a group or end one.
        groupWatch.changed()
    }

    /// A page you see that is in no window's row: a peek (Peek.swift), or an
    /// agent's live page. An extension is told of it as a tab with no window,
    /// as an offscreen document is: WebKit refuses a content script there
    /// anything from its extension ("Tab not found") on a page it was never
    /// told of, so Stylus styled nothing in a peek, and nothing that asks its
    /// worker first worked there. chrome.tabs.query lists only the row, and
    /// the page you are on (see settle): `browser`, the window it opened over.
    func openedAside(_ tab: Tab, over browser: Browser? = nil) {
        guard seen(tab), aside.insert(tab.id).inserted else { return }
        let adapter = adapter(for: tab)
        adapter.aside = true
        // In front from the start, it is a new tab of that window.
        if let browser { settle(browser) }
        for context in contexts.values where seen(tab, for: context) && !context.openTabs.contains(adapter) {
            context.didOpenTab(adapter)
        }
        watch(tab)
    }

    /// Closed without being kept (Tab.close); nothing for a tab in a row,
    /// which follow() takes care of.
    func closedAside(_ tab: Tab) {
        guard aside.remove(tab.id) != nil else { return }
        if let browser = windowInFront(of: tab) { settle(browser) }
        let little = littles[tab.id]
        if let adapter = adapters[tab.id] {
            adapter.closing = true
            for context in contexts.values where context.openTabs.contains(adapter) {
                context.didCloseTab(adapter, windowIsClosing: little != nil)
            }
        }
        if let little { closedWindow(little, of: tab) }
        adapters[tab.id] = nil
        watching[tab.id] = nil
        leftSite(tab.id, to: nil)
    }

    // MARK: - the page in front of a window's row

    /// An agent's live page is told of as any page outside the row, so
    /// chrome.tabs.query never lists it: the agent's pages are not your
    /// tabs. Taken over and in front of you, it is the page you are on, and
    /// an extension has to find it there. 1Password tells of a lock in every
    /// tab but of an unlock only in the one in front of each window
    /// (tabs.query({active: true})) and in one that comes to the front
    /// (onActivated): it heard Touch ID, told your row's tab, and its icon
    /// in the page stayed locked, a click on it asking for an unlock it
    /// already had (#1718). So while you have it, and only then, it is the
    /// last tab of the window whose stage shows it, and the one in front.
    /// nil: none is, any more.
    static func bringForward(_ tab: Tab?, in browser: Browser?) {
        let was = takenIn
        taken = tab
        takenIn = tab == nil ? nil : browser
        if let was, was !== browser { of(was.profileID).settle(was) }
        if let browser { of(browser.profileID).settle(browser) }
    }

    /// What is over a window's row and in front of you: an agent's page you
    /// took over, on the stage, or else its peek (#1733). None of another
    /// profile's, which are not in `aside` here.
    private func overRow(of browser: Browser) -> Tab? {
        guard following[ObjectIdentifier(browser)] != nil else { return nil }
        if Self.takenIn === browser, let taken = Self.taken, aside.contains(taken.id) { return taken }
        guard browser.peekInFront, let peek = browser.peekTab, aside.contains(peek.id) else { return nil }
        return peek
    }

    /// The page over a window's row came, went or was hidden: extensions
    /// find it as the last tab of the window and the one in front for as
    /// long as it is, and your own tab again after.
    func settle(_ browser: Browser) {
        let key = ObjectIdentifier(browser)
        let was = broughtForward(in: browser), now = overRow(of: browser)
        guard was !== now else { return }
        let before = contexts.mapValues { activeAdapter(of: browser, for: $0) }
        let places = contexts.mapValues { context in was.map { visibleIndex(of: $0, in: browser, for: context) } ?? NSNotFound }
        let leaving = was.flatMap { adapters[$0.id] }
        // Put away for good, rather than hidden: gone from the window it is
        // in, not taken out of it first.
        let closed = was.map { !aside.contains($0.id) } ?? false
        if closed {
            leaving?.closing = true
            for context in contexts.values {
                if let leaving, context.openTabs.contains(leaving) { context.didCloseTab(leaving, windowIsClosing: false) }
            }
        }
        forward[key] = now.map { Forward(tab: $0, browser: browser) }
        if let now { adapter(for: now).hadWindow = true }
        var told: Set<String> = []
        for (id, context) in contexts {
            if !closed, let leaving, let place = places[id], place != NSNotFound {
                context.didMoveTab(leaving, from: place, in: window(of: browser))
            }
            if let now, seen(now, for: context) {
                let adapter = adapter(for: now)
                if context.openTabs.contains(adapter) {
                    context.didMoveTab(adapter, from: NSNotFound, in: nil)
                } else {
                    context.didOpenTab(adapter)
                }
            }
            let last = before[id] ?? nil
            if let front = activeAdapter(of: browser, for: context), front !== last {
                context.didActivateTab(front, previousActiveTab: closed ? nil : last)
                told.insert(id)
            }
        }
        // Your own tab told of here: not told of again as it is picked.
        settledOn[key] = now == nil ? browser.activeID.map { ($0, told) } : nil
        actionsChanged += 1
    }

    /// The page over this window's row, in place of its tab in front.
    func broughtForward(in browser: Browser) -> Tab? {
        guard let held = forward[ObjectIdentifier(browser)], held.browser === browser else { return nil }
        return held.tab
    }

    /// The window `tab` is over the row of; nil for any other page.
    func windowInFront(of tab: Tab?) -> Browser? {
        guard let tab else { return nil }
        return forward.values.first { $0.tab === tab }?.browser
    }

    /// Kept, in this window's row: the tab an extension already knows, moved
    /// into its place. False for one no window ever had: to an extension
    /// that is a new tab, as any link opened into the row.
    private func tookIn(_ tab: Tab, in browser: Browser, after count: [String: Int]) -> Bool {
        guard let adapter = adapters[tab.id], adapter.hadWindow else { return false }
        let little = littles[tab.id], over = windowInFront(of: tab)
        if let over { forward[ObjectIdentifier(over)] = nil }
        adapter.aside = false
        for (id, context) in contexts where seen(tab, for: context) {
            guard context.openTabs.contains(adapter) else {
                context.didOpenTab(adapter)
                continue
            }
            if let little {
                context.didMoveTab(adapter, from: 0, in: little)
            } else if let over {
                let last = count[id] ?? 0
                if over !== browser || adapter.indexInWindow(for: context) != last {
                    context.didMoveTab(adapter, from: last, in: window(of: over))
                }
            } else {
                context.didMoveTab(adapter, from: NSNotFound, in: nil)
            }
        }
        if let little { closedWindow(little, of: tab) }
        guard let over else { return true }
        // Already the one in front; kept beside your tab, that one is again.
        if over === browser, browser.activeID == tab.id {
            settledOn[ObjectIdentifier(browser)] = (tab.id, Set(contexts.filter { seen(tab, for: $0.value) }.keys))
        } else {
            for context in contexts.values {
                if let front = activeAdapter(of: over, for: context) { context.didActivateTab(front, previousActiveTab: adapter) }
            }
        }
        return true
    }

    // MARK: - small windows

    /// A small window (Little.swift) is a window of its own to extensions, a
    /// popup with its page in front, as Chrome has one a link opened in: a
    /// tab in no window is never found as the one you are on, so a password
    /// manager stayed locked there (#1733). `moved`: a tab lifted out of a
    /// row, from its place there in each extension's count.
    func openedInSmallWindow(_ little: LittleWindow, moved: (browser: Browser, places: [String: Int])? = nil) {
        let tab = little.tab
        guard seen(tab), aside.insert(tab.id).inserted else { return }
        let window = ExtensionWindow(owner: self, little: little)
        littles[tab.id] = window
        let adapter = adapter(for: tab)
        adapter.aside = true
        adapter.hadWindow = true
        for (id, context) in contexts where seen(tab, for: context) {
            context.didOpenWindow(window)
            if context.openTabs.contains(adapter) {
                if let moved, let place = moved.places[id] {
                    context.didMoveTab(adapter, from: place, in: self.window(of: moved.browser))
                }
            } else {
                context.didOpenTab(adapter)
            }
            context.didActivateTab(adapter, previousActiveTab: nil)
        }
        if moved == nil { watch(tab) }
    }

    /// Its page gone from it, the small window goes too.
    private func closedWindow(_ window: ExtensionWindow, of tab: Tab) {
        littles[tab.id] = nil
        for context in contexts.values where seen(tab, for: context) { context.didCloseWindow(window) }
    }

    func littleWindow(of tab: Tab?) -> ExtensionWindow? { tab.flatMap { littles[$0.id] } }

    /// The small windows this extension sees, oldest first.
    private func littleWindows(for context: WKWebExtensionContext) -> [ExtensionWindow] {
        LittleWindow.all.filter { seen($0.tab, for: context) }.compactMap { littles[$0.tab.id] }
    }

    /// A small window came to the front (windows.onFocusChanged).
    func focused(_ little: LittleWindow) {
        guard let window = littles[little.tab.id] else { return }
        for context in contexts.values where seen(little.tab, for: context) { context.didFocusWindow(window) }
    }

    /// tabs.remove on a page outside the row: its panel or window closes, as
    /// its own button closes it. An agent's page is the agent's.
    func closeAside(_ tab: Tab) {
        if let little = LittleWindow.holding(tab.id) { return little.close() }
        for browser in browsers {
            if browser.peekTab === tab { return browser.closePeek() }
            if browser.closeParkedPeek(tab) { return }
        }
    }

    /// Whether an extension sees any private tab, in a row or out of one.
    func seesPrivate(_ context: WKWebExtensionContext) -> Bool {
        browsers.contains { visibleTabs(of: $0, for: context).contains(where: \.shy) }
            || littleWindows(for: context).contains { $0.little?.tab.shy == true }
    }

    /// An extension loaded while a peek was open learns of it as it does of
    /// the row, which WebKit reads from the windows.
    private func openAside(in context: WKWebExtensionContext) {
        for id in aside {
            guard let adapter = adapters[id], let tab = adapter.tab, seen(tab, for: context),
                  !context.openTabs.contains(adapter) else { continue }
            context.didOpenTab(adapter)
        }
    }

    private func watch(_ tab: Tab) {
        let id = tab.id
        func changed(_ properties: WKWebExtension.TabChangedProperties) {
            guard let adapter = adapters[id] else { return }
            for context in contexts.values where seen(tab, for: context) {
                context.didChangeTabProperties(properties, for: adapter)
            }
        }
        watching[id] = [
            tab.$title.dropFirst().removeDuplicates().sink { _ in changed(.title) },
            tab.$address.dropFirst().removeDuplicates().sink { [weak self] url in
                changed(.URL)
                self?.leftSite(id, to: url)
            },
            tab.nav.$loading.dropFirst().removeDuplicates().sink { _ in changed(.loading) },
            tab.$pin.dropFirst().map { $0 != nil }.removeDuplicates().sink { _ in changed(.pinned) },
            // Into a group or out of one: a group shows to an extension
            // only while it has a tab.
            tab.$groupID.dropFirst().removeDuplicates().sink { [weak self] _ in self?.groupWatch.changed() },
        ]
    }

    private func activated(from old: Tab.ID?, to new: Tab.ID?, in browser: Browser) {
        let told = settledOn.removeValue(forKey: ObjectIdentifier(browser))
        guard let new, let tab = browser.tabs.first(where: { $0.id == new }), seen(tab) else { return }
        // Behind a peek or a page you took over: told of when that one goes,
        // to the extensions that see it.
        let over = broughtForward(in: browser)
        // WebKit asks every open tab whether it is the one in front now.
        let outer = batch == nil
        if outer { batch = Batch() }
        defer { if outer { batch = nil } }
        let previous = old.flatMap { id in browser.tabs.first(where: { $0.id == id }) }
        for (id, context) in contexts where seen(tab, for: context) {
            if let over, seen(over, for: context) { continue }
            if let told, told.tab == new, told.extensions.contains(id) { continue }
            let visiblePrevious = previous.flatMap { seen($0, for: context) ? adapter(for: $0) : nil }
            context.didActivateTab(adapter(for: tab), previousActiveTab: visiblePrevious)
        }
        actionsChanged += 1
    }

    // MARK: - loading

    @discardableResult
    private func load(_ item: Installed) async -> Bool {
        // Its pages and worker load into the websites' store (Store.network).
        Store.network()
        let ticket = loadTickets[item.id, default: 0] + 1
        loadTickets[item.id] = ticket
        // Loaded by someone (launch, switched on, Reload): its fresh starts
        // are counted from nothing again.
        restarts[item.id] = nil
        costs.loaded(item.id)
        if let forgetting = forgetting[item.id] { await forgetting.value }
        // The shim this build of Search carries, in place of whatever the
        // build that installed it carried — away from the main thread: the
        // first launch after an update reads and rewrites every script and
        // page each extension ships (Grammarly: 450 ms).
        let folder = package(item.id)
        // One installed from a folder before links were looked at.
        if item.source != nil {
            do { try await Task.detached(priority: .userInitiated) { try Extensions.unlinkOutside(folder) }.value }
            catch {
                failed(item.id, ticket: ticket, because: error)
                return false
            }
        }
        let generation = recovery.generation(for: item.id)
        try? await Task.detached(priority: .userInitiated) { try ExtensionShims.prepare(folder, workerGeneration: generation) }.value
        do {
            let found = try await WKWebExtension.read(package(item.id))
            // Switched off, removed, or loaded again while this one waited
            // (or before its task began): unload had nothing to take away
            // yet, so this one stands down.
            guard !retired, loadTickets[item.id] == ticket,
                  installed.contains(where: { $0.id == item.id && $0.enabled }) else { return false }
            let context = WKWebExtensionContext(for: found)
            context.uniqueIdentifier = item.id
            // The same origin every launch. WebKit picks a fresh one
            // otherwise, and everything an extension keeps in its own pages
            // — localStorage, IndexedDB — is filed under its origin.
            if let stable = URL(string: "\(Extensions.scheme)://\(item.id)/") { context.baseURL = stable }
            context.isInspectable = true
            // Installing was the consent: everything it asked for then is
            // granted each time it loads. Optional ones are asked for when
            // the extension asks.
            for permission in found.requestedPermissions {
                context.setPermissionStatus(.grantedExplicitly, for: permission)
            }
            context.setPermissionStatus(.grantedExplicitly, for: .nativeMessaging)
            // Chrome lets "declarativeNetRequest" redirect or change headers
            // on the sites the extension has access to. WebKit does that only
            // with "declarativeNetRequestWithHostAccess", and otherwise drops
            // those rules without a word: Norma's redirect of a blocked site
            // to its own page never happened, and the site loaded (or failed)
            // instead. WebKit still holds the rules to the sites granted.
            if found.requestedPermissions.contains(.declarativeNetRequest) {
                context.setPermissionStatus(.grantedExplicitly, for: .declarativeNetRequestWithHostAccess)
            }
            // Every site it asked for, unless "Runs on" says fewer, and what
            // you gave it since, as Chrome keeps it.
            ExtensionOptionalGrants.restore(context, access: siteAccess(item.id), in: defaults)
            clickGrants[item.id] = nil
            // Its own sign-in address, https://<id>.chromiumapp.org, which
            // is never loaded (see ExtensionAuth.handOver). WebKit shows an
            // extension a tab's address only where it has access, where
            // Chrome's "tabs" is enough, and one watching its sign-in tab
            // for that address has to be able to see it.
            if ExtensionShims.allowed(item.id, context: context).contains("identity"),
               let own = try? WKWebExtension.MatchPattern(string: "https://\(item.id).chromiumapp.org/*") {
                context.setPermissionStatus(.grantedExplicitly, for: own)
            }
            Extensions.fence(context)
            Extensions.watchTouches()
            context.hasAccessToPrivateData = mayGoPrivate(context)
            let undoRecovery = recovery.register(context)
            // A page already up that it lists gets its chrome.runtime now,
            // ahead of the scripts WebKit runs there as it loads (#288).
            ExtensionExternal.arriving(item.id, manifest: found.manifest, owner: self)
            do { try controller.take(context) }
            catch { undoRecovery(); throw error }
            watch(context)
            if contexts[item.id] == nil, loadsThisRun.contains(item.id) { loadedBefore.insert(item.id); installing.remove(item.id) }
            loadsThisRun.insert(item.id)
            notStarted[item.id] = nil
            sessionRulesGiven.remove(item.id)
            sessionRulesSpilled.remove(item.id)
            loadedAt[item.id] = Date()
            sweepKeptSessionRules(item.id)
            contexts[item.id] = context
            openAside(in: context)
            // Keys you gave its commands in Settings › Shortcuts (#189).
            ShortcutStore.shared.adopt(context, id: item.id)
            actionsChanged += 1
            return true
        } catch {
            NSLog("Extensions: couldn't load %@: %@", item.id, Extensions.text(of: error))
            failed(item.id, ticket: ticket, because: error)
            return false
        }
    }

    /// Kept for Settings, unless another load or a switch-off came since.
    private func failed(_ id: String, ticket: Int, because error: Error) {
        guard loadTickets[id] == ticket, installed.contains(where: { $0.id == id && $0.enabled }) else { return }
        notStarted[id] = Extensions.reason(error)
    }

    /// What an extension that runs can't do here, though it asked to: an
    /// extension that blocks requests with "webRequestBlocking" (uBlock
    /// Origin's Manifest V2 build) starts, and its filters inside pages
    /// work, but WebKit gives extensions no way to stop or change a request
    /// that way, so not one request is blocked (#1208). Said in Settings and
    /// at install rather than leaving a row that looked like any other.
    ///
    /// And on macOS 15, WebAssembly in a Manifest V3 extension's own pages:
    /// WebKit there refuses to make a WebAssembly instance in them whatever
    /// their policy says, 'wasm-unsafe-eval' included (a module compiles,
    /// an instance is refused), where a page with the same policy, or a
    /// Manifest V2 extension, runs it. Bitwarden's popup then says
    /// WebAssembly isn't supported (#1383, #716). On macOS 26 it runs. It is
    /// WebKit's to allow; said here so the extension isn't taken for broken.
    static func cantDo(_ manifest: [String: Any],
                       macOS: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) -> String? {
        let limits = [blocking(manifest), wasm(manifest, macOS: macOS)].compactMap { $0 }
        return limits.isEmpty ? nil : limits.joined(separator: " ")
    }

    private static func blocking(_ manifest: [String: Any]) -> String? {
        let asked = (manifest["permissions"] as? [Any] ?? []).compactMap { $0 as? String }
        // One that also has request rules blocks with those.
        guard asked.contains("webRequestBlocking"), !asked.contains(where: { $0.hasPrefix("declarativeNetRequest") }) else { return nil }
        let lite = (manifest["name"] as? String)?.hasPrefix("uBlock Origin") == true
            ? " uBlock Origin Lite, from the Chrome Web Store, blocks them here." : ""
        return "Can’t block requests: Safari’s engine doesn’t let extensions block them with webRequestBlocking. What it does inside pages still works." + lite
    }

    /// See cantDo: an MV3 extension whose pages' policy asks for WebAssembly.
    private static func wasm(_ manifest: [String: Any], macOS: Int) -> String? {
        guard macOS < 26, (manifest["manifest_version"] as? Int) == 3 else { return nil }
        let policy = manifest["content_security_policy"]
        let pages = (policy as? [String: Any])?["extension_pages"] as? String ?? policy as? String ?? ""
        guard pages.contains("wasm-unsafe-eval") else { return nil }
        return "WebAssembly doesn’t run in its own pages on macOS 15: Safari’s engine there refuses it to these extensions whatever they ask, so parts that need it, like Bitwarden’s popup, won’t open. On macOS 26 they do."
    }

    /// WebKit's error in a line: the manifest problem it names, where it
    /// names one, rather than its general "couldn't be loaded".
    nonisolated static func reason(_ error: Error) -> String {
        let said = [text(of: error), underlying(error)].compactMap { $0 }.filter { !$0.isEmpty }
        return said.isEmpty ? "unknown error" : said.joined(separator: " ")
    }

    @discardableResult
    private func unload(_ id: String, replacingContext: Bool = true) -> Bool {
        loadTickets[id, default: 0] += 1
        notStarted[id] = nil
        stoodDown[id] = nil
        guard let context = contexts[id] else { return false }
        let unloaded = controller.letGo(context)
        // All paths retire the same endpoint: recovery, reload, disable and
        // remove. Complete observers before their views are closed, too.
        if unloaded { recovery.restarted(id, replacingContext: replacingContext) }
        if replacingContext || !unloaded { recovery.unregister(id) }
        // A reused context keeps native ports' weak context reference alive.
        // Retire only this extension's host/socket resources explicitly, rather
        // than waiting for isDisconnected to notice a deallocated context.
        for port in nativePorts.removeValue(forKey: id)?.allObjects ?? [] {
            let cleanup = port.disconnectHandler
            port.disconnectHandler = nil
            cleanup?(nil)
            if !port.isDisconnected { port.disconnect() }
        }
        Browsers.closePopups(of: id, in: browsers)
        // What it kept going outside WebKit goes with it: its offscreen
        // page, and a Mac kept awake on its behalf.
        ExtensionOffscreen.close(for: scoped(id))
        ExtensionCapture.shared.purge(scoped(id))
        // Its side panel, and what it said about it.
        SidePanelPages.shared.forget(id, in: browsers)
        let scope = scoped(id)
        if ExtensionPopup.shared.owner === self, ExtensionPopup.shared.extensionID == id { ExtensionPopup.shared.close() }
        ownDownloads[id] = nil
        askedDownloads = askedDownloads.filter { $0.value != id }
        ExtensionShims.panelPath[scope] = nil
        ExtensionShims.panelOnClick.remove(scope)
        ExtensionShims.popups[scope] = nil
        ExtensionShims.panelTabs[scope] = nil
        ExtensionShims.panelTabIDs[scope] = nil
        ExtensionShims.panelOff.remove(scope)
        if let held = ExtensionShims.awake.removeValue(forKey: scope) { IOPMAssertionRelease(held) }
        sessionRulesGiven.remove(id)
        sessionRulesSpilled.remove(id)
        loadedAt[id] = nil
        // Its ports read as gone only once WebKit has had a turn.
        DispatchQueue.main.async { ExtensionNative.stopOrphans() }
        contexts[id] = nil
        actionsChanged += 1
        // Disable/remove must release resources even when WebKit refuses the
        // unload. Only revive uses this result to decide whether to reload.
        return unloaded
    }

    private func save() {
        guard !retired else { return }
        InstalledList.write(installed, to: list)
    }

    // MARK: - installing

    /// A store link or an id, from the field in Settings or the bar that
    /// shows on a store page.
    /// `confirm: false` is for the bench in a test run only — there is no
    /// way to reach it from the real browser.
    func install(from text: String, confirm: Bool = true) {
        guard let id = Crx.id(in: text) else {
            browser?.announce(Crx.Refused.notAnID.localizedDescription)
            return
        }
        if installed.contains(where: { $0.id == id }) {
            browser?.announce("Already installed")
            return
        }
        Task { await install(id: id, confirm: confirm) }
    }

    /// Test runs only: a store package already on disk (Tests/panel_lax.py),
    /// checked against its id exactly as one fetched from the store is.
    func installForTests(crx: Data, id: String) async {
        guard Store.testing, id.count == 32, id.allSatisfy({ ("a"..."p").contains($0) }),
              !installed.contains(where: { $0.id == id }) else { return }
        let staged = stagingFolder(for: id)
        defer { try? FileManager.default.removeItem(at: staged) }
        do {
            let zip = try Crx.verifiedZip(crx, id: id)
            try Crx.unpack(zip, into: staged)
            try ExtensionShims.prepare(staged, fresh: true)
            try await admit(staged, as: id, fromStore: true, finalFolder: package(id), confirm: false)
        } catch {
            browser?.announce(Extensions.text(of: error))
        }
    }

    /// One from the store by its id, done — asked about, and installed or
    /// not — before it returns, so several brought over from another
    /// browser go one after another.
    func install(id: String, confirm: Bool = true) async {
        // A store id, and nothing else, goes into the request and the folder
        // names below, whoever called.
        guard id.count == 32, id.allSatisfy({ ("a"..."p").contains($0) }) else { return }
        guard !retired, busy.insert(id).inserted else { return }
        defer { busy.remove(id) }
        guard !installed.contains(where: { $0.id == id }) else { return }
        let staged = stagingFolder(for: id)
        defer { try? FileManager.default.removeItem(at: staged) }
        do {
            let crx = try await Crx.fetch(id)
            let zip = try Crx.verifiedZip(crx, id: id)
            let target = package(id)
            try Crx.unpack(zip, into: staged)
            try ExtensionShims.prepare(staged, fresh: true)
            try await admit(staged, as: id, fromStore: true, finalFolder: target, confirm: confirm || !Store.testing)
        } catch {
            browser?.announce(Extensions.text(of: error))
        }
    }

    /// An unpacked extension from disk — a developer's own, or one exported
    /// from another browser. Copied in, so moving the original breaks nothing.
    func installFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Load Extension"
        panel.message = "Choose the folder that holds the extension's manifest.json."
        guard panel.runModal() == .OK, let source = panel.url else { return }
        installFolder(at: source)
    }

    func installFolder(at source: URL, confirm: Bool = true, fromApp: String? = nil) {
        guard !retired else { return }
        guard FileManager.default.fileExists(atPath: source.appendingPathComponent("manifest.json").path) else {
            browser?.announce("That folder has no manifest.json")
            return
        }
        let source = URL(fileURLWithPath: Crx.realPath(of: source), isDirectory: true)
        let id = Crx.unpackedID(for: source)
        if installed.contains(where: { $0.id == id }) {
            browser?.announce("Already installed. Press Reload to take its changes")
            return
        }
        let staged = stagingFolder(for: id)
        Task {
            defer { try? FileManager.default.removeItem(at: staged) }
            do {
                try FileManager.default.createDirectory(at: Self.root(profile), withIntermediateDirectories: true)
                // The folder itself, wherever a link to it leads.
                try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: staged)
                try Extensions.unlinkOutside(staged)
                try ExtensionShims.prepare(staged, fresh: true)
                try await admit(staged, as: id, fromStore: false, finalFolder: package(id), confirm: confirm || !Store.testing, source: source, fromApp: fromApp)
            } catch {
                browser?.announce("Couldn't install the extension: \(Extensions.text(of: error))")
            }
        }
    }

    /// Takes the extension up again — the way Chrome's reload button does
    /// in developer mode. One loaded from a folder is copied in afresh from
    /// that folder first, so what its author just saved is what runs.
    func reload(_ id: String) {
        guard let index = installed.firstIndex(where: { $0.id == id }), reloading.insert(id).inserted else { return }
        let original = installed[index]
        let target = package(id)
        let staged = original.source.map { _ in stagingFolder(for: id) }
        Task {
            defer {
                if let staged { try? FileManager.default.removeItem(at: staged) }
                reloading.remove(id)
            }
            guard installed.contains(where: { $0.id == id }) else { return }
            if let path = original.source, let staged {
                let source = URL(fileURLWithPath: path, isDirectory: true)
                guard FileManager.default.fileExists(atPath: source.appendingPathComponent("manifest.json").path) else {
                    browser?.announce("The folder \(original.name) was loaded from is gone")
                    return
                }
                guard original.sourceKeepsID else {
                    browser?.announce("\(original.name) wasn't reloaded — its folder now leads somewhere else")
                    return
                }
                if original.fromApp != nil {
                    guard await Task.detached(priority: .userInitiated, operation: { SafariApps.still(source) }).value else {
                        browser?.announce("\(original.name) wasn't reloaded — its app's signature doesn't check out")
                        return
                    }
                }
                do {
                    try FileManager.default.copyItem(at: source.resolvingSymlinksInPath(), to: staged)
                    try Extensions.unlinkOutside(staged)
                    try ExtensionShims.prepare(staged, fresh: true)
                } catch {
                    browser?.announce("Couldn't copy \(original.name) again: \(error.localizedDescription)")
                    return
                }
            }
            let resource = staged ?? target
            let found = try? await WKWebExtension.read(resource)
            if found == nil, staged != nil {
                browser?.announce("\(original.name) wasn't reloaded — its manifest couldn't be read")
                return
            }
            var wants: [String]?
            if let found {
                let permissions = Extensions.grants(found, in: resource)
                wants = permissions
                if !Set(permissions).isSubset(of: Set(original.permissions)) {
                    let name = [found.displayName ?? original.name, found.version].compactMap { $0 }.joined(separator: " ")
                    guard await ask(install: name, wants: Extensions.describe(found, in: resource), icon: found.icon(for: CGSize(width: 64, height: 64))) else {
                        browser?.announce("\(original.name) wasn't reloaded — it asks for more than before")
                        return
                    }
                }
            }
            // Loading and asking can both suspend. A removed extension must
            // not be put back by the work that was already in flight.
            guard installed.contains(where: { $0.id == id }) else { return }
            if let staged {
                do {
                    try ExtensionFiles.replace(staged, at: target)
                } catch {
                    browser?.announce("Couldn't replace \(original.name): \(error.localizedDescription)")
                    return
                }
                forgetInstall(id)
            }
            unload(id)
            errors[id] = nil
            workersChanged()
            if let found, let index = installed.firstIndex(where: { $0.id == id }), let wants {
                installed[index].name = found.displayName ?? installed[index].name
                installed[index].version = found.version ?? installed[index].version
                installed[index].permissions = wants
                save()
            }
            guard let item = installed.first(where: { $0.id == id }), item.enabled else { return }
            browser?.announce(await load(item) ? "\(item.name) reloaded" : "\(item.name) couldn't start" + (notStarted[id].map { ": \($0)" } ?? " — see Settings › Extensions"))
        }
    }

    /// An extension whose worker won't start again: unloaded and loaded,
    /// as a relaunch would — never twice within a minute, later turns
    /// further apart, and only so many in a row, so one that can never
    /// start doesn't go round in circles (see ExtensionWorkerRestarts).
    private var restarts: [String: ExtensionWorkerRestarts] = [:]
    /// Extensions whose worker Lun is asking WebKit to start right now,
    /// when it last did so because WebKit said a start failed, and the ones
    /// that came up when asked.
    private var checking: Set<String> = []
    private var checkedAt: [String: Date] = [:]
    private var cameUp: Set<String> = []
    private var reloading: Set<String> = []
    /// Recent failed native messages, per extension and host.
    private var failures: [String: [Date]] = [:]
    private var nativePorts: [String: NSHashTable<WKWebExtension.MessagePort>] = [:]

    /// Loaded at least once since the browser started, and loaded again.
    private var loadsThisRun: Set<String> = []
    /// Bumped by every load and unload of an id: a load lands only if its
    /// ticket is still the latest once it is done waiting.
    private var loadTickets: [String: Int] = [:]
    private(set) var loadedBefore: Set<String> = []
    /// Installed in this run, its worker not yet told so.
    private var installing: Set<String> = []

    /// What runtime.onInstalled says, for an "install" WebKit reports. WebKit
    /// doesn't go by whether it has seen the extension before: a load in the
    /// controller's first five seconds is the browser starting (onStartup,
    /// nothing installed), and any later load of the same version is an
    /// "install". An extension that loaded later than that at launch — many
    /// installed, a slow Mac, one switched on in Settings — was told it had
    /// just been installed on every launch, and opened its welcome or setup
    /// tab again (Raindrop, Dark Reader, Grammarly). Search knows which it is:
    /// "install" once, for one it just installed; "update" for one taken up
    /// again in this run (a Reload, a worker brought back), as Chrome says on
    /// a Reload; nothing at all otherwise — Chrome fires no onInstalled when
    /// the browser starts. A new version WebKit reports as "update" itself.
    func installReason(_ id: String) -> String? {
        if installing.remove(id) != nil { return "install" }
        return loadedBefore.contains(id) ? "update" : nil
    }

    /// The version whose worker has been through the service worker's own
    /// `install`, kept across launches: WebKit says it at every start, and
    /// the shim lets it by once for each version, as in Chrome. An unpacked
    /// one hears it again after a Reload, as there.
    func wentThroughInstall(_ id: String, version: String) -> Bool {
        defaults.string(forKey: "extensions.workerInstalled.\(id)") == version
    }

    func noteInstall(_ id: String, version: String) {
        defaults.set(version, forKey: "extensions.workerInstalled.\(id)")
    }

    private func forgetInstall(_ id: String) {
        defaults.removeObject(forKey: "extensions.workerInstalled.\(id)")
    }

    /// Session rules the shim keeps as dynamic ones (see "Session rules,
    /// kept" in the shim): the extensions that have given this load's set,
    /// those whose kept rules went back to being session rules to make room
    /// for dynamic ones, and when each loaded. None outlives the load, as
    /// session rules don't.
    var sessionRulesGiven: Set<String> = []
    var sessionRulesSpilled: Set<String> = []
    private(set) var loadedAt: [String: Date] = [:]

    /// Whether any of its session rules are kept, from one launch to the next.
    func keepsSessionRules(_ id: String, _ any: Bool) {
        if any { defaults.set(true, forKey: "extensions.kept.\(id)") }
        else { defaults.removeObject(forKey: "extensions.kept.\(id)") }
    }

    /// The shim's background takes away kept session rules not given again
    /// 30 s after loading, on a timer that never runs if the background
    /// isn't running then: WebKit hadn't started it, or put it to sleep
    /// first. A few seconds after that, it is started, and takes them away
    /// as it starts. Without this, rules from the last launch could hold
    /// until the extension next sets any.
    private func sweepKeptSessionRules(_ id: String) {
        guard defaults.bool(forKey: "extensions.kept.\(id)") else { return }
        let loaded = loadedAt[id]
        DispatchQueue.main.asyncAfter(deadline: .now() + 35) { [weak self] in
            guard let self, self.loadedAt[id] == loaded, !self.sessionRulesGiven.contains(id),
                  defaults.bool(forKey: "extensions.kept.\(id)"),
                  let context = self.contexts[id], context.webExtension.hasBackgroundContent else { return }
            context.loadBackgroundContent { _ in }
        }
    }

    /// Takes the extension up afresh now if its turn has come; otherwise
    /// its turn is kept and taken up then (see ExtensionWorkerRestarts) —
    /// a request inside the minute used to be dropped, and nothing asked
    /// again. `checkFirst`: when the turn comes, ask WebKit to start the
    /// worker first and restart only if that fails, as it may have come
    /// back on its own meanwhile. Not for a worker that stopped answering
    /// though WebKit believes it runs: WebKit says it started at once.
    /// Answers whether it is restarted now.
    @discardableResult
    func revive(_ id: String, because reason: String, checkFirst: Bool = true) -> Bool {
        guard let item = installed.first(where: { $0.id == id }), item.enabled,
              let context = contexts[id] else { return false }
        var state = restarts[id] ?? ExtensionWorkerRestarts()
        let decision = state.ask(at: Date())
        restarts[id] = state
        switch decision {
        case .now:
            break
        case .later(let turn):
            later(id, context, at: turn, because: reason, checkFirst: checkFirst)
            return false
        case .giveUp:
            noteError("stopped restarting the extension after \(ExtensionWorkerRestarts.limit) tries in a row (\(reason)): switch it off and on, or quit and reopen Lun", for: id)
            standsDown(id, "It keeps stopping. Lun restarted it \(ExtensionWorkerRestarts.limit) times, and it didn’t stay running. Switch it off and on to try again.")
            return false
        case .waiting, .stopped:
            return false
        }
        let popup = ExtensionPopup.shared.owner === self && ExtensionPopup.shared.extensionID == id ? ExtensionPopup.shared.view?.url : nil
        // chrome.storage.session lives for the browser's session, and Chrome
        // never empties it when it restarts a worker. WebKit empties it with
        // the unload below, so a restart Lun made itself signed Dashlane
        // out (its unlocked session is kept there) in the middle of a day
        // (idea 1322). What it held is read first, kept in memory only, and
        // given back as the extension loads again.
        Task { [weak self] in
            let kept = await Extensions.sessionStorage(of: context)
            guard let self, self.contexts[id] === context else { return }
            self.reload(id, context, popup: popup, because: reason, keeping: kept)
        }
        return true
    }

    private func reload(_ id: String, _ context: WKWebExtensionContext, popup: URL?, because reason: String,
                        keeping kept: [String: Any]?) {
        guard unload(id, replacingContext: false) else { return }
        workersChanged()
        noteError("restarted the extension: \(reason)", for: id)
        // WebKit API objects held by existing pages address this context's
        // internal identifier. A different context with the same extension id
        // strands fresh connects in those pages. Match WebKit's own reload:
        // unload and load the same instance, keeping its prepared resources.
        do {
            loadedBefore.insert(id)
            installing.remove(id)
            try controller.take(context)
            contexts[id] = context
            if let kept, !kept.isEmpty {
                Task { await Extensions.restoreSessionStorage(kept, in: context) }
            }
            openAside(in: context)
            watch(context)
            ShortcutStore.shared.adopt(context, id: id)
            actionsChanged += 1
            // Whether the fresh start took: a worker that still won't start
            // asks for the next turn. Asked again once it has had time to
            // prove itself: running then begins the count of fresh starts
            // again (ExtensionWorkerRestarts.healthy).
            // Weak: a removed or switched-off extension's context isn't
            // kept alive ten minutes by its follow-up.
            for delay in [15, ExtensionWorkerRestarts.healthy + 5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak context] in
                    guard let self, let context, self.contexts[id] === context, context.isLoaded else { return }
                    self.check(id, context, because: "its worker didn't start after a restart")
                }
            }
            if let popup {
                Task { [weak self] in
                    guard let self, self.contexts[id] === context, context.isLoaded else { return }
                    ExtensionPopup.shared.show(popup, for: context, from: self.anchor(for: id))
                }
            }
        } catch {
            if contexts[id] == nil, !context.isLoaded {
                recovery.unregister(id)
            }
            noteError("couldn't reload the extension: \(Extensions.text(of: error))", for: id)
        }
    }

    /// A turn handed out by ExtensionWorkerRestarts, taken up when it comes
    /// (a second late, so it is never early by the clock that set it). The
    /// timer's clock stands still while the Mac sleeps, so it can only come
    /// late; should the wall clock have been set back meanwhile, it waits
    /// again rather than ask early and find its turn still "waiting".
    private func later(_ id: String, _ context: WKWebExtensionContext, at turn: Date, because reason: String, checkFirst: Bool) {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, turn.timeIntervalSinceNow) + 1) { [weak self, weak context] in
            guard let self, let context, self.contexts[id] === context, context.isLoaded,
                  self.restarts[id]?.isPending(turn) == true else { return }
            if turn.timeIntervalSinceNow > 0 {
                self.later(id, context, at: turn, because: reason, checkFirst: checkFirst)
                return
            }
            if checkFirst { self.check(id, context, because: reason) }
            else { self.revive(id, because: reason, checkFirst: false) }
        }
    }

    /// Asks WebKit to start the extension's worker: one that starts is
    /// noted as running, one that doesn't is taken up afresh (or gets its
    /// turn). One question at a time per extension.
    private func check(_ id: String, _ context: WKWebExtensionContext, because reason: String) {
        guard context.webExtension.hasBackgroundContent, checking.insert(id).inserted else { return }
        Task { [weak self] in
            let error = await Extensions.startBackground(of: context)
            guard let self else { return }
            self.checking.remove(id)
            guard self.contexts[id] === context, context.isLoaded else { return }
            if error == nil {
                self.cameUp.insert(id)
                self.workerStarted(id)
            } else {
                self.cameUp.remove(id)
                self.revive(id, because: reason)
            }
        }
    }

    /// Its worker started when asked: a turn still waiting isn't needed.
    func workerStarted(_ id: String) {
        restarts[id]?.started(at: Date())
    }

    /// Lun has stopped helping an extension, and says so on its row in
    /// Settings › Extensions until it is loaded again, or taken away.
    func standsDown(_ id: String, _ line: String) {
        stoodDown[id] = line
    }

    /// Asks WebKit to start an extension's worker, and what it answered:
    /// nil once it runs. WebKit never calls back after some failed starts;
    /// eight seconds without an answer counts as a failure.
    static func startBackground(of context: WKWebExtensionContext, within limit: TimeInterval = 8) async -> Error? {
        await withCheckedContinuation { done in
            var finished = false
            let finish: (Error?) -> Void = { result in
                guard !finished else { return }
                finished = true
                done.resume(returning: result)
            }
            context.loadBackgroundContent { error in MainActor.assumeIsolated { finish(error) } }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { finish(ExtensionShims.Unsupported(what: "no answer from WebKit")) }
        }
    }

    /// What an extension holds in chrome.storage.session, read from a blank
    /// page of its own (its pages and worker share that area), or nil when
    /// it can't be read within a few seconds. Never written anywhere.
    static func sessionStorage(of context: WKWebExtensionContext) async -> [String: Any]? {
        guard context.isLoaded, let configuration = context.webViewConfiguration else { return nil }
        let page = HiddenPage(configuration)
        guard await page.loadBlank(at: context.baseURL, within: 3) else { return nil }
        let value = try? await page.web.callAsyncJavaScript(
            "return typeof chrome !== 'undefined' && chrome.storage && chrome.storage.session ? await chrome.storage.session.get(null) : null",
            contentWorld: .page)
        return value as? [String: Any]
    }

    /// Given back after a restart, before anything of the extension's could
    /// have been written there since: keys it has set again meanwhile win.
    static func restoreSessionStorage(_ kept: [String: Any], in context: WKWebExtensionContext) async {
        guard context.isLoaded, let configuration = context.webViewConfiguration else { return }
        let page = HiddenPage(configuration)
        guard await page.loadBlank(at: context.baseURL, within: 3) else { return }
        _ = try? await page.web.callAsyncJavaScript(
            """
            const now = await chrome.storage.session.get(null);
            const back = {};
            for (const key of Object.keys(kept)) if (!(key in now)) back[key] = kept[key];
            await chrome.storage.session.set(back);
            """,
            arguments: ["kept": kept], contentWorld: .page)
    }

    struct RecordedError {
        let domain: String
        let code: Int
        let text: String
        let userInfo: [String: Any]
    }

    /// A context's errors, read as plain Objective-C objects. WebKit hands
    /// them out as WKNSError, an NSProxy that forwards to an NSError it makes
    /// on demand, not an NSError subclass. Bridging one through Swift's
    /// `Error` (`context.errors`, then `as NSError`) went through
    /// `_convertErrorToNSError`, which on macOS 15 returned a bad pointer
    /// (0x8): 1.0.7 quit when 1Password's button recorded an error. Messages
    /// sent through the proxy reach the real error, so nothing here casts.
    nonisolated static func errors(of context: WKWebExtensionContext) -> [RecordedError] {
        errors(in: context.value(forKey: "errors"))
    }

    nonisolated static func errors(in value: Any?) -> [RecordedError] {
        guard let array = value as? NSArray else { return [] }
        return (0..<array.count).compactMap { index in
            let item = array.object(at: index) as AnyObject
            guard item.responds(to: NSSelectorFromString("domain")),
                  let domain = item.value(forKey: "domain") as? String else { return nil }
            return RecordedError(
                domain: domain,
                code: (item.value(forKey: "code") as? NSNumber)?.intValue ?? 0,
                text: (item.value(forKey: "localizedDescription") as? String) ?? "",
                userInfo: (item.value(forKey: "userInfo") as? [String: Any]) ?? [:]
            )
        }
    }

    /// What an error says. One WebKit gives for a manifest it can't read is
    /// a WKNSError as well, and is read as those are.
    nonisolated static func text(of error: Error) -> String {
        guard let own = webKits(error) else { return error.localizedDescription }
        return errors(in: [own] as NSArray).first?.text ?? ""
    }

    /// What the error under it says, where it names one.
    nonisolated private static func underlying(_ error: Error) -> String? {
        guard let own = webKits(error) else {
            return ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)?.localizedDescription
        }
        let info = own.value(forKey: "userInfo") as? NSDictionary
        return errors(in: [info?[NSUnderlyingErrorKey] as Any] as NSArray).first?.text
    }

    /// The object itself, for one of WebKit's. An `Error` that came from
    /// Objective-C is a pointer to it, so this reads it and converts nothing.
    nonisolated private static func webKits(_ error: Error) -> AnyObject? {
        let object = unsafeBitCast(error, to: AnyObject.self)
        guard let kind = object_getClass(object), NSStringFromClass(kind) == "WKNSError" else { return nil }
        return object
    }

    /// How many errors a context holds, without reading them.
    nonisolated static func errorCount(of context: WKWebExtensionContext) -> Int {
        (context.value(forKey: "errors") as? NSArray)?.count ?? 0
    }

    /// Whether a worker that failed to start is among the latest errors.
    /// WebKit keeps every error for as long as the extension is loaded, and
    /// one in a loop has it note thousands a second (#1785): the last ones
    /// are looked at, never the whole list, latest first.
    nonisolated static func startFailed(in value: Any?, last: Int = 2000) -> Bool {
        guard let array = value as? NSArray else { return false }
        for index in stride(from: array.count - 1, through: max(0, array.count - last), by: -1) {
            let item = array.object(at: index) as AnyObject
            guard item.responds(to: NSSelectorFromString("domain")),
                  (item.value(forKey: "code") as? NSNumber)?.intValue == WKWebExtensionContext.Error.backgroundContentFailedToLoad.rawValue,
                  item.value(forKey: "domain") as? String == WKWebExtensionContext.errorDomain else { continue }
            return true
        }
        return false
    }

    /// Extensions whose errors are about to be looked at: once a second at
    /// most, however many WebKit notes meanwhile. Read again at each one,
    /// a loop's hundreds of thousands took the main thread and gigabytes.
    private var lookingAtErrors: Set<String> = []

    /// WebKit records a worker that failed to start as an error on its
    /// context, and then doesn't try again: the extension would be dead
    /// until someone noticed. It is taken up afresh as soon as that shows.
    private var errorWatchers: [String: NSObjectProtocol] = [:]
    /// What it is given or gives back while it runs, written down.
    private var grantWatchers: [String: ExtensionOptionalGrants.Watch] = [:]
    private func watch(_ context: WKWebExtensionContext) {
        let id = context.uniqueIdentifier
        grantWatchers[id] = ExtensionOptionalGrants.Watch(context, owner: self)
        if let old = errorWatchers[id] { NotificationCenter.default.removeObserver(old) }
        errorWatchers[id] = NotificationCenter.default.addObserver(forName: WKWebExtensionContext.errorsDidUpdateNotification, object: context, queue: .main) { [weak self, weak context] _ in
            MainActor.assumeIsolated {
                guard let self, let context, self.contexts[id] === context,
                      self.lookingAtErrors.insert(id).inserted else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, weak context] in
                    guard let self else { return }
                    self.lookingAtErrors.remove(id)
                    guard let context, self.contexts[id] === context else { return }
                    self.lookAtErrors(id, context)
                }
            }
        }
    }

    private func lookAtErrors(_ id: String, _ context: WKWebExtensionContext) {
        guard Extensions.startFailed(in: context.value(forKey: "errors")) else { return }
        // WebKit's own start failed. Lun asks for one more start a
        // moment later; only if that fails too — two failed starts
        // in a row — is the extension taken up afresh. WebKit can
        // also succeed on a later try by itself, and every later
        // update of the list still holds the old error, so that is
        // asked at most every half minute. One that came up when it
        // was asked and fails again within that is asked about when
        // the half minute is over, once: dropped, nothing else might
        // ask again.
        let since = Date().timeIntervalSince(checkedAt[id] ?? .distantPast)
        var wait = 1.0
        if since < 30 {
            guard cameUp.remove(id) != nil else { return }
            wait = max(wait, 30 - since)
        }
        checkedAt[id] = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self, weak context] in
            guard let self, let context, self.contexts[id] === context else { return }
            self.check(id, context, because: "its worker failed to start")
        }
    }

    func setPinned(_ id: String, _ on: Bool) {
        guard let index = installed.firstIndex(where: { $0.id == id }), (installed[index].pinned ?? false) != on else { return }
        let order = Extensions.pinning(id, on, pinned: pinnedIDs)
        installed[index].pinned = on
        save()
        pinnedOrder = order
    }

    /// Apart from `installed`, whose order picks the new tab page and the launch order.
    private static let pinnedOrderKey = "extensions.pinnedOrder"

    private var pinnedOrder: [String] {
        get { defaults.stringArray(forKey: Extensions.pinnedOrderKey) ?? [] }
        set {
            defaults.set(newValue, forKey: Extensions.pinnedOrderKey)
            actionsChanged += 1
        }
    }

    private var pinnedIDs: [String] {
        Extensions.ordered(installed.filter { $0.pinned == true }.map(\.id), by: pinnedOrder)
    }

    /// Pinned buttons a test draws the column with, where no extension is
    /// running to give it any (its pictures).
    var drawnPins: [Button]?

    var pinnedButtons: [Button] {
        if let drawnPins { return drawnPins }
        let pressable = Dictionary(buttons.filter(\.pinned).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return pinnedIDs.compactMap { pressable[$0] }
    }

    func movePinned(_ id: String, to index: Int) {
        let order = Extensions.moving(id, to: index, shown: pinnedButtons.map(\.id), all: pinnedIDs)
        if order != pinnedOrder { pinnedOrder = order }
    }

    nonisolated static func ordered(_ ids: [String], by order: [String]) -> [String] {
        let pinned = Set(ids)
        var seen = Set<String>()
        let listed = order.filter { pinned.contains($0) && seen.insert($0).inserted }
        return listed + ids.filter { !seen.contains($0) }
    }

    nonisolated static func moving(_ id: String, to index: Int, shown: [String], all: [String]) -> [String] {
        guard let from = shown.firstIndex(of: id), shown.indices.contains(index), from != index else { return all }
        var now = shown
        now.remove(at: from)
        now.insert(id, at: index)
        let moved = Set(shown)
        var next = now.makeIterator()
        return all.map { moved.contains($0) ? next.next() ?? $0 : $0 }
    }

    nonisolated static func pinning(_ id: String, _ on: Bool, pinned: [String]) -> [String] {
        let others = pinned.filter { $0 != id }
        return on ? others + [id] : others
    }

    /// Reads what was unpacked, asks, and — on yes — moves it into place and
    /// loads it. On no, nothing is left behind.
    private func admit(_ staged: URL, as id: String, fromStore: Bool, finalFolder: URL, confirm: Bool = true, source: URL? = nil, fromApp: String? = nil) async throws {
        guard !Crx.isTheme(staged) else { throw Crx.Refused.theme }
        let found = try await WKWebExtension.read(staged)
        let name = found.displayName ?? id
        let wants = Extensions.describe(found, in: staged)
        guard !retired else { return }
        let accepted = confirm ? await ask(install: name, wants: wants, icon: found.icon(for: CGSize(width: 64, height: 64)), fromApp: fromApp) : true
        guard !retired, accepted, !installed.contains(where: { $0.id == id }) else { return }
        let permissions = Extensions.grants(found, in: staged)
        try ExtensionFiles.replace(staged, at: finalFolder)
        unload(id)
        errors[id] = nil
        workersChanged()
        let item = Installed(
            id: id, name: name, version: found.version ?? "?", enabled: true, fromStore: fromStore,
            permissions: permissions,
            // Its button is in the row from the start, as in Arc: behind the
            // puzzle, a new extension looked as if nothing had been installed.
            // One without a button has nothing to show, and the row's own
            // room decides how many fit.
            pinned: true,
            source: source?.path,
            fromApp: fromApp
        )
        installed.removeAll { $0.id == id }
        installed.append(item)
        save()
        // A destination picked in another profile need not have opened yet.
        // Its first window will load the saved copy, including its worker.
        // Personal's loads at once, as it always did: in Lun every profile
        // is separate, and Personal's extensions can be installed before
        // its first window starts them (a test run never starts them).
        if Self.separate && profile != Profile.personalID && !startingUp && !started {
            installing.insert(id)
            Browsers.front?.announce("\(name) was added to \(Profiles.shared.profile(profile).name)")
            return
        }
        // Loaded in WebKit's first five seconds, a new extension would be
        // told the browser started, and never that it was installed.
        let early = 5.5 - Date().timeIntervalSince(controllerMade)
        if early > 0 { try? await Task.sleep(for: .seconds(early)) }
        guard installed.contains(where: { $0.id == id }) else { return }
        installing.insert(id)
        if await load(item) {
            let limit = contexts[id].flatMap { Extensions.cantDo($0.webExtension.manifest) }
            browser?.announce("\(name) is installed" + (limit.map { ", but \($0.prefix(1).lowercased() + $0.dropFirst())" } ?? ""))
        } else {
            browser?.announce("\(name) is installed, but couldn't start" + (notStarted[id].map { ": \($0)" } ?? ""))
        }
    }

    func remove(_ id: String) {
        unload(id)
        ExtensionCapture.forget(id, in: self)
        errors[id] = nil
        setSettings([:], for: id)
        defaults.removeObject(forKey: "extensions.granted.\(id)")
        ExtensionOptionalGrants.forget(id, in: defaults)
        grantWatchers[id] = nil
        loadsThisRun.remove(id)
        loadedBefore.remove(id)
        installing.remove(id)
        defaults.removeObject(forKey: "extensions.newtab.\(id)")
        defaults.removeObject(forKey: "extensions.private.\(id)")
        SiteAccess.forget(id, in: defaults)
        clickGrants[id] = nil
        defaults.removeObject(forKey: "extensions.kept.\(id)")
        forgetInstall(id)
        ExtensionPopup.forget(id)
        if pinnedOrder.contains(id) { pinnedOrder.removeAll { $0 == id } }
        installed.removeAll { $0.id == id }
        save()
        BrowserProxy.shared.extensionsChanged(self)
        try? FileManager.default.removeItem(at: package(id))
        var left = defaults.stringArray(forKey: Extensions.forgettingKey) ?? []
        if !left.contains(id) { left.append(id) }
        defaults.set(left, forKey: Extensions.forgettingKey)
        // Removed again while the first is still clearing: loading waited for
        // it, so it covers this too, and WebKit takes one stand-in at a time.
        if forgetting[id] == nil {
            forgetting[id] = Task { if await forgetData(of: id) { forgotten(id) } }
        }
    }

    /// Ids whose data is still to clear, kept until it is: a quit or a crash
    /// in the middle of clearing would otherwise leave it for the next
    /// extension loaded at the same path, which gets the same id.
    private static let forgettingKey = "extensions.forgetting"

    private func forgotten(_ id: String) {
        let left = (defaults.stringArray(forKey: Extensions.forgettingKey) ?? []).filter { $0 != id }
        if left.isEmpty { defaults.removeObject(forKey: Extensions.forgettingKey) }
        else { defaults.set(left, forKey: Extensions.forgettingKey) }
    }

    /// At launch, before anything loads: what a removal didn't finish clearing.
    private func forgetLeftOver() async {
        for id in defaults.stringArray(forKey: Extensions.forgettingKey) ?? [] where forgetting[id] == nil {
            // Installed again since: its load waited for the clear to be
            // tried, so what is kept under the id now is the new one's.
            // Cleared here, it lost all its storage at the next launch, and
            // at every launch for as long as the clear kept failing (#1648).
            if installed.contains(where: { $0.id == id }) {
                forgotten(id)
                continue
            }
            if await forgetData(of: id) { forgotten(id) }
        }
    }

    /// What removed extensions kept, still being cleared. The same folder
    /// loaded again, or another put at its path, gets the same id, and
    /// starts with nothing of the one before, as in Chrome: loading waits.
    private var forgetting: [String: Task<Void, Never>] = [:]

    /// Its chrome.storage, which WebKit keeps by id, and what its pages
    /// kept at chrome-extension://<id>. WebKit lists no website records
    /// for that origin (see `workersKey`), so the second is cleared from a
    /// blank page at that origin, which only an extension context can
    /// host: a stand-in with no worker, scripts or pages of its own, so
    /// nothing of the removed extension runs again.
    /// Whether all of it was cleared.
    private func forgetData(of id: String) async -> Bool {
        defer { forgetting[id] = nil }
        let types = WKWebExtensionController.allExtensionDataTypes
        let records = await controller.dataRecords(ofTypes: types).filter { $0.uniqueIdentifier == id }
        if !records.isEmpty { await controller.removeData(ofTypes: types, from: records) }
        guard let base = URL(string: "\(Extensions.scheme)://\(id)/") else { return false }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("search-forget-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(#"{"manifest_version": 3, "name": "Lun", "version": "1"}"#.utf8).write(to: folder.appendingPathComponent("manifest.json"))
            let standIn = WKWebExtensionContext(for: try await WKWebExtension.read(folder))
            standIn.uniqueIdentifier = id
            standIn.baseURL = base
            try controller.take(standIn)
            defer { controller.letGo(standIn) }
            guard let configuration = standIn.webViewConfiguration else { return false }
            let page = HiddenPage(configuration)
            guard await page.loadBlank(at: base) else {
                NSLog("Extensions: couldn't open %@ to clear what it kept", id)
                return false
            }
            _ = try await page.web.callAsyncJavaScript(Extensions.forgetScript, contentWorld: .defaultClient)
            return true
        } catch {
            NSLog("Extensions: couldn't clear what %@ kept: %@", id, Extensions.text(of: error))
            return false
        }
    }

    private static let forgetScript = """
        localStorage.clear();
        for (const db of await indexedDB.databases()) {
            await new Promise(done => { const q = indexedDB.deleteDatabase(db.name); q.onsuccess = q.onerror = q.onblocked = done; });
        }
        for (const key of await caches.keys()) await caches.delete(key);
        """

    // MARK: - new tab pages

    /// The page an extension asks to show in new tabs — once you've said
    /// yes to it. Nil while nobody asks, or you said no.
    var newTabPage: URL? {
        newTabPageID.flatMap { contexts[$0]?.overrideNewTabPageURL }
    }

    /// The extension new tabs show, the one added last of those you said
    /// yes to.
    var newTabPageID: String? {
        newTabAskers.last { defaults.object(forKey: "extensions.newtab.\($0.id)") as? Bool == true }?.id
    }

    /// The extensions, on and running, that ask to replace the new tab page,
    /// in the order they were added.
    var newTabAskers: [Installed] {
        installed.filter { $0.enabled && contexts[$0.id]?.overrideNewTabPageURL != nil }
    }

    /// The one to ask next, the one added last of those never answered.
    var newTabUnaskedAsker: Installed? {
        newTabAskers.last { defaults.object(forKey: "extensions.newtab.\($0.id)") == nil }
    }

    /// Settings › General › Home page: one extension's page in new tabs, or
    /// nil for Search's own. Every other one that asks is answered no, so
    /// none of them puts its page back in by asking again.
    func setNewTabPage(_ id: String?) {
        for item in newTabAskers {
            defaults.set(item.id == id, forKey: "extensions.newtab.\(item.id)")
        }
        objectWillChange.send()
    }

    /// Chrome asks the first time an extension's page takes the place of
    /// the new tab — an extension that did it quietly could be anything.
    /// So does Search, and then shows the page in the tab just opened. It
    /// asks even while another extension's page has new tabs, naming that
    /// one, so the first to ask doesn't keep them for good.
    func offerNewTabPage(into tab: Tab) {
        guard let item = newTabUnaskedAsker,
              let url = contexts[item.id]?.overrideNewTabPageURL else { return }
        let holder = newTabPageID.flatMap { id in installed.first { $0.id == id } }
        let shown = newTabPage.flatMap(Browser.extensionHost(of:))
        let replacing = holder.map { "It asked to replace the new tab page, which “\($0.name)” shows now." } ?? "It asked to replace the new tab page."
        Task {
            let yes = await ask("Show “\(item.name)” in new tabs?", detail: "\(replacing) You can change this later in Settings › Browsing › Home page.",
                                icon: contexts[item.id]?.webExtension.icon(for: CGSize(width: 64, height: 64)), yes: "Keep It", no: "Don't Allow")
            if yes { setNewTabPage(item.id) } else { defaults.set(false, forKey: "extensions.newtab.\(item.id)") }
            // The tab just opened, if it is still the page it opened on.
            let untouched = tab.isBlank || (shown != nil && tab.address.flatMap(Browser.extensionHost(of:)) == shown)
            if yes, untouched, let browser { browser.replaceNewTab(tab, with: url) }
        }
    }

    /// What an extension set through chrome.privacy and chrome.proxy.
    func settings(for id: String) -> [String: Any] {
        defaults.dictionary(forKey: "extensions.settings.\(id)") ?? [:]
    }

    func setSettings(_ values: [String: Any], for id: String) {
        if values.isEmpty { defaults.removeObject(forKey: "extensions.settings.\(id)") }
        else { defaults.set(values, forKey: "extensions.settings.\(id)") }
    }

    /// The extension, on and running, that asked the browser not to offer to
    /// save passwords — a password manager doing the saving itself.
    var passwordSavingTakenBy: String? {
        installed.first { $0.enabled && settings(for: $0.id)["privacy.services.passwordSavingEnabled"] as? Bool == false }?.name
    }

    func setEnabled(_ id: String, _ on: Bool) {
        guard let index = installed.firstIndex(where: { $0.id == id }) else { return }
        guard installed[index].enabled != on else { return }
        installed[index].enabled = on
        installed[index].paused = nil
        save()
        if on {
            let item = installed[index]
            Task { await load(item) }
        } else {
            unload(id)
            ExtensionCapture.forget(id, in: self)
        }
        BrowserProxy.shared.extensionsChanged(self)
    }

    /// Switched off by Lun: it was stuck in a loop, and a restart didn't
    /// help (ExtensionLedger). Its data, settings, sites, private tabs and
    /// what it may record stay as they are, and the switch it has always had
    /// brings it back; its row says why it is off, and the window says it
    /// once.
    ///
    /// Not one the pages go through: without the extension that set the
    /// proxy they would load straight from the Mac, a VPN's too, with
    /// nobody having chosen that. Its row says so instead.
    func pause(_ id: String, asking pace: Int) {
        guard let index = installed.firstIndex(where: { $0.id == id }), installed[index].enabled else { return }
        if profile == Profile.personalID, BrowserProxy.shared.extensionInControl == id {
            standsDown(id, "It’s stuck in a loop, asking Lun for something \(ExtensionCosts.about(pace)) times a second, which slows Lun down. Your pages go through its proxy, so Lun left it on. Switch it off and on to try again.")
            return
        }
        installed[index].enabled = false
        installed[index].paused = pace
        save()
        unload(id)
        BrowserProxy.shared.extensionsChanged(self)
        browser?.announce("\(installed[index].name) was paused: it was stuck in a loop", stay: 6)
    }

    func openOptions(_ id: String) {
        guard let url = contexts[id]?.optionsPageURL else { return }
        browser?.open(url, foreground: true)
    }

    // MARK: - updates

    private(set) var updateClock: Timer?
    private var updating: Set<String> = []
    /// The round of checks under way, so another waits for it to end.
    private(set) var updateRound: Task<Void, Never>?

    static let checkedKey = "extensions.checked"
    static let retryKey = "extensions.retry"
    static let failuresKey = "extensions.failures"
    static let checkEvery: TimeInterval = 60 * 60 * 20

    /// After a failed check, the next one: an hour, then two, four… never
    /// more than the usual day. The clock ticks hourly, a few minutes late at
    /// most, so a retry an hour on waits for the tick an hour on, not two.
    nonisolated static func retryDelay(failures: Int) -> TimeInterval {
        min(60 * 60 * pow(2, Double(max(failures, 1) - 1)), checkEvery)
    }

    nonisolated static func updateDue(checked: Date?, retry: Date?, now: Date) -> Bool {
        if let retry { return now >= retry.addingTimeInterval(-60 * 5) }
        return now.timeIntervalSince(checked ?? .distantPast) > checkEvery
    }

    /// Whether a version comes after the one installed, as Chrome orders
    /// them: numbers with dots between, compared one by one, a part left out
    /// counting as 0 (1.10 comes after 1.9, and 1.2.0 is 1.2). What isn't
    /// written that way is never newer; Chrome takes no such version.
    nonisolated static func newer(_ version: String, than installed: String) -> Bool {
        func parts(_ text: String) -> [Int]? {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { part in
                part.allSatisfy { ("0"..."9").contains($0) } ? Int(part) : nil
            }
            return parts.contains(nil) ? nil : parts.compactMap { $0 }
        }
        guard let new = parts(version) else { return false }
        // Written down as "?" for one that named no version.
        guard let old = parts(installed) else { return true }
        for index in 0..<max(new.count, old.count) {
            let (a, b) = (index < new.count ? new[index] : 0, index < old.count ? old[index] : 0)
            if a != b { return a > b }
        }
        return false
    }

    /// Once a day, the store is asked whether anything installed from it has
    /// a newer version; if so it is fetched, checked and swapped in. One that
    /// asks for more than it was installed with is asked about first. The day
    /// counts from a check that worked: one that failed (no network yet after
    /// a wake, the store down) is tried again an hour later, then less often.
    func checkForUpdates() {
        // A browser left open for days must keep checking, even if today's check is not due.
        if updateClock == nil {
            updateClock = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkForUpdates() }
            }
            updateClock?.tolerance = 60 * 5
        }
        let settings = defaults
        guard updateRound == nil,
              Extensions.updateDue(checked: settings.object(forKey: Extensions.checkedKey) as? Date,
                                   retry: settings.object(forKey: Extensions.retryKey) as? Date, now: Date())
        else { return }
        let items = installed.filter(\.fromStore)
        guard !items.isEmpty else { return updatesChecked(failed: false) }
        updateRound = Task { [weak self] in
            guard let self else { return }
            let checks = items.map { item in Task { await self.update(item) } }
            var failed = false
            for check in checks where !(await check.value) { failed = true }
            updatesChecked(failed: failed)
            updateRound = nil
        }
    }

    private func updatesChecked(failed: Bool) {
        let settings = defaults
        if failed {
            let failures = settings.integer(forKey: Extensions.failuresKey) + 1
            settings.set(failures, forKey: Extensions.failuresKey)
            settings.set(Date().addingTimeInterval(Extensions.retryDelay(failures: failures)), forKey: Extensions.retryKey)
        } else {
            settings.set(Date(), forKey: Extensions.checkedKey)
            settings.removeObject(forKey: Extensions.retryKey)
            settings.removeObject(forKey: Extensions.failuresKey)
        }
    }

    /// Asks the store about one extension and takes in a newer version.
    /// False when that failed — no answer, a package that didn't download or
    /// check out — so the round is tried again soon; true once the store has
    /// answered and whatever followed is done or, waiting on a question
    /// about more access, handed on.
    @discardableResult
    func update(_ item: Installed) async -> Bool {
        // Permission approval can wait past the next check; its staging folder must stay its own.
        guard updating.insert(item.id).inserted else { return true }
        var handedOn = false
        defer { if !handedOn { updating.remove(item.id) } }
        guard let request = Crx.updateCheckRequest(id: item.id, version: item.version),
              let (data, response) = try? await ProxyNetwork.session.data(for: request),
              (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let xml = String(data: data, encoding: .utf8),
              // The answer is the <updatecheck> element alone: status="ok"
              // with a version when there is a newer one, "noupdate" when
              // not. Read across the whole reply, the first version="" is
              // the XML declaration's "1.0", and status="ok" is on <app>
              // either way — which took every reply for an update.
              let check = xml.range(of: #"<updatecheck\b[^>]*>"#, options: .regularExpression)
                .map({ String(xml[$0]) })
        else { return false }
        // noupdate, or an error about this one (gone from the store): an answer.
        // So is an older version: a developer's own way back is a higher number.
        guard check.contains("status=\"ok\""),
              let version = check.range(of: #"\bversion="([^"]+)""#, options: .regularExpression)
                .map({ String(check[$0].dropFirst(9).dropLast()) }),
              Extensions.newer(version, than: item.version)
        else {
            setHeld(item.id, nil)
            return true
        }
        let staged = stagingFolder(for: item.id)
        var keepStaged = false
        defer { if !keepStaged { try? FileManager.default.removeItem(at: staged) } }
        do {
            let zip = try Crx.verifiedZip(try await Crx.fetch(item.id), id: item.id)
            try Crx.unpack(zip, into: staged)
            try ExtensionShims.prepare(staged, fresh: true)
            let found = try await WKWebExtension.read(staged)
            guard let current = installed.first(where: { $0.id == item.id }), current.fromStore,
                  current.version == item.version else { return true }
            // What came, by its own manifest: the store's word for it isn't
            // what would run.
            guard Extensions.newer(found.version ?? "", than: current.version) else {
                NSLog("Extensions: update of %@ is %@, not newer than %@", item.id, found.version ?? "?", current.version)
                setHeld(item.id, nil)
                return true
            }
            // Everything it could do, sites included, against what it was
            // allowed when it was added or last asked about.
            let wants = Set(Extensions.grants(found, in: staged))
            guard wants.isSubset(of: Set(current.permissions)) else {
                // Shown until it is answered yes: with no window to ask on,
                // or a no, it would otherwise wait a day unseen, every day.
                setHeld(item.id, version)
                // The answer can take days; the round doesn't wait for it.
                handedOn = true
                keepStaged = true
                Task { [weak self] in
                    defer {
                        try? FileManager.default.removeItem(at: staged)
                        self?.updating.remove(item.id)
                    }
                    guard let self, await ask(install: "An update to \(item.name)", wants: Extensions.describe(found, in: staged), icon: found.icon(for: CGSize(width: 64, height: 64)), updating: true) else {
                        return
                    }
                    do { try await swapIn(item, staged: staged, found: found, version: version, wants: wants, permissions: current.permissions) }
                    catch { NSLog("Extensions: update of %@ failed: %@", item.id, Extensions.text(of: error)) }
                }
                return true
            }
            try await swapIn(item, staged: staged, found: found, version: version, wants: wants, permissions: current.permissions)
            return true
        } catch {
            NSLog("Extensions: update of %@ failed: %@", item.id, Extensions.text(of: error))
            return false
        }
    }

    private func setHeld(_ id: String, _ version: String?) {
        guard let index = installed.firstIndex(where: { $0.id == id }), installed[index].heldUpdate != version else { return }
        installed[index].heldUpdate = version
        save()
    }

    /// Settings › Extensions' Review Update…: asks again now, with a window there to ask on.
    func reviewUpdate(_ id: String) {
        guard let item = installed.first(where: { $0.id == id }), item.fromStore else { return }
        Task { await update(item) }
    }

    private func swapIn(_ item: Installed, staged: URL, found: WKWebExtension, version: String, wants: Set<String>, permissions: [String]) async throws {
        guard let index = installed.firstIndex(where: { $0.id == item.id }), installed[index].fromStore,
              installed[index].version == item.version,
              installed[index].permissions == permissions else { return }
        let target = package(item.id)
        try ExtensionFiles.replace(staged, at: target)
        unload(item.id)
        errors[item.id] = nil
        workersChanged()
        installed[index].version = found.version ?? version
        installed[index].permissions = wants.sorted()
        installed[index].heldUpdate = nil
        save()
        if installed[index].enabled { await load(installed[index]) }
    }

    /// The page the manifest names for the button, when WebKit hasn't said.
    static func popupURL(for context: WKWebExtensionContext) -> URL? {
        let manifest = context.webExtension.manifest
        let action = (manifest["action"] ?? manifest["browser_action"]) as? [String: Any]
        guard let path = action?["default_popup"] as? String, !path.isEmpty else { return nil }
        // Relative to the extension, and keeping a query it may carry.
        return URL(string: path, relativeTo: context.baseURL)?.absoluteURL
    }

    // MARK: - asking

    /// What an extension was allowed, as it is written down and compared on
    /// every update: WebKit's permissions, the sites it reaches, and the
    /// APIs Search answers for it (history, bookmarks…) — an update that
    /// adds any of them is asked about again.
    static func grants(_ found: WKWebExtension, in folder: URL) -> [String] {
        let added = Set((try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(".search-added")))) as? [String] ?? [])
        let declared = ((try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json")))) as? [String: Any])?["permissions"] as? [String] ?? []
        let ours = Set(Extensions.searchAnswered.map(\.0))
        var out = Set(found.requestedPermissions.map(\.rawValue).filter { !added.contains($0) })
        out.formUnion(found.allRequestedMatchPatterns.map { "site:" + $0.string })
        out.formUnion(declared.filter { ours.contains($0) && !added.contains($0) }.map { "search:" + $0 })
        return out.sorted()
    }

    /// Extension pages, as a pattern names them: another extension's
    /// (chrome-extension://<its id>/*) or every one's. No extension is ever
    /// given them — not from its manifest, not asked for later — whatever
    /// the question said; its own pages are its own without asking.
    nonisolated static func reachesExtensions(_ pattern: WKWebExtension.MatchPattern) -> Bool {
        guard let scheme = pattern.scheme?.lowercased() else { return false }
        return [Extensions.scheme, Extensions.formerScheme, "webkit-extension"].contains(scheme)
    }

    /// Files on this Mac aren't an extension's to reach either, whatever its
    /// manifest names: Chrome keeps them from every extension until "Allow
    /// access to file URLs" is turned on for it, and Search has no such
    /// switch. WebKit's <all_urls> leaves file: out; a pattern naming it
    /// (file:///*) would be granted with the rest.
    nonisolated static func reachesFiles(_ pattern: WKWebExtension.MatchPattern) -> Bool {
        pattern.scheme?.lowercased() == "file"
    }

    /// What no extension is given or asked about: extension pages and files.
    nonisolated static func withheld(_ pattern: WKWebExtension.MatchPattern) -> Bool {
        reachesExtensions(pattern) || reachesFiles(pattern)
    }

    /// The sites its manifest names, granted as it loads: never one for
    /// extension pages, another's or all of them, nor for files on this Mac
    /// (see `fence`, which is set after). `given`: the optional ones you have
    /// said yes to since (ExtensionOptionalGrants). One for every website is
    /// granted beside the sites the manifest names, never in their place:
    /// given back, it leaves them (see "permissions.removeWebsites").
    static func grantSites(_ context: WKWebExtensionContext, given: [WKWebExtension.MatchPattern] = []) {
        let asked = context.webExtension.allRequestedMatchPatterns.filter { !withheld($0) }
        let named = given.filter { !reachesEveryWebsite($0) }
        for pattern in fewest(asked + named) + fewest(given.filter(reachesEveryWebsite)) {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
    }

    /// The same sites in as few patterns as it takes. WebKit builds a copy
    /// of an extension's content scripts for every granted pattern (every
    /// one whose host meets a script's, paths aside), and hands each copy to
    /// every page: a wildcard already covers its named hosts, a site's /*
    /// its narrower paths, and *:// its http:// and https:// (Enhancer for
    /// YouTube's /embed/*, /live_chat*, /shorts/* had its scripts run four
    /// times on every YouTube page, #1465; Augmented Steam's hundreds of
    /// Steam paths on "Some sites" made gigabytes, #922; Bitwarden's
    /// *://, http:// and https:// there ran everything three times, #1393).
    ///
    /// With every website granted WebKit makes one copy, whatever is granted
    /// beside it, as the extension loads. Granted while it runs ("Runs on"
    /// back to All sites), each every-website pattern takes the scripts of
    /// the one before out and puts its own in: again into every open page,
    /// and only where that last one reaches.
    ///
    /// Only a pattern the others fully cover is left out, so nothing is
    /// reached that wasn't. The extension still hears of it (`leftOut`).
    nonisolated static func fewest(_ patterns: [WKWebExtension.MatchPattern]) -> [WKWebExtension.MatchPattern] {
        var seen = Set<String>()
        let unique = patterns.filter { seen.insert($0.string).inserted }
        let kept = unique.filter { pattern in
            !unique.contains { other in
                other.string != pattern.string && covers(other, pattern)
                    && (!covers(pattern, other) || other.string < pattern.string)
            }
        }
        // http://*/* and https://*/* together cover *://shop.example/*,
        // which neither does alone.
        return kept.filter { pattern in
            guard pattern.scheme == "*", let host = pattern.host, let path = pattern.path else { return true }
            return !["http", "https"].allSatisfy { scheme in
                guard let half = try? WKWebExtension.MatchPattern(scheme: scheme, host: host, path: path) else { return false }
                return kept.contains { $0.scheme?.lowercased() == scheme && covers($0, half) }
            }
        }
    }

    /// The sites an extension asked for that `fewest` left out because what
    /// it holds reaches them already, for chrome.permissions.getAll: Chrome
    /// names every one, and WebKit only those granted. As far as "Runs on"
    /// and its clicks let it, one scheme at a time, as they were granted
    /// before #1393, and the optional ones you gave it since. Not a pattern
    /// for every website: WebKit names those from the manifest itself.
    func leftOut(_ context: WKWebExtensionContext) -> [String] {
        let id = context.uniqueIdentifier
        let asked = context.webExtension.allRequestedMatchPatterns
        let access = siteAccess(id)
        var sites: [WKWebExtension.MatchPattern] = []
        switch access.mode {
        case .all: sites = asked.filter { !Extensions.withheld($0) }
        case .some: sites = access.hosts.flatMap { SiteAccess.narrowed(asked, on: $0, subdomains: true) }
        case .click: break
        }
        sites += (clickGrants[id] ?? [:]).values.flatMap { SiteAccess.narrowed(asked, on: $0.host, subdomains: false) }
        // Each on its own: they came one yes at a time.
        let given = access.restricted ? [] : ExtensionOptionalGrants.sites(context, in: defaults)
        let held = Array(context.grantedPermissionMatchPatterns.keys)
        return (Dictionary(grouping: sites) { $0.scheme ?? "" }.values.flatMap(Extensions.fewest) + given).filter { site in
            !Extensions.reachesEveryWebsite(site) && !held.contains { $0.string == site.string }
                && !Extensions.fewest(held + [site]).contains { $0.string == site.string }
        }.map(\.string)
    }

    /// Whether every address `inner` reaches, `outer` reaches too.
    /// <all_urls> covers web patterns only (http, https and *), never files,
    /// FTP or extension pages, and *:// covers http:// and https://.
    /// WebKit's own `matches` is used for the path (a glob where only * is a
    /// wildcard) but not the host: it compares hosts without their "*.", so
    /// to it https://example.com/* covers https://*.example.com/news/*,
    /// which reaches news.example.com.
    nonisolated static func covers(_ outer: WKWebExtension.MatchPattern, _ inner: WKWebExtension.MatchPattern) -> Bool {
        if outer.string == inner.string { return true }
        guard !inner.matchesAllURLs, let wanted = inner.scheme?.lowercased() else { return false }
        if outer.matchesAllURLs { return ["http", "https", "*"].contains(wanted) }
        guard let scheme = outer.scheme?.lowercased(),
              scheme == wanted || (scheme == "*" && ["http", "https"].contains(wanted)),
              let host = outer.host?.lowercased(), let other = inner.host?.lowercased()
        else { return false }
        let hostCovered: Bool
        if host == "*" {
            hostCovered = true
        } else if host.hasPrefix("*.") {
            let base = host.dropFirst(2)
            let under = other.hasPrefix("*.") ? other.dropFirst(2) : Substring(other)
            hostCovered = other != "*" && (under == base || under.hasSuffix("." + base))
        } else {
            hostCovered = other == host
        }
        return hostCovered && outer.matches(inner)
    }

    /// Other extensions' pages are never among "all sites" either: with
    /// chrome-extension registered as a scheme, WebKit counts them in
    /// <all_urls>, which Chrome doesn't, so they are refused outright. A
    /// refusal for all hosts doesn't outweigh a grant naming one — WebKit
    /// looks at those first — which is why none is ever made (see
    /// `reachesExtensions`). Set again after anything is granted.
    ///
    /// Only what is missing is made (see `grant` and `refuse`): set again
    /// as it was, every refusal had WebKit run all the extension's content
    /// scripts once more in every open page they may run in (#705).
    static func fence(_ context: WKWebExtensionContext) {
        // WebKit takes back any grant that covers what is refused here, so a
        // refusal of extension pages wipes a grant of <all_urls> the moment
        // it is made — permissions.request said yes, contains() says no, and
        // the extension (Figma's) waits forever. What <all_urls> means for
        // websites is kept as *://*/*, which the refusals don't touch. Only
        // when it was wiped: <all_urls> still held already grants *://*/*
        // (contains() for either is asked as *://*/*, see the shim), and a
        // second every-website grant runs the scripts in every page again.
        let everything = context.grantedPermissionMatchPatterns.keys.contains { $0.matchesAllURLs }
        defer {
            if everything, !context.grantedPermissionMatchPatterns.keys.contains(where: reachesEveryWebsite),
               let web = try? WKWebExtension.MatchPattern(string: "*://*/*") {
                grant(web, in: context)
            }
        }
        for scheme in Set([Extensions.scheme, Extensions.formerScheme, "webkit-extension"]) {
            if let pages = try? WKWebExtension.MatchPattern(string: "\(scheme)://*/*") {
                refuse(pages, in: context)
            }
        }
        // Nor files (see `reachesFiles`).
        for string in ["file:///*", "file://*/*"] {
            if let files = try? WKWebExtension.MatchPattern(string: string) {
                refuse(files, in: context)
            }
        }
    }

    /// Whether `pattern` is in `patterns` as it is written: one that only
    /// covers it is another grant to WebKit.
    private static func holds(_ patterns: [WKWebExtension.MatchPattern: Date], _ pattern: WKWebExtension.MatchPattern) -> Bool {
        patterns.keys.contains { $0.string == pattern.string }
    }

    /// Grants a site, unless it is held already. WebKit doesn't check: a
    /// pattern granted again gets a second copy of the extension's content
    /// scripts, which then run twice in every page it matches, and one for
    /// every website has them all run once more in every open page.
    static func grant(_ pattern: WKWebExtension.MatchPattern, in context: WKWebExtensionContext) {
        guard !holds(context.grantedPermissionMatchPatterns, pattern) else { return }
        context.setPermissionStatus(.grantedExplicitly, for: pattern)
    }

    /// Refuses a site, unless it is refused already. Any refusal, even one
    /// WebKit holds, has it build the extension's content scripts again and
    /// put them into every open page they may run in, where they run again.
    static func refuse(_ pattern: WKWebExtension.MatchPattern, in context: WKWebExtensionContext) {
        guard !holds(context.deniedPermissionMatchPatterns, pattern) else { return }
        context.setPermissionStatus(.deniedExplicitly, for: pattern)
    }

    /// Has WebKit build the extension's content scripts again from what it
    /// is granted now. Needed once a grant for every website is taken out of
    /// the granted list: WebKit keeps those scripts apart from the ones
    /// for named sites and leaves them in place, so the extension went on
    /// running on every site (and twice on the ones still named). Only a
    /// refusal rebuilds them, so one it holds already (files, see `fence`)
    /// is made again. Pages it may still run in get its scripts once more:
    /// WebKit's cost, and why this is only for that case.
    static func rebuildScripts(_ context: WKWebExtensionContext) {
        if let files = try? WKWebExtension.MatchPattern(string: "file:///*") {
            context.setPermissionStatus(.deniedExplicitly, for: files)
        }
    }

    /// Whether a pattern is one of WebKit's every-website grants (see
    /// `rebuildScripts`).
    nonisolated static func reachesEveryWebsite(_ pattern: WKWebExtension.MatchPattern) -> Bool {
        pattern.matchesAllURLs || pattern.matchesAllHosts
    }

    /// You let it into private tabs, by its id and off until you do, and its
    /// manifest doesn't refuse them ("incognito": "not_allowed"), which
    /// Chrome honours whatever was allowed. WebKit doesn't read that key.
    func mayGoPrivate(_ context: WKWebExtensionContext) -> Bool {
        defaults.bool(forKey: "extensions.private.\(context.uniqueIdentifier)")
            && (context.webExtension.manifest["incognito"] as? String) != "not_allowed"
    }

    func setPrivate(_ id: String, _ on: Bool) {
        guard let context = contexts[id] else { return }
        defaults.set(on, forKey: "extensions.private.\(id)")
        BrowserProxy.shared.extensionsChanged(self)
        let allowed = mayGoPrivate(context)
        guard context.hasAccessToPrivateData != allowed else { return }
        context.hasAccessToPrivateData = allowed
        // WebKit takes a tab's privacy from its window, and a window here
        // holds both kinds, so the extension is told of private tabs here:
        // opened when it is let in, closed when it is shut out, which also
        // ends the IDs it kept of them.
        if allowed {
            for browser in browsers {
                for tab in visibleTabs(of: browser, for: context) where tab.shy {
                    context.didOpenTab(adapter(for: tab))
                }
            }
            for window in littleWindows(for: context) where window.little?.tab.shy == true {
                context.didOpenWindow(window)
                for case let adapter as ExtensionTab in window.tabs(for: context) where !context.openTabs.contains(adapter) {
                    context.didOpenTab(adapter)
                }
            }
        } else {
            for case let adapter as ExtensionTab in context.openTabs where adapter.tab?.shy == true {
                context.didCloseTab(adapter, windowIsClosing: false)
                if let window = littleWindow(of: adapter.tab) { context.didCloseWindow(window) }
            }
        }
        // Its side panel goes the same way where a private tab is in front:
        // through once it is let in, held back when it is shut out.
        for browser in browsers { browser.sidePanelPrivacyChanged() }
        actionsChanged += 1
    }

    /// Its manifest asks to talk to apps on this Mac ("nativeMessaging"),
    /// required or optional, which WebKit's own grant — given to all, see
    /// `load` — doesn't say. Nor does the manifest WebKit reads: Search
    /// writes nativeMessaging into every one for its own line
    /// (ExtensionShims.prepare), and notes it in .search-added, so what it
    /// added there doesn't count as asked.
    ///
    /// Read once for each loaded package: it was read off the disk and parsed
    /// for every message and port to an app. A package loaded again (an
    /// update, a reload) is a new WKWebExtension, and is read again.
    static func asksForNative(_ context: WKWebExtensionContext) -> Bool {
        let package = context.webExtension
        if let known = nativeAsked[context.uniqueIdentifier], known.package === package { return known.asks }
        let folder = (owner(of: context) ?? shared).package(context.uniqueIdentifier)
        let added = Set((try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(".search-added")))) as? [String] ?? [])
        let required = context.webExtension.requestedPermissions.contains(.nativeMessaging) && !added.contains("nativeMessaging")
        // An optional one is read from the manifest, not from WebKit's
        // optionalPermissions: a permission named in both lists is only
        // required to WebKit, which leaves it out of the optional ones, and
        // prepare writes nativeMessaging into permissions. So an extension
        // that asked for it optionally looked, from there, like one that
        // never asked at all, and was refused for good.
        // optional_permissions is the extension's own, left as it ships, as
        // permissions.request already reads it.
        let optional = Set(((context.webExtension.manifest["optional_permissions"] as? [Any]) ?? []).compactMap { $0 as? String })
        let asks = required || optional.contains("nativeMessaging")
        nativeAsked[context.uniqueIdentifier] = NativeAsked(package: package, asks: asks)
        return asks
    }
    private final class NativeAsked {
        weak var package: WKWebExtension?
        let asks: Bool
        init(package: WKWebExtension, asks: Bool) { self.package = package; self.asks = asks }
    }
    private static var nativeAsked: [String: NativeAsked] = [:]

    /// Whether this address is a page of an extension other than the one
    /// asking — which it never gets to see into.
    static func othersPage(_ url: URL?, for context: WKWebExtensionContext) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(),
              [Extensions.scheme, Extensions.formerScheme, "webkit-extension"].contains(scheme)
        else { return false }
        return url.host()?.lowercased() != context.uniqueIdentifier.lowercased()
    }

    /// Chrome's own APIs, which Search answers itself, and what each lets an
    /// extension do.
    static let searchAnswered: [(String, String)] = [
        ("userScripts", "Run scripts you add to it on websites"), ("history", "Read and change your history"),
        ("bookmarks", "Read and change your bookmarks"), ("downloads", "Manage your downloads"),
        ("privacy", "Change your privacy settings"), ("browsingData", "Clear your browsing data"),
        ("management", "See your other extensions"), ("notifications", "Show notifications"),
        ("sessions", "See your recently closed tabs"), ("topSites", "See your most visited sites"),
        ("readingList", "Read and change your reading list"), ("downloads.open", "Open files it downloads"),
        ("desktopCapture", "Record your screen or a window, when you choose what to share"),
        ("tabCapture", "Record a tab, when you ask it to"),
        // Chrome counts it as reading and changing everything on every
        // website: whatever isn't encrypted passes through its proxy.
        // Video calls are the exception: WebRTC goes around it (Proxy.swift).
        ("proxy", "Send what you browse through a proxy it chooses (video calls go around it)"),
    ]

    /// What an extension wants, in words.
    static func describe(_ found: WKWebExtension, in folder: URL) -> [String] {
        var out: [String] = []
        // Leaving out what Search itself added to the manifest.
        let added = Set((try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent(".search-added")))) as? [String] ?? [])
        let declared = Set(((try? JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("manifest.json")))) as? [String: Any])?["permissions"] as? [String] ?? [])
        let patterns = found.allRequestedMatchPatterns
        if patterns.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            out.append("Read and change everything on every website")
        } else if !patterns.isEmpty {
            let hosts = patterns.compactMap(\.host).filter { !$0.isEmpty }
            out.append("Read and change what's on " + (hosts.prefix(4).joined(separator: ", ")) + (hosts.count > 4 ? " and \(hosts.count - 4) more" : ""))
        }
        let words: [WKWebExtension.Permission: String] = [
            .tabs: "See your open tabs and their addresses",
            .cookies: "Read and change cookies",
            .webNavigation: "See where you go",
            .webRequest: "See the requests pages make",
            .declarativeNetRequest: "Block or change requests pages make",
            .clipboardWrite: "Write to the clipboard",
            .nativeMessaging: "Talk to apps on this Mac",
            .scripting: "Run scripts in pages",
        ]
        for (permission, sentence) in words where found.requestedPermissions.contains(permission) && !added.contains(permission.rawValue) {
            out.append(sentence)
        }
        // Chrome's own, which Search answers itself.
        for (name, sentence) in Extensions.searchAnswered where declared.contains(name) { out.append(sentence) }
        return out
    }

    func ask(install name: String, wants: [String], icon: NSImage?, updating: Bool = false, fromApp: String? = nil) async -> Bool {
        // Lun: extensions are always each profile's own; the profile is
        // named only once there is more than one to tell apart.
        let destination = Profiles.shared.several ? "“\(Profiles.shared.profile(profile).name)”" : "Lun"
        return await ask(
            "Add “\(name)” to \(destination)?",
            detail: (fromApp.map { "From the Safari extension in “\($0)”.\n\n" } ?? "")
                + (wants.isEmpty ? "It doesn't ask for anything special." : "It will be able to:\n• " + wants.joined(separator: "\n• ")),
            icon: icon, yes: "Add Extension", no: "Cancel", updating: updating
        )
    }

    /// An extension added before Lun asked about the proxy permission,
    /// holding a proxy setting: followed only once this is answered yes.
    func ask(proxy name: String, id: String) async -> Bool {
        await ask(
            "Let “\(name)” send what you browse through a proxy?",
            detail: "It set a proxy before Lun asked about this. Whoever runs that proxy can see which sites you visit, and anything not encrypted. Video calls go around it: WebRTC sends its own traffic, so a call can still show a site your address.\n\nUntil you allow it, Lun doesn't use its proxy.",
            icon: contexts[id]?.webExtension.icon(for: CGSize(width: 64, height: 64)), yes: "Allow", no: "Don't Allow"
        )
    }

    /// The yes to `ask(proxy:)`, kept with what it was allowed.
    func allowProxy(_ id: String) {
        guard let index = installed.firstIndex(where: { $0.id == id }),
              !installed[index].permissions.contains("search:proxy") else { return }
        installed[index].permissions.append("search:proxy")
        installed[index].permissions.sort()
        save()
    }

    /// An extension asking, through permissions.request, for one of the
    /// permissions Search answers itself.
    func ask(more names: String, context: WKWebExtensionContext) async -> Bool {
        await ask("asks for more access", detail: names, context: context)
    }

    /// Recording the screen: asked once, naming the extension; the Mac's own
    /// picker still asks what to share, every time.
    func ask(capture context: WKWebExtensionContext) async -> Bool {
        let name = context.webExtension.displayName ?? "An extension"
        return await ask(
            "“\(name)” wants to record your screen or a window.",
            detail: "macOS will ask what to share. Lun remembers your answer for \(name); Settings › Extensions takes it back.",
            icon: context.webExtension.icon(for: CGSize(width: 64, height: 64)), yes: "Continue", no: "Don't Allow")
    }

    func ask(_ question: String, detail: String, context: WKWebExtensionContext) async -> Bool {
        await ask(
            "\(context.webExtension.displayName ?? "An extension") \(question)",
            detail: detail, icon: context.webExtension.icon(for: CGSize(width: 64, height: 64)),
            yes: "Allow", no: "Don't Allow"
        )
    }

    /// The last question asked, so the next waits for its answer.
    private var question: Task<Bool, Never>?
    /// For the bench, in a test run only: answer every question this way
    /// instead of asking. Nil asks.
    var answerForTests: Bool?
    /// What was asked, for the bench: kept in a test run only, as nothing
    /// else reads it and it would grow until you quit.
    private(set) var asked: [String] = []

    /// One question at a time, as a sheet on the browser's window. An alert
    /// run modally would stop the whole browser — pages, downloads, every
    /// other extension — for as long as it waits, and an extension can ask
    /// when nobody is looking.
    private func ask(_ title: String, detail: String, icon: NSImage?, yes: String, no: String, updating: Bool = false) async -> Bool {
        let before = question
        let task = Task { @MainActor [weak self] () -> Bool in
            _ = await before?.value
            if Store.testing { self?.asked.append(title) }
            if Store.testing, let answer = self?.answerForTests { return answer }
            // An update asked while nobody may be reading: Return is No's.
            let question = Question(title, detail: detail, confirm: yes, cancel: no, returnCancels: updating, icon: icon)
            guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) else {
                guard !updating else { return false }
                return question.run()
            }
            return await withCheckedContinuation { done in
                question.ask(over: window) { done.resume(returning: $0) }
            }
        }
        question = task
        return await task.value
    }

    // MARK: - the buttons

    struct Button: Identifiable {
        let id: String
        let name: String
        let label: String
        let icon: NSImage?
        let badge: String
        let enabled: Bool
        let pinned: Bool
    }

    /// The window whose list behind the puzzle button is open. One flag for
    /// every window had each window's puzzle hold its own popover to it: a
    /// click in the list closed the others' as a click outside them, and
    /// that, through the flag, the list clicked in, before its row or pin
    /// had done anything. With a window per profile, every click.
    @Published var menuOwner: ObjectIdentifier?
    /// Whether a list is open, in any window; set on, the window in front's.
    var menuOpen: Bool {
        get { menuOwner != nil }
        set { menuOwner = newValue ? Extensions.menuKey(browser) : nil }
    }
    /// A window's key for menuOwner, or one for a list with no window (the
    /// bench's picture).
    static func menuKey(_ browser: Browser?) -> ObjectIdentifier {
        browser.map(ObjectIdentifier.init) ?? ObjectIdentifier(Extensions.self)
    }
    /// Where a popup hangs when its extension isn't pinned: the puzzle button.
    static let menuAnchor = "__menu"

    /// One per loaded extension that has something to press, in install order.
    var buttons: [Button] {
        _ = actionsChanged
        return installed.compactMap { item in
            guard let context = contexts[item.id], let action = context.action(for: activeAdapter(for: context)) else { return nil }
            return Button(
                id: item.id,
                name: item.name,
                label: action.label.isEmpty ? item.name : action.label,
                icon: action.icon(for: CGSize(width: 16, height: 16)),
                badge: action.badgeText,
                enabled: action.isEnabled,
                pinned: item.pinned ?? false
            )
        }
    }

    /// How an installed extension stands, for its line in the list behind
    /// the puzzle.
    enum Standing: Equatable {
        /// Running, with a button to press. WebKit gives every extension
        /// one, whether or not its manifest names an action.
        case button
        /// Running, and WebKit has no button for it.
        case silent
        /// Switched on and not running: still starting, or it couldn't
        /// (WebKit's reason, as Settings › Extensions says it).
        case stopped(String?)
        case off

        static func of(enabled: Bool, running: Bool, hasButton: Bool, reason: String?) -> Standing {
            guard enabled else { return .off }
            guard running else { return .stopped(reason) }
            return hasButton ? .button : .silent
        }

        /// What its line says under the pointer, where there is no button's
        /// own label to say.
        @MainActor
        func says(_ name: String) -> String {
            switch self {
            case .button: return name
            case .silent: return "\(name) is on. It has no button: it works on its own."
            case .stopped(let reason?): return "\(name) couldn’t start: \(reason)"
            case .stopped(nil): return Launch.careful ? "\(name) starts the next time you open Lun" : "\(name) is starting"
            case .off: return "\(name) is off"
            }
        }
    }

    /// One line of the list behind the puzzle.
    struct Listed: Identifiable {
        /// Its button; for one with none to press, what stands in for it:
        /// the extension's own icon and name, dimmed.
        let button: Button
        let standing: Standing
        var id: String { button.id }
    }

    /// Every installed extension, in install order. The list showed only
    /// `buttons`, the running ones: one switched off, or one that couldn't
    /// start, was nowhere but Settings, and looked as if it had never been
    /// installed.
    var listed: [Listed] {
        let pressable = Dictionary(buttons.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return installed.map { item in
            if let button = pressable[item.id] { return Listed(button: button, standing: .button) }
            let context = contexts[item.id]
            return Listed(
                button: Button(
                    id: item.id,
                    name: item.name,
                    label: item.name,
                    icon: context?.webExtension.icon(for: CGSize(width: 16, height: 16)),
                    badge: "",
                    enabled: false,
                    pinned: item.pinned ?? false
                ),
                standing: .of(enabled: item.enabled, running: context != nil, hasButton: false, reason: notStarted[item.id])
            )
        }
    }

    /// When you last clicked each extension's button or its line in the
    /// menu, or pressed a key it registered: a permissions.request made from
    /// that click is one you asked for, even once WebKit no longer sees the
    /// click (see ExtensionShims, "permissions.afterClick").
    static var clicked: [String: Date] = [:]
    /// The same, kept: permissions.request uses up `clicked`, and a
    /// recording started from the button counts it for a minute (see
    /// ExtensionCapture).
    static var pressed: [String: Date] = [:]

    /// When you last clicked or typed in one of each extension's own pages —
    /// its popup, or a page of its in a tab. Real events only: a page's
    /// script can dispatch one, but it never reaches here.
    static var touched: [String: Date] = [:]
    /// When you last clicked or typed in any web page: an extension frame
    /// embedded in a website has no page of the extension's own to touch
    /// (see ExtensionShims, "permissions.confirmAllHosts").
    var pageTouched: Date?
    /// What every extension page's view shares, by which a tab knows it
    /// shows one (see ExtensionPageDelegate).
    static weak var pages: WKUserContentController?
    private weak var pageScripts: WKUserContentController?
    static func ownsPages(_ scripts: WKUserContentController) -> Bool {
        scripts === pages || owners.values.contains { $0.pageScripts === scripts }
    }

    private static var touching: Any?

    static func watchTouches() {
        guard touching == nil else { return }
        touching = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
            var view: NSView? = event.type == .keyDown
                ? event.window?.firstResponder as? NSView
                : event.window?.contentView?.superview?.hitTest(event.locationInWindow)
            while let found = view, !(found is WKWebView) { view = found.superview }
            guard let web = view as? WKWebView, let owner = Extensions.owner(of: web) else { return event }
            owner.pageTouched = Date()
            if let url = web.url, url.scheme?.lowercased() == Extensions.scheme, let id = url.host() {
                Extensions.touched[owner.scoped(id)] = Date()
            }
            return event
        }
    }

    /// You just did something in this extension — its button, its menu
    /// line, a click or a key in one of its pages — as Chrome's "user
    /// gesture" means: within the last few seconds.
    static func justUsed(_ id: String) -> Bool {
        let latest = [clicked[id], touched[id]].compactMap { $0 }.max()
        return latest.map { Date().timeIntervalSince($0) < 5 } ?? false
    }

    func press(_ id: String, in targetBrowser: Browser? = nil) {
        guard let context = contexts[id], !ExtensionPopup.shared.closes(id) else { return }
        Extensions.clicked[scoped(id)] = Date()
        Extensions.pressed[scoped(id)] = Date()
        let activeBrowser = targetBrowser ?? browser
        let tab = activeBrowser.flatMap { activeAdapter(of: $0, for: context) }
        // "Runs on" a click: this tab's site, before the extension hears of it.
        if let page = tab?.tab { grantClick(context, on: page) }
        if let tab { context.userGesturePerformed(in: tab) }
        // An extension that asked for its button to open its side panel,
        // with one turned on over this tab: the panel, before any popup, as
        // Chrome decides it.
        if ExtensionShims.panelOnClick.contains(scoped(id)), ExtensionShims.openPanel(context, owner: self) {
            return
        }
        // A popup is opened here, straight away. Left to WebKit, it builds
        // a popup of its own first, and closing that one in favour of
        // Search's lost the new popup's first messages to its worker.
        if context.action(for: tab)?.presentsPopup == true, let url = popupURL(for: context, in: activeBrowser) {
            ExtensionPopup.shared.show(url, for: context, from: anchor(for: id, in: activeBrowser), in: activeBrowser)
            return
        }
        context.performAction(for: tab)
    }

    /// What an extension's popup hangs from: its own button in the row,
    /// else the puzzle button — whichever is in the window now, and in
    /// sight. Folded away, the column or the strip keeps its buttons in the
    /// window, slid out past its edge: a popup hung from one there opened
    /// off the window, where nobody saw it, and a shortcut for it seemed to
    /// do nothing. None in sight, the popup stands where they would be
    /// (ExtensionPopup.show).
    func anchor(for id: String, in targetBrowser: Browser? = nil) -> NSView? {
        let target = targetBrowser ?? browser
        if let key = target.map(ObjectIdentifier.init), let windowAnchors = anchors[key] {
            if let own = Extensions.inSight(windowAnchors[id]) { return own }
            if let puzzle = Extensions.inSight(windowAnchors[Extensions.menuAnchor]) { return puzzle }
        }
        for (_, map) in anchors {
            if let own = Extensions.inSight(map[id]) { return own }
        }
        for (_, map) in anchors {
            if let puzzle = Extensions.inSight(map[Extensions.menuAnchor]) { return puzzle }
        }
        return nil
    }

    /// The newest of a button's copies that is in sight.
    private static func inSight(_ copies: [WeakView]?) -> NSView? {
        copies?.reversed().lazy.compactMap(\.view).first(where: { inSight($0) })
    }

    /// In a window, not hidden, and within the window's content rather
    /// than slid out past its edge.
    static func inSight(_ view: NSView) -> Bool {
        guard let content = view.window?.contentView, !view.isHiddenOrHasHiddenAncestor else { return false }
        let spot = view.convert(view.bounds, to: content)
        return content.bounds.contains(NSPoint(x: spot.midX, y: spot.midY))
    }

    /// action.openPopup: the button's popup as it is now, in the window in
    /// front. False when the button has none.
    func openPopup(for context: WKWebExtensionContext) -> Bool {
        let target = browser
        guard let url = popupURL(for: context, in: target) else { return false }
        ExtensionPopup.shared.show(url, for: context, from: anchor(for: context.uniqueIdentifier, in: target), in: target)
        return true
    }

    /// The page the button's popup is now: one the extension set for this
    /// tab or for all of them, else its manifest's.
    private func popupURL(for context: WKWebExtensionContext, in targetBrowser: Browser? = nil) -> URL? {
        let set = ExtensionShims.popups[scoped(context.uniqueIdentifier)] ?? [:]
        let active = targetBrowser.flatMap { activeAdapter(of: $0, for: context) } ?? activeAdapter(for: context)
        let path = active?.tab.flatMap { set[$0.id.uuidString] } ?? set["*"]
        guard let path else { return Extensions.popupURL(for: context) }
        guard !path.isEmpty else { return nil }
        return URL(string: path, relativeTo: context.baseURL)?.absoluteURL
    }

    /// A keystroke an extension registered for.
    func take(_ event: NSEvent) -> Bool {
        for (id, context) in contexts where context.command(for: event) != nil {
            // As much a press as one of its button, and as Chrome counts it.
            Extensions.clicked[scoped(id)] = Date()
            return context.performCommand(for: event)
        }
        return false
    }
}

// MARK: - WebKit asks, the browser answers

@available(macOS 15.4, *)
extension Extensions: WKWebExtensionControllerDelegate {
    /// Every window, oldest first — the order Security's shim counts on —
    /// and the small ones after them.
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        browsers.map(window(of:)) + littleWindows(for: extensionContext)
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        if let little = LittleWindow.inFront, seen(little.tab, for: extensionContext), let window = littles[little.tab.id] { return window }
        return window
    }

    /// Where an extension may send a tab. Not to javascript:, which would run
    /// its code in whatever page the tab shows — an extension with no access
    /// to that site at all — nor to a file on this Mac. Chrome refuses both.
    static func mayOpen(_ url: URL) throws {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme != "javascript", scheme != "file" else {
            throw NSError(domain: "Search", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot navigate to a \(scheme): URL."])
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        // In the window asked for, or the one in front.
        guard let browser = (configuration.window as? ExtensionWindow)?.browser ?? browser else { return nil }
        // No address is Chrome's New Tab page, ⌘T's blank tab here. Vimium C
        // asks this way when its New tab URL is about:newtab.
        if configuration.url == nil, configuration.shouldBeActive, !configuration.shouldBePinned, !browser.websitePopup {
            browser.newTab()
            return browser.active.map { adapter(for: $0) }
        }
        let url = configuration.url ?? URL(string: "about:blank")!
        try Extensions.mayOpen(url)
        let tab = browser.open(url, foreground: configuration.shouldBeActive, atEnd: true)
        if configuration.shouldBePinned { browser.pin(tab) }
        return adapter(for: tab)
    }

    /// windows.create: a window of its own, with the pages asked for and
    /// the tabs it was asked to take (`tabId`, macOS 27), in the space of
    /// the window in front, or of the tab it takes (see Windows.swift). A
    /// popup-type window is a window like the others here.
    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionWindow)? {
        // A private window isn't something an extension can have here: made
        // as a normal one, its pages would land in the normal space's store
        // and History while the extension believed them private. Refused,
        // as Chrome refuses when incognito isn't allowed (Security).
        if configuration.shouldBePrivate {
            throw NSError(domain: "Search", code: 2, userInfo: [NSLocalizedDescriptionKey: "Private windows can't be opened by extensions."])
        }
        for url in configuration.tabURLs { try Extensions.mayOpen(url) }
        // Tabs to move in, each as moveToWindow takes one: in a window's
        // row, not a pin (pins are in every window already), not a script's
        // bench tab, and all of one profile. Refused whole rather than
        // leaving the extension a window without the tab it asked for.
        var moving: [(tab: Tab, from: Browser)] = []
        for asked in configuration.tabs {
            guard let tab = (asked as? ExtensionTab)?.tab, seen(tab, for: extensionContext), let from = browser(of: tab) else {
                throw NSError(domain: "Search", code: 1, userInfo: [NSLocalizedDescriptionKey: "No tab with that id."])
            }
            guard tab.pin == nil, !tab.bench, moving.first.map({ $0.from.profileID == from.profileID }) ?? true else {
                throw NSError(domain: "Search", code: 4, userInfo: [NSLocalizedDescriptionKey: "That tab can't be moved to another window."])
            }
            moving.append((tab, from))
        }
        // A tab moved in makes a browser window even when a popup was asked
        // for. A popup is never saved, never brought back, and closes when
        // its extension is turned off: one of your tabs, its history and
        // sign-ins, would go with it, for good. Chrome would make the popup.
        let popup = configuration.windowType == .popup && moving.isEmpty
        // A popup has no address bar, only the site over the page: a website,
        // or this extension's own page. Not a data: or blob: page, which
        // could draw anything and name no site, nor another extension's.
        if popup {
            for url in configuration.tabURLs {
                let scheme = url.scheme?.lowercased() ?? ""
                let own = [Extensions.scheme, Extensions.formerScheme].contains(scheme)
                    && url.host()?.lowercased() == extensionContext.uniqueIdentifier.lowercased()
                guard scheme == "https" || scheme == "http" || own || url.absoluteString == "about:blank" else {
                    throw NSError(domain: "Search", code: 3, userInfo: [NSLocalizedDescriptionKey: "A popup window shows a website or the extension's own page."])
                }
            }
        }
        // In the moved tab's space, so its profile's sign-ins come with it.
        // With no window to take it from: the first space, as before; with
        // separate extensions, this profile's home, never another profile's.
        let fallback: UUID? = Self.separate
            ? { let home = Spaces.home(of: profile); return Spaces.profile(of: home) == profile ? home : nil }()
            : Space.firstID
        guard let space = moving.first?.from.spaceID ?? browser?.spaceID ?? fallback else { return nil }
        let fresh = Browser(record: WindowRecord(space: space))
        // A popup, as a password manager's vault or a sign-in opens: a small
        // window of the page, not another browser window.
        if popup {
            fresh.extensionPopup = contexts.first { $0.value === extensionContext }?.key ?? extensionContext.uniqueIdentifier
        }
        for (tab, from) in moving { from.moveToWindow(tab, fresh) }
        for (index, url) in configuration.tabURLs.enumerated() {
            fresh.open(url, foreground: index == 0 && moving.isEmpty, atEnd: true)
        }
        // The empty tab a new window starts with goes once there are pages,
        // never a moved one that happens to be empty.
        if !configuration.tabURLs.isEmpty || !moving.isEmpty {
            for blank in fresh.tabs where blank.isBlank && !blank.bench && !moving.contains(where: { $0.tab === blank }) { fresh.close(blank) }
        }
        // The frame asked for, when it is one: parts left unset come as
        // numbers that aren't (NaN), and AppKit traps on a frame made of them.
        let asked = configuration.frame
        let usable = !asked.isNull && [asked.minX, asked.minY, asked.width, asked.height].allSatisfy(\.isFinite)
            && asked.width >= 200 && asked.height >= 150
        var frame: NSRect? = usable ? Extensions.onScreen(asked) : nil
        if frame == nil, fresh.extensionPopup != nil, let screen = (browser?.window?.screen ?? NSScreen.main)?.visibleFrame {
            frame = Self.popupFrame(asked: asked, on: screen)
        }
        Browsers.open(fresh, frame: frame)
        if !configuration.shouldBeFocused { Browsers.front?.window?.makeKeyAndOrderFront(nil) }
        return window(of: fresh)
    }

    /// A popup given its size without a place (Affinity's sign-in): that
    /// size, in the middle of the screen. Nil when the size isn't one either.
    /// A frame an extension asked for, kept where you can see it: no larger
    /// than the screen it is mostly on, and with a good part of it on one —
    /// never a window pushed off every screen, or one bigger than all of them.
    @MainActor
    static func onScreen(_ asked: NSRect) -> NSRect {
        let screens = NSScreen.screens.map(\.visibleFrame)
        guard let home = screens.max(by: { $0.intersection(asked).area < $1.intersection(asked).area })
                ?? NSScreen.main?.visibleFrame
        else { return asked }
        var frame = asked
        frame.size.width = min(frame.width, home.width)
        frame.size.height = min(frame.height, home.height)
        let seen = screens.map { $0.intersection(frame) }.max { $0.area < $1.area } ?? .zero
        if seen.width < min(160, frame.width) || seen.height < min(120, frame.height) {
            frame.origin.x = min(max(frame.minX, home.minX), home.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, home.minY), home.maxY - frame.height)
        }
        return frame
    }

    nonisolated static func popupFrame(asked: CGRect, on screen: CGRect) -> CGRect? {
        guard !asked.isNull, asked.width.isFinite, asked.height.isFinite, asked.width >= 200, asked.height >= 150 else { return nil }
        let width = min(asked.width, screen.width), height = min(asked.height, screen.height)
        return CGRect(x: screen.midX - width / 2, y: screen.midY - height / 2, width: width, height: height)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext) async throws {
        guard let url = extensionContext.optionsPageURL else { return }
        browser?.open(url, foreground: true)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        let detail = permissions.map(\.rawValue).sorted().joined(separator: ", ")
        return await ask("asks for more access", detail: detail, context: extensionContext) ? (permissions, nil) : ([], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        // WebKit asks this the way Safari does: whenever an extension reaches
        // for a page it has no host permission for — listing tabs, running a
        // script in one — often with nobody having touched anything. Chrome
        // never asks there: the extension has the sites its manifest named,
        // the page it was clicked on (activeTab), and the ones it asked for
        // through permissions.request. So neither does Search.
        // For the bench alone: an extension reaches for a site often.
        if Store.testing { asked.append("(refused) \(extensionContext.webExtension.displayName ?? "?") → \(Set(urls.compactMap { $0.host() }).sorted().joined(separator: ", "))") }
        return ([], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.MatchPattern>, Date?) {
        // Extension pages and files are never given, so never asked about.
        let wanted = matchPatterns.filter { !Extensions.withheld($0) }
        guard !wanted.isEmpty else { return ([], nil) }
        let all = wanted.contains { $0.matchesAllHosts || $0.matchesAllURLs }
        let what = all ? "every website" : wanted.map(\.string).sorted().joined(separator: ", ")
        guard await ask("wants to read and change \(what)", detail: "Until you remove the extension.", context: extensionContext) else { return ([], nil) }
        // Given only once this returns: fenced again right after.
        DispatchQueue.main.async { Extensions.fence(extensionContext) }
        return (wanted, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        actionsChanged += 1
    }

    /// The popup page, in a popover of the browser's own (ExtensionPopup
    /// says why): WebKit's view is only asked which page it would show.
    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext) async throws {
        let target = self.browser
        let url = action.popupWebView?.url ?? popupURL(for: context, in: target)
        action.closePopup()
        guard let url else { return }
        ExtensionPopup.shared.show(url, for: context, from: anchor(for: context.uniqueIdentifier, in: target), in: target)
    }

    // WebKit supplies this before loading each new background view, including
    // a worker woken inside the same extension context. No timer or JS probe.
    @objc(_webExtensionController:didCreateBackgroundWebView:forExtensionContext:)
    func createdBackground(_ controller: WKWebExtensionController, webView: WKWebView, context: WKWebExtensionContext) {
        recovery.created(webView, in: context)
    }

    /// `runtime.sendNativeMessage`. To "search" — the APIs WebKit doesn't
    /// have, answered by this app. To anything else — a Chrome native
    /// messaging host installed on this Mac, spoken to the way Chrome would.
    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier applicationIdentifier: String?, for extensionContext: WKWebExtensionContext) async throws -> Any? {
        let id = extensionContext.uniqueIdentifier
        // Letting go of a port is no new ask: opening it was one.
        if (message as? [String: Any])?["api"] as? String != "background.unobserve" { costs.asked(id) }
        do {
            let reply = try await answer(message, to: applicationIdentifier, for: extensionContext)
            await costs.holdBack(id)
            return reply
        } catch {
            await costs.holdBack(id)
            throw error
        }
    }

    private func answer(_ message: Any, to applicationIdentifier: String?, for extensionContext: WKWebExtensionContext) async throws -> Any? {
        if applicationIdentifier == nil || applicationIdentifier == ExtensionShims.application {
            return try await ExtensionShims.answer(message, from: extensionContext, owner: self)
        }
        let id = extensionContext.uniqueIdentifier, host = applicationIdentifier!
        // WebKit's nativeMessaging is granted to every extension, for the
        // line to Search above; an app on this Mac only to one whose
        // manifest asks for it, as in Chrome.
        guard Extensions.asksForNative(extensionContext) else {
            throw ExtensionNative.Refused(why: "Access to native messaging requires the nativeMessaging permission.")
        }
        do {
            return try await ExtensionNative.send(message, to: host, from: id)
        } catch {
            // An extension asking an app that isn't there, over and over —
            // a retry loop — is answered slowly once it has asked a dozen
            // times in a second, so it can't swamp the browser. No more than
            // that dozen is kept: a loop that waits for no answer has asked
            // thousands of times by then, and going through them all at each
            // one took Lun half a minute.
            let key = id + "→" + host, now = Date()
            failures[key] = (failures[key] ?? []).suffix(12).filter { now.timeIntervalSince($0) < 1 } + [now]
            if (failures[key]?.count ?? 0) > 12 { try? await Task.sleep(for: .seconds(1)) }
            throw error
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort, for extensionContext: WKWebExtensionContext) async throws {
        let id = extensionContext.uniqueIdentifier
        costs.asked(id)
        do { try connect(port, for: extensionContext) } catch {
            await costs.holdBack(id)
            throw error
        }
    }

    private func connect(_ port: WKWebExtension.MessagePort, for extensionContext: WKWebExtensionContext) throws {
        let id = extensionContext.uniqueIdentifier
        let ports = nativePorts[id] ?? NSHashTable<WKWebExtension.MessagePort>.weakObjects()
        ports.add(port)
        nativePorts[id] = ports
        if port.applicationIdentifier == ExtensionFetch.name {
            ExtensionFetch.connect(port, from: extensionContext)
            return
        }
        if port.applicationIdentifier == ExtensionSocket.name {
            ExtensionSocket.connect(port, from: extensionContext)
            return
        }
        if [ExtensionWatch.groupsPort, ExtensionWatch.idlePort, ExtensionWatch.panelPort, ExtensionWatch.downloadsPort].contains(port.applicationIdentifier) {
            try ExtensionWatch.connect(port, from: extensionContext, owner: self)
            return
        }
        if port.applicationIdentifier == ExtensionProxyAuth.name {
            try ExtensionProxyAuth.connect(port, from: extensionContext)
            return
        }
        // The port a worker's shim opens only to find what ports share; it
        // lets go at once.
        if port.applicationIdentifier == ExtensionShims.application { return }
        guard Extensions.asksForNative(extensionContext) else {
            throw ExtensionNative.Refused(why: "Access to native messaging requires the nativeMessaging permission.")
        }
        try ExtensionNative.connect(port, from: id, scope: scoped(id))
    }
}

/// Reading, loading and unloading without WebKit's own error. On macOS 26.7
/// the one it hands back when it refuses can't be used, on Intel Macs at
/// least: whatever it was asked ended Lun (a bad pointer, 0x4). So it is never
/// touched, and why WebKit refused is worked out here.
@available(macOS 15.4, *)
extension WKWebExtension {
    /// The extension in a folder.
    static func read(_ folder: URL) async throws -> WKWebExtension {
        // The error is a bare address here: Swift would hold on to an NSError.
        typealias Done = @convention(block) (WKWebExtension?, UnsafeRawPointer?) -> Void
        typealias Ask = @convention(c) (AnyObject, Selector, NSURL, @escaping Done) -> Void
        let selector = NSSelectorFromString("extensionWithResourceBaseURL:completionHandler:")
        let found: WKWebExtension? = await withCheckedContinuation { given in
            unsafeBitCast(method(for: selector), to: Ask.self)(self, selector, folder as NSURL) { found, _ in given.resume(returning: found) }
        }
        guard let found else { throw WKWebExtensionController.Refused(why: whyNot(folder)) }
        return found
    }

    /// What is wrong with a manifest WebKit wouldn't read.
    private static func whyNot(_ folder: URL) -> String {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")) else { return "It has no manifest.json that can be read." }
        do {
            return try JSONSerialization.jsonObject(with: data) is [String: Any] ? "WebKit couldn't read its manifest.json." : "Its manifest.json isn't a JSON object."
        } catch {
            let place = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            return ["Its manifest.json isn't valid JSON.", place].compactMap { $0 }.joined(separator: " ")
        }
    }
}

@available(macOS 15.4, *)
extension WKWebExtensionController {
    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    func take(_ context: WKWebExtensionContext) throws {
        guard !extensionContexts.contains(context) else { throw Refused(why: "It is loaded already.") }
        let origin = Self.origin(context.baseURL)
        guard !extensionContexts.contains(where: { Self.origin($0.baseURL) == origin }) else {
            throw Refused(why: "Another extension is loaded at the same address.")
        }
        guard quietly("loadExtensionContext:error:", context) else { throw Refused(why: "WebKit refused to load it.") }
    }

    /// False when it wasn't loaded here.
    @discardableResult
    func letGo(_ context: WKWebExtensionContext) -> Bool {
        extensionContexts.contains(context) && quietly("unloadExtensionContext:error:", context)
    }

    private static func origin(_ url: URL) -> String { "\(url.scheme ?? "")://\(url.host() ?? "")".lowercased() }

    private func quietly(_ name: String, _ context: WKWebExtensionContext) -> Bool {
        typealias Ask = @convention(c) (AnyObject, Selector, AnyObject, UnsafeMutableRawPointer?) -> Bool
        let selector = NSSelectorFromString(name)
        return unsafeBitCast(method(for: selector), to: Ask.self)(self, selector, context, nil)
    }
}

// MARK: - adapters

/// A weak hold on an NSView, for the anchors.
final class WeakView {
    weak var view: NSView?
    init(_ view: NSView) { self.view = view }
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    weak var tab: Tab?
    unowned let owner: Extensions
    private weak var lastWindow: ExtensionWindow?
    /// Made for a page outside the row (Extensions.openedAside).
    var aside = false
    /// Being closed: still in the window it was last in, for onRemoved to name.
    var closing = false
    /// Told of in a window at some time: over a row, or in a small window.
    var hadWindow = false

    init(tab: Tab, owner: Extensions) {
        self.tab = tab
        self.owner = owner
    }

    /// The window this tab is in.
    private var browser: Browser? { tab.flatMap(owner.browser(of:)) }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        // A small window's has that one. A peek and an agent's page have
        // the window they are in front of, and none while they aren't.
        if aside {
            guard let window = owner.littleWindow(of: tab) ?? owner.windowInFront(of: tab).map(owner.window(of:)) else {
                return closing ? lastWindow : nil
            }
            lastWindow = window
            return window
        }
        // WebKit asks a closed tab for its window after it has left the row,
        // and with none, onRemoved said window -1 and the shim dropped it.
        if let browser { lastWindow = owner.window(of: browser) }
        return lastWindow
    }

    func indexInWindow(for context: WKWebExtensionContext) -> Int {
        if aside, owner.littleWindow(of: tab) != nil { return 0 }
        guard let tab, let browser = aside ? owner.windowInFront(of: tab) : browser else { return NSNotFound }
        return owner.visibleIndex(of: tab, in: browser, for: context)
    }

    /// A tab showing another extension's page gives an extension nothing of
    /// it: no view to run a script in, no address, no picture — whatever it
    /// was granted (see Extensions.reachesExtensions).
    private func sealed(_ context: WKWebExtensionContext) -> Bool {
        hidden(context) || Extensions.othersPage(tab?.built?.url, for: context) || Extensions.othersPage(tab?.address, for: context)
    }

    /// A private tab, to an extension not let into private tabs: blank, title
    /// included, and refused anything done to it. WebKit takes a tab's
    /// privacy from its window, and here a window holds both kinds.
    private func hidden(_ context: WKWebExtensionContext) -> Bool {
        tab?.shy == true && !context.hasAccessToPrivateData
    }

    private func checkAccess(_ context: WKWebExtensionContext) throws {
        guard !hidden(context) else {
            throw NSError(domain: "Search", code: 1, userInfo: [NSLocalizedDescriptionKey: "No tab with that id."])
        }
    }

    func webView(for context: WKWebExtensionContext) -> WKWebView? { sealed(context) ? nil : tab?.built }
    func title(for context: WKWebExtensionContext) -> String? { hidden(context) ? nil : tab?.title }
    func url(for context: WKWebExtensionContext) -> URL? { sealed(context) ? nil : tab?.address }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(tab?.loading ?? false) }
    func isSelected(for context: WKWebExtensionContext) -> Bool {
        if aside { return owner.littleWindow(of: tab) != nil || owner.windowInFront(of: tab) != nil }
        guard let browser else { return false }
        if let over = owner.broughtForward(in: browser), owner.seen(over, for: context) { return over === tab }
        return tab?.id == browser.activeID
    }
    func isPinned(for context: WKWebExtensionContext) -> Bool { tab?.pin != nil }
    func isPlayingAudio(for context: WKWebExtensionContext) -> Bool { tab?.noisy ?? false }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { Double(tab?.built?.pageZoom ?? 1) }
    func size(for context: WKWebExtensionContext) -> CGSize { tab?.built?.bounds.size ?? .zero }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { !hidden(context) }

    func setPinned(_ pinned: Bool, for context: WKWebExtensionContext) async throws {
        try checkAccess(context)
        guard let tab, let browser else { return }
        if pinned, tab.pin == nil { browser.pin(tab) }
        if !pinned, tab.pin != nil { browser.unpin(tab) }
    }

    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext) async throws {
        try checkAccess(context)
        tab?.magnify(to: CGFloat(zoomFactor))
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws {
        try checkAccess(context)
        guard let tab else { return }
        try Extensions.mayOpen(url)
        // A website's tab sent to one of an extension's own pages — 1Password
        // does, once a sign-in in its tab has added the account. The page
        // can only be served to a view built from that extension's
        // configuration, so the tab is swapped for one that is, as an
        // extension's page sent to a website is (see Browser.replace).
        let url = Extensions.current(url)
        let here = tab.built?.url ?? tab.address
        if url.scheme == Extensions.scheme, here?.scheme != Extensions.scheme || here?.host != url.host, let browser {
            browser.replace(tab, going: url)
            return
        }
        tab.go(to: url)
    }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws { try checkAccess(context); tab?.reload(fromOrigin: fromOrigin) }
    func goBack(for context: WKWebExtensionContext) async throws { try checkAccess(context); tab?.back() }
    func goForward(for context: WKWebExtensionContext) async throws { try checkAccess(context); tab?.forward() }

    func activate(for context: WKWebExtensionContext) async throws {
        try checkAccess(context)
        guard let tab, let browser else { return }
        browser.activateForExtension(tab)
    }

    func close(for context: WKWebExtensionContext) async throws {
        try checkAccess(context)
        guard let tab else { return }
        if aside { return owner.closeAside(tab) }
        browser?.close(tab, by: nil)
    }

    func takeSnapshot(using configuration: WKSnapshotConfiguration, for context: WKWebExtensionContext) async throws -> NSImage? {
        guard let web = tab?.built, !sealed(context) else { return nil }
        return try await web.takeSnapshot(configuration: configuration)
    }
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    unowned let owner: Extensions
    /// The window's browser (see Windows.swift); none for a small window.
    weak var browser: Browser?
    /// The small window this is (see Extensions.openedInSmallWindow).
    private(set) weak var little: LittleWindow?
    init(owner: Extensions, browser: Browser) {
        self.owner = owner
        self.browser = browser
    }

    init(owner: Extensions, little: LittleWindow) {
        self.owner = owner
        self.little = little
    }

    private var nsWindow: NSWindow? { little?.window ?? browser?.window }

    /// A small window's page, until it is in a row (kept, a moment before
    /// the window goes).
    private func littlePage(for context: WKWebExtensionContext) -> ExtensionTab? {
        guard let tab = little?.tab, owner.littleWindow(of: tab) === self, owner.seen(tab, for: context),
              owner.browser(of: tab) == nil else { return nil }
        return owner.adapter(for: tab)
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        guard let browser else { return littlePage(for: context).map { [$0] } ?? [] }
        return owner.visibleAdapters(of: browser, for: context)
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? {
        browser.flatMap { owner.activeAdapter(of: $0, for: context) } ?? littlePage(for: context)
    }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType {
        browser?.isPopup == true || little != nil ? .popup : .normal
    }
    /// A window here holds private tabs and others, and WebKit would take
    /// this answer for all of them. The shim marks the private ones instead
    /// (`privacy` in ExtensionShims), until WebKit can be told per tab. A
    /// website's pop-up window or a small one holds one page, so it can say.
    func isPrivate(for context: WKWebExtensionContext) -> Bool {
        little?.tab.shy ?? (browser?.websitePopup == true && browser?.active?.shy == true)
    }

    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        guard let window = nsWindow else { return .normal }
        if window.isMiniaturized { return .minimized }
        if window.styleMask.contains(.fullScreen) { return .fullscreen }
        return window.isZoomed ? .maximized : .normal
    }

    func frame(for context: WKWebExtensionContext) -> CGRect { nsWindow?.frame ?? .null }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { nsWindow?.screen?.frame ?? NSScreen.main?.frame ?? .null }

    func focus(for context: WKWebExtensionContext) async throws {
        if let little { return little.front() }
        guard let browser else { return }
        Browsers.show(browser)
    }

    /// windows.remove.
    func close(for context: WKWebExtensionContext) async throws {
        guard context.hasAccessToPrivateData || browser?.tabs.contains(where: { $0.shy }) != true, little?.tab.shy != true else {
            throw NSError(domain: "Search", code: 1, userInfo: [NSLocalizedDescriptionKey: "The window contains private tabs this extension cannot access."])
        }
        nsWindow?.performClose(nil)
    }

    /// windows.update with a position or size; unset parts come as NaN and
    /// stay as they are, and the window never goes below its smallest size.
    func setFrame(_ frame: CGRect, for context: WKWebExtensionContext) async throws {
        guard let window = nsWindow else { return }
        let now = window.frame
        func or(_ value: CGFloat, _ current: CGFloat) -> CGFloat { value.isFinite ? value : current }
        let size = NSSize(width: max(window.minSize.width, or(frame.size.width, now.width)),
                          height: max(window.minSize.height, or(frame.size.height, now.height)))
        let origin = NSPoint(x: or(frame.origin.x, now.origin.x), y: or(frame.origin.y, now.origin.y))
        window.setFrame(Extensions.onScreen(NSRect(origin: origin, size: size)), display: true, animate: false)
    }
}

// MARK: - the buttons in the row

/// The extensions, behind one puzzle button — a list to press them from,
/// pin them out of, reload or remove them. The pinned ones also sit in the
/// row beside it, the way Chrome does it. Nothing at all below macOS 15.4.
/// With nothing installed the puzzle is there all the same: it was the only
/// way in but Settings, and showed only once there was something to find.
/// Its list then says where extensions come from.
struct ExtensionSlot: View {
    var browser: Browser? = nil
    /// The side the list opens toward: down from the top row, out to the
    /// right from the sidebar.
    var edge: Edge = .bottom
    /// How many pinned ones the row has room for; the rest are only in the
    /// list. Nil: all of them.
    var room: Int? = nil
    /// The puzzle with the list; Settings can hide it, leaving the pinned
    /// extensions' buttons (idea 426).
    var puzzle = true
    /// Before the pinned ones rather than after: in an address's row, where
    /// it waits for the pointer and the pinned ones keep the far end
    /// (Wakes), so nothing moves as it comes and goes.
    var puzzleFirst = false
    /// Whether this is the copy in sight. With Buttons at the top on, the
    /// column draws its row of doors twice, up top and at the foot, and
    /// hides the one not in use (see FetchDoor.live).
    var live = true
    /// One above the other, in the column of icons, the puzzle last: the
    /// pinned ones stay in sight there too (#1045).
    var vertical = false

    var body: some View {
        if #available(macOS 15.4, *) {
            ExtensionButtons(browser: browser, extensions: Extensions.of(browser?.profileID ?? Profile.personalID), edge: edge, room: room, puzzle: puzzle,
                             puzzleFirst: puzzleFirst, live: live, vertical: vertical)
        }
    }

    static let step: CGFloat = 26 + 2

    static func cells(_ count: Int, vertical: Bool = false) -> [CGRect] {
        (0..<count).map {
            CGRect(x: vertical ? 0 : CGFloat($0) * step, y: vertical ? CGFloat($0) * step : 0, width: 26, height: 26)
        }
    }
}

/// The pinned extensions and the puzzle at the address in the column, as
/// Arc has them, rather than at the column's foot: the foot keeps only
/// Bookmarks, the spaces and Downloads. Beside the address, inside its
/// field, while they leave the address room to be read; the pinned ones in
/// rows under it when they don't, each row filling the line. The puzzle
/// stays beside the address either way: it is the way to the list.
struct ExtensionsAtAddress: View {
    var browser: Browser?
    /// The address field's width.
    let width: CGFloat
    /// The copy inside the field; else the rows under it.
    let beside: Bool
    var puzzle = true
    /// See ExtensionSlot.live.
    var live = true

    var body: some View {
        if #available(macOS 15.4, *) {
            Placed(browser: browser, extensions: Extensions.of(browser?.profileID ?? Profile.personalID), width: width, beside: beside, puzzle: puzzle, live: live)
        }
    }

    /// The site controls' button, first in the column's top row where there
    /// is no address to have it (SideBar.extensionsPlace): the room it
    /// takes there. In the field it is part of addressRoom.
    static let site = 1

    static let height: CGFloat = 28
    static let gap: CGFloat = 8
    /// The narrowest a button in the rows is: an icon and air either side.
    static let narrowest: CGFloat = 40
    static let most = 5
    /// 96 points of address text, its padding, the gaps between its parts
    /// and the site card's button, whose room is kept whether it shows or not.
    static let addressRoom: CGFloat = 96 + 10 + 4 + 3 * 6 + 22

    /// How many buttons the field has room for beside the address.
    static func beside(width: CGFloat) -> Int {
        max(0, Int(((width - addressRoom + ExtensionSlot.step - 26) / ExtensionSlot.step).rounded(.down)))
    }

    /// Whether `pinned` extensions go beside the address with the puzzle,
    /// rather than in rows under it. The puzzle stays beside it at any
    /// width.
    static func fits(_ pinned: Int, puzzle: Bool, width: CGFloat) -> Bool {
        pinned == 0 || pinned + (puzzle ? 1 : 0) <= beside(width: width)
    }

    /// The rows under the address: as few as five to a row allow, evened
    /// out, each filling the field's width, none narrower than `narrowest`.
    static func cells(_ count: Int, width: CGFloat) -> [CGRect] {
        let fits = min(most, max(1, Int(((width + gap) / (narrowest + gap)).rounded(.down))))
        return SideBar.pinRows(count, most: fits).enumerated().flatMap { row, n in
            let cell = (width - CGFloat(n - 1) * gap) / CGFloat(n)
            return (0..<n).map { CGRect(x: CGFloat($0) * (cell + gap), y: CGFloat(row) * (height + gap), width: cell, height: height) }
        }
    }

    @available(macOS 15.4, *)
    private struct Placed: View {
        var browser: Browser?
        @ObservedObject var extensions: Extensions
        let width: CGFloat
        let beside: Bool
        let puzzle: Bool
        let live: Bool

        var body: some View {
            let pinned = extensions.pinnedButtons
            let fit = ExtensionsAtAddress.fits(pinned.count, puzzle: puzzle, width: width)
            if beside {
                // Down from the top of the column, the list and the popups
                // hang under their button.
                ExtensionButtons(browser: browser, extensions: extensions, edge: .bottom,
                                 room: fit ? nil : 0, puzzle: puzzle, puzzleFirst: true, live: live)
            } else if !fit, !pinned.isEmpty {
                ExtensionButtons.PinnedExtensions(browser: browser, extensions: extensions, buttons: pinned,
                                                  cells: ExtensionsAtAddress.cells(pinned.count, width: width), plated: true)
                    .padding(.bottom, ExtensionsAtAddress.gap)
            } else {
                Color.clear.frame(height: 0)
            }
        }
    }
}

/// Whether one copy of a window's puzzle has its list open. The window's
/// flag (Extensions.menuOwner) says that its list is open; only the copy
/// in sight holds it. Both copies of the doors' row were bound to the flag
/// alone: both hung a popover, and the hidden one, closed by SwiftUI as it
/// stood at no size, let go of the flag and closed the list the person had
/// just opened (idea 1021).
enum PuzzleList {
    /// This copy's list is showing.
    static func open(owner: ObjectIdentifier?, key: ObjectIdentifier, live: Bool) -> Bool {
        live && owner == key
    }
    /// The flag after a press on this copy: only the copy in sight opens
    /// or closes it.
    static func pressed(owner: ObjectIdentifier?, key: ObjectIdentifier, live: Bool) -> ObjectIdentifier? {
        guard live else { return owner }
        return owner == key ? nil : key
    }
    /// The flag after this copy's popover closed on its own (a click
    /// outside it): let go only if the list was this copy's to show.
    static func closed(owner: ObjectIdentifier?, key: ObjectIdentifier, live: Bool) -> ObjectIdentifier? {
        open(owner: owner, key: key, live: live) ? nil : owner
    }
}

@available(macOS 15.4, *)
private struct ExtensionButtons: View {
    var browser: Browser?
    @ObservedObject var extensions: Extensions
    let edge: Edge
    var room: Int?
    var puzzle = true
    var puzzleFirst = false
    var live = true
    var vertical = false
    /// In an address's row: whether it is awake (Wakes). Nil elsewhere.
    @Environment(\.addressAwake) private var awake
    @Environment(\.devMarkSlot) private var devMark
    @FocusState private var focused: Bool

    var body: some View {
        do {
            let stack = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
            stack {
                let pinned = Array(extensions.pinnedButtons.prefix(room ?? .max))
                if puzzleFirst { puzzleDoor }
                if !pinned.isEmpty {
                    PinnedExtensions(browser: browser, extensions: extensions, buttons: pinned,
                                     cells: ExtensionSlot.cells(pinned.count, vertical: vertical))
                        .drawnAtRest(true)
                }
                if !puzzleFirst { puzzleDoor }
            }
        }
    }

    /// The puzzle. In an address's row it waits for the pointer, its room
    /// kept, and stays while its list is up or it has the keyboard's
    /// focus; hidden, VoiceOver still finds it.
    @ViewBuilder private var puzzleDoor: some View {
        do {
            let key = Extensions.menuKey(browser)
            let listed = PuzzleList.open(owner: extensions.menuOwner, key: key, live: live)
            let shown = awake != false || listed || focused
            Door(icon: "puzzlepiece.extension", on: listed,
                 help: "Extensions", nudge: 1) {
                extensions.menuOwner = PuzzleList.pressed(owner: extensions.menuOwner, key: key, live: live)
            }
            .focused($focused)
            .opacity(shown ? 1 : 0)
            // The dev mark in its room while it is away (DevMarkSlot).
            .background { if devMark == .puzzle, puzzle { DevMark().opacity(shown ? 0 : 1) } }
            .animation(Motion.quick, value: shown)
            .preference(key: PuzzleListed.self, value: listed)
            .background(Anchor(id: Extensions.menuAnchor, browser: browser))
            // This window's list, from the copy in sight only: closing,
            // it lets go of the flag only if the list was its own.
            .popover(isPresented: Binding(get: { PuzzleList.open(owner: extensions.menuOwner, key: key, live: live) },
                                          set: { if !$0 { extensions.menuOwner = PuzzleList.closed(owner: extensions.menuOwner, key: key, live: live) } }),
                     hangingFrom: edge) {
                ExtensionMenu(browser: browser, extensions: extensions)
                    // A popover on its own ground, whatever its button is on.
                    .environment(\.greys, .white)
            }
            // Hidden, it stays as a point to hang the list and popups
            // from: an extension's own key still opens them.
            .opacity(puzzle ? 1 : 0)
            .frame(width: puzzle || vertical ? nil : 0, height: puzzle || !vertical ? nil : 0)
            .allowsHitTesting(puzzle)
            .drawnAtRest(puzzle && (shown || devMark == .puzzle))
        }
    }

    /// The pinned ones, each carried along to another place: in a row
    /// beside the puzzle, or in the rows under the address, on tiles.
    struct PinnedExtensions: View {
        var browser: Browser?
        @ObservedObject var extensions: Extensions
        let buttons: [Extensions.Button]
        let cells: [CGRect]
        var plated = false

        var body: some View {
            PinGrid(cells: cells) {
                ForEach(Array(buttons.enumerated()), id: \.element.id) { index, button in
                    let size = cells.indices.contains(index) ? cells[index].size : CGSize(width: 26, height: 26)
                    ActionButton(button: button, size: size, plated: plated) { extensions.press(button.id, in: browser) }
                        .background(Anchor(id: button.id, browser: browser))
                        .contextMenu { ExtensionActions(id: button.id, name: button.name, browser: browser, extensions: extensions) }
                        .modifier(PinCarried(index: index, cells: cells, button: true) { extensions.movePinned(button.id, to: $0) })
                }
            }
            .coordinateSpace(name: "pins")
        }
    }

    private struct ActionButton: View {
        let button: Extensions.Button
        var size = CGSize(width: 26, height: 26)
        /// On a tile of its own, as a pinned tab's square is: in the rows
        /// under the address, where a bare icon would float in its cell.
        var plated = false
        let press: () -> Void
        @Environment(\.greys) private var greys
        @State private var hovering = false

        private var corner: CGFloat { plated ? 10 : 8 }
        private var ground: Color {
            plated ? (hovering ? greys.pinLive : greys.tile) : hovering ? greys.hover : .clear
        }

        var body: some View {
            SwiftUI.Button(action: press) {
                ExtensionIcon(button: button, size: 15)
                    .frame(width: size.width, height: size.height)
                    .background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(ground))
                    .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            }
            .buttonStyle(Gives(to: plated ? 0.94 : 0.88))
            .onHover { hovering = $0 }
            .hoverGround(hovering)
            .help(button.label)
        }
    }

    /// A real view under the button, so the popup has something to hang from.
    private struct Anchor: NSViewRepresentable {
        let id: String
        var browser: Browser?
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            if let target = browser ?? Extensions.front.browser {
                Extensions.of(target.profileID).registerAnchor(view, for: id, in: target)
            }
            return view
        }
        // The outgoing layout can still update during a transition. It must
        // not replace the new layout's anchor with a view about to disappear.
        func updateNSView(_ view: NSView, context: Context) {}
    }
}

/// An extension's icon with its badge in the corner.
@available(macOS 15.4, *)
private struct ExtensionIcon: View {
    let button: Extensions.Button
    let size: CGFloat

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let icon = button.icon {
                    Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size)
                } else {
                    // Its initial, rather than a puzzle piece that would
                    // pass for the button the list opens from.
                    Text(button.name.first.map { String($0).uppercased() } ?? "?")
                        .font(.system(size: size * 0.62, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: size, height: size)
                        .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Palette.wash))
                }
            }
            .frame(width: size + 4, height: size + 4)
            .opacity(button.enabled ? 1 : 0.4)
            if !button.badge.isEmpty {
                Text(button.badge)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(Palette.ground)
                    .padding(.horizontal, 3)
                    .frame(minWidth: 12, minHeight: 11)
                    .background(Palette.ink, in: Capsule())
                    .fixedSize()
                    .offset(x: 5, y: 3)
            }
        }
    }
}

/// What a right-click on an extension offers, in the row and in the list.
@available(macOS 15.4, *)
struct ExtensionActions: View {
    let id: String
    let name: String
    var browser: Browser? = nil
    let extensions: Extensions

    var body: some View {
        let pinned = extensions.installed.first { $0.id == id }?.pinned ?? false
        SwiftUI.Button(pinned ? "Unpin" : "Pin to Toolbar") { extensions.setPinned(id, !pinned) }
        if extensions.contexts[id]?.optionsPageURL != nil {
            SwiftUI.Button("Options…") { extensions.openOptions(id) }
        }
        SwiftUI.Button("Reload") { extensions.reload(id) }
        sites
        Divider()
        SwiftUI.Button("Remove “\(name)”…") { ExtensionActions.confirmRemove(id, name: name, extensions) }
    }

    /// Where it runs, from where you are: once here, always here, and the
    /// three choices of Settings › Extensions.
    @ViewBuilder
    private var sites: some View {
        if let context = extensions.contexts[id], Extensions.asksForSites(context) {
            let access = extensions.siteAccess(id)
            let target = browser ?? extensions.browser
            let here = SiteAccess.site(of: target?.active?.address)
            Divider()
            if let here, access.restricted {
                if !extensions.runsHere(id, in: target) {
                    SwiftUI.Button("Run on This Site") { extensions.runHere(id, in: target) }
                }
                Toggle("Always on \(here)", isOn: Binding(
                    get: { access.covers(here) },
                    set: { extensions.setSiteAccess(id, $0 ? access.adding(here) : access.removing(here)) }
                ))
            }
            Picker("Runs On", selection: Binding(
                get: { access.mode },
                set: { extensions.setSiteAccess(id, SiteAccess(mode: $0, hosts: access.hosts)) }
            )) {
                ForEach(SiteAccess.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
        }
    }

    static func confirmRemove(_ id: String, name: String, _ extensions: Extensions) {
        let question = Question("Remove “\(name)”?", detail: "Its settings and data go with it.", confirm: "Remove", destructive: true)
        if question.run() { extensions.remove(id) }
    }
}

/// The list, drawn off screen — for the bench, which can't keep a popover
/// open in a browser that isn't in front.
@available(macOS 15.4, *)
@MainActor
func extensionMenuPicture() -> NSBitmapImageRep? {
    let host = NSHostingView(rootView: ExtensionMenu(extensions: .shared))
    host.frame = NSRect(origin: .zero, size: host.fittingSize)
    let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSApp.effectiveAppearance
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    guard let picture = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
    host.cacheDisplay(in: host.bounds, to: picture)
    return picture
}

/// The list behind the puzzle button: every installed extension — a pin
/// for each that is running, a switch for each that is off or couldn't
/// start — and the way to Settings.
@available(macOS 15.4, *)
private struct ExtensionMenu: View {
    var browser: Browser? = nil
    @ObservedObject var extensions: Extensions

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            let listed = extensions.listed
            if listed.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No extensions yet")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                    Text("Find one in the Chrome Web Store and press Add to Lun on its page.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(width: 240, alignment: .leading)
            } else {
                ScrollView {
                    VStack(spacing: 1) {
                        ForEach(listed) { line in
                            Row(button: line.button, standing: line.standing, browser: browser, extensions: extensions)
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider().overlay(Palette.hairline)
            VStack(spacing: 1) {
                Foot("storefront", "Chrome Web Store…") {
                    extensions.menuOpen = false
                    (browser ?? extensions.browser)?.open(Browser.webStore, foreground: true)
                }
                Foot("folder", "Load Unpacked…") {
                    extensions.menuOpen = false
                    DispatchQueue.main.async { extensions.installFolder() }
                }
                Foot("gearshape", "Manage Extensions…") {
                    extensions.menuOpen = false
                    (browser ?? extensions.browser)?.showExtensions()
                }
            }
            .padding(6)
        }
        .frame(width: 280)
        .popoverGround()
    }

    private struct Row: View {
        let button: Extensions.Button
        var standing = Extensions.Standing.button
        var browser: Browser? = nil
        @ObservedObject var extensions: Extensions
        @State private var hovering = false

        var body: some View {
            let pressable = standing == .button
            HStack(spacing: 9) {
                ExtensionIcon(button: button, size: 16)
                Text(button.name)
                    .font(.system(size: 12.5))
                    .foregroundStyle(button.enabled ? Palette.ink : Palette.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hovering, extensions.installed.first(where: { $0.id == button.id })?.source != nil {
                    Tool(symbol: "arrow.clockwise", help: "Reload from its folder") { extensions.reload(button.id) }
                }
                if pressable {
                    if hovering || button.pinned {
                        Tool(symbol: button.pinned ? "pin.fill" : "pin", help: button.pinned ? "Unpin" : "Pin to toolbar", on: button.pinned) {
                            extensions.setPinned(button.id, !button.pinned)
                        }
                    }
                } else {
                    // Nothing to press or pin: what it has is whether it is
                    // on, and that is said and changed here.
                    if case .stopped(.some) = standing {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.unsafe)
                            .accessibilityLabel("Couldn’t start")
                    }
                    Switch(on: Binding(get: { standing != .off }, set: { extensions.setEnabled(button.id, $0) }))
                        .accessibilityLabel(button.name)
                        .padding(.trailing, 5)
                }
            }
            .padding(.leading, 8)
            .padding(.trailing, 4)
            .frame(height: 30)
            // Only a line that can be pressed lights up as one.
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering && pressable ? Palette.wash : .clear))
            .contentShape(Rectangle())
            // A line with nothing to press doesn't give either.
            .pressed(to: pressable ? 0.98 : 1) {
                guard pressable else { return }
                // The list goes first; the popup, if there is one, then
                // hangs from the puzzle button it came out of.
                extensions.menuOpen = false
                let id = button.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { extensions.press(id, in: browser) }
            }
            .hovers($hovering)
            .accessibilityAddTraits(pressable ? .isButton : [])
            .help(pressable ? button.label : standing.says(button.name))
            .contextMenu { ExtensionActions(id: button.id, name: button.name, browser: browser, extensions: extensions) }
        }
    }

    /// A small icon button at the end of a row.
    private struct Tool: View {
        let symbol: String
        let help: String
        var on = false
        let act: () -> Void

        var body: some View {
            IconButton(symbol, label: help, glyph: 10.5, size: 22, wash: Palette.hover, on: on, action: act)
        }
    }

    private struct Foot: View {
        let symbol: String
        let title: String
        let act: () -> Void
        @State private var hovering = false

        init(_ symbol: String, _ title: String, act: @escaping () -> Void) {
            self.symbol = symbol
            self.title = title
            self.act = act
        }

        // A button, as each of a popover's rows is now: the keyboard and
        // VoiceOver can press it, and it gives under the press.
        var body: some View {
            SwiftUI.Button(action: act) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Palette.muted).frame(width: 14)
                    Text(title).font(.system(size: 12.5)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Palette.wash : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.98))
            .hovers($hovering)
        }
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}

/// A page nobody sees, loaded for one job.
@MainActor
private final class HiddenPage: NSObject, WKNavigationDelegate {
    let web: WKWebView
    private var loaded: CheckedContinuation<Bool, Never>?

    init(_ configuration: WKWebViewConfiguration) {
        Store.network()
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        web.navigationDelegate = self
    }

    /// Whether an empty page at `base` loaded within `limit` seconds.
    func loadBlank(at base: URL, within limit: TimeInterval = 10) async -> Bool {
        await withCheckedContinuation { done in
            loaded = done
            web.loadHTMLString("<!doctype html>", baseURL: base)
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in
                MainActor.assumeIsolated { self?.finish(false) }
            }
        }
    }

    private func finish(_ ok: Bool) {
        loaded?.resume(returning: ok)
        loaded = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
}
