import Foundation

// Several tabs picked in the column (⌘- or ⇧-click, see
// Browser.extendTabSelection) go into a pin folder or a tab group together,
// by a drag or by the tab menu, in the order the column shows them (idea
// 1092). One move of them is one step back: with Settings › Tabs › ⌘Z
// reopens a closed tab on, ⌘Z right after the move puts every one of them
// back where it was, folders and groups as they were, as it does a close.
//
// Tabs put side by side, however it was done, and a divider let go are one
// step back the same way (#1569): apart again where they were, every one
// still open, or the sizes there were. So is a tab group kept as a folder
// (Browser.keepAsFolder): the group again, its pages loose tabs in it.

extension Browser {
    /// What makes a tab the pin it is, to make it that pin again.
    @MainActor
    struct PinMarks {
        let pin: String
        let pinID: UUID?
        let home: URL?
        let listed: Bool
        let everywhere: Bool
        let folder: UUID?
        let name: String?
        let title: String?

        init?(_ tab: Tab) {
            guard let letter = tab.pin else { return nil }
            (pin, pinID, home, listed) = (letter, tab.pinID, tab.home, tab.listed)
            (everywhere, folder, name, title) = (tab.everywhere, tab.pinFolder, tab.name, tab.pinTitle)
        }

        func put(on tab: Tab) {
            (tab.pin, tab.pinID, tab.home, tab.listed) = (pin, pinID, home, listed)
            (tab.everywhere, tab.pinFolder, tab.name, tab.pinTitle) = (everywhere, folder, name, title)
        }
    }

    /// What the row was just before a move: its order, each tab's group and
    /// folder, the space's groups and folders, its splits and its pins.
    struct MoveUndo {
        /// `split`: tabs put side by side. `resize`: a divider moved.
        /// `folder`: a tab group kept as a pin folder.
        enum Kind { case move, split, resize, folder }
        let id = UUID()
        let kind: Kind
        weak var browser: Browser?
        let space: UUID
        let row: [Tab.ID]
        let groupOf: [Tab.ID: UUID?]
        let folderOf: [Tab.ID: UUID?]
        let groups: [TabGroup]
        let folders: [PinFolder]
        let splits: [TabSplit]
        let pins: [Tab.ID: PinMarks]
        let active: Tab.ID?
        /// The row as the move left it: ⌘Z undoes it only while nothing
        /// has changed since.
        var scene: [String] = []
    }

    /// The last move, while it is the last thing done: any key but ⌘Z, a
    /// click or a close forgets it, as they forget a close (lastClose).
    static var lastMove: MoveUndo?
    private static var moving = false

    /// The row as compared for ⌘Z: order, groups, folders, the pins' kinds
    /// and whether every space shows them, and splits; for
    /// anything but a move the tab in front too, as for a close
    /// (closeScene), whichever page of a split has the keys.
    /// A folder counts with the last pin above it: a pin moved past an
    /// empty one changes nothing else.
    private func moveScene(_ kind: MoveUndo.Kind) -> [String] {
        // By the ids the folders know their pins by (pinKeys).
        let rows = tabs.filter { $0.pin != nil && $0.listed }
        let place = Dictionary(Browser.pinKeys(rows).enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        let folders = pinFolders.map { folder in
            let above = (folder.pinsAbove ?? []).compactMap { place[$0] }.max() ?? -1
            return "\(folder.id)/\(folder.parent?.uuidString ?? "")/\(above)"
        }
        return [spaceID.uuidString] + tabs.map { "\($0.id)/\($0.groupID?.uuidString ?? "")/\($0.pinFolder?.uuidString ?? "")/\($0.listed)/\($0.everywhere)" }
            + tabGroups.map { "\($0.id)/\($0.collapsed)" } + folders
            + splits.map { "\($0.id)/\($0.tabs.map(\.uuidString))/\($0.sizes)/\($0.axis)" }
            + (kind == .move ? [] : [(activeSplit?.id ?? activeID)?.uuidString ?? ""])
    }

    /// `change`, kept as one step for ⌘Z when it moved anything. A move
    /// made inside another is part of that one.
    func undoableMove(_ kind: MoveUndo.Kind = .move, _ change: () -> Void) {
        guard !Browser.moving else { return change() }
        var before = MoveUndo(kind: kind, browser: self, space: spaceID, row: tabs.map(\.id),
                              groupOf: Dictionary(tabs.map { ($0.id, $0.groupID) }, uniquingKeysWith: { a, _ in a }),
                              folderOf: Dictionary(tabs.map { ($0.id, $0.pinFolder) }, uniquingKeysWith: { a, _ in a }),
                              groups: tabGroups, folders: pinFolders, splits: splits,
                              pins: Dictionary(tabs.compactMap { tab in PinMarks(tab).map { (tab.id, $0) } },
                                               uniquingKeysWith: { a, _ in a }),
                              active: activeID)
        let was = moveScene(kind)
        Browser.moving = true
        change()
        Browser.moving = false
        let now = moveScene(kind)
        guard now != was else { return }
        before.scene = now
        Browser.lastMove = before
        Browser.lastClose = nil
        // An empty new tab left for the split goes a moment later
        // (dropLeftBlank), which is part of it: read again after that.
        guard kind == .split else { return }
        FirstWeek.shared.used(.split)
        let step = before.id
        DispatchQueue.main.async { [weak self] in
            guard let self, Browser.lastMove?.id == step else { return }
            Browser.lastMove?.scene = self.moveScene(kind)
        }
    }

    var canUndoMove: Bool {
        guard let last = Browser.lastMove, last.browser === self, last.space == spaceID else { return false }
        return last.scene == moveScene(last.kind)
    }

    /// ⌘Z, just after a move: every tab it moved back where it was. After a
    /// split, the tab that was in front is again.
    func undoMove() {
        guard canUndoMove, let last = Browser.lastMove else { return }
        Browser.lastMove = nil
        objectWillChange.send()
        // A pin let go among the favourites had become one: this space's own
        // again first, and out of the other spaces, then back in its place.
        if last.kind == .move {
            for tab in tabs where tab.everywhere && last.pins[tab.id]?.everywhere == false { keepHere(tab) }
        }
        // A private window's move saw no folders: none to put back.
        if !isPrivate { PinFolders.set(spaceID, last.folders, from: self) }
        tabGroups = last.groups
        for tab in tabs {
            if let group = last.groupOf[tab.id] { tab.groupID = group }
            if let folder = last.folderOf[tab.id] { tab.pinFolder = folder }
            // With the rows drawn as squares, a pin moved across the line
            // between the two had become the other kind (see pinSpot).
            if last.kind == .move, tab.pin != nil, let marks = last.pins[tab.id], tab.listed != marks.listed {
                tab.listed = marks.listed
            }
        }
        let were = Set(last.row)
        if last.kind == .split {
            takeBackPins(last.pins, standIns: Set(tabs.filter { $0.pin != nil && !were.contains($0.id) }.map(\.id)))
        }
        if last.kind == .folder {
            // The pages pinned for the folder: loose tabs again.
            for tab in tabs where tab.pin != nil && were.contains(tab.id) && last.pins[tab.id] == nil {
                clearPin(tab)
                armSwipeClose(tab)
            }
        }
        restoreSplits(last.splits)
        let place = Dictionary(last.row.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        // A tab opened since the move (none while it can be undone) keeps
        // its place at the end.
        let row = tabs.enumerated().sorted { a, b in
            (place[a.element.id] ?? last.row.count + a.offset) < (place[b.element.id] ?? last.row.count + b.offset)
        }.map(\.element)
        rearrangeTabs(row)
        arrangePinFolders()
        if last.kind == .split {
            // An empty page given a tab (fill) went with it: the page it
            // was beside, then.
            let front = last.active.map { id in [id] + (last.splits.first { $0.contains(id) }?.others(than: id) ?? []) } ?? []
            if let tab = front.lazy.compactMap({ id in self.tabs.first { $0.id == id } }).first {
                select(tab, unfoldGroup: false)
            }
            // The empty page the split was made with. With words in it, it
            // stays, as a new tab left with words does.
            for tab in tabs where !were.contains(tab.id) && tab.isBlank && tab.draft.isEmpty { close(tab) }
        }
        writeSession(now: true)
        switch last.kind {
        case .move: announce("Move undone")
        case .split: announce("Split undone")
        case .resize: announce("Resize undone")
        case .folder: announce("Folder undone")
        }
    }

    /// Pinned rows into a folder (nil: the top) together, in the order the
    /// row has them: beside `anchor`, a pin or a folder there, or at the
    /// end of that folder. The folders keep their places among the pins
    /// that stay (PinTree.placing). Those that can't go in a folder stay
    /// where they are.
    func movePins(_ pins: [Tab], into folder: UUID?, anchor: UUID? = nil, after: Bool = false) {
        let ids = Set(pins.map(\.id))
        settlePins(tabs.filter { ids.contains($0.id) && takesFolder($0) }, into: folder, anchor: anchor, after: after)
    }

    /// The move itself, for pins known to fit there: the keys (nudgePin)
    /// also take a split pinned whole, and a pin every space shows, past
    /// the lines beside them, which go in no folder.
    func settlePins(_ moving: [Tab], into folder: UUID?, anchor: UUID?, after: Bool) {
        guard !moving.isEmpty else { return }
        undoableMove {
            // Never into a live folder: what it holds is its feed's.
            let folder = folder.flatMap { id in pinFolders.contains { $0.id == id && !$0.isLive } ? id : nil }
            objectWillChange.send()
            // The folders go by the pins' own ids, this by their tabs'.
            let keys = pinRowKeys
            let key = { (tab: Tab.ID) in keys[tab] ?? tab }
            let placed = PinTree.placing(moving.map { key($0.id) },
                                         at: PinTree.Place(folder: folder, anchor: anchor.map(key), after: after),
                                         pins: pinRowPlaces(keys), folders: pinFolders)
            for tab in moving { tab.pinFolder = folder }
            if !isPrivate, placed.folders != pinFolders { PinFolders.set(spaceID, placed.folders, from: self) }
            // The rows' places in the row, filled in their new order.
            let order = Dictionary(placed.pins.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
            let rows = tabs.filter { order[key($0.id)] != nil }.sorted { order[key($0.id)] ?? 0 < order[key($1.id)] ?? 0 }
            var next = rows.makeIterator()
            rearrangeTabs(tabs.map { order[key($0.id)] == nil ? $0 : next.next() ?? $0 })
            arrangePinFolders()
            writeSession(now: true)
        }
    }

    /// Tabs into a group (nil: out of their groups) together, as the tab
    /// menu's Move to › Group does: each keeps its place among the others.
    func move(_ several: [Tab], toGroup id: UUID?) {
        undoableMove {
            for tab in several { move(tab, toGroup: id) }
        }
    }

    /// The tab menu's Move to › New Group: a group holding these, in
    /// their order, named for its editing.
    @discardableResult
    func addTabGroup(containing several: [Tab]) -> UUID? {
        guard let first = several.first else { return nil }
        var made: UUID?
        undoableMove {
            let id = addTabGroup(containing: first)
            made = id
            for tab in several.dropFirst() { move(tab, toGroup: id) }
        }
        return made
    }
}
