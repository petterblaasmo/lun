import Foundation

// Pinned tabs are the same in every window: pinned, unpinned, moved,
// relettered or renamed in one, so they are in the others. Each window holds
// its own tab for each pin — its own page, wherever you took it — and only
// what makes the pin a pin is shared: its letter, its name, the page it was
// pinned at, its place among the pins. Per space, as the pins always were.
//
// pins.json holds them. The oldest window's session file keeps its pins as
// it always did, so 1.0.3 finds them there; the first launch of 1.0.4 takes
// them from there.
//
// Beside the spaces' pins, the ones every space shows first, while Settings ›
// Tabs › Pins in every space is on: Arc's favourites, above every space.
// pins.json keeps them under "shared", which 1.0.4 reads as no space and
// passes over; another profile's (see Profiles.swift) under "shared:<id>".

struct PinDef: Codable, Equatable {
    var id: UUID
    var letter: String
    /// The page it was pinned at (see Browser.goHome).
    var home: String
    var title: String
    var name: String?
    /// A row, not a square (see Tab.listed). Nil rather than false, so a
    /// pins file with no rows in it is written as it always was.
    var listed: Bool? = nil
    /// The folder among the pinned rows that holds it (see PinFolders.swift),
    /// nil at the top of them. Written only when it is in one, so the file
    /// is unchanged for anyone with no folders.
    var folder: UUID? = nil
    /// The Split View it was pinned in, with the other pins that share it
    /// (see Browser.pin). Written only for those, so the file is
    /// unchanged for anyone who never pins one.
    var pair: UUID? = nil
    /// A pair every space shows (see Browser.shareEverywhere): this page's
    /// share of the stage, so each space draws the split as the one it came
    /// from. Its side is the pins' order. Written only for those: a space's
    /// own pair has its shares from its session, a window's own.
    var size: Double? = nil
    /// Its pair lies one above the other rather than side by side, on every
    /// pin of it as `pair` is (TabSplit.axis). Written only for one that
    /// does, so the file, and the pins.<space> record in iCloud, are
    /// unchanged for any other. A Lun from before a split could be turned
    /// passes it over, but for a pair every space shows.
    var stacked: Bool? = nil
    /// The title is the pin's own (Tab.pinTitle): kept wherever the pin
    /// goes, never the title of the last page it showed, as every pin's
    /// was until idea 937. Nil for a pin written before, whose title is
    /// taken once more from its pinned page, then kept.
    var titled: Bool? = nil
    /// Its Split View's own name (TabSplit.name), on every pin of it as
    /// `pair` is. Written only for one with a name; a Lun from before there
    /// were any passes it over.
    var pairName: String? = nil

    /// The name of the split these pins are: the one they all carry. A Lun
    /// that doesn't know the field leaves it on a pin taken out of its
    /// split, and one put beside another later has no name for that.
    static func splitName(_ pins: [PinDef]) -> String? {
        guard let name = pins.first?.pairName, !name.isEmpty else { return nil }
        return pins.allSatisfy { $0.pairName == name } ? name : nil
    }
}

@MainActor
enum Pins {
    /// Pins by space, in their order.
    private(set) static var bySpace: [UUID: [PinDef]] = [:]
    /// The pins every space of a profile shows before its own (see
    /// Browser.reconcilePins), by profile.
    private static var sharedBy: [UUID: [PinDef]] = [:]
    private static var loaded = false

    /// A space's pins changed in one window; the others follow.
    static let changed = Notification.Name("SearchPinsChanged")

    /// Where pins.json keeps the shared pins, beside the spaces' ids.
    nonisolated static let sharedKey = "shared"

    private static var file: URL { Store.file("pins.json") }

    static func defs(_ space: UUID) -> [PinDef] {
        load()
        return bySpace[space] ?? []
    }

    /// The pins every space of a profile shows, in their order.
    static func shared(_ profile: UUID) -> [PinDef] {
        load()
        return sharedBy[profile] ?? []
    }

    /// Read once. Before there is a pins.json, the pins are the oldest
    /// window's, from its session files — every space's. So are they when it
    /// is there and doesn't read: those take its place once it is set aside,
    /// and until then (Store.held) they are not written.
    static func load() {
        guard !loaded else { return }
        loaded = true
        if let saved = Store.read(file, { data in decode(data).map { (bySpace: $0.bySpace, shared: sharedLists(data)) } }) {
            bySpace = saved.bySpace
            sharedBy = saved.shared
            return
        }
        for space in Spaces.read() {
            let defs = Session.read(space: space.id).tabs.compactMap { entry -> PinDef? in
                guard let letter = entry.pin else { return nil }
                return PinDef(id: entry.pinID ?? UUID(), letter: letter, home: entry.home ?? entry.url,
                              title: entry.title, name: entry.name)
            }
            if !defs.isEmpty { bySpace[space.id] = defs }
        }
        save()
    }

    /// The lists read again from the file, as the next launch does: a test's.
    static func readAgain() {
        loaded = false
        bySpace = [:]
        sharedBy = [:]
        load()
    }

    /// A window's pins for a space, as they now are: kept, written, and
    /// passed to the other windows when they differ from what was there.
    static func set(_ space: UUID, _ defs: [PinDef], from browser: Browser) {
        load()
        guard (bySpace[space] ?? []) != defs else { return }
        bySpace[space] = defs.isEmpty ? nil : defs
        save()
        NotificationCenter.default.post(name: changed, object: browser, userInfo: ["space": space])
    }

    /// The shared pins as they now are, passed to the other windows, which
    /// take them into every space they hold. True when they changed.
    @discardableResult
    static func setShared(_ defs: [PinDef], from browser: Browser) -> Bool {
        load()
        let profile = browser.profileID
        guard (sharedBy[profile] ?? []) != defs else { return false }
        sharedBy[profile] = defs.isEmpty ? nil : defs
        save()
        NotificationCenter.default.post(name: changed, object: browser, userInfo: ["shared": true, "profile": profile])
        return true
    }

    /// Pins as another Mac left them (see ICloudSync.swift): each of `spaces`
    /// given its list and the profile its shared one, and every window
    /// told of what changed, as when another window changes them.
    static func adopt(_ defs: [UUID: [PinDef]], in spaces: [UUID], shared: [PinDef], profile: UUID) {
        load()
        var changed: [UUID] = []
        for space in spaces where (bySpace[space] ?? []) != (defs[space] ?? []) {
            bySpace[space] = defs[space].flatMap { $0.isEmpty ? nil : $0 }
            changed.append(space)
        }
        let sharedChanged = (sharedBy[profile] ?? []) != shared
        if sharedChanged { sharedBy[profile] = shared.isEmpty ? nil : shared }
        guard !changed.isEmpty || sharedChanged else { return }
        save()
        for space in changed {
            NotificationCenter.default.post(name: Pins.changed, object: nil, userInfo: ["space": space])
        }
        if sharedChanged {
            NotificationCenter.default.post(name: Pins.changed, object: nil, userInfo: ["shared": true, "profile": profile])
        }
    }

    /// A profile deleted: the pins its spaces all showed go with it.
    static func forgetShared(of profile: UUID) {
        load()
        guard sharedBy.removeValue(forKey: profile) != nil else { return }
        save()
    }

    /// A space deleted: its pins go with it.
    static func forget(_ space: UUID) {
        PinFolders.forget(space)
        guard bySpace.removeValue(forKey: space) != nil else { return }
        save()
    }

    private static func save() {
        let bySpace = bySpace, all = sharedBy
        Disk.write(file) {
            encode(bySpace: bySpace, shared: all[Profile.personalID] ?? [],
                   others: all.filter { $0.key != Profile.personalID })
        }
    }

    // MARK: - the two lists, worked out

    /// A space's own pin, shown by every space from now on: at the end of
    /// the shared ones.
    /// Several at once (a pinned pair), in the order given, so no other
    /// window ever finds one of them shared and its partner not.
    nonisolated static func share(_ ids: [UUID], own: [PinDef], shared: [PinDef]) -> (own: [PinDef], shared: [PinDef]) {
        let pins = ids.compactMap { id in own.first { $0.id == id } }.map { pin -> PinDef in
            // Folders are a space's own: a pin every space shows is in none.
            var pin = pin
            pin.folder = nil
            return pin
        }
        let moving = Set(pins.map(\.id))
        return (own.filter { !moving.contains($0.id) }, shared + pins)
    }

    nonisolated static func share(_ id: UUID, own: [PinDef], shared: [PinDef]) -> (own: [PinDef], shared: [PinDef]) {
        share([id], own: own, shared: shared)
    }

    /// A shared pin kept by one space only: first among its own. Several
    /// at once keep the order given, ahead of the rest.
    nonisolated static func unshare(_ ids: [UUID], own: [PinDef], shared: [PinDef]) -> (own: [PinDef], shared: [PinDef]) {
        let pins = ids.compactMap { id in shared.first { $0.id == id } }
        let moving = Set(pins.map(\.id))
        return (pins + own, shared.filter { !moving.contains($0.id) })
    }

    nonisolated static func unshare(_ id: UUID, own: [PinDef], shared: [PinDef]) -> (own: [PinDef], shared: [PinDef]) {
        unshare([id], own: own, shared: shared)
    }

    /// Favorites turned on (see Preferences.favorites): a square every one
    /// of `spaces` has, the same site in each (Browser.samePin), is one
    /// favourite from now on, as the first space has it, at the end of the
    /// shared ones, and its copies in the others go. That is what Arc's
    /// favourites brought over look like, each space given its own. A
    /// square only some spaces have stays theirs, until Keep in Every
    /// Space; a site already among the favourites only loses its copies.
    /// Rows stay as they are, and so does a split pinned whole.
    static func gather(_ bySpace: [UUID: [PinDef]], spaces: [UUID], shared: [PinDef])
        -> (bySpace: [UUID: [PinDef]], shared: [PinDef]) {
        guard let first = spaces.first else { return (bySpace, shared) }
        func square(_ pin: PinDef) -> Bool { pin.listed != true && pin.pair == nil }
        func same(_ one: PinDef, _ other: PinDef) -> Bool {
            URL(string: other.home).map { Browser.samePin(one, $0) } ?? (one.home == other.home)
        }
        var own = bySpace
        var out = shared
        for pin in (bySpace[first] ?? []).filter(square) {
            var copies: [UUID: UUID] = [first: pin.id]
            for space in spaces.dropFirst() {
                guard let copy = (own[space] ?? []).first(where: { square($0) && same($0, pin) }) else { break }
                copies[space] = copy.id
            }
            guard copies.count == spaces.count else { continue }
            for (space, id) in copies { own[space]?.removeAll { $0.id == id } }
            if !out.contains(where: { same($0, pin) }) {
                var favourite = pin
                favourite.folder = nil
                out.append(favourite)
            }
        }
        return (own, out)
    }

    /// A row's pins, as the row has them, into the space's own and the
    /// shared ones, each in the row's order.
    nonisolated static func split(_ defs: [PinDef], shared ids: Set<UUID>) -> (own: [PinDef], shared: [PinDef]) {
        (defs.filter { !ids.contains($0.id) }, defs.filter { ids.contains($0.id) })
    }

    /// What a space's row holds: the shared pins, then its own, while the
    /// shared ones show; its own alone otherwise.
    nonisolated static func row(own: [PinDef], shared: [PinDef], showing: Bool) -> [PinDef] {
        guard showing else { return own }
        let sharedIDs = Set(shared.map(\.id))
        return shared + own.filter { !sharedIDs.contains($0.id) }
    }

    /// What a row's shared pins say the shared list now is: nothing while
    /// they don't show, and nothing from a row that holds none — a row not
    /// yet given them, the switch just turned on, must not wipe them.
    /// Taking the last one out goes through unpin and keepHere, which set
    /// the list themselves.
    nonisolated static func sharedToWrite(_ rowShared: [PinDef], showing: Bool) -> [PinDef]? {
        showing && !rowShared.isEmpty ? rowShared : nil
    }

    nonisolated static func decode(_ data: Data) -> (bySpace: [UUID: [PinDef]], shared: [PinDef])? {
        guard let saved = try? JSONDecoder().decode([String: [PinDef]].self, from: data) else { return nil }
        var bySpace: [UUID: [PinDef]] = [:]
        for (key, defs) in saved {
            if let space = UUID(uuidString: key) { bySpace[space] = defs }
        }
        return (bySpace, saved[sharedKey] ?? [])
    }

    /// Every profile's shared pins, Personal's under "shared".
    nonisolated static func sharedLists(_ data: Data) -> [UUID: [PinDef]] {
        guard let saved = try? JSONDecoder().decode([String: [PinDef]].self, from: data) else { return [:] }
        var out: [UUID: [PinDef]] = [:]
        for (key, defs) in saved where !defs.isEmpty {
            if key == sharedKey { out[Profile.personalID] = defs }
            else if key.hasPrefix(sharedKey + ":"), let id = UUID(uuidString: String(key.dropFirst(sharedKey.count + 1))) { out[id] = defs }
        }
        return out
    }

    /// No shared pins, no "shared" key: the file stays what it was for
    /// anyone who never turns them on.
    nonisolated static func encode(bySpace: [UUID: [PinDef]], shared: [PinDef], others: [UUID: [PinDef]] = [:]) -> Data? {
        var out: [String: [PinDef]] = [:]
        for (space, defs) in bySpace { out[space.uuidString] = defs }
        if !shared.isEmpty { out[sharedKey] = shared }
        for (profile, defs) in others where !defs.isEmpty { out[sharedKey + ":" + profile.uuidString] = defs }
        return try? JSONEncoder().encode(out)
    }
}
