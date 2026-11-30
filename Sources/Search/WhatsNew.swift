import SwiftUI

// What's new, once, after an update.
//
// The first time a newer version opens, a small card says what it brought,
// as lunbrowser.com says it: one of the site's paintings with the headline
// feature on it, drawn by Lun itself; a sentence; three things worth
// knowing, each with a pill where there is something to turn on or choose;
// and the rest in one line. Few words (Drice). Closed, it doesn't come back
// for that version. Not after a fresh install: the welcome is for that.
// "Every change" opens every version's notes, read from the CHANGELOG.md
// the app carries (ReleaseNotesPanel).
//
// The versions are Lun's (0.1.x). Upstream's cards (1.0.4 to 1.0.20) are
// not kept: all of that was in the first Lun, and a number of theirs is
// later than every one of Lun's.
//
// A release fills in its own card in `releases`: what it says, its
// pictures (in WhatsNew/ at the checkout's root, copied into the app by
// build.sh), its three features and the "And more." line.

enum WhatsNew {
    /// A picture in WhatsNew/, one for a light window and one for a dark.
    struct Picture {
        let light: String
        let dark: String

        func name(dark: Bool) -> String { dark ? self.dark : light }
    }

    /// What the card can open for a feature, which it has no way to do
    /// itself: it is the window's to open (see App.swift).
    enum Opening {
        /// The space's Colour… popover, as the space's menu opens it.
        case spaceColour
    }

    /// The pill at the end of a feature's row.
    enum Action {
        /// The same switch as in Settings. "Turn on"; once on, the pill
        /// says so, and a second press turns it off again. Read and set
        /// through the preferences on the main actor, where they live.
        case turnOn(get: @MainActor (Preferences) -> Bool, set: @MainActor (Preferences, Bool) -> Void)
        /// Where the feature is chosen, under a word of its own.
        case open(String, Opening)
    }

    /// One of a release's few things worth knowing.
    struct Feature {
        /// The app's own SF Symbol for it, as its menu item or row has.
        let symbol: String
        let title: String
        /// The keys that do it, drawn as keycaps before `line`.
        var keys: [String] = []
        let line: String
        var action: Action? = nil
    }

    /// A version that has a card, and what its card says.
    struct Release {
        let version: String
        var headline = ""
        var lead = ""
        /// One of the site's paintings, behind `hero`.
        var painting: Picture? = nil
        /// The headline feature as Lun draws it, floating on the painting.
        var hero: Picture? = nil
        var features: [Feature] = []
        /// After "And more.": each a few words, the full stop added.
        var more: [String] = []

        /// Whether there is anything for its card to say: the versions
        /// before 0.1.6 had a card of switches, and have none now.
        var says: Bool { !headline.isEmpty }
    }

    static let releases: [Release] = [
        Release(
            version: "0.1.6",
            headline: "A window that keeps nothing.",
            lead: "Private browsing now has a window of its own. Close it, and every page, cookie and search in it is gone.",
            painting: Picture(light: "gude-bridal-900.webp", dark: "gude-winter-900.webp"),
            hero: Picture(light: "private-window-light.jpg", dark: "private-window-dark.jpg"),
            features: [
                Feature(symbol: "eye.slash", title: "Private windows", keys: ["⇧", "⌘", "N"],
                        line: ", or Open in Private Window on any link"),
                Feature(symbol: "star.square.on.square", title: "Favorites",
                        line: "The squares at the top are large tiles, the same in every space",
                        action: .turnOn(get: { $0.favorites }, set: { $0.favorites = $1 })),
                Feature(symbol: "paintpalette", title: "A colour for each space",
                        line: "One colour or a gradient, with its own strength and grain",
                        action: .open("Choose", .spaceColour)),
            ],
            more: ["Folders in folders", "Clear history by the hour", "Share and AirDrop", "Previews on rows", "Passkeys on Meta"]
        ),
        Release(version: "0.1.4"),
        Release(version: "0.1.3"),
        Release(version: "0.1.2"),
        Release(version: "0.1.1"),
    ]

    /// This version's card, when it has one.
    static var current: Release? { releases.first { $0.version == Updater.version && $0.says } }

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
    /// and only with something on it to say.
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
        return release.says
    }

    /// Where "Every change" leads: every version's notes, in a tab of their
    /// own (ReleaseNotesPanel). The card is put away first, as for a pill.
    @MainActor static func everyChange(in browser: Browser) {
        browser.newsShowing = false
        browser.lead(to: InternalPage(.notes))
    }

    /// Search › What's New… and the About window's button (idea 968): this
    /// version's card again, exactly as after an update. Nothing is marked:
    /// the card was already seen once.
    @MainActor static func showAgain(in browser: Browser) {
        guard current != nil else { return }
        browser.newsShowing = true
    }

    /// A feature's pill that opens something: the card is put away first,
    /// so what opens isn't under its scrim.
    @MainActor static func open(_ opening: Opening, in browser: Browser) {
        browser.newsShowing = false
        switch opening {
        case .spaceColour:
            // Hung from where the pill was pressed, as Settings' Colour… is.
            SpaceLookPopover.anchor = NSEvent.mouseLocation
            // Once the card has gone: the popover is shown in its window.
            DispatchQueue.main.async { SpaceLookPopover.show(for: browser) }
        }
    }

    // MARK: - the card's pictures

    /// WhatsNew/: in the app, where build.sh puts it. A debug build run out
    /// of the build folder (swift test, where Bundle.main is xctest's) has
    /// no bundle around it and reads the checkout's own.
    static let pictures: URL? = {
        var places = [Bundle.main.resourceURL?.appendingPathComponent("WhatsNew")]
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("WhatsNew"))
        #endif
        return places.compactMap { $0 }.first { folder in
            releases.contains { release in
                [release.painting?.light, release.hero?.light].compactMap { $0 }.contains {
                    FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path)
                }
            }
        }
    }()

    /// Read once each: the card is drawn again under every hover.
    @MainActor private static var read: [String: NSImage] = [:]

    @MainActor static func image(_ name: String) -> NSImage? {
        if let image = read[name] { return image }
        guard let file = pictures?.appendingPathComponent(name), let image = NSImage(contentsOf: file) else { return nil }
        read[name] = image
        return image
    }

    // MARK: - every change: CHANGELOG.md

    /// One version's part of CHANGELOG.md.
    struct Changes: Equatable {
        let version: String
        /// Whatever follows the number in its heading ("## 0.1.6 (1 December
        /// 2026)"), when there is something.
        let date: String?
        /// Words before the list, as 0.1.0's "The first Lun."
        let lead: [String]
        let items: [String]
    }

    /// CHANGELOG.md: in the app, where build.sh puts it. A test run reads
    /// the checkout's own, as it does the pictures.
    static let changelogFile: URL? = {
        var places = [Bundle.main.url(forResource: "CHANGELOG", withExtension: "md")]
        #if DEBUG
        places.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("CHANGELOG.md"))
        #endif
        return places.compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }()

    /// Every released version's changes, newest first. Read once: the file
    /// doesn't change under a running app.
    static let changelog: [Changes] = changelogFile
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .map(changes(in:)) ?? []

    /// Each "## " heading that starts with a number, with its lines. Unreleased
    /// (or any heading that is no version) is left out, with what is under it.
    static func changes(in text: String) -> [Changes] {
        var found: [Changes] = []
        var version: String?
        var date: String?
        var lead: [String] = []
        var items: [String] = []
        func finish() {
            if let version { found.append(Changes(version: version, date: date, lead: lead, items: items)) }
            version = nil; date = nil; lead = []; items = []
        }
        for line in text.components(separatedBy: .newlines) {
            if line.hasPrefix("## ") {
                finish()
                let heading = line.dropFirst(3).trimmingCharacters(in: .whitespaces)
                let number = heading.prefix { !$0.isWhitespace }
                guard number.first?.isNumber == true else { continue }
                version = String(number)
                let rest = heading.dropFirst(number.count).trimmingCharacters(in: CharacterSet(charactersIn: " -–—()[]"))
                date = rest.isEmpty ? nil : rest
                continue
            }
            guard version != nil, !line.hasPrefix("#") else { continue }
            let words = line.trimmingCharacters(in: .whitespaces)
            if words.isEmpty { continue }
            if words.hasPrefix("- ") || words.hasPrefix("* ") {
                items.append(String(words.dropFirst(2)))
            } else if !items.isEmpty, line.first?.isWhitespace == true {
                // A bullet carried onto the next line.
                items[items.count - 1] += " " + words
            } else {
                lead.append(words)
            }
        }
        finish()
        return found.sorted { older($1.version, than: $0.version) }
    }

    /// A line of the changelog with its `code` and **bold** set as such.
    static func styled(_ line: String) -> AttributedString {
        (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(line)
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

/// The card: a release's changelog, as lunbrowser.com would set it.
struct WhatsNewCard: View {
    let release: WhatsNew.Release
    @ObservedObject var prefs: Preferences
    let close: () -> Void
    let notes: () -> Void
    /// What a feature's pill opens (WhatsNew.Opening): the window's to do.
    var opening: (WhatsNew.Opening) -> Void = { _ in }

    @Environment(\.colorScheme) private var scheme

    /// As wide as the site's card, a little narrower than a panel: it has
    /// a column of text, not a list.
    static let width: CGFloat = 440
    /// The band the painting fills, inset from the card's edges by `inset`
    /// with its corners matching the card's.
    static let heroHeight: CGFloat = 200
    static let inset: CGFloat = 8
    /// The window's picture on it: from the painting's corner, at the scale
    /// the site's drawn windows are (a 1000-point window 720 wide).
    static let heroLead: CGFloat = 28
    static let heroTop: CGFloat = 30
    static let heroScale: CGFloat = 0.72

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            hero
            VStack(alignment: .leading, spacing: 0) {
                Text("New in Lun \(release.version)")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.eyebrow)
                Text(release.headline)
                    .font(.system(size: 24, weight: .bold))
                    .kerning(-0.72)
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
                    .padding(.bottom, 7)
                    .accessibilityAddTraits(.isHeader)
                Text(release.lead)
                    .font(.system(size: 13.5))
                    .lineSpacing(3)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                features
                    .padding(.top, 14)
                if !release.more.isEmpty { more }
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            HStack {
                TextLink("Every change", tint: Palette.ink, symbol: "arrow.right", size: 13, action: notes)
                Spacer()
                Pill("Done", filled: true, large: true, action: close)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 18)
        }
        .frame(width: Self.width, alignment: .leading)
        .clipShape(shape)
        .elevated(.overlay, in: shape)
    }

    // MARK: - the painting, and the feature on it

    private func picture(_ picture: WhatsNew.Picture?) -> NSImage? {
        picture.flatMap { WhatsNew.image($0.name(dark: scheme == .dark)) }
    }

    @ViewBuilder
    private var hero: some View {
        let width = Self.width - 2 * Self.inset
        let painting = picture(release.painting)
        let shot = picture(release.hero)
        if painting != nil || shot != nil {
            let window = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            ZStack(alignment: .topLeading) {
                if let painting {
                    Image(nsImage: painting)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: width, height: Self.heroHeight)
                        .clipped()
                    // Quieter in a dark window, as the site's paintings are.
                    Palette.artDim
                }
                if let shot {
                    // The picture is drawn at twice its points. Its whole
                    // height, set here: the band would squeeze it to fit.
                    let across = shot.size.width / 2 * Self.heroScale
                    Image(nsImage: shot)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: across, height: across * shot.size.height / max(1, shot.size.width))
                        .clipShape(window)
                        .elevated(.overlay, in: window)
                        .padding(.leading, Self.heroLead)
                        .padding(.top, Self.heroTop)
                }
            }
            .frame(width: width, height: Self.heroHeight, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: Radius.panel - Self.inset, style: .continuous))
            .padding([.horizontal, .top], Self.inset)
            .accessibilityElement()
            .accessibilityLabel(release.headline)
        }
    }

    // MARK: - three things worth knowing

    private var features: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(release.features.enumerated()), id: \.offset) { _, feature in
                Rule(inset: 0)
                HStack(spacing: 12) {
                    Image(systemName: feature.symbol)
                        .font(.system(size: 15))
                        .foregroundStyle(Palette.soft)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        line(feature)
                    }
                    Spacer(minLength: 8)
                    if let action = feature.action { offer(action, for: feature) }
                }
                .padding(.vertical, 10)
            }
        }
    }

    private func line(_ feature: WhatsNew.Feature) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if !feature.keys.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    ForEach(feature.keys, id: \.self) { Keycap(key: $0) }
                }
                .accessibilityElement()
                .accessibilityLabel(feature.keys.joined())
            }
            Text(feature.line)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func offer(_ action: WhatsNew.Action, for feature: WhatsNew.Feature) -> some View {
        switch action {
        case .turnOn(let get, let set):
            let on = get(prefs)
            Offer(title: on ? "On" : "Turn on", done: on) { set(prefs, !on) }
                .help(on ? "Turn \(feature.title) off" : "Turn \(feature.title) on")
        case .open(let title, let what):
            Offer(title: title, done: false) { opening(what) }
        }
    }

    // MARK: - and the rest, in one line

    /// "And more." in ink, then each in muted words, underlined with dots
    /// as the site's are. Built a piece at a time: one long sum of Texts is
    /// more than the type checker will take.
    private var more: some View {
        let dots = Palette.ink.opacity(0.32)
        var sentence = Text("And more.").foregroundStyle(Palette.ink)
        for item in release.more {
            let piece = Text(item).underline(true, pattern: .dot, color: dots)
            sentence = sentence + Text(" ")
            sentence = sentence + piece
            sentence = sentence + Text(".")
        }
        return VStack(alignment: .leading, spacing: 0) {
            Rule(inset: 0)
            sentence
                .font(.system(size: 15, weight: .medium))
                .kerning(-0.225)
                .lineSpacing(3)
                .foregroundStyle(Palette.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 11)
        }
    }

    /// A key, as the site sets one: small, on a step of fill.
    private struct Keycap: View {
        let key: String

        var body: some View {
            Text(key)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.muted)
                .padding(.horizontal, 4)
                .background(Palette.fillHover, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
    }

    /// The small grey pill at the end of a feature's row: a Pill's ground,
    /// a step smaller, and a tick once what it turned on is on.
    private struct Offer: View {
        let title: String
        let done: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 4) {
                    if done {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold))
                    }
                    Text(title).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(hovering ? Palette.fillHover : Palette.fill, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(Gives(to: 0.96))
            .hovers($hovering)
        }
    }
}

/// Every change: CHANGELOG.md, each version's notes newest first, as
/// lunbrowser.com sets a changelog. "Every change" on the card and Settings ›
/// About › What's New… open it.
struct ReleaseNotesPanel: View {
    let close: () -> Void
    var changes: [WhatsNew.Changes] = WhatsNew.changelog

    var body: some View {
        Plate("What’s New", width: 560, across: 720, close: close) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(changes.enumerated()), id: \.offset) { index, version in
                        if index > 0 {
                            Rule(inset: 0)
                                .padding(.top, 22)
                                .padding(.bottom, 20)
                        }
                        Version(changes: version)
                    }
                    if changes.isEmpty {
                        Text("The changelog is missing from this copy of Lun.")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 12)
            }
            .listHeight(480)
        }
    }

    /// A version: its number as a heading, its date when it has one, then
    /// its changes.
    private struct Version: View {
        let changes: WhatsNew.Changes

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(changes.version)
                        .font(.system(size: 20, weight: .bold))
                        .kerning(-0.6)
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    if let date = changes.date {
                        Text(date)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Palette.muted)
                    }
                }
                .padding(.bottom, 10)
                ForEach(Array(changes.lead.enumerated()), id: \.offset) { _, words in
                    Text(WhatsNew.styled(words))
                        .font(.system(size: 13.5))
                        .lineSpacing(3)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 8)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(changes.items.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•")
                                .foregroundStyle(Palette.faint)
                                .accessibilityHidden(true)
                            Text(WhatsNew.styled(item))
                                .lineSpacing(3)
                                .foregroundStyle(Palette.ink)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .font(.system(size: 13.5))
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
