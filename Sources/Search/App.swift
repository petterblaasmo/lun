import SwiftUI
import AppKit
import Combine

// A window, a row of titles, and a field. Typing an address gets you a page;
// there is nothing else to learn and nothing else to press.

/// Where the program starts: as the keeper of a pairing with Apple Passwords
/// (AppleKeeper.swift), before anything of the app is made, or as Search.
@main
enum Start {
    static func main() {
        if #available(macOS 15.4, *) { AppleKeeper.runIfAsked() }
        SearchApp.main()
    }
}

struct SearchApp: App {
    /// The window in front's browser, for the menus (see Windows.swift).
    @StateObject private var front = Front.shared
    /// Your own keys (Settings › Shortcuts): the menus are drawn again when
    /// one changes, and show it.
    @ObservedObject private var shortcuts = ShortcutStore.shared
    /// Only for the File menu's Profile list, once there is a second one.
    @ObservedObject private var profiles = Profiles.shared
    /// Only for History's tabs on your other devices (Sync with iCloud).
    @ObservedObject private var icloud = ICloudSync.shared
    /// Only for the windows in History's Recently Closed, and File's Reopen
    /// Closed Window (ClosedWindows.swift).
    @ObservedObject private var closedWindows = ClosedWindows.shared
    /// Links from other apps, and the Dock icon.
    @NSApplicationDelegateAdaptor(Links.self) private var links

    /// What the menus act on: the window in front's browser.
    private var browser: Browser { front.browser ?? SceneSlot.shared.browser }

    /// The small window with the keys, whose page the page's commands are
    /// about then (LittleWindow.commands), and greyed by.
    private var little: LittleWindow? { LittleWindow.owning(NSApp.keyWindow) }

    /// One of those commands, on the window in front.
    private func run(_ id: String) { LittleWindow.menu(id, in: browser) }

    /// A page open on another device, as History's menu lists it.
    @ViewBuilder
    private func elsewhere(_ page: DeviceTabs.Page) -> some View {
        if let url = URL(string: page.url) {
            Button {
                browser.open(url, foreground: true)
            } label: {
                MenuLine(title: page.title.isEmpty ? Address.withoutWWW(page.url) : page.title, url: url)
            }
        }
    }

    /// What AppKit does by itself when a field takes the keyboard.
    /// Registered, so kept in memory only: a `defaults write` still wins.
    static let fieldDefaults: [String: Bool] = {
        // AppKit's guess at password fields (#1458): every time a native
        // field takes the keyboard (the address field, ⌘L, ⌘T…), it walks
        // the window's key views back from it, and through SwiftUI that is
        // a walk over every view in the window — the column with all its
        // tabs and folders. On a full window it held the main thread at
        // 100% for tens of seconds. Search fills its own passwords in
        // pages; its own fields aren't sign-in forms.
        var defaults = ["NSAutoFillHeuristicsEnabled": false]
        // On macOS 26 the look for a field to offer a code from Messages or
        // Mail in went off with it (#1450). That look has a key of its own,
        // which only starts at what the one above says: set, pages are
        // offered codes again, and the walk, which asks the key above alone,
        // stays off. AppKit leaves native fields out of the look, so the
        // address field is never offered one. The key is AppKit's own and
        // undocumented: should a later macOS drop it, nothing reads it and
        // codes just aren't offered.
        if #available(macOS 26, *) { defaults["_NSEnableTextInputContextBasedAutoFill"] = true }
        return defaults
    }()

    /// How long the pointer rests before a name comes up, in milliseconds:
    /// AppKit's own is a second and a half, long for a pinned square or a
    /// column of icons, where the name is all there is to read. After the
    /// first, AppKit says the next at once, as it did. SwiftUI's `.help`
    /// reads the same key. It is AppKit's own and undocumented: should a
    /// later macOS drop it, names take the longer wait again, no more. One
    /// set on the Mac by hand still wins.
    static let nameDelay = ["NSInitialToolTipDelay": 500]

    init() {
        // The folder this launch keeps its files in, first: one named with
        // --user-data-dir that can't be used stops the launch here, before
        // anything has been read from or written to the usual one.
        _ = Store.folder
        // Before any window reads which profile to show: a profile named on
        // the command line is this launch's alone (LaunchProfile.swift).
        LaunchProfile.configure(arguments: CommandLine.arguments)
        UserDefaults.standard.register(defaults: Self.fieldDefaults)
        // Before the first name is put on a view: AppKit reads it once.
        UserDefaults.standard.register(defaults: Self.nameDelay)
        // Settings › General › Start with a fresh window: the files are cut
        // down before any window reads its row from them.
        // Not for a launch about to stop over its arguments, nor for one
        // after two that died as they opened, which leaves every file as it
        // finds it (LaunchMark.swift).
        if LaunchProfile.error == nil { Launch.begin() }
        if LaunchProfile.error == nil, !Launch.careful, Store.settings.bool(forKey: Preferences.freshKey) {
            Session.startFresh(spaces: Spaces.read().map(\.id))
            Browsers.startFresh()
        }
    }

    var body: some Scene {
        let _ = Bench.count("app")
        let _ = front.menusDrawn()
        // Where you left it, at the size you left it. SwiftUI saves a
        // window's frame under its id and puts it back before the window
        // first shows; set by hand once the window was up, it showed at the
        // default size first and then jumped (#202). The id is the name the
        // frame has always been kept under. A test run keeps its own: the
        // name lives in the app's standard defaults, which every copy
        // shares, and a probe resized for a test once changed the size the
        // real window came back at. The other windows' frames are in
        // windows.json (see Windows.swift).
        Window("Lun", id: Browsers.sceneID) {
            SceneRoot(slot: SceneSlot.shared)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)
        // Nothing from outside is SwiftUI's to bring to this window. Given a
        // page handed off from an iPhone, or a file opened from the Finder,
        // SwiftUI closed the window and opened it again before the event
        // reached Links, and the close counted as yours: with another
        // window open, every tab of this one went. Links takes them all
        // itself (application(_:continue:), (_:open:), the URL Apple
        // Event). `python3 Tests/handoff_scene.py`
        .handlesExternalEvents(matching: [])
        .commands {
            CommandGroup(replacing: .newItem) {
                // Another window, with tabs of its own (see Windows.swift).
                Button("New Window") { Browsers.newWindow() }
                    .shortcut("file.newWindow")
                // The profiles, once there is more than one (see Profiles.swift):
                // each one's window, brought forward or opened.
                if profiles.several {
                    Menu("Profile") {
                        ForEach(profiles.list) { profile in
                            Button(profile.id == browser.profileID ? "\(profile.name) ✓" : profile.name) {
                                Browsers.open(profile: profile.id)
                            }
                        }
                        Divider()
                        Button("New Profile…") { ProfileMenu.askNew() }
                        Button("Manage Profiles…") { browser.showSetting("profiles") }
                    }
                }
                Button("New Tab") { browser.launch() }
                    .shortcut("file.newTab")
                Button("New Private Window") { Browsers.newPrivateWindow() }
                    .shortcut("file.newPrivateTab")
                Button(browser.reopenTitle) { browser.reopen() }
                    .shortcut("file.reopen")
                    .disabled(!browser.hasClosed)
                // A space deleted lately (BringBackSpace.swift).
                BringBackSpaceMenu(browser: browser, shows: browser.showsSpaces && !browser.isPopup)
                Divider()
                Button("Open Address…") { browser.edit() }
                    .shortcut("file.openAddress")
                // A page, PDF or picture on this Mac, as Safari's File ›
                // Open File… (idea 755).
                Button("Open File…") { browser.openFile() }
                    .shortcut("file.openFile")
                Divider()
                // Another browser's bookmarks, history, passwords and the
                // rest, as Safari's File › Import From: Bring Things Over,
                // the one page every other way in opens too.
                Button("Import from Another Browser…") { browser.bringingIn = "" }
                    .shortcut("file.import")
                Button("Import Settings…") { browser.importSettings() }
                    .shortcut("file.importSettings")
                Menu("Export") {
                    // Every space, its pins and its tabs, to a file any browser
                    // imports, or Search's own (SpacesExport.swift).
                    Button("Spaces…") { browser.exportSpaces() }
                        .shortcut("file.exportSpaces")
                    // The profile's history, as Safari's history file, which
                    // Bring Things Over reads back (HistoryExport.swift).
                    Button("History…") { browser.exportHistory() }
                        .shortcut("file.exportHistory")
                    // Every setting and your shortcuts, to a file, and back in
                    // on another Mac (SettingsFile.swift).
                    Button("Settings…") { browser.exportSettings() }
                        .shortcut("file.exportSettings")
                }
                Divider()
                Button("Close Tab") { run("file.closeTab") }
                    .shortcut("file.closeTab")
                Button("Close Window") { run("file.closeWindow") }
                    .shortcut("file.closeWindow")
                // A coding agent connected (AgentControl): Stop, one click away.
                StopAgentMenuItem()
            }
            CommandGroup(replacing: .printItem) {
                // A small window's own page while it has the keys, the tab
                // in front otherwise (Browser.filed).
                let page = browser.filed()?.isWeb ?? false
                Button("Share…") { browser.share() }
                    .shortcut("file.share")
                    .disabled(browser.filed()?.shareLink == nil)
                OtherBrowsersMenu(browser.filed())
                Button("Save Page As…") { browser.savePage() }
                    .shortcut("file.savePage")
                    .disabled(!page)
                Button("Export as PDF…") { browser.exportPDF() }
                    .shortcut("file.exportPDF")
                    .disabled(!page)
                Button("Print…") { browser.printPage() }
                    .shortcut("file.print")
                    .disabled(!page)
            }
            CommandGroup(after: .pasteboard) {
                // As Safari's: what ⇧⌘V already does while you type, said
                // in the menu (idea 814).
                Button("Paste and Match Style") { Browser.pasteMatchingStyle() }
                    .shortcut("edit.pasteMatchStyle")
                Button("Copy Clean Link") { run("edit.copyCleanLink") }
                    .shortcut("edit.copyCleanLink")
                    .disabled(browser.filed()?.isBlank ?? true)
                Divider()
                // A small window has no find bar.
                let aside = little != nil
                Button("Find on Page…") { run("edit.find") }
                    .shortcut("edit.find")
                    // On the Settings tab, ⌘F finds a setting.
                    .disabled(aside || !(browser.tabInFront?.isWeb ?? false) && browser.tabInFront?.page?.kind != .settings)
                Button("Find Next") { run("edit.findNext") }
                    .shortcut("edit.findNext")
                    .disabled(aside || !browser.finding)
                Button("Find Previous") { run("edit.findPrevious") }
                    .shortcut("edit.findPrevious")
                    .disabled(aside || !browser.finding)
                Divider()
                // As in Safari: each follows the Mac until switched here
                // (see Substitutions.swift).
                Menu("Substitutions") {
                    Button("Show Substitutions") { Substitution.showPanel() }
                    Divider()
                    ForEach(Substitution.allCases, id: \.self) { kind in
                        Toggle(kind.title, isOn: Binding(
                            get: { browser.substitutes(kind) },
                            set: { _ in browser.toggleSubstitution(kind) }
                        ))
                    }
                }
                // Moved here from Settings, as Safari has it: every page,
                // open or to come (Preferences.switchWebKit).
                Menu("Spelling and Grammar") {
                    Toggle("Correct Spelling Automatically", isOn: Binding(
                        get: { browser.prefs.autocorrect },
                        set: { browser.prefs.autocorrect = $0 }
                    ))
                    // Off unless switched on here, whatever the Mac says.
                    Toggle("Show Inline Predictions", isOn: Binding(
                        get: { browser.prefs.inlinePredictions },
                        set: { browser.prefs.inlinePredictions = $0 }
                    ))
                }
            }
            CommandGroup(replacing: .toolbar) {
                Toggle("Show Tabs in Sidebar", isOn: Binding(
                    get: { browser.sidebar },
                    set: { _ in browser.toggleSidebar() }
                ))
                .shortcut("view.sidebar")
                // Folded away, not moved (see Fold.swift) — the column, or the
                // strip across the top.
                Button(browser.foldTitle) { browser.toggleFold() }
                    .shortcut("view.fold")
                // Folded, a look at it over the page from the keyboard,
                // hidden by a click on the page, a tab, Esc or this again.
                Button(browser.peekColumnTitle) { browser.peekColumn() }
                    .shortcut("view.peekColumn")
                    .disabled(!browser.canPeekColumn)
                Button("Toggle Dark Mode") { browser.prefs.toggleLook() }
                    .shortcut("view.look")
                // Every group of the space on screen, folded or opened at once.
                Button("Fold All Groups") { browser.foldAllGroups(true) }
                    .shortcut("view.foldGroups")
                    .disabled(!browser.canFoldAllGroups)
                Button("Unfold All Groups") { browser.foldAllGroups(false) }
                    .shortcut("view.unfoldGroups")
                    .disabled(!browser.canUnfoldAllGroups)
                Divider()
                Button("Reload Page") { run("view.reload") }
                    .shortcut("view.reload")
                Button("Reload Page From Origin") { run("view.reloadOrigin") }
                    .shortcut("view.reloadOrigin")
                Button("Clear Site Data and Reload") { run("view.clearSiteData") }
                    .shortcut("view.clearSiteData")
                    .disabled(!(little.map { Browser.hasSiteData($0.tab.pageAddress) } ?? browser.canClearSiteData))
                Button("Reading Mode") { run("view.reader") }
                    .shortcut("view.reader")
                Button("Float Video") { browser.toggleFloat() }
                    .shortcut("view.float")
                // Websites in the side panel, only once they are on
                // (Settings › General).
                if browser.prefs.sitesInPanel {
                    Menu("Side Panel") {
                        Button(browser.sidePanelShown ? "Close Side Panel" : "Show Side Panel") { browser.toggleSitePanel() }
                            .shortcut("view.sitePanel")
                            .disabled(!browser.canToggleSitePanel)
                        Button("This Page") { if let tab = browser.active { browser.openInSidePanel(tab) } }
                            .disabled(!browser.canPanelPage)
                        // The last sites you put there (PanelSites), as
                        // File › Open Recent has files in other apps.
                        let sites = browser.prefs.panelSites
                        if !sites.isEmpty {
                            Divider()
                            ForEach(sites, id: \.url) { site in
                                Button {
                                    browser.showSiteInPanel(site.url, resuming: true)
                                } label: {
                                    MenuLine(title: site.name, url: site.url)
                                }
                            }
                            .disabled(browser.isPopup)
                            Divider()
                            Button("Clear List") { browser.prefs.forgetPanelSites() }
                        }
                    }
                }
                Divider()
                // Only once it is on (Settings › Browsing › Pages).
                if browser.prefs.capturesPages {
                    Button("Capture…") { browser.toggleSnap() }
                        .shortcut("view.capture")
                        .disabled(!(browser.active?.isWeb ?? false))
                }
                // How the site you are on looks: its Boost, dark, and what is
                // hidden there (BoostPanel.swift).
                Menu("Boost") {
                    Button("Boost This Site…") { browser.toggleBoost() }
                        .shortcut("view.style")
                        .disabled(BoostDoor.host(for: browser.active) == nil)
                    // Dark pages, once they are on (Settings › Appearance).
                    if browser.prefs.darkensPages {
                        Toggle("Darken This Site", isOn: Binding(
                            get: { browser.filed()?.dusked ?? false },
                            set: { _ in run("view.dusk") }
                        ))
                        .shortcut("view.dusk")
                        .disabled(!browser.canDusk(browser.filed()))
                        Toggle("Pause Darkening", isOn: Binding(
                            get: { Dusk.shared.paused },
                            set: { _ in browser.pauseDusk() }
                        ))
                        .shortcut("view.duskPause")
                    } else {
                        // Dark pages off: the site's Boost's Dark (#524).
                        Toggle("Darken This Site", isOn: Binding(
                            get: { BoostDoor.host(for: browser.filed()).map { SiteStyles.shared.darkens($0) } ?? false },
                            set: { _ in run("view.dusk") }
                        ))
                        .shortcut("view.dusk")
                        .disabled(BoostDoor.host(for: browser.filed()) == nil)
                    }
                    Button("Hide Elements…") { browser.toggleHiding() }
                        .shortcut("view.hide")
                    Button("Hidden on This Site…") { browser.toggleHidden() }
                        .shortcut("view.hidden")
                        .disabled(BoostDoor.host(for: browser.active) == nil)
                }
                WatchMenu(browser: browser)
                Divider()
                Button("Zoom In") { run("view.zoomIn") }
                    .shortcut("view.zoomIn")
                Button("Zoom Out") { run("view.zoomOut") }
                    .shortcut("view.zoomOut")
                Button(browser.prefs.actualSizeTitle) { run("view.actualSize") }
                    .shortcut("view.actualSize")
                Divider()
                Menu("Developer") {
                    // The Web Inspector, on the keys Chrome and Arc use (see Inspector.swift).
                    // A developer tools package that inspects, when it is the one
                    // whose lines are below, takes these three keys; Web
                    // Inspector stays here without them (DevToolsPackages.swift).
                    let taken = DevToolsPackages.shared.takenKeys
                    Button("Web Inspector") { browser.toggleWebInspector() }
                        .shortcut(taken["devtools"] == nil ? "view.inspector" : nil)
                    Button("JavaScript Console") { browser.showWebConsole() }
                        .shortcut(taken["console"] == nil ? "view.console" : nil)
                    Button("Inspect Element") { browser.inspectWebElement() }
                        .shortcut(taken["pick"] == nil ? "view.inspect" : nil)
                    Button("Developer Mode") { browser.toggleDeveloperMode() }
                        .shortcut("view.developerMode")
                        .disabled(DevMode.host(of: browser.active?.pageAddress) == nil)
                    if browser.prefs.agents {
                        Divider()
                        Button("Notes for Agent") { browser.toggleNotes() }
                            .shortcut("view.agentNotes")
                            .disabled(!AgentNotes.can(browser.active))
                        Button("Compare With Before") { browser.toggleBefore() }
                            .shortcut("view.agentCompare")
                            .disabled(browser.active.map { BeforeAfter.shared.can($0) } != true)
                    }
                    // Only with a developer tools package installed (Settings ›
                    // About › Developer, see DevToolsPackages.swift).
                    if let package = DevToolsPackages.shared.primary, DevToolsPackages.shared.usable(package.offer.id) {
                        Divider()
                        ForEach(package.offer.menu, id: \.self) { item in
                            Button(item.title) { DevToolsPackages.shared.open(item.id, in: browser) }
                                .shortcut(taken[item.id])
                        }
                        .disabled(!(browser.active?.isWeb ?? false) || browser.active?.page != nil)
                    }
                }
                // The system's own item, which replacing the toolbar group
                // above took with it: ⌃⌘F did nothing (#1176). The key is
                // the Mac's, never offered in Settings › Shortcuts.
                Divider()
                Button(browser.fullScreen ? "Exit Full Screen" : "Enter Full Screen") {
                    (NSApp.keyWindow ?? browser.window)?.toggleFullScreen(nil)
                }
                .keyboardShortcut("f", modifiers: [.control, .command])
            }
            CommandMenu("Tabs") {
                Button("Back") { run("tabs.back") }
                    .shortcut("tabs.back")
                    .disabled(browser.filed()?.canGoBack != true)
                Button("Forward") { run("tabs.forward") }
                    .shortcut("tabs.forward")
                    .disabled(browser.filed()?.canGoForward != true)
                Divider()
                Button("Next Tab") { run("tabs.next") }
                    .shortcut("tabs.next")
                Button("Previous Tab") { run("tabs.previous") }
                    .shortcut("tabs.previous")
                // A small window has no row to go back along.
                Button("Previous Visited Tab") { browser.jumpTab(back: true) }
                    .shortcut("tabs.visitedBack")
                    .disabled(little != nil || !browser.canJumpTab(back: true))
                Button("Next Visited Tab") { browser.jumpTab(back: false) }
                    .shortcut("tabs.visitedForward")
                    .disabled(little != nil || !browser.canJumpTab(back: false))
                Button("Move Tab Up") { browser.nudgeTab(-1) }
                    .shortcut("tabs.moveUp")
                    .disabled(browser.active == nil)
                Button("Move Tab Down") { browser.nudgeTab(1) }
                    .shortcut("tabs.moveDown")
                    .disabled(browser.active == nil)
                Button("Search Tabs…") { browser.summon() }
                    .shortcut("tabs.search")
                Button("Show All Tabs") { browser.showAllTabs() }
                    .shortcut("tabs.all")
                    .disabled(browser.activeID == nil)
                Divider()
                if browser.prefs.splitView {
                    // The same key puts a pair apart: on a pair, the item
                    // says so, and the one below it without a key goes.
                    Button(browser.activeSplit == nil || browser.pickedSplit != nil ? "Split Current Page" : "Separate Split Tabs") {
                        browser.splitKey()
                    }
                        .shortcut("tabs.split")
                        .disabled(browser.active == nil || browser.active?.bench == true)
                    // The rest a step in: greyed for anybody not in a split.
                    Menu("Split View") {
                        // On a split with room: one more page, empty, beside
                        // the one with the keys (up to four).
                        if browser.activeSplit != nil {
                            Button("Add Page") { browser.addPaneToSplit() }
                                .shortcut("tabs.addPane")
                                .disabled(!browser.canAddPane)
                        }
                        let lying = browser.activeSplit?.axis == .vertical
                        Button(lying ? "Focus Upper Page" : "Focus Left Page") { browser.focusPane(onLeft: true) }
                            .shortcut(lying ? "tabs.focusUpperPane" : "tabs.focusLeftPane")
                            .disabled(browser.activeSplit == nil)
                        Button(lying ? "Focus Lower Page" : "Focus Right Page") { browser.focusPane(onLeft: false) }
                            .shortcut(lying ? "tabs.focusLowerPane" : "tabs.focusRightPane")
                            .disabled(browser.activeSplit == nil)
                        Button("Swap Pages") { browser.swapSplit() }
                            .shortcut("tabs.swapSplit")
                            .disabled(browser.activeSplit == nil)
                        Button("Rotate Split") { browser.rotateSplit() }
                            .shortcut("tabs.rotateSplit")
                            .disabled(browser.activeSplit == nil)
                        if browser.activeSplit == nil || browser.pickedSplit != nil {
                            Button("Separate Split Tabs") {
                                if let tab = browser.active { browser.detachSplit(tab) }
                            }
                            .shortcut("tabs.separateSplit")
                            .disabled(browser.activeSplit == nil)
                        }
                        Button((browser.activeSplit?.tabs.count ?? 2) > 2 ? "Close All Pages" : "Close Both Pages") { browser.closeSplit() }
                            .disabled(browser.activeSplit == nil)
                    }
                    Divider()
                }
                if let tab = browser.active {
                    let rows = browser.layout.showsPinRows
                    // Several picked with the tab in front: all of them, as
                    // their right-click menu does (#510).
                    let targets = browser.pinTargets()
                    if tab.pin == nil, targets.count > 1 {
                        Button("Pin \(targets.count) Tabs") { for each in targets { browser.pin(each) } }
                            .shortcut("tabs.pin")
                        if rows {
                            Button("Pin \(targets.count) Tabs as Rows") { for each in targets { browser.pin(each, listed: true) } }
                                .shortcut("tabs.pinRow")
                        }
                    } else if tab.pin == nil {
                        Button("Pin Tab") { browser.pin(tab) }
                            .shortcut("tabs.pin")
                            .disabled(!tab.isWeb || tab.shy)
                        if rows {
                            Button("Pin Tab as Row") { browser.pin(tab, listed: true) }
                                .shortcut("tabs.pinRow")
                                .disabled(!tab.isWeb || tab.shy)
                        }
                        // As in Arc: Pin Tab keeps it in this space, this puts it in every one.
                        if browser.prefs.sharesSquares && browser.pinnableSplit(tab) == nil {
                            Button("Add to Favorites") { browser.addToFavorites(tab) }
                                .disabled(!browser.favourable(tab))
                        }
                    } else {
                        // With Favorites on, a row of the space's own becomes
                        // a square as a favourite: the squares are those.
                        if rows && browser.pinsAsRows && tab.listed && !tab.everywhere {
                            Button("Add to Favorites") { browser.addToFavorites(tab) }
                                .disabled(!browser.favourable(tab))
                        } else if rows {
                            Button(tab.listed ? "Show Pin as Square" : "Show Pin as Row") { browser.setListed(tab, !tab.listed) }
                        }
                        if !(rows && tab.listed) {
                            Button("Change Letter") { browser.editLetter(tab) }
                        }
                        Button("Unpin Tab") { browser.unpin(tab) }
                            .shortcut(rows && tab.listed ? "tabs.pinRow" : "tabs.pin")
                    }
                }
                // Not a small window's page, which is no pin, nor the tab behind it.
                Button("Back to Pinned Page") { run("tabs.pinHome") }
                    .shortcut("tabs.pinHome")
                    .disabled(little != nil || browser.active.map(PinDouble.wandered) != true)
                Button("Rename Tab") { if let tab = browser.active { browser.beginTabRename(tab) } }
                    .shortcut("tabs.rename")
                    .disabled(browser.active == nil)
                Button("Duplicate Tab") { run("tabs.duplicate") }
                    .shortcut("tabs.duplicate")
                    .disabled(little != nil || !(browser.active?.isWeb ?? false))
                // Always offered: the switch that sent links from other apps
                // to a small window is gone (RetiredSettings), and this is
                // how a page gets one now.
                Button("Open in Small Window") {
                    if let tab = browser.active { browser.openInLittleWindow(tab) }
                }
                    .disabled(!(browser.active.map(browser.liftable) ?? false))
                Button("Copy Address") { run("tabs.copyAddress") }
                    .shortcut("tabs.copyAddress")
                    .disabled(!(little?.tab.isWeb ?? browser.canCopyAddress))
                Button("Copy as Markdown Link") { run("tabs.copyMarkdown") }
                    .shortcut("tabs.copyMarkdown")
                    .disabled(!(browser.filed()?.isWeb ?? false))
                Button("Copy Page as Markdown") { run("tabs.copyPage") }
                    .shortcut("tabs.copyPage")
                    .disabled(!(browser.filed()?.isWeb ?? false))
                Button("Paste and Go") { run("tabs.pasteAndGo") }
                    .shortcut("tabs.pasteAndGo")
                Divider()
                Button("Close Other Tabs") { if let tab = browser.active { browser.closeOthers(but: tab) } }
                    .shortcut("tabs.closeOthers")
                    .disabled(browser.tabs.count < 2)
                Button("Stop Sound in Tab") { run("tabs.mute") }
                    .shortcut("tabs.mute")
                // The tab in front can't sleep while it is looked at: this
                // goes back to the tab before it first, as ⌃Tab would.
                Button("Put to Sleep") { browser.sleepFront() }
                    .shortcut("tabs.sleep")
                    .disabled(browser.frontSleep == nil)
            }
            CommandMenu("Bookmarks") {
                // No card to edit one on over a small window.
                Button(little == nil && browser.pageKept ? "Edit Bookmark\u{2026}" : "Add This Page") { run("bookmarks.add") }
                    .shortcut("bookmarks.add")
                    .disabled(!(browser.filed()?.isWeb ?? false))
                Button("Bookmark All Tabs\u{2026}") { browser.bookmarkAllTabs() }
                    .shortcut("bookmarks.addAll")
                    .disabled(!browser.canBookmarkAllTabs)
                // An address you aren't on: one you were given (#848).
                Button("New Bookmark…") { browser.bookmarks.askNew() }
                Button("Show Bookmarks…") { browser.bookmarking = true }
                    .shortcut("bookmarks.show")
                Toggle("Show Bookmarks Bar", isOn: Binding(
                    get: { browser.prefs.bookmarksBar },
                    set: { on in withAnimation(Motion.glide) { browser.prefs.bookmarksBar = on } }
                ))
                .shortcut("bookmarks.bar")
                // The bookmarks themselves follow, put in by AppKit (see
                // BookmarkMenu in Bookmarks.swift).
            }
            CommandMenu("History") {
                Section("Recently Visited") {
                    RecentlyVisited(browser: browser, menu: browser.recentMenu)
                }
                let closed = browser.closedLines
                if !closed.isEmpty {
                    Section("Recently Closed") {
                        ForEach(closed) { ClosedRow(browser: browser, line: $0) }
                    }
                }
                // As Safari's iCloud Tabs: what is open on your iPhone and
                // other Macs, a menu each, opened here only when picked.
                if icloud.on, !icloud.devices.isEmpty {
                    Section("Tabs on Your Other Devices") {
                        ForEach(icloud.devices, id: \.id) { device in
                            // Its tab groups first, a menu each, as they
                            // are on that device (idea 1093), then the rest.
                            Menu(ICloudSync.title(device.tabs)) {
                                ForEach(Array(device.tabs.sections.enumerated()), id: \.offset) { _, section in
                                    if let group = section.group {
                                        Menu(group.name.isEmpty ? "Group" : group.name) {
                                            ForEach(section.pages, id: \.self) { page in elsewhere(page) }
                                            if browser.prefs.usesTabGroups {
                                                Divider()
                                                Button("Open All in Tab Group") {
                                                    let urls = section.pages.compactMap { URL(string: $0.url) }
                                                    if let id = browser.openInTabGroup(urls, named: group.name), let colour = group.colour {
                                                        browser.setTabGroupColour(id, to: colour)
                                                    }
                                                }
                                            }
                                        }
                                    } else {
                                        ForEach(section.pages, id: \.self) { page in elsewhere(page) }
                                    }
                                }
                            }
                        }
                    }
                }
                Divider()
                Button("Show History…") { browser.recalling = true }
                    .shortcut("history.show")
                Button("Downloads…") { browser.showDownloads(keyed: true) }
                    .shortcut("history.downloads")
                // The tabs that closed and the groups put away (Archive.swift):
                // there as History and Downloads are, with something in it or not.
                Button("Archive…") { browser.archiving = true }
                    .shortcut("history.archive")
                Divider()
                Button("Clear Browsing Data…") { browser.clearBrowsingData() }
                    .shortcut("history.clearData")
                // Asks how far back, as Safari's does (HistoryRange.swift).
                Button("Clear History…") { HistoryClearing.ask(in: browser) }
                    .shortcut("history.clear")
            }
            // Lun › About Lun, our own window with a What's New button
            // (About.swift); then Check for Updates…, as in any Mac app, and
            // What's New…, this version's card again (idea 968).
            CommandGroup(replacing: .appInfo) {
                Button("About Lun") { AboutWindow.show() }
                if Updater.available { UpdateMenuItem() }
                Button("What's New…") { WhatsNew.showAgain(in: browser) }
            }
            CommandGroup(after: .appSettings) {
                Button("Settings…") { browser.tuning = true }
                    .shortcut("app.settings")
                Button("Extensions…") { browser.showExtensions() }
                    .shortcut("app.extensions")
                Button("Welcome…") { browser.welcoming = true }
                    .shortcut("app.welcome")
                Button("Passwords…") { browser.managing = true }
                    .shortcut("app.passwords")
            }
            QuitAndHelp(browser: browser)
        }
    }
}

/// Quit Search, which can ask first (Settings › General), Help, and
/// Window › Keep Window on Top. One value, because a scene's
/// commands take at most ten.
private struct QuitAndHelp: Commands {
    /// The window in front's browser. Not observed, as the other menu
    /// toggles' isn't: the menu would be built again on every change of it.
    let browser: Browser

    var body: some Commands {
        CommandGroup(replacing: .appTermination) {
            Button("Quit Lun") {
                if Links.shouldQuit() { NSApp.terminate(nil) }
            }
            .keyboardShortcut("q", modifiers: .command)
        }
        CommandGroup(after: .windowArrangement) {
            Toggle("Keep Window on Top", isOn: Binding(
                get: { browser.alwaysOnTop },
                set: { browser.alwaysOnTop = $0 }
            ))
            .shortcut("view.alwaysOnTop")
            .disabled(browser.fullScreen)
        }
        CommandGroup(replacing: .help) {
            Button("Keyboard Shortcuts") { AddressCommand.page(.keyboard).run(on: browser) }
            // The site's own list, in a tab, as What's New… is.
            Button("What Lun Can Do") {
                browser.open(URL(string: "https://lunbrowser.com/#features")!, foreground: true)
            }
            Divider()
            Button("Send Feedback…") { Links.writeFeedback() }
            Button("\(SlowPage.title)…") { SlowPage.ask() }
        }
    }
}

/// A page, as a line in a menu: its icon if one is known, and its name.
private struct MenuLine: View {
    let title: String
    let url: URL

    var body: some View {
        if let icon = Favicons.shared.cached(for: url) {
            Label {
                Text(title)
            } icon: {
                Image(nsImage: MenuLine.small(icon))
            }
        } else {
            Text(title)
        }
    }

    /// The cached icon is sixty-four points across; a menu wants sixteen.
    private static func small(_ icon: NSImage) -> NSImage {
        let copy = icon.copy() as! NSImage
        copy.size = NSSize(width: 16, height: 16)
        return copy
    }
}

/// The base a sheet draws on, and the reason a panel is legible over a page
/// that has hidden its own cursor.
///
/// WebKit turns `cursor: none` into an AppKit cursor rect over the whole web
/// view. SwiftUI panels layered on top add no rect of their own, so when the
/// pointer crosses from the page into a sheet the invisible rect still wins,
/// and the sheet reads as empty air. This gives the sheet one arrow-sized
/// rect to win with, frontmost because its NSView sits above the web view
/// (a sheet is drawn by `.overlay { panels }` on `ContentView.body`).
struct CursorGround: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { CursorGroundView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class CursorGroundView: NSView {
    // Under a new tab's field too, where a click on the canvas is the
    // page's, not this view's.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }

    // The field's editor sets the I-beam from a tracking area of its own,
    // which a cursor rect doesn't answer: leaving the field onto the New
    // Tab page kept the I-beam until the pointer crossed something else
    // (#881). An update of this view's own puts the arrow back.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInActiveApp, .inVisibleRect],
                                       owner: self, userInfo: nil))
        window?.invalidateCursorRects(for: self)
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    // Re-arm the rect each time this view joins a window or changes size, so
    // AppKit notices it even if the pointer has not moved since the sheet
    // appeared. Without this the arrow only shows after a twitch.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.invalidateCursorRects(for: self)
    }

    // Only a new size, and once at the end of a live resize: laid out again
    // at every frame of one, the window's cursor rects were thrown away and
    // asked for again each time (#1636).
    private var armedSize: NSSize?

    override func layout() {
        super.layout()
        guard bounds.size != armedSize, !inLiveResize else { return }
        armedSize = bounds.size
        window?.invalidateCursorRects(for: self)
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        armedSize = bounds.size
        window?.invalidateCursorRects(for: self)
    }
}

private final class WeakWindow {
    weak var window: NSWindow?
}

/// A window's size, for a space's gradient to run across the whole of it
/// (washRoom): watched only by WashRoomed, so a resize runs again what
/// draws a gradient and not the window's whole view (#1636).
final class WindowRoom: ObservableObject {
    @Published var size: CGSize = .zero
}

/// The window's size handed down as washRoom, from a room ContentView holds
/// without watching.
private struct WashRoomed: ViewModifier {
    @ObservedObject var room: WindowRoom

    func body(content: Content) -> some View {
        content.environment(\.washRoom, room.size)
    }
}

/// The window's ground in the space's colour behind a page edge to edge,
/// for as long as that page leans.
private struct UnderLean: View {
    @ObservedObject var leans: PageLeans
    let browser: Browser

    var body: some View {
        if leans.on {
            ZStack {
                Palette.frame
                SpaceWash(browser)
            }
        }
    }
}

struct ContentView: View {
    @ObservedObject var browser: Browser
    /// ⌘S holding the stage at one size (Browser.holdPage).
    @ObservedObject private var hold: FoldHold

    init(browser: Browser) {
        self.browser = browser
        hold = browser.foldHold
    }
    /// An agent's page watched in this window's stage (AgentLab).
    @ObservedObject private var lab = AgentLab.shared
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }

    /// Its window, held weakly: the window holds this view's state, and
    /// held strongly back, a window closed for good was never freed.
    @State private var held = WeakWindow()
    private var window: NSWindow? { held.window }
    @State private var resting: RestingLights?
    /// The room the page leaves for the column and the strip when it isn't
    /// the chrome's own, set without animation: while the column's edge is
    /// held, and as ⌘S folds the column away under Reduce Motion (see
    /// `make(room:after:)`). Nil otherwise: the page is laid out with the
    /// chrome, at every frame as it moves.
    @State private var room: CGSize?
    /// The card's gap on the far side and along the bottom the page is laid
    /// out to leave, set with `room`; nil follows `farGap`.
    @State private var farRoom: CGFloat?
    @Environment(\.displayScale) private var displayScale
    @State private var immersionRevision = 0
    /// The window's width, for a side panel that leaves the page some room:
    /// kept only while there is one (`measured`).
    @State private var across: CGFloat = 0
    /// The window's size, for a space's gradient to run across the whole
    /// window. Held, not watched: as state here, every frame of a resize ran
    /// this whole body again for the gradients alone (#1636); WashRoomed
    /// hands it to them.
    @State private var windowRoom = WindowRoom()
    /// Whether a page leans under a swipe. Held, not watched, the same way.
    @State private var leans = PageLeans()
    /// The column's and the side panel's widths while their edges are held.
    @StateObject private var edges = HeldEdges()


    /// The window: room at the top, one stage for the page, and the row when
    /// there is one.
    private var window_: some View {
        ZStack(alignment: sideOnRight ? .topTrailing : .topLeading) {
            // Black while a page has the screen, so the frame of our own window
            // that survives the transition is not a white band across the top.
            // With the tabs down the side, the ground the page's card and the
            // column sit on (see CardEdge).
            if fullscreenTab != nil {
                Color.black
            } else if browser.glassy {
                GlassGround(browser)
            } else {
                cards || topCard ? Palette.frame : Palette.ground
            }
            // As cards, the column, the bookmarks bar and the gaps around the
            // page share that ground, so the space's colour washes all of it
            // alike. Edge to edge the column and the strip bring their own.
            if (cards || topCard) && !browser.glassy { SpaceWash(browser) }
            // Edge to edge what is behind the page is never seen, but as it
            // leans under a swipe: then the same ground, not a strip of the
            // page's white.
            if !cards, !topCard, !browser.glassy, fullscreenTab == nil {
                UnderLean(leans: leans, browser: browser).mask { Color.black.padding(pageInsets) }
            }

            // One stage, always. It starts beside the column and under the
            // strip, not behind them — a page sliding beneath floating chrome
            // is a browser showing off, and it costs a compositing pass.
            //
            // When ⌘S slides the column or the strip, this stage is held at
            // the larger of its two sizes (Browser.holdPage), so nothing
            // here is laid out again, and the pages in it go with the card:
            // each is given a new size as soon as WebKit has drawn it at
            // the last, and one too slow for that is carried along at the
            // size it has (PageRide). Given every frame's size, a heavy page
            // kept WebKit 10 to 20 frames behind, the column skipping frames
            // and the page snapping into place after it; held still and
            // only cut, it took no part in the slide at all.
            //
            // With the tabs down the side the page is a card on the window's
            // ground: a gap on the far side and along the bottom here, at the
            // top and on the column's side in the room (see chrome). Two pages
            // side by side are a card each (see PaneStage).
            //
            // The card itself — its clip, ground and edge — is drawn where
            // the column and the gaps leave it at every frame of a ⌘S: a
            // page given its room before the column slides away reached
            // past the window's far edge with the card's own round corners,
            // and the card's edge was seen to grow out of the window and
            // come back. Folded
            // away, the card is the whole window, edge to edge, its corners
            // square; it grows into that and back with the column's slide.
            //
            // Where the page is laid out now, for ⌘S to keep it there
            // (FoldHold): written down, not published.
            let _ = (hold.laid = (roomed, laidFar, laidPanel))
            stage
                // For the glow under a page with nothing to show yet (Hearth).
                .environment(\.spaceTint, browser.washSpace.tint)
                .modifier(DevToolsStage(browser: browser))
                // A line along the page's top says the page is coming, as
                // Arc's (idea 269), clear of the card's round corners: with
                // the tabs folded away, where nothing else said it, and with
                // them in sight too, where it is in the line of sight and
                // says how far along the page is (#1650, idea 1281). Only
                // with its switch on (Settings › Appearance), off by default.
                .overlay(alignment: .top) {
                    if browser.prefs.showsLoadingLine, fullscreenTab == nil, let tab = browser.active {
                        TabLoadingLine(tab: tab, nav: tab.nav, tint: browser.washSpace.tint)
                            .padding(.horizontal, cardCorner)
                            // Along what is seen of the page, under the bars
                            // brought down over its top.
                            // Clear of the row's colour over the page's first pixel.
                            .offset(y: revealed + (joined ? 1 / max(displayScale, 1) : 0))
                    }
                }
                .padding(.leading, sideOnRight ? laidFar + laidPanel : 0)
                .padding(.trailing, sideOnRight ? 0 : laidFar + laidPanel)
                .padding(.bottom, laidFar)
                .padding(.leading, sideOnRight ? 0 : roomed.width)
                .padding(.trailing, sideOnRight ? roomed.width : 0)
                .padding(.top, roomed.height)
                // The page laid out at a room of its own (`room`), wider or
                // narrower than the card, is carried so that it stays in the
                // middle of the card across: what is in the middle of a page
                // stays in the middle of what is seen of it. Laid out with
                // the card, as it is unless the column's edge is held, the
                // two offsets are the same and cancel out. Down, its top
                // stays at the card's top.
                //
                // In two: where the card is now, which moves with the column,
                // and where the page was laid out, which changes at once and
                // must not take the first one's motion with it.
                // On whole pixels as it slides: between them, the page was
                // drawn resampled, soft, for the length of the slide.
                //
                // Not while the column's edge is held: the hand is on that
                // edge, and the page stays against it, as it always did,
                // rather than being cut on that side by half of what the
                // edge has moved (ColumnDragTests).
                //
                // Nor while ⌘S slides the column (Browser.holdPage): the
                // stage holds still where it was laid out, and puts its
                // pages where the card is itself (PaneStage.Ride).
                .modifier(PixelOffset(offset: foldHeld ? .zero
                                        : CGSize(width: edgeHeld ? (sideOnRight ? farGap : chrome.width)
                                                                 : (cardLeading - cardTrailing) / 2,
                                                 height: chrome.height),
                                      scale: displayScale))
                .modifier(PixelOffset(offset: foldHeld ? .zero
                                        : CGSize(width: edgeHeld ? -(sideOnRight ? laidFar : roomed.width)
                                                                 : -(laidLeading - laidTrailing) / 2,
                                                 height: -roomed.height),
                                      scale: displayScale))
                // Held, the page's room changes at once, never with the
                // slide: a page laid out at every frame of it is what the
                // hold is for.
                .transaction { if foldHeld { $0.animation = nil } }
                .modifier(CardEdge(on: topCard || rowsInCard, insets: revealedCard,
                                   corner: cardCorner, scale: displayScale, page: browser,
                                   leans: leans, pageTop: pageInsets.top))
                // The page's own view cut to the card, on the same frames.
                // With no card too, while the edge of a column on the right
                // is held on glass: the page stays where it is then (above)
                // and the column comes over it, and a column on glass has
                // no ground of its own, so its titles lay over the page's
                // last points until the edge was let go (ColumnDragTests).
                .modifier(CardClip(card: pageInsets, corner: cardCorner, scale: displayScale,
                                   on: cards || topCard || foldHeld || (edgeHeld && sideOnRight && browser.glassUnder),
                                   squareTop: topCard || rowsInCard, centred: !edgeHeld, cut: revealed,
                                   laid: foldHeld ? laidInsets : nil, goal: pageInsets, whole: foldHeld && hold.whole))

            // An extension's side panel, on the side away from the column
            // (see SidePanel.swift); two pages in Split View share what's left.
            // Laid out where it stands and carried in from beyond the
            // window's edge by as much as the page still has to give it
            // (Browser.slidePanel): the holder is always here, for the way to
            // start before the panel does, and the panel in it until it has
            // slid away again. Under Reduce Motion it fades in its place, by
            // itself: on the stack, the page beside it would be resized
            // through every frame of the fade.
            ZStack {
                if panelUp || hold.closing != nil { sidePanel }
            }
            // As wide as the window empty too: with the column on the right it
            // stood at that edge, and came across the window as it filled.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transaction(value: panelUp) { if Motion.reduced { $0.animation = Motion.dissolve } }
            .modifier(PixelOffset(offset: panelUp || Motion.reduced ? .zero
                                    : CGSize(width: sideOnRight ? -panelTakes : panelTakes, height: 0),
                                  scale: displayScale))

            // The column of tabs is Fold's, in its place beside the page or
            // folded away (see Fold.swift).

            // Brought down over the page in full screen (`revealed`), the bars
            // take every press on them: between their buttons and round them
            // it went on to the page beneath, and followed a link there.
            if revealed > 0 {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .accessibilityHidden(true)
                    .frame(height: chrome.height)
                    .padding(.leading, sideOnRight ? farGap + panelRoom : chrome.width)
                    .padding(.trailing, sideOnRight ? chrome.width : farGap + panelRoom)
                    .offset(y: revealed)
            }

            if !browser.sidebar, !browser.folded, fullscreenTab == nil {
                TabBar(browser: browser)
                    .environment(\.greys, topCard ? .frame : .white)
                    .environment(\.spaceTint, browser.washSpace.tint)
                    .offset(y: revealed)
                    .transition(.bar(.top))
            }
            if addressRow > 0 {
                AddressRow(browser: browser)
                    .padding(.horizontal, topCard ? 8 : 4)
                    .frame(height: addressRow)
                    .padding(.leading, farGap)
                    .padding(.trailing, farGap + panelRoom)
                    .padding(.top, band)
                    .offset(y: revealed)
                    .zIndex(2)
                    .transition(.opacity)
            }

            // Clear of the edge that brings an auto-hidden sidebar back.
            let side = chrome.width + (browser.tabsAway && browser.prefs.sideHides ? Fold.hiddenEdge : 0)
            // In the card they stop where it does, short of the side panel.
            let far = farGap + (rowsInCard ? panelRoom : 0)

            // The address above the page with the tabs down a side
            // (Toolbar.swift): the page's card's first row, or across the
            // page edge to edge.
            if toolbarShown {
                // With the window's buttons at its start, it runs from the
                // window's own edge, under them.
                Toolbar(browser: browser, prefs: browser.prefs, inCard: rowsInCard, lights: browser.rowKeepsLights,
                        tints: joined, overBar: barShown)
                    .padding(.leading, sideOnRight ? far : browser.rowKeepsLights ? chrome.width : side)
                    .padding(.trailing, sideOnRight ? side : far)
                    .padding(.top, rowsTop)
                    .offset(y: revealed)
                    .zIndex(2)
                    .transition(.opacity)
            }

            // The bookmarks bar, under the strip, the row above, or beside
            // the column's top — there on the window's ground above the
            // page's card, or on the page's own under its address, and no
            // wider.
            if barShown {
                // In the page's colour with the row above it, not a band of
                // the window's ground between the row and its page.
                InPageColour(tint: joined ? browser.active?.tint : nil) { colour in
                    BookmarksBar(browser: browser, bookmarks: browser.bookmarks, onFrame: cards && !toolbarShown,
                                 page: colour, inCard: rowsInCard)
                }
                    .padding(.leading, sideOnRight ? far : side)
                    .padding(.trailing, sideOnRight ? side : far)
                    .padding(.top, rowsTop + band + addressRow + toolbarHeight)
                    .offset(y: revealed)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .background { fullscreenWatch }
        .background { GeometryReader { geo in Color.clear.onAppear { measured(geo.size) }
            .onChange(of: geo.size) { _, size in measured(size) } } }
        .onChange(of: panelUp) { _, up in if up { measured(windowRoom.size) } }
        .animation(Motion.glide, value: browser.sidebar)
        .animation(Motion.glide, value: browser.prefs.sidePosition)
        .onChange(of: chrome) { old, new in make(room: new, after: old) }
        // The column's edge let go where it was: the page its room at last.
        .onChange(of: edges.side == nil) { _, free in
            guard free, room != nil || farRoom != nil else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                room = nil
                farRoom = nil
            }
        }
        // ⌘S folding the column under Reduce Motion: the page its room
        // now, the column still out over it, its far side past the window's
        // edge, until WebKit has drawn it there (Browser.toggleFold);
        // called off, the column's room back.
        .onChange(of: browser.foldingAway) { _, away in
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if away, sidebar {
                    // Edge to edge once folded: the whole window, at once.
                    room = CGSize(width: foldedWidth, height: cards && !barShown && !toolbarShown ? 0 : roomed.height)
                    farRoom = 0
                } else {
                    room = nil
                    farRoom = nil
                }
            }
        }
    }

    // One page or a split's, on a stage that is never rebuilt from one tab
    // to the next (see PaneStage.swift).
    @ViewBuilder
    private var stage: some View {
        if lab.shownIn == ObjectIdentifier(browser) {
            // An agent's page, picked under its card: in the page's place
            // until you go back to a tab of yours.
            AgentStageHost()
                .clipShape(RoundedRectangle(cornerRadius: cardCorner, style: .continuous))
                .environment(\.spaceTint, browser.washSpace.tint)
        } else {
            SplitStage(browser: browser, ahead: browser.ahead, corner: cardCorner, squareTop: topCard || rowsInCard,
                       joined: joined, barsAbove: barsAbove, immersed: fullscreenTab?.id, leans: { [leans] in leans.on = $0 })
        }
    }

    /// What the column and the strip take from the page right now: animated
    /// as they come and go. With the page as a card, the column folded away
    /// still leaves the card's gap, and so does the top, unless the row above
    /// the page or the bookmarks bar is there: beside the card the bar takes
    /// the gap's place, inside it (`rowsInCard`) the rows come after it.
    private var chrome: CGSize {
        let bar = barShown ? BookmarksBar.height : 0
        if cards {
            // Folded away, edge to edge (see `edgeToEdge`).
            let gap = edgeToEdge ? 0 : Metrics.cardGap
            let top = toolbarHeight + bar
            return CGSize(width: sidebar ? sideWidth : gap,
                          height: rowsInCard ? gap + top : top > 0 ? top : gap)
        }
        return CGSize(width: sidebar ? sideWidth : topCard ? Metrics.cardGap : 0, height: band + addressRow + toolbarHeight + bar)
    }

    /// The page as a card under the tabs across the top (Browser.standsOnCard).
    private var topCard: Bool { browser.standsOnCard && fullscreenTab == nil }

    /// The address's own row under those tabs: none of it folded away.
    private var addressRow: CGFloat {
        browser.showsAddressRow && fullscreenTab == nil ? Metrics.addressRow : 0
    }

    /// The column's width folded away: the room ⌘S gives the page before
    /// the column slides (see Browser.toggleFold).
    private var foldedWidth: CGFloat { 0 }

    /// The column folded away with the page as a card: the card takes the
    /// whole window, with no gap around it and square corners. A folded
    /// column out for a look has it back beside it (Browser.tabsAway).
    private var edgeToEdge: Bool { cards && browser.tabsAway }

    /// The card's corners: square edge to edge.
    private var cardCorner: CGFloat { (cards && !edgeToEdge) || topCard ? Metrics.cardRadius : 0 }

    /// Where the card lies in the window, animated with the column: what
    /// the column and the strip take, and the gaps beyond.
    private var cardInsets: EdgeInsets {
        let far = farGap + panelRoom
        // The rows above the page inside the card: the card starts above them.
        return EdgeInsets(top: topCard ? band : rowsInCard ? rowsTop : chrome.height, leading: sideOnRight ? far : chrome.width,
                          bottom: farGap, trailing: sideOnRight ? chrome.width : far)
    }

    /// What the menu bar brought down in full screen takes from the top
    /// (FullScreenReveal), where there are bars to bring down with it. The
    /// bars and the card's top come down over the page by that much, as
    /// Safari's do; the page itself stays where it is, laid out as it was,
    /// its top cut under them (#449). Pushed down with them, it jumped and
    /// was laid out again each time the pointer went to the top.
    private var revealed: CGFloat { fullscreenTab == nil ? browser.revealPush : 0 }

    /// The card with its top brought down with the bars.
    private var revealedCard: EdgeInsets {
        var insets = cardInsets
        insets.top += revealed
        return insets
    }

    /// The page in that card: under the address row and the bookmarks bar,
    /// where the card has them for its top.
    private var pageInsets: EdgeInsets {
        var insets = cardInsets
        insets.top = chrome.height
        return insets
    }

    /// The far gap the page is laid out to leave (see `farRoom`).
    private var laidFar: CGFloat { farRoom ?? (foldHeld ? hold.far : nil) ?? farGap }

    /// What the card leaves at each side right now, animated with the
    /// column, and what the page was laid out to leave there: the page is
    /// carried by half the difference, so it stays in the card's middle.
    /// The column's edge is being dragged: the page keeps to that edge.
    private var edgeHeld: Bool { edges.side != nil }
    /// ⌘S sliding the column, the stage held at one size (Browser.holdPage).
    private var foldHeld: Bool { hold.on && !edgeHeld }
    /// Where the page is laid out in the window, not animated: what the
    /// card is cut from while the page is held.
    private var laidInsets: EdgeInsets {
        EdgeInsets(top: roomed.height, leading: sideOnRight ? laidFar + laidPanel : roomed.width,
                   bottom: laidFar, trailing: sideOnRight ? roomed.width : laidFar + laidPanel)
    }
    private var cardLeading: CGFloat { sideOnRight ? farGap : chrome.width }
    private var cardTrailing: CGFloat { sideOnRight ? chrome.width : farGap }
    private var laidLeading: CGFloat { sideOnRight ? laidFar : roomed.width }
    private var laidTrailing: CGFloat { sideOnRight ? roomed.width : laidFar }

    /// The column's width: the setting, or where its edge is while held.
    private var sideWidth: CGFloat { edges.side ?? browser.layout.columnWidth }

    /// The page as a card on the window's ground: with the tabs down the
    /// side, the column out or folded away, the switch on, and neither the
    /// window nor a page filling the screen (see Browser.asCards).
    private var cards: Bool {
        browser.asCards && fullscreenTab == nil
    }

    /// The card's gap on the side away from the column, and along the bottom.
    private var farGap: CGFloat { (cards && !edgeToEdge) || topCard ? Metrics.cardGap : 0 }

    /// The side panel is up: an extension's page in it, the tab in front one
    /// that extension may see, and no page filling the screen.
    private var panelUp: Bool {
        browser.sidePanelShown && browser.sidePanel != nil && !browser.sidePanelHeld && fullscreenTab == nil
    }

    /// The window's size, measured: the gradients' at once (WashRoomed), and
    /// the width here only while the side panel is up, the one thing in
    /// this body that asks for it.
    private func measured(_ size: CGSize) {
        if windowRoom.size != size { windowRoom.size = size }
        if panelUp, across != size.width { across = size.width }
    }

    /// The side panel's width as drawn: as you left it, or narrower in a
    /// window too narrow to keep 320 points of page beside it.
    private var panelWidth: CGFloat {
        let asked = edges.panel ?? browser.prefs.sidePanelWidth
        // The width as WindowRoom has it, which is right as the panel starts
        // to open: `across` is written a turn later, and in a narrow window
        // the panel changed its width on the way in. Asked all the same, for
        // a resize to reach this.
        guard across >= 0, windowRoom.size.width > 0 else { return asked }
        // Not less for what the column's edge gives: the page would be laid
        // out again for it.
        let left = windowRoom.size.width - (chrome.width - edges.given) - farGap * 2 - 320
        return max(240, min(asked, left))
    }

    /// What the side panel takes from the page: its width, and the card's
    /// gap before it with the page as a card, or its hairline edge to edge.
    /// Folded away, the panel goes edge to edge with the page.
    private var panelRoom: CGFloat { panelUp ? panelTakes : 0 }
    private var panelTakes: CGFloat { panelWidth + (panelCard ? Metrics.cardGap : 1) }
    /// The room the page is laid out to leave it, not animated: as the panel
    /// opens, what it left before (FoldHold.panel).
    private var laidPanel: CGFloat { (foldHeld ? hold.panel : nil) ?? panelRoom }

    /// The side panel as a card: as the page is.
    private var panelCard: Bool { (cards && !edgeToEdge) || topCard }

    private var sidePanel: some View {
        SidePanelBeside(browser: browser, prefs: browser.prefs, onLeft: sideOnRight,
                        card: panelCard, width: panelWidth, onDrag: { [edges] in edges.panel = $0 })
            .padding(.top, cardInsets.top)
            .padding(.bottom, farGap)
            .padding(sideOnRight ? .leading : .trailing, farGap)
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: sideOnRight ? .topLeading : .topTrailing)
            // Sliding away, it is closed: nothing in it to press.
            .allowsHitTesting(panelUp)
            .transition(Motion.reduced ? .opacity : .identity)
    }

    /// The top bar is up when the tab and fold allow it, there are bookmarks,
    /// and the page isn't filling the screen.
    private var barShown: Bool {
        browser.bookmarksBarForTab && !browser.layout.sideBookmarks && !browser.bookmarks.isEmpty
            && fullscreenTab == nil
    }

    /// The row above the page is up (Preferences.toolbar): not while a page
    /// fills the screen.
    private var toolbarShown: Bool {
        browser.layout.toolbar && fullscreenTab == nil
    }

    /// The rows above the page take its colour (PageColour.swift), and it
    /// stands square against them: with the choice on, colour or none, so
    /// that a page's corners don't change as its colour comes. An agent's
    /// page in the tab's place has none read.
    private var joined: Bool {
        browser.prefs.pageColourAddress && toolbarShown && lab.shownIn != ObjectIdentifier(browser)
    }

    /// Something of Lun's lies right along the page's top: the card's own
    /// first rows or, edge to edge, whatever is above the page.
    private var barsAbove: Bool {
        topCard || rowsInCard || cardCorner == 0 && chrome.height + revealed > 0
    }

    private var toolbarHeight: CGFloat {
        guard toolbarShown else { return 0 }
        return rowsInCard ? Toolbar.inCard : Toolbar.height
    }

    /// The address above the page, and the bookmarks bar under it, inside
    /// the page's card as its first rows (see Toolbar), not on the window's
    /// ground above it: as under the tabs across the top (`topCard`).
    private var rowsInCard: Bool {
        toolbarShown && cards && !edgeToEdge
    }

    /// Where those rows start: at the card's top, a gap down from the
    /// window's.
    private var rowsTop: CGFloat { rowsInCard ? Metrics.cardGap : 0 }

    /// The room the page is laid out to leave them, which is not animated.
    private var roomed: CGSize { room ?? (foldHeld ? hold.room : nil) ?? chrome }

    /// The room the page is laid out to leave while the column's edge is
    /// held, given the one it is laid out to now: the narrowest column's,
    /// once, or nil where it already is. The edge never holds the column
    /// narrower than `least`, what it gives past its narrowest counted
    /// (SideBar.leastDrawn): past the line it narrows to icons, which lets
    /// it go.
    static func heldRoom(laid: CGSize, least: CGFloat = Metrics.sideMin) -> CGSize? {
        laid.width > least ? CGSize(width: least, height: laid.height) : nil
    }

    private var sideOnRight: Bool {
        browser.sidebar && browser.prefs.sidePosition == .right
    }

    /// The page laid out with the chrome, at every frame as it comes or
    /// goes (see the stage), unless the column's edge is held.
    private func make(room new: CGSize, after old: CGSize) {
        var still = Transaction()
        still.disablesAnimations = true
        // The column's edge held: the page slides with it rather than being
        // laid out again at every width it goes through. It is laid out
        // once, as wide as the narrowest column would leave it, so its far
        // side always runs past the card's, which cuts it. Resized every 40
        // points as the edge went narrower, the page caught up a frame late
        // each time and its far side jumped. Let go, it is resized once, to
        // its room (above).
        // ⌘S sliding the column: the page's room is FoldHold's.
        if foldHeld { return }
        if edges.side != nil, new.height == (room ?? old).height, new.width > Metrics.cardGap {
            if room == nil { withTransaction(still) { room = old } }
            // Taken at its widest and pulled on, the page needs no more room
            // than it has: it isn't laid out at all.
            guard new.width < Metrics.sideMax,
                  let held = ContentView.heldRoom(laid: roomed, least: SideBar.leastDrawn(narrows: browser.prefs.narrowsToIcons))
            else { return }
            withTransaction(still) { room = held }
            return
        }
        guard room != nil || farRoom != nil else { return }
        withTransaction(still) {
            room = nil
            farRoom = nil
        }
    }

    /// Everything that rises from the bottom edge to say one thing.
    private var bars: some View {
        VStack(spacing: 8) {
            announcement
            // A coding agent's question; never anything over the page once
            // it is answered (AgentBanner).
            AgentBar(browser: browser)
            // A step it holds in a tab of yours in front, before it
            // submits (AgentAsk).
            AgentSubmitQuestion(browser: browser)
            // Its plan for your tabs, before any of them moves (AgentArrange).
            AgentArrangeQuestion(browser: browser)
            if let ask = browser.asking, ask.screen, !browser.asksInLittle {
                ScreenQuestion(browser: browser, ask: ask)
                    .transition(.bar(.bottom))
            }
            StoreOffer(browser: browser)
            // After a tab was moved to another space: a rule to send its
            // site there (SpaceRoutes.offer).
            RuleOfferBar(browser: browser)
            // The first page to stay bright in a dark Lun, once.
            DuskOfferBar(browser: browser)
            if browser.veiling {
                hint("Click anything to hide it   ⌥-click all like it   ↑↓ wider, narrower   ⌘Z undo   esc done")
                    .transition(.bar(.bottom))
            }
            // Under the rest, which come and go over it.
            if fullscreenTab == nil { SavingLine() }
        }
        .padding(.bottom, 30)
        .modifier(OverFoot(browser: browser))
        .animation(Motion.settle, value: browser.veiling)
        .animation(Motion.settle, value: browser.asking)
        .animation(Motion.settle, value: browser.offering)
        .animation(Motion.settle, value: browser.ruleOffer)
    }

    /// What the site asks, and the password to save: under its address, where
    /// what it is asked of is said. With no address in sight, at the top of
    /// the page, in the middle.
    private var siteQuestions: some View {
        // Above the page, the address is there with the column out or away.
        let beside = browser.sidebar && !browser.tabsAway && !browser.layout.iconColumn && fullscreenTab == nil
            && !toolbarShown
        let row = addressRow > 0 || toolbarShown
        return VStack(alignment: beside && sideOnRight ? .trailing : .leading, spacing: 8) {
            if let ask = browser.asking, !ask.screen, !browser.asksInLittle {
                CaptureQuestion(browser: browser, ask: ask)
                    .transition(.card(from: .top))
            }
            if let offer = browser.offering {
                PasswordOffer(browser: browser, offer: offer)
                    .transition(.card(from: .top))
            } else if let offer = browser.cardOffering {
                CardSaveOffer(browser: browser, offer: offer)
                    .transition(.card(from: .top))
            }
        }
        .padding(.top, beside ? layout.strip + (browser.prefs.addressLine ? browser.layout.sideRow + 8 : 0)
                 : row ? rowsTop + band + addressRow + toolbarHeight + 4 : band + 12)
        .padding(.horizontal, beside ? Metrics.sideInset : row ? farGap + 8 : 0)
        // Past the column, where the row above the page starts.
        .padding(sideOnRight ? .trailing : .leading, toolbarShown ? chrome.width - farGap : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity,
               alignment: beside ? (sideOnRight ? .topTrailing : .topLeading) : row ? .topLeading : .top)
        .animation(Motion.settle, value: browser.asking)
        .animation(Motion.settle, value: browser.offering)
        .animation(Motion.settle, value: browser.cardOffering)
        .ignoresSafeArea()
    }

    /// The column beside a field drawn on the whole window, which stands in
    /// the middle of the page next to it (Omnibox.place): none while it is folded away.
    private var fieldColumn: (width: CGFloat, far: CGFloat, onRight: Bool) {
        sidebar ? (sideWidth, farGap, sideOnRight) : (0, 0, sideOnRight)
    }

    /// The address field: raised over a page by ⌘L or ⌘K, and standing on its
    /// own whenever a tab has nowhere to be yet.
    @ViewBuilder
    private var field: some View {
        // SplitStage draws the fields in its panes. The ones over the whole
        // window are drawn here instead, one of them only, for the keys.
        if browser.fieldOnWindow {
            // Settings › The field in the middle of the window: over the
            // whole window, as Arc's, in place of the page's (idea 753).
            Omnibox(browser: browser, over: true, high: true, column: fieldColumn)
        } else if browser.blankFieldOnWindow {
            // An empty tab's field: the page's height, placed beside the
            // column as ⌘T's is (#919, #1396).
            ZStack {
                if browser.fieldShowing {
                    CursorGround()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                }
                Omnibox(browser: browser, over: false, fitted: true, tab: browser.activeID, column: fieldColumn)
            }
            .padding(.top, chrome.height)
            .padding(.bottom, farGap)
        }
    }

    /// What still comes over the page. Settings, History, Downloads,
    /// Bookmarks, Passwords and Bring Things Over are tabs of their own now
    /// (see InternalPages.swift), and the release notes are on
    /// lunbrowser.com (WhatsNew.swift); what is left here comes before
    /// there are tabs (Welcome) or is asked for.
    @ViewBuilder
    private var panels: some View {
        if browser.welcoming {
            WelcomePanel(browser: browser, prefs: browser.prefs)
                .ignoresSafeArea()
        }
        // A Boost file opened (BoostShare.swift).
        if let file = browser.receiving {
            sheet {
                BoostReceiveCard(file: file, replaces: SiteStyles.shared.boosted(file.site),
                                 add: { browser.addReceived() }, close: { browser.receiving = nil })
            } close: { browser.receiving = nil }
        }
        if let host = browser.boosting {
            // No dimming: the whole point is to keep looking at the page
            // while it changes, and while the list offers to put things
            // back on it.
            ZStack(alignment: .topTrailing) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { browser.boosting = nil }
                BoostPlace(browser: browser, host: host, top: layout.strip + addressRow + toolbarHeight + 8)
                    .id(host)
                    .transition(.card(from: .top))
            }
            .ignoresSafeArea()
            .transition(.opacity)
        }
    }

    /// The ⌃Tab switcher, small windows' moons included. Its own property:
    /// written inline, body is more than the type checker will take.
    private var switcherOverlay: some View {
        TabSwitcherOverlay(
            switcher: browser.tabSwitcher,
            tab: { [browser] id in browser.tabs.first { $0.id == id } ?? LittleWindow.holding(id)?.tab },
            current: browser.activeID,
            glass: browser.panelGlass,
            pick: { [browser] id in browser.commitTabSwitch(picking: id) }
        )
        .modifier(PinchedGrid(pinch: browser.pinch, stage: .init(insets: pageInsets, corner: cardCorner,
                                                                 squareTop: topCard || rowsInCard)))
    }

    /// The window held, dressed and named for the page in front (see
    /// WindowTitle.swift), which it offers to your other devices too (see
    /// Handoff.swift).
    private var windowSetup: some View {
        ZStack {
            WindowSetup(ready: setUp)
            if let tab = browser.active {
                // Not the window a view leaving it (Browsers.rehost)
                // was in: its name and its Handoff are the next browser's.
                let window = browser.window === window ? window : nil
                WindowTitle(tab: tab, window: window).id(tab.id)
                Handoff(tab: tab, prefs: browser.prefs, window: window).id(tab.id)
            }
        }
        // With no tab in front, nothing stays offered from the last one.
        .onChange(of: browser.activeID) { _, id in
            // Not from a window this view is leaving (Browsers.rehost).
            if id == nil, let window, browser.window === window { Handoff.offer(nil, in: window) }
        }
    }

    var body: some View {
        let _ = Bench.count("content")
        window_
            // The window's own layer stays where it is as the menu bar comes
            // down in full screen: its bars come down by themselves, over the
            // page (`revealed`). What is over it here moves down whole.
            .padding(.top, -browser.revealPush)
            // The column folded away, and out again at the edge (see Fold.swift).
            .overlay(alignment: sideOnRight ? .trailing : .leading) {
                if fullscreenTab == nil {
                    Fold(browser: browser, prefs: browser.prefs, onDrag: { [edges] in edges.side = $0 },
                         underBars: revealed > 0 && chrome.height >= Fold.top)
                }
            }
            // With the column folded away: back, forward and the address,
            // down from the top edge (see EdgeBar.swift).
            .overlay(alignment: .top) {
                if fullscreenTab == nil {
                    EdgeBar(browser: browser, state: browser.edgeBar, wanted: browser.edgeBarWanted)
                }
            }
            .overlay(alignment: .bottom) { bars }
            .overlay { siteQuestions }
            .overlay {
                // Over the page only: the column, the strip and the bookmarks
                // bar stay as they are, uncovered and in reach.
                PeekLayer(browser: browser, corner: cardCorner, squareTop: topCard || rowsInCard || joined,
                          gap: farGap, panel: panelUp ? panelWidth : 0, farLeft: sideOnRight)
                    .padding(.leading, sideOnRight ? 0 : chrome.width)
                    .padding(.trailing, sideOnRight ? chrome.width : 0)
                    .padding(.top, chrome.height)
                    // From the window's own top edge, as the page is:
                    // the title bar's band is page too.
                    .ignoresSafeArea()
            }
            .overlay { field }
            // The card for a new space with the column as icons: too narrow
            // for its name and field, it comes over the page, beside the
            // column, as wide as it is anywhere else (idea 835).
            .overlay(alignment: sideOnRight ? .topTrailing : .topLeading) {
                Group {
                    if browser.makingSpace, sidebar, browser.layout.iconColumn {
                        NewSpaceCard(browser: browser)
                            .frame(width: 260)
                            .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.float, style: .continuous))
                            .padding(sideOnRight ? .trailing : .leading, sideWidth + 12)
                            .padding(.top, 60)
                            .transition(.card(from: sideOnRight ? .topTrailing : .topLeading))
                    }
                }
                // As every other card comes: it appeared in a frame.
                .animation(Motion.settle, value: browser.makingSpace)
            }
            .overlay { panels }
            // A new download's file on its way to the downloads button.
            // Only with Settings › Appearance › Motion › Animate downloads on:
            // off, nothing here watches the downloads at all.
            .overlay {
                if browser.prefs.animatesDownloads || browser.downloadsEdge {
                    DownloadFlightLayer(browser: browser, fetches: browser.fetches, onRight: sideOnRight)
                }
            }
            .overlay { switcherOverlay }
            .overlay(alignment: .topTrailing) {
                if let job = browser.fileImport {
                    ImportProgress(browser: browser, job: job)
                        .transition(.card(from: .topTrailing))
                }
            }
            .animation(Motion.settle, value: browser.fileImport != nil)
            // One gradient across the column, the bars and the ground alike.
            .modifier(WashRoomed(room: windowRoom))
            // And as strongly, Subtle, Rich or Vivid, as the space on screen asks.
            .environment(\.washStrength, browser.washStrength)
            // With as much grain as it asks for.
            .environment(\.washGrain, browser.washGrain)
            // The live tab as a pane of Liquid Glass, where the Mac has it.
            .environment(\.liquidTabs, browser.prefs.liquidTabs && LiquidTab.available)
            // The field comes on its spring, and goes quickly: once Return
            // is pressed the page is on its way, and the field is not what
            // there is to watch.
            .animation(browser.fieldShowing ? Motion.settle : Motion.quick, value: browser.fieldShowing)
            // The menu bar brought down in full screen takes the top: the
            // column, and all that comes over the page, start under it (see
            // FullScreenReveal), unless Settings has it lie over them (#2112).
            .padding(.top, browser.revealPush)
            .ignoresSafeArea()
            .background(windowSetup)
            // Spaces turned on or off: the window is as its space asks, or as
            // the app is (the switch itself is heard where the space changes).
            .onChange(of: browser.prefs.usesSpaces) { _, _ in browser.wearSpaceAppearance() }
            .onChange(of: browser.sidebar) { _, _ in
                DispatchQueue.main.async { Lights.refresh(window); measureLights() }
            }
            .onChange(of: browser.asCards) { _, _ in
                // The ground the page's card sits on, or the page's own.
                browser.paintGround(window)
            }
            .onChange(of: browser.glassy) { _, _ in browser.paintGround(window) }
            .onChange(of: browser.fullScreen) { _, _ in browser.paintGround(window) }
            // The lights sit on the strip's middle, which moves with its height.
            .onChange(of: browser.prefs.compactStrip) { _, _ in
                DispatchQueue.main.async { Lights.refresh(window); measureLights() }
            }
            .onChange(of: browser.prefs.sidePosition) { _, _ in
                DispatchQueue.main.async { Lights.refresh(window); measureLights() }
            }
            .onChange(of: browser.layout.columnWidth) { _, _ in
                DispatchQueue.main.async { Lights.refresh(window); measureLights() }
            }
            // The stacked lights' band is a gap taller while the folded
            // column is a card, once as it starts and once as it docks.
            .onChange(of: browser.columnFloats) { _, _ in Lights.refresh(window) }
            // On the right, the lights sit in the column's corner, which
            // moves with its edge.
            .onChange(of: edges.side) { _, _ in
                guard sideOnRight else { return }
                DispatchQueue.main.async { Lights.refresh(window); measureLights() }
            }
            // Stepping away to another app: macOS draws its own resting
            // buttons, and on a light window they come out nearly white. Ours
            // go on in their place until the app comes back.
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
                browser.tabSwitcher.cancel()
                browser.tabNumbers.hold(false)
                measureLights()
                // Not in full screen, a split's half included: there macOS
                // brings its own buttons down with the title bar, and ours,
                // left where the window's buttons were before, made a second
                // row of them under it (idea 929).
                resting?.isHidden = window?.styleMask.contains(.fullScreen) ?? false
                // Only the window you were in, or every window's video would come.
                browser.appLeft()
                // What a password field left on, given back (#693).
                SecureInput.scheduleRelease()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
                if ours(note) != nil {
                    Browsers.becameKey(browser)
                    // Its video, out since the app was left, comes home now
                    // if another of Lun's windows was in front until here.
                    browser.appBack(in: window)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeMainNotification)) { note in
                if let window, (note.object as? NSWindow) === window { browser.appBack(in: window) }
            }
            // Another of Lun's windows in front: the video comes along
            // (Browser.windowLeft). Asked once AppKit has a main window
            // again, and not when the whole app was left (appLeft).
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignMainNotification)) { note in
                guard let window = ours(note) else { return }
                DispatchQueue.main.async {
                    guard NSApp.isActive, NSApp.mainWindow !== window else { return }
                    browser.windowLeft(for: NSApp.mainWindow)
                }
            }
            // Parked off screen by a window manager, or back on one, and in
            // sight again: the video out since floats or goes home
            // (Browser.windowMoved, #1640).
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)) { note in
                if ours(note) != nil { browser.windowMoved() }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)) { note in
                if ours(note) != nil { browser.windowShown() }
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)) { _ in
                if browser.prefs.keepsWindow, browser.tabs.contains(where: \.immersed) { immersing() }
                browser.desktopChanged()
                SecureInput.scheduleRelease()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
                if let window, (note.object as? NSWindow) === window {
                    browser.tabSwitcher.cancel()
                    browser.tabNumbers.hold(false)
                    SecureInput.scheduleRelease()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { note in
                if let window = ours(note) { browser.fullScreen = true; FullScreenReveal.of(window, browser: browser).entering(); resting?.isHidden = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { note in
                if let window = ours(note) { browser.fullScreen = false; FullScreenReveal.of(window, browser: browser).leaving() }
            }
            // And as it is once there, or back: a way in that macOS gave up
            // on half way says so only by where the window ends up.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
                if let window = ours(note) {
                    browser.fullScreen = window.styleMask.contains(.fullScreen)
                    browser.paintGround(window)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
                if let window = ours(note) {
                    browser.fullScreen = window.styleMask.contains(.fullScreen)
                    browser.paintGround(window)
                }
            }
            // Another display, or this one's refresh rate changed: whether
            // the window may be opaque goes with its screen (paintGround).
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { note in
                if let window = ours(note) { browser.paintGround(window) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
                if let window, browser.window === window { browser.paintGround(window) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                resting?.isHidden = true
                browser.appBack(in: NSApp.mainWindow ?? NSApp.keyWindow)
            }
            .onChange(of: browser.fieldShowing) { _, showing in
                if showing {
                    DispatchQueue.main.async { browser.askFocus() }
                } else {
                    handBack()
                }
            }
            .onChange(of: browser.activeID) { _, _ in handBack() }
            .animation(Motion.settle, value: browser.welcoming)
            .animation(Motion.settle, value: browser.boosting)
        .onAppear {
            watchKeys()
            browser.askFocus()
            // Over a page, the page has the keys from the start. Left with
            // the window, the Mac's keyboard navigation handed them to the
            // first button that takes them, Reload, ringed.
            handBack()
            // Addresses from other apps have somewhere to go from here on.
            Links.hand(to: browser)
            BookmarkMenu.shared.start(for: browser)
            Browsers.watchFrames()
        }
    }

    /// Give the keyboard back to the page once the field is done with it.
    ///
    /// Nothing did this before, so after typing an address the window's first
    /// responder was a text field that no longer existed: typing went nowhere
    /// until you clicked the page. It also mattered more than it looked —
    /// WebAuthn refuses to run on a document that isn't focused, and so do a
    /// number of paste and shortcut handlers pages install for themselves.
    private func handBack() {
        guard !browser.fieldShowing, browser.editingTab == nil else { return }
        DispatchQueue.main.async {
            guard !browser.fieldShowing, browser.editingTab == nil else { return }
            // Search's own pages have no web view to hand the keys to, nor
            // has a tab asleep: asking for one would build a page that never
            // loads, and with Same tabs in every window a tab showing the
            // card for another window's page would then keep its own.
            guard browser.active?.page == nil, let web = browser.active?.built, let window = web.window else { return }
            // Not in a window a trade gave the other browser (Browsers.rehost):
            // its keys are that one's. Any other, WebKit's full screen too, still.
            if Browsers.tradedAway(window, from: browser) { return }
            if let responder = window.firstResponder as? NSView,
               responder === web || responder.isDescendant(of: web) { return }
            window.makeFirstResponder(web)
        }
    }

    // MARK: - the window

    /// A line that rises from the bottom, says one thing, and leaves.
    private var announcement: some View {
        ZStack {
        if let text = browser.announcement {
            HStack(spacing: 8) {
                Text(text)
                    .foregroundStyle(Palette.ink)
                // A file just saved: the line shows it in the Finder. A
                // link, for the keyboard and VoiceOver, which the tap on
                // the whole line never reached; the tap stays, for a hand
                // that lands beside the words.
                if let file = browser.announcedFile {
                    TextLink("Show in Finder", size: 13) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                } else if browser.announcedTab != nil, let going = browser.said?.going {
                    // A page just opened behind: the line goes to its tab.
                    TextLink(going, size: 13) { browser.goToAnnounced() }
                } else if browser.announcedPopup != nil {
                    // A tab refused as a pop-under: the line opens it.
                    TextLink("Open", size: 13) { browser.openAnnouncedPopup() }
                } else if browser.announcesPlan {
                    // An agent's plan carried out: the line takes it back.
                    // The link alone: a press on the line isn't a wish to.
                    TextLink("Undo", size: 13) { browser.undoAnnounced() }
                }
            }
                .font(.system(size: 13))
                .contentShape(Capsule())
                .onTapGesture {
                    if let file = browser.announcedFile { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                    else if browser.announcedPopup != nil { browser.openAnnouncedPopup() }
                    else { browser.goToAnnounced() }
                }
                .padding(.horizontal, 18)
                .frame(height: 36)
                .elevated(.float, in: Capsule())
                .transition(.bar(.bottom))
        }
        }
        // Here, not on the line: there it was inserted with it and never ran.
        .animation(Motion.settle, value: browser.announcement)
    }

    /// A dark pill, for the one mode this browser has. It stays up for as long
    /// as the mode does, which is how you know you are still in it.
    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(Palette.ground.opacity(0.92))
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .elevated(.float, in: Capsule(), fill: Palette.ink.opacity(0.92))
    }

    /// The same dimmed ground and spring for every panel that floats over a
    /// page, so they read as one kind of thing.
    @ViewBuilder
    private func sheet<Panel: View>(
        @ViewBuilder _ panel: () -> Panel,
        close: @escaping () -> Void
    ) -> some View {
        ZStack {
            // The floor owns the cursor; see CursorGround.
            CursorGround()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea()
            Palette.scrim
                .ignoresSafeArea()
                .onTapGesture(perform: close)
            panel()
                .transition(.card)
        }
        .transition(.opacity)
    }

    /// True while the column is beside the page: not folded away, or out
    /// for a look (Browser.tabsAway).
    private var sidebar: Bool {
        browser.sidebar && !browser.tabsAway && fullscreenTab == nil
    }

    /// The column has its own corner for the lights, so the page beside it
    /// starts at the very top; the strip needs a band.
    private var band: CGFloat {
        guard fullscreenTab == nil else { return 0 }
        // Folded, the strip is out of the window and the page has its height.
        return browser.sidebar || browser.folded ? 0 : layout.strip
    }

    /// Either visible pane may give its page to WebKit's fullscreen window.
    /// Read through immersionRevision: a tab's going full screen and coming
    /// back are the tab's changes, not the browser's, and this view watches
    /// only the browser (see fullscreenWatch).
    private var fullscreenTab: Tab? {
        _ = immersionRevision
        return browser.fillingTab
    }

    /// The pages on screen, watched for full screen. The page alone too: left
    /// unwatched, a video's full screen ended with nothing to draw the window
    /// again, and the column stayed away until something else did — until
    /// the column was switched off and on again, as it was reported.
    @ViewBuilder
    private var fullscreenWatch: some View {
        if browser.prefs.splitView, let split = browser.activeSplit {
            ForEach(browser.tabs.filter { split.contains($0.id) }) { pane in
                TabImmersionWatch(tab: pane) { immersing() }.id(pane.id)
            }
        } else if let active = browser.active {
            TabImmersionWatch(tab: active) { immersing() }.id(active.id)
        }
    }

    /// A page going full screen or coming back: everything around it at
    /// once, in one transaction and without animation — the column, the
    /// strip, the card's gap and corners, the bookmarks bar, the side panel,
    /// Split View's other page, and the room the page leaves them, given
    /// with them rather than after a slide (see `make(room:after:)`). WebKit's
    /// window covers ours both ways when this happens (see Tab.immersed), so
    /// there is nothing to watch move; one at a time, each in its own turn
    /// and on its own curve, they resized the page four or five times on the
    /// way back from a YouTube video.
    private func immersing() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            // The folded column reads this too (Browser.fillsHere).
            browser.objectWillChange.send()
            immersionRevision += 1
            room = nil
            farRoom = nil
        }
    }

    /// Put the resting circles in the title bar, exactly over the buttons.
    private func measureLights() {
        guard let window,
              let close = window.standardWindowButton(.closeButton),
              let titlebar = close.superview
        else { return }

        // The circles of the window this view is in now: one moved here by
        // a trade (Browsers.rehost) finds those the other browser's view put
        // there, and its own are the other window's, which taken along
        // would leave that title bar without them.
        let view = titlebar.subviews.lazy.compactMap { $0 as? RestingLights }.first ?? RestingLights()
        if view.superview !== titlebar {
            view.frame = titlebar.bounds
            view.autoresizingMask = [.width, .height]
            titlebar.addSubview(view, positioned: .above, relativeTo: nil)
        }
        if resting !== view { resting = view }
        view.spots = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0) }
            .map { $0.convert($0.bounds, to: view) }
        view.isHidden = NSApp.isActive || window.styleMask.contains(.fullScreen)
    }

    /// The window, once there is one: held, dressed, and named for the page
    /// in front so its name doesn't wait for the next change.
    private func setUp(_ window: NSWindow) {
        // A view in a window that is another browser's by now (a trade,
        // Browsers.rehost, moved it on again before this turn came) dresses
        // nothing there: dressed for it a tucked one, it went out of sight.
        // Asked of the window rather than of browser.window, which can still
        // be a closed window's when SwiftUI brings its own back anew.
        if Browsers.tradedAway(window, from: browser) { return }
        held.window = window
        dress(window)
        if let tab = browser.active { WindowTitle.set(tab, in: window) }
        // Again for a view a trade moved here (Browsers.rehost): its onAppear
        // came in the window it left. Safe in any window: each is harmless twice.
        watchKeys()
        browser.askFocus()
        handBack()
    }

    private func dress(_ window: NSWindow) {
        browser.window = window
        // SwiftUI's window, whose content view is SwiftUI's own.
        window.keepSizeFromContent()
        // Off screen at once, while a link's small window keeps the browser's
        // windows away (see Browsers.keepAway).
        Browsers.putAway()
        // Tucked behind another profile's window before it had one: SwiftUI's
        // window, whose browser a relaunch tucks (Browsers.restore runs as
        // the scene appears, before this) when another profile was on screen
        // at quit. Nothing could order it out then, so it goes now, as a
        // tucked window opened by hand never comes in (#1060).
        if browser.tucked {
            window.animationBehavior = .none
            window.isExcludedFromWindowsMenu = true
            window.orderOut(nil)
        } else {
            // SwiftUI leaves the window of a Window scene out of the Window
            // menu, and so out of the Dock icon's list of windows and, it
            // seems, ⌘`'s round: with a second window open, there was no
            // going from one to the other there (idea 1047).
            window.isExcludedFromWindowsMenu = false
        }
        window.tabbingMode = .disallowed
        // No picture of the window for macOS's state restoration: Search
        // brings its windows back itself, from its own files. AppKit drew
        // one a while after launch and after each change, a buffer the
        // window's size in pixels (16 MB for a 1280-point window, 60 for a
        // 5K screen) that the allocator then kept as part of the app.
        window.disableSnapshotRestoration()
        // Light or dark is the app's to say (Settings › Appearance); the
        // window only has to be the ground colour that goes with it.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // A window put back in full screen is so before any notice says it.
        // Not a tucked one's: its browser keeps the layout of the window on
        // screen, which it comes into at once (OneWindow.fitTucked, rehost).
        if !browser.tucked { browser.fullScreen = window.styleMask.contains(.fullScreen) }
        let reveal = FullScreenReveal.of(window, browser: browser)
        if window.styleMask.contains(.fullScreen) { reveal.entering() }
        browser.paintGround(window)
        // The strip does the dragging, so the page underneath can't be grabbed
        // by accident while selecting text.
        window.isMovableByWindowBackground = false
        // Nor by its title bar, which the strip is all the way down: AppKit
        // would move the window on any drag there, a tab picked up to take
        // it elsewhere in the row included. DragStrip moves it instead. The
        // window stays movable, though — macOS's Window › Move & Resize, its
        // tiling and the tools that arrange windows ask for a movable one
        // (#286) — and is made unmovable only while the pointer is over the
        // strip (see DragStrip).
        window.isMovable = true

        // The traffic lights set in from the corner and centred in the strip's
        // height, in both modes, without a toolbar's rounder corners — see
        // Lights.swift. The column's first row is the strip's height too, so
        // its three doors sit on the lights' line.
        let edges = self.edges
        Lights.keep(window, centreX: { window in
            browser.sidebar && browser.prefs.sidePosition == .right && !browser.lightsAtRow
                // At the limit while the edge gives past it, as the rows are.
                ? window.frame.width - (edges.side.map { $0 - edges.given } ?? browser.layout.columnWidth) + Lights.centreX
                : Lights.centreX
        }, vertical: { _ in browser.layout.iconColumn && !browser.lightsAtRow }, drop: { _ in
            browser.columnFloats ? Metrics.cardGap : 0
        }) { measureLights() }
        DispatchQueue.main.async { measureLights() }

        // The traffic lights are drawn — measured, they paint themselves — but
        // the window shows white where they are. The content view fills the
        // whole window, title bar included, and its layer was compositing over
        // the title bar's own. AppKit's subview order said otherwise; Core
        // Animation is the one actually deciding, so it is told directly.
        DispatchQueue.main.async {
            guard let close = window.standardWindowButton(.closeButton),
                  let container = close.superview?.superview,
                  let content = window.contentView,
                  let frame = content.superview
            else { return }
            // Full screen keeps the title bar in a window of its own (see
            // Lights.place); a window put back in full screen at launch, or
            // opened from one, has it there already. Taken back into this
            // window, its buttons showed at the window's foot, out of reach.
            // Full screen ending puts it back above the content view itself,
            // its zPosition kept.
            if container.superview === frame {
                frame.addSubview(container, positioned: .above, relativeTo: content)
            }
            container.wantsLayer = true
            container.layer?.zPosition = 10
        }
    }

    // MARK: - keys

    /// A web view takes first responder and keeps most of the keyboard, so the
    /// shortcuts are caught before the event ever reaches it. The menu carries
    /// the same commands for anyone looking for them, and never sees these
    /// keystrokes because this runs first.
    private func watchKeys() {
        let id = ObjectIdentifier(browser)
        if let old = ContentView.monitors[id] { NSEvent.removeMonitor(old) }
        // A press beside the column its key brought out, the page making
        // room for it, not yet let go.
        var pressedBeside = false
        ContentView.monitors[id] = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]) { event in
            if event.type == .leftMouseUp {
                // Once the page has had the click (see below).
                if pressedBeside {
                    pressedBeside = false
                    DispatchQueue.main.async { browser.putPeekAway() }
                }
                // The button coming up after it went down on one of this
                // window's switcher cards (Browser.liftTabSwitcher), and
                // nothing else: wherever it comes up, that press is over,
                // and only over its card is the card taken.
                guard browser.tabSwitcher.pressedID != nil else { return event }
                var at = CGPoint(x: -1, y: -1)
                if let window = ownWindow, event.window === window, let height = window.contentView?.bounds.height {
                    at = CGPoint(x: event.locationInWindow.x, y: height - event.locationInWindow.y)
                }
                return browser.liftTabSwitcher(at: at) ? nil : event
            }
            if event.type != .keyDown, event.type != .flagsChanged {
                // A click in this window means a close is no longer the last
                // thing done (Browser.lastClose). On the way down, so the
                // close a click on a tab's cross makes, on the way up, is.
                guard let window = ownWindow, event.window === window else { return event }
                Browser.lastClose = nil
                Browser.lastMove = nil
                Browser.planJustDone = false
                // Where a download a click starts sets off from (DownloadFlight).
                if event.type != .otherMouseDown, let height = window.contentView?.bounds.height {
                    let at = event.locationInWindow
                    browser.lastPress = (CGPoint(x: at.x, y: height - at.y), CACurrentMediaTime())
                }
                // A press on the page puts away the column its key brought
                // out (Browser.peekColumn); one on the column is the column's.
                // Beside the page, as the button comes up: the page takes the
                // column's room as it goes, and what was pressed moved from
                // under the pointer before it was let go of.
                if browser.peekHeld, !browser.columnLies(at: event.locationInWindow) {
                    if event.type == .leftMouseDown, browser.prefs.sideMakesRoom {
                        pressedBeside = true
                    } else {
                        browser.putPeekAway()
                    }
                }
                // A press on the tab switcher, in this window only (see
                // Browser.pressTabSwitcher), turned into the top-left
                // coordinates SwiftUI's frames are in.
                guard event.type == .leftMouseDown, let height = window.contentView?.bounds.height
                else { return event }
                let at = event.locationInWindow
                return browser.pressTabSwitcher(at: CGPoint(x: at.x, y: height - at.y)) ? nil : event
            }
            // Every window has a monitor, and every monitor hears every key:
            // each takes only its own window's, and the one in front takes
            // those of windows that aren't a browser's (a panel). A small
            // window's are its own (LittleWindow.watchKeys).
            // The address field raised from another app answers its own keys
            // (Launcher.swift), as does the panel asking which space a link
            // opens in (LinkChooserPanel.swift): taken here, Escape would put
            // away what is up in the window behind it, ⌘W close a tab there,
            // and a key typed while this window's field is on its way be held
            // for it.
            if event.window is LauncherPanel { return event }
            guard mine(event) else { return event }
            guard event.type == .keyDown else {
                // ⌃ with the tab numbers on it (Settings › Spaces & Pins) is
                // also the switcher's: its cards are up, not the numbers.
                browser.tabNumbers.hold(browser.prefs.showsTabShortcuts && KeyCombo.holdsTabNumbers(event.modifierFlags)
                    && !(KeyCombo.spacesOnCommand && browser.tabSwitcher.active))
                // ⌃ let go of switches to the tab the switcher is on — or
                // whichever its key is held with (Settings › Shortcuts).
                // Not Show All Tabs, which is up with no key held.
                if browser.tabSwitcher.active, !browser.tabSwitcher.overview,
                   !ShortcutStore.shared.recentHeld(event.modifierFlags) {
                    browser.commitTabSwitch()
                }
                // ⌘ let go of ends a ⌘K walk, wherever it stopped.
                if !event.modifierFlags.contains(.command) { browser.landSummon() }
                return event
            }
            ContentView.keyed(event)
            // Escape while a page holds the pointer (a game, see PointerLock)
            // is the page's, which lets the pointer go on it, ahead of the
            // find bar, the field, or a full screen's Esc twice.
            if PointerLock.shared.escape(event) { return event }
            if DevToolsPackages.keyDown(event, in: browser) { return nil }
            // Escape on a page filling the screen is WebKit's, which leaves
            // on the first one, as Safari does. Its window isn't a browser's,
            // so the key came here first and put away what was left up in
            // the window behind the video, a find bar or the address field,
            // and only the second press reached the page.
            // A ⌃Tab switcher up behind it goes too, or letting ⌃ go would
            // switch tabs as the page comes back. With Esc twice asked for
            // (Settings › General), as in Arc, the first press only puts a
            // reminder up (see FullScreenEscape).
            if event.keyCode == 53, let page = ContentView.pageFillingScreen(event) {
                if browser.tabSwitcher.active { browser.tabSwitcher.cancel() }
                guard browser.prefs.escapeTwice else { return event }
                return FullScreenEscape.shared.passes(event, to: page) ? event : nil
            }
            // ⌃Tab, ⌘T and ⌘1–⌘9 on a page filling the screen act on the
            // window behind it, as they did, and also end the page's full
            // screen as its own button does: the key says the video is being
            // left, and the tab they went to was there only after Esc (#1042).
            if let page = ContentView.pageFillingScreen(event), ContentView.movesTab(event) {
                page.evaluateInSearch("if (document.fullscreenElement) document.exitFullscreen(); void 0")
            }
            // A key typed while the field is on its way is the field's (holdKey),
            // Escape in a full-screen window included.
            if browser.holdKey(event) { return nil }
            // Escape in this window while it is itself in macOS full screen
            // (the green button, ⌃⌘F). Nothing in Search wanting it, it went
            // on through the page to AppKit, which takes the window out of
            // full screen on it: one press, whatever it was meant for. With
            // Esc twice asked for, Search's own Escape jobs still go first and
            // at one press — the find bar, the address field, a peek, a panel,
            // a rename, a new tab never sent anywhere, the ⌃Tab switcher —
            // and a press none of them wants is kept from the page and from
            // AppKit and counted instead (see FullScreenEscape): the first
            // puts the reminder up, a second within two seconds leaves. Held
            // down, its repeats are kept and count for nothing.
            // Without it, as in Safari: the press is the page's, to close
            // its own pop-up, and the window stays in full screen even when
            // the page has no use for it (idea 582). WebKit hands a key it
            // didn't use back through the app; that copy goes no further,
            // where AppKit would have taken the window out on it.
            if event.keyCode == 53, !browser.prefs.escapeTwice, let window, event.window === window,
               window.styleMask.contains(.fullScreen) {
                // Kept from AppKit, it still stops a page that is loading,
                // as it does out of full screen (PageView.unused).
                if FullScreenEscape.shared.cameBack(event) {
                    (window.firstResponder as? NSView).flatMap(FullScreenEscape.page(holding:))?.unused(event)
                    return nil
                }
                if take(event) { return nil }
                if let page = (window.firstResponder as? NSView).flatMap(FullScreenEscape.page(holding:)) {
                    FullScreenEscape.shared.handOver(event)
                    page.keyDown(with: event)
                    return nil
                }
                return event
            }
            if event.keyCode == 53, browser.prefs.escapeTwice, let window, event.window === window,
               window.styleMask.contains(.fullScreen) {
                if event.isARepeat { return nil }
                if take(event) { return nil }
                FullScreenEscape.shared.press(event, leaving: window)
                return nil
            }
            return take(event) ? nil : event
        }
        ContentView.keyHooks[id] = { event in
            ContentView.keyed(event)
            return take(event) ? nil : event
        }
    }

    /// Any key but ⌘Z itself means a close is no longer the last thing
    /// done, and ⌘Z no longer undoes it (Browser.lastClose). Before anything
    /// acts on the key: ⌘W's own close is then the last.
    private static func keyed(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags != .command || event.shortcutCharacters != "z" {
            Browser.lastClose = nil
            Browser.lastMove = nil
            Browser.planJustDone = false
        }
    }

    /// Each browser's key monitor. Kept here rather than in the view, so
    /// that a window closed for good takes its monitor and hook with it
    /// (see `forget`), and they no longer hold its browser.
    private static var monitors: [ObjectIdentifier: Any] = [:]

    /// The browser whose monitor takes a popup window's keys: the window in
    /// front that isn't a popup, or else the first that still listens.
    private static var popupKeys: Browser? {
        let front = Browsers.frontBrowser
        if monitors[ObjectIdentifier(front)] != nil { return front }
        return Browsers.all.first { monitors[ObjectIdentifier($0)] != nil }
    }

    static func forget(_ browser: Browser) {
        let id = ObjectIdentifier(browser)
        if let monitor = monitors.removeValue(forKey: id) { NSEvent.removeMonitor(monitor) }
        keyHooks[id] = nil
    }

    /// The window a notice is about, if it is this view's and still its
    /// browser's: a view whose browser traded windows (Browsers.rehost)
    /// can hear one more before it goes, about a window that now holds the
    /// other browser, which it would mark full screen or bring forward.
    private func ours(_ note: Notification) -> NSWindow? {
        guard let window, (note.object as? NSWindow) === window, browser.window === window else { return nil }
        return window
    }

    /// This view's window while it is still its browser's: not one a trade
    /// (Browsers.rehost) gave the other browser before setUp has heard.
    private var ownWindow: NSWindow? {
        guard let window, browser.window === window else { return nil }
        return window
    }

    /// Whether a key is this window's to act on.
    private func mine(_ event: NSEvent) -> Bool {
        if let window = event.window, let owner = Browsers.browser(for: window) {
            // Popup hosts have no ContentView monitor of their own: a window
            // behind takes their keys. Not `acting`, which is the popup
            // itself once it has opened in front (#1146), so no monitor took
            // them and Escape left its camera question up.
            return owner.isPopup ? ContentView.popupKeys === browser : window === ownWindow
        }
        return Browsers.acting === browser
    }

    /// The page a key goes to, if it fills the screen: one WebKit has in its
    /// own window, where the page's view takes the keys, or one whose page
    /// said it is going (Tab.immersed, which is how the bench fakes it).
    private static func pageFillingScreen(_ event: NSEvent) -> PageView? {
        guard let page = event.window?.firstResponder as? PageView else { return nil }
        let fills = page.fullscreenState != .notInFullscreen
            || Browsers.all.contains { $0.tabs.contains { $0.immersed && $0.built === page } }
        return fills ? page : nil
    }

    /// A key that goes to another tab or a new one: the switcher's, ⌘T,
    /// ⌘1 through ⌘9 (⌃1–⌃9 while ⌘1–⌘9 switch spaces).
    private static func movesTab(_ event: NSEvent) -> Bool {
        if ShortcutStore.shared.recentSwitch(event) != nil { return true }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if let number = digits[event.keyCode], number != 0, flags == KeyCombo.tabNumberModifier { return true }
        return flags == .command && event.shortcutCharacters == "t"
    }

    /// The same handling the key monitor gives an event, for the bench to
    /// put a key through the app's own path — each window's own.
    static var keyHooks: [ObjectIdentifier: (NSEvent) -> NSEvent?] = [:]

    /// A key a page may want for itself — ⌘K in Slack, ⌘F in a Google Doc,
    /// ⌘S in an editor — goes to the page first, as it does in Chrome, and is
    /// Search's only if the page leaves it unused: WebKit then sends the same
    /// event back through the app, and it comes here a second time. Only
    /// while the page has the keyboard; in the address field or a panel,
    /// Search's keys are Search's. The keys that make and close tabs and move
    /// between them stay Search's first, as Chrome keeps them its own.
    ///
    /// ⌘K was Search's on every page, since Slack, X, GitHub and ChatGPT
    /// kept it when given it first. A second press now gets Search Tabs on
    /// those (PressAgain), so their own ⌘K menus have the first.
    ///
    /// ⌘← and ⌘→ are Search's too while nothing is being typed: WebKit takes
    /// them to scroll the page sideways and never hands them back, so
    /// passing them on left them dead for going back and forward (#324).
    ///
    /// A key the page used, pressed again at once, is Search's (PressAgain):
    /// a line after the first press says so.
    private func pageFirst(_ event: NSEvent, key: String, shifted: Bool) -> PressAgain.Turn {
        let reserved = ContentView.keptFromPage(key, shifted: shifted, option: event.modifierFlags.contains(.option))
            || (key == "z" && browser.veiling)
            // A line on screen says ⌘Z brings the tabs back.
            || (key == "z" && !shifted && browser.offersUndo)
            || (!shifted && (event.keyCode == 123 || event.keyCode == 124) && !caretIn(event))
        guard !reserved, event.window?.firstResponder is PageView else { return .search }
        let combo = KeyCombo(event: event)
        // ⇧⌘D is the page's alone while dark pages are off (see below).
        let command = combo.flatMap(PressAgain.command(for:))
            .flatMap { $0.id == Command.darken && !browser.prefs.darkensPages ? nil : $0 }
        let presses = PressAgain.shared
        let turn = presses.turn(event, counts: command != nil)
        if turn == .search, let line = presses.line { browser.takeBack(line) }
        if turn == .page, let combo, let command, !event.isARepeat {
            let line = PressAgain.words(host: browser.active?.address?.host(), combo: combo, command: command)
            DispatchQueue.main.asyncAfter(deadline: .now() + PressAgain.answer) { [weak browser] in
                guard let browser, presses.holds(event) else { return }
                presses.said(line)
                browser.announce(line, about: "press again")
            }
        }
        return turn
    }

    /// The keys a page never gets first, whatever it is doing: making,
    /// closing and moving between tabs, and ⌘R. Google Sheets takes ⌘R
    /// for Fill Right, and given it first kept it, so the page never
    /// reloaded (#500); Safari reloads. With Reload Page's key cleared in
    /// Settings › Shortcuts the key is freed before it gets here, and is
    /// the page's again. ⌥⌘R, Reading Mode, still goes to the page first.
    static func keptFromPage(_ key: String, shifted: Bool, option: Bool) -> Bool {
        (key == "t") || (key == "w") || (key == "n" && shifted)
            || ((key == "[" || key == "]" || key == "{" || key == "}") && shifted)
            || (key == "r" && !shifted && !option)
    }

    /// Whether the caret is in something editable: the address field or a
    /// panel's, or a text box on the page. The page's own word on typing
    /// misses a click straight into a frame and never reaches into another
    /// site's, such as an embedded comment box; the web view has an input
    /// context while the caret is in something editable, in any frame. The
    /// page is a peek's while one is in front: asked of the tab under it,
    /// ⌘← in a peek's text box took that tab back a page.
    private func caretIn(_ event: NSEvent) -> Bool {
        let page = browser.tabInFront
        return event.window?.firstResponder is NSTextView || page?.typing == true
            || page?.built?.inputContext != nil
    }

    /// Whether ⌘Z has words to take back where the caret is: always in a
    /// field of Lun's own, on a page once something has been typed.
    private func undoesTyping(_ event: NSEvent) -> Bool {
        event.window?.firstResponder is NSTextView
            || (caretIn(event) && browser.active?.built?.undoManager?.canUndo == true)
    }

    /// Menu items wearing a caret key — ⌘ or ⌥ with an arrow — set aside for
    /// one press so the field can have it. Put back on the next turn, after
    /// this event has been delivered: restoring before then would let the
    /// menu run the command in the same breath.
    static func silenceCaretEquivalents() -> [(NSMenuItem, String, NSEvent.ModifierFlags)] {
        guard let main = NSApp.mainMenu else { return [] }
        let arrows = Set([
            NSLeftArrowFunctionKey, NSRightArrowFunctionKey, NSUpArrowFunctionKey, NSDownArrowFunctionKey,
        ].map { String(UnicodeScalar($0)!) })
        var stolen: [(NSMenuItem, String, NSEvent.ModifierFlags)] = []
        func walk(_ menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu { walk(submenu) }
                let mask = item.keyEquivalentModifierMask
                let commandOnly = mask.contains(.command) && !mask.contains(.option) && !mask.contains(.control)
                let optionOnly = mask.contains(.option) && !mask.contains(.command) && !mask.contains(.control)
                guard arrows.contains(item.keyEquivalent), commandOnly || optionOnly else { continue }
                stolen.append((item, item.keyEquivalent, mask))
                item.keyEquivalent = ""
            }
        }
        walk(main)
        return stolen
    }

    static func restoreCaretEquivalents(_ stolen: [(NSMenuItem, String, NSEvent.ModifierFlags)]) {
        for (item, key, mask) in stolen {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = mask
        }
    }

    /// Whether the caret is in the window's address field: its field editor
    /// answers to the field, and the field to AddressField (Omnibox.swift).
    private static func inAddressField(_ window: NSWindow) -> Bool {
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return (editor.delegate as? NSTextField)?.delegate is AddressField.Coordinator
    }

    /// Whether the caret is in a tab's own address, typed into in the column
    /// or across the top (TabAddressField, TabBar.swift).
    private static func inTabAddressField(_ window: NSWindow) -> Bool {
        guard let editor = window.firstResponder as? NSTextView else { return false }
        return (editor.delegate as? NSTextField)?.delegate is TabAddressField.Coordinator
    }

    /// Whether the tab switcher can come up: in this window, with nothing
    /// over the page it would have to cover. The find bar isn't one: it sits
    /// in a corner, stays open, and looks again on the tab picked (#553).
    private func canSwitchTabs(_ event: NSEvent) -> Bool {
        guard let window, event.window === window else { return false }
        // Settings, History and the rest are tabs, and ⌃Tab goes to and
        // from them like any other.
        return !browser.welcoming &&
            browser.boosting == nil && !browser.bookmarksOpen &&
            !browser.veiling && !browser.summoning && !browser.makingSpace &&
            !browser.peekInFront && browser.editingTab == nil &&
            browser.asking == nil && browser.offering == nil && browser.cardOffering == nil && browser.suggestionShown == nil
    }

    /// The keys of the top row, by where they sit rather than what they type.
    static let digits: [UInt16: Int] = [
        18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 29: 0,
    ]

    private func take(_ event: NSEvent) -> Bool {
        // A question hanging from the window (Ask) answers its own keys. Esc
        // there is its Cancel: taken here, it closed the panel under it and
        // left the question up, with Return still on its first button.
        if event.window?.sheetParent != nil || NSApp.modalWindow != nil { return false }
        // File › Stop Agent, whichever window has the keys, here rather than
        // left to the menu: its line is there only while an agent is let in,
        // and a menu line that appears after launch doesn't take its key.
        if AgentControl.shared.shownIn != nil, !ShortcutStore.shared.recording, let combo = KeyCombo(event: event),
           combo == ShortcutStore.shared.key(for: "file.stopAgent") {
            AgentControl.shared.stopSession()
            return true
        }
        // A small window's keys are its own monitor's (LittleWindow.watchKeys),
        // there with or without a browser window. Taken here too, ⌘[ was
        // gone before the page had it.
        if LittleWindow.owning(event.window) != nil { return false }
        // Nor the address field raised from another app's (Launcher.swift),
        // or the panel asking which space a link opens in.
        if event.window is LauncherPanel { return false }
        // A popup window: ⌘W closes it, not a tab of the
        // window menus act on. New tabs return to its browser; Escape
        // dismisses its permission question.
        if let popup = Browsers.browser(for: event.window), popup.isPopup {
            if popup.websitePopup, let combo = KeyCombo(event: event) {
                if combo == ShortcutStore.shared.key(for: "file.newTab") { popup.newTab(); return true }
                if combo == ShortcutStore.shared.key(for: "file.newPrivateTab") { popup.newShyTab(); return true }
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if event.keyCode == 53, flags.isEmpty, popup.asking != nil {
                popup.cancelCapture()  // the screen's question too
                return true
            }
            guard event.shortcutCharacters == "w", flags == .command else { return false }
            popup.window?.performClose(nil)
            return true
        }
        // A key being typed into Settings › Shortcuts is for the box.
        guard !ShortcutStore.shared.recording else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.shortcutCharacters
        // ⌃Tab, or the key Settings › Shortcuts gave the switcher instead,
        // and whether ⇧ sends it back.
        let recent = ShortcutStore.shared.recentSwitch(event)

        // Show All Tabs is up with no key held: the arrows walk it, Return
        // takes the card picked, Escape and its own key again put it away.
        if browser.tabSwitcher.overview, recent == nil {
            if flags.isEmpty {
                let direction: TabSwitcher.Direction? = switch event.keyCode {
                case 123: .left
                case 124: .right
                case 125: .down
                case 126: .up
                default: nil
                }
                if let direction {
                    browser.tabSwitcher.move(direction)
                    return true
                }
                if event.keyCode == 36 || event.keyCode == 76 {
                    browser.commitTabSwitch()
                    return true
                }
            }
            if KeyCombo(event: event) == ShortcutStore.shared.key(for: "tabs.all") {
                browser.tabSwitcher.cancel()
                return true
            }
        }

        // While the tab switcher is up, ⌃ and the arrows move through it and
        // ⌃Tab goes on below; any other key puts it away, and Escape does
        // nothing else. ⌃ is whatever the switcher's key is held with.
        if browser.tabSwitcher.active, recent == nil {
            if ShortcutStore.shared.recentOnly(flags) {
                let direction: TabSwitcher.Direction? = switch event.keyCode {
                case 123: .left
                case 124: .right
                case 125: .down
                case 126: .up
                default: nil
                }
                if let direction {
                    browser.tabSwitcher.move(direction)
                    return true
                }
            }
            // ⌃W, ⌃R, ⌃M, ⌃O, when Settings › Tabs has them on: the card
            // picked, closed, reloaded, muted or kept, and the switcher stays up.
            if browser.prefs.switcherKeys, let action = TabSwitcher.Action(event), let id = browser.tabSwitcher.selectedID {
                if !event.isARepeat { browser.act(action, onCard: id, in: browser.tabSwitcher) }
                return true
            }
            browser.tabSwitcher.cancel()
            if event.keyCode == 53 { return true }
        }

        // The accounts hanging from the sign-in box the caret is in: ↓ and ↑
        // move through them, as in Safari and Chrome, and Return takes the
        // one lit, as a click would (⇧Return: one of your card's rows into
        // the box alone). Until an arrow lights one, Return is the page's and
        // sends its form, and ↑ moves the caret as it always did.
        // A word still being composed (Japanese, Chinese, Korean input) keeps
        // ↓, ↑ and Return for its own candidates.
        if browser.suggestionShown != nil, let page = event.window?.firstResponder as? PageView,
           !((page as AnyObject as? NSTextInputClient)?.hasMarkedText() ?? false),
           flags.intersection([.command, .option, .control]).isEmpty {
            let shifted = flags.contains(.shift)
            switch event.keyCode {
            case 125 where !shifted: if browser.moveChoice(by: 1) { return true }
            case 126 where !shifted: if browser.moveChoice(by: -1) { return true }
            case 36, 76: if browser.takeLitChoice(alone: shifted) { return true }
            default: break
            }
        }

        // Escape puts the page back. On a blank tab there is no page to put
        // back, so it belongs to whatever else wants it.
        if event.keyCode == 53 {
            if browser.editingTab != nil {
                browser.cancelTabEdit()
                return true
            }
            if browser.peekInFront {
                // The find bar over it first, then the peek.
                if browser.finding { browser.closeFind() } else { browser.closePeek() }
                return true
            }
            // The column its key brought out, unless its address field is
            // being typed in: that goes first, as it would anywhere else.
            if browser.peekHeld, !browser.editingInline {
                browser.putPeekAway()
                return true
            }
            if browser.makingSpace {
                browser.cancelSpaceCreation()
                withAnimation(Motion.glide) { browser.makingSpace = false }
                return true
            }
            // An agent's page only watched: back to your tab. One you took
            // over has its own use for Escape, as any page of yours.
            if browser.watchingAgent, AgentLab.shared.model?.held != true, AgentLab.shared.model?.free != true {
                AgentLab.shared.leave(in: browser)
                return true
            }
            // Pages chosen in History, while its list has the keys: let go of
            // here, or in full screen the press would count towards leaving.
            if (event.window?.firstResponder as? HistoryKeys.Catch)?.letGo() == true { return true }
            if browser.suggestionShown != nil {
                browser.dropChoice()
                return true
            }
            if browser.veiling {
                browser.toggleHiding()
                return true
            }
            if browser.snapping {
                browser.stopSnapping()
                return true
            }
            if let tab = browser.activeID, BeforeAfter.shared.comparing == tab {
                BeforeAfter.shared.done()
                return true
            }
            if let tab = browser.activeID, AgentNotes.shared.pointing == tab {
                // The card first, then the pointing.
                if AgentNotes.shared.draft != nil { AgentNotes.shared.cancel() } else { AgentNotes.shared.done() }
                return true
            }
            if browser.boosting != nil {
                browser.boosting = nil
                return true
            }
            if browser.finding {
                browser.closeFind()
                return true
            }
            // One step at a time: the list first, then the field. Not for the
            // row ⌘T's empty field comes up on: letting go of that looked
            // like nothing, and the field took a second Escape to go.
            if browser.picked != nil, !browser.onRowItCameUpOn {
                browser.picked = nil
                return true
            }
            // Something typed into a new tab: Escape clears it first, the
            // tab staying where it is, as in Arc and Safari; the next Escape
            // finds the tab unused and takes it away (below). Before, a typed
            // word left Escape with nothing to do on a new tab.
            if let blank = browser.active, blank.isBlank, browser.editingTab == nil,
               !browser.typed.isEmpty || browser.siteChip != nil {
                browser.siteChip = nil
                browser.picked = nil
                browser.typed = ""
                blank.draft = ""
                return true
            }
            // A new tab never sent anywhere is itself what is open: Escape
            // takes it away, back to the tab you were on, which is the one
            // touched last. Chosen before closing, so close() doesn't wake a
            // neighbour on the way. Anything typed keeps it; so does being
            // the last tab open, where closing it would close the window or
            // open a pin you put down (#1099).
            if let blank = browser.active, blank.isBlank, browser.typed.isEmpty,
               let back = Browser.escapeBack(from: blank, among: browser.tabs) {
                browser.select(back)
                browser.close(blank)
                return true
            }
            guard browser.editing, browser.active?.isBlank == false else { return false }
            browser.dismiss()
            return true
        }

        // Keep split focus ahead of WebKit's arrow-key handling. Its panes
        // remain native first responders, so the menu shortcut alone would
        // never see ⌃⌘→ on a page.
        if browser.prefs.splitView, browser.activeSplit != nil, let combo = KeyCombo(event: event),
           !(combo.movesCaret && caretIn(event)) {
            let store = ShortcutStore.shared
            if combo == store.key(for: "tabs.focusLeftPane") { browser.focusPane(onLeft: true); return true }
            if combo == store.key(for: "tabs.focusRightPane") { browser.focusPane(onLeft: false); return true }
            // Up and down where they lie so; else the page's own keys. A key
            // you gave another command before these were there stays with it.
            if browser.activeSplit?.axis == .vertical, store.customCommand(on: combo).map({ Command.split.contains($0.id) }) ?? true {
                if combo == store.key(for: "tabs.focusUpperPane") { browser.focusPane(onLeft: true); return true }
                if combo == store.key(for: "tabs.focusLowerPane") { browser.focusPane(onLeft: false); return true }
            }
            if combo == store.key(for: "tabs.focusOtherPane") { browser.focusOtherPane(); return true }
        }

        // ⌘Return keeps a peek, as its other button does: Return or the
        // keypad's Enter, by the key rather than what it types, whatever Caps
        // Lock says. Not while typing in the peeked page — a comment box or
        // a mail there sends with the same keys — by the page's word or by
        // the caret being in something editable, in any frame.
        // ⌥⌘Return, with Split View on, keeps it beside the page instead.
        if event.keyCode == 36 || event.keyCode == 76,
           flags.intersection([.command, .shift, .option, .control]) == .command
            || (browser.prefs.splitView && flags.intersection([.command, .shift, .option, .control]) == [.command, .option]),
           browser.peekInFront, let peek = browser.peekTab, !peek.typing, peek.built?.inputContext == nil {
            browser.keepPeek(beside: flags.contains(.option))
            return true
        }
        if key == "o", flags.intersection([.command, .shift, .option, .control]) == .command, browser.peekInFront {
            browser.keepPeek()
            return true
        }

        // Tab is the page's: it moves between a form's fields and a page's
        // links, as in every browser. It used to walk the row of tabs, which
        // took it from anyone filling in a form. ⌃Tab walks the row and comes
        // round to the first again, ⌃⇧Tab the other way — the keys every
        // other browser uses for that.
        //
        // ⌃Tab brings up the switcher instead, most recently used first —
        // whenever there is nothing over the page it would have to cover;
        // otherwise it walks the row as before.
        //
        // While an address is being typed, the list under the field is what
        // there is to move through, and Return takes whatever the walk landed on.
        //
        // The switcher's key can be another (Settings › Shortcuts, as in
        // Arc); ⌃Tab is then whatever command has it, or the page's.
        if let backwards = recent {
            if canSwitchTabs(event) {
                // A key held down doesn't race through them.
                if !event.isARepeat { browser.switchTabs(backwards: backwards) }
                return true
            }
            browser.step(backwards ? -1 : 1)
            return true
        }
        if event.keyCode == 48, !flags.contains(.command), !flags.contains(.option), !flags.contains(.control) {
            if browser.editingTab != nil { return true }
            // "red" then Tab: Reddit, in the field (SiteSearch.swift).
            if browser.fieldShowing, !flags.contains(.shift), browser.lockSiteOffer() { return true }
            if browser.fieldShowing, !browser.offers.isEmpty {
                browser.walk(flags.contains(.shift) ? -1 : 1)
                return true
            }
            return false
        }

        // Shift-Return in the address field, with an engine chosen for it in
        // Settings › Browsing: the words go there instead of to the default
        // engine. With none chosen it isn't taken, and Return has it as
        // before. Only this window's own address field, as ⌘Return below.
        if event.keyCode == 36 || event.keyCode == 76,
           flags.intersection([.command, .shift, .option, .control]) == .shift,
           browser.prefs.shiftEngine != nil, browser.fieldShowing, browser.editingTab == nil,
           let window, event.window === window, ContentView.inAddressField(window) {
            return browser.submitToShiftEngine()
        }

        // ⌃1–⌃9 pick a tab while ⌘1–⌘9 switch spaces (Settings › Spaces &
        // Pins), as in Arc: by the key, as ⌘1–⌘9 below, and before any
        // command a ⌃ digit was given while it was free.
        if KeyCombo.spacesOnCommand, flags.intersection([.command, .shift, .option, .control]) == .control,
           let number = ContentView.digits[event.keyCode], number != 0 {
            browser.select(index: number == 9 ? browser.tabShortcutTargets.count - 1 : number - 1)
            return true
        }

        // Space keys have no menu; other commands arrive here when rebound.
        // A key taken off a command goes back to the page.
        if ShortcutStore.shared.anyChanged || browser.prefs.usesSpaces, let combo = KeyCombo(event: event) {
            if let command = ShortcutStore.shared.customCommand(on: combo) {
                if command.section == .spaces, !browser.showsSpaces { return false }
                if command.section == .profiles, !Profiles.shared.several { return false }
                if Command.split.contains(command.id), !browser.prefs.splitView { return false }
                if Command.dusk.contains(command.id),
                   !Command.duskListed(command.id, darkensPages: browser.prefs.darkensPages, tab: browser.active) { return false }
                if Command.capture.contains(command.id), !browser.prefs.capturesPages { return false }
                if Command.styles.contains(command.id), BoostDoor.host(for: browser.active) == nil { return false }
                // An arrow the text system uses moves the caret, whichever
                // command wears it — Back on ⌘←, or anything else on ⌘↑ or
                // ⌥→. The menu wears the same key, so it is taken off for
                // this press and the event goes on to the field. A letter
                // shortcut is not one of these and still runs.
                if combo.movesCaret, caretIn(event) {
                    let stolen = ContentView.silenceCaretEquivalents()
                    if !stolen.isEmpty {
                        DispatchQueue.main.async { [stolen] in ContentView.restoreCaretEquivalents(stolen) }
                    }
                    return false
                }
                // Held down, the field stays as the press left it, on a key
                // of your own as on ⌘T and ⌘L below. Taken all the same, or
                // the menu, which wears the key too, would run it.
                if event.isARepeat, Command.once.contains(command.id) { return true }
                command.run(browser)
                return true
            }
            if ShortcutStore.shared.isFreed(combo) { return false }
        }

        // A shortcut an extension registered — ⌥⇧D, ⌃⇧Y — before ours, since
        // none of ours use those. Never one of ours, nor one of the Mac's:
        // those an extension doesn't get (see ShortcutStore.adopt).
        if #available(macOS 15.4, *), !flags.intersection([.command, .option, .control]).isEmpty,
           KeyCombo(event: event).map({ !ShortcutStore.shared.keepsFromExtensions($0) }) ?? true,
           Extensions.front.take(event) {
            return true
        }

        guard flags.contains(.command) else { return false }
        let shifted = flags.contains(.shift)

        // ⌥⌘R, Reading Mode, since ⇧⌘R became the hard refresh (below, and
        // Command "view.reader"): the two swapped here as in the menus.
        if flags.contains(.option), !shifted, !flags.contains(.control),
           event.shortcutKey == "r" {
            switch pageFirst(event, key: "r", shifted: false) {
            case .page: return false
            case .spent: return true
            case .search: break
            }
            browser.toggleReader()
            return true
        }

        // ⌥⇧⌘D, dark pages paused (see Dusk.swift), here rather than left to
        // the View menu: its line only exists while dark pages are on, and a
        // menu line that appears after launch doesn't take its key.
        if flags.contains(.option), shifted, !flags.contains(.control), browser.prefs.darkensPages,
           event.characters(byApplyingModifiers: [])?.lowercased() == "d" {
            browser.pauseDusk()
            return true
        }

        // Other shortcuts with ⌥ or ⌃ on top are somebody else's.
        guard !flags.contains(.option), !flags.contains(.control) else { return false }

        // ⌘Return in the address field: what is typed there in a new tab,
        // the one you are on left as it was, as in Safari; ⇧⌘Return goes to
        // it. Here rather than in the field's delegate, which ⌘Return doesn't
        // reliably reach. Only this window's own address field: ⌘Return in a
        // page, the peek, or another box (Settings, History's search) is
        // theirs as before.
        if event.keyCode == 36 || event.keyCode == 76, browser.fieldShowing,
           browser.editingTab == nil, let window, event.window === window,
           ContentView.inAddressField(window) {
            // In ⌘T's field it takes the text as it is, and an ending → took
            // (no longer selected) is part of that: only the editor knows.
            var taken = false
            if browser.launching, let ending = browser.ending, let editor = window.firstResponder as? NSTextView {
                taken = editor.string == browser.typed + ending
                    && editor.selectedRange() != NSRange(location: browser.typed.utf16.count, length: ending.utf16.count)
            }
            browser.submit(aside: true, front: shifted, taken: taken)
            return true
        }
        // The same in a tab's own address, typed into in the column or across
        // the top (#1100): not while renaming it.
        if event.keyCode == 36 || event.keyCode == 76, browser.editingTab != nil, !browser.renamingTab,
           let window, event.window === window, ContentView.inTabAddressField(window) {
            browser.commitTabEdit(aside: true, front: shifted)
            return true
        }

        // ⌘1 through ⌘9, and ⌘0, by the key rather than the character it
        // types. On AZERTY and many other layouts the top row types &, é, "…
        // unless shift is held, so matching the character left these
        // shortcuts dead there; the shortcut belongs to the key, as it does
        // in every other browser. The ninth is the last tab or folded group;
        // a folded group counts once, under its heading.
        if !shifted, let number = ContentView.digits[event.keyCode] {
            if number == 0 {
                browser.resetZoom()
            } else if KeyCombo.spacesOnCommand {
                // The spaces' (above), unless one was taken off: the page's then.
                return false
            } else {
                browser.select(index: number == 9 ? browser.tabShortcutTargets.count - 1 : number - 1)
            }
            return true
        }

        // Keep the clearing controls reachable from a focused page editor.
        if shifted, event.keyCode == 51 {
            browser.clearBrowsingData()
            return true
        }

        // The page's turn first, for the keys it may want (Refs #147).
        switch pageFirst(event, key: key, shifted: shifted) {
        case .page: return false
        case .spent: return true
        case .search: break
        }

        switch key {
        case "t" where !shifted:
            // Held down, the field stays as the press left it: its repeats
            // would put it away and raise it again, over and over.
            if !event.isARepeat { browser.launch() }
        case "t" where shifted:
            browser.reopen()
        case "c" where shifted:
            browser.copyAddressOrPicked()
        case "d" where !shifted:
            // Duplicate Tab's still on a Lun from before it was the
            // bookmark's (ShortcutStore.settle), or once you give it back.
            if ShortcutStore.shared.key(for: "tabs.duplicate") == KeyCombo("d") {
                browser.duplicate()
            } else {
                browser.bookmarkCurrent()
            }
        // Dark pages, the site you're on (see Dusk.swift). Off, the key is
        // the page's.
        case "d" where shifted:
            guard browser.prefs.darkensPages else { return false }
            browser.toggleDusk()
        case "n" where shifted:
            Browsers.newPrivateWindow()
        // Shown, or brought forward if open: never a second one, and never
        // closed by the key that opened it — ⌘W does that, as for any tab.
        case "y" where !shifted:
            browser.recalling = true
        case "j" where shifted:
            browser.showDownloads(keyed: true)
        case "v" where !shifted:
            // Edit › Paste asks AppKit for a target and found none for a
            // SwiftUI field on the Settings page, so ⌘V did nothing there.
            // The event's window knows which field editor has the keys.
            guard let editor = event.window?.firstResponder as? NSTextView,
                  editor.isFieldEditor, editor.isEditable else { return false }
            return editor.tryToPerform(#selector(NSText.paste(_:)), with: nil)
        case "v" where shifted && flags.contains(.option):
            // ⌥⇧⌘V, Paste and Match Style as in Safari: never Paste and Go.
            Browser.pasteMatchingStyle()
        case "v" where shifted:
            // In a text field this key is paste without formatting — a Google
            // Doc, a form, the address field. It only means Paste and Go when
            // nothing is being typed. Passing the key on is not enough: WebKit
            // has no use for ⌘⇧V, hands it back, and the menu's Paste and Go
            // takes it. So the plain paste is done here, as Chrome does.
            // A web view has an input context only while the caret is in
            // something editable, in any frame — including frames the page's
            // own script can't look into, like the one a Google Doc types in.
            if browser.active?.typing == true || browser.active?.built?.inputContext != nil
                || browser.editing || event.window?.firstResponder is NSTextView {
                _ = event.window?.firstResponder?.tryToPerform(#selector(NSTextView.pasteAsPlainText(_:)), with: nil)
            } else {
                browser.pasteAndGo()
            }
        case "p" where !shifted:
            browser.printPage()
        case "f" where !shifted:
            browser.openFind()
        case "g":
            browser.look(forward: !shifted)
        case "m" where shifted:
            browser.pauseMedia()
        case "p" where shifted:
            browser.toggleFloat()
        case "k" where !shifted:
            // Held down, ⌘K walks the list a step at a time; letting go of ⌘
            // takes wherever it stopped. Pressed afresh, it puts it away.
            browser.searchTabsKey()
        case "s" where shifted:
            browser.toggleSidebar()
        case "s" where !shifted:
            // The column or the strip, folded away (see Fold.swift).
            browser.toggleFold()
        // Add This Page's second key, or its own on a Lun from before.
        case "b" where shifted:
            browser.bookmarkCurrent()
        case "," where !shifted:
            browser.tuning = true
        case "h" where shifted:
            browser.toggleHiding()
        case "u" where shifted:
            browser.toggleHidden()
        case "z" where !shifted:
            // While pointing, the last thing hidden comes back.
            if browser.veiling {
                browser.undoHiding()
                return true
            }
            // With Settings › Tabs › ⌘Z reopens a closed tab on, the tab
            // just closed, as ⇧⌘T would bring it back, while closing it is
            // still the last thing done (Browser.lastClose): anything typed
            // or clicked since, and ⌘Z is the page's as before. A caret in a
            // text box the tab landed on doesn't keep it: nothing has been
            // typed there to undo. Only once the page has left the key
            // unused (pageFirst): a document or a drawing keeps its own
            // undo. Not in a panel or another window.
            // The same for a move of tabs into a folder or a group, or out
            // of one, and for tabs put side by side or a divider let go
            // (Browser.lastMove): all of them back in one step.
            // An agent's plan you said yes to is taken back whatever that
            // setting says, and for longer (PlanUndo): then words typed
            // since come first.
            guard let window, event.window === window else { return false }
            if browser.prefs.undoReopensTab, browser.canUndoMove {
                browser.undoMove()
            } else if browser.prefs.undoReopensTab, browser.canUndoClose {
                browser.undoClose()
            } else if Browser.planJustDone, SpaceMove.canUndo(in: browser) {
                // Only just after: later on, words typed there are ⌘Z's.
                SpaceMove.undo(in: browser)
            } else if browser.canUndoPlan, Browser.planJustDone || !undoesTyping(event) {
                browser.undoPlan()
            } else {
                return false
            }
        // ⌘+ arrives as "=" or "+" depending on the keyboard; both mean bigger.
        case "=", "+":
            browser.zoom(by: 1.1)
        case "-":
            browser.zoom(by: 1 / 1.1)
        case "0":
            browser.resetZoom()
        case "w" where !shifted:
            browser.closeFront()
        case "w" where shifted:
            browser.closeWindow()
        case "l" where !shifted:
            // Held down, the field stays up: its repeats would put it away
            // and raise it again, over and over.
            if !event.isARepeat { browser.edit() }
        case "r" where !shifted:
            browser.reload()
        case "r" where shifted:
            // The hard refresh, as in Chrome and Arc (Command "view.reloadOrigin").
            browser.reload(fromOrigin: true)
        case "[":
            shifted ? browser.step(-1) : browser.back()
        case "]":
            shifted ? browser.step(1) : browser.forward()
        default:
            // Moving or selecting text belongs to the editor, not the page's
            // history — in web forms and in the browser's own fields alike.
            guard !shifted, !caretIn(event) else { return false }
            // ⌘← and ⌘→, for hands that never learned the brackets.
            if event.keyCode == 123 { browser.back(); return true }
            if event.keyCode == 124 { browser.forward(); return true }
            return false
        }
        return true
    }
}

/// A page's own fullscreen state changes without changing the Browser's tab
/// identity. Listen to both visible pages so the surrounding chrome follows.
private struct TabImmersionWatch: View {
    let tab: Tab
    let changed: () -> Void

    var body: some View {
        // Once the flag has changed (Tab.immersion), never before: what the
        // window works out from it at once must read the new value.
        Color.clear.frame(width: 0, height: 0)
            .onReceive(tab.immersion) { _ in changed() }
    }
}

/// The update command, as the updater stands: Check for Updates…, Install
/// Update when installing on its own is off, Download Update… when it
/// couldn't install itself, Restart to Update once a newer build is in place.
/// Its own view, so only the updater's changes redraw it (see SearchApp.body).
private struct UpdateMenuItem: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        switch updater.stage {
        case .none:
            Button(updater.checking ? "Checking for Updates…" : "Check for Updates…") { updater.checkByHand() }
                .disabled(updater.checking)
        case .waiting:
            Button("Install Update") { updater.install() }
        case .fetching:
            Button("Downloading Update…") {}
                .disabled(true)
        case .ready:
            Button("Restart to Update") { updater.relaunch() }
        case .offered:
            Button(updater.fetchingDisk ? "Downloading Update…" : "Download Update…") { updater.openDisk() }
                .disabled(updater.fetchingDisk)
        }
    }
}

/// SwiftUI's window, around whichever browser it holds now (see SceneSlot):
/// the slot's own AppKit view, whose browsers' views a trade moves in and
/// out (Browsers.rehost). No smaller than a browser can be laid out in.
struct SceneRoot: View {
    let slot: SceneSlot

    var body: some View {
        Slot(slot: slot)
            .ignoresSafeArea()
            .frame(minWidth: 640, minHeight: 420)
            .onAppear { Browsers.restoreOnce() }
    }

    /// A view of its own around the one slot: SwiftUI making its window
    /// again tears the old one's views down, and the slot itself, handed
    /// over, could be taken out of the new window by then.
    private struct Slot: NSViewRepresentable {
        let slot: SceneSlot

        func makeNSView(context: Context) -> NSView {
            // At the slot's own size, never zero: the browser's live view
            // inside would lay itself out at nothing before SwiftUI sizes it.
            let view = NSView(frame: NSRect(origin: .zero, size: slot.frame.size))
            slot.frame = view.bounds
            slot.autoresizingMask = [.width, .height]
            view.addSubview(slot)
            return view
        }

        /// The room it's offered, whatever that is, as a colour takes it.
        /// Left to AppKit, SwiftUI asked for the view's fitting size at
        /// each pass of the window's layout, and AppKit worked it out by
        /// gathering the constraints of every view in the window: with a
        /// few thousand tabs in the column, most of a tab pick's time, and
        /// seconds a click (#1190).
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions(by: slot.frame.size)
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }
}

/// A file being brought in, in the background (#380): its name, how far it
/// has got, and Cancel — in the corner, in the quiet grey of everything
/// else that floats over the page.
private struct ImportProgress: View {
    @ObservedObject var browser: Browser
    let job: Browser.FileImportJob

    private var fraction: CGFloat? {
        guard let total = job.total, total > 0 else { return nil }
        return min(1, CGFloat(job.completed) / CGFloat(total))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(job.filename)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(job.message)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
            bar
            footer
        }
        .padding(14)
        .frame(width: 250, alignment: .leading)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .padding(20)
        .transition(.opacity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Importing \(job.filename), \(job.message)")
    }

    private var bar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.undone)
                if let fraction {
                    Capsule().fill(Palette.soft).frame(width: geo.size.width * fraction)
                }
            }
        }
        .frame(height: 3)
    }

    private var footer: some View {
        HStack {
            if let total = job.total, total > 0 {
                Text("\(job.completed.formatted()) of \(total.formatted())")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 0)
            // Quick answers the pointer and the press, and dims while it
            // can't be pressed: "Cancelling…" looked as live as "Cancel".
            Quick(job.cancelling ? "Cancelling…" : "Cancel") { browser.cancelFileImport() }
                .disabled(job.cancelling)
        }
    }
}

/// The History menu's last few places, drawn again when they change
/// (Browser.recentMenu) and not with every change to the window.
private struct RecentlyVisited: View {
    let browser: Browser
    @ObservedObject var menu: RecentMenu

    var body: some View {
        ForEach(browser.recentlyVisited) { trace in
            Button {
                browser.open(trace.url, foreground: true)
            } label: {
                MenuLine(title: trace.title.isEmpty ? Address.withoutWWW(trace.address) : trace.title, url: trace.url)
            }
        }
    }
}

/// A line of History › Recently Closed: a tab or a bulk close, back in this
/// window, or a window of its own.
private struct ClosedRow: View {
    let browser: Browser
    let line: Browser.ClosedLine

    var body: some View {
        switch line {
        case .tab(let ghost):
            Button {
                browser.reopen(ghost)
            } label: {
                MenuLine(title: browser.closedTitle(for: ghost), url: ghost.url)
            }
        case .window(let window):
            Button {
                Browsers.reopenWindow(window.id)
            } label: {
                if let page = window.page { MenuLine(title: window.title, url: page) } else { Text(window.title) }
            }
        }
    }
}

/// See Browser.recentMenu.
final class RecentMenu: ObservableObject {}
