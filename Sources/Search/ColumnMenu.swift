import AppKit

/// A right-click on the column where there is no tab, pin or button of its
/// own to answer it — the space under the tabs, the gaps between groups,
/// the band at the top, the foot round its buttons — as Arc's sidebar
/// answers one: a new tab, a new folder or space, what is on the clipboard,
/// and the column's own settings. Right-clicks on a tab, a pin, a group or a
/// folder keep their own menus. With the tabs across the top, the empty
/// run after them answers with the same menu, less what only the column
/// has (#1318, upstream Search #2293).
@MainActor
enum ColumnMenu {
    /// Where Paste and Go reads from: the Mac's clipboard, or on a test run
    /// a pasteboard of the bench's own (`columnmenu`).
    static var board: NSPasteboard = .general

    /// `strip`: the tabs across the top, where there are no pin folders and
    /// no column to hide.
    static func make(for browser: Browser, strip: Bool = false) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        @discardableResult
        func add(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
            let item = ColumnMenu.item(title, run)
            menu.addItem(item)
            return item
        }
        add("New Tab") { [weak browser] in browser?.launch() }
        // As File › Reopen Closed Tab says it, a bulk close's count and the
        // key it has included: where there is no tab to right-click, this
        // is where a closed one is looked for.
        let reopen = add(browser.reopenTitle) { [weak browser] in browser?.reopen() }
        reopen.isEnabled = browser.hasClosed
        if let key = ShortcutStore.shared.key(for: "file.reopen"), key.key.count == 1 {
            reopen.keyEquivalent = key.key
            var mask: NSEvent.ModifierFlags = []
            if key.command { mask.insert(.command) }
            if key.shift { mask.insert(.shift) }
            if key.option { mask.insert(.option) }
            if key.control { mask.insert(.control) }
            reopen.keyEquivalentModifierMask = mask
        }
        // Groups put away from this space (#1407), the newest first: where
        // there is no group to right-click, this is where one is looked for.
        let kept = browser.prefs.usesTabGroups && !browser.isPrivate ? PutAwayGroups.shared.kept(in: browser.spaceID) : []
        if !kept.isEmpty {
            let item = NSMenuItem(title: "Archived Groups", action: nil, keyEquivalent: "")
            let groups = NSMenu()
            for group in kept {
                let back = NSMenuItem(title: group.name, action: #selector(Do.go), keyEquivalent: "")
                let does = Do { [weak browser] in browser?.bringBack(group.id) }
                back.target = does
                back.representedObject = does
                groups.addItem(back)
            }
            item.submenu = groups
            menu.addItem(item)
        }
        if !strip, browser.layout.showsPinFolders, !browser.websitePopup {
            add("New Folder") { [weak browser] in _ = browser?.newPinFolder() }
            add("New Live Folder…") { [weak browser] in
                guard let browser else { return }
                LiveFolders.ask(for: browser, in: nil)
            }
        }
        if browser.canMakeSpace {
            add("New Space…") { [weak browser] in browser?.askForSpace() }
        }
        if let url = pasted(for: browser) {
            menu.addItem(.separator())
            add("Paste and Go") { [weak browser] in browser?.open(url, foreground: true) }
        }
        // Doubles closed, a site's tabs grouped (TidyTabs.swift).
        let tidy = TidyTabs.lines(for: browser)
        if !tidy.isEmpty { menu.addItem(.separator()) }
        for line in tidy { add(line.title, line.run) }
        menu.addItem(.separator())
        // Out for a look, it stays: as the button at the column's top says it.
        if !strip { add(browser.folded ? "Keep the Sidebar Out" : "Hide Sidebar") { [weak browser] in browser?.toggleFold() } }
        add(strip ? "Tab Settings…" : "Sidebar Settings…") { [weak browser] in
            browser?.settingsPage = .tabs
            browser?.tuning = true
        }
        return menu
    }

    /// What the + at the column's foot makes (NewSpaceButton): a space, a
    /// folder or a tab, each where this window has them. Off the Library
    /// first, for what is made to be seen.
    static func making(for browser: Browser) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        if browser.canMakeSpace {
            menu.addItem(item("New Space…") { [weak browser] in browser?.askForSpace() })
        }
        if browser.layout.showsPinFolders, !browser.isPrivate, !browser.websitePopup {
            menu.addItem(item("New Folder") { [weak browser] in
                guard let browser else { return }
                if browser.libraryOpen { SpaceSwipe.shared.closeLibrary(browser) }
                _ = browser.newPinFolder()
            })
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        menu.addItem(item("New Tab") { [weak browser] in
            guard let browser else { return }
            if browser.libraryOpen { SpaceSwipe.shared.closeLibrary(browser) }
            browser.launch()
        })
        return menu
    }

    private static func item(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(Do.go), keyEquivalent: "")
        let does = Do(run)
        item.target = does
        // The target is weak: the item keeps it.
        item.representedObject = does
        return item
    }

    /// An address on the clipboard, if that is what it holds: a link, or a
    /// name with a dot and no spaces. Words to search for are not offered.
    static func pasted(for browser: Browser) -> URL? {
        let text = (board.string(forType: .string) ?? board.string(forType: .URL) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count < 4096, !text.contains(where: \.isWhitespace) else { return nil }
        if let url = Address.link(text), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
           url.host?.isEmpty == false {
            return url
        }
        guard text.contains("."), !text.hasPrefix("."), !text.hasSuffix(".") else { return nil }
        guard let url = Address.link("https://" + text), let host = url.host, host.contains(".") else { return nil }
        return url
    }

    private final class Do: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func go() { run() }
    }
}
