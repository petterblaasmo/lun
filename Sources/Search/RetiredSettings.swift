import Foundation

// The switches Lun took out of Settings.
//
// Settings had 154 rows, most of them a fair answer to one person's
// request and off unless asked for. Lun keeps the ones worth choosing and
// fixes the rest (26 Nov 2026): no row, nothing in the find field. Most
// are fixed at what they already did by default, their stored choice put
// aside so the default is what is read. Twenty-two that were off unless
// asked for are fixed on instead (`fixed`): each was a better browser than
// the one without it, and none was worth a switch.
//
// Retired, not deleted: the code behind each switch, its property on
// Preferences and its tests are left as they were, so what comes from
// upstream still fits. Lun's difference is this one file, and the few
// lines that read it (SettingsIndex.offered, Preferences.init, WhatsNew).
// A switch brought back (`returned`, 27 Nov 2026) gets its row again and
// the choice that was put aside.

enum RetiredSettings {
    /// Rows of SettingsIndex that are no longer drawn or found.
    static let rows: Set<String> = [
        // Fixed at their default.
        "sidebar.foldIcons", "layout.cardsFullScreen", "toolbar.left", "tabs.compact",
        "window.glass.style", "tabs.liquid", "sidebar.doorsUp", "helm.shown", "foot.shown", "sidebar.foldButton",
        "tabs.reading", "bookmarks.newTabOnly", "tabs.newAfterLast", "tabs.keepWindow",
        "tabs.closeGoesBack", "tabs.switcherBehindFirst", "tabs.lazy",
        "tabs.sleep.dim", "tabs.shortcuts", "tabs.address", "tabs.clickAddressOnly", "tabs.clickKeepsName",
        "search.shift", "reader.twins", "float.style", "float.minimize",
        "fullscreen.escapeTwice", "fullscreen.keepsWindow", "pages.120", "spaces.buttons", "pins.keep",
        "pins.commandNewTab", "field.hidesPage", "newtab.recent", "passkeys", "privacy.clickIDs", "privacy.gpc",
        "keys.backspaceBack", "swipe.history", "updates.notice",
        // One height for a tab's row, 32 points with 13 point titles, as it
        // was unless asked for: the taller one was taste, with no clear
        // winner, and text too small to read is the Mac's to make larger.
        "sidebar.roomy",
        // Said twice: the Mac's own setting, or another row, decides.
        "scrollbars.fade", "tabs.highContrast", "motion.instant", "pins.linksNewTab", "launcher.little",
        // Drawn inside another row now (Show the bookmarks bar, Bring
        // things over, Open the address field from any app).
        "bookmarks.side", "arc.import", "launcher.key",
        // From before.
        "address.width", "glyph", "news.updates", "news.iphone",
        // A link from another app opens in a tab, as in every other browser:
        // the small window it opened in instead, on by default for a new
        // install, was a second place for a page to be. The window itself
        // is still there for whoever asks for it from a tab's menu.
        "links.little",
        // Always on (see `fixed`).
        "downloads.open", "sidebar.slides", "sidebar.narrowIcons", "sidebar.player",
        "tabs.pinCounts", "tabs.give", "motion.light", "tabs.frontBeside", "tabs.swipeBackCloses",
        "tabs.undoReopens", "tabs.popupWindows", "links.little.tabs", "reader.follows", "video.keys",
        "pins.folders", "field.window", "newtab.arc", "commandbar", "privacy.httpsFirst",
        "links.peek.stays", "links.optionSplit", "wheel.smooth", "pages.bounce",
        // The downloads button, always there (29 Nov 2026): off, it showed
        // only while a file came in, and with no row to turn it on the list
        // was behind ⇧⌘J, the History menu and a typed command alone.
        "downloads.button",
        // General, cut to its choices (1 Dec 2026). Asked before quitting
        // only while a download comes in (Links.shouldQuit); screenshots
        // left where the Mac puts them; the last session back at launch.
        "quit.confirm", "downloads.screenshots", "start.fresh",
        // Sync Macs through a folder: Sync with iCloud does it. The code
        // stays; the folder chosen is put aside, so it no longer runs.
        "sync",
        // Drawn inside the row above them now: Make Lun open email links
        // under Email links open in, Delete Lun's data from iCloud under
        // Sync with iCloud, Ask each time in Save downloads to.
        "mail.default", "icloud.erase", "downloads.ask",
        // Appearance, cut to its six choices (1 Dec 2026). At their
        // default: pages left as they are, the page as a card, the New Tab
        // row, a new tab's background following the space's colour (no
        // Home background), titles only on the bookmarks bar.
        "pages.dusk", "layout.cards", "sidebar.newTabRow", "home.theme", "bookmarks.iconsOnly",
        // Fixed (see `fixed`): the loading line and animated downloads on,
        // the Home bookmarks on a new tab off.
        "fold.loadingLine", "motion.downloads", "home.grid",
        // Drawn inside another choice: Address bar above the page in Address
        // bar, Transparency and Grain in the space's colour field.
        "address.place", "window.glass.clear", "window.glass.grain",
        // Tabs & Spaces, cut to its six choices (1 Dec 2026). Tabs sleep
        // and dim while left alone, at the usual pace; a new tab goes after
        // the one you're on. Off: ⌘W on the last page and under the field,
        // keys that leave out pins, the same tabs in every window, ⌘1–⌘9
        // for spaces, site tiles. Set Up Like Arc goes: Lun's choices are
        // Arc's now.
        "tabs.sleep", "tabs.newPlace", "tabs.switcherLeavesOutPins", "tabs.closeWindow", "field.closesTab",
        "tabs.mirror", "spaces.commandNumbers", "home.tiles", "pins.preview", "arc.setup",
        // Fixed on (see `fixed`).
        "tabs.clickRenames", "pins.list", "pins.colour",
        // Drawn inside Profiles now.
        "profiles.oneWindow",
        // Browsing, cut to its four choices (1 Dec 2026). At their default:
        // Peek with Shift-click, the video floating out when you switch
        // tabs, Meet's own mini window, the Mac's language to translate to,
        // pages at 100% (⌘+ and ⌘− per site as before), Capture pages, and
        // off: copying captures only and the middle button scrolling.
        "links.peek", "float.own", "meet.pip", "translate.target", "pageZoom", "pages.capture",
        "pages.capture.copyOnly", "autoscroll",
        // Fixed on (see `fixed`).
        "field.top", "fullscreen.inPlace", "hiding.shapes", "split.controls",
        // Drawn inside Search with now: suggestions come from the engine.
        "search.suggest",
        // Privacy & Passwords, cut to its four choices and its actions (1
        // Dec 2026). At their default: cross-site tracking prevented, sites
        // asking before notifications.
        "sites.keep", "notifications.ask",
        // Drawn inside Save and fill passwords now, Touch ID always asked
        // (see `fixed`).
        "passwords.fill", "passwords.fill.prove",
        // About, cut to its choice, its links and Developer (1 Dec 2026).
        // At their default: the Web Inspector in Lun's look, Developer Mode
        // for local sites on, and your own style for a site, which stays
        // in the View menu.
        "inspector.chrome", "inspector.dark", "developer.local", "sites.styles",
        // Off, both of them (1 Dec 2026): the column stays out until ⌘S puts
        // it away, and a link from another app opens in a tab of the space
        // it is sent to, with no panel asking first.
        "sidebar.hides", "links.ask",
    ]

    /// The switches fixed at something other than their default, with what
    /// each is fixed at: on, and for Downloads the card floating by its
    /// button. Written at launch, since some are read straight from the
    /// store (Motion), not only by Preferences.
    static let fixed: [(key: String, value: Any)] = [
        ("downloads.open", DownloadsOpening.popover.rawValue),
        ("sidebar.narrowIcons", true),
        ("sidebar.player", true), ("tabs.pinCounts", true), ("tabs.give", true), ("motion.light", true),
        ("tabs.frontBeside", true), ("tabs.swipeBackCloses", true), ("tabs.undoReopens", true),
        ("tabs.popupWindows", true), ("links.little.tabs", true), ("reader.follows", true),
        ("video.keys", true), ("pins.folders", true), ("field.window", true),
        ("newtab.arc", true), ("commandbar", true),
        ("links.peek.stays", true), ("links.optionSplit", true), ("wheel.smooth", true), ("pages.bounce", true),
        ("downloads.button", true),
        // Appearance (1 Dec 2026): the loading line, animated downloads and
        // the Liquid Glass tab wherever the Mac has it on; the sidebar
        // button and the Home bookmarks on a new tab off.
        ("fold.loadingLine", true), ("motion.downloads", true), ("tabs.liquid", true),
        ("sidebar.foldButton", false), ("home.grid", false),
        // Tabs & Spaces (1 Dec 2026): sleeping tabs dimmed, closing a tab
        // going back to the one before, background tabs loading when you go
        // to them, tab numbers while ⌘ is held, a new tab left when the
        // last one closes, double click to rename, pinned rows and pinned
        // squares in colour.
        ("tabs.sleep.dim", true), ("tabs.closeGoesBack", true), ("tabs.lazy", true), ("tabs.shortcuts", true),
        ("tabs.newAfterLast", true), ("tabs.clickRenames", true), ("pins.list", true), ("pins.colour", true),
        // Browsing (1 Dec 2026): Return takes the top suggestion, full
        // screen stays on this desktop, Esc twice leaves it, the floating
        // video minimizes, the site's own Markdown is read, Hide Elements
        // moves and resizes, and Split View has its controls.
        ("field.top", true), ("fullscreen.inPlace", true), ("fullscreen.escapeTwice", true), ("float.minimize", true),
        ("reader.twins", true), ("hiding.shapes", true), ("split.controls", true),
        // Privacy (1 Dec 2026): Touch ID, or the Mac's password, before a
        // saved password goes into a page.
        ("passwords.fill.prove", true),
    ]

    /// The defaults keys those switches wrote. Put aside at launch, so each
    /// reads as its default. "glyph" is not among them: its being there at
    /// all says this install is one from before the welcome (Preferences),
    /// so it is left and only its value is no longer read.
    static let keys: [String] = [
        "sidebar.foldIcons", "layout.cardsFullScreen", "toolbar.left", "tabs.compact",
        "window.glass.style", "sidebar.doorsUp",
        "helm.back.hidden", "helm.forward.hidden", "helm.reload.hidden",
        "foot.extensions.hidden", "foot.bookmarks.hidden", "foot.profile.hidden",
        "tabs.reading", "bookmarks.newTabOnly",
        "tabs.keepWindow", "tabs.switcherBehindFirst", "tabs.address",
        "tabs.clickAddressOnly", "tabs.clickKeepsName", "search.shift", "search.shiftCustom",
        "float.style", "fullscreen.keepsWindow",
        "pages.120", "pages.120.mode", "spaces.buttons", "pins.home", "pins.peek", "pins.commandNewTab",
        "field.hidesPage", "newtab.recent", "passkeys", "privacy.clickIDs", "privacy.gpc",
        "keys.backspaceBack", "swipe.history", "update.notice",
        "scrollbars.fade", "tabs.highContrast", "motion.instant", "pins.linksNewTab", "launcher.little",
        "address.width",
        // Fixed on for a day, then back to off: ⌘S and the window's edge
        // move the column on its short springs, which is how it was liked.
        // Put aside like the rest, so the day it was on is undone too.
        "sidebar.slides",
        // Fixed on for a day too, then back to off: a site with no HTTPS
        // took five seconds or more to load, or never did, while the
        // attempt over HTTPS ran out (info.cern.ch stayed blank through a
        // reload). WebKit still upgrades the hosts it knows have HTTPS.
        "privacy.httpsFirst",
        // Links from other apps in a small window: off (see `rows`).
        "links.little",
        // Roomier tabs: the one height (see `rows`).
        "sidebar.roomy",
        // General (see `rows`).
        "quit.confirm", "downloads.screenshots", "start.fresh", "sync.folder",
        // Appearance (see `rows`).
        "pages.dusk", "layout.cards", "sidebar.newTabRow", "bookmarks.iconsOnly",
        "home.theme", "home.theme.image", "home.tuning", "home.shuffle",
        // Tabs & Spaces (see `rows`).
        "tabs.sleep", SleepPace.key, "tabs.newPlace", "tabs.switcherLeavesOutPins", "tabs.closeWindow",
        "field.closesTab", "tabs.mirror", "spaces.commandNumbers", "home.tiles", "pins.preview",
        // Browsing (see `rows`).
        "links.peek", "links.peekClick", "float.leave", "float.away", "meet.pip", "translate.target", "pageZoom",
        "pages.capture", "pages.capture.copyOnly", "autoscroll",
        // Privacy (see `rows`).
        "sites.keep", "notifications.ask",
        // About (see `rows`). Developer Mode's own sites are kept: they are
        // a list, not a choice.
        "inspector.chrome", "inspector.dark", DevMode.localKey, "sites.styles",
        // Hiding the column at the edge, and asking which space (see
        // `rows`). The last answers to Which Space are kept: a note of
        // where things were left, not a choice.
        "sidebar.hides", "links.ask",
    ]

    /// What's New's switches for the same things, by the title its card
    /// gives them: not offered there either.
    static let offers: Set<String> = [
        "Links from pins open in a new tab", "Keep the window when its last tab closes",
        "Clicking the tab you're on keeps its name", "Fade scroll bars", "Update ready, in the window",
        "Bookmarks bar only on new tabs",
        "Click the tab you're on to edit its address", "Sidebar button",
        "One button per space", "Buttons at the top", "Dim sleeping tabs", "High contrast tab text",
        "Keep the card in full screen", "⌘-click on a pin opens a new tab", "Close goes back",
        "Tab numbers while ⌘ is held", "Escape twice to leave full screen", "Pins keep their site",
        "Pages at 120 Hz", "Roomier tabs",
        // Always on.
        "Space and arrow keys control videos", "The field in the middle of the window",
        "Smooth scrolling with a mouse wheel",
        "Unread counts on pinned tabs", "Narrow to icons", "Swipe back closes a link's tab",
        "⌘T finds your open tabs", "Try HTTPS first", "⌥-click a link opens it in Split View",
        "Bounce at the top and bottom", "Slide the column in and out", "Commands in the address field",
        "Folders in pinned rows", "Always show the downloads button",
        // Cut to the choices (1 Dec 2026).
        "Show screenshots in Downloads", "Address bar above the page", "Loading line along the page's top",
        "Animate downloads", "Icons only on the bookmarks bar", "Pinned squares in colour",
        "Switching tabs by key leaves out pinned tabs", "Close the window with its last page",
        "⌘W closes the tab under the address field", "Site tiles on a new tab", "Double click to rename",
        "Return takes the top suggestion", "Copy captures only", "Move and resize with Hide Elements",
        "Controls over a page in Split View", "Full screen stays on this desktop",
    ]

    /// Where a put-aside choice is kept, should its switch ever come back.
    static func aside(_ key: String) -> String { "retired." + key }

    /// The switches that came back, each with its row again, and its What's
    /// New offer if it had one; and whether it had been fixed on rather than
    /// at its default.
    static let returned: [(key: String, wasFixed: Bool)] = [
        // None now: the five that came back are Lun's call again since the
        // cut of 1 Dec 2026 (see `rows`).
    ]

    /// Noted once a returned switch's choice is back, so it is done once.
    static func back(_ key: String) -> String { "returned." + key }

    /// Puts back, once, what retiring a switch that came back put aside.
    /// One fixed on goes back to its default unless a choice was put aside
    /// for it: an "on" chosen before it was fixed can't be told from the
    /// fixed one, and the default is what the switch's row says.
    static func bringBack(_ store: UserDefaults) {
        for (key, wasFixed) in returned where !store.bool(forKey: back(key)) {
            if let was = store.object(forKey: aside(key)) {
                store.set(was, forKey: key)
                store.removeObject(forKey: aside(key))
            } else if wasFixed {
                store.removeObject(forKey: key)
            }
            store.set(true, forKey: back(key))
        }
    }

    /// Puts every stored choice of a retired switch aside, so the default
    /// is read, and writes what the fixed ones are fixed at. Before anything
    /// in Preferences reads the store. A switch that came back gets its
    /// choice back first.
    static func settle(_ store: UserDefaults) {
        bringBack(store)
        for key in keys {
            guard let was = store.object(forKey: key) else { continue }
            store.set(was, forKey: aside(key))
            store.removeObject(forKey: key)
        }
        for (key, value) in fixed {
            let was = store.object(forKey: key) as? NSObject
            guard was?.isEqual(value) != true else { continue }
            if let was { store.set(was, forKey: aside(key)) }
            store.set(value, forKey: key)
        }
    }

    /// Not in a test run: the tests of what these switches do set them
    /// first, and were written against the defaults. LUN_SETTLE=1 runs the
    /// tests as the app is, to see what the fixed ones change.
    static var applies: Bool {
        !Store.testing || ProcessInfo.processInfo.environment["LUN_SETTLE"] != nil
    }
}
