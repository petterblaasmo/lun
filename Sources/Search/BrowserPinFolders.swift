import Foundation

// Folders among the pinned rows, as the column and the menus use them (see
// PinFolders.swift for what they are and where they are kept). Only rows of
// this space's own go in one; the row's order on disk is the order drawn.

/// One line of the pinned rows as the column draws it.
enum PinRowLine: Identifiable {
    case folder(PinFolder, depth: Int)
    case pin(Tab, depth: Int)
    /// A live folder's post (LiveFolders.swift).
    case item(FeedItem, folder: UUID, depth: Int)

    var id: UUID {
        switch self {
        case .folder(let folder, _): folder.id
        case .pin(let tab, _): tab.id
        case .item(let item, _, _): item.id
        }
    }

    /// For the bench: what it is, how far in, and what it says.
    @MainActor var described: [Any] {
        switch self {
        case .folder(let folder, let depth): ["folder", depth, folder.name, folder.collapsed]
        case .pin(let tab, let depth): ["pin", depth, tab.name ?? tab.title, false]
        case .item(let item, _, let depth): ["item", depth, item.title, false]
        }
    }
}

extension Browser {
    /// This space's pin folders. None in a private window, which keeps no
    /// pins: its home space's folders showed there, empty (#728).
    var pinFolders: [PinFolder] { isPrivate ? [] : PinFolders.folders(spaceID) }

    /// Whether the pinned rows are drawn in folders now: the switch on, the
    /// rows shown, and a folder to draw. With none, the rows are drawn as
    /// they always were.
    var showsPinFolderRows: Bool { layout.showsPinFolders && !pinFolders.isEmpty }

    /// The pinned rows as the folders count them: each with the folder
    /// it is in, a pin every space shows at the top.
    var pinRowPlaces: [(id: UUID, folder: UUID?)] {
        listedPins.map { ($0.id, $0.everywhere ? nil : $0.pinFolder) }
    }

    /// A folded folder's pages as its peek lists them (PinTree.peek), none
    /// while Peek into folded folders is off. A page on screen is being
    /// looked at now, as the session counts it.
    func folderPeek(_ id: UUID) -> [Tab] {
        guard prefs.pinFolderPeek, showsPinFolderRows else { return [] }
        let rows = listedPins.filter { !$0.everywhere }
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let visible = visibleTabIDs
        let now = Date()
        let pins = rows.map { tab -> (id: UUID, folder: UUID?, looked: Date?) in
            let looked: Date? = visible.contains(tab.id) ? now : (tab.looked ? tab.touched : nil)
            return (tab.id, tab.pinFolder, looked)
        }
        return PinTree.peek(id, pins: pins, folders: pinFolders).compactMap { byID[$0] }
    }

    /// The pinned rows as drawn, folders and all.
    func pinRowLines() -> [PinRowLine] {
        Browser.pinRowLines(listedPins, folders: pinFolders, showing: activeID)
    }

    /// `showing`: the tab in front, drawn even inside a folded folder. So
    /// is every pin holding its page; one at rest (put down with ⌘W, or not
    /// opened since launch) folds away with its folder.
    static func pinRowLines(_ rows: [Tab], folders: [PinFolder], showing: Tab.ID?) -> [PinRowLine] {
        let byID = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return PinTree.lines(pins: rows.map { ($0.id, $0.everywhere ? nil : $0.pinFolder) },
                             folders: folders, showing: showing,
                             open: Set(rows.filter { !$0.asleep }.map(\.id)))
            .compactMap { line -> PinRowLine? in
                switch line {
                case .folder(let folder, let depth): return .folder(folder, depth: depth)
                case .pin(let id, let depth): return byID[id].map { .pin($0, depth: depth) }
                case .item(let item, let folder, let depth): return .item(item, folder: folder, depth: depth)
                }
            }
    }

    /// A row's pins with the rows in the order their folders draw them:
    /// the squares as they are, the rows every space shows first (see
    /// keepBlocks), then this space's own in folder order, then the rest.
    static func arrangedPins(_ row: [Tab], folders: [PinFolder]) -> [Tab] {
        let pinned = row.filter { $0.pin != nil && !$0.shy }
        let loose = row.filter { $0.pin == nil || $0.shy }
        let rows = pinned.filter(\.listed)
        let own = rows.filter { !$0.everywhere }
        let byID = Dictionary(own.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ordered = PinTree.orderedIDs(own.map { ($0.id, $0.pinFolder) }, folders: folders).compactMap { byID[$0] }
        return pinned.filter { !$0.listed } + rows.filter(\.everywhere) + ordered + loose
    }

    /// The row put in folder order, when it isn't.
    func arrangePinFolders() {
        guard prefs.pinFolders else { return }
        let row = Browser.arrangedPins(tabs, folders: pinFolders)
        rearrangeTabs(row)
    }

    private func savePinFolders(_ folders: [PinFolder]) {
        // A private window sees none (pinFolders), so whatever it would
        // write is the home space's folders less all of them.
        guard !isPrivate else { return }
        objectWillChange.send()
        PinFolders.set(spaceID, folders, from: self)
    }

    /// Whether a pin can go in a folder: a row of this space's own.
    func takesFolder(_ tab: Tab) -> Bool {
        // A split pinned whole stays at the top of the rows: a folder's
        // lines hold one page each.
        tab.pin != nil && tab.listed && !tab.everywhere && !tab.shy && pinnedPair(of: tab) == nil
    }

    /// New Folder: inside `parent`, or beside `tab` in the folder it is in,
    /// holding it. Its name arrives selected, as a new group's does, unless
    /// `rename` is false. Nil when no folder may be made there.
    @discardableResult
    func newPinFolder(named name: String = "New Folder", in parent: UUID? = nil, holding tab: Tab? = nil,
                      rename: Bool = true) -> UUID? {
        guard !isPrivate else { return nil }
        var folders = pinFolders
        if let tab, !takesFolder(tab) { return nil }
        let asked = parent != nil
        var parent = parent ?? tab?.pinFolder
        if let at = parent, !folders.contains(where: { $0.id == at }) { parent = nil }
        // Where no folder may be made (a live one): beside it, one level
        // up. Asked for inside it: none.
        if let at = parent, !PinTree.canMake(in: at, in: folders) {
            if asked { return nil }
            parent = folders.first { $0.id == at }?.parent
        }
        guard PinTree.canMake(in: parent, in: folders) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let made = PinFolder(id: UUID(), name: trimmed.isEmpty ? "New Folder" : trimmed, parent: parent)
        folders.append(made)
        savePinFolders(folders)
        if let tab {
            movePin(tab, into: made.id)
        } else {
            arrangePinFolders()
            writeSession(now: true)
        }
        if rename { editingPinFolder = made.id }
        return made.id
    }

    func renamePinFolder(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var folders = pinFolders
        guard !trimmed.isEmpty, let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].name = String(trimmed.prefix(200))
        savePinFolders(folders)
    }

    /// Folded or opened, here and in every window.
    func setPinFolderFolded(_ id: UUID, _ folded: Bool) {
        var folders = pinFolders
        guard let index = folders.firstIndex(where: { $0.id == id }), folders[index].collapsed != folded else { return }
        folders[index].collapsed = folded
        savePinFolders(folders)
    }

    func togglePinFolder(_ id: UUID) {
        guard let folder = pinFolders.first(where: { $0.id == id }) else { return }
        setPinFolderFolded(id, !folder.collapsed)
    }

    /// The folder and every folder inside it, however deep.
    func pinFolderSubtree(_ id: UUID) -> Set<UUID> {
        let folders = pinFolders
        var ids: Set<UUID> = [id]
        var grew = true
        while grew {
            grew = false
            for folder in folders where !ids.contains(folder.id) {
                if let parent = folder.parent, ids.contains(parent) {
                    ids.insert(folder.id)
                    grew = true
                }
            }
        }
        return ids
    }

    /// Whether the folder, or one inside it, holds a pin: Delete Folder and
    /// Pins is offered only then.
    func hasPins(inFolder id: UUID) -> Bool {
        let subtree = pinFolderSubtree(id)
        return tabs.contains { $0.pin != nil && $0.pinFolder.map(subtree.contains) == true }
    }

    /// Delete Folder: what it held, folders and pins, goes up into the
    /// folder that held it, where it was. No pin is closed.
    ///
    /// `deletingPins`, Delete Folder and Pins (#839): the folder, the folders
    /// in it and every pin inside them go, closed as one act so that one
    /// ⇧⌘T brings all their pages back as tabs.
    func deletePinFolder(_ id: UUID, deletingPins: Bool = false) {
        let folders = pinFolders
        guard let gone = folders.first(where: { $0.id == id }) else { return }
        guard deletingPins else {
            if editingPinFolder == id { editingPinFolder = nil }
            LiveFolders.forget(id)
            savePinFolders(PinTree.dissolving(id, pins: pinRowPlaces, folders: folders))
            for tab in tabs where tab.pinFolder == id { tab.pinFolder = gone.parent }
            arrangePinFolders()
            writeSession(now: true)
            return
        }
        let subtree = pinFolderSubtree(id)
        if let editing = editingPinFolder, subtree.contains(editing) { editingPinFolder = nil }
        for removed in subtree { LiveFolders.forget(removed) }
        savePinFolders(folders.filter { !subtree.contains($0.id) })
        let doomed = tabs.filter { $0.pin != nil && $0.pinFolder.map(subtree.contains) == true }
        let onScreen = visibleTabIDs
        closingTogether(.tabs) { _ in
            // The ones out of sight first, so none inside the folder is
            // brought to the front only to be closed right after.
            for tab in doomed where !onScreen.contains(tab.id) && tabs.contains(where: { $0.id == tab.id }) {
                deletePin(tab)
            }
            for tab in doomed where onScreen.contains(tab.id) && tabs.contains(where: { $0.id == tab.id }) {
                deletePin(tab)
            }
        }
        arrangePinFolders()
        writeSession(now: true)
    }

    /// A folder into another (nil: the top), if it fits there: after the
    /// folders there.
    func movePinFolder(_ id: UUID, into parent: UUID?) {
        guard let folder = pinFolders.first(where: { $0.id == id }), folder.parent != parent else { return }
        movePinFolder(id, to: PinTree.FolderPlace(parent: parent))
    }

    /// A folder carried by its heading and let go (PinTree.folderPlace):
    /// into another, out to the top, or before another folder, if it fits.
    func movePinFolder(_ id: UUID, to place: PinTree.FolderPlace) {
        let folders = pinFolders
        guard PinTree.canMove(id, into: place.parent, in: folders) else { return }
        let moved = PinTree.moving(id, to: place, in: folders, pins: pinRowPlaces)
        guard moved != folders else { return }
        savePinFolders(moved)
        arrangePinFolders()
        writeSession(now: true)
    }

    /// A pinned row into a folder (nil: the top), beside `anchor`, or at the
    /// end of that folder's pins (see movePins).
    func movePin(_ tab: Tab, into folder: UUID?, anchor: Tab.ID? = nil, after: Bool = false) {
        movePins([tab], into: folder, anchor: anchor, after: after)
    }

    /// A pin let go at a place the column worked out (PinTree.place).
    /// Carried with the other rows picked with it (see carried), they all
    /// go, in their order (idea 1092).
    func movePin(_ tab: Tab, to place: PinTree.Place) {
        movePins(carried(with: tab), into: place.folder, anchor: place.anchor, after: place.after)
    }

    // MARK: - a pin moved from the keys

    /// The pin in front one step up or down (nudgeTab), a split pinned whole
    /// as one, and the pins picked with it along, as a drag takes them. It
    /// stays among its own: in its folder, and with the pins every space
    /// shows or with this space's, which keep apart (see keepBlocks). One
    /// press is one step for ⌘Z.
    func nudgePin(_ tab: Tab, _ direction: Int) {
        if tab.listed, showsPinFolderRows { return nudgePinLine(tab, direction) }
        let going = Set(carried(with: tab).map(\.id))
        let lead = split(for: tab)?.left ?? tab.id
        // The pins as drawn, squares or flat rows, less what goes along:
        // the next one is then always one it is seen to pass.
        let run = (tab.listed && layout.showsPinRows ? listedPins : squarePins)
            .filter { standsInRow($0) && ($0.id == lead || !going.contains($0.id)) }
        guard let from = run.firstIndex(where: { $0.id == lead }), run.indices.contains(from + direction) else { return }
        let next = run[from + direction]
        // With the rows drawn as squares their folders aren't seen, but they
        // still hold the order: past the folder's last pin, the next launch
        // would put it back.
        let folders = prefs.pinFolders ? Set(pinFolders.map(\.id)) : []
        func folder(_ pin: Tab) -> UUID? {
            guard pin.listed, !pin.everywhere, let id = pin.pinFolder, folders.contains(id) else { return nil }
            return id
        }
        guard next.everywhere == tab.everywhere, folder(next) == folder(tab),
              let place = tabs.firstIndex(where: { $0.id == next.id }) else { return }
        undoableMove { move(tab, to: place) }
    }

    /// The same among the folders: past the next line at its level, a pin or
    /// a folder with all it holds. Only past a line that is drawn: a pin at
    /// rest in a folded folder is no step anyone sees.
    private func nudgePinLine(_ tab: Tab, _ direction: Int) {
        guard let (folder, level) = PinTree.levels(pins: pinRowPlaces, folders: pinFolders)
            .first(where: { $0.value.contains(.pin(tab.id)) }) else { return }
        let here = Set(level.map(\.id))
        let going = carried(with: tab).filter { here.contains($0.id) && $0.everywhere == tab.everywhere }
        let ids = Set(going.map(\.id))
        let drawn = Set(pinRowLines().map(\.id))
        let steps = level.filter { $0.id == tab.id || (drawn.contains($0.id) && !ids.contains($0.id)) }
        guard let from = steps.firstIndex(of: .pin(tab.id)), steps.indices.contains(from + direction) else { return }
        var anchor = steps[from + direction].id
        if let next = tabs.first(where: { $0.id == anchor }) {
            guard next.everywhere == tab.everywhere else { return }
            // Past every page of a split pinned whole, never in between them.
            if let pair = pinnedPair(of: next) { anchor = direction > 0 ? pair.right : pair.left }
        }
        settlePins(going, into: folder, anchor: anchor, after: direction > 0)
    }
}
