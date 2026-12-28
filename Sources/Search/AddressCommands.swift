import Foundation

// The address field doubles as the most basic kind of command line: a
// handful of words that mean "go here in the app" rather than "go here on
// the web". Only the whole word runs on Return, so a search that starts
// with one still searches; part of a word is just offered lower in the
// list. On unless turned off (Settings › Spaces & Pins › Opening and
// starting › Address bar commands), since 25 Nov 2026 (Drice): whoever
// wants "settings" alone sent to their search engine turns it off.
//
// With it on, every menu command (Shortcuts.swift's Command) is offered
// too, as in Arc's Command Bar, found by the words of its name, and every
// Settings page by its name: under what was typed, so Return still goes
// where it went, and run through the menu's own action.

@MainActor
enum AddressCommand: Equatable {
    case settings
    case newTab
    case newPrivateTab
    case newSpace
    case bookmarks
    case history
    case downloads
    case passwords
    case toggleSidebar
    /// A menu command, by its id in Command.all.
    case menu(String)
    /// A Settings page, opened on that page.
    case page(SettingsPanel.Page)
    /// A new document in a service you use (NewDocuments.swift).
    case document(NewDocument)
    /// Several links pasted in the field (PastedLinks.swift).
    case links(PastedLinks)

    /// The words, which run on Return when typed whole.
    static let allCases: [AddressCommand] = [
        .settings, .newTab, .newPrivateTab, .newSpace, .bookmarks, .history, .downloads, .passwords, .toggleSidebar,
    ]

    /// What you'd type to reach it. The first is what the list shows.
    var aliases: [String] {
        switch self {
        case .settings: return ["settings", "preferences"]
        case .newTab: return ["new tab"]
        case .newPrivateTab: return ["new private window", "private window", "new private tab", "private tab"]
        case .newSpace: return ["new space"]
        case .bookmarks: return ["bookmarks"]
        case .history: return ["history"]
        case .downloads: return ["downloads"]
        case .passwords: return ["passwords"]
        case .toggleSidebar: return ["toggle sidebar", "sidebar"]
        case .menu(let id): return [Command.named(id)?.title ?? id]
        // By the names its parts had as pages of their own, too.
        case .page(let page): return ([page.title] + page.former).map { "\($0) Settings" }
        case .document(let new): return [new.words]
        case .links(let list): return [list.title]
        }
    }

    var title: String {
        switch self {
        case .menu, .page, .links: return aliases[0]
        default: return aliases[0].localizedCapitalized
        }
    }

    /// The menu command that does the same, whose key the row shows.
    var commandID: String? {
        switch self {
        case .settings: return "app.settings"
        case .newTab: return "file.newTab"
        case .newPrivateTab: return "file.newPrivateTab"
        case .bookmarks: return "bookmarks.show"
        case .history: return "history.show"
        case .downloads: return "history.downloads"
        case .passwords: return "app.passwords"
        case .toggleSidebar: return "view.sidebar"
        case .menu(let id): return id
        case .newSpace, .page, .document, .links: return nil
        }
    }

    /// Its key as it stands, as the menu writes it: "⇧⌘N".
    var key: String? { commandID.flatMap { ShortcutStore.shared.key(for: $0)?.display } }

    /// Some only mean something once the feature behind them is even on.
    func available(in browser: Browser) -> Bool {
        switch self {
        case .newSpace: return browser.canMakeSpace
        case .menu(let id): return Self.offers(id, in: browser)
        case .document(let new): return new.available(in: browser)
        default: return true
        }
    }

    func run(on browser: Browser) {
        switch self {
        case .settings: browser.tuning = true
        case .newTab: browser.newTab()
        case .newPrivateTab: Browsers.newPrivateWindow()
        case .newSpace: browser.askForSpace()
        case .bookmarks: browser.bookmarking = true
        case .history: browser.recalling = true
        case .downloads: browser.showDownloads()
        case .passwords: browser.managing = true
        case .toggleSidebar: browser.toggleSidebar()
        case .menu(let id): Command.named(id)?.run(browser)
        case .page(let page):
            browser.settingsPage = page
            browser.tuning = true
        case .document(let new): browser.open(new.url, foreground: true)
        case .links(let list): browser.open(list)
        }
    }

    /// The command whose words are all that was typed, if any. Only the
    /// whole thing: a command must not take a search from anyone, so
    /// "settings for gmail" or "sett" still searches.
    static func matching(_ typed: String, in browser: Browser) -> AddressCommand? {
        let needle = typed.trimmingCharacters(in: .whitespaces).lowercased()
        return allCases.first { $0.available(in: browser) && $0.aliases.contains(needle) }
            ?? NewDocument.typed(needle, in: browser)
    }

    /// A command that partly matches: "down", "dwn" or "downlaods" for
    /// Downloads. From three letters, and only offered, never run on Return.
    static func near(_ typed: String, in browser: Browser) -> AddressCommand? {
        let needle = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 3, matching(needle, in: browser) == nil else { return nil }
        let word = Fuzzy.Word(needle)
        let available = allCases.filter { $0.available(in: browser) }
        // Closest match first, then the order above.
        let tests: [(String) -> Bool] = [
            { $0.hasPrefix(needle) || $0.split(separator: " ").contains { $0.hasPrefix(needle) } },
            { $0.split(separator: " ").contains { Fuzzy.abbreviates(needle, $0) } },
            { Fuzzy.nearly(word, in: $0) },
        ]
        for test in tests {
            if let found = available.first(where: { $0.aliases.contains(where: test) }) { return found }
        }
        return nil
    }

    /// Menu commands that make no sense from the field: it is already open,
    /// there is nothing found to step through, or the key must be held.
    private static let unoffered: Set<String> = [
        "file.openAddress", "edit.findNext", "edit.findPrevious", Command.recentTabs, "tabs.search",
    ]
    /// Those the menu greys out without a web page in front.
    private static let needsPage: Set<String> = [
        "file.share", "file.savePage", "file.exportPDF", "file.print", "edit.copyCleanLink", "view.reader",
        "tabs.duplicate", "tabs.copyMarkdown", "tabs.copyPage", "bookmarks.add",
        "view.style", "view.developerMode", "view.agentNotes", "view.agentCompare", "view.watch",
    ]
    /// More words for a few, the ones other browsers use.
    private static let alsoCalled: [String: String] = [
        "view.reader": "reader view", "tabs.mute": "mute", "view.float": "picture in picture pip",
        "view.inspector": "devtools developer tools", "bookmarks.add": "bookmark", "view.hide": "zapper",
        "view.style": "boost css", "view.developerMode": "dev localhost cache inspector",
        "view.agentNotes": "point comment feedback claude code", "view.watch": "notify monitor track changes price",
        "view.clearSiteData": "cookies storage reset", "view.look": "light theme appearance",
        "history.archive": "archived closed tabs put away groups",
        // Its name until it opened a window (#352).
        "file.newPrivateTab": "tab incognito",
        // Names that changed, for whoever learned the old one.
        "file.import": "bring things over", "view.peekColumn": "peek at", "tabs.sleep": "away",
    ]

    /// A menu command, offered only where the menu has it, and enabled.
    private static func offers(_ id: String, in browser: Browser) -> Bool {
        guard let command = Command.named(id), !unoffered.contains(id) else { return false }
        let prefs = browser.prefs
        if command.section == .spaces, !browser.showsSpaces { return false }
        if command.section == .profiles, !Profiles.shared.several { return false }
        if Command.split.contains(id) {
            guard prefs.splitView else { return false }
            if id != "tabs.split", browser.activeSplit == nil { return false }
            // The pair of the two that goes the way the pages lie.
            let lying = browser.activeSplit?.axis == .vertical
            if [lying ? "tabs.focusLeftPane" : "tabs.focusUpperPane", lying ? "tabs.focusRightPane" : "tabs.focusLowerPane"].contains(id) { return false }
        }
        if Command.dusk.contains(id), !Command.duskListed(id, darkensPages: prefs.darkensPages, tab: browser.active) { return false }
        if Command.capture.contains(id), !prefs.capturesPages { return false }
        if Command.styles.contains(id), BoostDoor.host(for: browser.active) == nil { return false }
        if id == "view.sitePanel", !browser.canToggleSitePanel { return false }
        if id == "tabs.pinRow", !browser.layout.showsPinRows { return false }
        if id == "tabs.pinHome", browser.active.map(PinDouble.wandered) != true { return false }
        if id == "tabs.sleep", browser.frontSleep == nil { return false }
        if id == "tabs.addPane", !browser.canAddPane { return false }
        if id == "view.peekColumn", !browser.canPeekColumn { return false }
        if id == "tabs.copyAddress", !browser.canCopyAddress { return false }
        if id == "view.clearSiteData", !browser.canClearSiteData { return false }
        if id == "tabs.backHistory", !Rewind.any(back: true, in: browser) { return false }
        if id == "tabs.forwardHistory", !Rewind.any(back: false, in: browser) { return false }
        if id == "tabs.visitedBack", !browser.canJumpTab(back: true) { return false }
        if id == "tabs.visitedForward", !browser.canJumpTab(back: false) { return false }
        if id == "view.foldGroups", !browser.canFoldAllGroups { return false }
        if id == "view.unfoldGroups", !browser.canUnfoldAllGroups { return false }
        if needsPage.contains(id), browser.active?.isWeb != true { return false }
        return true
    }

    /// Menu commands and Settings pages every typed word begins a word of,
    /// in any order: "priv tab" for New Private Tab, "hide el" for Hide
    /// Elements…, "appear" for Appearance Settings. Those whose name starts
    /// with what was typed first, then the menus' order; never a command
    /// one of the words above already stands for. From three letters, and
    /// never for an address.
    static func listed(_ typed: String, in browser: Browser, limit: Int = 4) -> [AddressCommand] {
        let needle = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard needle.count >= 3, Address.url(from: needle) == nil else { return [] }
        let asked = needle.split(separator: " ")
        let taken = Set([matching(needle, in: browser), near(needle, in: browser)].compactMap { $0?.commandID })
        let candidates = Command.all.map { AddressCommand.menu($0.id) }
            + SettingsPanel.Page.allCases.map { AddressCommand.page($0) }
            + NewDocument.all.filter { $0.words != needle }.map { AddressCommand.document($0) }
        var first: [AddressCommand] = [], rest: [AddressCommand] = []
        for candidate in candidates {
            if let id = candidate.commandID, taken.contains(id) { continue }
            let name = candidate.title.lowercased().replacingOccurrences(of: "…", with: "")
            var extra = candidate.commandID.flatMap { alsoCalled[$0] } ?? ""
            if case .document(let new) = candidate { extra = new.also }
            let words = (name + " " + extra).split(separator: " ")
            guard asked.allSatisfy({ typed in words.contains { $0.hasPrefix(typed) } }),
                  candidate.available(in: browser) else { continue }
            if name.hasPrefix(needle) { first.append(candidate) } else { rest.append(candidate) }
        }
        return Array((first + rest).prefix(limit))
    }
}
