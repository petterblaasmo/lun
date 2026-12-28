import Foundation

// A pinned row put down shows a cross under the pointer (SideRow, RowEnd):
// one click takes the pin away for good, as the tab menu's Delete does,
// where that took a right-click and a menu (#302). One click is easily made
// by mistake, so ⌘Z just after it puts the pin back as it was: asleep, in
// its place and its folder, with its letter, its page and its name, rather
// than a tab in front as ⇧⌘T brings it.

/// What the button at the end of a row does, under the pointer.
enum RowEnd: Hashable {
    /// Nothing to do: no button.
    case none
    /// The tab closes: a cross.
    case close
    /// The page is let go and the row stays: a minus, as Arc's pins say it.
    case putDown
    /// A pin already put down goes for good: a cross, as a grouped row put
    /// away goes for good with its cross (Browser.closeTab).
    case removePin

    /// `putsAway` is Browser.putsAway, read when the row was made; `asleep`
    /// is read from the tab as the row is drawn. A pin pinned with its pair
    /// put down keeps no button: Delete closes both its pages, and ⌘Z could
    /// bring only one back.
    static func of(pinned: Bool, asleep: Bool, paired: Bool, putsAway: Bool) -> RowEnd {
        if pinned { return !asleep ? .putDown : paired ? .none : .removePin }
        return putsAway && !asleep ? .putDown : .close
    }

    var symbol: String { self == .putDown ? "minus" : "xmark" }
}

extension Browser {
    /// A pin its row's cross took away, while ⌘Z may still put it back. Tied
    /// to the close that took it (lastClose): whatever lets that close go,
    /// a key, a click, anything else done, lets this go with it.
    struct RemovedPin {
        let ghost: Ghost.ID
        let at: Int
        let letter: String
        /// Where it was put down, which it wakes at.
        let page: URL
        let home: URL?
        let pinID: UUID?
        let pinTitle: String?
        let title: String
        let name: String?
        let listed: Bool
        let folder: UUID?
        let everywhere: Bool
    }

    static var removedPin: RemovedPin?

    /// The cross on a pinned row put down: unpinned and closed, as Delete
    /// does it, so ⇧⌘T still has it; and kept for ⌘Z as the pin it was.
    func removePin(_ tab: Tab) {
        guard let letter = tab.pin, tab.asleep, pinnedPair(of: tab) == nil,
              let at = tabs.firstIndex(where: { $0.id == tab.id }),
              let page = tab.pending ?? tab.address else { return }
        let home = tab.home, pinID = tab.pinID, pinTitle = tab.pinTitle, title = tab.title
        let name = tab.name, listed = tab.listed, folder = tab.pinFolder, everywhere = tab.everywhere
        unpin(tab)
        close(tab)
        announce("Pin removed", undo: true)
        guard let last = Browser.lastClose, last.browser === self, let ghost = ghosts.last, ghost.id == last.ghost else { return }
        Browser.removedPin = RemovedPin(ghost: ghost.id, at: at, letter: letter, page: page, home: home, pinID: pinID,
                                        pinTitle: pinTitle, title: title, name: name, listed: listed,
                                        folder: folder, everywhere: everywhere)
    }

    /// ⌘Z just after removePin: the pin as it was, asleep where it stood,
    /// you left on the tab you are on. `ghost` is the close's, gone from
    /// ⇧⌘T now that the pin is back: its page's history comes with it.
    func putBack(_ removed: RemovedPin, ghost: Ghost?) {
        objectWillChange.send()
        let tab = Tab(configuration: Web.configuration(space: spaceID))
        prepare(tab)
        tab.restore(url: removed.page, title: removed.title, name: removed.name, state: ghost?.keepsake?.state)
        tab.mutedByHand = ghost?.muted ?? false
        tab.pin = removed.letter
        tab.home = removed.home
        tab.pinID = removed.pinID
        tab.pinTitle = removed.pinTitle
        tab.listed = removed.listed
        // Its folder, while there is still one to go back into.
        tab.pinFolder = removed.folder.flatMap { id in pinFolders.contains { $0.id == id } ? id : nil }
        // Back among the pins every space shows, and so in every space again.
        tab.everywhere = removed.everywhere && prefs.showsSharedPins
        insert(tab, at: removed.at)
        writeSession(now: true)
    }
}
