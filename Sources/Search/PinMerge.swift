import Foundation

// A space's pins and pin folders between devices (SYNC.md, "Pins and pin
// folders merge one by one"). A list from another device is met with this
// one's pin by pin, against the list iCloud last had as far as this Mac
// knows, as bookmarks are (BookmarkMerge.swift). Taking the newer list whole
// lost a pin made on a Mac that was offline, and closed its page, when
// another Mac changed any pin of that space after it.
//
// ICloudSync asks; nothing here is kept or sent.

extension ICloudMerge {
    /// The records that hold a space's pins or its pin folders.
    static func holdsPins(_ key: String) -> Bool { key.hasPrefix("pins.") || key.hasPrefix("pinfolders.") }

    // MARK: pins

    /// Another device's pins met with ours. `base` is the list iCloud last
    /// had: what is missing from one side and unchanged on the other since
    /// was unpinned. A change beats that. What a pin is comes apart in
    /// groups, each a change of its own: its page, its letter, its name,
    /// where it is filed, its split. One changed on both sides is the newer
    /// list's.
    ///
    /// Nothing is taken for unpinned there when theirs is a lost list
    /// (`isLost`), with no base, or when what would go couldn't be kept
    /// first (`keeps`). What was unpinned here stays so either way.
    static func merge(pins theirs: [PinDef], ours: [PinDef], base: [PinDef]?, theirsNewer: Bool,
                      keeps: Bool = false) -> [PinDef] {
        let before = base ?? [], here = ours
        let theirs = named(theirs, as: before), ours = named(ours, as: before)
        let was = byID(before, \.id), their = byID(theirs, \.id), mine = byID(ours, \.id)
        let lost = isLost(base ?? [], in: theirs), all = lost || keeps
        var chosen = met(theirs: their, ours: mine, base: was, theirsNewer: theirsNewer, keeps: all,
                         both: met(_:_:since:), changed: { pin, before in
            pin.home != before.home || pin.letter != before.letter || pin.name != before.name
                || !samePlace(pin, before) || !sameSplit(pin, before)
        })

        // The same page pinned on both sides since is one pin: iCloud's, so
        // that every Mac lets the same one go. From a lost list, the one
        // everybody had already. One for one: two of a page pinned here on
        // purpose aren't both taken for the one pinned there.
        func new(_ list: [PinDef], not other: [UUID: PinDef]) -> [PinDef] {
            list.filter { was[$0.id] == nil && other[$0.id] == nil && chosen[$0.id] != nil }
        }
        func drop(_ pins: [PinDef], alreadyIn kept: [PinDef]) {
            var homes = kept.reduce(into: [String: Int]()) { $0[$1.home, default: 0] += 1 }
            for pin in pins where homes[pin.home, default: 0] > 0 {
                homes[pin.home]! -= 1
                chosen[pin.id] = nil
            }
        }
        if all {
            drop(new(theirs, not: mine), alreadyIn: ours.filter { was[$0.id] != nil && their[$0.id] == nil && chosen[$0.id] != nil })
        }
        if !keeps { drop(new(ours, not: their), alreadyIn: new(theirs, not: mine)) }

        return named(order(theirs.map(\.id), ours.map(\.id), base: base?.map(\.id), oursLead: lost || !theirsNewer)
            .compactMap { chosen[$0] }, as: here)
    }

    /// `pins`, each split under the id `other` has for the same pins
    /// together. A `pair` only tells which pins stand side by side: a window
    /// gives its splits new ones each time it opens. Taken for a change, one
    /// put back a split unpinned on another Mac, and two Macs would take
    /// turns writing theirs.
    static func named(_ pins: [PinDef], as other: [PinDef]) -> [PinDef] {
        func splits(_ list: [PinDef]) -> [UUID: Set<UUID>] {
            list.reduce(into: [:]) { sets, pin in if let pair = pin.pair { sets[pair, default: []].insert(pin.id) } }
        }
        let theirs = splits(other), ours = splits(pins)
        // Of two versions together (`together`) the later, as `outgoing`.
        let known = other.reduce(into: [Set<UUID>: UUID]()) { ids, pin in if let pair = pin.pair, let set = theirs[pair] { ids[set] = pair } }
        return pins.map { pin in
            var pin = pin
            if let set = pin.pair.flatMap({ ours[$0] }), let pair = known[set] { pin.pair = pair }
            return pin
        }
    }

    /// A space's pins as its record has them: its own, and the ones in the
    /// record (`last`) that this Mac shows in every space now, by id or as
    /// the same page. That list stays on this Mac, so for the others the
    /// pin still is the space's. Left out, it was unpinned on them; or,
    /// three at once, read there as lost and sent back, and left out here
    /// again, without end.
    static func whole(_ own: [PinDef], over last: Data?, everySpace: [PinDef]) -> [PinDef] {
        guard !everySpace.isEmpty, let last = last.flatMap({ decode([PinDef].self, $0) }) else { return own }
        let mine = Set(own.map(\.id)), ids = Set(everySpace.map(\.id)), pages = Set(everySpace.map(\.home))
        let away = last.filter { !mine.contains($0.id) && (ids.contains($0.id) || pages.contains($0.home)) }
        guard !away.isEmpty else { return own }
        let all = byID(away + own, \.id), record = last.map(\.id).filter { all[$0] != nil }
        return order(record, own.map(\.id), base: record, oursLead: true).compactMap { all[$0] }
    }

    /// The pins as they go up over `last`, the record as it was: its splits'
    /// ids stay (`named`).
    static func forCloud(_ pins: [PinDef], over last: Data?) -> [PinDef] {
        guard pins.contains(where: { $0.pair != nil }), let last = last.flatMap({ decode([PinDef].self, $0) }) else { return pins }
        return named(pins, as: last)
    }

    /// Whether `list` is `known` after a loss rather than after somebody
    /// unpinned from it: at least three pins and at least half are missing,
    /// by id and by address. As for bookmarks.
    static func isLost(_ known: [PinDef], in list: [PinDef]) -> Bool {
        let ids = Set(list.map(\.id)), homes = Set(list.map(\.home))
        return isLoss(known.filter { !ids.contains($0.id) && !homes.contains($0.home) }.count, of: known.count)
    }

    private static func isLoss(_ gone: Int, of all: Int) -> Bool { gone >= 3 && gone * 2 >= all }

    private static func samePlace(_ one: PinDef, _ two: PinDef) -> Bool {
        (one.listed == true) == (two.listed == true) && one.folder == two.folder
    }

    private static func sameSplit(_ one: PinDef, _ two: PinDef) -> Bool {
        one.pair == two.pair && one.size == two.size && one.stacked == two.stacked && one.pairName == two.pairName
    }

    /// A pin both sides have: what the newer list changed, and what only
    /// the older one did.
    private static func met(_ newer: PinDef, _ older: PinDef, since before: PinDef) -> PinDef {
        var out = newer
        // Another page beats a new title for the old one: the two go
        // together, and a title may be one the page gave itself.
        if newer.home == before.home,
           older.home != before.home || (newer.title == before.title && newer.titled == before.titled) {
            (out.home, out.title, out.titled) = (older.home, older.title, older.titled)
        }
        if newer.letter == before.letter { out.letter = older.letter }
        if newer.name == before.name { out.name = older.name }
        if samePlace(newer, before) { (out.listed, out.folder) = (older.listed, older.folder) }
        if sameSplit(newer, before) {
            (out.pair, out.size, out.stacked, out.pairName) = (older.pair, older.size, older.stacked, older.pairName)
        }
        return out
    }

    // MARK: pin folders

    /// Another device's folders met with ours, as pins are: a name, the
    /// folder that holds it, its feed and its place among the pins are each
    /// a change of their own. `pins`: every pin this space's lists know, by
    /// which a place is told (`place`). Whether one is folded, and a feed's
    /// posts, stay this Mac's.
    ///
    /// Only its name, its feed or the folder holding it changed keeps one
    /// deleted on the other side; its place moves with the pins around it.
    static func merge(folders theirs: [PinFolder], ours: [PinFolder], base: [PinFolder]?, theirsNewer: Bool,
                      pins: Set<UUID>, keeps: Bool = false) -> [PinFolder] {
        let was = byID(base ?? [], \.id), their = byID(theirs, \.id), mine = byID(ours, \.id)
        let lost = isLost(base ?? [], in: theirs)
        var chosen = met(theirs: their, ours: mine, base: was, theirsNewer: theirsNewer, keeps: lost || keeps,
                         both: { newer, older, before in
            var out = newer
            if newer.name == before.name { out.name = older.name }
            if newer.parent == before.parent { out.parent = older.parent }
            if newer.feed == before.feed { out.feed = older.feed }
            return out
        }, changed: { $0.name != $1.name || $0.parent != $1.parent || $0.feed != $1.feed })

        for (id, our) in mine {
            guard chosen[id] != nil, let their = their[id] else { continue }
            let before = place(was[id]?.pinsAbove, among: pins)
            func moved(_ folder: PinFolder) -> Bool {
                guard let now = place(folder.pinsAbove, among: pins) else { return false }
                return now != before ?? []
            }
            let (newer, older) = theirsNewer ? (their, our) : (our, their)
            chosen[id]!.pinsAbove = moved(newer) ? newer.pinsAbove : moved(older) ? older.pinsAbove : our.pinsAbove
        }
        let list = order(theirs.map(\.id), ours.map(\.id), base: base?.map(\.id), oursLead: lost || !theirsNewer)
            .compactMap { chosen[$0] }
        // Kept, with the folder holding it deleted on the other side, or two
        // each moved into the other: at the top, never nowhere.
        return PinTree.sanitized(adopt(folders: list, local: ours, joining: false))
    }

    static func isLost(_ known: [PinFolder], in list: [PinFolder]) -> Bool {
        let ids = Set(list.map(\.id))
        return isLoss(known.filter { !ids.contains($0.id) }.count, of: known.count)
    }

    /// The pins a folder stands under, among the space's own; none: above
    /// every pin. Nil when it names some and the space has none of them,
    /// which says nothing of where it is: an older Lun kept the ids its tabs
    /// had in that run, new at each launch, and never the same on two Macs.
    static func place(_ above: [UUID]?, among pins: Set<UUID>) -> Set<UUID>? {
        guard let above, !above.isEmpty else { return [] }
        let known = pins.intersection(above)
        return known.isEmpty ? nil : known
    }

    /// The folders as they go up over `last`, the record as it was. Where a
    /// folder stands goes up when it was moved, and only when this Mac can
    /// say where; otherwise what the record says stays, so that two Macs,
    /// each with ids of its own, don't take turns writing theirs.
    static func forCloud(_ folders: [PinFolder], over last: Data?, pins: Set<UUID>) -> [CloudFolder] {
        // Of two versions together (`together`) the later, as `outgoing`.
        let record = Dictionary((last.flatMap { decode([PinFolder].self, $0) } ?? []).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        return folders.map { folder in
            var out = forCloud(folder)
            let ours = place(folder.pinsAbove, among: pins)
            let before = record[folder.id].map { place($0.pinsAbove, among: pins) ?? [] }
            if ours == nil || ours == before { out.pinsAbove = record[folder.id]?.pinsAbove }
            return out
        }
    }

    // MARK: either

    private static func byID<Item>(_ list: [Item], _ id: KeyPath<Item, UUID>) -> [UUID: Item] {
        Dictionary(list.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// What is left of two lists, by id, in no order. `both`: one that is on
    /// both sides and was in the base, the newer list's first. `changed`:
    /// whether one did, enough to be kept though the other side let it go.
    /// `keeps`: what theirs lacks wasn't let go of there.
    private static func met<Item>(theirs: [UUID: Item], ours: [UUID: Item], base: [UUID: Item], theirsNewer: Bool, keeps: Bool,
                                  both: (Item, Item, Item) -> Item, changed: (Item, Item) -> Bool) -> [UUID: Item] {
        var out: [UUID: Item] = [:]
        for id in Set(theirs.keys).union(ours.keys) {
            let before = base[id]
            switch (theirs[id], ours[id]) {
            case let (their?, our?):
                let (newer, older) = theirsNewer ? (their, our) : (our, their)
                out[id] = before.map { both(newer, older, $0) } ?? newer
            case let (their?, nil):
                if before.map({ changed(their, $0) }) ?? true { out[id] = their }
            case let (nil, our?):
                if keeps || before.map({ changed(our, $0) }) ?? true { out[id] = our }
            case (nil, nil): break
            }
        }
        return out
    }

    /// The order of two lists as one: the newer's (`oursLead`: ours),
    /// unless only the other side moved things about; then the other's new
    /// ones, each after the one it follows there. With no base, or nothing
    /// in common, those come last.
    private static func order(_ theirs: [UUID], _ ours: [UUID], base: [UUID]?, oursLead: Bool) -> [UUID] {
        var lead = oursLead ? ours : theirs, other = oursLead ? theirs : ours
        let all = Set(lead).intersection(other).intersection(base ?? [])
        func common(_ list: [UUID]) -> [UUID] { list.filter(all.contains) }
        if common(lead) == common(base ?? []), common(other) != common(base ?? []) { swap(&lead, &other) }
        let there = Set(lead)
        var after: [UUID?: [UUID]] = [:]
        var last: UUID?
        for id in other {
            if there.contains(id) { last = id } else { after[last, default: []].append(id) }
        }
        let rest = lead.flatMap { [$0] + (after[$0] ?? []) }, first = after[nil] ?? []
        var seen = Set<UUID>()
        return (last == nil || base?.isEmpty != false ? rest + first : first + rest).filter { seen.insert($0).inserted }
    }
}
