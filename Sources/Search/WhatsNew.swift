import SwiftUI

// What's new, once, after an update.
//
// New features start off, so someone who never opens Settings never meets
// them (a reply on X). The first time a newer version opens, a small card
// shows its new switches, each with a line of what it does and the switch
// itself, and — so nothing gets lost — the switches from earlier versions
// that are still off. Nothing else: few words (Drice). Closed, it
// doesn't come back for that version. Not after a fresh install: the welcome
// is for that. "Everything that's new…" opens that version's notes, the
// ones its release on GitHub was given from CHANGELOG.md.
//
// The versions are Lun's (0.1.x), and so are the switches: the ones a Lun
// version added to Settings, off unless turned on. Upstream's cards and
// switches (1.0.4 to 1.0.20) are not kept: all of that was in the first
// Lun, and a number of theirs is later than every one of Lun's.
//
// A release edits `toggles` (its new switches, marked with its version)
// and `releases` (that it has a card).
//
// A few switches lead: first on every card, above that version's own, for
// as long as they are off. Sync with iCloud and Handoff do, since 22 Nov
// 2026: on for a new install (SyncDefault.swift), offered here to everyone
// who had Lun before and never turned them on.

enum WhatsNew {
    /// A switch the card offers: the same setting as in Settings.
    struct Toggle {
        let title: String
        let detail: String
        /// The version it came in.
        let since: String
        let get: @MainActor (Preferences) -> Bool
        let set: @MainActor (Preferences, Bool) -> Void
        /// Whether it can do anything now: a switch that needs another one
        /// on stays off the card until it is.
        var shown: @MainActor (Preferences) -> Bool = { _ in true }
        /// First on every card while it is off, whatever its version.
        var lead = false
    }

    /// A version that has a card.
    struct Release {
        let version: String
    }

    /// Every switch worth meeting, the leading ones first, then oldest
    /// last. The card shows the leading ones still off, this version's, and
    /// the older ones still off. Only switches that are off unless turned
    /// on, and that Settings still has a row for (WhatsNewTests): one that
    /// is on for everyone who never touched it has nothing to offer, and
    /// turning it off isn't asked about again.
    static let toggles: [Toggle] = [
        // Leading, in this order (see the top of this file).
        Toggle(title: "Sync with iCloud", detail: "Your tabs, pins and spaces on your iPhone and your other Macs, end-to-end encrypted.",
               since: "0.1.4", get: { _ in ICloudSync.shared.on },
               set: { _, on in on ? ICloudSync.shared.turnOnOrWait() : ICloudSync.shared.turnOff() },
               // Never beside the folder sync: the two would undo each other.
               // Not offered while it starts only from its own switch
               // (SyncDefault.asksFirst); still there to turn off.
               shown: { _ in ICloudSync.shared.on || (!Sync.shared.on && !SyncDefault.asksFirst) }, lead: true),
        Toggle(title: "Handoff to your iPhone", detail: "The page in front comes up in your iPhone's and iPad's app switcher.",
               since: "0.1.0", get: { $0.handoff }, set: { $0.handoff = $1 }, lead: true),

        Toggle(title: "Favorites", detail: "The squares at the top are large tiles, the same in every space.",
               since: "0.1.6", get: { $0.favorites }, set: { $0.favorites = $1 }),
        Toggle(title: "Pinned squares in colour", detail: "Sleeping pins stay bright, and the one you're on is edged in its icon's colours.",
               since: "0.1.6", get: { $0.pinColours }, set: { $0.pinColours = $1 },
               shown: { $0.sidebar && !$0.sideIcons }),
        Toggle(title: "Switching tabs by key leaves out pinned tabs", detail: "⌃Tab, Next and Previous Tab, and ⌘1 to ⌘8 move among regular tabs only.",
               since: "0.1.6", get: { $0.switcherLeavesOutPins }, set: { $0.switcherLeavesOutPins = $1 }),
        Toggle(title: "Close the window with its last page", detail: "⌘W on the only page closes the window instead of leaving an empty tab.",
               since: "0.1.6", get: { $0.closesWindowWithLast }, set: { $0.closesWindowWithLast = $1 }),
        Toggle(title: "⌘W closes the tab under the address field", detail: "Otherwise it puts the field away first.",
               since: "0.1.6", get: { $0.closesTabUnderField }, set: { $0.closesTabUnderField = $1 }),
        Toggle(title: "Full screen stays on this desktop", detail: "A video fills the screen where it is, without sliding to a desktop of its own.",
               since: "0.1.3", get: { $0.fullScreenInPlace }, set: { $0.fullScreenInPlace = $1 }),
        Toggle(title: "Address bar above the page", detail: "Back, forward, reload and the address in a row over the page, also with the sidebar hidden.",
               since: "0.1.3", get: { $0.addressPlace == .page }, set: { $0.addressPlace = $1 ? .page : .side },
               shown: { $0.addressLine && $0.sidebar }),
        Toggle(title: "Refuse cookie banners", detail: "A site's cookie pop-up is answered No and closed, usually before you see it.",
               since: "0.1.3", get: { $0.refusesCookieBanners }, set: { $0.refusesCookieBanners = $1 }),

        Toggle(title: "Site tiles on a new tab", detail: "Small chips of your sites under a new tab's address field; add, edit and move them there.",
               since: "0.1.2", get: { $0.homeTiles }, set: { $0.homeTiles = $1 }),
        Toggle(title: "Loading line along the page's top", detail: "A thin line along the page's top while it loads, with the tabs in sight or folded away.",
               since: "0.1.2", get: { $0.showsLoadingLine }, set: { $0.showsLoadingLine = $1 }),
        Toggle(title: "Double click to rename", detail: "A click on the tab you're on opens its name to type over, not its address.",
               since: "0.1.2", get: { $0.tabClickRenames }, set: { $0.tabClickRenames = $1 },
               shown: { !$0.iconColumn }),
        Toggle(title: "Return takes the top suggestion", detail: "Return goes to the place on top of the field's list as you type; ↑ lets go of it.",
               since: "0.1.2", get: { $0.returnTakesTop }, set: { $0.returnTakesTop = $1 }),
        Toggle(title: "Show screenshots in Downloads", detail: "Screenshots you take with ⇧⌘3, ⇧⌘4 or ⇧⌘5 appear in the list, ready to drag onto a page.",
               since: "0.1.2", get: { $0.screenshotsInDownloads }, set: { $0.screenshotsInDownloads = $1 }),
        Toggle(title: "Animate downloads", detail: "A new download arcs into the downloads button, and a check shows when it's in.",
               since: "0.1.2", get: { $0.animatesDownloads }, set: { $0.animatesDownloads = $1 }),
        Toggle(title: "Copy captures only", detail: "Capture… puts the picture on the clipboard, with no PNG saved in your downloads folder.",
               since: "0.1.2", get: { $0.copiesCapturesOnly }, set: { $0.copiesCapturesOnly = $1 },
               shown: { $0.capturesPages }),
        Toggle(title: "Move and resize with Hide Elements", detail: "Drag what is outlined to move it, its right or bottom edge to resize it.",
               since: "0.1.2", get: { $0.hidingShapes }, set: { $0.hidingShapes = $1 }),
        Toggle(title: "Controls over a page in Split View", detail: "Under the pointer: move it left or right, take it out of the split, or close it.",
               since: "0.1.2", get: { $0.splitControls }, set: { $0.splitControls = $1 }),
        Toggle(title: "Icons only on the bookmarks bar", detail: "Each bookmark its site's icon, its name on hover. Folders keep their names.",
               since: "0.1.2", get: { $0.bookmarksIconsOnly }, set: { $0.bookmarksIconsOnly = $1 },
               shown: { $0.bookmarksBar }),

        // Two of upstream's, numbered as upstream's: later than every Lun
        // version, so on no card.
        Toggle(title: "Videos wait for a click", detail: "Videos don't start by themselves, even without sound.",
               since: "1.0.4", get: { $0.waitsForPlay }, set: { $0.waitsForPlay = $1 }),
        Toggle(title: "Always show the downloads button", detail: "Your downloads one click away, beside the other buttons.",
               since: "1.0.4", get: { $0.alwaysShowsDownloads }, set: { $0.alwaysShowsDownloads = $1 }),

    ]
    // Not the ones Lun took out of Settings: there is nothing to turn on.
    .filter { !RetiredSettings.offers.contains($0.title) }

    static let releases: [Release] = [
        Release(version: "0.1.6"),
        Release(version: "0.1.4"),
        Release(version: "0.1.3"),
        Release(version: "0.1.2"),
        Release(version: "0.1.1"),
    ]

    /// What a card opened now lists: first the leading switches still off,
    /// then the version's own; under their caption, the earlier ones still
    /// off.
    @MainActor static func rows(for release: Release, prefs: Preferences) -> (leading: [Toggle], own: [Toggle], earlier: [Toggle]) {
        (toggles.filter { $0.lead && !$0.get(prefs) && $0.shown(prefs) },
         toggles.filter { !$0.lead && $0.since == release.version && $0.shown(prefs) },
         toggles.filter { !$0.lead && older($0.since, than: release.version) && !$0.get(prefs) && $0.shown(prefs) })
    }

    /// This version's card, when it has one.
    static var current: Release? { releases.first { $0.version == Updater.version } }

    /// Version strings in order: 0.1.10 after 0.1.9.
    static func older(_ one: String, than other: String) -> Bool {
        let a = one.split(separator: ".").compactMap { Int($0) }
        let b = other.split(separator: ".").compactMap { Int($0) }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x < y }
        }
        return false
    }

    static let seenKey = "whatsnew.seen"

    /// At launch, once: whether the card is due. Not on a fresh install (the
    /// welcome is up, and this version counts as seen), nor in a test world
    /// unless the bench asks; otherwise once per version that has a card,
    /// and only with a switch to list on it.
    ///
    /// The version last seen is only ever asked whether it is this one,
    /// never which of the two is later: a Lun before 0.1.4 kept none, and
    /// a number left by upstream (1.0.x, later than any of Lun's) is no
    /// version of Lun's, so both are shown this version's card.
    @MainActor static func due(prefs: Preferences, welcoming: Bool, version: String = Updater.version,
                               store: UserDefaults = Store.settings, testing: Bool = Store.testing) -> Bool {
        guard let release = releases.first(where: { $0.version == version }), !testing else { return false }
        let seen = store.string(forKey: seenKey)
        store.set(release.version, forKey: seenKey)
        guard !welcoming, seen != release.version else { return false }
        let rows = rows(for: release, prefs: prefs)
        return !(rows.leading + rows.own + rows.earlier).isEmpty
    }

    /// Where "Everything that's new…" leads: the version's release on
    /// GitHub, whose notes are its part of CHANGELOG.md (release.sh).
    static func notes(_ release: Release) -> URL? {
        URL(string: "https://github.com/\(Updater.repository)/releases/tag/v\(release.version)")
    }

    /// Search › What's New… and the About window's button (idea 968): this
    /// version's card again, exactly as after an update, switches and all.
    /// Nothing is marked: the card was already seen once.
    @MainActor static func showAgain(in browser: Browser) {
        guard current != nil else { return }
        browser.newsShowing = true
    }

    // MARK: - every version's notes

    /// What a version brought, for Settings › About › What's New…
    struct Notes {
        let version: String
        let date: String
        /// A sentence or two: what the version is about.
        let headline: String
        let new: [String]
        let better: [String]
        let fixed: [String]
    }

    /// Newest first.
    static let notes: [Notes] = [
        Notes(
            version: "1.0.20", date: "24 November 2026",
            headline: "Your fixes, from the Dock to extension popups.",
            new: [
                "Sync with iCloud carries your tab groups with your open tabs: on another Mac, History › Tabs on Your Other Devices lists them by group, with Open All in Tab Group.",
                "Links from pinned tabs can open in a tab of their own, in Settings › Spaces & Pins.",
                "Keep the window when its last tab closes: ⌘W on the last, empty tab leaves it there, as in Arc, in Settings › Tabs.",
                "Clicking the tab you're on can keep its name while the address bar is shown, in Settings › Tabs.",
                "A pinned row taken away from its page goes back with a click on its icon, as in Arc.",
                "Several picked tabs move together into a pin folder or a group, and ⌘Z puts them back in one step.",
                "A coding agent using Lun shows as a card at the foot of the sidebar with Stop, like \"Update ready\".",
                "Scroll bars that fade once scrolling stops, even with a mouse, in Settings › Appearance › Window.",
                "Drag a finished download out of the Downloads list as its file, onto a page or into the Finder.",
                "Send links to a space: links from other apps that match none of your sites can go to a space you pick.",
                "A peek can share your screen, so Google Meet's Present now works from a pinned Calendar or Gmail.",
                "vnc://, ssh:// and other apps' addresses typed in the field open in their app.",
                "Space and the arrow keys play, pause and seek a clicked video, in Settings › Videos.",
                "When an update is ready, \"Update ready\" and Restart show at the foot of the sidebar, or as a pill by the tabs. On, in Settings › About.",
                "Developer Tools Lite (Lighthouse, Recorder, device toolbar) and Developer Tools Full (Chrome-style panels docked beside the page): optional downloads in Settings › About › Developer. Web Inspector stays the default.",
                "Pinned tabs have Site Information… in their right-click menu, so a pinned site's ad blocking and other settings can be changed.",
                "The bookmarks bar can show only on new tabs, in Settings › Appearance › Tabs.",
                "A custom search engine can have a suggestions address, in Settings › Browsing › Search with.",
            ],
            better: [
                "Settings is easier to find your way in: Sync and other devices, and Closing and switching, have groups of their own, and the two syncs say how they differ.",
                "⌘S with the page as a card: the page, the column and the window's buttons slide together, the page and the side panel edge to edge once folded, and the column brought out over it floats as a rounded card.",
                "Go to a tab that has the page works without small windows too.",
                "Find on Page finds text inside pages' own components, as on Reddit and MSN.",
                "Extension popups take their content's size and follow it, growing and shrinking.",
                "With AdGuard, Lun no longer compiles its rules twice at every launch.",
                "A saved password is offered in the email box of more sign-ins.",
                "Hidden on This Site… lets a restored row go at once, and can be moved.",
                "A space's Colour… previews the colour as the window will wear it.",
            ],
            fixed: [
                "⇧⌘B with the Bookmarks button hidden now says \"Bookmarked\" or \"Already a bookmark\".",
                "The small window from the address field from any app opening behind the app you were in.",
                "The Dock icon doing nothing while the floating video was up, and the first window missing from the Window menu.",
                "A page that fails to load showing the page it was leaving in the field: it now shows and copies the address that failed.",
                "⌘T, ⌘W, ⌘L and the other ⌘ shortcuts with the Dvorak – QWERTY ⌘ layout following the Dvorak letters.",
                "⌘T's and ⌘L's field in the middle of the window not taking the keys.",
                "⌘T's and ⌘L's field losing the keys as it finished opening, on macOS 27.",
                "⌘W going round between a pin and a new tab, and closing a pin not going back to the pin before it.",
                "A closed tab's page process left spinning a core.",
                "An extension's popup sent without its window's sign-ins, extension pages in quirks mode, and the extensions list closing as it opened.",
                "A menu along the page's edge opening under the folded sidebar, and a tab dragged along the hidden sidebar opening Split View.",
                "Settings › Themes in a narrow window, scroll bars on Lun's own pages, the sidebar's foot buttons and long tab titles.",
            ]
        ),
        Notes(
            version: "1.0.19", date: "23 November 2026",
            headline: "Your fixes, and more of Arc's ways.",
            new: [
                "Set Up Like Arc turns on Arc's newer habits too, and is offered on the welcome and after an Arc import.",
                "Lun › What's New… brings this card back.",
                "File › Open File…, Paste and Match Style, Open Link in Private Tab, Open Image in Split View and New Tab in Group.",
                "A » at the end of the bookmarks bar for what doesn't fit, icons only if you like, and a middle-click or ⌘-click on a folder opens all of it.",
                "Touch ID before a saved password is filled, in Settings › Passwords.",
                "Unread counts on pinned tabs, and every site's camera, microphone, location and notification choice listed in Settings › Privacy.",
                "Keys of your own for the next and previous space and for each profile, in Settings › Keyboard & Mouse › Shortcuts.",
                "Hide back, forward, reload and the buttons under the sidebar, one by one, in Settings › Appearance.",
                "Safari extensions that came inside your apps, in Settings › Extensions, off until you turn it on.",
            ],
            better: [
                "uBlock Origin Lite blocks from the first second after launch.",
                "Extensions from the Chrome Web Store get the update a new install would, and a failed check is tried again within the hour.",
                "Saved passwords are offered in more sign-in pages, and filled more safely.",
                "Escape in the window's full screen goes to the page, as in Safari.",
                "With Float the video when you switch apps, the video waits until the window is out of sight.",
                "Continue Anyway trusts only the certificate you saw.",
                "Extension managers see your installed extensions (chrome.management).",
            ],
            fixed: [
                "uBlock Origin's popup, Readwise Highlighter, Raindrop.io's sign-in, Zotero Connector and Claude's side panel.",
                "A sideways swipe in Google Sheets, or a fast scroll, going back a page.",
                "Two rows of window buttons in split screen, and the full-screen bar taller than Safari's.",
                "A video left in full screen coming back white, and YouTube opening as a download.",
                "The Liquid Glass tab hard to see in light mode, and the side panel's white flash.",
                "A beachball in a window full of tabs when the address field took the keyboard.",
                "Enhancer for YouTube's buttons showing four times, and the extensions list closing at once in the screen's corner.",
                "Picture in picture's return button across spaces, a narrowed sidebar's rows, and a tab's renamed title sticking.",
            ]
        ),
        Notes(
            version: "1.0.18", date: "22 November 2026",
            headline: "Sync on from the start, news by email, and your fixes.",
            new: [
                "Sync with iCloud and Handoff are on for a new install, with both switches on the welcome's first page.",
                "News by email and the Lun for iPhone beta: leave your email on this card, in the welcome or in Settings › About.",
                "A sidebar button beside the window's buttons, and a sidebar that narrows to icons. Settings › Appearance › Tabs.",
            ],
            better: [
                "⌘S is smooth again with several spaces and the column made icons only.",
                "With the tabs across the top, an open group shows where it starts and ends.",
                "Buttons say the key you set for them in Settings › Shortcuts.",
            ],
            fixed: [
                "In full screen, the menu bar no longer comes down over the tabs.",
                "Selecting text in a field at the very top of a page, and Rename on a pinned square.",
                "Asking to save a password nobody typed, and YouTube previews floating as a video.",
                "Windows coming back twice, sites at .local names, and tabs showing a lone \u{2026}.",
            ]
        ),
        Notes(
            version: "1.0.17", date: "22 November 2026",
            headline: "Spaces from Zen, more browsers to come from, and your fixes.",
            new: [
                "Coming from Zen brings its spaces, pins and folders, and open tabs come over from Firefox and Zen.",
                "Eleven more browsers to come from, and Safari directly when macOS allows it.",
                "Themes for the blank tab, your Home bookmarks as tiles, and ⌘T finding your open tabs. Settings › Themes and Settings › Tabs.",
                "A split pinned as a split, one button per space, and Try HTTPS first. Settings › Spaces & Pins and Settings › Privacy.",
            ],
            better: [
                "⌘S slides the column smoothly again, as in 1.0.15.",
                "Any space can be deleted, the first one included, and profiles can be put in any order.",
                "A bookmarks folder of thousands opens at once.",
            ],
            fixed: [
                "Pinned-row folders syncing between Macs, and the history of signed-out spaces.",
                "YouTube videos held at 0:00, YouTube Music's floating player, and Reddit's promoted posts.",
                "Client certificates for company sign-ins, security keys with passkeys off, and games locking the pointer.",
                "Stylus, Monarch Money, Floccus, Similarweb and Brandsearch.",
            ]
        ),
        Notes(
            version: "1.0.16", date: "20 November 2026",
            headline: "Sync with your iPhone, Handoff, and two days of your fixes.",
            new: [
                "Sync with iCloud: open tabs, pins, spaces and bookmarks with Lun on iPhone, in public beta. Settings › General.",
                "Handoff of the page in front to your iPhone and iPad. Settings › General.",
                "The address bar always in sight, a glass window, and buttons at the top. Settings › Appearance.",
                "Choose the space a link from another app opens in. Settings › Spaces & Pins.",
            ],
            better: [
                "Switching spaces is about three times quicker with many tabs.",
                "The accounts under a sign-in box answer ↓, ↑ and Return.",
                "A sideways scroll in Google Sheets scrolls the sheet instead of going back.",
            ],
            fixed: [
                "Swish and other window managers moving the window, and ⌃⌘F.",
                "Teams' Shared tab, PDFs that stopped zooming, and Zotero Connector.",
                "⌘S forgetting the hidden column, and spelling corrected with correction off.",
                "A crash on macOS 27.2.",
            ]
        ),
        Notes(
            version: "1.0.15", date: "18 November 2026",
            headline: "Space gradients, extensions that work, coding agents, and a day of your fixes.",
            new: [
                "A gradient or a stronger colour for a space. The space's menu › Colour….",
                "The same tabs in every window. Settings › Tabs.",
                "⌘1–⌘9 switch spaces, as in Arc. Settings › Spaces & Pins.",
                "Email links open in Gmail, Outlook.com, Fastmail or Proton Mail. Settings › General.",
                "Choose where each extension runs: all sites, some, or on click. Settings › Extensions.",
                "Claude Code or Codex can browse in tabs of their own while you watch. Settings › About › Developer.",
            ],
            better: [
                "Pages load faster with extensions on.",
                "Spread two fingers on a peek to open it as a tab.",
                "A right-click anywhere in the tab column has a menu.",
            ],
            fixed: [
                "Eagle, Cosmos, Raindrop.io, Language Reactor and Voice-over-Translation.",
                "Signing in to X with passkeys off, and 1Password passkeys.",
                "Claude's side panel once signed in.",
                "Extensions reopening their welcome tab at every launch.",
            ]
        ),
        Notes(
            version: "1.0.14", date: "17 November 2026",
            headline: "Live folders, your own style for a site, space colours on the window, and your fixes.",
            new: [
                "Live folders: a folder in the pinned rows that fills itself from a feed. Right-click a pinned row › New Live Folder….",
                "Your own CSS for a site, as Arc's Boosts. Turn it on in Settings › Browsing.",
                "Keep the page as a card in full screen. Settings › Appearance › Window.",
                "⌘-click on a pin opens a new tab, as in Arc. Settings › Spaces & Pins.",
            ],
            better: [
                "A space with a colour gives the window a faint wash of it.",
            ],
            fixed: [
                "⌘1–⌘9 counting a group's closed tabs.",
                "⌫ leaving the page you were typing in.",
                "Extension popups that open themselves, such as Inoreader's.",
            ]
        ),
        Notes(
            version: "1.0.13", date: "17 November 2026",
            headline: "Folders in pinned rows, Split View with four pages, sync between your Macs, and your fixes.",
            new: [
                "Sync your spaces, pins, bookmarks and a few settings between your Macs, through a folder they share. Settings › General.",
                "Folders in pinned rows, as in Arc. Settings › Spaces & Pins.",
                "Capture… in the View menu: a picture of part of a page, or all of it.",
                "Commands in the address field, as Arc's Command Bar.",
                "History › Archived Tabs: the tabs Lun closed by itself, for 30 days.",
                "A colour for each space, from the space's menu.",
                "The address field from any app, with a key of your own. Settings › Keyboard & Mouse.",
            ],
            better: [
                "Split View holds up to four pages.",
                "Switching tabs shows the page sooner.",
                "A new install starts with the tabs down the side, and links from other apps in a small window.",
            ],
            fixed: [
                "⌘T opening its page in a group, from an empty tab left there.",
                "A window opened with ⌘N that the menus didn't act on.",
                "Control Panel for YouTube not saving its switches.",
                "The floating video coming back small in its tab.",
                "A link from another app bringing up the browser's window beside its small one.",
            ]
        ),
        Notes(
            version: "1.0.12", date: "9 November 2026",
            headline: "Your contact details in forms, a tab dragged across the top again, and your fixes.",
            new: [
                "Your card in Contacts under a box for your name, email, phone or address, as in Safari. Turn it on in Settings › Passwords.",
                "Open All in New Tabs at the foot of each folder in the Bookmarks menu.",
            ],
            better: [
                "A tab carried off its row or column goes with the pointer.",
                "Pages with many frames load quicker with extensions such as 1Password.",
            ],
            fixed: [
                "A tab across the top that couldn't be dragged, moving the window instead, with Tabs give when pressed on.",
            ]
        ),
        Notes(
            version: "1.0.11", date: "9 November 2026",
            headline: "Send links to a space, a proxy for the whole browser, a quicker window with many tabs, and your fixes.",
            new: [
                "Send links to a space, as in Arc: the sites you choose open in their space, in Settings › Spaces & Pins or a tab's right-click menu.",
                "An HTTP or SOCKS5 proxy for the whole browser, in Settings › Privacy.",
                "Bring Things Over can bring the tabs Helium, Chrome or another Chromium browser has open, with their groups.",
                "⌥-click a tab to put it beside the page in Split View.",
                "Replace a pin's page with the one it shows, from the pin's right-click menu.",
            ],
            better: [
                "Typing in the address field and swiping between spaces stay quick with many tabs open.",
                "Your site shortcuts are offered as you type, like the built-in sites.",
                "The tab column has no scroll bar, as the tabs across the top.",
                "Show how far you've read is off unless you turn it on.",
                "Passkeys and saved passwords are handled more carefully, and the sites you sign in to stay out of the Mac's log.",
            ],
            fixed: [
                "⌘-click opening a link in the same tab on some shops.",
                "The floating video flickering as it pops out of the page.",
                "Closing a window right after using it taking away its space's pins.",
                "And more, from your messages and pull requests.",
            ]
        ),
        Notes(
            version: "1.0.10", date: "8 November 2026",
            headline: "Site permissions in the site card, Claude in Chrome can act in Lun, ⇧⌘T brings tabs back as they were, and your fixes.",
            new: [
                "Site Permissions in the site card: camera, microphone, location and notifications, each Ask, Allow or Block.",
                "Codes from Apple's Passwords app under the box that asks for one.",
                "Choose the language pages are translated into, in Settings › Browsing.",
                "Shift-Return searches with a second engine, if you pick one in Settings › Browsing.",
                "Copy Address in a download's right-click menu.",
                "With a site put in the address field with Tab, what you searched there before, read from this Mac only.",
            ],
            better: [
                "The address field says where Return goes, and the key that raised it puts it away.",
                "⇧⌘T brings a tab back with its Back and Forward, and brings back Settings, History and the other pages of Lun.",
                "Turning the blocker off for one site is a switch in the site's card.",
                "With Tabs show: Letters, a tab's letter is beside its title.",
                "⌘S slides the column at once, and keeping a bookmark no longer stalls a window with many tabs.",
                "Dragging one of several selected tabs carries them all.",
                "A space's downloads folder is one Downloads submenu in its menu.",
            ],
            fixed: [
                "Claude in Chrome's actions, which all failed with \"No tabs to group\".",
                "Discord signing you out when reloaded with the column out.",
                "A video on a TV or second display floating out when you work in another app on this screen.",
                "A tab carried past another or a Split View pair drifting away from the pointer.",
                "A closed tab's video or music playing on in the background.",
                "uBlock Origin Lite leaving GitLab and similar pages half-drawn.",
                "A waking tab shown zoomed in, and a window stuck after a video's full screen.",
                "And many more, most from your messages and pull requests.",
            ]
        ),
        Notes(
            version: "1.0.9", date: "4 November 2026",
            headline: "Claude in the side panel, profiles in one window, and your fixes.",
            new: [
                "Profiles in one window, as in Arc, if you turn it on in Settings › Spaces & Pins.",
                "Downloads can open floating by its button, or in the side panel.",
                "Delete in a pin's right-click menu.",
            ],
            better: [
                "Claude in Chrome's side panel is signed in when your tabs are.",
                "Address suggestions match words anywhere in a page's title and forgive typos.",
                "⌘R reloads the page in a peek, and a link's menu starts with Open Link in New Tab.",
                "A video floats when you switch spaces, if automatic floating is on.",
            ],
            fixed: [
                "Copy Image copies at once, where a big picture took up to a minute.",
                "Google Docs and Sheets are sharp on macOS 26.3 and earlier.",
                "A pin no longer stays stuck mid-drag, and a page no longer stays shifted after a swipe back.",
                "A page that keeps crashing stops reloading itself and says so.",
                "And many more, most from your messages and pull requests.",
            ]
        ),
        Notes(
            version: "1.0.8", date: "2 November 2026",
            headline: "Your fixes, by the dozen, and a few small things.",
            new: [
                "Open Link in Split View, in a link's right-click menu.",
                "Close Tabs Below, beside Close Other Tabs.",
                "File › Save Page As… keeps a page as one web archive.",
                "Closing a tab can take you back to the one you were on before, if you turn it on.",
            ],
            better: [
                "Bookmarks in the address field as you type, by name or address.",
                "Links opened behind a page go after it in the order you clicked them.",
                "⌘W closes every tab picked in the column; a tab in a group is put away rather than closed.",
                "Closing the last window lets its pages sleep, as Safari and Chrome do.",
            ],
            fixed: [
                "Typing in a new tab no longer stops with a beep after the first letters.",
                "The page under a peek no longer reacts to the pointer.",
                "1Password no longer quits Lun on macOS 15; Claude's and ChatGPT's side panels and Vimium C work again.",
                "Picture in picture's button takes you back to the video, and a paused full-screen video takes clicks.",
                "And many more, most from your messages and pull requests.",
            ]
        ),
        Notes(
            version: "1.0.7", date: "25 October 2026",
            headline: "Settings as a page, profiles, page translation, Apple Passwords and YouTube without ads.",
            new: [
                "Settings, History, Downloads, Bookmarks and Passwords open as pages in tabs of their own; Settings is sorted into sections with ⌘F to find a setting.",
                "Profiles: each keeps its own spaces, sign-ins, history and bookmarks, one per window.",
                "Translate a page on your Mac, from its right-click menu; nothing is sent anywhere.",
                "Your passwords from Apple's Passwords app, under the sign-in field.",
                "Shield blocks YouTube's ads.",
                "The tab you're on shows its site; plain http and look-alike names always show.",
                "A site in the side panel, a column of icons only, ask before quitting, tab numbers while ⌘ is held.",
                "Copy Clean Link, Fold All Groups, Move Group to Space, ⌃Tab on a key of your own, Open 2 Tabs in Split View.",
            ],
            better: [
                "Fewer switches: Split View, tab groups and more are simply there; pins keep their site by default.",
                "Drag tabs onto the pins and pins back among the tabs; small handles on the edges you resize.",
                "A call keeps its camera and sound when you switch tabs.",
                "Reading mode keeps pictures and charts and follows light and dark.",
            ],
            fixed: [
                "Saved accounts show under the sign-in field again, and only in real sign-in fields.",
                "Sites you allow get your location; links to other folders' files open.",
                "Norma's and other extensions' block pages show; an extension's rules no longer blank pages.",
                "And many more, most from your messages and pull requests.",
            ]
        ),
        Notes(
            version: "1.0.6", date: "24 October 2026",
            headline: "A side panel, blocked pop-ups you can open, and a month of your fixes. What's new is off until you turn it on, and the card after the update offers it.",
            new: [
                "An extension's side panel, as in Chrome: Claude's, ChatGPT's or Sider's panel opens beside the page instead of in a tab.",
                "A pop-up refused because no click asked for it says so beside the tab's title, with Open and Always Allow, as in Safari.",
                "Suggestions from your search engine as you type, never from a private tab.",
                "Extensions in private tabs, each with its own switch in Settings › Extensions.",
                "Pins go back home and keep their site, with links elsewhere in a peek; pins can sit above every space.",
                "Tabs can close themselves after a while, and chosen sites can stay awake.",
                "⇧⌘W closes the window, the mouse's side buttons change space, and media keys reach the page.",
                "New tabs at the top or the bottom, a floating ⌘T, roomier tabs, and light pages darkened in dark mode.",
                "Select several tabs with ⌘- or ⇧-click, export a page as a PDF, and Open With from the Finder.",
            ],
            better: [
                "The page as a card can be turned off, and full screen goes edge to edge.",
                "Leaving a video's full screen happens in one move.",
                "Pins in spaces you aren't in sleep and give their memory back.",
                "A bookmark opens in a tab of its own, never in a pin's place.",
                "Claude in Chrome signs in, and signs in again quietly each time Lun starts.",
                "Stylus and Vimium C work.",
            ],
            fixed: [
                "A pop-up rewritten by the page that opened it is no longer offered that site's saved passwords.",
                "Sites you allow to know your location get it.",
                "Start with a fresh window keeps your tab groups and named tabs.",
                "A Gmail link opens one tab, not two.",
                "A video file opened as a page plays.",
                "Links between files on your Mac open, and links in AI chats' answers too.",
                "Saved accounts show with Split View on.",
                "Dragging a tab across the top moves the tab, not the window.",
                "And many more, most from your messages and pull requests.",
            ]
        ),
        Notes(
            version: "1.0.5", date: "14 October 2026",
            headline: "Split View, pinned rows, notifications and screen recorders. What's new is off until you turn it on, and the card after the update offers it.",
            new: [
                "With the tabs down the side, the page sits in the window as a card, a little apart from the column.",
                "Split View: two tabs side by side. Drag a tab to the left or right edge of a page, choose Open in Split View in its menu, or press ⌥⌘N.",
                "Pinned rows, as in Arc: a pin can be a row with its name, under the squares, and Clear closes the tabs below.",
                "Websites can send notifications and ask for your location, as in Safari, site by site.",
                "Loom and other screen recorders work: macOS asks what to share each time, and a pill says who is recording, with Stop.",
                "Search a site straight from the address field, as in Arc: type its name, then Tab.",
                "Passkeys show under the sign-in field, beside your saved passwords.",
                "Sign-ins that ask for your name first, or for a password alone, offer your saved accounts too.",
                "Your Mac's text replacements work in pages, and Edit › Substitutions turns them, smart quotes and smart dashes on or off.",
                "Find says “3 of 17”, paints every match, and can match case or whole words.",
                "Downloads pause and resume.",
                "Open Link in New Tab leaves you where you are; hold ⌥ to go to it.",
                "Lun can start with a fresh window: your pinned tabs, tab groups and named tabs, and none of last time's others.",
                "Intel Macs get a download of their own.",
            ],
            better: [
                "Lun is built for size, so all of this fits in 6.8 MB, and pages that change all the time, like a chat writing its answer, stay quick.",
                "An extension's popup window opens as a small window, as in Chrome: a password manager's vault, a sign-in.",
                "Esc closes a new tab you haven't used, and words typed into a new tab wait for you.",
                "Tampermonkey installs scripts from a link, and SingleFile saves pages again.",
                "Close Group in a tab group's menu, and one ⇧⌘T brings the whole group back.",
                "Don't Float Videos Here, in a site's card.",
                "Bringing Arc over keeps its shape: pinned pages as pinned rows, its folders as named tab groups.",
                "Too many pinned extensions no longer push the column off screen.",
                "Empty a bookmark's name and it is its icon alone on the bookmarks bar.",
            ],
            fixed: [
                "A live video, on X and elsewhere, no longer jumps every few seconds.",
                "A site's icon follows the page: GitHub's in the dark, a chat's unread count, and each port of localhost its own.",
                "Pins brought over from Arc wear their icons straight away.",
                "The tabs come back after a video's full screen.",
                "A folder in the bookmarks list opens whole.",
                "Signing in with a passkey works on GitHub again.",
                "Bitwarden's passkey window, its sync and its narrow popup.",
                "Keys in games no longer make the Mac beep.",
                "History keeps localhost:3000 and localhost:4000 apart.",
                "Copy Image works on WhatsApp Web's photos.",
                "Signing in to Claude's extension finishes on claude.ai.",
                "The Bookmarks menu keeps its bookmarks while a tab's title keeps changing.",
                "Popovers keep their rounded corners on macOS 15.",
                "Security hardening from a third careful private report, and many smaller fixes.",
            ]
        ),
        Notes(
            version: "1.0.4", date: "27 September 2026",
            headline: "Several windows, and a lot to discover. Most of what's new is off until you turn it on, and the card after the update offers it.",
            new: [
                "Several windows. ⌘N opens one with its own tabs; drag a tab out of the row, or use Move to Window in its menu, and it moves with its page as it is. Pinned tabs are the same in every window.",
                "Tab groups, and a sidebar on the right.",
                "⌃Tab shows your recent tabs as pictures, the last one first: a quick ⌃Tab goes back to the tab you were on.",
                "Your own keyboard shortcuts, in Settings › Shortcuts.",
                "Downloads show while they happen: a small circle fills beside the other buttons, and the Finder and the Dock show the progress too. The button can stay there for good.",
                "Bring things over from Firefox, Zen, Helium, Comet, Opera, Chrome's other channels and Arc, its spaces and pinned tabs included, or from an exported file.",
                "Site shortcuts: a word of your own before a search sends it to that site, like yt cats to YouTube.",
                "Bookmarks in the order you choose, folders of your own, and a card to name a bookmark as you add it.",
                "Videos can wait for a click, and every site can start at a zoom of your choice.",
                "A double-click on a pinned tab takes it back to the page it was pinned at.",
                "Hold a back or forward swipe to pick a page from history.",
            ],
            better: [
                "Scrolling asks far less of the window, and a tab still loading no longer keeps the Mac busy.",
                "Where links go, peeking at a link with a shift-click, and flicking the floating video to a corner are now on.",
                "Tab managers and other extensions see every tab, in every window.",
                "Window › Move & Resize and the Mac's tiling work with Lun's window.",
                "⌘K always opens the list of your tabs, whatever the page.",
            ],
            fixed: [
                "⌘← and ⌘→ go back and forward again.",
                "Links from Notion and other apps bring Lun to the front.",
                "Addresses a dev server prints, like 0.0.0.0:3000, open.",
                "The tabs you had at quit are the ones that come back.",
                "The × closes a tab in the tab bar folded away with ⌘S.",
                "1Password, Bitwarden, NordPass, Passbolt, iCloud Passwords and the Claude extension each get their fixes.",
                "And many smaller fixes.",
            ]
        ),
        Notes(
            version: "1.0.3", date: "24 September 2026",
            headline: "Security, and the mouse wheel.",
            new: [
                "Copying a saved password asks for Touch ID.",
            ],
            better: [
                "A mouse wheel scrolls smoothly again on x.com and pages like it.",
                "History opens at once.",
                "Music keeps playing when you switch spaces.",
                "Pop-ups need a click.",
            ],
            fixed: [
                "The holes found in this week's reviews: an extension could read files outside its own folder, and a page or an ad could open another app without asking.",
                "Bitwarden signs in to a self-hosted server, and extension popups hear what changes while they're open.",
                "A link from Mail brings Lun to the front, and a full-screen video no longer goes black.",
                "Your extensions may each ask once more for their permissions at their next update.",
            ]
        ),
        Notes(
            version: "1.0.2", date: "24 September 2026",
            headline: "Passkeys, password managers and Google.",
            new: [
                "A site's passkey button brings up the Mac's own passkey sheet: Touch ID, your iPhone, a security key.",
                "Lun can be the Mac's default browser.",
                "Each off until you turn it on in Settings: a bookmarks bar, a peek at a link with a shift-click, the video that follows you to another app, pages at 120 Hz, and where a link goes.",
                "Mute a tab, share a page, copy a link as Markdown, the mouse's back and forward buttons, and spaces in the bar across the top.",
            ],
            better: [
                "Faster to open, and new tabs in about 10 ms.",
                "Pages see nothing of Lun that Safari doesn't show them, and a saved password is offered only on its own site.",
            ],
            fixed: [
                "1Password, Bitwarden and Proton Pass.",
                "If passkeys still fail after the update, restart your Mac once.",
            ]
        ),
        Notes(
            version: "1.0.1", date: "23 September 2026",
            headline: "The first update, made of a day of your replies and pull requests.",
            new: [
                "Each off until you turn it on in Settings: Spaces, a sidebar that hides until the pointer reaches the edge, and the search engine of your choice.",
                "⌘S folds the sidebar away, a middle-click closes a tab, a tab can be renamed, and the Web Inspector is in the View menu.",
            ],
            better: [],
            fixed: [
                "Lun opens again on macOS 14.",
                "Signing in to Google no longer reloads the page over and over with iCloud Passwords installed.",
                "⌘1–⌘9 on every keyboard layout, Tab between a form's fields, dragging tabs, a double-click along the top to fill the screen, and the Mac's beep while typing.",
            ]
        ),
        Notes(
            version: "1.0", date: "23 September 2026",
            headline: "The first version. A browser for the Mac with nothing in the way.",
            new: [
                "Tabs in a row or down the side, pinned tabs that keep their place, and one field for addresses and searches.",
                "Ads blocked before they load; passwords and passkeys in your keychain.",
                "Anything on a page can be hidden; articles open in a reading mode and videos float.",
                "Chrome extensions from the Chrome Web Store, on macOS 15.4 or later.",
                "Tabs you haven't looked at for half an hour sleep and give their memory back.",
                "It runs on the engine already in macOS and weighs 2.9 MB.",
            ],
            better: [],
            fixed: []
        ),
    ]
}

/// The card: what's new in this version, its switches right there, and
/// the earlier ones still off.
struct WhatsNewCard: View {
    let release: WhatsNew.Release
    @ObservedObject var prefs: Preferences
    let close: () -> Void
    let notes: () -> Void
    /// A link from the card (the privacy page), opened in a tab.
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// For pictures: the email block's state, and whether it is offered
    /// whatever this Mac remembers.
    var optInStart: OptInForm.Phase = .idle
    var optInEmail = ""
    var optInForced: Bool? = nil

    /// The leading and earlier switches, read once as the card opens
    /// (WhatsNew.rows): one turned on here stays in the list rather than
    /// vanishing under the hand. The version's own are read as they stand.
    @State private var listed: (leading: [WhatsNew.Toggle], own: [WhatsNew.Toggle], earlier: [WhatsNew.Toggle])?
    /// Sync with iCloud's switch is its own, not a preference's.
    @ObservedObject private var icloud = ICloudSync.shared
    /// The email block (OptIn.swift), read once as the card opens: offered
    /// until an email has been given, and kept after one is, for its thanks.
    @State private var offering: Bool?
    @ObservedObject private var reach = OptIn.Reach.shared

    /// Pinned under the list, outside its scroll, so it is always in sight;
    /// left off while the Mac is offline, where a press could only fail.
    private var showsOptIn: Bool { (optInForced ?? offering ?? OptIn.offered()) && (optInForced != nil || reach.online) }

    var body: some View {
        Plate("New in Lun \(release.version)", width: 460, close: close) {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        // A version whose own switches aren't offered has
                        // no first card, only the earlier ones.
                        let first = (listed?.leading ?? []) + WhatsNew.rows(for: release, prefs: prefs).own
                        if !first.isEmpty { rows(first) }
                        if let earlier = listed?.earlier, !earlier.isEmpty {
                            Caption("From earlier versions, in case you missed them")
                                .padding(.top, 6)
                            rows(earlier)
                        }
                    }
                }
                .frame(maxHeight: showsOptIn ? 360 : 470)
                .fixedSize(horizontal: false, vertical: true)
                if showsOptIn {
                    OptInBlock(source: .whatsNew, open: open, start: optInStart, startEmail: optInEmail)
                }
            }
        } foot: {
            HStack {
                TextLink("Everything that's new…", action: notes)
                Spacer()
                Pill("Close", filled: true, action: close)
            }
        }
        .onAppear {
            if offering == nil { offering = OptIn.offered() }
            if listed == nil { listed = WhatsNew.rows(for: release, prefs: prefs) }
        }
    }

    private func rows(_ toggles: [WhatsNew.Toggle]) -> some View {
        Card {
            ForEach(Array(toggles.enumerated()), id: \.offset) { index, toggle in
                if index > 0 { Rule() }
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(toggle.title)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.ink)
                        Text(toggle.detail)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Switch(on: Binding(get: { toggle.get(prefs) }, set: { toggle.set(prefs, $0) }))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .turnsItsSwitch(toggle.title)
            }
        }
    }
}

/// Lun's own notes: Settings › About › What's New… What came before Lun isn't
/// listed; the app it is now is.
struct ReleaseNotesPanel: View {
    let close: () -> Void
    @ObservedObject private var prefs = Shared.prefs

    private static let notes: [(String, String)] = [
        ("New", "The column, the tabs across the top, Settings and every page have a new look, light and dark."),
        ("New", "The address opens where it stands, as one card with its suggestions."),
        ("New", "A page that doesn’t load says how far it got."),
        ("Changed", "Lun has its own name, icon, bundle ID, signing, data folder and keychain items."),
        ("New", "Extensions have a page of their own, and a new extension’s button is in the row from the start."),
        ("Changed", "Settings is half as long: 74 rows on eight pages, each page opening on the few most people come for."),
        ("Changed", "Updates come from Lun’s own releases, checked every hour and put in place quietly."),
        ("Removed", "The mailing list and the iPhone waitlist."),
        ("Changed", "Send Feedback opens a draft issue with the version already in it."),
    ]

    var body: some View {
        Plate("What’s New", width: 560, across: 720, close: close) {
            ScrollView {
                VStack(alignment: .leading, spacing: 32) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Version \(Updater.version)")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                        Text("Lun is its own browser now")
                            .font(.system(size: 22, weight: .semibold))
                            .kerning(-0.3)
                            .foregroundStyle(Palette.ink)
                        Text("Here are three things in it worth a try.")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.muted)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 12, alignment: .top)], spacing: 12) {
                        Try(title: "The page gets the whole window", detail: "The column hides until the pointer reaches the window’s edge.",
                            symbol: "sidebar.left", on: Binding(get: { prefs.sideHides }, set: { prefs.sideHides = $0 }))
                        Try(title: "Peek at a link", detail: "⇧-click a link and its page opens in a panel over the one you’re reading.",
                            symbol: "rectangle.on.rectangle", on: Binding(get: { prefs.peeksLinks }, set: { prefs.peeksLinks = $0 }))
                        Try(title: "The address field from any app", detail: "A key of your own raises it over whatever you’re in, as Spotlight does.",
                            symbol: "magnifyingglass", on: Binding(get: { prefs.launcher }, set: { prefs.launcher = $0 }))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Also in \(Updater.version)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Card {
                            ForEach(Array(Self.notes.enumerated()), id: \.offset) { index, note in
                                if index > 0 { Rule() }
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(note.0).foregroundStyle(Palette.muted).frame(width: 72, alignment: .leading)
                                    Text(note.1).foregroundStyle(Palette.ink).fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 0)
                                }
                                .font(.system(size: 13))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)
            }
            .listHeight(480)
        }
    }

    /// Something to switch on, and what it looks like it is.
    private struct Try: View {
        let title: String
        let detail: String
        let symbol: String
        @Binding var on: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity)
                    .frame(height: 84)
                    .elevated(.lift, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.bottom, 6)
                    .accessibilityHidden(true)
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.ink)
                Text(detail).font(.system(size: 12)).foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                HStack {
                    Text("Try it").font(.system(size: 12)).foregroundStyle(Palette.muted)
                    Spacer()
                    Switch(on: $on)
                }
            }
            .padding(12)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
    }
}
