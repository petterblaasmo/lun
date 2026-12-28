import LunIcon
import Security
import SwiftUI
import WebKit

// Everything there is to set, in one observable place.
//
// Each of these is a line in the settings file and nothing more; the object
// exists so that a panel can bind to them and the rest of the window can
// redraw when one changes. Defaults are chosen so that a browser nobody has
// configured behaves the way it always did.

/// What a tab wears beside its title, and what a pinned one is reduced to: a
/// letter, or the site's own icon.
enum Glyph: String, CaseIterable, Identifiable {
    case letters, icons

    /// What a tab wears until it is chosen: the site's icon. A site without
    /// an icon still shows its letter (Mark). Outside a test run it is what
    /// every tab wears: the row that chose is gone (RetiredSettings).
    static let standard: Glyph = .icons

    var id: String { rawValue }

    var title: String {
        switch self {
        case .letters: return "Letters"
        case .icons: return "Site icons"
        }
    }
}

/// Peek uses modified left clicks, leaving plain clicks and Control-click alone.
enum PeekClick: String, CaseIterable {
    case shift, optionShift, optionCommand

    var title: String {
        switch self {
        case .shift: return "Shift-click"
        case .optionShift: return "Option-Shift-click"
        case .optionCommand: return "Option-Command-click"
        }
    }

    var flags: NSEvent.ModifierFlags {
        switch self {
        case .shift: return .shift
        case .optionShift: return [.option, .shift]
        case .optionCommand: return [.option, .command]
        }
    }
}

/// How long a tab you aren't keeping stays open once you leave it (see
/// Closing.swift): never, or one of Arc's four choices, counted in hours.
enum TabLife: Int, CaseIterable, Identifiable {
    case never = 0, halfDay = 12, day = 24, week = 168, month = 720

    var id: Int { rawValue }

    /// Settings' choices: Never, 12 hours, a day or a week. A month stays
    /// for whoever chose it, so no tab closes sooner than it would have.
    static func offered(keeping chosen: TabLife) -> [TabLife] {
        allCases.filter { $0 != .month || chosen == .month }
    }

    /// Nil when tabs never close.
    var interval: TimeInterval? { self == .never ? nil : TimeInterval(rawValue) * 60 * 60 }

    var title: String {
        switch self {
        case .never: return "Never"
        case .halfDay: return "After 12 hours"
        case .day: return "After a day"
        case .week: return "After a week"
        case .month: return "After a month"
        }
    }
}

/// Which pins Next Tab, Previous Tab and ⌘1–9 count (found in Settings).
enum TabKeyPins: String {
    case all, squares, none

    static let key = "tabs.keysPins"

    func includes(isPin: Bool, shownAsRow: Bool) -> Bool {
        guard isPin else { return true }
        switch self {
        case .all: return true
        case .squares: return !shownAsRow
        case .none: return false
        }
    }
}

/// Where a new tab goes in the row (Settings › Tabs).
enum NewTabPlace: String {
    case next, top, end
}

/// Where Downloads opens: a tab of its own, as it always has; the side
/// panel's card floating by the downloads button; or the side panel,
/// beside the page.
enum DownloadsOpening: String, CaseIterable, Identifiable {
    case tab, popover, panel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tab: return "In a tab"
        case .popover: return "Floating by the button"
        case .panel: return "In the side panel"
        }
    }
}

/// Which edge the tab column sits on when tabs are arranged in a sidebar.
enum SidebarPosition: String, CaseIterable, Identifiable {
    case left, right

    var id: String { rawValue }
}

/// Where the tabs go when the settings have no line for it. Down the side,
/// as Arc has them, for a Search opened for the first time (Drice, 17 Nov
/// 2026); across the top before that. Nobody already using Search sees the
/// tabs move with an update: `settle` writes the old place down for them,
/// once, before the setting is first read.
enum SidebarDefault {
    /// Set at the first launch of a build that knows the new default, fresh
    /// install or not, so `settle` looks only once: a fresh install's second
    /// launch has settings and a session too, and must not be taken for one
    /// from before.
    static let settledKey = "sidebar.settled"

    /// The column, except in a test world: the hidden suites were written
    /// against tabs across the top and set `sidebar` when they want the
    /// column.
    static func fresh(testing: Bool) -> Bool { !testing }

    /// Lines only a Search that has run before leaves behind: the welcome
    /// walked through, a choice of what tabs wear (written by every build
    /// before the welcome existed), and the window's frame AppKit keeps.
    static let traces = ["welcomed", "glyph", "NSWindow Frame search"]

    /// One time only. A Search that ran before this build, with no line for
    /// where its tabs go, had them across the top: that is written down, so
    /// the new default never reaches it. `ranBefore` is whether a session
    /// or windows file is already in the folder.
    static func settle(_ store: UserDefaults, testing: Bool, ranBefore: Bool) {
        guard !store.bool(forKey: settledKey) else { return }
        store.set(true, forKey: settledKey)
        guard fresh(testing: testing),
              store.object(forKey: "sidebar") == nil,
              store.object(forKey: "manner") == nil
        else { return }
        if ranBefore || traces.contains(where: { store.object(forKey: $0) != nil }) {
            store.set(false, forKey: "sidebar")
        }
    }

    /// Whether this folder holds what a Search that has run leaves there.
    static func ranBefore(in folder: URL) -> Bool {
        ["session.json", "windows.json", "pins.json"].contains {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
        }
    }
}

/// What ⌘T does when the settings have no line for it. The field raised
/// over the page you are on, as in Arc and Zen, for a Lun opened for the
/// first time (11 Dec 2026): a new tab is then no page of its own, and the
/// blank one is only what a window with nothing open shows. A tab of its
/// own before that, and nobody already using Lun sees ⌘T change with an
/// update: `settle` writes the old way down for them, once, before the
/// setting is first read, as SidebarDefault does for the tabs' place.
enum NewTabDefault {
    /// Set at the first launch of a build that knows the new default (see
    /// SidebarDefault.settledKey).
    static let settledKey = "newtab.settled"

    /// The floating field, except in a test world: the hidden suites were
    /// written against ⌘T opening a tab and set `newtab.floating` when they
    /// want the field.
    static func fresh(testing: Bool) -> Bool { !testing }

    /// One time only. A Lun that ran before this build, with no line for
    /// what ⌘T does, opened a tab: that is written down, so the new default
    /// never reaches it. A choice already made is left as it is.
    static func settle(_ store: UserDefaults, testing: Bool, ranBefore: Bool) {
        guard !store.bool(forKey: NewTabDefault.settledKey) else { return }
        store.set(true, forKey: NewTabDefault.settledKey)
        guard fresh(testing: testing), store.object(forKey: "newtab.floating") == nil else { return }
        if ranBefore || SidebarDefault.traces.contains(where: { store.object(forKey: $0) != nil }) {
            store.set(false, forKey: "newtab.floating")
        }
    }
}

@MainActor
final class Preferences: ObservableObject {
    private let store = Store.settings

    /// Back, forward and reload before the tabs rather than after them, with
    /// the tabs across the top. Off unless asked for.
    @Published var navigationLeft: Bool {
        didSet { store.set(navigationLeft, forKey: "toolbar.left") }
    }

    /// The tab strip only a few points taller than its tabs, where it is
    /// otherwise a toolbar's height (Metrics.strip). With the tabs across the
    /// top; off unless asked for.
    @Published var compactStrip: Bool {
        didSet { store.set(compactStrip, forKey: "tabs.compact") }
    }

    /// A local socket a script can drive the browser through, in tabs of its
    /// own. Off unless asked for — in Settings, which is also what leaves
    /// the mark it needs at launch (see Bench.Consent).
    @Published var bench: Bool {
        didSet {
            store.set(bench, forKey: "bench")
            bench ? Bench.Consent.grant() : Bench.Consent.revoke()
        }
    }
    /// The setting said on at launch with no mark from the switch behind it,
    /// and was put back to off.
    private(set) var benchRefused = false
    /// Coding agents may use the window (AgentControl). Off until turned on
    /// in Settings, or by allowing the first agent that asks (AgentControl's
    /// `dormant`), either of which leaves the mark it needs at launch, as
    /// the bench's switch does.
    @Published var agents: Bool {
        didSet {
            store.set(agents, forKey: "agents")
            // Turned off after being on is your word that agents shouldn't
            // ask either; turned on takes it back.
            if oldValue != agents { store.set(!agents, forKey: Self.agentsOffKey) }
            agents ? Preferences.agentsMark.grant() : Preferences.agentsMark.revoke()
            // Turned off: nobody is remembered (AgentTrust), and no profile
            // keeps an agent's sign-ins (AgentProfiles). Settings asks first,
            // naming each (AgentsOff). Turned on, nothing goes: off left
            // nothing behind, and nothing else can write either.
            if oldValue, !agents {
                AgentTrust.shared.forgetAll()
                Task { @MainActor in await AgentProfiles.shared.deleteAll() }
            }
        }
    }
    static let agentsMark = SwitchMark(service: "com.lunbrowser.lun.agents")
    static let agentsOffKey = "agents.turnedOff"
    /// Off because you turned it off, in Settings or with Stop Asking: then
    /// no agent may ask to turn it on, and Lun doesn't listen at all.
    var agentsTurnedOff: Bool { store.bool(forKey: Self.agentsOffKey) }
    /// Stop Asking, on an agent's question while it is off.
    func stopAgentsAsking() { store.set(true, forKey: Self.agentsOffKey) }
    /// Found on at launch without the mark, and put back to off.
    private(set) var agentsRefused = false
    /// Light, dark, or the Mac's own.
    @Published var look: Look {
        didSet {
            store.set(look.rawValue, forKey: "look")
            look.apply()
        }
    }
    /// View › Toggle Dark Mode (#1744): the same setting, light or dark. Back
    /// to following the Mac is Settings › Appearance's.
    func toggleLook() { look = look.opposite(darkNow: Dusk.frameIsDark) }
    /// The painted wall behind the blank tab (see HomeTheme). Off unless chosen.
    @Published var homeTheme: HomeTheme {
        didSet { store.set(homeTheme.rawValue, forKey: "home.theme") }
    }
    /// The sliders and colours behind it: intensity, density, scale, pack.
    @Published var homeTuning: HomeTuning {
        didSet { store.set(homeTuning.text, forKey: "home.tuning") }
    }
    /// A different wall or sticker pack each day, from the chosen family.
    @Published var homeShuffle: Bool {
        didSet { store.set(homeShuffle, forKey: "home.shuffle") }
    }
    /// Where the chosen picture's copy lives, for the image theme.
    @Published var homeThemeImage: String? {
        didSet {
            if let homeThemeImage { store.set(homeThemeImage, forKey: "home.theme.image") }
            else { store.removeObject(forKey: "home.theme.image") }
        }
    }
    /// Titles down a side instead of across the top, for every window:
    /// what Settings and the welcome choose. Each window has its own, which
    /// starts as this and ⇧⌘S turns over for that window alone (see
    /// Browser.sidebar and TabLayout); set here, every window takes it.
    @Published var defaultSidebar: Bool {
        didSet {
            store.set(defaultSidebar, forKey: "sidebar")
            // A window opened with none to take it from starts as chosen
            // here, not as the last one closed had it.
            if self === Shared.prefs { Browsers.lastSidebar = defaultSidebar }
        }
    }
    /// The side panel's width, as you last left it (see SidePanel.swift).
    @Published var sidePanelWidth: CGFloat {
        didSet {
            let kept = min(max(sidePanelWidth, Preferences.sidePanelWidths.lowerBound), Preferences.sidePanelWidths.upperBound)
            if kept != sidePanelWidth { sidePanelWidth = kept; return }
            store.set(Double(sidePanelWidth), forKey: "sidepanel.width")
        }
    }
    /// Which side the column is on when it is shown vertically.
    @Published var sidePosition: SidebarPosition {
        didSet { store.set(sidePosition.rawValue, forKey: "sidebar.position") }
    }
    /// The column folded away whenever the pointer isn't at its edge,
    /// rather than only after ⌘S (see Fold.swift). Off unless asked for.
    @Published var sideHides: Bool {
        didSet { store.set(sideHides, forKey: "sidebar.hides") }
    }
    /// The column slides out and back in a longer, eased slide (Motion.slidesColumn),
    /// where it otherwise snaps out on a short spring. Off unless asked for.
    @Published var slidesColumn: Bool {
        didSet { store.set(slidesColumn, forKey: Motion.slidesKey) }
    }
    /// Taller lines and larger titles in the column, for anyone who finds
    /// the default hard to read (#570): while the text size set for the Mac
    /// is larger than its default (MacTextSize). No choice of Lun's, so
    /// nothing is read from the store or kept there.
    @Published var roomyTabs: Bool
    /// The foot's doors — spaces, extensions, bookmarks, downloads — up in
    /// the lights' row, right of back, forward and reload, and no foot.
    /// Only where they fit; a column too narrow keeps them at the bottom.
    /// Off unless asked for.
    @Published var doorsUp: Bool {
        didSet { store.set(doorsUp, forKey: "sidebar.doorsUp") }
    }
    /// A door right of the window's buttons that folds the column away, as
    /// ⌘S does (see FoldDoor). Only with titles in the column; off unless
    /// asked for.
    @Published var foldButton: Bool {
        didSet { store.set(foldButton, forKey: "sidebar.foldButton") }
    }
    /// The column as icons only: each tab its site's mark, no titles, a
    /// fixed narrow width, and nothing that grows under the pointer (idea
    /// 413). Off unless asked for; Settings › Appearance › Tabs, Icons only.
    @Published var sideIcons: Bool {
        didSet { store.set(sideIcons, forKey: "sidebar.icons") }
    }
    /// ⌘S makes the column icons only, and gives it its titles back, rather
    /// than folding it away: the tabs stay in sight (idea 620). Off unless
    /// asked for; Settings › Appearance › Tabs.
    @Published var foldsToIcons: Bool {
        didSet { store.set(foldsToIcons, forKey: "sidebar.foldIcons") }
    }
    /// Icons only: the tab you're on shows a big × in the middle of its
    /// tile the moment the pointer is over it, and a click there closes it,
    /// as before idea 1312 moved a small one to the corner after a dwell.
    /// Easier to hit with poor eyesight (#778). Off unless asked for.
    @Published var iconCrossInMiddle: Bool {
        didSet { store.set(iconCrossInMiddle, forKey: "sidebar.icons.crossMiddle") }
    }
    /// The folded column, brought out at the window's edge, comes out beside
    /// the page, which makes room for it as for ⌘S, rather than over it as
    /// a floating card (Browser.tabsAway). Off unless asked for; Settings ›
    /// Appearance › Tabs.
    @Published var sideMakesRoom: Bool {
        didSet { store.set(sideMakesRoom, forKey: Motion.makesRoomKey) }
    }
    /// Pulled past its least width (Metrics.narrowLine), the column becomes a strip
    /// of the sites' marks with its buttons, and pulled back out it has its
    /// titles again: under that width the rows' titles, the lights' row and
    /// the foot ran into each other. Off unless asked for; Settings ›
    /// Appearance › Tabs.
    @Published var narrowsToIcons: Bool {
        didSet { store.set(narrowsToIcons, forKey: "sidebar.narrowIcons") }
    }
    /// Whether the column was last let go of as that strip. Kept, so it is
    /// still a strip after a relaunch.
    @Published var narrowed: Bool {
        didSet { store.set(narrowed, forKey: "sidebar.narrowed") }
    }
    /// A tab playing sound out of sight shows at the foot of the sidebar,
    /// with its pause (see Player.swift). On unless turned off.
    @Published var showsPlayer: Bool {
        didSet { store.set(showsPlayer, forKey: "sidebar.player") }
    }
    /// The "+ New Tab" row under the tabs in the column (SideBar.newTab).
    /// ⌘T, a double-click under the tabs and the column's menu open one
    /// without it. On unless turned off (#359).
    @Published var showsNewTabRow: Bool {
        didSet { store.set(showsNewTabRow, forKey: "sidebar.newTabRow") }
    }
    /// The size a tab's title is set in, in the column.
    var sideTitle: CGFloat { roomyTabs ? 14 : 13 }
    /// The size of the site's icon beside it. A pin's and a folder's, drawn
    /// a point smaller, take it from here too.
    var sideMark: CGFloat { roomyTabs ? 18 : 16 }
    /// How wide the column is. Pulled by its edge, and remembered.
    @Published var sideWidth: CGFloat {
        didSet { store.set(Double(sideWidth), forKey: "sidebar.width") }
    }
    /// With the tabs down the side, the page as a card: a little room
    /// around it and rounded corners (see CardEdge). On unless turned off,
    /// since 1.0.5 shipped with it; off, the page reaches the window's edges
    /// and the column is white with its hairline, as before 1.0.5 (#607).
    @Published var cards: Bool {
        didSet { store.set(cards, forKey: "layout.cards") }
    }
    /// The page stays a card when the window fills the screen (#1152). Off,
    /// it goes edge to edge there, as asked for on #607.
    @Published var cardsInFullScreen: Bool {
        didSet { store.set(cardsInFullScreen, forKey: "layout.cardsFullScreen") }
    }
    /// The page's address always in sight (see AddressLine.swift).
    @Published var addressLine: Bool {
        didSet { store.set(addressLine, forKey: "address.shown") }
    }
    /// Scroll bars fade away when nothing is scrolling, whatever the Mac is
    /// set to (see Scrollbars.swift). Off unless asked for.
    @Published var scrollbarsFade: Bool {
        didSet {
            store.set(scrollbarsFade, forKey: "scrollbars.fade")
            Scrollbars.fade = scrollbarsFade
        }
    }
    /// How wide it is before the tabs across the top.
    @Published var addressWidth: AddressWidth {
        didSet { store.set(addressWidth.rawValue, forKey: "address.width") }
    }
    /// Where it is with the tabs down a side: at the top of the column, or
    /// in a row of its own above the page, back, forward and reload before
    /// it and the extensions after it (Toolbar.swift). In the column unless
    /// asked for.
    @Published var addressPlace: AddressPlace {
        didSet { store.set(addressPlace.rawValue, forKey: "address.place") }
    }
    /// That row in the colour along the page's top (PageColour.swift),
    /// rather than the window's own. Off unless asked for.
    @Published var pageColourAddress: Bool {
        didSet { store.set(pageColourAddress, forKey: "address.pageColour") }
    }
    /// The ground the card and the column sit on as glass: what is behind
    /// the window shows through, blurred (see Glass.swift). Off unless
    /// turned on.
    @Published var glass: Bool {
        didSet { store.set(glass, forKey: "window.glass") }
    }
    /// In full screen, the menu bar macOS brings down at the top of the
    /// screen lies over the bars and the page, as before 1.0.17, rather
    /// than bringing the bars down with it (FullScreenReveal, #2112). Off
    /// unless turned on: then nothing in the window moves as the menu bar
    /// comes and goes, and the top of the tabs is under it while it is down.
    @Published var menuBarOverPage: Bool {
        didSet { store.set(menuBarOverPage, forKey: "window.menuBarOver") }
    }
    /// How much grain lies over it, nought to one (GlassGround.mostGrain).
    @Published var glassGrain: Double {
        didSet { store.set(glassGrain, forKey: "window.glass.grain") }
    }
    /// How much black lies on the glass, over the blur and under the space's
    /// colour: nought, none, to one. For titles over a bright desktop, which
    /// Transparency can't help: it is how much colour there is, not how dark.
    /// Drawn in a dark window only, and kept in a light one (GlassGround.darkLayer).
    @Published var glassDark: Double {
        didSet { store.set(glassDark, forKey: "window.glass.dark") }
    }
    /// How see-through the glass is: nought, as much of the space's colour
    /// as glass takes (GlassGround.mostTint); one, the glass alone, frosted,
    /// with no colour and no dimming over what shows through. The blur
    /// itself is always there. Chosen in the space's Colour…
    /// (SpaceLookPicker), or in Settings with spaces off.
    @Published var glassClear: Double {
        didSet { store.set(glassClear, forKey: "window.glass.clear") }
    }
    /// The tab you are on under a pane of Liquid Glass that glides from tab
    /// to tab (see LiquidTab.swift). Off unless turned on; macOS 26 on.
    @Published var liquidTabs: Bool {
        didSet { store.set(liquidTabs, forKey: "tabs.liquid") }
    }
    /// Frosted, the Mac's blur since Big Sur, or Liquid Glass, from macOS 26.
    @Published var glassStyle: GlassStyle {
        didSet { store.set(glassStyle.rawValue, forKey: "window.glass.style") }
    }
    @Published var glyph: Glyph {
        didSet { store.set(glyph.rawValue, forKey: "glyph") }
    }
    /// The icon in the Dock and ⌘Tab (AppIcons.swift). Papir is the bundled one.
    @Published var appIcon: AppIcon {
        didSet { store.set(appIcon.rawValue, forKey: "app.icon") }
    }
    @Published var engine: Engine {
        didSet { store.set(engine.rawValue, forKey: "search.engine") }
    }
    @Published var customEngine: String {
        didSet { store.set(customEngine, forKey: "search.custom") }
    }
    /// A custom engine's own suggestions, when it has them: an https address
    /// with %s where the words go (see EngineSuggest.swift). Empty, and it
    /// has none, as a custom engine always did.
    @Published var customSuggest: String {
        didSet { store.set(customSuggest, forKey: "search.customSuggest") }
    }
    /// Where Shift-Return in the address field sends the words instead of
    /// the default engine (#848). Nil, as for anyone who never picks one:
    /// Shift-Return is Return, as it always was.
    @Published var shiftEngine: Engine? {
        didSet {
            if let shiftEngine { store.set(shiftEngine.rawValue, forKey: "search.shift") }
            else { store.removeObject(forKey: "search.shift") }
        }
    }
    @Published var shiftCustom: String {
        didSet { store.set(shiftCustom, forKey: "search.shiftCustom") }
    }
    /// Shortcuts to a site's own search, ahead of the default engine (see
    /// Keyword.swift). Empty until someone adds one.
    @Published var keywords: [Keyword] {
        didSet { store.set((try? JSONEncoder().encode(keywords)) ?? Data(), forKey: "search.keywords") }
    }
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var keepsSitesAwake = true
    /// A tab gives a little under the pointer while it is pressed, as Arc's
    /// do (see Give). Off unless turned on.
    @Published var tabsGive: Bool {
        didSet { store.set(tabsGive, forKey: "tabs.give") }
    }
    @Published var awakeSites: Set<String> {
        didSet { store.set(Array(awakeSites).sorted(), forKey: "tabs.awakeSites") }
    }
    /// Sized website pop-ups may use small windows instead of tabs (#552).
    /// On unless turned off.
    @Published var popupWindows: Bool {
        didSet { store.set(popupWindows, forKey: "tabs.popupWindows") }
    }
    /// Sites whose pages may open windows without a click just before
    /// (BlockedPopups.swift), each a registrable domain. Empty until you
    /// choose Always Allow on one; Settings › Privacy lists them.
    @Published var popupSites: Set<String> {
        didSet { store.set(Array(popupSites).sorted(), forKey: "privacy.popupSites") }
    }
    /// Sites that may open an app without asking (AppSites.swift): each a
    /// registrable domain, with the bundle ids of the apps it may open.
    /// Empty until you tick the box in the Open app question; Settings ›
    /// Privacy lists them.
    @Published var appSites: [String: Set<String>] {
        didSet { store.set(appSites.mapValues { Array($0).sorted() }, forKey: "privacy.appSites") }
    }
    /// Tabs nobody has looked at for half an hour give their page back and
    /// keep where they were. On unless turned off.
    @Published var sleepsTabs: Bool {
        didSet { store.set(sleepsTabs, forKey: "tabs.sleep") }
    }
    /// A resting tab's title and icon fade until you go to it. Off unless chosen.
    @Published var dimsSleepingTabs: Bool {
        didSet { store.set(dimsSleepingTabs, forKey: "tabs.sleep.dim") }
    }
    /// Back, forward and reload, each hidden on its own, for whoever uses
    /// the keys: the tabs get the room (idea 815). Shown unless hidden.
    @Published var hidesBack: Bool { didSet { store.set(hidesBack, forKey: "helm.back.hidden") } }
    @Published var hidesForward: Bool { didSet { store.set(hidesForward, forKey: "helm.forward.hidden") } }
    @Published var hidesReload: Bool { didSet { store.set(hidesReload, forKey: "helm.reload.hidden") } }
    /// How many of back, forward and reload are shown.
    var helmDoors: Int { [hidesBack, hidesForward, hidesReload].filter { !$0 }.count }
    /// The buttons at the column's foot (and the strip's end), each hidden on
    /// its own: the extensions' puzzle, bookmarks and the profile (idea 426).
    /// Shown unless hidden. A pinned extension keeps its button.
    @Published var hidesExtensionsDoor: Bool { didSet { store.set(hidesExtensionsDoor, forKey: "foot.extensions.hidden") } }
    @Published var hidesBookmarksDoor: Bool { didSet { store.set(hidesBookmarksDoor, forKey: "foot.bookmarks.hidden") } }
    @Published var hidesProfileDoor: Bool { didSet { store.set(hidesProfileDoor, forKey: "foot.profile.hidden") } }
    /// The profile's badge is drawn: several profiles, and not hidden.
    var showsProfileDoor: Bool { Profiles.shared.several && !hidesProfileDoor }
    /// Tabs you haven't pinned, named or grouped close once left alone this
    /// long, as in Arc. Never unless asked for.
    @Published var tabLife: TabLife {
        didSet { store.set(tabLife.rawValue, forKey: "tabs.close.after") }
    }
    /// How soon they do (see SleepPace). Normal unless chosen.
    @Published var sleepPace: SleepPace {
        didSet { store.set(sleepPace.rawValue, forKey: SleepPace.key) }
    }
    /// A tab opened behind the page — ⌘-click, the middle button, a batch
    /// of links from another app — waits to load until it is gone to, as a
    /// tab brought back from the last session does (see Browser.open).
    /// Off unless asked for.
    /// Settings › Privacy › Let sites ask to send notifications. On: a site
    /// asks on a card, and only what you allow ever reaches the Mac.
    @Published var siteNotifications: Bool {
        didSet { store.set(siteNotifications, forKey: "notifications.ask") }
    }
    @Published var lazyTabs: Bool {
        didSet { store.set(lazyTabs, forKey: "tabs.lazy") }
    }
    /// Closing the last tab that isn't a pin, with pins beside it, leaves a
    /// new tab instead of taking you to a pin (see Browser.close, #537).
    /// Off unless asked for.
    @Published var newTabAfterLast: Bool {
        didSet { store.set(newTabAfterLast, forKey: "tabs.newAfterLast") }
    }
    /// ⌘W on the window's last tab, a blank one, leaves it rather than
    /// closing the window (see Browser.close); ⇧⌘W still closes it. Off
    /// unless asked for.
    @Published var keepWindowAfterLast: Bool {
        didSet { store.set(keepWindowAfterLast, forKey: "tabs.keepWindow") }
    }
    /// ⌘W on the window's only tab, a page with no pins or groups beside it,
    /// closes the window rather than leaving an empty tab, as Safari and
    /// Chrome do (see Browser.close, #354). Off unless asked for.
    @Published var closesWindowWithLast: Bool {
        didSet { store.set(closesWindowWithLast, forKey: "tabs.closeWindow") }
    }
    /// Closing the tab on screen goes back to the one viewed before it
    /// rather than the neighbour (see Browser.close). Off unless asked for.
    @Published var closeGoesBack: Bool {
        didSet { store.set(closeGoesBack, forKey: "tabs.closeGoesBack") }
    }
    /// ⌘W with the address field raised over a page by ⌘L or ⌘K closes the
    /// tab, as in Safari and Chrome, rather than putting the field away
    /// first (see Browser.closeFront, #355). Off unless asked for.
    @Published var closesTabUnderField: Bool {
        didSet { store.set(closesTabUnderField, forKey: "field.closesTab") }
    }
    /// A blank tab shows the sites of the bookmark folder called Home
    /// (HomeGrid.swift). On unless turned off.
    @Published var homeGrid: Bool {
        didSet { store.set(homeGrid, forKey: "home.grid") }
    }
    /// A blank tab's site tiles, with icons, editable there (HomeTiles.swift).
    /// Off unless asked for.
    @Published var homeTiles: Bool {
        didSet { store.set(homeTiles, forKey: "home.tiles") }
    }
    /// ⌘Z reopens the tab just closed, as in Safari, while closing it is
    /// still the last thing done (Browser.lastClose). On unless turned off.
    @Published var undoReopensTab: Bool {
        didSet { store.set(undoReopensTab, forKey: "tabs.undoReopens") }
    }
    /// ⌃Tab shows a link opened behind the page right after the page, so a
    /// quick ⌃Tab goes to it; off, the tab left last keeps that place and
    /// the link comes next (see TabSwitcher.ordered). Off unless asked for.
    @Published var switcherBehindFirst: Bool {
        didSet { store.set(switcherBehindFirst, forKey: "tabs.switcherBehindFirst") }
    }
    /// The ⌃Tab switcher leaves out pinned tabs, showing only regular open
    /// tabs (see Browser.switcherRow). Off unless asked for (#1110).
    @Published var switcherLeavesOutPins: Bool {
        didSet { store.set(switcherLeavesOutPins, forKey: "tabs.switcherLeavesOutPins") }
    }
    /// Next Tab, Previous Tab and ⌘1–9 count all pins unless asked
    /// otherwise: pinned squares only, or none (#1963).
    @Published var tabKeyPins: TabKeyPins {
        didSet { store.set(tabKeyPins.rawValue, forKey: TabKeyPins.key) }
    }
    /// Where a new tab goes in the row. Next unless asked for.
    @Published var newTabPlace: NewTabPlace {
        didSet { store.set(newTabPlace.rawValue, forKey: "tabs.newPlace") }
    }
    /// With After current, a page a link opens in front goes right after
    /// the page it came from, as a ⌘-click's does, rather than to the end
    /// of the row (see Browser.frontLinksBeside). On unless turned off.
    @Published var frontLinksBeside: Bool {
        didSet { store.set(frontLinksBeside, forKey: "tabs.frontBeside") }
    }
    /// A swipe back from the page a link opened a tab on closes the tab and
    /// goes back to the one viewed before it, as a small window's does (see
    /// Browser.armSwipeClose). On unless turned off: some use back on a
    /// fresh tab to mean nothing at all, and turn it off.
    @Published var swipeBackCloses: Bool {
        didSet { store.set(swipeBackCloses, forKey: "tabs.swipeBackCloses") }
    }
    /// Every window of a profile lists the same open tabs in each space, as
    /// it lists the same pins: opened, closed, moved, grouped or renamed in
    /// one, so in the others (see Twins.swift). Off unless asked for.
    @Published var mirrorsTabs: Bool {
        didSet { store.set(mirrorsTabs, forKey: "tabs.mirror") }
    }
    /// Each launch starts with a fresh window: the pins stay, last time's
    /// other tabs don't come back (see Session.startFresh). Off unless
    /// asked for (#406).
    @Published var startsFresh: Bool {
        didSet { store.set(startsFresh, forKey: Preferences.freshKey) }
    }
    nonisolated static let freshKey = "start.fresh"
    /// Ask before the Quit menu or ⌘Q closes the app. Off unless asked for.
    @Published var confirmsQuit: Bool {
        didSet { store.set(confirmsQuit, forKey: Preferences.confirmQuitKey) }
    }
    nonisolated static let confirmQuitKey = "quit.confirm"
    /// Search a site from the address field: the start of its name, then
    /// Tab (see SiteSearch.swift).
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var searchesSites = true
    /// Suggestions from the search engine under the address field, as you
    /// type (see EngineSuggest.swift). Off unless asked for: what is typed
    /// is sent to the engine while it is typed.
    @Published var engineSuggests: Bool {
        didSet { store.set(engineSuggests, forKey: "search.suggest") }
    }
    /// Numbers beside tabs while Command is held. Off unless asked for.
    @Published var showsTabShortcuts: Bool {
        didSet { store.set(showsTabShortcuts, forKey: "tabs.shortcuts") }
    }
    @Published var showsReading: Bool {
        didSet { store.set(showsReading, forKey: "tabs.reading") }
    }
    /// The count a page puts at the front of its title — "(3) WhatsApp" —
    /// as a badge on its pin, which shows no title (UnreadBadge). On unless
    /// turned off.
    @Published var showsPinCounts: Bool {
        didSet { store.set(showsPinCounts, forKey: "tabs.pinCounts") }
    }
    /// A site on this Mac (localhost, 127.0.0.1, .test…) in Developer Mode
    /// by itself (DevMode.swift). On unless turned off: nobody without a
    /// local server ever sees it.
    @Published var developerLocal: Bool {
        didSet { store.set(developerLocal, forKey: DevMode.localKey) }
    }
    /// A card with a picture of a tab's page, and what it says is waiting,
    /// when the pointer rests on its pin or row (PinPreview.swift). On
    /// unless turned off.
    @Published var pinPreviews: Bool {
        didSet { store.set(pinPreviews, forKey: "pins.preview") }
    }
    /// The pinned squares at the top of the column as in Arc (issue 380):
    /// a sleeping one keeps its icon at full strength, and the live one is
    /// a solid card edged in its icon's colours (PinColour.swift). Off
    /// unless turned on.
    @Published var pinColours: Bool {
        didSet { store.set(pinColours, forKey: "pins.colour") }
    }
    /// The Mac's screenshots listed in Downloads as they are taken
    /// (Screenshots.swift). Off unless turned on: it reads a folder of yours.
    @Published var screenshotsInDownloads: Bool {
        didSet {
            store.set(screenshotsInDownloads, forKey: Screenshots.key)
            Screenshots.shared.watch(screenshotsInDownloads)
        }
    }
    /// Tab titles in full ink (black or white) instead of the soft greys
    /// used for tabs that aren't the one you're on. Off unless asked for.
    @Published var highContrastText: Bool {
        didSet { store.set(highContrastText, forKey: "tabs.highContrast") }
    }
    /// The tab you're on says where its page is, at rest, without a click:
    /// its site, from the address on screen (see AtRest.swift). On unless
    /// turned off.
    @Published var showsAddress: Bool {
        didSet { store.set(showsAddress, forKey: "tabs.address") }
    }
    /// A click on the tab you're on opens its address to edit and nothing
    /// else: no site card under it. Site Information… in the tab's menu
    /// still shows the card. Off unless turned on (idea 951).
    @Published var tabClickAddressOnly: Bool {
        didSet { store.set(tabClickAddressOnly, forKey: "tabs.clickAddressOnly") }
    }
    /// With the address bar always shown, a click on the tab you're on
    /// leaves it as it is, its name in the row: the address is edited in
    /// the bar, or with ⌘L. Only while that bar is in sight, so the address
    /// is always one click away (see Browser.clickKeepsTabName). Off unless
    /// turned on (idea 1076).
    @Published var tabClickKeepsName: Bool {
        didSet { store.set(tabClickKeepsName, forKey: "tabs.clickKeepsName") }
    }
    /// A click on the tab you're on renames it, as Rename in its menu does,
    /// instead of opening its address. Not in the column of icons, which has
    /// no title to type over (see Browser.clickRenamesTab). Off unless
    /// turned on.
    @Published var tabClickRenames: Bool {
        didSet { store.set(tabClickRenames, forKey: "tabs.clickRenames") }
    }
    /// Clear over the loose tabs leaves the one on screen at the first click
    /// and takes it at the second (#1976). Off unless turned on.
    @Published var clearKeepsFront: Bool {
        didSet { store.set(clearKeepsFront, forKey: "tabs.clearKeepsFront") }
    }
    /// History's Keep (#1244): off, no page is written down — not in
    /// History, the address field's endings or the tabs Lun puts away —
    /// while cookies and sign-ins stay, as a private tab's never do. On
    /// unless turned off.
    @Published var keepsHistory: Bool {
        didSet { store.set(keepsHistory, forKey: "history.keep") }
    }
    /// The ad blocker. On unless turned off; there is nothing else to it.
    @Published var shielded: Bool {
        didSet { store.set(shielded, forKey: "shield") }
    }
    /// Settings › Privacy › Prevent cross-site tracking, turned off: WebKit's
    /// tracking prevention off, as Safari's same switch does (see
    /// Store.keepsSignIns). On unless turned off.
    @Published var keepsSignIns: Bool {
        didSet {
            store.set(keepsSignIns, forKey: "sites.keep")
            Store.keepsSignIns = keepsSignIns
        }
    }
    /// Global Privacy Control sent with every request (see Privacy.swift).
    /// On unless turned off.
    @Published var sendsPrivacySignal: Bool {
        didSet {
            store.set(sendsPrivacySignal, forKey: "privacy.gpc")
            PrivacySignal.on = sendsPrivacySignal
        }
    }
    /// http:// pages tried over HTTPS first (see Privacy.swift). Off unless
    /// turned on: upstream has it on since 25 Nov 2026, Lun keeps it off
    /// (RetiredSettings), since a site with no HTTPS waits for the attempt.
    @Published var triesHTTPSFirst: Bool {
        didSet {
            store.set(triesHTTPSFirst, forKey: "privacy.httpsFirst")
            HTTPSFirst.on = triesHTTPSFirst
        }
    }
    /// Ad-click IDs taken off links before the page loads (see
    /// Privacy.swift). Off unless turned on.
    @Published var removesClickIDs: Bool {
        didSet {
            store.set(removesClickIDs, forKey: "privacy.clickIDs")
            ClickIDs.on = removesClickIDs
        }
    }
    /// A site's cookie pop-up answered No (see Autoconsent.swift). Off
    /// unless turned on.
    @Published var refusesCookieBanners: Bool {
        didSet {
            store.set(refusesCookieBanners, forKey: "privacy.cookieBanners")
            Autoconsent.on = refusesCookieBanners
        }
    }
    /// Whether sites may ask for a passkey here. Off sends them to the
    /// password instead — the only thing that works in a build without
    /// Apple's browser entitlement.
    @Published var passkeys: Bool {
        didSet { store.set(passkeys, forKey: "passkeys") }
    }
    /// Whether this build can actually do them: signed with the entitlement,
    /// its profile embedded. Fixed for the life of the process.
    let passkeysPossible: Bool

    /// Asked of the running process's own signature, which is the only thing
    /// that decides it — a profile file in the bundle proves nothing on its
    /// own, and an ad-hoc build has neither.
    static var entitledToPasskeys: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let value = SecTaskCopyValueForEntitlement(
            task, "com.apple.developer.web-browser.public-key-credential" as CFString, nil
        )
        return (value as? Bool) == true
    }
    @Published var downloads: URL {
        didSet { store.set(downloads.path, forKey: "downloads") }
    }
    @Published var asksWhereToSave: Bool {
        didSet { store.set(asksWhereToSave, forKey: "downloads.ask") }
    }
    /// Where the save panel opens with Ask each time: where the last file was
    /// saved (#1604), or `downloads` while that folder is gone, as a drive
    /// taken out is. One for each downloads folder, since a space can have
    /// its own: what was saved from another space doesn't move its panel.
    func panelFolder(for downloads: URL) -> URL {
        let last = store.dictionary(forKey: "downloads.last")?[downloads.standardizedFileURL.path] as? String
        var isFolder: ObjCBool = false
        guard let last, FileManager.default.fileExists(atPath: last, isDirectory: &isFolder), isFolder.boolValue else { return downloads }
        return URL(fileURLWithPath: last, isDirectory: true)
    }
    func savedLast(in folder: URL, for downloads: URL) {
        let home = downloads.standardizedFileURL.path, last = folder.standardizedFileURL.path
        var folders = store.dictionary(forKey: "downloads.last") ?? [:]
        folders[home] = last == home ? nil : last
        store.set(folders, forKey: "downloads.last")
    }
    /// Offer to keep a password the first time a site sees it.
    @Published var savesPasswords: Bool {
        didSet { store.set(savesPasswords, forKey: "passwords.save") }
    }
    /// Put a kept name and password into a sign-in as soon as one appears.
    @Published var fillsPasswords: Bool {
        didSet { store.set(fillsPasswords, forKey: "passwords.fill") }
    }
    /// Touch ID, or the Mac's password, before one of Search's own kept
    /// passwords goes into a page (Vault.FillProof, idea 993). Off unless
    /// turned on.
    @Published var asksBeforeFilling: Bool {
        didSet {
            store.set(asksBeforeFilling, forKey: "passwords.fill.prove")
            Vault.FillProof.forget()
        }
    }
    /// Your card in Contacts under the boxes for your name, email, phone and
    /// address (MeCard). Off unless turned on, which is when macOS asks.
    @Published var fillsContacts: Bool {
        didSet {
            store.set(fillsContacts, forKey: "contacts.fill")
            FormRelay.contacts = fillsContacts
        }
    }
    /// Cards and addresses saved in Lun, under a checkout's boxes
    /// (Cards.swift, #2013). Off unless turned on.
    @Published var fillsCards: Bool {
        didSet {
            store.set(fillsCards, forKey: "cards.fill")
            FormRelay.cards = fillsCards
            if !fillsCards { CardProof.forget() }
        }
    }
    /// Accounts from the Mac's Passwords app under the sign-in box too, by
    /// Apple's helper for its Chrome extension (ApplePasswords.swift). Off
    /// unless turned on: unofficial, and it pairs with a code.
    @Published var applePasswords: Bool {
        didSet { store.set(applePasswords, forKey: "passwords.apple") }
    }
    /// The first launch has been walked through. Until then the welcome
    /// stands over the window.
    @Published var welcomed: Bool {
        didSet { store.set(welcomed, forKey: "welcomed") }
    }
    /// macOS's own autocorrect, inside web pages: the little "Not ×" that
    /// capitalises what you meant to leave lower-case. As the Mac has it
    /// (System Settings › Keyboard › Correct spelling automatically) until
    /// the switch here is used.
    @Published var autocorrect: Bool {
        didSet {
            store.set(autocorrect, forKey: "autocorrect")
            // Every page, open and to come: WebKit's one switch for them all.
            Preferences.switchWebKit(autocorrect: autocorrect)
        }
    }
    /// macOS's inline predictive text: the grey rest of a word or phrase
    /// offered at the caret as you type, taken with Tab. WebKit shows it in
    /// every text field of every page whenever the Mac's setting is on
    /// (System Settings › Keyboard › Text Input › Show inline predictive
    /// text, on unless turned off), whatever autocorrect says; Chrome and
    /// Arc never show it. Follows the Mac's setting until switched in Edit ›
    /// Spelling and Grammar, which then counts over the Mac's setting, for
    /// pages and Search's own fields alike.
    @Published var inlinePredictions: Bool {
        didSet {
            store.set(inlinePredictions, forKey: "inlinePredictions")
            Preferences.tellWebKit(inlinePredictions: inlinePredictions)
        }
    }
    /// How big every site is drawn until it has been zoomed on its own.
    @Published var pageZoom: Double {
        didSet { store.set(pageZoom, forKey: "pageZoom") }
    }
    /// View › Actual Size goes to that zoom, as in Safari; away from 100%
    /// its title says where (#1210).
    var actualSizeTitle: String {
        let percent = Int((pageZoom * 100).rounded())
        return percent == 100 ? "Actual Size" : "Actual Size (\(percent)%)"
    }
    /// The stops the setting steps through — every 5%, from as small as
    /// anyone reads to as big as a page is worth.
    static let zooms: [Double] = stride(from: 50, through: 300, by: 5).map { Double($0) / 100 }

    /// Pages with no dark look of their own darkened while the frame is
    /// dark (see Dusk.swift). Off unless asked for.
    @Published var darkensPages: Bool {
        didSet {
            store.set(darkensPages, forKey: "pages.dusk")
            Dusk.shared.on = darkensPages
        }
    }

    /// Capture… in the View menu (see Snap.swift). On unless turned off.
    @Published var capturesPages: Bool {
        didSet { store.set(capturesPages, forKey: "pages.capture") }
    }

    /// Hide Elements moves and resizes too: a drag on what is outlined, or
    /// on its right or bottom edge (see Veiling.picker). Off unless turned
    /// on; off, a press hides at once, as it always has.
    @Published var hidingShapes: Bool {
        didSet { store.set(hidingShapes, forKey: "hiding.shapes") }
    }
    /// Capture… only copies the picture, with no PNG left in the downloads
    /// folder (idea 1250). Off unless asked for: by default it does both.
    @Published var copiesCapturesOnly: Bool {
        didSet { store.set(copiesCapturesOnly, forKey: "pages.capture.copyOnly") }
    }

    /// Whether pages wear their site's Boost (SiteStyles.swift). Fixed on
    /// (RetiredSettings): Boost has no switch. Off, every Boost is kept.
    @Published var sitesStyles: Bool {
        didSet {
            store.set(sitesStyles, forKey: "sites.styles")
            SiteStyles.shared.on = sitesStyles
        }
    }

    /// Your own page scripts from `Store.folder/Scripts` (see UserScripts.swift).
    /// Off unless turned on; off, nothing is read or injected.
    @Published var userScripts: Bool {
        didSet {
            store.set(userScripts, forKey: "sites.scripts")
            UserScripts.shared.on = userScripts
        }
    }

    /// Chrome's colors on the Web Inspector (see Inspector.swift). Off
    /// unless asked for, so the inspector stays as it comes.
    @Published var inspectorChrome: Bool {
        didSet {
            store.set(inspectorChrome, forKey: "inspector.chrome")
            guard inspectorChrome != oldValue else { return }
            Browser.coatOpenInspectors()
        }
    }

    /// The Web Inspector stays dark while Search is light. Off, it follows
    /// Appearance. Off unless asked for.
    @Published var inspectorDark: Bool {
        didSet {
            store.set(inspectorDark, forKey: "inspector.dark")
            guard inspectorDark != oldValue else { return }
            Browser.coatOpenInspectors()
        }
    }

    /// A click of the wheel scrolls the page as on Windows (see AutoScroll.swift).
    /// Off unless asked for.
    @Published var autoScroll: Bool {
        didSet {
            store.set(autoScroll, forKey: "autoscroll")
            AutoScroll.on = autoScroll
        }
    }
    /// Space and ← → play, pause and seek a clicked video showing the
    /// browser's controls (see VideoKeys.swift). On unless turned off.
    @Published var videoKeys: Bool {
        didSet {
            store.set(videoKeys, forKey: "video.keys")
            VideoKeys.on = videoKeys
        }
    }
    /// Google Meet's own little window, as Chrome shows it, when you go to
    /// another tab during a call (see MeetPiP.swift). On unless turned off.
    @Published var meetPiP: Bool {
        didSet {
            store.set(meetPiP, forKey: "meet.pip")
            MeetPiP.on = meetPiP
        }
    }
    /// A mouse wheel's notches glide instead of jumping (see WheelGlide.swift).
    /// On unless turned off.
    @Published var wheelGlides: Bool {
        didSet {
            store.set(wheelGlides, forKey: "wheel.smooth")
            WheelGlide.on = wheelGlides
        }
    }
    /// Pages bounce at their top and bottom, as in Safari, rather than stop
    /// there (see Swipe.calm). Off unless asked for.
    @Published var bounces: Bool {
        didSet {
            store.set(bounces, forKey: "pages.bounce")
            Swipe.bounces = bounces
        }
    }
    /// Pages draw at 120 frames a second on a screen that can (see FrameRate.swift).
    /// Never, as in Safari: on power, busy pages such as YouTube's home
    /// stuttered as they scrolled (#507).
    @Published var fastPages: FastPages {
        didSet {
            store.set(fastPages.rawValue, forKey: "pages.120.mode")
            FrameRate.mode = fastPages
        }
    }
    /// Springs become a short ease-out in Low Power Mode (see Motion.light),
    /// and idle tabs sleep after Sooner's ten minutes at most (see
    /// Motion.savingPower). On unless turned off, and even then nothing
    /// changes until the Mac is asked to save power.
    @Published var lightMotion: Bool {
        didSet { store.set(lightMotion, forKey: Motion.lightKey) }
    }
    /// Every transition immediate, whatever the Mac's Reduce Motion says
    /// (see Motion.instant). Off unless turned on.
    @Published var instantMotion: Bool {
        didSet {
            store.set(instantMotion, forKey: Motion.instantKey)
            Motion.instant = instantMotion
        }
    }
    /// A new download's file arcs from the click into the downloads button,
    /// and a check shows in the button once it is in (DownloadFlight.swift).
    /// Off unless turned on; Reduce Motion skips both.
    @Published var animatesDownloads: Bool {
        didSet { store.set(animatesDownloads, forKey: "motion.downloads") }
    }
    /// The modifier chosen in Settings › Shortcuts; Shift-click by default.
    @Published var peekClick: PeekClick {
        didSet { store.set(peekClick.rawValue, forKey: "links.peekClick") }
    }
    /// Open a clicked link over the page (see Peek.swift). On unless turned off.
    @Published var peeksLinks: Bool {
        didSet { store.set(peeksLinks, forKey: "links.peek") }
    }
    /// A peek stays with the tab it was opened from: another tab hides it,
    /// and coming back shows it (see Browser.peekInFront). Its page stays
    /// loaded while hidden, its video and sound paused (Browser.followPeek).
    /// A change to how a peek goes away, so off unless asked for.
    @Published var peekStays: Bool {
        didSet { store.set(peekStays, forKey: "links.peek.stays") }
    }
    /// ⌥-click on a link opens it in Split View, as its menu's Open Link in
    /// Split View does (see Browser.openLinkBeside). Safari's ⌥-click
    /// downloads the link instead, so off unless asked for; off, a ⌥-click
    /// follows the link as before.
    @Published var optionClickSplits: Bool {
        didSet { store.set(optionClickSplits, forKey: "links.optionSplit") }
    }
    /// A small capsule over the page of a split under the pointer, with
    /// what the divider's menu and the Tabs menu already do to it: move it
    /// left or right, take it out of the split, close it (SplitControls.swift).
    /// Something more drawn over a page, so off unless asked for.
    @Published var splitControls: Bool {
        didSet { store.set(splitControls, forKey: "split.controls") }
    }
    /// ⌫ goes back a page and ⇧⌫ forward, as Safari once had it: only when
    /// no field or editable text has the keys and nothing else is held,
    /// which WebKit decides (see Web.backspace). Off unless asked for, as
    /// in Safari (#1161; idea 1120).
    @Published var backspaceGoesBack: Bool {
        didSet {
            store.set(backspaceGoesBack, forKey: Preferences.backspaceKey)
            Web.backspaceEverywhere()
        }
    }
    nonisolated static let backspaceKey = "keys.backspaceBack"
    /// Tab goes to each link on a page too, as Safari's "Press Tab to
    /// highlight each item on a webpage" does (see Web.tabLinks). Off, as in
    /// Safari: ⌥Tab reaches the links meanwhile (#2107).
    @Published var tabHighlightsLinks: Bool {
        didSet {
            store.set(tabHighlightsLinks, forKey: Preferences.tabLinksKey)
            Web.tabLinksEverywhere()
        }
    }
    nonisolated static let tabLinksKey = "keys.tabLinks"
    /// A paused tab keeps the Mac's media keys even after Lun goes to the
    /// background, instead of handing them back after ten seconds (#822).
    /// Off unless asked for: another music app gets them back as before.
    @Published var keepsMediaKeys: Bool {
        didSet {
            store.set(keepsMediaKeys, forKey: "media.keepKeys")
            if !keepsMediaKeys { MediaKeysKeeper.shared.settingChanged() }
        }
    }
    /// Pins as in Arc: a link from a pinned tab to another site opens in a
    /// peek, so the pin stays on its page (see Peek.swift), and ⌘W takes it
    /// back to the page it was pinned at. Half of "Pins keep their site"
    /// (Preferences.pinsKeepSite), on unless turned off.
    @Published var pinsPeek: Bool {
        didSet { store.set(pinsPeek, forKey: "pins.peek") }
    }
    /// Reading mode shows a site's own markdown copy of the page when it
    /// publishes one, and works the article out only when it doesn't (see
    /// Reader.twin). Off unless asked for.
    @Published var readsTwins: Bool {
        didSet { store.set(readsTwins, forKey: "reader.twins") }
    }
    /// Reading mode goes dark with the window, with a light/dark/window
    /// switch in its corner (see ReaderLook). On unless turned off; off, the
    /// article is white, as it always was.
    @Published var readerFollowsLook: Bool {
        didSet { store.set(readerFollowsLook, forKey: "reader.follows") }
    }
    /// A link from another app opens in Little Lun, a small window of its
    /// own (see Little.swift), as Zen's Links from other apps open in Little
    /// Zen. On unless turned off (3 Dec 2026): a link from Mail or Slack is
    /// read and closed without joining your tabs, and Open in (⌘O) moves it
    /// to a space. Off, it is a tab in the browser's window, as elsewhere.
    @Published var littleLinks: Bool {
        didSet { store.set(littleLinks, forKey: Preferences.littleKey) }
    }
    nonisolated static let littleKey = "links.little"

    /// The webmail email links open in (see Webmail.swift). None unless
    /// asked for: the Mac's mail app, as before.
    @Published var webmail: Webmail {
        didSet { store.set(webmail.rawValue, forKey: "mail.webmail") }
    }
    /// A link from another app to a page already open in a tab goes to that
    /// tab instead of a new tab or a small window (see Links.little). Off
    /// unless asked for. The key is from when it worked only with small
    /// windows on, kept so a switch already turned on stays on.
    @Published var linksFindTabs: Bool {
        didSet { store.set(linksFindTabs, forKey: "links.little.tabs") }
    }
    /// Links to chosen sites open in their space (see SpaceRoutes.swift).
    /// Off unless asked for, and only with spaces on.
    @Published var sendsLinksToSpaces: Bool {
        didSet { store.set(sendsLinksToSpaces, forKey: SpaceRoutes.key) }
    }
    /// Every space as a button of its own beside the bookmarks, centred at
    /// the column's foot, in place of the one dot and its menu (see
    /// SpaceButtons). Off unless asked for, and only with spaces on.
    @Published var spaceButtons: Bool {
        didSet { store.set(spaceButtons, forKey: Preferences.spaceButtonsKey) }
    }
    nonisolated static let spaceButtonsKey = "spaces.buttons"
    /// Whether the space buttons stand in for the dot: asked for, with spaces on.
    var showsSpaceButtons: Bool { spaceButtons && usesSpaces }
    /// Which site goes to which space, for that.
    @Published var spaceRoutes: [SpaceRoute] {
        didSet { store.set(spaceRoutes.map(\.plist), forKey: SpaceRoutes.rulesKey) }
    }
    /// The sites a moved tab's offer of a rule was answered Not Now for:
    /// never offered again (see SpaceRoutes.offer).
    @Published var declinedRuleSites: Set<String> {
        didSet { store.set(Array(declinedRuleSites).sorted(), forKey: SpaceRoutes.declinedKey) }
    }
    /// The space a link from another app opens in when no rule names its
    /// site. Nil, as before, for the current space.
    @Published var spaceForOtherLinks: UUID? {
        didSet { store.set(spaceForOtherLinks?.uuidString, forKey: SpaceRoutes.otherKey) }
    }
    /// With links from other apps: ask which space each opens in, before it
    /// loads (see LinkChooser.swift). Off unless asked for.
    @Published var asksSpaceForLinks: Bool {
        didSet { store.set(asksSpaceForLinks, forKey: "links.ask") }
    }
    /// Where each site went last, newest first, for that panel to pick first.
    @Published var linkChoices: [LinkChooser.Choice] {
        didSet { store.set(linkChoices.map(\.plist), forKey: "links.ask.last") }
    }
    /// The downloads button always in the chrome, not only while something
    /// downloads (see Fetching.swift). Off unless asked for.
    @Published var alwaysShowsDownloads: Bool {
        didSet { store.set(alwaysShowsDownloads, forKey: "downloads.button") }
    }
    /// Where Downloads opens, from its button, ⇧⌘J or the menu (see
    /// Browser.showDownloads). A tab unless asked for.
    @Published var downloadsOpening: DownloadsOpening {
        didSet { store.set(downloadsOpening.rawValue, forKey: "downloads.open") }
    }
    /// The bookmarks bar above the page (see BookmarksBar.swift). Off
    /// unless asked for.
    @Published var bookmarksBar: Bool {
        didSet { store.set(bookmarksBar, forKey: "bookmarks.bar") }
    }
    /// The bookmarks bar at the top of the column instead of above the page:
    /// a row for each of its bookmarks and folders, in every space, before
    /// the pinned rows. Off unless asked for; Settings › Appearance › Tabs.
    @Published var bookmarksInSidebar: Bool {
        didSet { store.set(bookmarksInSidebar, forKey: "bookmarks.side") }
    }
    /// The bookmarks bar above the page only while the tab on screen is a
    /// new one, as Chrome's and Edge's "Only on new tab" (idea 1082). Off
    /// unless asked for.
    @Published var bookmarksNewTabOnly: Bool {
        didSet { store.set(bookmarksNewTabOnly, forKey: "bookmarks.newTabOnly") }
    }
    /// Every bookmark on the bar above the page as its icon alone, its name
    /// on hover, as Edge's "Show icons only" and Vivaldi's "Icon only" do
    /// (idea 980). Folders keep their names. Off unless asked for.
    @Published var bookmarksIconsOnly: Bool {
        didSet { store.set(bookmarksIconsOnly, forKey: "bookmarks.iconsOnly") }
    }
    /// Where a link goes, at the bottom of the page while the pointer is on
    /// it (see StatusLine.swift). On unless turned off.
    @Published var showsLinks: Bool {
        didSet {
            store.set(showsLinks, forKey: "links.show")
            HoveredLink.on = showsLinks
        }
    }
    /// A back or forward swipe held once armed shows the pages that way to
    /// pick from (see PageView.openList). On unless turned off.
    @Published var holdsHistory: Bool {
        didSet {
            store.set(holdsHistory, forKey: "swipe.history")
            PageView.holdsHistory = holdsHistory
        }
    }
    /// Two fingers flick the floating video to a corner (see Float.swift).
    /// On unless turned off.
    @Published var floatFlicks: Bool {
        didSet {
            store.set(floatFlicks, forKey: "float.flicks")
            Float.flicks = floatFlicks
        }
    }
    /// A button on the floating video tucks it into a corner (see Float.swift).
    /// Off unless asked for: upstream has it on since 25 Nov 2026, Lun
    /// retired it at off (RetiredSettings).
    @Published var floatMinimizes: Bool {
        didSet {
            store.set(floatMinimizes, forKey: "float.minimize")
            Float.minimizes = floatMinimizes
        }
    }
    /// A video playing floats out when another app comes to the front, and
    /// back when Search does (see Browser.appLeft). Off unless asked for.
    @Published var floatsAway: Bool {
        didSet { store.set(floatsAway, forKey: "float.away") }
    }
    /// Videos wait for a click instead of starting by themselves, as Safari's
    /// Never Auto-Play has it (see Web.configuration). Off unless asked for.
    @Published var waitsForPlay: Bool {
        didSet { store.set(waitsForPlay, forKey: Preferences.waitsKey) }
    }
    nonisolated static let waitsKey = "media.click"
    /// Every site plays its videos with sound, as Safari's Allow All
    /// Auto-Play has it; waitsForPlay wins. Off unless asked for. The two
    /// are Settings › Auto-play (see Preferences.autoplay).
    @Published var playsSound: Bool {
        didSet { store.set(playsSound, forKey: Preferences.soundKey) }
    }
    nonisolated static let soundKey = "media.sound"
    /// Empty follows the Mac's preferred language.
    @Published var translateTarget: String {
        didSet { store.set(translateTarget, forKey: "translate.target") }
    }
    /// The languages whose pages are translated as they open, chosen from
    /// the translated sign's menu (never from a private tab). None at first.
    @Published var translateAlways: Set<String> {
        didSet { store.set(Array(translateAlways).sorted(), forKey: PageTranslator.alwaysKey) }
    }
    /// A video playing on a video site comes out into the floating window
    /// when you go to another tab (Browser.leaving). On, as it always was;
    /// the switch is for turning it off.
    @Published var floatsOnLeave: Bool {
        didSet { store.set(floatsOnLeave, forKey: "float.leave") }
    }
    /// Websites in the side panel (SidePanel.swift).
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var sitesInPanel = true
    /// The website last put in the side panel, for View › Side Panel.
    @Published var panelSite: String {
        didSet { store.set(panelSite, forKey: "panel.site") }
    }
    /// Which window a floating video goes into: Search's own, as it always
    /// was, or macOS's picture in picture (see NativePiP.swift).
    @Published var floatStyle: FloatStyle {
        didSet {
            store.set(floatStyle.rawValue, forKey: "float.style")
            NativePiP.allowEverywhere()
        }
    }
    /// Escape on a page filling the screen leaves only when pressed twice
    /// within two seconds, as in Arc; the first puts up a reminder (see
    /// FullScreenEscape). Off unless asked for: one press leaves, as in
    /// Safari.
    @Published var escapeTwice: Bool {
        didSet { store.set(escapeTwice, forKey: "fullscreen.escapeTwice") }
    }
    /// The window stays whole and in use on its own desktop while a page
    /// fills the screen on another, its other tabs in reach (see
    /// Browser.fillsHere). Off unless asked for: the window steps aside
    /// behind the video, as in Safari.
    @Published var keepsWindow: Bool {
        didSet { store.set(keepsWindow, forKey: "fullscreen.keepsWindow") }
    }
    /// A video's full screen fills the screen on the desktop it was asked
    /// from, with no Space of its own to slide to (see FullScreenInPlace).
    /// Off unless asked for: WebKit's own full screen, as in Safari.
    @Published var fullScreenInPlace: Bool {
        didSet {
            store.set(fullScreenInPlace, forKey: "fullscreen.inPlace")
            FullScreenInPlace.on = fullScreenInPlace
        }
    }
    /// A newer build is fetched, checked and put in place on its own, as it
    /// always was. Off, Search still looks every hour and says so, and waits
    /// for Install in Settings (see Updater.installsOnItsOwn).
    @Published var installsUpdates: Bool {
        didSet {
            store.set(installsUpdates, forKey: Updater.installKey)
            // Switched back on with one waiting: it goes in now.
            if installsUpdates { Updater.shared.install() }
        }
    }
    /// "Update ready" at the foot of the column, or a pill at the far end
    /// of the strip, while a newer build waits (UpdateNotice.swift). On
    /// unless switched off: it only shows when an update is really there.
    @Published var showsUpdateReady: Bool {
        didSet { store.set(showsUpdateReady, forKey: UpdateNotice.key) }
    }
    /// The build whose notice was put away (its × or Hide): hidden until a
    /// newer one is ready. 0 for none.
    @Published var updateHiddenBuild: Int {
        didSet { store.set(updateHiddenBuild, forKey: UpdateNotice.hiddenKey) }
    }
    /// Separate sets of tabs, each with its own sign-ins (see Spaces.swift).
    /// Off unless asked for.
    @Published var usesSpaces: Bool {
        didSet { store.set(usesSpaces, forKey: "spaces") }
    }
    /// ⌘1–⌘9 switch spaces and ⌃1–⌃9 pick tabs, as in Arc: the two swapped,
    /// while spaces are on (KeyCombo.spacesOnCommand). Off unless asked for.
    @Published var spacesOnCommand: Bool {
        didSet { store.set(spacesOnCommand, forKey: Preferences.spacesOnCommandKey) }
    }
    static let spacesOnCommandKey = "spaces.commandNumbers"
    /// Profiles in one window (see OneWindow.swift): a space of another
    /// profile, chosen, brings that profile's window into this one's place.
    /// Off unless asked for; turned off, the windows tucked away come out.
    @Published var profilesInOneWindow: Bool {
        didSet {
            store.set(profilesInOneWindow, forKey: "profiles.oneWindow")
            if oldValue, !profilesInOneWindow { Browsers.unmerge() }
        }
    }
    /// Named, collapsible sections in the sidebar.
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var usesTabGroups = true
    /// Arc's three tiers in the sidebar: the squares, pins kept as rows
    /// under them, and a line with Clear above the tabs that come and go
    /// (see Tab.listed). Off unless asked for.
    @Published var listsPins: Bool {
        didSet { store.set(listsPins, forKey: "pins.list") }
    }
    /// Folders among the pinned rows, as in Arc's pinned list (see
    /// PinFolders.swift): Arc's folders come in as folders of rows rather
    /// than as tab groups. On unless turned off; without Pinned rows it
    /// does nothing.
    @Published var pinFolders: Bool {
        didSet { store.set(pinFolders, forKey: "pins.folders") }
    }
    /// A folded pin folder's own pages in a small list beside it, when the
    /// pointer rests on its heading (FolderPeek.swift). Off unless turned on.
    @Published var pinFolderPeek: Bool {
        didSet { store.set(pinFolderPeek, forKey: "pins.folderPeek") }
    }
    /// A pin goes back to the page it was pinned at when it is closed with
    /// ⌘W and when Search opens again, as Arc's pins do, rather than keeping
    /// wherever it was taken since. The other half of "Pins keep their
    /// site", on unless turned off.
    @Published var pinsGoHome: Bool {
        didSet { store.set(pinsGoHome, forKey: "pins.home") }
    }
    /// ⌘-click on a pin opens a new tab at its address (or moves a wandered
    /// pin into the loose tabs), as in Arc. Off, ⌘-click adds the pin to the
    /// tab selection.
    @Published var pinCommandOpensTab: Bool {
        didSet { store.set(pinCommandOpensTab, forKey: "pins.commandNewTab") }
    }
    /// A plain click on a link in a pinned tab, loose or in a pin folder,
    /// opens the page in a new tab among the loose ones rather than in the
    /// pin (idea 1039). Only a click taking the pin to another page: a
    /// redirect, a form, a jump within the page and the site's own sign-in
    /// pages stay in the pin (see Browser.leavesPin). Off unless asked for.
    @Published var pinLinksOpenTabs: Bool {
        didSet { store.set(pinLinksOpenTabs, forKey: "pins.linksNewTab") }
    }
    /// A pin's ⌘ number pressed again, on that pin, goes back to the tab
    /// you were on before it.
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var pinNumberGoesBack = true
    /// Pins every space shows above its own, as Arc's favourites sit above
    /// every space (see Pins.shared).
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var sharesPins = true
    /// Whether the shared pins are in the rows: asked for, and with Spaces
    /// on. Off, they wait in pins.json for the switch to come back.
    var showsSharedPins: Bool { sharesPins && usesSpaces }
    /// Arc's Favorites: the squares at the top of the column are the ones
    /// every space of the profile shows (see Pins.shared), drawn as large
    /// tiles. Only Add to Favorites or a drag into them adds one: Pin keeps
    /// a pin in its space, as in Arc. Turned on, the squares every space
    /// already has become them (see Pins.gather).
    /// Off unless asked for, as the pinned rows are, so nobody's column
    /// changes under them; Set Up Like Arc turns it on.
    @Published var favorites: Bool {
        didSet { store.set(favorites, forKey: "pins.favorites") }
    }
    /// Whether the squares are favourites: asked for, and with the shared
    /// pins showing, which takes Spaces. Without Spaces there is one space,
    /// and its squares are its own as they always were.
    var sharesSquares: Bool { favorites && showsSharedPins }
    /// A thin line along the page's top while it loads, with the tabs in
    /// sight or folded away (idea 269, #1650). Off unless turned on (Drice,
    /// 27 Nov 2026): always on in 1.0.22 it appeared by itself and could not
    /// be turned off. Read with `bool`, so only a stored true, the switch
    /// turned on by hand, counts; nothing else can turn it on.
    @Published var showsLoadingLine: Bool {
        didSet { store.set(showsLoadingLine, forKey: "fold.loadingLine") }
    }
    /// Two pages share one place in the tab row.
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var splitView = true
    /// ⌃W, ⌃R, ⌃M and ⌃O on the ⌃Tab switcher's card picked, with the keys
    /// listed under the tabs (see TabSwitcher.Action).
    /// Always on since the Settings rework (Drice, 24 Oct 2026): it only
    /// adds a command, so there is no switch. Still a property, for the
    /// code that asks and the tests that turn it off; never written.
    @Published var switcherKeys = true
    /// The page in front offered to your iPhone, iPad and other Macs
    /// through Handoff (see Handoff.swift). On for a new install once the
    /// welcome is left, where its switch is in sight; off for an install
    /// from before until asked for (SyncDefault.swift): its address leaves
    /// this Mac, if only for your own devices.
    @Published var handoff: Bool {
        didSet { store.set(handoff, forKey: "handoff") }
    }
    /// "settings", "new tab" and the like, typed alone in the address field,
    /// reach that part of the app instead of asking a search engine for the
    /// word; part of one is offered (see AddressCommands.swift). On unless
    /// turned off.
    @Published var commandBar: Bool {
        didSet { store.set(commandBar, forKey: "commandbar") }
    }
    /// ⌘T raises the field over the page you are on, as in Arc, and a tab is
    /// only made once Return sends it somewhere. Escape, ⌘W or a click
    /// outside puts the field away and leaves you where you were. On for a
    /// Lun opened for the first time, off for one from before unless asked
    /// for (NewTabDefault).
    @Published var floatingNewTab: Bool {
        didSet { store.set(floatingNewTab, forKey: "newtab.floating") }
    }
    /// ⌘T opens another new tab even with an empty one open, as Safari's
    /// does, instead of going to that one (#1945; idea 1638). Off unless
    /// asked for.
    @Published var newTabEveryTime: Bool {
        didSet { store.set(newTabEveryTime, forKey: "tabs.newEveryTime") }
    }
    /// The field raised over a page (⌘T floating, ⌘L) centred on the whole
    /// window and nearer the top, as Arc and Zen have it, rather than on
    /// the page beside the column (idea 753). Off unless asked for.
    @Published var fieldOnWindow: Bool {
        didSet { store.set(fieldOnWindow, forKey: "field.window") }
    }
    /// The page behind ⌘T's and ⌘L's field covered whole, rather than
    /// dimmed and still showing through: for whoever finds it busy. A plain
    /// cover, nothing worked out from the page. Off unless asked for.
    @Published var fieldHidesPage: Bool {
        didSet { store.set(fieldHidesPage, forKey: "field.hidesPage") }
    }
    /// The address field from any app, as Spotlight's comes: a key of your
    /// own raises it over the app in front, and Return opens what was typed
    /// in Search (see Launcher.swift). Off unless asked for, and no key
    /// taken from the Mac until one is chosen (#783).
    @Published var launcher: Bool {
        didSet { store.set(launcher, forKey: "launcher.on") }
    }
    /// Return in that field opens the page in a small window of its own
    /// (Little.swift) over the app you're in, as Arc's ⌥⌘N opens Little Arc,
    /// rather than in Search's window. Off unless asked for.
    @Published var launcherLittle: Bool {
        didSet { store.set(launcherLittle, forKey: "launcher.little") }
    }
    /// The key brings the field up with a window of Lun's in front too,
    /// rather than leaving the key to the page (#776). Off unless asked for.
    @Published var launcherInSearch: Bool {
        didSet { store.set(launcherInSearch, forKey: "launcher.inSearch") }
    }
    /// The key it is on, chosen in Settings. None until then.
    @Published var launcherKey: LauncherKey? {
        didSet {
            if let launcherKey, let data = try? JSONEncoder().encode(launcherKey) {
                store.set(data, forKey: "launcher.key")
            } else {
                store.removeObject(forKey: "launcher.key")
            }
        }
    }
    /// The floating field lists the last few places from History before
    /// anything is typed (Browser.recentPlaces). Off unless asked for.
    @Published var recentInNewTab: Bool {
        didSet { store.set(recentInNewTab, forKey: "newtab.recent") }
    }
    /// The floating field finds your open tabs and pins as you type, above
    /// the places a new tab would go, and Return goes to the open one, as
    /// Arc's ⌘T does (Browser.tabOffers). Off unless asked for.
    @Published var arcTabPopup: Bool {
        didSet { store.set(arcTabPopup, forKey: "newtab.arc") }
    }
    /// Return in the address field goes to the row on top of its list, as
    /// Arc's command bar does, instead of searching for the words typed
    /// (Browser.pickTop, #1556). Off unless asked for.
    @Published var returnTakesTop: Bool {
        didSet { store.set(returnTakesTop, forKey: "field.top") }
    }

    init() {
        // First of all: whether this is a new install, before anything here
        // writes a line that would make it look like one from before.
        SyncDefault.settle(store, ranBefore: SidebarDefault.ranBefore(in: Store.folder))
        // The switches Lun took out of Settings read as what they are fixed
        // at (RetiredSettings).
        if RetiredSettings.applies { RetiredSettings.settle(store) }
        navigationLeft = store.bool(forKey: "toolbar.left")
        compactStrip = store.bool(forKey: "tabs.compact")
        // Carried over from when there were four ways of holding the browser
        // and this was one of them.
        // The Mac's own unless asked otherwise — a Mac in dark mode expects
        // a dark browser, pages included.
        let scripted = store.bool(forKey: "bench")
        let allowed = scripted && (Store.testing || Bench.Consent.given)
        bench = allowed
        if scripted, !allowed {
            benchRefused = true
            store.set(false, forKey: "bench")
        }
        let agentsAsked = store.bool(forKey: "agents")
        let agentsAllowed = agentsAsked && (Store.testing || Preferences.agentsMark.given)
        agents = agentsAllowed
        if agentsAsked, !agentsAllowed {
            agentsRefused = true
            store.set(false, forKey: "agents")
        }
        let chosen = store.string(forKey: "look").flatMap(Look.init) ?? .system
        look = chosen
        homeTheme = store.string(forKey: "home.theme").flatMap(HomeTheme.stored) ?? .off
        homeThemeImage = store.string(forKey: "home.theme.image")
        homeShuffle = store.bool(forKey: "home.shuffle")
        homeTuning = HomeTuning.read(store.string(forKey: "home.tuning")) ?? HomeTuning()
        // Before the first window, and not deferred: the window that is about
        // to be made should be made in the right appearance. Through `shared`
        // rather than `NSApp`: on macOS 14 SwiftUI builds this before it has
        // made the application, and `NSApp` is still nil here.
        NSApplication.shared.appearance = chosen.appearance
        sidePanelWidth = min(max(CGFloat(store.object(forKey: "sidepanel.width") as? Double ?? 380),
                                 Preferences.sidePanelWidths.lowerBound), Preferences.sidePanelWidths.upperBound)
        SidebarDefault.settle(store, testing: Store.testing, ranBefore: SidebarDefault.ranBefore(in: Store.folder))
        defaultSidebar = store.object(forKey: "sidebar") as? Bool
            ?? store.string(forKey: "manner").map { $0 == "side" }
            ?? SidebarDefault.fresh(testing: Store.testing)
        sidePosition = store.string(forKey: "sidebar.position").flatMap(SidebarPosition.init) ?? .left
        sideHides = store.bool(forKey: "sidebar.hides")
        slidesColumn = store.bool(forKey: Motion.slidesKey)
        roomyTabs = MacTextSize.now.isLarger
        doorsUp = store.bool(forKey: "sidebar.doorsUp")
        foldButton = store.object(forKey: "sidebar.foldButton") as? Bool ?? true
        sideIcons = store.bool(forKey: "sidebar.icons")
        foldsToIcons = store.bool(forKey: "sidebar.foldIcons")
        iconCrossInMiddle = store.bool(forKey: "sidebar.icons.crossMiddle")
        sideMakesRoom = store.bool(forKey: Motion.makesRoomKey)
        narrowsToIcons = store.bool(forKey: "sidebar.narrowIcons")
        narrowed = store.bool(forKey: "sidebar.narrowed")
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        showsPlayer = store.object(forKey: "sidebar.player") as? Bool ?? true
        showsNewTabRow = store.object(forKey: "sidebar.newTabRow") as? Bool ?? true
        let width = store.object(forKey: "sidebar.width") as? Double ?? Double(Metrics.side)
        sideWidth = min(Metrics.sideMax, max(Metrics.sideMin, CGFloat(width)))
        cards = store.object(forKey: "layout.cards") as? Bool ?? true
        cardsInFullScreen = store.bool(forKey: "layout.cardsFullScreen")
        addressLine = store.object(forKey: "address.shown") as? Bool ?? true
        let fades = store.bool(forKey: "scrollbars.fade")
        scrollbarsFade = fades
        Scrollbars.fade = fades
        addressWidth = store.string(forKey: "address.width").flatMap(AddressWidth.init) ?? .small
        addressPlace = store.string(forKey: "address.place").flatMap(AddressPlace.init) ?? .side
        pageColourAddress = store.bool(forKey: "address.pageColour")
        glass = store.bool(forKey: "window.glass")
        menuBarOverPage = store.bool(forKey: "window.menuBarOver")
        glassDark = min(1, max(0, store.double(forKey: "window.glass.dark")))
        glassGrain = (store.object(forKey: "window.glass.grain") as? Double).map { min(1, max(0, $0)) } ?? 0.2
        glassClear = (store.object(forKey: "window.glass.clear") as? Double).map { min(1, max(0, $0)) } ?? 0.5
        glassStyle = store.string(forKey: "window.glass.style").flatMap(GlassStyle.init) ?? .frosted
        liquidTabs = store.bool(forKey: "tabs.liquid")
        appIcon = store.string(forKey: "app.icon").flatMap(AppIcon.init) ?? .standard
        // Site icons for everyone: its row is gone (RetiredSettings), and
        // the key is left where it is, as the mark of an install from before.
        glyph = Store.testing ? store.string(forKey: "glyph").flatMap(Glyph.init) ?? Glyph.standard : Glyph.standard
        engine = store.string(forKey: "search.engine").flatMap(Engine.init) ?? .standard
        customEngine = store.string(forKey: "search.custom") ?? ""
        customSuggest = store.string(forKey: "search.customSuggest") ?? ""
        shiftEngine = store.string(forKey: "search.shift").flatMap(Engine.init)
        shiftCustom = store.string(forKey: "search.shiftCustom") ?? ""
        keywords = store.data(forKey: "search.keywords")
            .flatMap { try? JSONDecoder().decode([Keyword].self, from: $0) } ?? []
        tabsGive = store.bool(forKey: "tabs.give")
        awakeSites = Set(store.stringArray(forKey: "tabs.awakeSites") ?? [])
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        popupWindows = store.object(forKey: "tabs.popupWindows") as? Bool ?? true
        popupSites = Set(store.stringArray(forKey: "privacy.popupSites") ?? [])
        appSites = (store.dictionary(forKey: "privacy.appSites") as? [String: [String]])?
            .mapValues { Set($0) }.filter { !$0.value.isEmpty } ?? [:]
        sleepsTabs = store.object(forKey: "tabs.sleep") as? Bool ?? true
        dimsSleepingTabs = store.bool(forKey: "tabs.sleep.dim")
        hidesBack = store.bool(forKey: "helm.back.hidden")
        hidesForward = store.bool(forKey: "helm.forward.hidden")
        hidesReload = store.bool(forKey: "helm.reload.hidden")
        hidesExtensionsDoor = store.bool(forKey: "foot.extensions.hidden")
        hidesBookmarksDoor = store.bool(forKey: "foot.bookmarks.hidden")
        hidesProfileDoor = store.bool(forKey: "foot.profile.hidden")
        tabLife = TabLife(rawValue: store.integer(forKey: "tabs.close.after")) ?? .never
        sleepPace = SleepPace.chosen
        // Off unless turned on by hand (Drice, 27 Nov 2026, 221e0ba7).
        showsLoadingLine = store.bool(forKey: "fold.loadingLine")
        lazyTabs = store.bool(forKey: "tabs.lazy")
        newTabAfterLast = store.bool(forKey: "tabs.newAfterLast")
        keepWindowAfterLast = store.bool(forKey: "tabs.keepWindow")
        closesWindowWithLast = store.bool(forKey: "tabs.closeWindow")
        closeGoesBack = store.bool(forKey: "tabs.closeGoesBack")
        closesTabUnderField = store.bool(forKey: "field.closesTab")
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        undoReopensTab = store.object(forKey: "tabs.undoReopens") as? Bool ?? true
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        homeGrid = store.object(forKey: "home.grid") as? Bool ?? true
        homeTiles = store.bool(forKey: "home.tiles")
        switcherBehindFirst = store.bool(forKey: "tabs.switcherBehindFirst")
        switcherLeavesOutPins = store.bool(forKey: "tabs.switcherLeavesOutPins")
        tabKeyPins = store.string(forKey: TabKeyPins.key).flatMap(TabKeyPins.init(rawValue:)) ?? .all
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        frontLinksBeside = store.object(forKey: "tabs.frontBeside") as? Bool ?? true
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        swipeBackCloses = store.object(forKey: "tabs.swipeBackCloses") as? Bool ?? true
        mirrorsTabs = store.bool(forKey: "tabs.mirror")
        newTabPlace = store.string(forKey: "tabs.newPlace").flatMap(NewTabPlace.init(rawValue:)) ?? .next
        startsFresh = store.bool(forKey: Preferences.freshKey)
        confirmsQuit = store.bool(forKey: Preferences.confirmQuitKey)
        engineSuggests = store.bool(forKey: "search.suggest")
        siteNotifications = store.object(forKey: "notifications.ask") as? Bool ?? true
        showsTabShortcuts = store.bool(forKey: "tabs.shortcuts")
        showsReading = store.bool(forKey: "tabs.reading")
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        showsPinCounts = store.object(forKey: "tabs.pinCounts") as? Bool ?? true
        // On by default, but off in test runs unless a test asks, so no
        // other probe's pages on 127.0.0.1 wear the bar.
        developerLocal = store.object(forKey: DevMode.localKey) as? Bool ?? !Store.testing
        pinPreviews = store.object(forKey: "pins.preview") as? Bool ?? true
        pinColours = store.bool(forKey: "pins.colour")
        screenshotsInDownloads = store.bool(forKey: Screenshots.key)
        // The Mac's own Increase Contrast decides, where a switch of Lun's
        // did (RetiredSettings); followContrast keeps it in step.
        highContrastText = store.bool(forKey: "tabs.highContrast") || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        // On for everyone who never touched it (Drice, 24 Oct 2026, on
        // Security's advice); a choice made before stands.
        showsAddress = store.object(forKey: "tabs.address") as? Bool ?? true
        tabClickAddressOnly = store.bool(forKey: "tabs.clickAddressOnly")
        tabClickKeepsName = store.bool(forKey: "tabs.clickKeepsName")
        tabClickRenames = store.bool(forKey: "tabs.clickRenames")
        clearKeepsFront = store.bool(forKey: "tabs.clearKeepsFront")
        keepsHistory = store.object(forKey: "history.keep") as? Bool ?? true
        shielded = store.object(forKey: "shield") as? Bool ?? true
        let keeps = store.bool(forKey: "sites.keep")
        keepsSignIns = keeps
        // Before the first page is loaded into the store.
        Store.keepsSignIns = keeps
        Spaces.everyStore.forEach(Store.followCookies)
        let signals = store.object(forKey: "privacy.gpc") as? Bool ?? true
        sendsPrivacySignal = signals
        PrivacySignal.on = signals
        // Off in Lun, where upstream turned it on (25 Nov 2026): a site
        // with no HTTPS hung until the attempt ran out (RetiredSettings).
        let https = store.bool(forKey: "privacy.httpsFirst")
        triesHTTPSFirst = https
        HTTPSFirst.on = https
        // Off in Lun, where upstream has it on: it broke unsubscribe and
        // sign-up links (see Privacy.swift).
        let removes = store.bool(forKey: "privacy.clickIDs")
        removesClickIDs = removes
        ClickIDs.on = removes
        let refuses = store.bool(forKey: "privacy.cookieBanners")
        refusesCookieBanners = refuses
        Autoconsent.on = refuses
        // Offered by default only in a build that can actually do them —
        // one with Apple's browser entitlement and its profile embedded. A
        // choice made under the other kind of build is not a choice about
        // this one: the first run of a build that can offers them, and the
        // first run of one that can't — a release swapped for a build of your
        // own — stops offering them, which would strand every sign-in on a
        // passkey path that can only fail. From then on the switch is the
        // person's. "passkeys.for" is the kind of build the switch was last
        // set under; before it there was only "passkeys.entitled", which a
        // build that couldn't wrote on its first run as well.
        let entitled = Preferences.entitledToPasskeys
        passkeysPossible = entitled
        let settledFor = store.object(forKey: "passkeys.for") as? Bool
            ?? (entitled && store.bool(forKey: "passkeys.entitled") ? true : nil)
        let offers: Bool
        if settledFor != entitled {
            offers = entitled
            store.set(entitled, forKey: "passkeys")
        } else {
            offers = store.object(forKey: "passkeys") as? Bool ?? entitled
        }
        passkeys = offers
        FormRelay.passkeysOffered = offers
        store.set(entitled, forKey: "passkeys.for")
        store.set(entitled, forKey: "passkeys.entitled")
        // A test run downloads into its own folder: ~/Downloads would have
        // macOS stop it to ask for access, with a dialog on the screen of
        // whoever is working beside it.
        let testDownloads = Store.folder.appendingPathComponent("Downloads", isDirectory: true)
        if Store.testing { try? FileManager.default.createDirectory(at: testDownloads, withIntermediateDirectories: true) }
        downloads = Store.testing
            ? testDownloads
            : (store.string(forKey: "downloads")).map { URL(fileURLWithPath: $0) }
                ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        asksWhereToSave = store.bool(forKey: "downloads.ask")
        savesPasswords = store.object(forKey: "passwords.save") as? Bool ?? true
        fillsPasswords = store.object(forKey: "passwords.fill") as? Bool ?? true
        asksBeforeFilling = store.bool(forKey: "passwords.fill.prove")
        applePasswords = store.bool(forKey: "passwords.apple")
        let contacts = store.bool(forKey: "contacts.fill")
        fillsContacts = contacts
        FormRelay.contacts = contacts
        let cards = store.bool(forKey: "cards.fill")
        fillsCards = cards
        FormRelay.cards = cards
        // Anyone who already has a session was here before the welcome
        // existed; they are not asked to sit through it.
        welcomed = store.bool(forKey: "welcomed") || store.object(forKey: "glyph") != nil
        usesSpaces = store.bool(forKey: "spaces")
        spacesOnCommand = store.bool(forKey: Preferences.spacesOnCommandKey)
        profilesInOneWindow = store.bool(forKey: "profiles.oneWindow")
        listsPins = store.bool(forKey: "pins.list")
        favorites = store.bool(forKey: "pins.favorites")
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        pinFolders = store.object(forKey: "pins.folders") as? Bool ?? true
        pinFolderPeek = store.bool(forKey: "pins.folderPeek")
        pinCommandOpensTab = store.bool(forKey: "pins.commandNewTab")
        pinLinksOpenTabs = store.bool(forKey: "pins.linksNewTab")
        // "Pins keep their site" is one switch over two keys (see
        // SettingsIndex): on when either was on, on by default when neither
        // was ever touched (Drice, 24 Oct 2026), off when one was turned
        // off and the other never set. Nothing is written here.
        let home = store.object(forKey: "pins.home") as? Bool
        let peek = store.object(forKey: "pins.peek") as? Bool
        let keepsSite = home == nil && peek == nil ? true : (home ?? false) || (peek ?? false)
        pinsGoHome = keepsSite
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        commandBar = store.object(forKey: "commandbar") as? Bool ?? true
        handoff = store.bool(forKey: "handoff")
        NewTabDefault.settle(store, testing: Store.testing, ranBefore: SidebarDefault.ranBefore(in: Store.folder))
        floatingNewTab = store.object(forKey: "newtab.floating") as? Bool ?? NewTabDefault.fresh(testing: Store.testing)
        newTabEveryTime = store.bool(forKey: "tabs.newEveryTime")
        fieldOnWindow = store.bool(forKey: "field.window")
        fieldHidesPage = store.bool(forKey: "field.hidesPage")
        launcher = store.bool(forKey: "launcher.on")
        launcherLittle = store.bool(forKey: "launcher.little")
        launcherInSearch = store.bool(forKey: "launcher.inSearch")
        launcherKey = store.data(forKey: "launcher.key").flatMap { try? JSONDecoder().decode(LauncherKey.self, from: $0) }
        recentInNewTab = store.object(forKey: "newtab.recent") as? Bool ?? true
        arcTabPopup = store.bool(forKey: "newtab.arc")
        returnTakesTop = store.bool(forKey: "field.top")
        // On for everyone who never touched it (24 Oct 2026).
        let history = store.object(forKey: "swipe.history") as? Bool ?? true
        holdsHistory = history
        PageView.holdsHistory = history
        // On for everyone who never touched these three switches (Drice,
        // 27 Sep 2026); a choice made before stands.
        let flicks = store.object(forKey: "float.flicks") as? Bool ?? true
        floatFlicks = flicks
        Float.flicks = flicks
        // Off in Lun, where upstream turned it on (25 Nov 2026): retired
        // at its default, which stays off (RetiredSettings).
        let minimizes = store.bool(forKey: "float.minimize")
        floatMinimizes = minimizes
        Float.minimizes = minimizes
        floatsAway = store.bool(forKey: "float.away")
        floatsOnLeave = store.object(forKey: "float.leave") as? Bool ?? true
        panelSite = store.string(forKey: "panel.site") ?? ""
        floatStyle = store.string(forKey: "float.style").flatMap(FloatStyle.init(rawValue:)) ?? .search
        escapeTwice = store.bool(forKey: "fullscreen.escapeTwice")
        keepsWindow = store.bool(forKey: "fullscreen.keepsWindow")
        let fullScreenInPlace = store.bool(forKey: "fullscreen.inPlace")
        self.fullScreenInPlace = fullScreenInPlace
        FullScreenInPlace.on = fullScreenInPlace
        waitsForPlay = store.bool(forKey: Preferences.waitsKey)
        playsSound = store.bool(forKey: Preferences.soundKey)
        translateTarget = store.string(forKey: "translate.target") ?? ""
        translateAlways = Set(store.stringArray(forKey: PageTranslator.alwaysKey) ?? [])
        installsUpdates = store.object(forKey: Updater.installKey) as? Bool ?? true
        showsUpdateReady = store.object(forKey: UpdateNotice.key) as? Bool ?? true
        updateHiddenBuild = store.integer(forKey: UpdateNotice.hiddenKey)
        peeksLinks = store.object(forKey: "links.peek") as? Bool ?? true
        peekClick = store.string(forKey: "links.peekClick").flatMap(PeekClick.init(rawValue:)) ?? .shift
        peekStays = store.bool(forKey: "links.peek.stays")
        optionClickSplits = store.bool(forKey: "links.optionSplit")
        splitControls = store.bool(forKey: "split.controls")
        backspaceGoesBack = store.bool(forKey: Preferences.backspaceKey)
        tabHighlightsLinks = store.bool(forKey: Preferences.tabLinksKey)
        keepsMediaKeys = store.bool(forKey: "media.keepKeys")
        pinsPeek = keepsSite
        readsTwins = store.bool(forKey: "reader.twins")
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        readerFollowsLook = store.object(forKey: "reader.follows") as? Bool ?? true
        // On for everyone who never touched it (3 Dec 2026).
        littleLinks = store.object(forKey: Preferences.littleKey) as? Bool ?? true
        linksFindTabs = store.bool(forKey: "links.little.tabs")
        webmail = store.string(forKey: "mail.webmail").flatMap(Webmail.init(rawValue:)) ?? .none
        sendsLinksToSpaces = store.bool(forKey: SpaceRoutes.key)
        spaceButtons = store.object(forKey: Preferences.spaceButtonsKey) as? Bool ?? true
        spaceRoutes = (store.array(forKey: SpaceRoutes.rulesKey) ?? []).compactMap(SpaceRoute.init(plist:))
        spaceForOtherLinks = store.string(forKey: SpaceRoutes.otherKey).flatMap(UUID.init)
        declinedRuleSites = Set(store.stringArray(forKey: SpaceRoutes.declinedKey) ?? [])
        asksSpaceForLinks = store.bool(forKey: "links.ask")
        linkChoices = (store.array(forKey: "links.ask.last") ?? []).compactMap(LinkChooser.Choice.init(plist:))
        bookmarksBar = store.bool(forKey: "bookmarks.bar")
        bookmarksInSidebar = store.bool(forKey: "bookmarks.side")
        bookmarksIconsOnly = store.bool(forKey: "bookmarks.iconsOnly")
        bookmarksNewTabOnly = store.bool(forKey: "bookmarks.newTabOnly")
        alwaysShowsDownloads = store.bool(forKey: "downloads.button")
        downloadsOpening = store.string(forKey: "downloads.open").flatMap(DownloadsOpening.init(rawValue:)) ?? .tab
        let links = store.object(forKey: "links.show") as? Bool ?? true
        showsLinks = links
        HoveredLink.on = links
        let dusk = store.bool(forKey: "pages.dusk")
        darkensPages = dusk
        Dusk.shared.on = dusk
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        capturesPages = store.object(forKey: "pages.capture") as? Bool ?? true
        hidingShapes = store.bool(forKey: "hiding.shapes")
        copiesCapturesOnly = store.bool(forKey: "pages.capture.copyOnly")
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        let styles = store.object(forKey: "sites.styles") as? Bool ?? true
        sitesStyles = styles
        SiteStyles.shared.on = styles
        let scripts = store.bool(forKey: "sites.scripts")
        userScripts = scripts
        UserScripts.shared.on = scripts
        inspectorChrome = store.bool(forKey: "inspector.chrome")
        inspectorDark = store.bool(forKey: "inspector.dark")
        let scrolls = store.bool(forKey: "autoscroll")
        autoScroll = scrolls
        AutoScroll.on = scrolls
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        let videoKeys = store.object(forKey: "video.keys") as? Bool ?? true
        self.videoKeys = videoKeys
        VideoKeys.on = videoKeys
        let meetPiP = store.object(forKey: "meet.pip") as? Bool ?? true
        self.meetPiP = meetPiP
        MeetPiP.on = meetPiP
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        let glides = store.object(forKey: "wheel.smooth") as? Bool ?? true
        wheelGlides = glides
        WheelGlide.on = glides
        let bouncing = store.bool(forKey: "pages.bounce")
        bounces = bouncing
        Swipe.bounces = bouncing
        // "pages.120" was a switch before it was three choices: on is now
        // always, an explicit off never. Never touched: Never. On power
        // turned off WebKit's hold near 60 on the power adapter, and busy
        // pages such as YouTube's home stuttered as they scrolled (#507).
        // The row is retired, so its stored choice is put aside and this
        // is what everyone gets.
        let fast = store.string(forKey: "pages.120.mode").flatMap(FastPages.init)
            ?? (store.object(forKey: "pages.120") as? Bool).map { $0 ? FastPages.always : .never }
            ?? .never
        fastPages = fast
        FrameRate.mode = fast
        // On for everyone who never touched it (Drice, 25 Nov 2026).
        lightMotion = store.object(forKey: Motion.lightKey) as? Bool ?? true
        animatesDownloads = store.bool(forKey: "motion.downloads")
        let instant = store.bool(forKey: Motion.instantKey)
        instantMotion = instant
        Motion.instant = instant
        // Left behind by the Web Inspector's switch, from before it was
        // always there.
        store.removeObject(forKey: "inspector")
        let corrects = store.object(forKey: "autocorrect") as? Bool
            ?? NSSpellChecker.isAutomaticSpellingCorrectionEnabled
        autocorrect = corrects
        // Before the first web view exists: WebKit reads these once.
        Preferences.tellWebKit(autocorrect: corrects)
        // Follows the Mac's own setting (System Settings › Keyboard › Text
        // Input) for everyone who never touched it (Drice, 25 Nov 2026);
        // only a choice made here is written into Search's defaults, so the
        // Mac's keeps counting until then.
        let chosePredictions = store.object(forKey: "inlinePredictions") as? Bool
        inlinePredictions = chosePredictions ?? Preferences.macPredicts
        Preferences.tellWebKit(inlinePredictions: chosePredictions)
        Substitution.register()
        pageZoom = store.object(forKey: "pageZoom") as? Double ?? 1
        // Left behind by Settings' More options, which went with the cut of
        // 1 Dec 2026: every page shows all it has.
        store.removeObject(forKey: "settings.more")
        // Left behind by an assistant this browser no longer has.
        for key in ["mind.model", "mind.effort", "mind.acting", "mind.width", "mind.open"] {
            store.removeObject(forKey: key)
        }
        if !Store.testing { followContrast() }
        MacTextSize.follow { [weak self] in self?.takeTextSize() }
    }

    /// The Mac's text size looked at again: past its default, or back, the
    /// column's rows glide to their other height, as they did when it was a
    /// switch. The same as before, nothing is set and nothing drawn. Without
    /// the glide on a test run, unless it is asked for: a hidden probe's
    /// window draws no frames to glide in.
    func takeTextSize(_ motion: Animation? = Store.testing ? nil : Motion.glide) {
        let larger = MacTextSize.now.isLarger
        guard larger != roomyTabs else { return }
        withAnimation(motion) { roomyTabs = larger }
    }

    /// Increase Contrast turned on or off in System Settings while Lun
    /// runs: the tabs' titles follow at once.
    private func followContrast() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                let wants = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
                if let self, self.highContrastText != wants { self.highContrastText = wants }
            }
        }
    }

    /// The folder the settings file is in, watched for as long as the app
    /// runs (see followFile).
    private var fileWatch: DispatchSourceFileSystemObject?

    /// A line of the settings file changed from outside, by `defaults write`
    /// while Search runs, moves its switch at once, as if it had been
    /// flipped in Settings. The folder rather than the file: `defaults` puts
    /// a new file in place of the old one. Nothing else hears it on macOS
    /// 27.2: UserDefaults.didChangeNotification only fires for this
    /// process's own writes, and KVO misses every key with a dot in it.
    /// Started once, at launch, for the app's own settings (see Links).
    func followFile() {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
        let handle = open(folder.path, O_EVTONLY)
        guard handle >= 0 else { return }
        let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle, eventMask: .write, queue: .main)
        watch.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reread() } }
        watch.resume()
        fileWatch = watch
    }

    /// The settings that only change how the tabs, the sidebar and the
    /// window look and sit, read again as init reads them, and set only
    /// where that differs, through their own didSet: what the switch does
    /// happens, and the value written back says what the line already said,
    /// so the next look finds nothing to do. Only these: privacy, security,
    /// passwords, extensions and anything that loosens a protection keep
    /// applying at the next launch, as before, and `bench` stays behind
    /// Bench.Consent (Drice, on #736, 26 Oct 2026). The folder holds every
    /// app's settings, and a change is often heard twice, the first time
    /// before it can be read; either costs a read and nothing more. A line
    /// taken out puts its default back and leaves no line, as launch leaves
    /// none; a choice or a width this build can't read is left as it is (see
    /// take). The switches that are off unless turned on are read through
    /// bool as launch reads them: any line, or none, is off, and that is
    /// written back.
    func reread() {
        take(\.look, "look", store.string(forKey: "look").flatMap(Look.init), or: .system)
        take(\.homeTheme, "home.theme", store.string(forKey: "home.theme").flatMap(HomeTheme.stored), or: .off)
        take(\.homeThemeImage, store.string(forKey: "home.theme.image"))
        take(\.homeShuffle, store.bool(forKey: "home.shuffle"))
        take(\.homeTuning, "home.tuning", HomeTuning.read(store.string(forKey: "home.tuning")), or: HomeTuning())
        take(\.navigationLeft, store.bool(forKey: "toolbar.left"))
        take(\.compactStrip, store.bool(forKey: "tabs.compact"))
        take(\.defaultSidebar, "sidebar", store.object(forKey: "sidebar") as? Bool,
             or: store.string(forKey: "manner").map { $0 == "side" } ?? SidebarDefault.fresh(testing: Store.testing))
        take(\.sidePosition, "sidebar.position", store.string(forKey: "sidebar.position").flatMap(SidebarPosition.init),
             or: .left)
        take(\.sideHides, store.bool(forKey: "sidebar.hides"))
        take(\.slidesColumn, store.bool(forKey: Motion.slidesKey))
        take(\.doorsUp, store.bool(forKey: "sidebar.doorsUp"))
        take(\.foldButton, store.object(forKey: "sidebar.foldButton") as? Bool ?? true)
        take(\.showsNewTabRow, store.object(forKey: "sidebar.newTabRow") as? Bool ?? true)
        take(\.sideIcons, store.bool(forKey: "sidebar.icons"))
        take(\.foldsToIcons, store.bool(forKey: "sidebar.foldIcons"))
        take(\.iconCrossInMiddle, store.bool(forKey: "sidebar.icons.crossMiddle"))
        take(\.sideMakesRoom, store.bool(forKey: Motion.makesRoomKey))
        take(\.narrowsToIcons, store.bool(forKey: "sidebar.narrowIcons"))
        take(\.narrowed, store.bool(forKey: "sidebar.narrowed"))
        take(\.sideWidth, "sidebar.width", (store.object(forKey: "sidebar.width") as? Double).map { CGFloat($0) }
            .flatMap { (Metrics.sideMin...Metrics.sideMax).contains($0) ? $0 : nil }, or: Metrics.side)
        take(\.sidePanelWidth, "sidepanel.width", (store.object(forKey: "sidepanel.width") as? Double).map { CGFloat($0) }
            .flatMap { Preferences.sidePanelWidths.contains($0) ? $0 : nil }, or: 380)
        take(\.cards, "layout.cards", store.object(forKey: "layout.cards") as? Bool, or: true)
        take(\.cardsInFullScreen, store.bool(forKey: "layout.cardsFullScreen"))
        take(\.addressLine, store.object(forKey: "address.shown") as? Bool ?? true)
        take(\.scrollbarsFade, store.bool(forKey: "scrollbars.fade"))
        take(\.addressWidth, "address.width", store.string(forKey: "address.width").flatMap(AddressWidth.init), or: .small)
        take(\.addressPlace, "address.place", store.string(forKey: "address.place").flatMap(AddressPlace.init), or: .side)
        take(\.pageColourAddress, store.bool(forKey: "address.pageColour"))
        take(\.glass, store.bool(forKey: "window.glass"))
        take(\.menuBarOverPage, store.bool(forKey: "window.menuBarOver"))
        take(\.glassDark, min(1, max(0, store.double(forKey: "window.glass.dark"))))
        take(\.glassGrain, "window.glass.grain", (store.object(forKey: "window.glass.grain") as? Double).map { min(1, max(0, $0)) }, or: 0.2)
        take(\.glassClear, "window.glass.clear", (store.object(forKey: "window.glass.clear") as? Double).map { min(1, max(0, $0)) }, or: 0.5)
        take(\.glassStyle, "window.glass.style", store.string(forKey: "window.glass.style").flatMap(GlassStyle.init), or: .frosted)
        take(\.liquidTabs, store.bool(forKey: "tabs.liquid"))
        take(\.appIcon, "app.icon", store.string(forKey: "app.icon").flatMap(AppIcon.init), or: .standard)
        take(\.bounces, store.bool(forKey: "pages.bounce"))
        Swipe.bounces = bounces
        // As launch reads it: a line from before, letters among them, is
        // read only on a test run, or the settings file changing would put
        // letters back on an install that chose them before the row went.
        if Store.testing {
            take(\.glyph, "glyph", store.string(forKey: "glyph").flatMap(Glyph.init), or: Glyph.standard)
        } else {
            take(\.glyph, Glyph.standard)
        }
        take(\.tabsGive, store.bool(forKey: "tabs.give"))
        take(\.tabClickAddressOnly, store.bool(forKey: "tabs.clickAddressOnly"))
        take(\.tabClickKeepsName, store.bool(forKey: "tabs.clickKeepsName"))
        take(\.tabClickRenames, store.bool(forKey: "tabs.clickRenames"))
        take(\.clearKeepsFront, store.bool(forKey: "tabs.clearKeepsFront"))
        take(\.instantMotion, store.bool(forKey: Motion.instantKey))
        take(\.showsTabShortcuts, store.bool(forKey: "tabs.shortcuts"))
        take(\.spacesOnCommand, store.bool(forKey: Preferences.spacesOnCommandKey))
        take(\.bookmarksBar, store.bool(forKey: "bookmarks.bar"))
        take(\.bookmarksInSidebar, store.bool(forKey: "bookmarks.side"))
        take(\.bookmarksIconsOnly, store.bool(forKey: "bookmarks.iconsOnly"))
        take(\.bookmarksNewTabOnly, store.bool(forKey: "bookmarks.newTabOnly"))
        take(\.alwaysShowsDownloads, store.bool(forKey: "downloads.button"))
    }

    /// The setting as its line reads, or `fallback` where there's no line,
    /// and still no line after didSet has run: launch writes none for a
    /// default, so a later build that changes the default finds it never
    /// touched. A line there that this build can't read (a choice a newer
    /// build added, a width past this one's limits, a typo) leaves the
    /// setting and the line as they are: launch falls back to the default for
    /// it, but written back the default would take that choice from the newer
    /// build as well.
    private func take<T: Equatable>(_ setting: ReferenceWritableKeyPath<Preferences, T>, _ key: String, _ read: T?,
                                    or fallback: T) {
        if let read { return take(setting, read) }
        guard store.object(forKey: key) == nil, self[keyPath: setting] != fallback else { return }
        self[keyPath: setting] = fallback
        store.removeObject(forKey: key)
    }

    private func take<T: Equatable>(_ setting: ReferenceWritableKeyPath<Preferences, T>, _ value: T) {
        if self[keyPath: setting] != value { self[keyPath: setting] = value }
    }

    /// WebKit's text checker takes its orders from the app's standard
    /// defaults — the real ones, not the test suite, because it is WebKit
    /// reading them and not us. Text replacement, smart quotes and smart
    /// dashes are Edit › Substitutions' (see Substitutions.swift).
    static func tellWebKit(autocorrect: Bool) {
        UserDefaults.standard.set(autocorrect, forKey: autocorrectKey)
    }

    static let autocorrectKey = "WebAutomaticSpellingCorrectionEnabled"

    /// Inline predictions are AppKit's, not WebKit's: a page view asks
    /// NSSpellChecker at each keystroke, which reads this from the app's
    /// own defaults before the Mac's global ones, and never caches it. So
    /// writing it here is absolute and takes effect at the next key, in
    /// every page, open or to come, in every profile (idea 842).
    /// With no choice made, nothing is written and whatever an earlier
    /// build wrote is taken out: AppKit then reads the Mac's own setting.
    static func tellWebKit(inlinePredictions: Bool?) {
        if let inlinePredictions {
            UserDefaults.standard.set(inlinePredictions, forKey: inlinePredictionsKey)
        } else {
            UserDefaults.standard.removeObject(forKey: inlinePredictionsKey)
        }
    }

    static let inlinePredictionsKey = "NSAutomaticInlinePredictionEnabled"

    /// The Mac's own "Show inline predictive text", on unless turned off.
    static var macPredicts: Bool {
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[inlinePredictionsKey] as? Bool ?? true
    }

    /// Once WebKit has read the default it keeps its own copy, for every
    /// page of the app, and the only way to change it is its own toggle
    /// (what Safari's menu sends): a flip, not a value. It used to be flipped
    /// when the default disagreed with the choice, and that is what turned
    /// autocorrect on when it was switched off (idea 743): the default can
    /// change without WebKit reading it again — written by another Search
    /// sharing the app's defaults, or with no page view to flip — and from
    /// then on every flip went the wrong way while the menu's tick said
    /// otherwise. So the guess goes: the default is cleared, WebKit flips
    /// and writes back where it now stands, and flips once more if that
    /// isn't `on`. Any page view will do, since the switch is the app's;
    /// with none open, one made for the purpose and let go.
    static func switchWebKit(autocorrect on: Bool) {
        let defaults = UserDefaults.standard
        let toggle = NSSelectorFromString("toggleAutomaticSpellingCorrection:")
        let web: WKWebView = Web.pages.allObjects.first ?? WKWebView(frame: .zero)
        if web.responds(to: toggle) {
            defaults.removeObject(forKey: autocorrectKey)
            web.perform(toggle, with: nil)
            if let now = defaults.object(forKey: autocorrectKey) as? Bool, now != on {
                web.perform(toggle, with: nil)
            }
        }
        tellWebKit(autocorrect: on)
    }
}
