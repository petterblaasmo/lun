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
// still open, or the sizes there were.
//
// And a coding agent's plan you said yes to (AgentArrange): names and all,
// the tabs it put into Archived Tabs open again where they were, whatever
// that setting says. The line that says it is done undoes it too, for as
// long as it is up and nothing in the row has changed.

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
        /// `arrange`: a coding agent's plan, carried out.
        enum Kind { case move, split, resize, arrange }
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
        /// The names you or a plan gave the tabs, for a plan alone.
        var names: [Tab.ID: String?] = [:]
        /// The tabs a plan put into Archived Tabs.
        var away: Away?

        struct Away {
            /// Closed as one (closingTogether), and how many.
            let batch: UUID
            let count: Int
            let archive: Archive.Step
        }
    }

    /// The last move, while it is the last thing done: any key but ⌘Z, a
    /// click or a close forgets it, as they forget a close (lastClose).
    static var lastMove: MoveUndo?
    private static var moving = false

    /// The row as compared for ⌘Z: order, groups, folders and splits; for a
    /// split or its sizes the tab in front too, as for a close (closeScene),
    /// whichever page of a split has the keys. For a plan, what it can
    /// change: the names too, but not which groups are folded, which undoing
    /// it leaves as they are.
    private func moveScene(_ kind: MoveUndo.Kind) -> [String] {
        if kind == .arrange {
            return [spaceID.uuidString] + tabs.map { "\($0.id)/\($0.groupID?.uuidString ?? "")/\($0.name ?? "")" }
                + tabGroups.map { "\($0.id)/\($0.name)/\($0.colour ?? 0)/\($0.parent?.uuidString ?? "")" }
                + splits.map { "\($0.id)/\($0.tabs.map(\.uuidString))/\($0.sizes)" }
        }
        return [spaceID.uuidString] + tabs.map { "\($0.id)/\($0.groupID?.uuidString ?? "")/\($0.pinFolder?.uuidString ?? "")" }
            + tabGroups.map { "\($0.id)/\($0.collapsed)" } + pinFolders.map { "\($0.id)/\($0.parent?.uuidString ?? "")" }
            + splits.map { "\($0.id)/\($0.tabs.map(\.uuidString))/\($0.sizes)" }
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
        if kind == .arrange { before.names = Dictionary(tabs.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }) }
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
        let step = before.id
        DispatchQueue.main.async { [weak self] in
            guard let self, Browser.lastMove?.id == step else { return }
            Browser.lastMove?.scene = self.moveScene(kind)
        }
    }

    var canUndoMove: Bool { Browser.lastMove.map(canUndo) ?? false }

    /// Whether a move is still the last thing that changed the row, and the
    /// tabs a plan archived are still there to bring back.
    func canUndo(_ last: MoveUndo) -> Bool {
        guard last.browser === self, last.space == spaceID, last.scene == moveScene(last.kind) else { return false }
        guard let away = last.away else { return true }
        return ghosts.filter { $0.batch == away.batch }.count == away.count
    }

    /// ⌘Z, just after a move: every tab it moved back where it was. After a
    /// split, the tab that was in front is again.
    func undoMove() {
        if let last = Browser.lastMove { undo(last) }
    }

    /// The same for a move kept by the line that said it (announcedUndo).
    func undo(_ move: MoveUndo) {
        guard canUndo(move) else { return }
        Browser.lastMove = nil
        objectWillChange.send()
        // A private window's move saw no folders: none to put back. Nor does
        // a plan touch any.
        if !isPrivate, move.kind != .arrange { PinFolders.set(spaceID, move.folders, from: self) }
        if move.kind == .arrange {
            // Folded or not as they are now: you may have since.
            let folded = Dictionary(tabGroups.map { ($0.id, $0.collapsed) }, uniquingKeysWith: { a, _ in a })
            tabGroups = move.groups.map { group in
                var group = group
                group.collapsed = folded[group.id] ?? group.collapsed
                return group
            }
        } else {
            tabGroups = move.groups
        }
        let last = bringBack(move)
        for tab in tabs {
            if let group = last.groupOf[tab.id] { tab.groupID = group }
            if last.kind != .arrange, let folder = last.folderOf[tab.id] { tab.pinFolder = folder }
            if let name = last.names[tab.id] { tab.name = name }
        }
        let were = Set(last.row)
        if last.kind == .split {
            takeBackPins(last.pins, standIns: Set(tabs.filter { $0.pin != nil && !were.contains($0.id) }.map(\.id)))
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
        case .arrange: announce("Tabs put back")
        }
    }

    /// The tabs a plan archived, open again, asleep and with their own
    /// history, and out of the archive; the step by the tabs they are now.
    private func bringBack(_ last: MoveUndo) -> MoveUndo {
        guard let away = last.away else { return last }
        let back = reopen(batch: away.batch).mapValues(\.id)
        archive.undo(away.archive)
        func now(_ id: Tab.ID) -> Tab.ID { back[id] ?? id }
        func kept<T>(_ of: [Tab.ID: T]) -> [Tab.ID: T] { Dictionary(of.map { (now($0.key), $0.value) }, uniquingKeysWith: { a, _ in a }) }
        let splits = last.splits.map { split in
            var split = split
            split.tabs = split.tabs.map(now)
            split.focused = split.focused.map(now)
            return split
        }
        var step = MoveUndo(kind: last.kind, browser: last.browser, space: last.space, row: last.row.map(now),
                            groupOf: kept(last.groupOf), folderOf: kept(last.folderOf), groups: last.groups, folders: last.folders,
                            splits: splits, pins: last.pins, active: last.active)
        step.names = kept(last.names)
        return step
    }

    /// Pinned rows into a folder (nil: the top) together, in the order the
    /// row has them: beside `anchor`, a pin or a folder there, or at the
    /// end of that folder. The folders keep their places among the pins
    /// that stay (PinTree.placing). Those that can't go in a folder stay
    /// where they are.
    func movePins(_ pins: [Tab], into folder: UUID?, anchor: UUID? = nil, after: Bool = false) {
        let ids = Set(pins.map(\.id))
        let moving = tabs.filter { ids.contains($0.id) && takesFolder($0) }
        guard !moving.isEmpty else { return }
        undoableMove {
            // Never into a live folder: what it holds is its feed's.
            let folder = folder.flatMap { id in pinFolders.contains { $0.id == id && !$0.isLive } ? id : nil }
            objectWillChange.send()
            let placed = PinTree.placing(moving.map(\.id), at: PinTree.Place(folder: folder, anchor: anchor, after: after),
                                         pins: pinRowPlaces, folders: pinFolders)
            for tab in moving { tab.pinFolder = folder }
            if !isPrivate, placed.folders != pinFolders { PinFolders.set(spaceID, placed.folders, from: self) }
            // The rows' places in the row, filled in their new order.
            let order = Dictionary(placed.pins.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
            let rows = tabs.filter { order[$0.id] != nil }.sorted { order[$0.id] ?? 0 < order[$1.id] ?? 0 }
            var next = rows.makeIterator()
            rearrangeTabs(tabs.map { order[$0.id] == nil ? $0 : next.next() ?? $0 })
            arrangePinFolders()
            writeSession(now: true)
        }
    }

    /// Tabs into a group (nil: out of their groups) together, as the tab
    /// menu's Move to Group does: each keeps its place among the others.
    func move(_ several: [Tab], toGroup id: UUID?) {
        undoableMove {
            for tab in several { move(tab, toGroup: id) }
        }
    }

    /// The tab menu's Move to Group › New Group: a group holding these, in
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
