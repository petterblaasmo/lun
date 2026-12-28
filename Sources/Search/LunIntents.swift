import AppIntents
import AppKit

// Lun in Shortcuts and Spotlight: five things a person already does in Lun,
// as actions macOS can run. Each one calls what the menu, the address field
// or a link from another app calls, and nothing of its own.
//
// macOS finds them without starting Lun, in Metadata.appintents in the app's
// Resources, which scripts/app-intents.sh writes from what the compiler read
// here. Two things follow. What it reads has to be written out: a title or a
// phrase put together while running isn't seen. And the names of these types
// are what a person's own shortcut keeps: one renamed is an action gone from
// it.
//
// What leaves Lun: the names of the spaces go to macOS, which lists them in
// Spotlight and Shortcuts. A private window has no space of its own to list,
// and nothing here reads one.

// MARK: - spaces

/// A space, as Shortcuts and Spotlight list it.
struct SpaceEntity: AppEntity, Equatable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Space"
    static let defaultQuery = SpaceQuery()

    let id: UUID
    let name: String
    let symbol: String
    /// The profile it is in, said only when there is more than one.
    let profile: String?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: profile.map { "\($0)" }, image: .init(systemName: symbol))
    }

    /// Every profile's spaces, in the Spaces menu's order; none while spaces
    /// are off.
    static func offered(_ rows: [LinkChooser.Row], on: Bool) -> [SpaceEntity] {
        guard on else { return [] }
        let several = Set(rows.map(\.profile)).count > 1
        return rows.map { SpaceEntity(id: $0.space, name: $0.name, symbol: $0.symbol, profile: several ? $0.profile : nil) }
    }

    /// The ones a name given as text means, from a shortcut's own words: the
    /// space called that, or else those with it in their name.
    static func named(_ words: String, among spaces: [SpaceEntity]) -> [SpaceEntity] {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return spaces }
        let exact = spaces.filter { $0.name.localizedCaseInsensitiveCompare(words) == .orderedSame }
        return exact.isEmpty ? spaces.filter { $0.name.localizedCaseInsensitiveContains(words) } : exact
    }

    @MainActor static var all: [SpaceEntity] { offered(LinkChooserPanel.allRows, on: Shared.prefs.usesSpaces) }
}

struct SpaceQuery: EntityStringQuery {
    func entities(for ids: [UUID]) async throws -> [SpaceEntity] {
        await SpaceEntity.all.filter { ids.contains($0.id) }
    }
    func entities(matching string: String) async throws -> [SpaceEntity] {
        await SpaceEntity.named(string, among: SpaceEntity.all)
    }
    func suggestedEntities() async throws -> [SpaceEntity] { await SpaceEntity.all }
}

// MARK: - the actions

struct OpenSpaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Space"
    static let description = IntentDescription("Goes to one of your spaces.")
    static let openAppWhenRun = true
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$space)") }

    @Parameter(title: "Space") var space: SpaceEntity

    @MainActor func perform() async throws -> some IntentResult {
        try await LunIntents.ready()
        guard let browser = Browsers.window(showing: space.id) else { throw LunIntents.Trouble.noSpace }
        LunIntents.front(browser)
        return .result()
    }
}

struct NewTabIntent: AppIntent {
    static let title: LocalizedStringResource = "New Tab"
    static let description = IntentDescription("Opens an address, or searches for words, in a new tab.")
    static let openAppWhenRun = true
    static var parameterSummary: some ParameterSummary { Summary("New tab with \(\.$words)") }

    @Parameter(title: "Address or Words") var words: String?

    @MainActor func perform() async throws -> some IntentResult {
        try await LunIntents.ready()
        LunIntents.front(LunIntents.newTab(words))
        return .result()
    }
}

struct NewPrivateWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "New Private Window"
    static let description = IntentDescription("Opens a window that keeps no history.")
    static let openAppWhenRun = true

    @MainActor func perform() async throws -> some IntentResult {
        try await LunIntents.ready()
        LunIntents.front(Browsers.newPrivateWindow())
        return .result()
    }
}

/// Not openAppWhenRun, which brings every window Lun has: the small one comes
/// alone over the app you are in, as it does for a link (Links.openLittle),
/// and needs no other window to be there first.
struct OpenInSmallWindowIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in Small Window"
    static let description = IntentDescription("Opens an address, or searches for words, in a small window.")
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$words) in a small window") }

    @Parameter(title: "Address or Words", requestValueDialog: "What do you want to open?") var words: String

    @MainActor func perform() async throws -> some IntentResult {
        guard let url = LunIntents.place(for: words, in: Browsers.frontBrowser) else { throw LunIntents.Trouble.nothing }
        Links.openLittle(url)
        return .result()
    }
}

struct SearchTabsIntent: AppIntent {
    static let title: LocalizedStringResource = "Search Tabs"
    static let description = IntentDescription("Shows Lun's tab search, and gives back the tabs it finds.")
    static let openAppWhenRun = true
    static var parameterSummary: some ParameterSummary { Summary("Search tabs for \(\.$words)") }

    @Parameter(title: "Words") var words: String?

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<[FoundTab]> {
        try await LunIntents.ready()
        let browser = Browsers.ensureWindow()
        let found = FoundTab.matching(words ?? "", in: browser)
        browser.summon()
        if let words, browser.summoning { browser.typed = words }
        LunIntents.front(browser)
        return .result(value: found)
    }
}

/// An open tab, for the next step of a shortcut: what it's called and where
/// its page is.
struct FoundTab: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Tab"

    @Property(title: "Title") var title: String
    @Property(title: "Address") var address: URL?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: address.map { "\(Address.pretty($0))" })
    }

    init() {}
    init(title: String, address: URL) {
        self.title = title
        self.address = address
    }

    /// The pages ⌘K lists for the same words, the one in front with them.
    /// Never a private tab, nor one an agent opened.
    @MainActor static func matching(_ words: String, in browser: Browser) -> [FoundTab] {
        guard !browser.isPrivate else { return [] }
        return browser.openPages(matching: words, front: true).compactMap { offer in
            guard let tab = browser.tabs.first(where: { $0.id == offer.tab }), !tab.shy, !tab.bench,
                  let address = open(offer.url) else { return nil }
            return FoundTab(title: tab.label, address: address)
        }
    }

    /// Without a name and password written into it, as AppleScript gets it
    /// (ScriptTab.url).
    static func open(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.user != nil || parts.password != nil
        else { return url }
        parts.user = nil
        parts.password = nil
        return parts.url
    }
}

// MARK: - without setting anything up

/// What Spotlight and Shortcuts list as soon as Lun is there.
struct LunShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenSpaceIntent(),
                    phrases: ["Open \(\.$space) in \(.applicationName)", "Open a space in \(.applicationName)"],
                    shortTitle: "Open Space", systemImageName: "square.grid.2x2")
        AppShortcut(intent: NewTabIntent(),
                    phrases: ["New tab in \(.applicationName)", "New \(.applicationName) tab"],
                    shortTitle: "New Tab", systemImageName: "plus")
        AppShortcut(intent: NewPrivateWindowIntent(),
                    phrases: ["New private window in \(.applicationName)", "New private \(.applicationName) window"],
                    shortTitle: "New Private Window", systemImageName: "hand.raised")
        AppShortcut(intent: OpenInSmallWindowIntent(),
                    phrases: ["Open in a small \(.applicationName) window"],
                    shortTitle: "Open in Small Window", systemImageName: "macwindow.on.rectangle")
        AppShortcut(intent: SearchTabsIntent(),
                    phrases: ["Search tabs in \(.applicationName)", "Search \(.applicationName) tabs"],
                    shortTitle: "Search Tabs", systemImageName: "magnifyingglass")
    }
}

// MARK: - what they share

@MainActor
enum LunIntents {
    /// What a shortcut says when it can't go on.
    enum Trouble: Error, CustomLocalizedStringResourceConvertible {
        case starting, noSpace, nothing

        nonisolated var localizedStringResource: LocalizedStringResource {
            switch self {
            case .starting: "Lun is still starting. Try again in a moment."
            case .noSpace: "That space isn't in Lun any more."
            case .nothing: "There is nothing to open."
            }
        }
    }

    /// An action can be what starts Lun, and comes before there is a window
    /// or a space to act on: it waits here, as a link does (Links.hand), until
    /// the launch is over and a window is on screen.
    static func ready() async throws {
        guard await wait(until: { Links.launched && Browsers.primary != nil }) else { throw Trouble.starting }
        await withCheckedContinuation { go in Links.onceShown { go.resume() } }
    }

    /// Looks again every 30 ms, as Links.onceShown does: ten seconds in all,
    /// for a Mac that has just started and is opening everything at once.
    static func wait(until there: @MainActor () -> Bool, looks: Int = 330, every pause: Duration = .milliseconds(30)) async -> Bool {
        for _ in 0..<looks {
            if there() { return true }
            try? await Task.sleep(for: pause)
        }
        return there()
    }

    /// Where words go, read as the address field reads them; nil for none.
    static func place(for words: String?, in browser: Browser) -> URL? {
        guard let words = words?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return nil }
        return browser.destination(for: words)
    }

    /// ⌘T with nothing to open; or else a tab where a link from another app
    /// would land, one of Lun's own pages in its own tab.
    static func newTab(_ words: String?) -> Browser {
        let browser = Browsers.ensureWindow()
        guard let url = place(for: words, in: browser) else {
            // Pressed again, ⌘T puts its field away: asked for here, it stays.
            if !browser.launching { browser.launch() }
            return browser
        }
        guard let page = InternalPage(url: url) else { return Links.land(url) }
        browser.show(page)
        return browser
    }

    /// The window it happened in, in front, Lun with it.
    static func front(_ browser: Browser) {
        Launcher.bringUp(browser)
        Links.comeForward(showing: browser)
    }

    // MARK: - the spaces' names, kept up to date

    /// Whether this copy tells macOS of its actions: a dev build has none to
    /// tell of (build.sh), and a test world says nothing outside itself.
    static let told = !Store.testing && Bundle.main.url(forResource: "Metadata", withExtension: "appintents") != nil
    private static var names: [SpaceEntity]?
    private static var watching: Any?

    /// Spotlight lists "Open Work in Lun" from the spaces macOS was last told
    /// of, so it is told when they change; and once a while after launch, when
    /// nobody waits for it, for a Mac that hasn't heard of this Lun yet.
    static func start() {
        if Store.testing, let words = ProcessInfo.processInfo.environment["SEARCH_INTENT"] { benchEarly(words) }
        guard told else { return }
        watching = NotificationCenter.default.addObserver(forName: Spaces.changed, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { tell() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { tell() }
    }

    private static func tell() {
        // A space's colour changes the list too, and is nothing to tell.
        let now = SpaceEntity.all
        guard now != names else { return }
        names = now
        LunShortcuts.updateAppShortcutParameters()
    }
}

// MARK: - for the bench

extension LunIntents {
    /// Whether there was a window yet when the action a test run was started
    /// with came (SEARCH_INTENT), and what became of it.
    private static var early: [String: Any] = [:]

    /// New Tab handed over while Lun starts, where macOS would run it.
    private static func benchEarly(_ words: String) {
        early = ["window": Browsers.primary != nil, "launched": Links.launched, "done": false]
        Task { @MainActor in
            let intent = NewTabIntent()
            intent.words = words
            do { _ = try await intent.perform(); early["done"] = true } catch { early["error"] = said(error) }
        }
    }

    private static func said(_ error: Error) -> String {
        (error as? Trouble).map { String(localized: $0.localizedStringResource) } ?? error.localizedDescription
    }

    /// One of the actions run as macOS runs it, its perform() and nothing
    /// around it, and how Lun stands after. "space": a space by name, "gone"
    /// for one there isn't. "types": which of these mangled names, as
    /// Metadata.appintents has them, are types in this very binary.
    static func bench(_ request: [String: Any], _ answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { answer(["error": "intent only works on a --test run"]); return }
        let words = request["words"] as? String
        Task { @MainActor in
            var out: [String: Any] = [:]
            do {
                switch request["name"] as? String {
                case "space":
                    let wanted = request["space"] as? String ?? ""
                    let intent = OpenSpaceIntent()
                    intent.space = try await SpaceQuery().entities(matching: wanted).first
                        ?? SpaceEntity(id: UUID(), name: wanted, symbol: "house", profile: nil)
                    _ = try await intent.perform()
                case "tab":
                    let intent = NewTabIntent()
                    intent.words = words
                    _ = try await intent.perform()
                case "private": _ = try await NewPrivateWindowIntent().perform()
                case "small":
                    let intent = OpenInSmallWindowIntent()
                    intent.words = words ?? ""
                    _ = try await intent.perform()
                case "search":
                    let intent = SearchTabsIntent()
                    intent.words = words
                    out["found"] = try await intent.perform().value?.map { [$0.title, $0.address?.absoluteString ?? ""] } ?? []
                default: break
                }
            } catch { out["said"] = said(error) }
            try? await Task.sleep(for: .milliseconds(400))
            let front = Browsers.front
            out["spaces"] = SpaceEntity.all.map { [$0.name, $0.symbol, $0.profile ?? ""] }
            out["types"] = (request["types"] as? [String] ?? []).filter { _typeByName($0) != nil }
            out["windows"] = Browsers.all.count
            out["private"] = front?.isPrivate ?? false
            out["space"] = front?.space.name ?? ""
            out["active"] = front?.active?.address?.absoluteString ?? ""
            out["tabs"] = front?.tabs.count ?? 0
            out["launching"] = front?.launching ?? false
            out["searching"] = front?.summoning ?? false
            out["typed"] = front?.typed ?? ""
            out["small"] = LittleWindow.all.map { $0.tab.address?.absoluteString ?? "" }
            out["early"] = early
            out["told"] = told
            answer(out)
        }
    }
}
