import Foundation

// A pin carried along the others, across the top or in the grid of squares,
// and let go: where it would stay, before it is let go, and the move itself.
//
// The pins' order isn't free. The squares are ahead of the rows, of each kind
// the ones every space shows are ahead of the space's own (keepBlocks), and
// the space's own rows stand in the order their folders draw them
// (arrangedPins). A pin put anywhere else was back in its block at the next
// save, or in its folder's place at the next launch, after having been shown
// where it was let go. So a carried pin is only ever shown where it holds
// (pinPlace), and what holds a place it is let go in is changed with it: its
// kind, and its folder.

extension Browser {
    /// A place among the other pins a carried one would keep.
    struct PinSpot {
        /// It and those picked with it, in the row's order.
        let moving: [Tab]
        /// The pin it lands beside, of those that stay.
        let anchor: Tab
        let after: Bool
        let listed: Bool
        /// Where the folders have it, a pin or a folder by its tab's or its
        /// own id. Nil where they hold nothing: a square, no folder made.
        let place: PinTree.Place?
    }

    /// What goes along with a carried pin (see carried): those the same
    /// spaces show, as the others stand in a block of their own.
    private func carriedPins(with tab: Tab) -> [Tab] {
        carried(with: tab).filter { $0.pin != nil && $0.everywhere == tab.everywhere }
    }

    /// The pin carried to `index` among the tabs as displayed, or nil where
    /// it would not stay.
    private func pinSpot(_ tab: Tab, at index: Int) -> PinSpot? {
        let shown = displayedTabs
        let lead = split(for: tab)?.left ?? tab.id
        guard tab.pin != nil, shown.indices.contains(index),
              let from = shown.firstIndex(where: { $0.id == lead }), from != index else { return nil }
        var moving = carriedPins(with: tab)
        let ids = Set(moving.map(\.id))
        // Beside the pin nearest the drop that stays put: with several
        // picked, the place dropped on may be one of their own.
        let after = from < index
        let passed = after ? Array(shown[(from + 1)...index].reversed()) : Array(shown[index..<from])
        guard let anchor = passed.first(where: { !ids.contains($0.id) }), anchor.pin != nil else { return nil }
        // With the rows shown a square goes among squares and a row among
        // rows; the menu moves one between them. With them off every pin is
        // drawn a square, and one carried across the hidden line is the kind
        // it lands among.
        let listed = anchor.listed
        guard listed == tab.listed || !layout.showsPinRows else { return nil }
        // A split pinned whole is rows (see pin).
        let whole = pinnedPair(of: tab) != nil
        guard listed || !whole else { return nil }
        if !listed { moving.removeAll { pinnedPair(of: $0) != nil } }

        let others = shown.filter { $0.pin != nil && !ids.contains($0.id) }
        guard let beside = others.firstIndex(where: { $0.id == anchor.id }) else { return nil }
        let at = after ? beside + 1 : beside
        let ahead = others[..<at].filter { $0.listed == listed }, behind = others[at...].filter { $0.listed == listed }
        if prefs.showsSharedPins {
            guard tab.everywhere ? ahead.allSatisfy(\.everywhere) : !behind.contains(where: \.everywhere) else { return nil }
        }

        var place: PinTree.Place?
        let folders = pinFolders
        if listed, prefs.pinFolders, !folders.isEmpty {
            // Beside those of its own block: the others hold no place for it.
            func neighbour(_ pin: Tab?) -> PinTree.Neighbour? {
                guard let pin, pin.everywhere == tab.everywhere else { return nil }
                return PinTree.Neighbour(id: pin.id, folder: pin.everywhere ? nil : pin.pinFolder)
            }
            let found = PinTree.place(between: neighbour(ahead.last), and: neighbour(behind.first),
                                      from: whole || tab.everywhere ? nil : tab.pinFolder, folders: folders)
            if found.folder != nil {
                // No split goes in a folder: its lines hold one page each.
                guard !whole else { return nil }
                moving.removeAll { pinnedPair(of: $0) != nil }
            }
            place = found
        }
        return PinSpot(moving: moving, anchor: anchor, after: after, listed: listed, place: place)
    }

    /// Where a pin carried to `index` among the tabs as displayed would
    /// stay: there, or the nearest place on the way back that holds, its own
    /// if none does. What is shown while it is carried.
    func pinPlace(_ tab: Tab, at index: Int) -> Int {
        let shown = displayedTabs
        let lead = split(for: tab)?.left ?? tab.id
        guard let from = shown.firstIndex(where: { $0.id == lead }) else { return index }
        var at = min(max(0, index), shown.count - 1)
        while at != from, pinSpot(tab, at: at) == nil { at += at < from ? 1 : -1 }
        return at
    }

    /// The row with those moving put beside the anchor.
    private func row(putting spot: PinSpot) -> [Tab] {
        let ids = Set(spot.moving.map(\.id))
        var row = tabs.filter { !ids.contains($0.id) }
        guard let at = row.firstIndex(where: { $0.id == spot.anchor.id }) else { return tabs }
        row.insert(contentsOf: spot.moving, at: spot.after ? at + (split(for: spot.anchor)?.tabs.count ?? 1) : at)
        return row
    }

    /// A pin carried to `index` among the tabs as displayed and put down at
    /// the nearest place it stays (pinPlace). `byHand`: one step for ⌘Z.
    func movePin(_ tab: Tab, along index: Int, byHand: Bool) {
        // Asked for by an extension, a place among the other kind, or past
        // the pins, is refused: only a drag shows the nearest one first.
        if !byHand {
            let shown = displayedTabs
            guard shown.indices.contains(index), shown[index].pin != nil,
                  shown[index].listed == tab.listed || !layout.showsPinRows else { return }
        }
        guard let spot = pinSpot(tab, at: pinPlace(tab, at: index)) else { return }
        if byHand { undoableMove { put(spot) } } else { put(spot) }
    }

    private func put(_ spot: PinSpot) {
        let row = row(putting: spot)
        for tab in spot.moving {
            if tab.listed != spot.listed { tab.listed = spot.listed }
            // A square is in no folder (see PinFolders.swift).
            if !spot.listed { tab.pinFolder = nil }
        }
        if let place = spot.place {
            settlePins(spot.moving, into: place.folder, anchor: place.anchor, after: place.after)
        } else {
            rearrangeTabs(row)
        }
        rememberSession()
    }

    // MARK: - along the grid of squares

    /// The squares as they stand with a pin carried to `place` (gridPlace):
    /// drawn while it is carried, the row itself moved once, when it is let
    /// go. Moved at every square passed, it was saved half way there, and a
    /// row drawn as a square went into each folder it was carried over.
    func squares(carrying tab: Tab.ID, to place: Int) -> [Tab] {
        guard let tab = tabs.first(where: { $0.id == tab }), let spot = pinSpot(tab, at: place) else { return squarePins }
        let rows = layout.showsPinRows
        return row(putting: spot).filter { $0.pin != nil && !($0.listed && rows) }
    }

    /// Where a pin carried over the square at `index` would stay, among the
    /// tabs as displayed: with the rows drawn as squares, each page of a
    /// split pinned whole has one.
    func gridPlace(_ tab: Tab, over index: Int) -> Int? {
        let squares = squarePins
        guard squares.indices.contains(index) else { return nil }
        let id = split(for: squares[index])?.left ?? squares[index].id
        return displayedTabs.firstIndex { $0.id == id }.map { pinPlace(tab, at: $0) }
    }
}

extension PinTree {
    /// A pin beside a carried one, and the folder it is in.
    struct Neighbour {
        let id: UUID
        let folder: UUID?
    }

    /// The place among the folders for a pin let go between two others in a
    /// run that draws no folder: in its own folder still, at either end of it
    /// or inside; else in the innermost folder holding both, so strictly
    /// between two pins of one folder it joins that, and out past its own it
    /// leaves it. `from`: the folder it was in.
    static func place(between above: Neighbour?, and below: Neighbour?, from own: UUID?, folders: [PinFolder]) -> Place {
        let folders = sanitized(folders)
        let real = Set(folders.filter { !$0.isLive }.map(\.id))
        // The folders around a pin, the outermost first.
        func path(_ folder: UUID?) -> [UUID] {
            guard let folder, real.contains(folder) else { return [] }
            return ancestors(of: folder, in: folders).reversed() + [folder]
        }
        let over = path(above?.folder), under = path(below?.folder), mine = path(own)
        var into = Array(zip(over, under).prefix { $0 == $1 }.map(\.0))
        if let home = mine.last, over.contains(home) || under.contains(home), mine.starts(with: into) { into = mine }
        // What holds the neighbour at that level: itself, or the folder there.
        func entry(_ pin: Neighbour?, _ path: [UUID]) -> UUID? {
            guard let pin, path.starts(with: into) else { return nil }
            return path.count > into.count ? path[into.count] : pin.id
        }
        if let anchor = entry(above, over) { return Place(folder: into.last, anchor: anchor, after: true) }
        return Place(folder: into.last, anchor: entry(below, under))
    }
}
