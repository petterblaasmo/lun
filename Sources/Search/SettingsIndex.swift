import LunIcon
import SwiftUI

// Every line of Settings, written down once.
//
// Settings › each section draws its groups from this list, and the ⌘F
// "Find a setting" field filters the same list, so a setting can't be on a
// page and missing from the search, or the other way round. Each line says
// which keys it reads and writes (the bench's `settings` verb answers with
// them, see Tests/settings_layout.py). The controls themselves are drawn in
// Settings.swift; what a merged control does to the old keys is here, on
// Preferences, so the switch and the bench write the same thing.

/// A titled group inside a section: a small heading with its icon, then
/// its rows in one card.
struct SettingsGroup: Identifiable {
    let id: String
    let page: SettingsPanel.Page
    let title: String
    let icon: String
    /// Its card without the heading over it, as the first card of a page
    /// that is one card of choices (Appearance). Found rows still name it.
    var untitled = false
}

/// One row of Settings.
struct SettingsItem: Identifiable {
    enum Kind {
        /// A control on the right of the row.
        case control
        /// A control wide enough to go under the words (pictures, long
        /// segmented choices).
        case wide
        /// No control: a feature that is always there, said so plainly.
        /// Only shown by the find field.
        case note
    }

    let id: String
    let group: String
    let icon: String
    let title: String
    /// One short line, under ~90 characters.
    let detail: String
    /// The rest of the story, behind the (i).
    var more: String? = nil
    /// The defaults keys the row reads and writes.
    var keys: [String] = []
    /// Other words someone might type for it.
    var words: [String] = []
    var kind: Kind = .control
    /// The row that makes this one count. It stands at the same level as
    /// every other row, and is only there while that one makes it count
    /// (see SettingsIndex.applies).
    var parent: String? = nil
    /// Only the find field shows it (moved to a menu, or always on).
    var findOnly = false

    var page: SettingsPanel.Page { SettingsIndex.group(group)?.page ?? .general }
}

enum SettingsIndex {
    // MARK: - groups

    static let groups: [SettingsGroup] = [
        .init(id: "browser", page: .general, title: "Your browser", icon: "globe.desk"),
        .init(id: "devices", page: .general, title: "Sync and other devices", icon: "icloud"),
        .init(id: "downloads", page: .general, title: "Downloads", icon: "arrow.down.circle"),

        // Everything that changes how Lun looks is on this one page: light
        // and dark, the glass and the space's colour, the window, and what
        // a new tab wears (once a page of its own, Themes).
        .init(id: "theme", page: .appearance, title: "Look", icon: "circle.lefthalf.filled", untitled: true),
        .init(id: "window", page: .appearance, title: "Window", icon: "macwindow"),
        .init(id: "tablook", page: .appearance, title: "Tabs", icon: "textformat.size"),
        .init(id: "motion", page: .appearance, title: "Motion", icon: "wind"),
        .init(id: "themes", page: .appearance, title: "New tab", icon: "photo.artframe"),

        // Tabs & Spaces: Tabs, and what was Spaces & Pins.
        .init(id: "memory", page: .tabs, title: "Tabs you leave", icon: "moon.zzz"),
        .init(id: "newtabs", page: .tabs, title: "New tabs", icon: "plus.square"),
        .init(id: "closing", page: .tabs, title: "Closing and switching", icon: "xmark.square"),
        .init(id: "tabbar", page: .tabs, title: "In the tab bar", icon: "number"),
        .init(id: "spaces", page: .tabs, title: "Spaces and profiles", icon: "rectangle.3.group"),
        .init(id: "pins", page: .tabs, title: "Pins", icon: "pin"),
        .init(id: "tabwindows", page: .tabs, title: "Windows", icon: "macwindow.on.rectangle"),
        .init(id: "arc", page: .tabs, title: "Coming from Arc?", icon: "arrow.down.forward.square"),

        // Browsing, with the mouse and the key from any app, once on
        // Keyboard & Mouse.
        .init(id: "search", page: .browsing, title: "Searching", icon: "magnifyingglass"),
        .init(id: "links", page: .browsing, title: "Links", icon: "link"),
        .init(id: "video", page: .browsing, title: "Video", icon: "play.rectangle"),
        .init(id: "pages", page: .browsing, title: "Pages", icon: "doc.richtext"),
        .init(id: "mouse", page: .browsing, title: "Mouse and trackpad", icon: "computermouse"),
        .init(id: "anywhere", page: .browsing, title: "From any app", icon: "macwindow.on.rectangle"),

        // Privacy & Passwords: the two pages about what is yours.
        .init(id: "blocking", page: .privacy, title: "Blocking", icon: "shield"),
        .init(id: "permissions", page: .privacy, title: "Site permissions", icon: "checkmark.shield"),
        .init(id: "passwords", page: .privacy, title: "Your passwords", icon: "key"),
        .init(id: "apple", page: .privacy, title: "Apple Passwords", icon: "lock.rectangle.stack"),
        .init(id: "forms", page: .privacy, title: "Filling in forms", icon: "character.cursor.ibeam"),
        .init(id: "clear", page: .privacy, title: "Clear", icon: "trash"),

        // Agents & Developer. A coding agent is something people use Lun
        // with, not a developer's switch: its heading, once last on General,
        // comes first here and is in the page's name. Developer was the
        // last card on About.
        .init(id: "agents", page: .developer, title: "Coding agents", icon: "cursorarrow.rays"),
        .init(id: "developer", page: .developer, title: "Developer", icon: "hammer"),

        .init(id: "updates", page: .about, title: "Lun", icon: "arrow.triangle.2.circlepath"),
        .init(id: "news", page: .about, title: "News by email", icon: "envelope.open"),

        // Drawn by ExtensionsPage itself; here so the find field reaches it.
        .init(id: "extensions", page: .extensions, title: "Installed", icon: "puzzlepiece.extension"),
    ]

    static func group(_ id: String) -> SettingsGroup? { groups.first { $0.id == id } }
    static func groups(of page: SettingsPanel.Page) -> [SettingsGroup] { groups.filter { $0.page == page } }
    static func items(in group: String) -> [SettingsItem] { items.filter { $0.group == group && !$0.findOnly } }

    /// The same as Settings draws them now: with Darken pages that stay
    /// light among them while it is on, so what the offer's Always turned on
    /// can be seen and turned off. Off, only the find field has it.
    @MainActor static func items(in group: String, _ prefs: Preferences) -> [SettingsItem] {
        items.filter { $0.group == group && (!$0.findOnly || $0.id == "pages.dusk" && prefs.darkensPages) }
    }

    // MARK: - rows

    static let items: [SettingsItem] = ([
        // General
        .init(id: "general.default", group: "browser", icon: "link.badge.plus",
              title: "Open links from other apps", detail: "Make Lun the browser Mail, Slack and the rest send links to",
              words: ["default browser"]),
        .init(id: "mail.webmail", group: "browser", icon: "envelope",
              title: "Email links open in", detail: "Write in Gmail or another webmail, in a tab, instead of your mail app",
              more: "Email (mailto:) links clicked in a page open the webmail's new message in a tab beside it, with the address, subject and text filled in. From a private tab too, in an ordinary tab, where you're signed in. Links from other apps, and Send Feedback, go there once Lun opens email links.",
              keys: ["mail.webmail"], words: ["email", "mailto", "gmail", "mail", "outlook", "fastmail", "proton", "webmail", "compose", "default email", "handler"]),
        .init(id: "mail.default", group: "browser", icon: "envelope.badge",
              title: "Make Lun open email links", detail: "So links from other apps open your webmail too",
              more: "macOS asks you to confirm. Pick another app in Mail › Settings › General › Default email reader to undo it.",
              words: ["email", "mailto", "gmail", "mail", "default email", "handler"], parent: "mail.webmail"),
        .init(id: "general.import", group: "browser", icon: "square.and.arrow.down.on.square",
              title: "Import from another browser", detail: "Its bookmarks, history, passwords and extensions",
              more: "From another browser on this Mac, or from a file it exported. Nothing leaves your Mac.",
              words: ["import", "chrome", "safari", "arc", "migrate", "spaces", "pins", "bring arc", "bring things over"]),
        .init(id: "general.exportSpaces", group: "browser", icon: "square.and.arrow.up.on.square",
              title: "Export spaces", detail: "Every space, its pins, folders and open tabs, to a file",
              more: "A bookmarks file any browser imports, a folder per space with its pins and folders and its open tabs in a folder of their own; or Lun's own spaces file, which keeps colours and icons and comes back in through File › Import from Another Browser…. Also in File › Export › Spaces….",
              words: ["export", "backup", "spaces", "pins", "bookmarks", "html", "save", "leave", "moving"], parent: "general.import"),
        // In the File menu, as importing and exporting spaces are; a
        // row of its own would be one past the rows Settings has room for,
        // so only the find field shows it, with its buttons.
        .init(id: "general.settingsFile", group: "browser", icon: "gearshape.2",
              title: "Export or import settings", detail: "In File › Export › Settings… and File › Import Settings…",
              more: "Your settings and shortcuts, in a property list any text editor opens, each setting under its name in Lun's settings; read back by Lun on another Mac. Import says how many settings and shortcuts it would change before it changes any, and leaves out what isn't a choice: the widths you dragged, what this Mac alone has, and the switches that let scripts and agents drive Lun.",
              words: ["export", "import", "backup", "settings", "preferences", "shortcuts", "config", "plist", "file", "moving", "another mac", "reinstall"],
              findOnly: true),
        .init(id: "icloud", group: "devices", icon: "icloud",
              title: "Sync with iCloud", detail: "With your iPhone and other Macs: open tabs, pins, spaces, bookmarks, a few settings",
              more: "Through your own iCloud, end to end encrypted: Lun on your iPhone and your other Macs see this Mac's open tabs (under History and in the address field, as Tabs on Your Other Devices) and share its pins, spaces, bookmarks, search engine and look. Private tabs never go, nor your history, passwords, cookies or sign-ins. On for a new Lun once you leave the welcome, where its switch is, so it can be turned off first; off for a Lun you had before until you turn it on. Nothing leaves this Mac while it's off. The way to sync with your iPhone.",
              keys: ["icloud.sync"], words: ["sync", "icloud", "iphone", "ios", "cloudkit", "other devices", "devices", "icloud tabs", "tabs on other devices", "handoff", "cloudkit sync", "iphone sync", "delete", "erase"]),
        .init(id: "icloud.erase", group: "devices", icon: "trash",
              title: "Delete Lun's data from iCloud", detail: "For every device. What is on each one stays, and sync turns off here",
              words: ["icloud", "delete", "erase", "remove", "sync"], parent: "icloud"),
        .init(id: "handoff", group: "devices", icon: "iphone.and.arrow.forward",
              title: "Handoff to your iPhone and iPad", detail: "The page in front comes up in their app switcher, as Safari's does",
              more: "And at the end of the Dock on your other Macs. macOS carries the address to devices signed in to your Apple Account with Handoff on, in System Settings › General › AirDrop & Handoff on a Mac. Never a private tab or a space signed out of the others. Pages handed off from your iPhone open here when Lun is your default browser.",
              keys: ["handoff"], words: ["handoff", "continuity", "iphone", "ipad", "devices", "app switcher", "multitasking"]),
        .init(id: "sync", group: "devices", icon: "folder.badge.gearshape",
              title: "Sync Macs through a folder", detail: "Macs only: spaces, pins, bookmarks and settings, as files in a folder you pick",
              more: "The older way, from before Sync with iCloud: no iPhone and no open tabs, but no iCloud needed either, and every profile, not only Personal. Choose a folder your Macs share, in Dropbox or iCloud Drive for example, and turn this on with the same folder in Lun on each Mac. Never your history, passwords, cookies, sign-ins or open tabs. No account and no server: only small files in that folder. Off while Sync with iCloud is on: use one or the other.",
              keys: ["sync.folder"], words: ["sync", "folder", "dropbox", "icloud drive", "other mac", "devices", "mac", "profiles", "legacy", "older"]),
        .init(id: "quit.confirm", group: "browser", icon: "power",
              title: "Confirm before quitting", detail: "Ask before ⌘Q or Quit Lun closes the browser",
              keys: ["quit.confirm"], words: ["quit", "cmd q"]),
        .init(id: "downloads.folder", group: "downloads", icon: "folder",
              title: "Save downloads to", detail: "", keys: ["downloads", "downloads.ask"],
              words: ["download folder", "ask where to save", "each file", "save sheet"]),
        .init(id: "downloads.ask", group: "downloads", icon: "questionmark.folder",
              title: "Ask where to save each file", detail: "A save sheet for every download",
              keys: ["downloads.ask"]),
        .init(id: "downloads.button", group: "downloads", icon: "arrow.down.to.line",
              title: "Always show the downloads button", detail: "Off, it shows only while a file comes in",
              keys: ["downloads.button"]),
        .init(id: "downloads.screenshots", group: "downloads", icon: "camera.viewfinder",
              title: "Show screenshots in Downloads", detail: "Screenshots you take with ⇧⌘3, ⇧⌘4 or ⇧⌘5 appear in the list, ready to drag onto a page",
              more: "Lun watches the folder your Mac saves screenshots to (the Desktop, unless you chose another in ⇧⌘5 › Options) and lists each new one as it lands. Nothing already there is listed, the files stay where they are, and nothing leaves your Mac. macOS may ask once whether Lun can see that folder.",
              keys: [Screenshots.key],
              words: ["screenshot", "screen shot", "capture", "library", "arc", "desktop", "drag", "upload", "image"]),
        .init(id: "downloads.open", group: "downloads", icon: "tray.and.arrow.down",
              title: "Open Downloads", detail: "From its button, ⇧⌘J and History › Downloads",
              more: "In a tab, as the side panel's card floating by the downloads button, or in the side panel beside the page.",
              keys: ["downloads.open"], words: ["downloads window", "popover", "side panel"]),

        // Themes
        .init(id: "home.theme", group: "themes", icon: "photo.artframe",
              title: "Home background", detail: "Paint the blank tab: a wall, stickers, a colour, a gradient or your own picture",
              more: "Off by default. Drawn once and kept, so it costs nothing while you browse, and only the blank tab shows it. A picture you choose is copied inside Lun; nothing leaves your Mac.",
              keys: ["home.theme", "home.theme.image", "home.tuning", "home.shuffle"],
              words: ["themes", "wallpaper", "background", "mural", "painting", "scenery", "shuffle", "stickers", "gradient", "colour", "color", "new tab", "image"],
              kind: .wide),

        // Appearance
        .init(id: "look", group: "theme", icon: "circle.lefthalf.filled",
              title: "Appearance", detail: "Light, dark, or whatever the Mac is doing",
              more: "Pages follow it too.",
              keys: ["look"], words: ["dark mode", "light mode", "theme", "system"]),
        .init(id: "pages.dusk", group: "theme", icon: "moon",
              title: "Darken pages that stay light", detail: "Pages with no dark look of their own are darkened too",
              more: "Sites with a dark look of their own already follow it. ⇧⌘D for the site you're on, ⌥⇧⌘D to pause everywhere.",
              keys: ["pages.dusk"], words: ["dark", "dusk", "night", "bright", "white pages"], parent: "look",
              findOnly: true),
        .init(id: "inspector.chrome", group: "developer", icon: "paintpalette",
              title: "Chrome's colors in the Web Inspector",
              detail: "A flat tab strip, and DevTools' colors for the row and the code",
              more: "Off, the inspector is left as it comes. The panels and the tools stay Web Inspector's.",
              keys: ["inspector.chrome"], words: ["devtools", "inspect", "console", "chrome"]),
        .init(id: "inspector.dark", group: "developer", icon: "moon.stars",
              title: "Keep the Web Inspector dark", detail: "The tools stay dark while Lun is light",
              more: "Off, it follows Appearance. Chrome's colors, when they're on, follow this too.",
              keys: ["inspector.dark"], words: ["devtools", "inspect", "console", "dark"], parent: "look"),
        .init(id: "app.icon", group: "theme", icon: "dock.rectangle",
              title: "App icon", detail: "In the Dock and ⌘Tab: Papir, as it comes, or one of 36 others",
              more: "Each is drawn on this Mac. Kept in the Dock, Lun shows the one you chose after it quits too. Finder and Launchpad keep the icon Lun comes with. Romfarge wears the colour of the space you're in.",
              keys: ["app.icon"],
              words: ["icon", "app icon", "dock", "dock icon", "logo", "alternate icon", "custom icon", "colour", "color",
                      "theme", "pixel", "glass", "neon", "dark icon", "cmd tab", "command tab"]),
        .init(id: "tabs.layout", group: "theme", icon: "sidebar.left",
              title: "Tabs", detail: "Down a side, or across the top",
              more: "Icons only is a narrow column of each tab's icon, the title in a tooltip. Nothing grows under the pointer. With Close button in the middle of the icon on, the tab you're on shows a big × as soon as the pointer is over it, an easier target than the small × in the corner.",
              keys: ["sidebar", "sidebar.position", "sidebar.icons", "sidebar.icons.crossMiddle", Motion.makesRoomKey],
              words: ["sidebar", "vertical tabs", "column", "left", "right", "top", "tab bar", "position",
                      "icons only", "compact", "collapsed", "narrow", "favicons",
                      "close button", "close tab", "cross", "centre", "center", "middle", "accessibility", "bigger",
                      "hidden sidebar", "peek", "make room", "push the page", "overlay", "beside the page"]),
        .init(id: "sidebar.hides", group: "window", icon: "sidebar.squares.left",
              title: "Hide the column until the pointer reaches the edge", detail: "The page takes the whole window; ⌘S keeps the tabs out",
              keys: ["sidebar.hides"], words: ["auto hide", "sidebar"], parent: "tabs.layout"),
        .init(id: "sidebar.slides", group: "window", icon: "rectangle.lefthalf.inset.filled.arrow.left",
              title: "Slide the column in and out", detail: "A gentler slide when ⌘S or the window's edge brings the column out or hides it",
              more: "With Reduce Motion on in System Settings › Accessibility › Display, the column fades in and out instead. With Reduce animations on, it comes and goes at once.",
              keys: [Motion.slidesKey], words: ["animation", "animate", "smooth", "slide", "sidebar", "arc"], parent: "tabs.layout"),
        .init(id: "sidebar.foldIcons", group: "window", icon: "arrow.down.right.and.arrow.up.left",
              title: "⌘S makes the column icons only", detail: "The tabs stay in sight as a narrow column of icons; ⌘S again brings the titles back",
              more: "Off, ⌘S hides the column and the page takes the whole window.",
              keys: ["sidebar.foldIcons"], words: ["collapse", "collapsed", "compact", "narrow", "hide sidebar", "icons only", "favicons"],
              parent: "tabs.layout"),
        .init(id: "fold.loadingLine", group: "window", icon: "slider.horizontal.below.rectangle",
              title: "Loading line along the page's top", detail: "A thin line shows how far a page has loaded",
              more: "With the tabs down the side, across the top or folded away, a line along the page's top runs as far as the page has come and goes once it is there. Off, only the ring on the tab says a page is loading.",
              keys: ["fold.loadingLine"], words: ["loading", "progress", "line", "bar", "spinner", "indicator", "load", "hidden sidebar", "folded", "arc"]),
        .init(id: "layout.cards", group: "window", icon: "rectangle.inset.filled",
              title: "The page as a card", detail: "A little room around the page, with rounded corners",
              more: "Off, the page reaches the window's edges, and the tabs lie on its white.",
              keys: ["layout.cards"], words: ["edge to edge", "rounded", "margin"], parent: "tabs.layout"),
        .init(id: "layout.cardsFullScreen", group: "window", icon: "arrow.up.left.and.arrow.down.right",
              title: "Keep the card in full screen", detail: "Off, the page goes edge to edge when the window fills the screen",
              keys: ["layout.cardsFullScreen"], words: ["full screen", "fullscreen", "card", "margin", "rounded", "zen", "arc"],
              parent: "layout.cards"),
        .init(id: "toolbar.left", group: "window", icon: "arrow.left.arrow.right",
              title: "Back, forward and reload on the left", detail: "Beside the window's buttons, before the tabs",
              keys: ["toolbar.left"], words: ["toolbar", "buttons", "navigation"], parent: "tabs.layout"),
        .init(id: "tabs.compact", group: "window", icon: "rectangle.compress.vertical",
              title: "Shorter tab bar", detail: "Only a few points above and below the tabs, for more of the page",
              keys: ["tabs.compact"], words: ["compact", "slim", "thin", "height", "padding", "tab bar", "toolbar"],
              parent: "tabs.layout"),
        .init(id: "address.shown", group: "theme", icon: "link",
              title: "Address bar", detail: "Where the page's full address sits",
              more: "Hidden, the address comes up as you type, from ⌘L or a click on the tab you're on. Above the page, it has a row of its own across the top of the page, with back, forward and reload before it, and In the page's colour gives that row the colour along the page's top, so a dark page has a dark bar.",
              keys: ["address.shown", "address.place", "address.pageColour"],
              words: ["address bar", "url", "location", "url bar", "omnibox", "full address", "above the page", "row", "hidden", "always show",
                      "page colour", "page color", "tint", "blend", "theme color"]),
        .init(id: "address.width", group: "window", icon: "arrow.left.and.right",
              title: "Address width", detail: "Before the tabs across the top",
              keys: ["address.width"], words: ["address bar", "url", "width", "wide"], parent: "address.shown"),
        .init(id: "address.place", group: "window", icon: "rectangle.topthird.inset.filled",
              title: "Address bar above the page", detail: "With the tabs down the side, a row over the page",
              more: "The address has a row of its own across the top of the page: back, forward and reload before it, and the extensions after it. It stays when the sidebar is hidden. The sidebar gives those up while the row has them.",
              keys: ["address.place"],
              words: ["address bar", "url", "toolbar", "top bar", "top", "above", "position", "extensions", "back", "reload", "navigation", "zen", "chrome"],
              parent: "address.shown"),
        .init(id: "scrollbars.fade", group: "window", icon: "scroll",
              title: "Fade scroll bars when scrolling stops", detail: "Thin bars over the page that come up only as it scrolls, even with a mouse",
              more: "As macOS draws them with a trackpad, whatever System Settings › Appearance › Show scroll bars says. Off, Lun follows that setting.",
              keys: ["scrollbars.fade"], words: ["scroll bar", "scrollbar", "scrollbars", "overlay", "fade", "hide", "auto hide", "when scrolling"]),
        .init(id: "space.colour", group: "theme", icon: "paintpalette",
              title: "This space's colour", detail: "One colour, any colour, or a gradient, worn by the window while you're in this space",
              more: "The same picker as the space's menu › Colour…. Drag up to three points on its colour field, and the knob on its rim to turn the gradient. Each space keeps its own colour, how strongly it shows, its grain, and whether its window is light, dark or as the app is.",
              words: ["theme", "colour", "color", "gradient", "tint", "space", "arc", "strength", "dial", "intensity",
                      "saturation", "vivid", "custom colour", "custom color", "colour picker", "color picker", "any colour",
                      "colour wheel", "color wheel", "colour field", "color field", "grain", "noise", "texture",
                      "light", "dark", "appearance", "direction", "angle"],
              parent: "spaces"),
        .init(id: "window.glass.style", group: "theme", icon: "drop",
              title: "Glass style", detail: "Frosted, or the Mac's Liquid Glass",
              keys: ["window.glass.style"], words: ["liquid glass", "liquid", "frosted", "glass", "tahoe"], parent: "window.glass"),
        .init(id: "window.glass.clear", group: "theme", icon: "circle.lefthalf.filled",
              title: "Transparency", detail: "From the space's colour on the glass to clear glass",
              keys: ["window.glass.clear"], words: ["transparency", "tint", "opacity", "glass"], parent: "window.glass"),
        .init(id: "window.glass.grain", group: "theme", icon: "circle.dotted",
              title: "Grain", detail: "A still noise over the glass",
              keys: ["window.glass.grain"], words: ["grain", "noise", "texture", "glass"], parent: "window.glass"),
        .init(id: "tabs.liquid", group: "tablook", icon: "drop.halffull",
              title: "Liquid Glass tab", detail: "The tab you're on under a pane of Liquid Glass that settles into place",
              more: "Pinned tabs and split pages keep their grey. Under Reduce Motion it is simply there.",
              keys: ["tabs.liquid"], words: ["liquid glass", "liquid", "glass", "active tab", "selected tab", "animation"]),
        .init(id: "sidebar.roomy", group: "window", icon: "textformat.size.larger",
              title: "Roomier tabs", detail: "Taller rows and larger titles in the column",
              keys: ["sidebar.roomy"], words: ["bigger", "larger", "text size", "accessibility"], parent: "tabs.layout"),
        // A row of its own would be one past the rows Settings has room for:
        // only the find field shows it, with its switch.
        .init(id: "window.menuBarOver", group: "window", icon: "menubar.rectangle",
              title: "Menu bar over the page in full screen", detail: "Nothing in the window moves as the menu bar comes down",
              more: "Off, the tabs and the bars come down by what the menu bar brings down at the top of the screen, over the page, which stays where it is, as in Safari. On, the menu bar lies over them too, and the top of the tabs is under it while it is down.",
              keys: ["window.menuBarOver"],
              words: ["menu bar", "full screen", "fullscreen", "overlay", "over", "shift", "move", "push", "jump", "top bar", "hover", "reveal"],
              findOnly: true),
        .init(id: "sidebar.doorsUp", group: "tablook", icon: "rectangle.topthird.inset.filled",
              title: "Buttons at the top", detail: "Bookmarks, extensions and downloads beside back, forward and reload, when they fit",
              keys: ["sidebar.doorsUp"], words: ["minimal", "toolbar", "footer", "bottom", "icons", "clean"], parent: "tabs.layout"),
        .init(id: "helm.shown", group: "tablook", icon: "arrow.left.arrow.right",
              title: "Back, forward and reload", detail: "Untick any you reach with the keys: the tabs get the room",
              more: "⌘[, ⌘] and ⌘R work whichever are shown. In the column they sit beside the window's buttons; across the top, at the row's end.",
              keys: ["helm.back.hidden", "helm.forward.hidden", "helm.reload.hidden"],
              words: ["toolbar", "buttons", "navigation", "hide", "back", "forward", "reload", "minimal", "clean"], kind: .wide),
        .init(id: "foot.shown", group: "tablook", icon: "square.grid.3x1.below.line.grid.1x2",
              title: "Buttons under the column", detail: "Untick extensions, bookmarks or your profile to hide its button",
              more: "Extensions sit by the address, or right of reload without it. Across the top, the same buttons at the row's end. A pinned extension keeps its own button, and Bookmarks and Extensions… are still in the menus.",
              keys: ["foot.extensions.hidden", "foot.bookmarks.hidden", "foot.profile.hidden"],
              words: ["toolbar", "buttons", "footer", "bottom", "hide", "extensions", "puzzle", "bookmarks", "profile", "customise", "customize", "minimal", "clean"], kind: .wide),
        .init(id: "sidebar.newTabRow", group: "tablook", icon: "plus",
              title: "New Tab row under the tabs", detail: "Off, the column is only tabs: ⌘T or a double-click below them opens one",
              more: "In the column with titles and with icons only. The column's right-click menu has New Tab too.",
              keys: ["sidebar.newTabRow"], words: ["new tab", "plus", "button", "hide", "row", "minimal", "clean", "sidebar", "column"],
              parent: "tabs.layout"),
        .init(id: "sidebar.foldButton", group: "tablook", icon: "sidebar.left",
              title: "Sidebar button", detail: "Beside the window's buttons, to hide the sidebar as ⌘S does",
              more: "With the sidebar hidden, ⌘S or the pointer at the window's edge brings it back; the button then keeps it out.",
              keys: ["sidebar.foldButton"], words: ["hide sidebar", "collapse", "toggle", "fold", "traffic lights", "safari", "arc"], parent: "tabs.layout"),
        .init(id: "sidebar.narrowIcons", group: "tablook", icon: "rectangle.leftthird.inset.filled",
              title: "Narrow to icons", detail: "Pulled past its narrowest, the sidebar becomes a strip of site icons and its buttons",
              more: "The strip keeps the space's colour and shows letters or icons as the tabs do. Back, forward and reload stay on their keys. Pull its edge back out, or press ⌘S, for titles again.",
              keys: ["sidebar.narrowIcons"], words: ["collapse", "collapsed", "compact", "narrow", "thin", "strip", "icons only", "auto"], parent: "tabs.layout"),
        .init(id: "sidebar.player", group: "tablook", icon: "play.circle",
              title: "What's playing in other tabs", detail: "At the foot of the sidebar, to pause it, play it again or go to it",
              more: "A tab playing sound while you're on another one shows above the sidebar's foot.",
              keys: ["sidebar.player"], words: ["media", "music", "now playing", "pause", "player", "sound", "audio"], parent: "tabs.layout"),
        .init(id: "glyph", group: "tablook", icon: "app",
              title: "Tabs show", detail: "A letter or the site's icon",
              more: "Beside the title, and on a pinned square.",
              keys: ["glyph"], words: ["favicon", "icons", "letters"]),
        .init(id: "tabs.highContrast", group: "tablook", icon: "bold",
              title: "High contrast text", detail: "Tab titles in black or white, instead of soft grey",
              keys: ["tabs.highContrast"], words: ["contrast", "accessibility", "bold", "readable", "black", "white"]),
        .init(id: "tabs.reading", group: "tablook", icon: "text.line.first.and.arrowtriangle.forward",
              title: "Show how far you've read", detail: "The tab you're on fills with grey as you scroll down",
              keys: ["tabs.reading"], words: ["progress", "scroll"]),
        .init(id: "tabs.pinCounts", group: "tablook", icon: "app.badge",
              title: "Show counts on pins", detail: "A pinned page's unread count, from its title, as a badge on its icon",
              keys: ["tabs.pinCounts"], words: ["badge", "unread", "count", "messages", "notifications", "pinned", "whatsapp"]),
        .init(id: "tabs.give", group: "tablook", icon: "hand.point.up.left",
              title: "Tabs give when pressed", detail: "A tab sinks a little under the pointer, as in Arc",
              keys: ["tabs.give"], words: ["press", "animation", "bounce"]),
        .init(id: "bookmarks.bar", group: "theme", icon: "bookmark",
              title: "Bookmarks bar", detail: "Your bookmarks in a row, always in sight",
              more: "In the column: a row for each bookmark and folder on the bar, before your pinned rows, in every space. A folder opens as a menu, as on the bar.",
              keys: ["bookmarks.bar", "bookmarks.side"], words: ["favorites bar", "bookmarks toolbar", "sidebar", "column", "folders", "show the bookmarks bar"]),
        .init(id: "window.glass", group: "theme", icon: "square.on.square.intersection.dashed",
              title: "Glass", detail: "What's behind the window shows through, blurred",
              more: "As in Arc and Zen. The glass takes the space's colour; how see-through it is, how dark in a dark window, and its grain, are under This space's colour. Not in full screen.",
              keys: ["window.glass"], words: ["glass", "translucent", "transparent", "blur", "frosted", "vibrancy", "see through", "arc", "zen",
                                             "dark layer", "darker", "dim", "black", "contrast", "readable"]),
        .init(id: "bookmarks.side", group: "window", icon: "list.bullet.rectangle",
              title: "Show the bookmarks bar in the sidebar", detail: "At the top of the sidebar in every space, instead of above the page",
              more: "A row for each bookmark and folder on the bar, before your pinned rows. A folder opens as a menu, as on the bar.",
              keys: ["bookmarks.side"], words: ["favorites bar", "bookmarks toolbar", "sidebar", "column", "folders"],
              parent: "bookmarks.bar"),
        .init(id: "bookmarks.iconsOnly", group: "window", icon: "square.grid.2x2",
              title: "Show icons only on the bookmarks bar", detail: "Each bookmark as its site's icon, its name on hover",
              more: "Folders keep their names. With the bookmarks in the sidebar, they sit side by side there as tiles. A bookmark you renamed to nothing already shows its icon alone.",
              keys: ["bookmarks.iconsOnly"], words: ["favorites bar", "bookmarks toolbar", "favicons", "compact", "icon only", "names", "titles"],
              parent: "bookmarks.bar"),
        .init(id: "bookmarks.newTabOnly", group: "window", icon: "plus.square",
              title: "Show the bookmarks bar only on new tabs", detail: "Hidden while a page is open, as Chrome and Edge can",
              more: "The bar comes back as soon as the tab on screen is a new one, also with the column folded away.",
              keys: ["bookmarks.newTabOnly"], words: ["favorites bar", "bookmarks toolbar", "new tab", "only", "hide", "chrome", "edge"],
              parent: "bookmarks.bar"),
        .init(id: "motion.light", group: "motion", icon: "leaf",
              title: "Save power in Low Power Mode", detail: "Simpler motion while saving power or running hot; idle tabs sleep sooner in Low Power Mode",
              more: "In Low Power Mode, or while the Mac runs hot. Pages are left as they are.",
              keys: [Motion.lightKey], words: ["battery", "animations", "motion"]),
        .init(id: "motion.downloads", group: "motion", icon: "arrow.down.circle",
              title: "Animate downloads", detail: "A new download arcs into the downloads button, and a check shows when it's in",
              more: "From where you clicked. Skipped with Reduce Motion; the Saved line still says when a file is in.",
              keys: ["motion.downloads"], words: ["downloads", "animation", "arc", "fly", "checkmark", "motion"]),
        .init(id: "motion.instant", group: "motion", icon: "bolt",
              title: "Reduce animations", detail: "Switching tabs, spaces and panels happens at once, without sliding or fading",
              more: "For Lun alone, whatever Reduce Motion in System Settings says. The tab ⌘1–⌘9 picks is lit at once, and the page shows at once.",
              keys: [Motion.instantKey], words: ["animations", "motion", "instant", "faster", "reduce motion", "transitions"]),

        // Tabs
        // Back from the cut of 1 Dec 2026 for the New tab row on Top
        // (#2080), found rather than drawn: a row of its own would be one
        // past the rows Settings has room for.
        .init(id: "tabs.newPlace", group: "newtabs", icon: "arrow.right.to.line",
              title: "New tab position", detail: "Where a link or ⌘T's new tab goes in the row",
              more: "After current puts a link you ⌘-click right after its page; ⌘T's new tab and a page a link opens in front go at the end. Pins stay first; a link from a group stays in it. With the tabs down the side, Top also puts the New Tab row above the tabs, under any groups.",
              keys: ["tabs.newPlace"], words: ["new tab", "order", "position", "top", "bottom", "new tab button"],
              findOnly: true),
        .init(id: "tabs.frontBeside", group: "newtabs", icon: "arrow.turn.down.right",
              title: "Links opened in front go beside their page", detail: "A link that opens a new tab lands right after the tab it came from",
              more: "In the order you click them, as ⌘-clicks do, while you go back and forth between the page and the tabs it opened. Going to any other tab starts again right after the page.",
              keys: ["tabs.frontBeside"], words: ["target blank", "new tab", "order", "next to", "opener", "link"], parent: "tabs.newPlace"),
        .init(id: "tabs.newAfterLast", group: "closing", icon: "plus.rectangle.on.rectangle",
              title: "Leave a new tab when the last tab closes", detail: "Otherwise you land on a pinned tab",
              keys: ["tabs.newAfterLast"], words: ["last tab"]),
        .init(id: "tabs.keepWindow", group: "closing", icon: "macwindow",
              title: "Keep the window when its last tab closes", detail: "⌘W on the last, empty tab leaves it; ⇧⌘W closes the window",
              more: "As in Arc: closing the last page leaves an empty tab, and closing that one does nothing more, so a window isn't closed by a ⌘W too many.",
              keys: ["tabs.keepWindow"], words: ["last tab", "close window", "keep window", "cmd w"]),
        .init(id: "tabs.closeWindow", group: "closing", icon: "macwindow",
              title: "Close the window with its last page", detail: "⌘W on the only page closes the window instead of leaving an empty tab",
              more: "As in Safari and Chrome. Only when the page is the window's only tab: with pinned tabs or groups beside it, an empty tab is left as before. ⇧⌘T brings the window back with its page.",
              keys: ["tabs.closeWindow"], words: ["last tab", "close window", "cmd w", "empty tab", "safari", "chrome"]),
        .init(id: "tabs.closeGoesBack", group: "closing", icon: "arrow.uturn.backward",
              title: "Closing a tab goes back to the one before", detail: "Otherwise you land on the tab beside it",
              more: "The tab you viewed last in this space, as ⌃Tab would take you. The other half of a Split View stays first.",
              keys: ["tabs.closeGoesBack"], words: ["close", "previous tab", "recent"]),
        .init(id: "field.closesTab", group: "closing", icon: "xmark.rectangle",
              title: "⌘W closes the tab under the address field", detail: "Otherwise it puts the field away first",
              more: "With the field raised over a page by ⌘L or ⌘K, as in Safari and Chrome. ⌘T's new tab is still only put away, and Escape puts the field away as before.",
              keys: ["field.closesTab"], words: ["cmd w", "cmd l", "close tab", "address field", "address bar", "safari", "chrome"]),
        .init(id: "tabs.swipeBackCloses", group: "closing", icon: "xmark.circle",
              title: "Swipe back closes a tab a link opened", detail: "Back to the tab you were on, as Safari and Arc do",
              more: "On the page a link opened in a new tab, with nothing before it, a swipe back shows a cross and closes the tab, then goes to the tab you viewed last. Pages you clicked through in the tab go back as usual first. Only the swipe: a mouse's back button does nothing there, as before.",
              keys: ["tabs.swipeBackCloses"], words: ["swipe", "back", "close", "target blank", "new tab", "opener", "gesture", "link"]),
        .init(id: "home.grid", group: "themes", icon: "square.grid.4x3.fill",
              title: "Show the Home bookmarks on a new tab", detail: "The sites of your bookmark folder called Home, under the address field",
              more: "Make a folder called Home in Bookmarks and put sites in it: a blank tab shows up to 16 of them as tiles with their names, in the order you keep them.",
              keys: ["home.grid"], words: ["home", "home page", "start page", "new tab", "speed dial", "favorites"]),
        .init(id: "home.tiles", group: "newtabs", icon: "square.grid.3x2",
              title: "Site tiles on a new tab", detail: "Small chips of your sites under the address field; add, edit and move them there",
              more: "Click + to add a site, or right-click a tab and choose Add to New Tabs. Right-click a chip to edit or remove it, or click the × that shows on hover; drag chips to reorder them, or select one with Tab and press ⌘ with an arrow. Up to 12. They\u{2019}re kept in your bookmark folder called Home, so each profile has its own and they sync with your bookmarks. Private tabs show them but don\u{2019}t change them, and a new tab never fetches anything for them.",
              keys: ["home.tiles"], words: ["shortcuts", "tiles", "speed dial", "top sites", "most visited", "favorites", "new tab", "start page", "home"]),
        .init(id: "tabs.undoReopens", group: "closing", icon: "arrow.uturn.backward.circle",
              title: "⌘Z reopens a closed tab", detail: "Right after closing it, as ⇧⌘T would; tabs just moved into a folder or group go back too",
              more: "Only while closing or moving them is the last thing you did: type or click anything else and ⌘Z undoes as before. A page that uses ⌘Z itself, such as a document or a drawing, keeps it. Several tabs moved together go back together.",
              keys: ["tabs.undoReopens"], words: ["undo", "reopen", "closed tab", "cmd z", "restore", "move", "folder", "group"]),
        .init(id: "tabs.switcherBehindFirst", group: "closing", icon: "rectangle.stack",
              title: "⌃Tab goes to a link opened behind", detail: "Otherwise a quick ⌃Tab goes back to the tab you were on before",
              more: "A link you ⌘-click, middle-click or open with Open Link in New Tab comes right after the page in the ⌃Tab switcher, the newest first. Off, it comes after the tab you were on before.",
              keys: ["tabs.switcherBehindFirst"], words: ["ctrl tab", "switcher", "background", "recent", "new tab"]),
        .init(id: "tabs.switcherLeavesOutPins", group: "closing", icon: "pin.slash",
              title: "The ⌃Tab switcher leaves out pinned tabs", detail: "Only your regular open tabs appear in the switcher",
              more: "Pinned tabs stay in their places, a click away. Off, the switcher includes pinned tabs that are awake or in front.",
              keys: ["tabs.switcherLeavesOutPins"],
              words: ["ctrl tab", "switcher", "pins", "pinned", "exclude", "skip"]),
        // Found rather than drawn: a row of its own would be one past the
        // rows Settings has room for.
        .init(id: TabKeyPins.key, group: "closing", icon: "pin.slash",
              title: "Pins counted by Next Tab, Previous Tab and ⌘1–9", detail: "All pinned tabs, pinned squares only, or none",
              more: "The keys always count regular tabs. Squares counts the pinned squares first and passes over pinned rows, in folders and out. None starts ⌘1 at the first regular tab; from a pin, Next Tab goes to the first of them and Previous Tab to the last.",
              keys: [TabKeyPins.key], words: ["next tab", "previous tab", "cmd 1", "numbers", "pins", "pinned", "rows", "squares", "exclude", "skip"],
              findOnly: true),
        .init(id: "tabs.lazy", group: "newtabs", icon: "hourglass",
              title: "Load background tabs when you go to them", detail: "A link opened behind the page waits until you go to its tab",
              more: "With ⌘-click, the middle button, or a batch of links from another app. ⇧⌘-click still takes you there at once.",
              keys: ["tabs.lazy"], words: ["lazy", "background"]),
        .init(id: "tabs.popupWindows", group: "newtabs", icon: "macwindow.on.rectangle",
              title: "Open sized pop-ups in small windows", detail: "A site asking for a window at its own size gets one, not a tab",
              more: "A call, a sign-in or a chat asking for a window its size gets one, as in Safari. Pop-up blocking still applies.",
              keys: ["tabs.popupWindows"], words: ["popup", "pop-up", "window"]),
        .init(id: "tabs.sleep", group: "memory", icon: "moon.zzz",
              title: "Sleep tabs you aren't using", detail: "A resting tab lets its page go and comes back where you left it",
              more: "Pinned tabs, sound, calls and anything typed stay awake. Right-click a site's card to keep it awake.",
              keys: ["tabs.sleep", SleepPace.key], words: ["memory", "discard", "suspend", "ram"], kind: .wide),
        .init(id: "tabs.sleep.dim", group: "memory", icon: "moon",
              title: "Dim sleeping tabs", detail: "A resting tab's title and icon fade until you go to it",
              keys: ["tabs.sleep.dim"], words: ["sleep", "dim", "fade", "inactive", "suspend"]),
        .init(id: "tabs.close.after", group: "memory", icon: "timer",
              title: "Close tabs you leave alone", detail: "Pinned, named and grouped tabs stay. ⇧⌘T brings one back",
              more: "Counted from when you last left the tab, while Lun is quit too. Private tabs, sound, calls and anything typed stay.",
              keys: ["tabs.close.after"], words: ["auto close", "archive", "clean up"]),
        .init(id: "tabs.shortcuts", group: "tabbar", icon: "command",
              title: "Show tab numbers while ⌘ is held", detail: "Which tab each ⌘1–9 selects",
              keys: ["tabs.shortcuts"], words: ["numbers", "shortcut"]),
        .init(id: "tabs.address", group: "tabbar", icon: "lock",
              title: "Show the address on the tab you're on", detail: "Its site in place of its title; the title comes back under the pointer",
              more: "Look-alike names in other alphabets show as they really are, and plain http says Not secure. Off, the tab you're on still says so for those two.",
              keys: ["tabs.address"], words: ["url", "domain", "security", "address bar"]),
        .init(id: "tabs.clickAddressOnly", group: "tabbar", icon: "character.cursor.ibeam",
              title: "Clicking the tab you're on edits its address only", detail: "Without the site card under it",
              more: "Site Settings… in the tab's menu still shows the card.",
              keys: ["tabs.clickAddressOnly"], words: ["site card", "site information", "card", "popover", "click", "url", "edit address", "address bar"]),
        .init(id: "tabs.clickKeepsName", group: "tabbar", icon: "character.textbox",
              title: "Clicking the tab you're on keeps its name", detail: "Its address is edited in the address bar above, or with ⌘L",
              more: "With Always show the address bar on, in Settings › Appearance: a click on the tab you're on leaves its title as it is, so the tabs stay a list of names. Rename is still in the tab's right-click menu, and Site Settings… still shows the site card.",
              keys: ["tabs.clickKeepsName"],
              words: ["click", "tab name", "title", "keep name", "address bar", "edit address", "url", "sidebar", "rename", "arc"],
              parent: "address.shown"),
        .init(id: "tabs.clickRenames", group: "tabbar", icon: "pencil",
              title: "Double click to rename", detail: "A click on the tab you're on opens its name to type over, not its address",
              more: "A click on the tab you're on opens its name to type over, as Rename in its right-click menu does, instead of its address. Edit its address with ⌘L.",
              keys: ["tabs.clickRenames"],
              words: ["rename", "name", "title", "double click", "click", "tab name"]),
        // Off unless turned on, and found rather than drawn: a row of its
        // own would be one past the rows Settings has room for.
        .init(id: "tabs.clearKeepsFront", group: "tabbar", icon: "trash.slash",
              title: "Clear keeps the tab you're on", detail: "A first click on Clear closes the tabs behind it, a second click that one too",
              more: "Clear, on the line over your tabs, leaves the tab on screen, or both halves of a split, and any tabs you picked with ⌘- or ⇧-click, and closes the other tabs that come and go. Click Clear again to close those too. ⇧⌘T brings back what a click closed.",
              keys: ["tabs.clearKeepsFront"], words: ["clear", "close tabs", "keep active tab", "arc", "zen", "loose tabs"],
              findOnly: true),
        .init(id: "tabs.mirror", group: "tabwindows", icon: "rectangle.on.rectangle",
              title: "Same tabs in every window", detail: "Each window lists the same open tabs in a space, as it lists the same pins",
              more: "A tab opened, closed, moved, grouped or renamed in one window is so in the others. Each tab is one page, as in Arc: picked in another window, it moves there as it is, and the window it left shows where it went, with Show Here to bring it back. Private tabs stay in their window, and closing a window leaves its tabs in the others.",
              keys: ["tabs.mirror"], words: ["mirror", "arc", "sync tabs", "shared tabs", "every window", "all windows", "same tabs", "windows"]),

        // Browsing
        .init(id: "search.engine", group: "search", icon: "magnifyingglass",
              title: "Search with", detail: "Where words that aren't an address go",
              keys: ["search.engine", "search.custom", "search.customSuggest", "search.suggest"],
              words: ["google", "duckduckgo", "engine", "kagi", "bing", "suggestions", "suggestions from your search engine", "as you type"]),
        .init(id: "search.shift", group: "search", icon: "shift",
              title: "Shift-Return searches with", detail: "Off: Shift-Return does what Return does",
              more: "A second engine one key away: Return asks your default, Shift-Return asks this one, with exactly what you typed.",
              keys: ["search.shift", "search.shiftCustom"], words: ["shift enter", "second engine", "alternate", "google", "perplexity"]),
        .init(id: "search.suggest", group: "search", icon: "text.magnifyingglass",
              title: "Suggestions from your search engine", detail: "What you type is sent to your engine as you type",
              more: "Its suggestions show under the address field. A custom engine can be given one under Search with. Never from a private tab, and never an address.",
              keys: ["search.suggest"], words: ["autocomplete", "suggest"]),
        .init(id: "field.top", group: "search", icon: "return",
              title: "Return takes the top suggestion", detail: "Return goes to the place on top of the list, not a search for what you typed",
              more: "As in Arc's command bar: the first place under the field is picked as you type, so no arrow key is needed. ↑ lets go of it, and Return searches what you typed. An address typed out still goes where it says.",
              keys: ["field.top"], words: ["arc", "enter", "return", "first suggestion", "top hit", "autocomplete", "arrow keys", "command bar"]),
        .init(id: "search.keywords", group: "search", icon: "character.cursor.ibeam",
              title: "Site shortcuts", detail: "A word before your search sends it to that site: \"yt cats\"",
              keys: ["search.keywords"], words: ["keyword", "bang"]),
        .init(id: "links.little", group: "links", icon: "rectangle.on.rectangle",
              title: "Links from other apps open in a small window", detail: "Read one and close it, or move it to a space with Open in (⌘O)",
              keys: ["links.little"], words: ["little lun", "little arc", "little zen", "little window", "small window", "mini window", "open in small window"]),
        .init(id: "links.little.tabs", group: "links", icon: "arrow.right.square",
              title: "Go to a tab that has the page", detail: "A link from another app switches to that tab instead of opening the page again",
              keys: ["links.little.tabs"], words: ["switch to tab", "already open", "duplicate", "existing tab"]),
        .init(id: "reader.twins", group: "pages", icon: "doc.text",
              title: "Read the site's own Markdown", detail: "When a page has a Markdown copy, reading mode shows that",
              more: "⌥⌘R shows a page's article alone, in clean type. Most docs sites publish a Markdown copy; nothing in it can run, its text is escaped.",
              keys: ["reader.twins"], words: ["markdown", "reader"]),
        .init(id: "reader.follows", group: "pages", icon: "circle.righthalf.filled",
              title: "Reading mode follows light and dark", detail: "In a dark window the article is light on dark",
              more: "A small switch in its corner makes an article light, dark or as the window is, kept for the next one.",
              keys: ["reader.follows"], words: ["reader", "dark"]),
        .init(id: "float.style", group: "video", icon: "pip",
              title: "The floating video", detail: "Lun's own window, or macOS's picture in picture",
              more: "Lun's window floats a video without a click and keeps its page alive in it. Picture in picture is the one Safari uses, with the system's controls.",
              keys: ["float.style"], words: ["pip", "picture in picture", "mini player"]),
        .init(id: "float.own", group: "video", icon: "pip.exit",
              title: "Float the video on its own", detail: "A playing video comes out when you leave its tab, or Lun",
              more: "It goes back into its tab when you return, and stays put while its window is still in view on another screen. ⇧⌘P still floats one by hand.",
              keys: ["float.leave", "float.away"], words: ["pip", "picture in picture", "switch apps"], kind: .wide),
        .init(id: "float.minimize", group: "video", icon: "minus.circle",
              title: "Minimize the floating video", detail: "A button tucks the floating video small. The same button brings it back",
              keys: ["float.minimize"], words: ["minimize", "pip", "collapse", "small"]),
        .init(id: "meet.pip", group: "video", icon: "person.2.crop.square.stack",
              title: "Google Meet's own mini window", detail: "Leave a Meet call's tab and the call comes along in a small window, with Meet's buttons",
              more: "As in Chrome: the call's tiles and Meet's own mute, camera and leave, in a corner over every app. It closes when you go back to the call. Meet is told Lun is Chrome, which it asks for.",
              keys: ["meet.pip"], words: ["google meet", "meet", "picture in picture", "pip", "mini window", "call", "video call", "document picture-in-picture"]),
        .init(id: "media.click", group: "video", icon: "play.slash",
              title: "Auto-play", detail: "Whether videos start by themselves, and with their sound",
              more: "As in Safari. Stop Media with Sound lets a muted video start and keeps sound waiting for a click; a site's card can let it play sound. Allow All lets every site play with sound, Never lets none start until clicked.",
              keys: [Preferences.waitsKey, Preferences.soundKey],
              words: ["autoplay", "auto-play", "videos wait for a click", "sound", "allow all", "never auto-play", "stop media with sound"]),
        .init(id: "video.keys", group: "video", icon: "space",
              title: "Space and arrow keys control videos", detail: "Space plays or pauses a clicked video, and ← → skip five seconds, as in Chrome",
              more: "For videos with the browser's own controls. Players a site draws itself, as on YouTube, keep their own keys.",
              keys: ["video.keys"], words: ["space bar", "spacebar", "arrow keys", "seek", "pause", "play", "keyboard", "video"]),
        // For the few who listen in Lun with another music app beside it: a
        // row of its own would be one past the rows Settings has room for,
        // so only the find field shows it.
        .init(id: "media.keepKeys", group: "video", icon: "playpause",
              title: "Keep media keys on a paused tab", detail: "The play key and AirPods stay on the tab you paused instead of handing back after 10 s",
              more: "Off, Lun hands the media keys back ten seconds after a pause in the background so another music app can take them. Turn this on if you listen in Lun and pressing play would otherwise open Apple Music.",
              keys: ["media.keepKeys"], words: ["media keys", "play", "pause", "airpods", "now playing", "apple music", "youtube music", "spotify", "audio"],
              findOnly: true),
        .init(id: "fullscreen.escapeTwice", group: "video", icon: "escape",
              title: "Press Esc twice to leave full screen", detail: "The first press shows a reminder, as in Arc",
              keys: ["fullscreen.escapeTwice"], words: ["escape", "full screen"]),
        .init(id: "fullscreen.keepsWindow", group: "video", icon: "macwindow",
              title: "Keep the window in use during full screen", detail: "Its tabs stay in reach on its own desktop while a video plays on another",
              keys: ["fullscreen.keepsWindow"], words: ["full screen", "desktop", "space", "video"]),
        .init(id: "fullscreen.inPlace", group: "video", icon: "arrow.up.left.and.arrow.down.right",
              title: "Full screen stays on this desktop", detail: "A video fills the screen where it is, without sliding to a desktop of its own",
              more: "The menu bar and the Dock come back at the screen's edges. From a window that is itself in full screen, the video fills that window's full screen.",
              keys: ["fullscreen.inPlace"], words: ["full screen", "fullscreen", "in place", "desktop", "space", "animation", "video", "chrome", "arc"]),
        .init(id: "translate.target", group: "pages", icon: "translate",
              title: "Translation language", detail: "Pages are translated on this Mac",
              keys: ["translate.target"], words: ["translate", "language"]),
        .init(id: "pageZoom", group: "pages", icon: "plus.magnifyingglass",
              title: "Page zoom", detail: "Where every site starts. ⌘+ and ⌘− are kept for each site",
              keys: ["pageZoom"], words: ["zoom", "size", "scale"]),
        .init(id: "pages.capture", group: "pages", icon: "camera.viewfinder",
              title: "Capture pages", detail: "Capture… in the View menu copies an area, an element or the whole page",
              more: "Drag across an area, click an element, or choose Whole Page; Esc cancels. The picture is copied and saved as a PNG in your downloads folder (unless Copy captures only is on), and goes nowhere else.",
              keys: ["pages.capture"], words: ["screenshot", "capture", "snapshot", "picture", "png", "arc"]),
        .init(id: "hiding.shapes", group: "pages", icon: "arrow.up.and.down.and.arrow.left.and.right",
              title: "Move and resize with Hide Elements", detail: "Drag what is outlined to move it, its right or bottom edge to resize it",
              more: "Kept for the site like a hidden thing, listed in Hidden on This Site and put back the same way; ⌘Z takes the last change back. A click still hides.",
              keys: ["hiding.shapes"], words: ["hide elements", "move", "resize", "drag", "size", "position", "zap", "arc", "boost"]),
        .init(id: "pages.capture.copyOnly", group: "pages", icon: "doc.on.clipboard",
              title: "Copy captures only", detail: "The picture goes on the clipboard, with no PNG saved in your downloads folder",
              keys: ["pages.capture.copyOnly"], words: ["screenshot", "capture", "clipboard", "copy", "png", "downloads", "save"],
              parent: "pages.capture"),
        .init(id: "sites.styles", group: "developer", icon: "paintbrush",
              title: "Your own style for a site", detail: "Boost This Site… in View › Boost puts CSS of yours on the site you're on",
              more: "Applied as you type, to every page of that site, as Arc's Boosts. CSS only: Lun never runs script you write in a page. Off, every style is kept but none is worn.",
              keys: ["sites.styles"], words: ["boost", "boosts", "css", "style", "stylesheet", "customize", "custom css", "arc", "theme"]),
        .init(id: "pages.120", group: "pages", icon: "speedometer",
              title: "Pages at 120 Hz", detail: "Smoother scrolling on screens that can. On power spares the battery",
              more: "Animations and scrolling in pages at up to 120 frames a second, instead of 60 as in Safari.",
              keys: ["pages.120.mode", "pages.120"], words: ["promotion", "frame rate", "fps", "smooth", "120"]),

        // Spaces & Pins
        .init(id: "arc.setup", group: "arc", icon: "wand.and.stars",
              title: "Set Up Like Arc", detail: "Tabs on the left, spaces, pinned rows, and Arc's habits, like closing tabs after 12 hours",
              more: "Also turns on Favorites, New tab in a floating field, Float the video on its own, Peek at a link with a Shift-click, and Send links to a space. Only what is off changes. Undo puts back what you had.",
              words: ["arc", "the browser company", "auto archive", "archive", "peek", "picture in picture", "swipe back"]),
        .init(id: "arc.import", group: "arc", icon: "square.and.arrow.down",
              title: "Bring Arc's spaces and pins over", detail: "Your spaces, pinned tabs and folders, read from Arc on this Mac",
              words: ["arc", "import"]),
        .init(id: "spaces", group: "spaces", icon: "square.stack.3d.up",
              title: "Spaces", detail: "Separate sets of tabs, switched with ⌃1–⌃9 or a swipe",
              more: "Each space can be signed in where the others are or start afresh. The arrows beside each space change their order, which ⌃1–⌃9, the swipe and the space menu follow. Mission Control's own Control-1 to Control-9, if you turned them on, take those keys first.",
              keys: ["spaces"], words: ["workspaces", "profiles", "reorder", "order", "arrange"]),
        .init(id: "spaces.commandNumbers", group: "spaces", icon: "command",
              title: "⌘1–⌘9 switch spaces", detail: "Tabs move to ⌃1–⌃9, as in Arc",
              more: "The two sets of keys swap places. A space's key you changed in Settings › Shortcuts stays as you set it. Mission Control's own Control-1 to Control-9, if you turned them on, take those keys first.",
              keys: [Preferences.spacesOnCommandKey],
              words: ["arc", "cmd", "command", "control", "ctrl", "spaces", "numbers", "digits", "shortcut", "keys", "⌘1", "⌃1", "switch spaces", "swap"],
              parent: "spaces"),
        .init(id: "spaces.buttons", group: "spaces", icon: "square.grid.3x1.below.line.grid.1x2",
              title: "One button per space", detail: "Every space beside the bookmarks, one click away",
              more: "In place of the space's single icon and its menu. A click on the space you are in opens that menu. At the foot of the column the buttons are centred.",
              keys: [Preferences.spaceButtonsKey],
              words: ["arc", "spaces", "buttons", "icons", "switcher", "dot", "footer", "bottom"],
              parent: "spaces"),
        .init(id: "profiles", group: "spaces", icon: "person.2",
              title: "Profiles", detail: "Spaces with their own sign-ins, history and bookmarks",
              more: "In windows of their own, unless Profiles in one window is on. Each has its own extensions; passwords and settings are shared. The arrows beside each profile change their order, which the numbered shortcuts follow.",
              keys: ["profiles.oneWindow"],
              words: ["profile", "accounts", "work", "personal", "reorder", "order", "shortcuts", "one window", "profiles in one window",
                      "rename", "delete", "remove", "manage", "manage profiles"]),
        .init(id: "profiles.oneWindow", group: "spaces", icon: "macwindow",
              title: "Profiles in one window", detail: "Every profile's spaces in one window, switched in place",
              more: "Choosing a space of another profile brings that profile's window into this one's place, so each keeps its own sign-ins. Closing it closes them all.",
              keys: ["profiles.oneWindow"], words: ["arc", "profiles", "single window", "merge"], parent: "profiles"),
        .init(id: "spaces.links", group: "spaces", icon: "arrow.triangle.branch",
              title: "Send links to a space", detail: "Links to sites you choose open in their space, with its sign-ins",
              more: "Links from other apps, and links a page in another space opens in a new tab. A rule names the app a link came from, what its address starts with, a word its domain contains, or a site with its subdomains, and is tried in that order; within one kind the longest wins. Typed addresses, links followed in their own tab and private tabs stay where they are. Right-click a tab to send its site to the space it is in, or move a tab and Add Rule. Everything else sends links from other apps that no rule matches to one space.",
              keys: [SpaceRoutes.key, SpaceRoutes.rulesKey, SpaceRoutes.otherKey],
              words: ["arc", "air traffic control", "route", "routing", "rules", "domain", "site", "open in space", "default space", "default profile", "everything else", "links from other apps",
                      "domain contains", "starts with", "from app", "slack", "mail", "url"],
              parent: "spaces"),
        .init(id: "links.ask", group: "spaces", icon: "questionmark.square.dashed",
              title: "Ask which space for links from other apps",
              detail: "Choose the space a link from another app opens in, before it loads",
              more: "A small panel lists every space: a number key opens the link in that space, and Return in the marked one. With Send links to a space on, Always saves a rule for its site.",
              keys: ["links.ask", "links.ask.last"],
              words: ["choose space", "which space", "links from other apps", "panel", "ask"],
              parent: "spaces"),
        .init(id: "pins.keep", group: "pins", icon: "pin.circle",
              title: "Pins keep their site", detail: "Links elsewhere open over the pin, and ⌘W takes it back home",
              more: "As in Arc and Safari: a link from a pin to another site opens in a peek over it, and a pin closed with ⌘W, or left open when Lun quits, comes back at the page it was pinned at. With Links from pinned tabs open in a new tab on, those links open as tabs instead of peeks.",
              keys: ["pins.home", "pins.peek"], words: ["pinned tabs", "go home", "reset pin"]),
        .init(id: "pins.list", group: "pins", icon: "list.bullet.rectangle",
              title: "Pinned rows", detail: "Pins as rows under the squares, and Clear over the rest",
              more: "As in Arc: squares for the sites you live in, rows for pages you keep, and a line over the rest with Clear. Pin makes a row once the space has one: right-click a pin › Show as Row for the first. A row taken away from its page goes back with a click on its icon.",
              keys: ["pins.list"], words: ["arc", "pinned", "back to pinned page", "reset pin", "favicon", "go home"], parent: "tabs.layout"),
        .init(id: "pins.favorites", group: "pins", icon: "star.square.on.square",
              title: "Favorites", detail: "The squares at the top are large tiles, the same in every space",
              more: "As in Arc: the sites you live in sit above every space as large icons, and a click goes back to the one you have open. Right-click a tab › Add to Favorites, or drag it into the squares, to put it in every space; Pin keeps it in the space you're in, as a row with Pinned rows on. Squares every space already has become favorites when this is turned on, and the rest stay their space's own. Remove from Favorites takes one out of the other spaces. Rename one to give it a name, shown when you point at it. Turned off, they are squares in every space again. Takes Spaces to be in every space.",
              keys: ["pins.favorites"],
              words: ["favorites", "favourites", "favorite", "favourite", "arc", "tiles", "large icons", "big icons", "every space",
                      "shared pins", "top of sidebar", "pinned"]),
        .init(id: "pins.preview", group: "pins", icon: "rectangle.on.rectangle",
              title: "Preview tabs on hover", detail: "Rest the pointer on a pin or a row for a picture of its page and its unread count",
              more: "After a moment, a small card beside the pin or the row shows its page as it is, or as it was left if it's asleep, with its title and, for Gmail and other webmail, how many messages are unread. Nothing is loaded or woken to show it, and a private tab's page is never pictured.",
              keys: ["pins.preview"],
              words: ["preview", "hover", "hover card", "tab preview", "glance", "peek", "thumbnail", "pinned", "gmail", "unread", "calendar", "arc"]),
        .init(id: "pins.colour", group: "pins", icon: "paintpalette",
              title: "Pinned squares in colour", detail: "Sleeping pins stay bright; the one you're on is edged in its icon's colours",
              more: "As in Arc: the square you're on is solid, edged in the colours at its icon's rim, red for a red icon; a letter or a symbol gets a grey edge. Only the squares at the top of the column change.",
              keys: ["pins.colour"],
              words: ["arc", "colour", "color", "border", "outline", "favicon", "pinned", "sleeping", "dim", "bright"],
              parent: "tabs.layout"),
        .init(id: "pins.folders", group: "pins", icon: "folder",
              title: "Folders in pinned rows", detail: "Pinned rows in folders, folders in folders, as in Arc",
              more: "Right-click a pinned row and choose New Folder, or drag a row onto a folder. A folder folds with a click and holds up to three levels. Bringing Arc over keeps its folders as folders here. New Live Folder… fills one from a site's RSS or Atom feed, kept fresh every half hour.",
              keys: ["pins.folders"],
              words: ["arc", "folder", "folders", "nested", "subfolder", "pinned folder", "pinned tabs", "organise", "organize",
                      "live folder", "feed", "rss", "atom"],
              parent: "pins.list"),
        // Off unless turned on, and found only by the find field: a row of
        // its own would be one past the rows Settings has room for, and a
        // list that opens on hover is for those who ask for it.
        .init(id: "pins.folderPeek", group: "pins", icon: "folder.badge.questionmark",
              title: "List a folded folder's pages", detail: "Rest the pointer on its heading, and the folder stays folded",
              more: "After half a second, a small list beside the column shows the pages in the folder itself, not in the folders inside it, the one opened last at the top and any not opened yet after them, in the folder's order. A click opens one and the folder stays folded. Live folders are left out.",
              keys: ["pins.folderPeek"],
              words: ["arc", "folder", "folded", "collapsed", "peek into folded folders", "preview", "hover", "list", "pinned folder", "recent"],
              findOnly: true),
        .init(id: "pins.commandNewTab", group: "pins", icon: "command",
              title: "⌘-click on a pin opens a new tab",
              detail: "Opens a tab at the pin's site, or moves a wandered page to loose tabs",
              more: "As in Arc: ⌘-clicking a pin opens a new tab at its address; on a pin that has wandered from its page, the wandered page is kept in loose tabs and the pin gets a fresh tab at home. Off, ⌘-click adds the pin to your tab selection.",
              keys: ["pins.commandNewTab"],
              words: ["command click", "cmd click", "pinned", "arc", "selection", "multi select"]),
        .init(id: "pins.linksNewTab", group: "pins", icon: "arrow.up.forward.square",
              title: "Links from pinned tabs open in a new tab",
              detail: "A link clicked in a pin opens beside the loose tabs, and the pin stays on its page",
              more: "For pins in folders and loose pins alike, and links to the pin's own site as well as to others. A redirect, a form, a jump within the page and the site's own sign-in pages still go in the pin. Off, a link within the site goes in the pin, as in Arc. While on, it takes the place of Pins keep their site's peek.",
              keys: ["pins.linksNewTab"],
              words: ["pinned", "pinned folder", "links", "new tab", "arc", "pin stays", "open links"]),
        .init(id: "newtab.floating", group: "newtabs", icon: "rectangle.and.text.magnifyingglass",
              title: "New tab", detail: "A floating field over the page, as in Arc, or a tab of its own",
              more: "Floating: ⌘T raises the address field over the page, and finds your open tabs as you type. Return opens what you typed in a new tab; Escape, ⌘W or a click outside puts it away.",
              keys: ["newtab.floating"], words: ["command bar", "cmd t", "spotlight", "floating field", "new tab in a floating field"]),
        // Off unless turned on, and found rather than drawn: a row of its
        // own would be one past the rows Settings has room for.
        .init(id: "tabs.newEveryTime", group: "newtabs", icon: "plus.square.on.square",
              title: "⌘T always opens another tab", detail: "Even with an empty new tab open, as in Safari",
              more: "Off, ⌘T goes to the empty new tab you already have, so no row of empty tabs builds up. Either way, a new tab you typed something in keeps it, and ⌘T opens another beside it.",
              keys: ["tabs.newEveryTime"], words: ["cmd t", "new tab", "empty tab", "blank tab", "another tab", "multiple", "safari", "reuse"],
              findOnly: true),
        .init(id: "field.window", group: "newtabs", icon: "rectangle.center.inset.filled",
              title: "The field in the middle of the window", detail: "The floating field over the whole window, the column included",
              more: "Over a page, ⌘T's and ⌘L's field sits higher up, as in Arc and Zen, and the column is dimmed with the page. Beside the column, it is in the middle of the page. An empty tab's field keeps its height, and each empty pane in Split View keeps its own field. Off, the field and what it dims stay on the page.",
              keys: ["field.window"], words: ["command bar", "cmd t", "cmd l", "spotlight", "centre", "center", "position", "arc", "zen"]),
        .init(id: "field.hidesPage", group: "newtabs", icon: "rectangle.fill",
              title: "Hide the page behind the field", detail: "⌘T's and ⌘L's field over a plain ground, the page out of sight",
              more: "Off, the page stays dimmed behind the field and shows through. Escape or a click outside the field brings it back, as before.",
              keys: ["field.hidesPage"], words: ["command bar", "cmd t", "cmd l", "dim", "blur", "cluttered", "busy", "background", "behind"]),
        .init(id: "newtab.recent", group: "newtabs", icon: "clock.arrow.circlepath",
              title: "Recent places in the new tab", detail: "Before you type, a new tab's field lists the last five places you went",
              more: "From History on this Mac, leaving out pages already open, which ⌘K finds. Nothing is picked until an arrow key picks it, and a private tab lists nothing.",
              keys: ["newtab.recent"], words: ["recent", "history", "suggestions", "cmd t", "last visited"]),
        .init(id: "newtab.arc", group: "newtabs", icon: "rectangle.stack",
              title: "⌘T finds your open tabs", detail: "A tab or pin whose name or address starts with what you type is picked",
              more: "As you type, an open tab whose name or address starts with what you typed is picked, else such a pin, else the place from history the field completes to, so Return switches to a page you have instead of opening it again. A tab with the words further in is listed, not picked. ↑ lets go of the tab, and Return opens what you typed.",
              keys: ["newtab.arc"], words: ["arc", "open tabs", "switch tab", "pins", "cmd t", "tab search"], parent: "newtab.floating"),
        .init(id: "commandbar", group: "newtabs", icon: "chevron.right.square",
              title: "Address bar commands", detail: "\"settings\" or \"new tab\" alone in the address field goes there",
              more: "Part of a name, like \"down\" or \"dwn\", shows the command lower in the list, with every menu command and Settings page whose name has the words typed, as Arc's Command Bar.",
              keys: ["commandbar"], words: ["commands", "command palette"]),
        .init(id: "start.fresh", group: "browser", icon: "sunrise",
              title: "Start with a fresh window", detail: "Pins, groups and named tabs come back; last time's others don't",
              keys: [Preferences.freshKey], words: ["restore", "session", "startup"]),

        // Passwords
        .init(id: "passwords.open", group: "passwords", icon: "key.viewfinder",
              title: "Your passwords", detail: "In the macOS keychain, shown with Touch ID", words: ["keychain"]),
        .init(id: "passwords.save", group: "passwords", icon: "square.and.arrow.down",
              title: "Save and fill passwords", detail: "Offered once per site, filled from the box you click, after Touch ID",
              more: "Click a sign-in box and your accounts for the site hang from it. Before a saved password goes into a page, Touch ID or your Mac's password, then not again for a minute, until your Mac sleeps or locks. Passkeys too, on sites that offer one. A site you refuse is never asked again.",
              keys: ["passwords.save", "passwords.fill"],
              words: ["save password", "offer to save", "autofill", "login", "fill in sign-ins", "touch id", "passkeys"]),
        .init(id: "passwords.fill", group: "passwords", icon: "rectangle.and.pencil.and.ellipsis",
              title: "Fill in sign-ins", detail: "Click a sign-in box and your accounts for the site hang from it",
              keys: ["passwords.fill"], words: ["autofill", "login"]),
        .init(id: "passwords.fill.prove", group: "passwords", icon: "touchid",
              title: "Ask for Touch ID before filling", detail: "Or your Mac's password, before a saved password goes into a page",
              more: "Once you've said yes, Lun doesn't ask again for a minute, until your Mac sleeps or locks. Apple Passwords and extensions ask in their own way.",
              keys: ["passwords.fill.prove"], words: ["touch id", "authenticate", "autofill", "lock", "biometric", "fingerprint", "password", "secure"],
              parent: "passwords.fill"),
        .init(id: "passkeys", group: "passwords", icon: "person.badge.key",
              title: "Offer passkeys", detail: "Touch ID or an iCloud passkey, on sites that offer one",
              keys: ["passkeys"], words: ["webauthn", "touch id"]),
        .init(id: "passwords.apple", group: "apple", icon: "applelogo",
              title: "Passwords from Apple's Passwords app", detail: "Accounts and codes from the Passwords app, while Save and fill passwords is on. Unofficial",
              more: "Lun talks to the helper Apple made for its Chrome extension, as that extension. Never in private tabs.",
              keys: ["passwords.apple"], words: ["icloud keychain", "apple"]),
        .init(id: "contacts.fill", group: "forms", icon: "person.crop.rectangle",
              title: "Fill in your contact details", detail: "Your card in Contacts under name, email, phone and address boxes",
              more: "A click fills the rest of the form's empty boxes too. Only your own card is read, and macOS asks first.",
              keys: ["contacts.fill"], words: ["autofill", "address", "email", "phone", "name", "contacts", "me card"]),
        // Drawn as a line of Fill in your contact details (Settings'
        // `after`), as upstream has it, so not a row of its own on the page.
        .init(id: "cards.fill", group: "forms", icon: "creditcard",
              title: "Cards and addresses saved in Lun", detail: "Under a checkout's card and address boxes, after Touch ID",
              more: "Cards stay in this Mac's keychain, never synced, and their security code is never kept. Each fill asks for Touch ID or your Mac's password (a yes lasts a minute for that site). Only the card's own boxes get it, on the page or a known payment service's frame such as Stripe's. Never in private tabs. After a payment, Lun offers to save the card you typed.",
              keys: ["cards.fill"], words: ["credit card", "debit card", "payment", "checkout", "autofill", "wallet", "visa", "mastercard", "address", "shipping", "billing"],
              findOnly: true),

        // Privacy
        .init(id: "shield", group: "blocking", icon: "shield.lefthalf.filled",
              title: "Block ads and trackers", detail: "Third parties whose only job is to watch, and YouTube's ads",
              more: "On YouTube, the ads announced in the player's own data are taken out before the video starts. Turn it off for one site in its card: click the tab you're on.",
              keys: ["shield"], words: ["adblock", "ad blocker", "ads", "youtube"]),
        .init(id: "privacy.cookieBanners", group: "blocking", icon: "hand.thumbsdown",
              title: "Refuse cookie banners", detail: "A site's cookie pop-up is answered No and closed, usually before you see it",
              more: "Reject all where the pop-up has it, only what is needed where it doesn't, with DuckDuckGo's autoconsent. Its rules for the pop-ups most sites use come with Lun; nothing is fetched or sent. One it doesn't know, or with no way to say no, stays as it is: ⇧⌘H hides it for good.",
              keys: ["privacy.cookieBanners"], words: ["cookies", "cookie banner", "cookie popup", "consent", "gdpr", "reject", "decline", "autoconsent", "duckduckgo"]),
        .init(id: "sites.keep", group: "blocking", icon: "eye.slash",
              title: "Prevent cross-site tracking", detail: "As in Safari. Private tabs keep it on",
              more: "On, as in Safari, a site you mostly reach from a tracker's link (YouTube from Google, GitHub from a sign-in button) can lose its saved preferences, and in time its sign-in, after a week of browsing without a click or typing on it. Off, sites you rarely open keep their sign-ins, and trackers inside other sites can follow you across them again, as in Chrome.",
              keys: ["sites.keep"], words: ["itp", "cookies", "tracking"]),
        .init(id: "privacy.clickIDs", group: "blocking", icon: "scissors",
              title: "Remove click trackers from links", detail: "gclid, fbclid and the like go before the page loads. Private tabs always",
              more: "The IDs an ad network adds to a link so the site can tell whose click it was. Campaign tags (utm_) stay, as in Safari.",
              keys: ["privacy.clickIDs"], words: ["gclid", "fbclid", "click id", "link tracking", "tracking parameters"]),
        .init(id: "privacy.gpc", group: "blocking", icon: "hand.raised",
              title: "Tell sites not to sell or share your data", detail: "Global Privacy Control, with every request. Private tabs always",
              more: "Sends Sec-GPC: 1, which some laws make a site honour.",
              keys: ["privacy.gpc"], words: ["gpc", "do not sell", "do not track", "dnt", "global privacy control"]),
        .init(id: "privacy.httpsFirst", group: "blocking", icon: "lock",
              title: "Try HTTPS first", detail: "An http:// page loads over HTTPS where the site has it",
              more: "Where it hasn't, the page loads as asked. Local addresses (localhost, .test, .local, IP addresses) are left as they are.",
              keys: ["privacy.httpsFirst"], words: ["https", "https only", "https first", "secure", "upgrade", "http"]),
        .init(id: "notifications.ask", group: "permissions", icon: "bell.badge",
              title: "Let sites ask to send notifications", detail: "Only a site you allow reaches your Mac's notifications",
              keys: ["notifications.ask"], words: ["notifications", "alerts", "push"]),
        .init(id: "privacy.forget", group: "permissions", icon: "arrow.uturn.backward.circle",
              title: "Camera, microphone, location and notifications", detail: "What each site was allowed or refused",
              words: ["permissions", "camera", "microphone", "location", "reset", "forget", "show sites"]),
        .init(id: "clear.history", group: "clear", icon: "clock.arrow.circlepath",
              title: "History", detail: "Every address you have been to",
              more: "Export… saves every page, its title and when you last saw it, as a history file (.json) — the shape Safari's export holds, which File › Import from Another Browser… reads back. One file per profile. Clear… chooses how far back to forget. Also in File › Export › History…. Keep no history writes no page down from then on: not in History, the address field's endings or the tabs Lun archives. Cookies and sign-ins stay, as they never do in a private tab. What is kept already stays until cleared.",
              keys: ["history.keep"],
              words: ["clear history", "export", "save", "backup", "json", "download", "archive",
                      "keep no history", "don't keep history", "no history", "history off", "never remember", "stay signed in"]),
        .init(id: "clear.cookies", group: "clear", icon: "person.crop.circle.badge.xmark",
              title: "Cookies and sign-ins", detail: "Signs you out of every site", words: ["cookies", "sign out"]),
        .init(id: "clear.cache", group: "clear", icon: "internaldrive",
              title: "Cache", detail: "Only what was fetched to draw pages", words: ["clear cache", "empty caches", "cache storage"]),

        // Keyboard & Mouse
        .init(id: "links.peek", group: "links", icon: "eye",
              title: "Peek at a link", detail: "Its page opens in a panel over the one you're reading",
              more: "Escape puts it away; the other button keeps it as a tab.",
              keys: ["links.peek", "links.peekClick"], words: ["preview", "shift click", "peek"]),
        .init(id: "links.peek.stays", group: "links", icon: "eye.slash",
              title: "Peek stays with its tab", detail: "Another tab hides it, with its video and sound paused, and coming back shows it",
              keys: ["links.peek.stays"], words: ["peek", "keep peek", "switch tabs"], parent: "links.peek"),
        .init(id: "links.optionSplit", group: "links", icon: "rectangle.split.2x1",
              title: "⌥-click a link opens it in Split View", detail: "Its page beside the one you're reading, as Open Link in Split View",
              more: "Off, ⌥-click follows the link as a click does. In Safari it downloads the link instead.",
              keys: ["links.optionSplit"], words: ["option click", "alt click", "split", "side by side", "link", "open beside"]),
        .init(id: "split.controls", group: "mouse", icon: "rectangle.split.2x1",
              title: "Controls over a page in Split View", detail: "Under the pointer: move it left or right, take it out of the split, or close it",
              more: "The same as the divider's right-click menu and the Tabs menu, closer to hand.",
              keys: ["split.controls"], words: ["split", "side by side", "move page", "swap", "close page", "separate", "buttons", "controls"]),
        .init(id: "keys.backspaceBack", group: "mouse", icon: "delete.left",
              title: "Backspace goes back", detail: "⌫ goes back a page and ⇧⌫ forward, as older browsers did",
              more: "Only when you aren't typing in a field or editable text, and with no other key held. Off, as in Safari: ⌘[ goes back.",
              keys: ["keys.backspaceBack"], words: ["backspace", "delete key", "back", "previous page", "go back", "history", "keyboard"]),
        // Off, as in Safari, and found rather than drawn: a row of its own
        // would be one past the rows Settings has room for.
        .init(id: "keys.tabLinks", group: "mouse", icon: "arrow.right.to.line",
              title: "Tab highlights each item on a page", detail: "Tab goes to every link too, not only to fields and buttons, as in Safari",
              more: "Off, as in Safari: ⌥Tab goes to each item meanwhile, and with this on it skips the links instead. Buttons and other controls also follow the Mac's System Settings › Keyboard › Keyboard navigation.",
              keys: [Preferences.tabLinksKey], words: ["tab", "tab key", "keyboard navigation", "focus", "links", "highlight", "accessibility", "full keyboard access", "safari", "keyboard"],
              findOnly: true),
        .init(id: "autoscroll", group: "mouse", icon: "arrow.up.and.down.circle",
              title: "Scroll with the middle button", detail: "Click the wheel, then move the mouse to scroll, as on Windows",
              keys: ["autoscroll"], words: ["middle click", "autoscroll", "wheel"]),
        .init(id: "wheel.smooth", group: "mouse", icon: "computermouse",
              title: "Smooth scrolling with a mouse wheel", detail: "Each notch of the wheel glides over a few frames, as in Chrome, instead of jumping",
              more: "A trackpad, and a mouse that scrolls smoothly on its own, are left as they are. With ⌘, ⌃ or ⌥ held a notch goes to the page as it comes, for zooming.",
              keys: ["wheel.smooth"], words: ["smooth scrolling", "mouse wheel", "notch", "logitech", "jumpy", "choppy", "chrome"]),
        .init(id: "pages.bounce", group: "mouse", icon: "arrow.up.and.down",
              title: "Bounce at the top and bottom", detail: "A page stretches a little past its ends and springs back, as in Safari",
              keys: ["pages.bounce"], words: ["elastic", "rubber band", "overscroll", "bounce", "smooth scrolling", "safari"]),
        .init(id: "swipe.history", group: "mouse", icon: "hand.draw",
              title: "Hold a swipe to pick from history", detail: "Keep your fingers down after a swipe back to pick a page",
              more: "Swipe back or forward and keep your fingers down: the pages that way appear, and moving up or down picks one.",
              keys: ["swipe.history"], words: ["gesture", "trackpad", "back"]),
        .init(id: "launcher.on", group: "anywhere", icon: "rectangle.and.text.magnifyingglass",
              title: "Open the address field from any app", detail: "A key of your own raises it over the app you're in, as Spotlight does",
              more: "Return opens what you typed in a new tab of Lun's window in front, or goes to the tab that already has it, and brings Lun forward. Escape, a click outside or the key again puts it away and leaves you where you were. With a window of Lun's in front, the key is left to the page: ⌘L is the field there, unless Also with Lun in front is on.",
              keys: ["launcher.on", "launcher.key", "launcher.inSearch"],
              words: ["spotlight", "launcher", "global", "hotkey", "shortcut", "quick search", "raycast", "alfred", "anywhere",
                      "also with lun in front", "lun focused", "in front", "everywhere"]),
        .init(id: "launcher.key", group: "anywhere", icon: "keyboard",
              title: "Key", detail: "Press it in any app to bring the address field up",
              keys: ["launcher.key"], words: ["hotkey", "global shortcut", "shift command space"], parent: "launcher.on"),
        .init(id: "launcher.little", group: "anywhere", icon: "macwindow",
              title: "Open in a small window", detail: "Return opens the page in a small window over the app you're in, not in Lun's window",
              more: "As links from other apps can (Settings › Browsing): a small window with the page and Open in Lun, to read and close or to keep. A page already open in a tab, picked from the list, still goes to its tab.",
              keys: ["launcher.little"], words: ["little arc", "little window", "small window", "quick look", "option command n"], parent: "launcher.on"),

        // About
        .init(id: "updates.version", group: "updates", icon: "arrow.down.app",
              title: "Updates", detail: "Checked every hour on its own", words: ["version", "update"]),
        .init(id: "updates.auto", group: "updates", icon: "arrow.triangle.2.circlepath",
              title: "Install updates on its own", detail: "Off, Lun tells you and waits for Install",
              keys: [Updater.installKey], words: ["automatic updates"]),
        .init(id: "updates.notice", group: "updates", icon: "arrow.down.circle",
              title: "Show when an update is ready", detail: "\"Update ready\" and Restart at the foot of the column, or a pill by the tabs",
              more: "Only while a new version is waiting. Its × or right-click › Hide puts it away until the next version; Restart is also in the Lun menu.",
              keys: [UpdateNotice.key], words: ["update ready", "restart to update", "update notice", "new version"]),
        .init(id: "about.notes", group: "updates", icon: "sparkles",
              title: "What's new", detail: "Every version's notes, newest first, on lunbrowser.com", words: ["release notes", "changelog"]),
        .init(id: "about.feedback", group: "updates", icon: "envelope",
              title: "Found something wrong?", detail: "Opens a draft with the version already in it", words: ["bug", "feedback", "report"]),
        .init(id: "about.licences", group: "updates", icon: "doc.text",
              title: "Licences", detail: "The open-source code Lun is made from",
              words: ["license", "licence", "open source", "copyright", "acknowledgements", "third party"]),
        // An email field each, never sent without a press (OptIn.swift).
        // Only booleans are kept, never the address.
        .init(id: "news.updates", group: "news", icon: "envelope",
              title: "News by email", detail: "Rare emails: useful new features and big updates, nothing else",
              more: "Your email goes to the site with the word app-settings and which Mac download this is, and through Resend, our email service. Every email has a link to stop them. This Mac remembers only that you joined, never the address.",
              keys: [OptIn.joinedKey],
              words: ["newsletter", "email", "mailing list", "subscribe", "news", "updates by email"], kind: .wide),
        .init(id: "news.iphone", group: "news", icon: "iphone",
              title: "Lun for iPhone beta", detail: "Ask for the iPhone beta, sent to your email",
              more: "Your email goes to the site with the word app-settings, for your beta access and now and then news about the beta. Every email has a link to stop them. This Mac remembers only that you asked, never the address.",
              keys: [OptIn.betaKey],
              words: ["iphone", "ios", "beta", "testflight", "mobile", "phone", "email"], kind: .wide),

        // Agents & Developer
        .init(id: "devtools", group: "developer", icon: "hammer",
              title: "Developer Tools", detail: "Chrome-style developer tools, an optional download beside Web Inspector",
              more: "Web Inspector stays in View › Developer › Web Inspector; Developer Tools takes ⌥⌘I, ⌥⌘J and ⌥⌘C. It is downloaded only when you ask, checked against Lun's own signature before every use, and loaded only when you first open one of its tools. Their scripts run in a world of their own, only on a tab you open them on. Remove deletes every file of it.",
              keys: ["devtools.primary"],
              words: ["devtools", "developer tools", "lighthouse", "audit", "accessibility", "seo", "performance", "recorder",
                      "device toolbar", "responsive", "emulation", "sensors", "geolocation", "mobile",
                      "chrome devtools", "elements", "styles", "console", "network", "sources", "debugger", "breakpoints",
                      "application", "storage", "cookies", "memory", "heap snapshot", "coverage", "css overview", "issues"]),
        .init(id: "developer.local", group: "developer", icon: "chevron.left.forwardslash.chevron.right",
              title: "Developer Mode for local sites", detail: "localhost, 127.0.0.1 and .test pages show their whole address and a bar of tools",
              more: "The bar floats over the page's corner: the whole address, Web Inspector, Reload Ignoring Cache, and the cache turned off for the site's reloads. Any site can be put in Developer Mode or taken out of it from its site card or with ⇧⌥⌘I, and is remembered. Off, only the sites you turn on show it.",
              keys: [DevMode.localKey, DevMode.sitesKey],
              words: ["developer mode", "dev mode", "localhost", "local", "127.0.0.1", "dev server", "full url", "full address",
                      "cache", "disable cache", "hard reload", "inspector", "devtools", "web developer"]),
        .init(id: "bench", group: "developer", icon: "terminal",
              title: "Let a script drive Lun", detail: "A local socket for testing; its tabs never take over",
              more: "Its tabs open beside yours with a flask on them. See ./bench.",
              keys: ["bench"], words: ["automation", "script", "developer"]),
        .init(id: "sites.scripts", group: "developer", icon: "curlybraces",
              title: "Run your own page scripts", detail: "JavaScript files in your Scripts folder that say where they run",
              more: "Off by default. Put .js files with a // @match header in Application Support/Lun/Scripts, as for Tampermonkey or Violentmonkey; @exclude, @run-at, @noframes and @inject-into page are read too. Each runs in a world of its own unless it asks for the page's, never in private tabs, an agent's tab or Lun's own pages.",
              keys: ["sites.scripts"], words: ["userscript", "user script", "user scripts", "greasemonkey", "tampermonkey", "violentmonkey", "javascript", "js", "script", "scripts", "match", "inject", "custom script", "page scripts"]),
        .init(id: "agents", group: "agents", icon: "cursorarrow.rays",
              title: "Let coding agents use Lun", detail: "Claude Code, Codex, Cursor and other agents can ask to use tabs of their own",
              more: "The first time one connects, the window asks you. Allow is remembered for Claude Code and OpenCode, checked by their makers' signatures, for 30 days at most and 7 after the last use, never with your tabs; forget it here. Any other agent is asked each time. Its tabs are listed on its row at the column's foot, or behind its pill in the tab strip or its mark in a column of icons: each with cookies and storage of its own that go when it disconnects, or kept in a profile it names, listed and deleted here, or signed in as you when it asks, left under Done until you close them. Click one to watch it in your window; take it over to sign in for it, and hand it back. When it needs you, Lun's Dock icon counts it and, if you are away, a silent notification says so. Its row, with Stop for that agent, stays for as long as it is connected, quiet while it is idle; File › Stop Agent stops it too. Stop disconnects it; an agent you allowed stays allowed. Your tabs it can read only if you tick “Let it see my open tabs”, and never uses; to show it something on a page, right-click it and choose Send to the agent. It never sees your passwords, card numbers, one-time codes, cookies, private tabs or Settings, and can't download or choose files unless you pick a folder for it in the question: then downloads in its own tabs are saved there, and it may attach files from there, nothing outside it. It connects through a file on this Mac only, never the network. Turned on, each app is listed below once: a line to copy for the ones you set up yourself, or Add for an app that adds Lun after asking you.",
              keys: ["agents"],
              words: ["agent", "ai", "claude", "claude code", "codex", "chatgpt", "opencode", "claude desktop", "cursor",
                      "vs code", "vscode", "gemini", "mcp", "mcp server", "connect", "automation", "computer use", "developer"]),

        // Moved to a menu, or always on: only the find field says so.
        .init(id: "autocorrect", group: "pages", icon: "textformat.abc.dottedunderline",
              title: "Correct spelling as you type", detail: "Now in Edit › Spelling and Grammar, as in Safari",
              keys: ["autocorrect"], words: ["autocorrect", "spelling", "spell"], findOnly: true),
        .init(id: "inlinePredictions", group: "pages", icon: "text.cursor",
              title: "Show inline predictions", detail: "The grey rest of a word as you type; in Edit › Spelling and Grammar",
              keys: ["inlinePredictions"], words: ["inline", "predictions", "predictive text", "suggestions", "completion", "autocomplete", "autocorrect", "spelling"], findOnly: true),
        .init(id: "note.split", group: "window", icon: "rectangle.split.2x1",
              title: "Split View", detail: "Always there: ⌥-click a tab, drag a tab onto a page, or press ⌥⌘N",
              keys: ["splitView"], words: ["split", "side by side"], kind: .note, findOnly: true),
        .init(id: "note.groups", group: "newtabs", icon: "folder",
              title: "Tab groups", detail: "Always there: right-click a tab › Move to › New Group",
              keys: ["tabs.groups"], words: ["groups", "folders"], kind: .note, findOnly: true),
        .init(id: "note.panel", group: "links", icon: "sidebar.right",
              title: "Websites in the side panel", detail: "Always there: View › Side Panel, with the last five you put there, or right-click a tab",
              keys: ["panel.sites"], words: ["side panel", "claude", "chatgpt"], kind: .note, findOnly: true),
        .init(id: "note.translate", group: "pages", icon: "translate",
              title: "Translate pages on this Mac", detail: "Always there: right-click a page › Translate Page",
              keys: ["translate.pages"], words: ["translate", "language"], kind: .note, findOnly: true),
        .init(id: "extensions.sites", group: "extensions", icon: "globe",
              title: "Where an extension runs", detail: "Each extension's Runs on: all sites, sites you name, or on click",
              more: "Fewer sites means less memory on the rest. Right-click an extension's button to run it on the site you're on.",
              keys: ["extensions.sites"],
              words: ["site access", "sites", "permissions", "host", "on click", "activetab", "memory", "extension"],
              kind: .note, findOnly: true),
        .init(id: "extensions.safariApps", group: "extensions", icon: "safari",
              title: "From Safari apps", detail: "Off unless you turn it on, at the foot of Settings › Extensions",
              more: "Lists the Safari extensions that came inside apps in Applications, to add as unpacked extensions. Only their JavaScript runs: native messaging and content blockers don't work.",
              keys: [SafariApps.key],
              words: ["safari", "safari extension", "app extension", "appex", "mac app"],
              kind: .note, findOnly: true),
        .init(id: "note.awake", group: "memory", icon: "sun.max",
              title: "Keep selected sites awake", detail: "Always there: Keep This Site Awake, on the site's card",
              keys: ["tabs.keepAwake"], words: ["awake", "sleep"], kind: .note, findOnly: true),
        .init(id: "note.sitesearch", group: "search", icon: "arrow.right.to.line.compact",
              title: "Search a site from the address field", detail: "Always there: type red, then Tab, and search Reddit",
              keys: ["search.sites"], words: ["tab to search", "site search"], kind: .note, findOnly: true),
        .init(id: "note.spaceGradient", group: "spaces", icon: "paintpalette",
              title: "A space's colour or gradient", detail: "Always there with Spaces: the space's menu › Colour…, one colour or a gradient",
              keys: ["spaces.gradient"], words: ["gradient", "theme", "colour", "color", "tint", "grain", "arc"], kind: .note, findOnly: true),
        .init(id: "note.spaceStrength", group: "spaces", icon: "dial.medium",
              title: "How strongly a space's colour shows", detail: "Always there with Spaces: the space's menu › Colour… › Strength, faint to full",
              keys: ["spaces.strength"], words: ["strength", "dial", "intensity", "saturation", "stronger", "subtle", "rich", "vivid", "eleven", "theme", "arc"],
              kind: .note, findOnly: true),
        .init(id: "note.spaceOwnColour", group: "spaces", icon: "eyedropper",
              title: "Any colour for a space", detail: "Always there with Spaces: the space's menu › Colour…, the colour well after the swatches",
              keys: ["spaces.ownColour"], words: ["custom colour", "custom color", "own colour", "any colour", "any color", "colour picker",
                                                  "color picker", "colour well", "color well", "hex", "theme", "tint"],
              kind: .note, findOnly: true),
        .init(id: "note.spaceGrain", group: "spaces", icon: "circle.dotted",
              title: "Grain on a space's colour", detail: "Always there with Spaces: the space's menu › Colour… › Grain, fine to coarse",
              keys: ["spaces.grain"], words: ["grain", "noise", "texture", "film", "grainy", "coarse", "theme", "arc"],
              kind: .note, findOnly: true),
        .init(id: "note.spaceAppearance", group: "spaces", icon: "circle.lefthalf.filled",
              title: "A light or dark space", detail: "Always there with Spaces: the space's menu › Colour…, Auto, Light or Dark",
              keys: ["spaces.appearance"], words: ["light", "dark", "dark mode", "light mode", "appearance", "auto", "theme", "space", "arc"],
              kind: .note, findOnly: true),
        .init(id: "note.sharedpins", group: "pins", icon: "pin",
              title: "Pins in every space", detail: "With Spaces: a pin's menu › Keep in Every Space, or Add to Favorites with Favorites on",
              keys: ["pins.shared"], words: ["favorites", "shared pins"], kind: .note, findOnly: true),
        .init(id: "note.pinback", group: "pins", icon: "arrow.uturn.backward",
              title: "A pin's number again goes back", detail: "Always there: press a pin's ⌘ number again to go back",
              keys: ["pins.numberBack"], words: ["cmd 1", "toggle"], kind: .note, findOnly: true),
        .init(id: "note.switcher", group: "mouse", icon: "rectangle.stack",
              title: "Keys in the tab switcher", detail: "Always there: ⌃W, ⌃R, ⌃M and ⌃O while ⌃Tab is up",
              keys: ["switcher.keys"], words: ["ctrl tab", "switcher"], kind: .note, findOnly: true),
        // The click is said as it is chosen (Settings.detail).
        .init(id: "note.peek", group: "links", icon: "eye",
              title: "Peek at a link", detail: "Always there: Shift-click it",
              words: ["peek", "preview", "shift click"], kind: .note, findOnly: true),
        .init(id: "note.links", group: "links", icon: "link",
              title: "Show where links go", detail: "Always there: a link's address at the bottom of the page",
              keys: ["links.show"], words: ["status bar", "hover"], kind: .note, findOnly: true),
        .init(id: "note.flick", group: "video", icon: "hand.raised.fingers.spread",
              title: "Flick the floating video to a corner", detail: "Always there: two fingers send it to the corner they point at",
              keys: ["float.flicks"], words: ["flick", "corner"], kind: .note, findOnly: true),
        // What Lun fixed on, or left on, with no switch (RetiredSettings):
        // asked for by name, they were found nowhere. No keys: those are put
        // aside or written at launch, and a row that names one is a setting.
        .init(id: "note.optionLink", group: "links", icon: "rectangle.split.2x1",
              title: "Open a link in Split View", detail: "Always there: ⌥-click a link, and its page opens beside the one you're reading",
              words: ["split", "side by side", "option click", "alt click", "open beside"], kind: .note, findOnly: true),
        .init(id: "note.rename", group: "tabbar", icon: "pencil",
              title: "Rename a tab", detail: "Always there: double-click a tab, or click the one you're on, and type",
              words: ["rename", "name", "title", "double click"], kind: .note, findOnly: true),
        .init(id: "note.sleep", group: "memory", icon: "moon.zzz",
              title: "Tabs sleep when left alone", detail: "Always there: after half an hour away, sooner with memory short, until you're back",
              more: "A resting tab lets its page go and comes back where you left it. Pins, sound, calls, downloads and anything typed keep one awake.",
              words: ["memory", "ram", "suspend", "discard", "hibernate", "unload"], kind: .note, findOnly: true),
        .init(id: "note.float", group: "video", icon: "pip.exit",
              title: "A video floats when you leave its tab", detail: "Always there: it comes out as it plays, and goes back when you return",
              more: "⇧⌘P still floats one by hand.",
              words: ["pip", "picture in picture", "floating", "mini player", "pop out"], kind: .note, findOnly: true),
        .init(id: "note.topSuggestion", group: "search", icon: "return",
              title: "Return takes the top suggestion", detail: "Always there: the place on top as you type. ↑ first, and Return searches instead",
              more: "An address typed out still goes where it says.",
              words: ["enter", "return", "first suggestion", "top hit", "autocomplete", "command bar"], kind: .note, findOnly: true),
        .init(id: "note.closeBack", group: "closing", icon: "arrow.uturn.backward",
              title: "Closing a tab goes back to the one before", detail: "Always there: to the tab you were on last, not the one beside it",
              more: "As ⌃Tab would take you. With two pages up together, the other one comes first.",
              words: ["close", "previous tab", "last tab", "neighbour"], kind: .note, findOnly: true),
    ] as [SettingsItem]).filter(offered)

    /// Rows for a feature this Mac's WebKit doesn't have aren't listed at
    /// all, on the page or in the find field (see Privacy.swift).
    private static func offered(_ item: SettingsItem) -> Bool {
        // Taken out of Settings: fixed at what it did by default.
        if RetiredSettings.rows.contains(item.id) { return false }
        switch item.id {
        case "privacy.clickIDs": return ClickIDs.possible
        case "privacy.gpc": return PrivacySignal.possible
        case "privacy.httpsFirst": return HTTPSFirst.possible
        // Both come with the signed feed (Updater), which Lun doesn't have yet.
        case "updates.version", "updates.auto", "updates.notice", "devtools": return Updater.available || Store.testing
        case "news.updates", "news.iphone": return OptIn.on
        default: return true
        }
    }

    static func item(_ id: String) -> SettingsItem? { items.first { $0.id == id } }

    // MARK: - finding

    /// The rows whose words match what was typed, in the order of the
    /// sections. Every word typed has to be found somewhere in the row; a
    /// single letter, at the start of one of its words (a lone "d" was in
    /// 175 of the rows, every one of them drawn at the first key).
    static func find(_ typed: String) -> [SettingsItem] {
        let words = typed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let bytes = words.map { Array($0.utf8) }
        return sought
            .filter { row in
                zip(words, bytes).allSatisfy { word, bytes in
                    word.count == 1 ? row.starts.contains(word.first!) : Self.holds(row.hay, bytes)
                }
            }
            .map(\.item)
    }

    /// Whether the row's words hold the typed ones, byte for byte: both are
    /// lowercased the same way, and String's own search, Unicode-aware,
    /// cost a millisecond a key over the index.
    private static func holds(_ hay: [UInt8], _ word: [UInt8]) -> Bool {
        hay.withUnsafeBytes { hay in
            word.withUnsafeBytes { word in
                memmem(hay.baseAddress, hay.count, word.baseAddress, word.count) != nil
            }
        }
    }

    /// Each row's words, lowercased, and the letters its words start with,
    /// worked out once and in the order of the sections, rather than again
    /// for every row at every key typed (idea 1333).
    private static let sought: [(item: SettingsItem, hay: [UInt8], starts: Set<Character>)] = {
        let order = SettingsPanel.Page.allCases
        let groupIndex = Dictionary(groups.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pageOf = Dictionary(groups.map { ($0.id, $0.page) }, uniquingKeysWith: { first, _ in first })
        return items
            .map { item -> (item: SettingsItem, hay: String, starts: Set<Character>, rank: (Int, Int)) in
                let page = pageOf[item.group] ?? .general
                let hay = ([item.title, item.detail, item.more ?? "", group(item.group)?.title ?? "", page.title]
                    + item.words + item.keys).joined(separator: " ").lowercased()
                let starts = Set(hay.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first))
                return (item, hay, starts, (order.firstIndex(of: page) ?? 0, groupIndex[item.group] ?? 0))
            }
            // Stable: rows of one group keep the order they are written in.
            .enumerated()
            .sorted { ($0.element.rank.0, $0.element.rank.1, $0.offset) < ($1.element.rank.0, $1.element.rank.1, $1.offset) }
            .map { ($0.element.item, Array($0.element.hay.utf8), $0.element.starts) }
    }()

    /// Whether a dependent row means anything as things are set now. Its
    /// section hides it otherwise; the find field shows it dimmed.
    /// `prefs`: as the window Settings is open in has its tabs.
    @MainActor static func applies(_ item: SettingsItem, _ prefs: TabLayout) -> Bool {
        switch item.id {
        // Shown while on whatever the look, so it can always be turned off.
        case "pages.dusk": return prefs.look != .light || prefs.darkensPages
        case "inspector.dark": return prefs.look != .dark
        case "sidebar.roomy", "sidebar.player", "sidebar.doorsUp", "sidebar.foldButton", "sidebar.narrowIcons",
             "pins.colour": return prefs.sidebar && !prefs.sideIcons
        case "sidebar.hides", "sidebar.slides", "pins.list", "sidebar.newTabRow": return prefs.sidebar
        case "layout.cardsFullScreen": return prefs.sidebar && prefs.cards
        // The address has the row under the tabs to itself (AddressRow).
        case "address.width": return false
        case "address.place": return prefs.addressLine && prefs.sidebar
        case "tabs.clickKeepsName": return prefs.addressLine && !prefs.iconColumn && !prefs.tabClickRenames
        // A click that edits nothing, or edits the name, has no card to leave out.
        case "tabs.clickAddressOnly": return prefs.iconColumn || !(prefs.tabClickRenames || prefs.tabClickKeepsName && prefs.addressLine)
        case "tabs.clickRenames": return !prefs.iconColumn
        case "tabs.liquid": return LiquidTab.available && !(prefs.sidebar && prefs.sideIcons)
        case "window.glass.style": return prefs.glass && GlassStyle.liquidAvailable
        // With spaces on they are in the space's Colour…, beside its colour.
        case "window.glass.clear", "window.glass.grain": return prefs.glass && !prefs.usesSpaces
        case "pins.folders": return prefs.sidebar && prefs.listsPins
        case "pins.folderPeek": return prefs.sidebar && prefs.listsPins && prefs.pinFolders
        case "sidebar.foldIcons": return prefs.sidebar && !prefs.sideHides
        case "bookmarks.side": return prefs.sidebar && prefs.bookmarksBar
        // Icons only: on the bar above the page or in the column alike.
        case "bookmarks.iconsOnly": return prefs.bookmarksBar
        case "bookmarks.newTabOnly": return prefs.bookmarksBar && !prefs.sideBookmarks
        case "passwords.fill.prove": return prefs.fillsPasswords
        case "toolbar.left", "tabs.compact": return !prefs.sidebar
        case "profiles.oneWindow": return Profiles.shared.several
        case "spaces.links", "links.ask", "spaces.buttons": return prefs.usesSpaces
        case "tabs.frontBeside": return prefs.newTabPlace == .next
        case "newtab.arc": return prefs.floatingNewTab
        case "links.peek.stays": return prefs.peeksLinks || prefs.pinsPeek
        case "launcher.key": return prefs.launcher
        case "pages.capture.copyOnly": return prefs.capturesPages
        default: return true
        }
    }

    /// What a dimmed dependent row says instead of its own line.
    static func needs(_ item: SettingsItem) -> String {
        switch item.id {
        case "pages.dusk": return "Only while Lun isn't set to Light"
        case "inspector.dark": return "Only while Lun isn't set to Dark"
        case "toolbar.left", "tabs.compact", "address.width": return "Only with the tabs across the top"
        case "sidebar.roomy", "sidebar.doorsUp", "sidebar.foldButton", "sidebar.narrowIcons": return "Only with titles in the column"
        case "tabs.liquid": return LiquidTab.available ? "Only with titles in the column, or the tabs across the top" : "Liquid Glass needs macOS 26"
        case "window.glass.style": return GlassStyle.liquidAvailable ? "Only with Glass on" : "Liquid Glass needs macOS 26"
        case "window.glass.clear", "window.glass.grain": return "With spaces on, under This space's colour"
        case "sidebar.foldIcons": return "Only with the column down a side and not hidden until the edge"
        case "tabs.clickKeepsName": return "Only with the address bar always shown, titles in the column or tabs across the top, and Double click to rename off"
        case "tabs.clickAddressOnly": return "Has no effect while Double click to rename or Clicking the tab you're on keeps its name is on"
        case "tabs.clickRenames": return "Only with titles in the column or tabs across the top"
        case "profiles.oneWindow": return "Only with more than one profile"
        case "spaces.links", "links.ask", "spaces.buttons": return "Only with Spaces on"
        case "sidebar.player": return "Only with titles in the sidebar"
        case "tabs.frontBeside": return "Only with New tab position on After current"
        case "newtab.arc": return "Only with the new tab in a floating field"
        case "links.peek.stays": return "Only when links or pins open peeks"
        case "launcher.key": return "Only with the address field from any app on"
        case "bookmarks.side": return "Only with the bookmarks bar shown and the tabs down a side"
        case "pins.folderPeek": return "Only with the tabs down a side"
        default: return "Only with the tabs down a side"
        }
    }
}

// MARK: - merged controls

/// Tabs: across the top, a column down either side, or that column as
/// icons only. Reads and writes `sidebar` and `sidebar.position`, as the
/// two switches did, and `sidebar.icons`. Icons only keeps the side the
/// column was on.
enum TabsLayout: String, CaseIterable, Identifiable {
    case top, left, right, icons
    var id: String { rawValue }
    var title: String {
        switch self {
        case .top: return "Top"
        case .left: return "Left"
        case .right: return "Right"
        case .icons: return "Icons only"
        }
    }
}

extension TabsLayout {
    /// Settings' choices: Left, Right or Top. Icons only stays for whoever
    /// has it, until they choose another.
    static func offered(keeping chosen: TabsLayout) -> [TabsLayout] {
        [.left, .right, .top] + (chosen == .icons ? [.icons] : [])
    }
}

/// The bookmarks bar: off, above the page, or at the top of the sidebar.
/// Reads and writes `bookmarks.bar` and `bookmarks.side`, as the two
/// switches did. The sidebar is only a choice with the tabs down a side.
enum BookmarksPlace: String, CaseIterable, Identifiable {
    case off, above, side
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .above: return "Above the page"
        case .side: return "In the column"
        }
    }
    static func choices(sidebar: Bool) -> [BookmarksPlace] { sidebar ? allCases : [.off, .above] }
}

/// Save downloads to: the folder, or Ask each time, with another folder
/// picked from the same menu. `downloads` and `downloads.ask`.
enum DownloadsSaving: Hashable {
    case folder, ask, other

    @MainActor static func of(_ prefs: Preferences) -> DownloadsSaving { prefs.asksWhereToSave ? .ask : .folder }

    /// Another folder is asked for first; cancelled, nothing changes.
    @MainActor func apply(to prefs: Preferences, choosing: () -> Bool) {
        switch self {
        case .folder: prefs.asksWhereToSave = false
        case .ask: prefs.asksWhereToSave = true
        case .other: if choosing() { prefs.asksWhereToSave = false }
        }
    }
}

/// The address bar: hidden, in the column, or above the page. Reads and
/// writes `address.shown` and `address.place`, as the two switches did, so
/// whatever they held is the same choice here. With the tabs across the
/// top there is no column: shown, it is above the page.
enum AddressBar: String, CaseIterable, Identifiable {
    case hidden, column, above
    var id: String { rawValue }
    var title: String {
        switch self {
        case .hidden: return "Hidden"
        case .column: return "In the column"
        case .above: return "Above the page"
        }
    }
    static func choices(sidebar: Bool) -> [AddressBar] { sidebar ? allCases : [.hidden, .above] }
}

/// Sleep tabs: Never, or how soon. `tabs.sleep` and `tabs.sleep.pace`.
enum SleepChoice: String, CaseIterable, Identifiable {
    case never, later, normal, sooner
    var id: String { rawValue }
    var title: String { self == .never ? "Never" : pace!.title }
    var pace: SleepPace? { SleepPace(rawValue: rawValue) }
    var detail: String {
        guard let pace else { return "Every tab keeps its page, however long you leave it." }
        return pace.detail.replacingOccurrences(of: ".", with: "") + ", a tab rests and wakes when you go back to it."
    }
}

/// Float the video on its own: `float.leave` and `float.away`.
enum FloatOwn: String, CaseIterable, Identifiable {
    case never, tabs, tabsOrApps
    var id: String { rawValue }
    var title: String {
        switch self {
        case .never: return "Never"
        case .tabs: return "Switching tabs"
        case .tabsOrApps: return "Tabs or apps"
        }
    }
}

/// Auto-play, as Safari's three. `media.sound` and `media.click`.
enum AutoplayChoice: String, CaseIterable, Identifiable {
    case all, muted, never
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Allow All Auto-Play"
        case .muted: return "Stop Media with Sound"
        case .never: return "Never Auto-Play"
        }
    }
}

/// Peek at a link: Off, or the click that does it. `links.peek` and
/// `links.peekClick`.
enum PeekChoice: String, CaseIterable, Identifiable {
    case off, shift, optionShift, optionCommand
    var id: String { rawValue }
    var title: String { self == .off ? "Off" : click!.title }
    var click: PeekClick? { PeekClick(rawValue: rawValue) }
}

extension Preferences {
    /// Every window's, and the default's: Settings shows its own window's
    /// (TabLayout.tabsLayout) and sets them all.
    var tabsLayout: TabsLayout {
        get { defaultLayout.tabsLayout }
        set {
            switch newValue {
            case .top:
                defaultSidebar = false
            case .icons:
                sideIcons = true
                defaultSidebar = true
            case .left, .right:
                sidePosition = newValue == .right ? .right : .left
                sideIcons = false
                defaultSidebar = true
            }
        }
    }

    var addressBar: AddressBar {
        get { defaultLayout.addressBar }
        set {
            switch newValue {
            case .hidden:
                addressLine = false
            case .column:
                addressPlace = .side
                addressLine = true
            case .above:
                if defaultSidebar { addressPlace = .page }
                addressLine = true
            }
        }
    }

    /// With the tabs across the top there is no sidebar to put it in, so a
    /// bar kept for the sidebar shows above the page, and reads so.
    var bookmarksPlace: BookmarksPlace {
        get { defaultLayout.bookmarksPlace }
        set {
            switch newValue {
            case .off:
                bookmarksBar = false
            case .above:
                bookmarksInSidebar = false
                bookmarksBar = true
            case .side:
                bookmarksInSidebar = true
                bookmarksBar = true
            }
        }
    }

    var sleepChoice: SleepChoice {
        get { sleepsTabs ? (SleepChoice(rawValue: sleepPace.rawValue) ?? .normal) : .never }
        set {
            if let pace = newValue.pace { sleepPace = pace; sleepsTabs = true } else { sleepsTabs = false }
        }
    }

    /// Away alone (never seen from the switches, but possible) reads as the
    /// nearest choice that includes it.
    var floatOwn: FloatOwn {
        get { floatsAway ? .tabsOrApps : (floatsOnLeave ? .tabs : .never) }
        set {
            floatsOnLeave = newValue != .never
            floatsAway = newValue == .tabsOrApps
        }
    }

    /// Save and fill passwords: one switch over Offer to save and Fill in
    /// sign-ins. On while either is, so what each held stays as it was
    /// until the switch is moved; moved, it sets both.
    var savesAndFillsPasswords: Bool {
        get { savesPasswords || fillsPasswords }
        set { savesPasswords = newValue; fillsPasswords = newValue }
    }

    var pinsKeepSite: Bool {
        get { pinsGoHome || pinsPeek }
        set { pinsGoHome = newValue; pinsPeek = newValue }
    }

    /// Both on (never from Settings, but possible) reads as Never.
    var autoplay: AutoplayChoice {
        get { waitsForPlay ? .never : (playsSound ? .all : .muted) }
        set {
            waitsForPlay = newValue == .never
            playsSound = newValue == .all
        }
    }

    var peekChoice: PeekChoice {
        get { peeksLinks ? (PeekChoice(rawValue: peekClick.rawValue) ?? .shift) : .off }
        set {
            if let click = newValue.click { peekClick = click; peeksLinks = true } else { peeksLinks = false }
        }
    }

    /// Set Up Like Arc: what it turns on, and what was there before, so
    /// Undo can put it back.
    struct ArcSetup {
        /// The three keys the tabs' layout is made of, so Undo puts back
        /// the side and icons a top layout kept underneath.
        var side: (shown: Bool, icons: Bool, position: SidebarPosition)
        var spaces: Bool
        var rows: Bool
        /// Favorites, added after 0.1.5: kept apart from the rows, as
        /// someone may have had either before.
        var favorites: Bool
        var keep: (home: Bool, peek: Bool)
        var floating: Bool
        /// Arc's habits, added after 1.0.7: tabs that close themselves,
        /// the video that floats out, swipe back closing a link's tab, and
        /// peek. Kept key by key, so Undo puts back the exact choice.
        var life: TabLife
        var float: (leave: Bool, away: Bool)
        var swipeCloses: Bool
        var peek: (on: Bool, click: PeekClick)
        /// Air Traffic Control: links sent to their space by its rules.
        var links: Bool
    }

    var arcSnapshot: ArcSetup {
        ArcSetup(side: (defaultSidebar, sideIcons, sidePosition), spaces: usesSpaces, rows: listsPins, favorites: favorites, keep: (pinsGoHome, pinsPeek), floating: floatingNewTab,
                 life: tabLife, float: (floatsOnLeave, floatsAway), swipeCloses: swipeBackCloses, peek: (peeksLinks, peekClick),
                 links: sendsLinksToSpaces)
    }

    /// Any duration, float or click someone chose counts: Set Up only
    /// turns on what is off, with Arc's own (12 hours, on leaving a tab,
    /// Shift-click), and leaves a choice already made alone.
    var looksLikeArc: Bool {
        tabsLayout == .left && usesSpaces && listsPins && favorites && pinsGoHome && pinsPeek && floatingNewTab
            && tabLife != .never && floatOwn != .never && swipeBackCloses && peeksLinks && sendsLinksToSpaces
    }

    /// Turns Arc's way on and says what changed.
    @discardableResult
    func setUpLikeArc() -> [String] {
        var changed: [String] = []
        if tabsLayout != .left { tabsLayout = .left; changed.append("tabs on the left") }
        if !usesSpaces { usesSpaces = true; changed.append("Spaces") }
        if !listsPins { listsPins = true; changed.append("pinned rows") }
        if !favorites { favorites = true; changed.append("Favorites") }
        if !(pinsGoHome && pinsPeek) { pinsKeepSite = true; changed.append("pins keep their site") }
        if !floatingNewTab { floatingNewTab = true; changed.append("the floating new tab") }
        if tabLife == .never { tabLife = .halfDay; changed.append("tabs close after 12 hours") }
        if floatOwn == .never { floatOwn = .tabs; changed.append("the video floats on its own") }
        if !swipeBackCloses { swipeBackCloses = true; changed.append("swipe back closes a link's tab") }
        if !peeksLinks { peekChoice = .shift; changed.append("Shift-click peeks at a link") }
        // Rules of its own are yours to make; with none it sends nothing,
        // until a moved tab offers one or Everything else is chosen.
        if !sendsLinksToSpaces { sendsLinksToSpaces = true; changed.append("links sent to their space") }
        return changed
    }

    /// Only what differs is written back, so a key Set Up never touched
    /// stays as unwritten as it was.
    func restore(_ before: ArcSetup) {
        if sidePosition != before.side.position { sidePosition = before.side.position }
        if sideIcons != before.side.icons { sideIcons = before.side.icons }
        if defaultSidebar != before.side.shown { defaultSidebar = before.side.shown }
        if usesSpaces != before.spaces { usesSpaces = before.spaces }
        if listsPins != before.rows { listsPins = before.rows }
        if favorites != before.favorites { favorites = before.favorites }
        if pinsGoHome != before.keep.home { pinsGoHome = before.keep.home }
        if pinsPeek != before.keep.peek { pinsPeek = before.keep.peek }
        if floatingNewTab != before.floating { floatingNewTab = before.floating }
        if tabLife != before.life { tabLife = before.life }
        if floatsOnLeave != before.float.leave { floatsOnLeave = before.float.leave }
        if floatsAway != before.float.away { floatsAway = before.float.away }
        if swipeBackCloses != before.swipeCloses { swipeBackCloses = before.swipeCloses }
        if peekClick != before.peek.click { peekClick = before.peek.click }
        if peeksLinks != before.peek.on { peeksLinks = before.peek.on }
        if sendsLinksToSpaces != before.links { sendsLinksToSpaces = before.links }
    }

}

/// Set Up Like Arc, wherever it is offered (Settings, the welcome, after
/// Arc's spaces are brought over): what was there before it, for one Undo
/// shared by all three.
@MainActor
final class LikeArc: ObservableObject {
    static let shared = LikeArc()
    @Published private(set) var before: Preferences.ArcSetup?

    /// Sets it up, keeps what was there, and says what changed.
    @discardableResult
    func setUp(_ prefs: Preferences) -> [String] {
        let was = prefs.arcSnapshot
        let changed = prefs.setUpLikeArc()
        if !changed.isEmpty { before = was }
        return changed
    }

    func undo(_ prefs: Preferences) {
        guard let before else { return }
        prefs.restore(before)
        self.before = nil
    }

    /// Undo is there while it is still set up like Arc: changed by hand
    /// since, there is nothing to undo.
    func undoable(_ prefs: Preferences) -> Bool { before != nil && prefs.looksLikeArc }

    static func said(_ changed: [String]) -> String {
        changed.isEmpty ? "Already set up like Arc" : "Turned on: " + changed.joined(separator: ", ")
    }
}

// MARK: - for the bench

extension SettingsIndex {
    /// The merged controls as Settings shows them, and the switches whose
    /// defaults changed: what Tests/settings_layout.py reads back.
    @MainActor static func values(_ prefs: Preferences) -> [String: Any] {
        [
            "glyph": prefs.glyph.rawValue,
            "app.icon": prefs.appIcon.rawValue,
            "tabs.layout": prefs.tabsLayout.rawValue,
            "tabs.sleep": prefs.sleepChoice.rawValue,
            "bookmarks.bar": prefs.bookmarksPlace.rawValue,
            "address.bar": prefs.addressBar.rawValue,
            "float.own": prefs.floatOwn.rawValue,
            "pins.keep": prefs.pinsKeepSite,
            "pins.home": prefs.pinsGoHome,
            "pins.peek": prefs.pinsPeek,
            "pins.linksNewTab": prefs.pinLinksOpenTabs,
            "keys.backspaceBack": prefs.backspaceGoesBack,
            "tabs.newEveryTime": prefs.newTabEveryTime,
            "keys.tabLinks": prefs.tabHighlightsLinks,
            TabKeyPins.key: prefs.tabKeyPins.rawValue,
            "media.keepKeys": prefs.keepsMediaKeys,
            "links.peek": prefs.peekChoice.rawValue,
            "media.click": prefs.autoplay.rawValue,
            "pages.120": prefs.fastPages.rawValue,
            "swipe.history": prefs.holdsHistory,
            "tabs.address": prefs.showsAddress,
            "links.show": prefs.showsLinks,
            "float.flicks": prefs.floatFlicks,
            "arc": prefs.looksLikeArc,
            "profiles.oneWindow": prefs.profilesInOneWindow,
            "tabs.mirror": prefs.mirrorsTabs,
            "sidebar.slides": prefs.slidesColumn,
            "sites.scripts": prefs.userScripts,
            "always": [
                "splitView": prefs.splitView, "tabs.groups": prefs.usesTabGroups,
                "panel.sites": prefs.sitesInPanel, "translate": PageTranslator.enabled,
                "tabs.keepAwake": prefs.keepsSitesAwake, "search.sites": prefs.searchesSites,
                "pins.shared": prefs.sharesPins, "pins.numberBack": prefs.pinNumberGoesBack,
                "switcher.keys": prefs.switcherKeys,
            ],
        ]
    }

    /// A merged control moved as Settings moves it. False for an id or a
    /// value it doesn't know.
    @MainActor static func apply(_ id: String, _ value: Any, to prefs: Preferences) -> Bool {
        switch id {
        case "tabs.layout":
            guard let layout = (value as? String).flatMap(TabsLayout.init) else { return false }
            prefs.tabsLayout = layout
        case "tabs.sleep":
            guard let choice = (value as? String).flatMap(SleepChoice.init) else { return false }
            prefs.sleepChoice = choice
        case "bookmarks.bar":
            guard let place = (value as? String).flatMap(BookmarksPlace.init) else { return false }
            prefs.bookmarksPlace = place
        case "address.bar":
            guard let bar = (value as? String).flatMap(AddressBar.init) else { return false }
            prefs.addressBar = bar
        case "float.own":
            guard let choice = (value as? String).flatMap(FloatOwn.init) else { return false }
            prefs.floatOwn = choice
        case "pins.keep":
            guard let on = value as? Bool else { return false }
            prefs.pinsKeepSite = on
        case "tabs.mirror":
            guard let on = value as? Bool else { return false }
            prefs.mirrorsTabs = on
        case "pins.folders":
            guard let on = value as? Bool else { return false }
            prefs.pinFolders = on
        case "pins.linksNewTab":
            guard let on = value as? Bool else { return false }
            prefs.pinLinksOpenTabs = on
        case "keys.backspaceBack":
            guard let on = value as? Bool else { return false }
            prefs.backspaceGoesBack = on
        case "tabs.newEveryTime":
            guard let on = value as? Bool else { return false }
            prefs.newTabEveryTime = on
        case "keys.tabLinks":
            guard let on = value as? Bool else { return false }
            prefs.tabHighlightsLinks = on
        case TabKeyPins.key:
            guard let pins = (value as? String).flatMap(TabKeyPins.init) else { return false }
            prefs.tabKeyPins = pins
        case "media.keepKeys":
            guard let on = value as? Bool else { return false }
            prefs.keepsMediaKeys = on
        case "sidebar.slides":
            guard let on = value as? Bool else { return false }
            prefs.slidesColumn = on
        case "sites.scripts":
            guard let on = value as? Bool else { return false }
            prefs.userScripts = on
        case "profiles.oneWindow":
            guard let on = value as? Bool else { return false }
            prefs.profilesInOneWindow = on
        case "window.menuBarOver":
            guard let on = value as? Bool else { return false }
            prefs.menuBarOverPage = on
        case "links.peek":
            guard let choice = (value as? String).flatMap(PeekChoice.init) else { return false }
            prefs.peekChoice = choice
        case "media.click":
            guard let choice = (value as? String).flatMap(AutoplayChoice.init) else { return false }
            prefs.autoplay = choice
        case "app.icon":
            guard let icon = (value as? String).flatMap(AppIcon.init) else { return false }
            prefs.appIcon = icon
        case "arc.setup":
            LikeArc.shared.setUp(prefs)
        case "arc.undo":
            LikeArc.shared.undo(prefs)
        default:
            return false
        }
        return true
    }

    static func describe(_ item: SettingsItem) -> [String: Any] {
        ["id": item.id, "page": item.page.rawValue, "group": item.group,
         "groupTitle": group(item.group)?.title ?? "", "title": item.title, "detail": item.detail,
         "keys": item.keys, "findOnly": item.findOnly, "note": item.kind == .note,
         "parent": item.parent ?? ""]
    }
}
