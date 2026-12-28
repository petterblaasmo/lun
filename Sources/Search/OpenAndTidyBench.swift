#if BENCH
import AppKit

/// The bench's `openandtidy`, test runs only (Tests/open_and_tidy.py): what
/// opens from the address field and what tidies the column, looked at and
/// done as a hand would, with no menu, window or other app coming up.
@MainActor
enum OpenAndTidyBench {
    static func run(_ request: [String: Any], in browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { answer(["error": "openandtidy only works on a --test run"]); return }
        switch request["action"] as? String ?? "state" {
        case "state": break
        // ⌘T, ⌘L.
        case "newtab": browser.launch()
        case "edit": browser.edit()
        case "away": browser.dismiss()
        // ⌘V in the field that is up, from a pasteboard of the bench's own.
        case "paste":
            guard let field = Bench.addressField(in: (browser.window ?? Links.window)?.contentView) else {
                answer(["error": "no address field is up"]); return
            }
            field.window?.makeFirstResponder(field)
            guard let editor = field.currentEditor() as? NSTextView else { answer(["error": "the address field has no editor"]); return }
            let board = NSPasteboard(name: NSPasteboard.Name("search.bench.openandtidy"))
            board.clearContents()
            board.setString(request["text"] as? String ?? "", forType: .string)
            editor.selectAll(nil)
            let taken = editor.readSelection(from: board)
            board.releaseGlobally()
            guard taken else { answer(["error": "the field took nothing"]); return }
        // Return, and with "aside" ⌘Return, as the field's delegate has it.
        case "return": browser.submit(aside: request["aside"] as? Bool == true)
        // ⌘Z, for the last close or the last move of rows.
        case "undo":
            guard browser.canUndoMove || browser.canUndoClose else { answer(["error": "⌘Z has nothing to undo"]); return }
            if browser.canUndoMove { browser.undoMove() } else { browser.undoClose() }
        // Group Tabs by Site, in a column with no empty space left to click.
        case "group": browser.groupTabsBySite()
        // The browsers macOS names, and what asking costs a menu.
        case "browsers":
            func ms(_ run: () -> Void) -> Double {
                let start = CACurrentMediaTime()
                run()
                return (CACurrentMediaTime() - start) * 1000
            }
            let url = browser.active?.address
            var names: [String] = []
            let menu = (0..<200).map { _ in ms { names = OtherBrowsers(url, from: browser.active)?.apps.map(\.name) ?? [] } }
            answer(["names": names, "menuMs": menu.max() ?? 0, "macOSMs": (0..<5).map { _ in ms { _ = InstalledBrowsers.look() } },
                    "file": titles(of: "File"), "bookmark": url.map { OtherBrowsers.entries($0, in: browser).count } ?? 0])
            return
        // One of them chosen in the File menu, written down only.
        case "choose":
            guard let menu = filled("File")?.items.first(where: { $0.title == "Open in Another Browser" })?.submenu,
                  let at = menu.items.firstIndex(where: { $0.title == request["name"] as? String }) else {
                answer(["error": "no such browser in the menu"]); return
            }
            menu.performActionForItem(at: at)
        default: answer(["error": "openandtidy takes state, newtab, edit, away, paste, return, undo, group, browsers or choose"]); return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (request["wait"] as? Double ?? 0.4)) { answer(state(of: browser)) }
    }

    private static func state(of browser: Browser) -> [String: Any] {
        ["typed": browser.typed, "shown": browser.completed, "picked": browser.picked ?? -1, "launching": browser.launching,
         "offers": browser.offers.map { offer -> [String: Any] in
             ["key": offer.key, "service": offer.newDocument?.service ?? "", "kind": offer.kind.isCommand ? "command" : offer.kind == .search ? "search" : "place",
              "url": offer.kind.isCommand && offer.newDocument == nil ? "" : offer.url.absoluteString]
         },
         "tabs": browser.tabs.map { tab -> [String: Any] in
             ["id": Bench.short(tab), "url": tab.address?.absoluteString ?? "", "asleep": tab.asleep, "private": tab.shy,
              "front": tab.id == browser.activeID, "group": browser.tabGroups.first { $0.id == tab.groupID }?.name ?? ""]
         },
         "groups": browser.tabGroups.map(\.name), "naming": browser.editingGroupID != nil, "reopen": browser.reopenTitle,
         "tidy": TidyTabs.lines(for: browser).map(\.title), "said": browser.announcement ?? "", "handedOff": Browser.handedOff]
    }

    /// A menu of the menu bar with its submenus, filled as SwiftUI does when
    /// it opens.
    private static func filled(_ name: String) -> NSMenu? {
        guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == name })?.submenu else { return nil }
        menu.delegate?.menuNeedsUpdate?(menu)
        for sub in menu.items.compactMap(\.submenu) { sub.delegate?.menuNeedsUpdate?(sub) }
        return menu
    }

    /// Its lines, a submenu's own after it.
    private static func titles(of name: String) -> [String] {
        (filled(name)?.items ?? []).filter { !$0.isSeparatorItem && !$0.isHidden }.map { item in
            item.submenu.map { sub in item.title + " › " + sub.items.map(\.title).joined(separator: " | ") } ?? item.title
        }
    }
}
#endif
