import AppKit
import SwiftUI
import WebKit

// Your own keys for the menu commands (Settings › Shortcuts). Only what you
// change is kept, on top of the keys the menus already have, so a browser
// nobody has customised behaves exactly as it always did — and a default
// that changes later still reaches everyone who never touched it.

/// A key and the modifiers held with it.
struct KeyCombo: Codable, Hashable {
    /// A lowercased character, or the name of a key that has none:
    /// left, right, up, down, return, delete, space, f1…f12.
    var key: String
    var command = false
    var shift = false
    var option = false
    var control = false

    init(_ key: String, command: Bool = true, shift: Bool = false, option: Bool = false, control: Bool = false) {
        // ⌘+ is ⇧⌘= on some keyboards and a key of its own on others; both
        // mean the same thing, so both are kept as "+" with nothing about ⇧.
        let plus = key == "=" || key == "+"
        self.key = plus ? "+" : key.lowercased()
        self.shift = plus ? false : shift
        self.command = command
        self.option = option
        self.control = control
    }

    /// The key an event pressed, read the way the keyboard's own layout
    /// names it with nothing held — so ⇧⌘] is "]" with shift, not "}" —
    /// and the top row by where it sits, as ⌘1–⌘9 are.
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let named = KeyCombo.names[event.keyCode] ?? ContentView.digits[event.keyCode].map(String.init)
        let key = named ?? event.shortcutKey
        guard !key.isEmpty else { return nil }
        self.init(key, command: flags.contains(.command), shift: flags.contains(.shift),
                  option: flags.contains(.option), control: flags.contains(.control))
    }

    private static let names: [UInt16: String] = [
        123: "left", 124: "right", 125: "down", 126: "up", 36: "return", 76: "return",
        51: "delete", 117: "delete", 49: "space", 48: "tab", 53: "escape",
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8",
        101: "f9", 109: "f10", 103: "f11", 111: "f12",
    ]

    private static let symbols: [String: String] = [
        "left": "←", "right": "→", "up": "↑", "down": "↓", "return": "↩", "delete": "⌫", "space": "Space",
        "tab": "⇥", "escape": "⎋",
    ]

    /// As a menu shows it: ⌃⌥⇧⌘ then the key.
    var display: String {
        (control ? "⌃" : "") + (option ? "⌥" : "") + (shift ? "⇧" : "") + (command ? "⌘" : "")
            + (KeyCombo.symbols[key] ?? key.uppercased())
    }

    /// `combo` pressed against the switcher's `key`: nil when it isn't that
    /// key, true when it is with ⇧ added (back through the switcher).
    static func recentSwitch(_ combo: KeyCombo, key: KeyCombo?) -> Bool? {
        guard let key else { return nil }
        if combo == key { return false }
        var unshifted = combo
        unshifted.shift = false
        return combo.shift && !key.shift && unshifted == key ? true : nil
    }

    private var isFunctionKey: Bool { key.count > 1 && key.hasPrefix("f") && Int(key.dropFirst()) != nil }

    /// A key alone, or with only ⇧, is typing — never a shortcut.
    var isUsable: Bool { command || option || control || isFunctionKey }

    /// A key the text system uses to move or select, so a command bound to
    /// it stands aside while the caret is in a field. ⌘ and an arrow is the
    /// line or the document; ⌥ and an arrow is a word or a paragraph; ⇧
    /// selects. A letter shortcut is not one of these: ⌘T and ⌘W stay the
    /// browser's while you type.
    var movesCaret: Bool {
        let arrow = key == "left" || key == "right" || key == "up" || key == "down"
        guard arrow, !control else { return false }
        return (command && !option) || (option && !command)
    }

    var swiftUI: KeyboardShortcut? {
        let equivalent: KeyEquivalent
        switch key {
        case "left": equivalent = .leftArrow
        case "right": equivalent = .rightArrow
        case "up": equivalent = .upArrow
        case "down": equivalent = .downArrow
        case "return": equivalent = .return
        case "delete": equivalent = .delete
        case "space": equivalent = .space
        default:
            if isFunctionKey, let n = Int(key.dropFirst()), let scalar = UnicodeScalar(NSF1FunctionKey + n - 1) {
                equivalent = KeyEquivalent(Character(scalar))
            } else if key.count == 1, let character = key.first {
                equivalent = KeyEquivalent(character)
            } else {
                return nil
            }
        }
        var modifiers: EventModifiers = []
        if command { modifiers.insert(.command) }
        if shift { modifiers.insert(.shift) }
        if option { modifiers.insert(.option) }
        if control { modifiers.insert(.control) }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }

    /// macOS's own, the ones every text field relies on, and the ones Search
    /// keeps for itself: ⌘1–⌘9 for tabs, Tab alone, with ⇧ or with ⌘, and
    /// Escape with anything. Not ours to give, and so never taken from the
    /// Mac. Tab with ⌃ or ⌥ is a key like another: ⌃Tab is the recent-tabs
    /// switcher's until it is given to something else, as in Arc.
    /// ⌘Space is yours to give to one of Lun's commands once Spotlight
    /// lets go of it (#1956): while Spotlight has it, macOS takes it first
    /// and Lun never sees it. Never an extension's (isBrowserOnly).
    static func isReserved(_ combo: KeyCombo) -> Bool {
        let system: Set<KeyCombo> = [
            KeyCombo("q"), KeyCombo("q", option: true), KeyCombo("q", control: true),
            KeyCombo("q", shift: true), KeyCombo("q", shift: true, option: true),
            KeyCombo("h"), KeyCombo("h", option: true), KeyCombo("m"), KeyCombo("m", option: true),
            KeyCombo("c"), KeyCombo("v"), KeyCombo("x"), KeyCombo("a"), KeyCombo("z"), KeyCombo("z", shift: true),
            KeyCombo("`"), KeyCombo("`", shift: true), KeyCombo("f", control: true),
            KeyCombo("space", command: false, control: true),
            KeyCombo("space", option: true), KeyCombo("space", command: false, option: true, control: true),
        ]
        if system.contains(combo) || combo.key == "escape" { return true }
        if combo.key == "tab", combo.command || !(combo.control || combo.option) { return true }
        return combo.isTabNumber
    }

    /// ⌘1–⌘9 switch spaces and ⌃1–⌃9 pick tabs, the two swapped as in Arc
    /// (Settings › Spaces & Pins). Only while spaces are on: without them
    /// ⌘1–⌘9 are the tabs', as always. Read from the settings each time, so
    /// the switch, the bench and `defaults write` all count at once.
    static var spacesOnCommand: Bool {
        Store.settings.bool(forKey: "spaces") && Store.settings.bool(forKey: Preferences.spacesOnCommandKey)
    }

    /// What is held with the top row to pick a tab: ⌘, or ⌃ with spaces on ⌘.
    static var tabNumberModifier: NSEvent.ModifierFlags { spacesOnCommand ? .control : .command }

    /// Whether the tabs' numbers should show: their modifier held, alone
    /// or with others, as ⌘ always was. Not with ⇧⌘, which is on its way
    /// to a macOS screenshot (⇧⌘3/4/5, ⌃⇧⌘ to copy it): the numbers go
    /// before it's taken.
    static func holdsTabNumbers(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(tabNumberModifier) && !flags.contains([.command, .shift])
    }

    /// The tab numbers as menus write them: "⌘1–⌘9", or "⌃1–⌃9".
    static var tabNumbers: String { spacesOnCommand ? "⌃1–⌃9" : "⌘1–⌘9" }

    /// The key that picks the Nth tab: ⌘N, or ⌃N with spaces on ⌘.
    static func tabNumber(_ number: Int) -> KeyCombo {
        KeyCombo(String(number), command: !spacesOnCommand, control: spacesOnCommand)
    }

    /// One of the keys that pick a tab by its place, kept for that.
    var isTabNumber: Bool {
        guard key.count == 1, ("1"..."9").contains(key), !option, !shift else { return false }
        return self == KeyCombo.tabNumber(Int(key)!)
    }

    /// Keys an extension never has, wherever Search's own commands are:
    /// closing, and opening a tab or a window, as Chrome keeps them, and
    /// Spotlight's ⌘Space. Yours to move among Search's commands, not to
    /// give to an extension.
    static func isBrowserOnly(_ combo: KeyCombo) -> Bool {
        [KeyCombo("w"), KeyCombo("w", shift: true), KeyCombo("w", option: true),
         KeyCombo("t"), KeyCombo("t", shift: true), KeyCombo("n"), KeyCombo("n", shift: true),
         KeyCombo("space")].contains(combo)
    }
}

/// A menu command, and the key it has unless you give it another.
struct Command: Identifiable {
    enum Section: String, CaseIterable {
        case app = "Lun", file = "File", edit = "Edit", view = "View", tabs = "Tabs", spaces = "Spaces", profiles = "Profiles", bookmarks = "Bookmarks", history = "History"
    }

    /// Settings › Shortcuts' search: by name, by key as the menus write it
    /// ("tab" and "⌘T" both find New Tab), or by the menu it sits in, so
    /// "bookmark" finds Add This Page too (#1092).
    func found(by hunt: String, key: KeyCombo?) -> Bool {
        let words = hunt.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else { return true }
        let display = key?.display ?? ""
        return title.localizedCaseInsensitiveContains(words)
            || section.rawValue.localizedCaseInsensitiveContains(words)
            || display.localizedCaseInsensitiveContains(words.replacingOccurrences(of: " ", with: ""))
    }

    let id: String
    let title: String
    let section: Section
    /// The key as the menus first had it, before ⌘1–⌘9 went to the spaces.
    let baseKey: KeyCombo?
    let run: @MainActor (Browser) -> Void

    init(_ id: String, _ title: String, _ section: Section, _ key: KeyCombo?, _ run: @escaping @MainActor (Browser) -> Void) {
        self.id = id
        self.title = title
        self.section = section
        self.baseKey = key
        self.run = run
    }

    /// Its key unless you give it another: a space's ⌃N is ⌘N while
    /// ⌘1–⌘9 switch spaces (KeyCombo.spacesOnCommand).
    var defaultKey: KeyCombo? {
        guard section == .spaces, KeyCombo.spacesOnCommand, var key = baseKey, key.control else { return baseKey }
        key.control = false
        key.command = true
        return key
    }

    static func named(_ id: String) -> Command? { byID[id] }
    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    /// The same commands, keys and order as the menus (see App.swift), by
    /// their whole names: a submenu says part of it there (Export › Spaces…).
    static let all: [Command] = [
        Command("app.settings", "Settings…", .app, KeyCombo(",")) { $0.tuning = true },
        Command("app.extensions", "Extensions…", .app, nil) { $0.showExtensions() },
        Command("app.welcome", "Welcome…", .app, nil) { $0.welcoming = true },
        Command("app.passwords", "Passwords…", .app, KeyCombo("l", option: true)) { $0.managing = true },

        Command("file.newWindow", "New Window", .file, KeyCombo("n")) { _ in Browsers.newWindow() },
        Command("file.newTab", "New Tab", .file, KeyCombo("t")) { $0.launch() },
        // The id from when it was a tab, so a key chosen for it stays.
        Command("file.newPrivateTab", "New Private Window", .file, KeyCombo("n", shift: true)) { _ in Browsers.newPrivateWindow() },
        Command("file.reopen", "Reopen Closed Tab", .file, KeyCombo("t", shift: true)) { $0.reopen() },
        Command("file.openAddress", "Open Address…", .file, KeyCombo("l")) { $0.edit() },
        Command("file.openFile", "Open File…", .file, KeyCombo("o")) { $0.openFile() },
        Command("file.closeTab", "Close Tab", .file, KeyCombo("w")) { $0.closeFront() },
        Command("file.closeWindow", "Close Window", .file, KeyCombo("w", shift: true)) { $0.closeWindow() },
        Command("file.import", "Import from Another Browser…", .file, nil) { $0.bringingIn = "" },
        Command("file.exportSpaces", "Export Spaces…", .file, nil) { $0.exportSpaces() },
        Command("file.exportHistory", "Export History…", .file, nil) { $0.exportHistory() },
        Command("file.exportSettings", "Export Settings…", .file, nil) { $0.exportSettings() },
        Command("file.importSettings", "Import Settings…", .file, nil) { $0.importSettings() },
        // ⇧⌘I, as Safari's Mail Link to This Page: a link sent on.
        Command("file.share", "Share…", .file, KeyCombo("i", shift: true)) { $0.share() },
        Command("file.savePage", "Save Page As…", .file, nil) { $0.savePage() },
        Command("file.exportPDF", "Export as PDF…", .file, nil) { $0.exportPDF() },
        Command("file.print", "Print…", .file, KeyCombo("p")) { $0.printPage() },
        // A coding agent connected (AgentControl): Stop from the keyboard.
        Command("file.stopAgent", "Stop Agent", .file, KeyCombo(".", option: true, control: true)) { _ in
            AgentControl.shared.stopSession()
        },

        Command("edit.pasteMatchStyle", "Paste and Match Style", .edit, KeyCombo("v", shift: true, option: true)) { _ in
            Browser.pasteMatchingStyle()
        },
        Command("edit.find", "Find on Page…", .edit, KeyCombo("f")) { $0.openFind() },
        Command("edit.findNext", "Find Next", .edit, KeyCombo("g")) { $0.look(forward: true) },
        Command("edit.findPrevious", "Find Previous", .edit, KeyCombo("g", shift: true)) { $0.look(forward: false) },
        Command("edit.copyCleanLink", "Copy Clean Link", .edit, KeyCombo("c", shift: true, option: true)) { $0.copyCleanLink() },

        Command("view.sidebar", "Show Tabs in Sidebar", .view, KeyCombo("s", shift: true)) { $0.toggleSidebar() },
        Command("view.fold", "Hide Sidebar or Tab Bar", .view, KeyCombo("s")) { $0.toggleFold() },
        // Out as the pointer at the edge brings it, nothing docked (#301).
        // No key until you give one: ⌘S is the fold's.
        Command("view.peekColumn", "Show Sidebar or Tab Bar Briefly", .view, nil) { $0.peekColumn() },
        // Lun itself, light or dark (#1744); one website is Darken This
        // Site's. No key until you give one: the ⌘D keys are taken.
        Command("view.look", "Toggle Dark Mode", .view, nil) { $0.prefs.toggleLook() },
        // Every tab group of the space at once, as Arc's folders (⌥⌘[ and ⌥⌘],
        // beside ⌘[ and ⌘], which go back and forward).
        Command("view.foldGroups", "Fold All Groups", .view, KeyCombo("[", option: true)) { $0.foldAllGroups(true) },
        Command("view.unfoldGroups", "Unfold All Groups", .view, KeyCombo("]", option: true)) { $0.foldAllGroups(false) },
        Command("view.reload", "Reload Page", .view, KeyCombo("r")) { $0.reload() },
        // ⇧⌘R is the hard refresh, as in Chrome, Arc and Firefox: it was
        // Reading Mode, Safari's key for it, and a page reloaded from the
        // network was on ⌥⌘R, which nobody's hand knows. The two swapped.
        Command("view.reloadOrigin", "Reload Page From Origin", .view, KeyCombo("r", shift: true)) { $0.reload(fromOrigin: true) },
        // One site's fresh start without the site card (#1302). No key
        // until you give one: it signs you out of the site.
        Command("view.clearSiteData", "Clear Site Data and Reload", .view, nil) { $0.clearSiteData() },
        Command("view.reader", "Reading Mode", .view, KeyCombo("r", option: true)) { $0.toggleReader() },
        Command("view.float", "Float Video", .view, KeyCombo("p", shift: true)) { $0.toggleFloat() },
        // No key of its own: every one near it is taken (⇧⌘T reopens a
        // closed tab). One can be given in Settings › Shortcuts.
        Command("view.alwaysOnTop", "Keep Window on Top", .view, nil) { $0.toggleAlwaysOnTop() },
        Command("view.sitePanel", "Show Side Panel", .view, nil) { $0.toggleSitePanel() },
        Command("view.dusk", "Darken This Site", .view, KeyCombo("d", shift: true)) { $0.toggleDusk() },
        Command("view.duskPause", "Pause Darkening", .view, KeyCombo("d", shift: true, option: true)) { $0.pauseDusk() },
        // No key until you give one: Arc's ⇧⌘2 is a shifted digit, which
        // the menus read as a different character on many keyboards.
        Command("view.capture", "Capture…", .view, nil) { $0.toggleSnap() },
        Command("view.hide", "Hide Elements…", .view, KeyCombo("h", shift: true)) { $0.toggleHiding() },
        // No key until you give one: a page's own menu has it (PageWatch.swift).
        Command("view.watch", "Watch Part of This Page…", .view, nil) { WatchPicker.start(in: $0) },
        // Boost (BoostPanel.swift). Its id is Edit Site Style's, which it
        // took the place of, so a key given to that one stays.
        Command("view.style", "Boost This Site…", .view, KeyCombo("b", option: true)) { $0.toggleBoost() },
        Command("view.hidden", "Hidden on This Site…", .view, KeyCombo("u", shift: true)) { $0.toggleHidden() },
        Command("view.zoomIn", "Zoom In", .view, KeyCombo("+")) { $0.zoom(by: 1.1) },
        Command("view.zoomOut", "Zoom Out", .view, KeyCombo("-")) { $0.zoom(by: 1 / 1.1) },
        Command("view.actualSize", "Actual Size", .view, KeyCombo("0")) { $0.resetZoom() },
        Command("view.inspector", "Web Inspector", .view, KeyCombo("i", option: true)) { $0.toggleInspector() },
        Command("view.console", "JavaScript Console", .view, KeyCombo("j", option: true)) { $0.showConsole() },
        Command("view.inspect", "Inspect Element", .view, KeyCombo("c", option: true)) { $0.inspectElement() },
        // Not ⌃D, Cra's: in a page's text field that deletes forward.
        Command("view.developerMode", "Developer Mode", .view, KeyCombo("i", shift: true, option: true)) {
            $0.toggleDeveloperMode()
        },
        // Pointing at things on the page for a coding agent (AgentNotes).
        Command("view.agentNotes", "Notes for Agent", .view, KeyCombo("n", option: true, control: true)) { $0.toggleNotes() },
        // No key until you give one: the line under the page has it.
        Command("view.agentCompare", "Compare With Before", .view, nil) { $0.toggleBefore() },

        Command("tabs.back", "Back", .tabs, KeyCombo("[")) { $0.back() },
        Command("tabs.forward", "Forward", .tabs, KeyCombo("]")) { $0.forward() },
        // What holding < or > lists (Rewind), for a hand on the keys or with
        // the buttons hidden. No key until you give one, and no menu line:
        // a menu that only opens another.
        Command("tabs.backHistory", "Show Back History", .tabs, nil) { Rewind.show(back: true, in: $0) },
        Command("tabs.forwardHistory", "Show Forward History", .tabs, nil) { Rewind.show(back: false, in: $0) },
        Command("tabs.next", "Next Tab", .tabs, KeyCombo("]", shift: true)) { $0.step(1) },
        // ⌃Tab's switcher, most recently used first, on a key of your own
        // (Arc lets you move it). Held, its ⌃, ⌥ or ⌘ keeps the switcher up;
        // with ⇧ too it walks back. No menu line: the key is read before the
        // menus (see ContentView.take and ShortcutStore.recentSwitch).
        Command(Command.recentTabs, "Switch to Recent Tab", .tabs, KeyCombo("tab", command: false, control: true)) {
            $0.switchTabs(backwards: false)
        },
        Command("tabs.previous", "Previous Tab", .tabs, KeyCombo("[", shift: true)) { $0.step(-1) },
        // Back and forward through the tabs you were on, one a press. No key
        // until you give one: ⌃Tab has the tab before this one.
        Command("tabs.visitedBack", "Previous Visited Tab", .tabs, nil) { $0.jumpTab(back: true) },
        Command("tabs.visitedForward", "Next Visited Tab", .tabs, nil) { $0.jumpTab(back: false) },
        // ⇧⌘\, Safari's for its own tab overview.
        Command("tabs.all", "Show All Tabs", .tabs, KeyCombo("\\", shift: true)) { $0.showAllTabs() },
        // Reordering from the keys. With ⌃, so a page's own ⇧ and arrows
        // (selecting text) are left alone.
        Command("tabs.moveUp", "Move Tab Up", .tabs, KeyCombo("up", command: false, shift: true, control: true)) { $0.nudgeTab(-1) },
        Command("tabs.moveDown", "Move Tab Down", .tabs, KeyCombo("down", command: false, shift: true, control: true)) { $0.nudgeTab(1) },
        Command("tabs.search", "Search Tabs…", .tabs, KeyCombo("k")) { browser in
            browser.searchTabsKey()
        },
        // ⌥⌘N, Chrome's on the Mac: ⌃⌘S is the Mac's own Show Sidebar, and
        // sits beside ⌘S, which folds the tabs away.
        Command("tabs.split", "Split Current Page", .tabs, KeyCombo("n", option: true)) { browser in
            guard browser.prefs.splitView else { return }
            browser.splitKey()
        },
        // No key until you give one (#1188): one more empty page beside the
        // one with the keys, up to four, and on a page alone a split as
        // ⌥⌘N makes one. Given ⌥⌘N, a split grows to four rather than
        // coming apart.
        Command("tabs.addPane", "Add Page to Split View", .tabs, nil) { browser in
            guard browser.prefs.splitView else { return }
            browser.addPaneKey()
        },
        Command("tabs.focusLeftPane", "Focus Left Page", .tabs, KeyCombo("left", control: true)) { browser in
            guard browser.prefs.splitView else { return }
            browser.focusPane(onLeft: true)
        },
        Command("tabs.focusRightPane", "Focus Right Page", .tabs, KeyCombo("right", control: true)) { browser in
            guard browser.prefs.splitView else { return }
            browser.focusPane(onLeft: false)
        },
        // The same two in a split whose pages lie one above the other.
        Command("tabs.focusUpperPane", "Focus Upper Page", .tabs, KeyCombo("up", control: true)) { browser in
            guard browser.prefs.splitView, browser.activeSplit?.axis == .vertical else { return }
            browser.focusPane(onLeft: true)
        },
        Command("tabs.focusLowerPane", "Focus Lower Page", .tabs, KeyCombo("down", control: true)) { browser in
            guard browser.prefs.splitView, browser.activeSplit?.axis == .vertical else { return }
            browser.focusPane(onLeft: false)
        },
        Command("tabs.focusOtherPane", "Focus Other Page", .tabs, nil) { browser in
            guard browser.prefs.splitView else { return }
            browser.focusOtherPane()
        },
        Command("tabs.swapSplit", "Swap Pages", .tabs, nil) { browser in
            guard browser.prefs.splitView else { return }
            browser.swapSplit()
        },
        Command("tabs.rotateSplit", "Rotate Split", .tabs, nil) { browser in
            guard browser.prefs.splitView else { return }
            browser.rotateSplit()
        },
        Command("tabs.separateSplit", "Separate Split Tabs", .tabs, nil) { browser in
            guard browser.prefs.splitView, let tab = browser.active else { return }
            browser.detachSplit(tab)
        },
        // No key until you give one: either unpins a pinned tab, as ⌥⌘N
        // takes away the split it made. With the rows off every pin is a
        // square, and so is the row's.
        Command("tabs.pin", "Pin Tab", .tabs, nil) { browser in
            guard let tab = browser.active else { return }
            if tab.pin != nil { browser.unpin(tab) } else if tab.isWeb { browser.pin(tab) }
        },
        Command("tabs.pinRow", "Pin Tab as Row", .tabs, nil) { browser in
            guard let tab = browser.active else { return }
            if tab.pin != nil { browser.unpin(tab) } else if tab.isWeb { browser.pin(tab, listed: browser.layout.showsPinRows) }
        },
        // The double-click on a pin, on a key of your own (Search #2832). A
        // pin already at its page stays: goHome would change its letter.
        Command("tabs.pinHome", "Back to Pinned Page", .tabs, nil) { browser in
            if let tab = browser.active, PinDouble.wandered(tab) { browser.goHome(tab) }
        },
        Command("tabs.rename", "Rename Tab", .tabs, nil) { browser in
            if let tab = browser.active { browser.beginTabRename(tab) }
        },
        // No key until you give one: ⌘D was its own, and is the bookmark's
        // now, as in Safari, Chrome and Firefox (ShortcutStore.settle).
        Command("tabs.duplicate", "Duplicate Tab", .tabs, nil) { $0.duplicate() },
        Command("tabs.copyAddress", "Copy Address", .tabs, KeyCombo("c", shift: true)) { $0.copyAddressOrPicked() },
        Command("tabs.copyMarkdown", "Copy as Markdown Link", .tabs, nil) { $0.copyMarkdownLink() },
        Command("tabs.copyPage", "Copy Page as Markdown", .tabs, nil) { $0.copyPageMarkdown() },
        Command("tabs.pasteAndGo", "Paste and Go", .tabs, KeyCombo("v", shift: true)) { $0.pasteAndGo() },
        Command("tabs.closeOthers", "Close Other Tabs", .tabs, nil) { browser in
            if let tab = browser.active { browser.closeOthers(but: tab) }
        },
        Command("tabs.mute", "Stop Sound in Tab", .tabs, KeyCombo("m", shift: true)) { $0.pauseMedia() },
        // The tab in front, after going back to the one before it (#312).
        // No key until you give one.
        Command("tabs.sleep", "Put to Sleep", .tabs, nil) { $0.sleepFront() },

        // ⇧⌘B runs it too (ShortcutStore.secondKey).
        Command("bookmarks.add", "Add This Page", .bookmarks, KeyCombo("d")) { $0.bookmarkCurrent() },
        Command("bookmarks.addAll", "Bookmark All Tabs…", .bookmarks, nil) { $0.bookmarkAllTabs() },
        Command("bookmarks.show", "Show Bookmarks…", .bookmarks, nil) { $0.bookmarking = true },
        Command("bookmarks.bar", "Show Bookmarks Bar", .bookmarks, nil) { browser in
            withAnimation(Motion.glide) { browser.prefs.bookmarksBar.toggle() }
        },

        Command("history.show", "Show History…", .history, KeyCombo("y")) { $0.recalling = true },
        Command("history.downloads", "Downloads…", .history, KeyCombo("j", shift: true)) { $0.showDownloads(keyed: true) },
        Command("history.archive", "Archive…", .history, nil) { $0.archiving = true },
        Command("history.clearData", "Clear Browsing Data…", .history, KeyCombo("delete", shift: true)) { $0.clearBrowsingData() },
        Command("history.clear", "Clear History…", .history, nil) { HistoryClearing.ask(in: $0) },
    ] + (1...9).map { number in
        Command("spaces.\(number)", "Space \(number)", .spaces,
                KeyCombo(String(number), command: false, control: true)) { browser in
            browser.switchSpace(index: number - 1)
        }
    } + [
        // As the swipe goes, and stopping at the ends as it does. No key
        // until you give one in Settings › Shortcuts (idea 761).
        Command("spaces.next", "Next Space", .spaces, nil) { $0.stepSpace(1) },
        Command("spaces.previous", "Previous Space", .spaces, nil) { $0.stepSpace(-1) },
        // No key until you give one, and listed only once there are two
        // profiles (#1437). Next and Previous go round, so one key goes
        // back and forth between two profiles.
        Command("profiles.next", "Next Profile", .profiles, nil) { Profiles.step(1, from: $0) },
        Command("profiles.previous", "Previous Profile", .profiles, nil) { Profiles.step(-1, from: $0) },
    ] + (1...9).map { number in
        Command("profiles.\(number)", "Profile \(number)", .profiles, nil) { Profiles.go(index: number - 1, from: $0) }
    }
}

/// What you've changed, on top of the defaults: a new key, or none. One for
/// the app, whichever window the key is pressed in. Only Settings › Shortcuts
/// changes it: no page and no extension can.
@MainActor
final class ShortcutStore: ObservableObject {
    static let shared = ShortcutStore()

    private struct Override: Codable, Equatable { var key: KeyCombo? }

    @Published private var changed: [String: Override]
    /// A key is being typed into Settings; the app's own keys stand aside.
    @Published var recording = false
    /// The key each extension command came with, as its extension loaded
    /// (see `adopt`), by its id here: "ext:" + extension + ":" + command.
    private var manifest: [String: Override] = [:]

    init() {
        ShortcutStore.settle(Store.settings, testing: Store.testing, ranBefore: SidebarDefault.ranBefore(in: Store.folder))
        changed = ShortcutStore.kept(ShortcutStore.saved(in: Store.settings))
    }

    private static func saved(in store: UserDefaults) -> [String: Override] {
        store.data(forKey: "shortcuts").flatMap { try? JSONDecoder().decode([String: Override].self, from: $0) } ?? [:]
    }

    /// Read with the same rules the Settings box keeps: a key that isn't
    /// ours to give stays the Mac's, whatever the file says. An extension's
    /// command on a key WebKit refuses, as Settings took them up to 0.4.6,
    /// is left without one (#1390): back on its manifest's, it could take
    /// that from whatever you have given it to since.
    private static func kept(_ saved: [String: Override]) -> [String: Override] {
        saved.filter { id, override in
            override.key.map { !KeyCombo.isReserved($0) && !(id.hasPrefix("ext:") && KeyCombo.isBrowserOnly($0)) } ?? true
        }
        .reduce(into: [:]) { kept, entry in
            let refused = entry.key.hasPrefix("ext:") && entry.value.key?.suitsExtensions == false
            kept[entry.key] = refused ? Override(key: nil) : entry.value
        }
    }

    func key(for id: String) -> KeyCombo? {
        if let override = changed[id] { return override.key }
        return defaultKey(for: id)
    }

    private func defaultKey(for id: String) -> KeyCombo? {
        guard id.hasPrefix("ext:") else { return Command.named(id)?.defaultKey }
        // What the manifest asked for, while no key of Search's is in the
        // way: checked each time, so moving or resetting one of Search's
        // commands frees or takes an extension's key at once.
        return manifest[id]?.key.flatMap { keepsFromExtensions($0) ? nil : $0 }
    }

    func isChanged(_ id: String) -> Bool { changed[id] != nil }

    /// Words that name a key, with each key moved in Settings › Shortcuts
    /// said as it is now: "⌘S keeps the tabs out" once the fold is on ⌥⌘S.
    /// Whole keys only, so ⇧⌘S is never read as ⌘S; a key taken away
    /// altogether is left as written.
    func relabel(_ text: String) -> String {
        let swapped = KeyCombo.spacesOnCommand
        guard !changed.isEmpty || swapped, text.contains(where: { "⌃⌥⇧⌘".contains($0) }) else { return text }
        var moved: [String: String] = [:]
        // As written, a space is on ⌃N and a tab on ⌘N; with the two
        // swapped, each says where it is now.
        for command in Command.all where changed[command.id] != nil || (swapped && command.section == .spaces) {
            guard let was = command.baseKey?.display, let now = key(for: command.id)?.display, now != was else { continue }
            moved[was] = now
        }
        if swapped {
            for number in 1...9 { moved[KeyCombo(String(number)).display] = KeyCombo.tabNumber(number).display }
        }
        guard !moved.isEmpty else { return text }
        let whole = NSRange(text.startIndex..., in: text)
        var out = text
        for match in ShortcutStore.keyWords.matches(in: text, range: whole).reversed() {
            guard let range = Range(match.range, in: text), let now = moved[String(text[range])] else { continue }
            out.replaceSubrange(range, with: now)
        }
        return out
    }

    /// A key as menus write it: its modifiers, then the key (see KeyCombo.display).
    private static let keyWords = try! NSRegularExpression(pattern: "[⌃⌥⇧⌘]+(?:Space|[^\\s⌃⌥⇧⌘])")

    /// A press of the recent-tabs switcher's key, and whether it walks back:
    /// its key as set, or the same with ⇧ added. Nil for any other key.
    func recentSwitch(_ event: NSEvent) -> Bool? {
        guard event.type == .keyDown, let combo = KeyCombo(event: event) else { return nil }
        return KeyCombo.recentSwitch(combo, key: key(for: Command.recentTabs))
    }

    /// The modifiers its key is held with — ⌃ for ⌃Tab — which keep the
    /// switcher up until one is let go of.
    var recentHold: NSEvent.ModifierFlags {
        key(for: Command.recentTabs)?.flags.intersection([.command, .option, .control]) ?? .control
    }

    /// Whether the switcher's modifiers are all still down.
    func recentHeld(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection(.deviceIndependentFlagsMask).isSuperset(of: recentHold)
    }

    /// Exactly the switcher's modifiers held, ⇧ aside: the arrows and the
    /// card keys move through it then.
    func recentOnly(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .option, .control]) == recentHold
    }
    var anyChanged: Bool { !changed.isEmpty }

    /// Changed commands, and Space keys which have no menu to handle their defaults.
    /// Not one on the key it had before ⌘D was the bookmark's: that key goes
    /// the way it always went, to a page that uses it first (ContentView.take).
    func customCommand(on combo: KeyCombo) -> Command? {
        Command.all.first {
            (changed[$0.id] != nil && ShortcutStore.former[$0.id] != combo || $0.section == .spaces) && key(for: $0.id) == combo
        }
    }

    /// ⇧⌘B on Add This Page, whose key it was before ⌘D: it still works, on
    /// no menu line, until the command has a key of your own (or none) or
    /// ⇧⌘B is given to something else.
    func secondKey(for id: String) -> KeyCombo? {
        guard id == "bookmarks.add", changed[id] == nil, let second = ShortcutStore.former[id],
              !changed.values.contains(where: { $0.key == second }) else { return nil }
        return second
    }

    /// Whether `combo` runs a command of Lun's: its key, or its second one.
    func has(_ id: String, _ combo: KeyCombo) -> Bool { key(for: id) == combo || secondKey(for: id) == combo }

    /// A key an extension may not have: one of the Mac's, or one of
    /// Search's commands has as things stand.
    func keepsFromExtensions(_ combo: KeyCombo) -> Bool {
        KeyCombo.isReserved(combo) || KeyCombo.isBrowserOnly(combo) || Command.all.contains { has($0.id, combo) }
    }

    /// A key the menus had that no command has now: the page's again —
    /// unless you gave it to an extension's command.
    func isFreed(_ combo: KeyCombo) -> Bool {
        guard Command.all.contains(where: {
            changed[$0.id] != nil && ($0.defaultKey == combo || ShortcutStore.former[$0.id] == combo)
        }),
              !Command.all.contains(where: { key(for: $0.id) == combo })
        else { return false }
        if #available(macOS 15.4, *), extensionCommands().contains(where: { key(for: $0.id) == combo }) { return false }
        return true
    }

    /// The command already on `combo`, other than `id`: one of Search's,
    /// or an extension's.
    func owner(of combo: KeyCombo, except id: String) -> (id: String, title: String)? {
        if let command = Command.all.first(where: { $0.id != id && key(for: $0.id) == combo }) {
            return (command.id, command.title)
        }
        if #available(macOS 15.4, *),
           let other = extensionCommands().first(where: { $0.id != id && key(for: $0.id) == combo }) {
            return (other.id, other.command.title)
        }
        return nil
    }

    /// `combo` for `id`, taken from whichever command had it. Not one
    /// WebKit refuses for an extension's command, which Settings says as
    /// it is pressed (KeyBox).
    func assign(_ combo: KeyCombo, to id: String) {
        guard !id.hasPrefix("ext:") || combo.suitsExtensions else { return }
        if let other = owner(of: combo, except: id) { set(nil, for: other.id) }
        set(combo, for: id)
    }

    func clear(_ id: String) { set(nil, for: id) }

    func reset(_ id: String) {
        if let key = defaultKey(for: id) { assign(key, to: id) }
        else { set(nil, for: id) }
    }

    func resetAll() {
        changed = [:]
        save()
        applyExtensions()
    }

    /// Only a difference from the default is kept.
    private func set(_ combo: KeyCombo?, for id: String) {
        changed[id] = combo == defaultKey(for: id) ? nil : Override(key: combo)
        save()
        applyExtensions()
    }

    /// Every extension command's key as it now stands, handed to WebKit: a
    /// change to one of Search's can free or take an extension's.
    private func applyExtensions() {
        guard #available(macOS 15.4, *) else { return }
        for command in extensionCommands() { applied(command.id) }
    }

    /// An extension command's key, handed to WebKit, which matches it.
    private func applied(_ id: String) {
        guard id.hasPrefix("ext:"), #available(macOS 15.4, *),
              let command = extensionCommands().first(where: { $0.id == id })?.command else { return }
        // WebKit throws on a key it refuses, and Lun quits with it (#1390).
        let combo = key(for: id).flatMap { $0.suitsExtensions ? $0 : nil }
        command.activationKey = combo?.key
        command.modifierFlags = combo?.flags ?? []
    }

    /// What you've changed, as a settings file carries it (SettingsFile):
    /// each command's key, or an empty entry for one you took the key from.
    var fileValue: Any { SettingsFile.Plist.encode(changed) ?? [String: Any]() }

    /// A settings file's shortcuts in place of yours: how many would
    /// change, and the change. Its entries are read as launch reads the
    /// settings' own (`kept`); one that isn't an entry, or names a command
    /// Lun doesn't have, is passed over. Nil when it isn't shortcuts at all.
    /// `before`: from a Lun whose ⌘D was Duplicate Tab's, which it doesn't say.
    func offer(_ value: Any, before: Bool = false) -> (count: Int, apply: @MainActor () -> Void)? {
        guard let entries = value as? [String: Any] else { return nil }
        var taken: [String: Override] = [:]
        for (id, entry) in entries where Command.named(id) != nil || id.hasPrefix("ext:") {
            if let override: Override = SettingsFile.Plist.decode(entry) { taken[id] = override }
        }
        let wanted = before ? ShortcutStore.fromBefore(ShortcutStore.kept(taken)) : ShortcutStore.kept(taken)
        let count = Set(wanted.keys).union(changed.keys).filter { wanted[$0] != changed[$0] }.count
        return (count, { [weak self] in self?.take(wanted) })
    }

    private func take(_ wanted: [String: Override]) {
        changed = wanted
        save()
        applyExtensions()
    }

    private func save() { ShortcutStore.write(changed, to: Store.settings) }

    private static func write(_ changed: [String: Override], to store: UserDefaults) {
        if changed.isEmpty {
            store.removeObject(forKey: "shortcuts")
        } else {
            store.set(try? JSONEncoder().encode(changed), forKey: "shortcuts")
        }
    }
}

// ⌘D bookmarks the page, as in Safari, Chrome and Firefox (28 Dec 2026). It
// was Duplicate Tab's, and Add This Page was on ⇧⌘B alone: a newcomer
// pressed ⌘D, got a second tab and believed the page was saved. Nobody
// already using Lun has a key change under their hand.
extension ShortcutStore {
    /// Set at the first launch of a build that knows the new keys (see
    /// NewTabDefault.settledKey).
    static let settledKey = "shortcuts.settled"

    /// The keys the two commands had before.
    private static let former = ["tabs.duplicate": KeyCombo("d"), "bookmarks.add": KeyCombo("b", shift: true)]

    /// One time only, before the keys are first read. A Lun that ran before
    /// this build has the keys it had written down as its own. A test world
    /// has the new ones. `ranBefore` is asked first: it looks in Lun's
    /// folder, and a second Lun stops there (InstanceLock), with nothing
    /// written.
    static func settle(_ store: UserDefaults, testing: Bool, ranBefore: @autoclosure () -> Bool) {
        guard !store.bool(forKey: settledKey) else { return }
        let before = !testing && (ranBefore() || SidebarDefault.traces.contains { store.object(forKey: $0) != nil })
        store.set(true, forKey: settledKey)
        if before { write(fromBefore(kept(saved(in: store))), to: store) }
    }

    /// Changes made on top of the keys from before, said on top of today's:
    /// each of the two on the key it had, which is the one you gave it, none
    /// if you took it away, or else the key from before, unless you had
    /// given that to something else.
    private static func fromBefore(_ entries: [String: Override]) -> [String: Override] {
        var now = entries
        for (id, key) in former {
            let had: KeyCombo? = if let own = entries[id] {
                own.key
            } else {
                entries.values.contains { $0.key == key } ? nil : key
            }
            now[id] = had == Command.named(id)?.defaultKey ? nil : Override(key: had)
        }
        return now
    }
}

// Extension commands, #189: the keys an extension's manifest asks for, set
// otherwise here as WebKit means them to be — it matches the key it is
// given, and the app keeps it. Only single keys, as a manifest has them.

@available(macOS 15.4, *)
extension ShortcutStore {
    struct ExtensionCommand {
        let id: String
        let extensionName: String
        let command: WKWebExtension.Command
    }

    /// The commands of every extension loaded, with a name to show.
    func extensionCommands() -> [ExtensionCommand] {
        let names = Dictionary(Extensions.front.installed.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return Extensions.front.contexts.sorted { $0.key < $1.key }.flatMap { ext, context in
            context.commands.map {
                ExtensionCommand(id: "ext:\(ext):\($0.id)", extensionName: names[ext] ?? ext, command: $0)
            }
        }
    }

    /// An extension just loaded: the keys it came with noted, and yours
    /// put in their place. A key its manifest asks for that is the Mac's,
    /// or that one of Search's commands has, it doesn't get — as in Chrome,
    /// an extension never has a key the browser uses. Its command is left
    /// without one, for you to give it one in Settings if you like.
    func adopt(_ context: WKWebExtensionContext, id ext: String) {
        for command in context.commands {
            let id = "ext:\(ext):\(command.id)"
            // What WebKit holds is the manifest's on a fresh load, or an
            // update's; once applied here, it is ours, and not taken again.
            let current = KeyCombo(activation: command.activationKey, flags: command.modifierFlags)
            if manifest[id] == nil || current != key(for: id) { manifest[id] = Override(key: current) }
            applied(id)
        }
    }
}

extension KeyCombo {
    /// Whether WebKit takes it as an extension command's key: one letter or
    /// digit of any alphabet (ø as well as o), a comma, a full stop, a space,
    /// or the character of an arrow, F1–F12, Insert, forward Delete, Home,
    /// End, Page Up or Page Down, as it reads a manifest's. The same set
    /// since WebKit had commands, macOS 15.4 (WebExtensionCommand's
    /// setActivationKey). It throws on any other, ⌘; say, and on a key's
    /// name ("left").
    var suitsExtensions: Bool {
        guard key.utf16.count == 1, let character = key.unicodeScalars.first else { return false }
        return KeyCombo.extensionKeys.contains(character)
    }

    private static let extensionKeys: CharacterSet = {
        var keys = CharacterSet.alphanumerics
        keys.insert(charactersIn: ",. ")
        for range in ["\u{F700}"..."\u{F70F}", "\u{F727}"..."\u{F729}", "\u{F72B}"..."\u{F72D}"] as [ClosedRange<Unicode.Scalar>] {
            keys.insert(charactersIn: range)
        }
        return keys
    }()

    /// An extension command's key, as WebKit holds it.
    init?(activation key: String?, flags: NSEvent.ModifierFlags) {
        guard let key, !key.isEmpty else { return nil }
        self.init(key, command: flags.contains(.command), shift: flags.contains(.shift),
                  option: flags.contains(.option), control: flags.contains(.control))
    }

    var flags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if command { flags.insert(.command) }
        if shift { flags.insert(.shift) }
        if option { flags.insert(.option) }
        if control { flags.insert(.control) }
        return flags
    }
}

extension View {
    /// The command's key as it stands, or none (see ShortcutStore).
    @MainActor
    func shortcut(_ id: String?) -> some View {
        keyboardShortcut(id.flatMap { ShortcutStore.shared.key(for: $0)?.swiftUI })
    }

    /// A button's tooltip with its command's key as it stands, "Downloads
    /// ⇧⌘J": read from Settings › Shortcuts and drawn again when a key there
    /// changes. Typed into the text, the keys stayed what they were when
    /// written, whatever the key had become since. No command, or one with
    /// no key, and the title alone.
    @MainActor
    func shortcutHelp(_ title: String, _ id: String?) -> some View {
        modifier(ShortcutHelp { $0.tip(title, id) })
    }

    /// The same, for a tooltip that says the key inside a sentence.
    @MainActor
    func shortcutHelp(_ text: @escaping (ShortcutStore) -> String) -> some View {
        modifier(ShortcutHelp(text: text))
    }
}

/// Watches the keys, so the tooltip follows a change at once (see
/// View.shortcutHelp).
private struct ShortcutHelp: ViewModifier {
    @ObservedObject private var keys = ShortcutStore.shared
    let text: (ShortcutStore) -> String

    func body(content: Content) -> some View {
        content.help(text(keys))
    }
}

extension ShortcutStore {
    /// "Title   ⇧⌘J", or the title alone while the command has no key.
    func tip(_ title: String, _ id: String?) -> String {
        guard let id, let key = key(for: id) else { return title }
        return "\(title)   \(key.display)"
    }

    /// The command's key as a menu shows it, or nil with none.
    func display(_ id: String) -> String? { key(for: id)?.display }
}

extension Command {
    /// The recent-tabs switcher's id (⌃Tab unless changed).
    static let recentTabs = "tabs.recent"

    /// Split View's commands: with it off, not listed, and their keys go on
    /// to the page.
    static let split: Set<String> = ["tabs.split", "tabs.addPane", "tabs.focusLeftPane", "tabs.focusRightPane", "tabs.focusOtherPane",
                                     "tabs.focusUpperPane", "tabs.focusLowerPane",
                                     "tabs.swapSplit", "tabs.rotateSplit", "tabs.separateSplit"]
    /// Dark pages': with them off, not listed, and their keys go on to the page.
    static let dusk: Set<String> = ["view.dusk", "view.duskPause"]
    /// Darken This Site, ⇧⌘D: with dark pages off, the site's Boost's Dark
    /// (Browser.toggleDusk).
    static let darken = "view.dusk"

    /// Whether one of dark pages' commands is there: with them on, every
    /// one; off, Darken This Site alone, where a site has a Boost to have.
    @MainActor static func duskListed(_ id: String, darkensPages: Bool, tab: Tab?) -> Bool {
        darkensPages || id == darken && BoostDoor.host(for: tab) != nil
    }
    /// Capture…: with Capture pages off, not listed, and its key goes on to the page.
    static let capture: Set<String> = ["view.capture"]
    /// Boost This Site…: where there is no site to boost (one of Lun's
    /// own pages, a private tab), not listed, and its key goes on to the page.
    static let styles: Set<String> = ["view.style"]
    /// New Tab and Open Address raise the field, and put it away when it
    /// is up: a key held down runs them once, or its repeats would raise
    /// and lower the field over and over. Toggle Dark Mode too: held, it
    /// would flash every window. Every other command repeats.
    static let once: Set<String> = ["file.newTab", "file.openAddress", "view.look"]
}
