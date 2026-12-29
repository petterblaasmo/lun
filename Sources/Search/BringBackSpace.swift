import Combine
import SwiftUI

// File › Bring Back a Space: a space deleted here in the last week, or on
// another Mac in the last 30 days and so here by the sync, as it was: its
// name, icon and look, its pins and their folders, and the tabs, groups and
// splits of every window that had it.
//
// What it had is written to a file of its own (Backups.keep) before any of
// it is torn down. It comes back as a new space, last in the order, with an
// id of its own, and so do its pins and folders: both syncs remember a space
// or a pin deleted by its id, on every Mac, and under the old one it would be
// deleted all over again. Its groups keep theirs, which nothing remembers.
//
// Its cookies, sign-ins and history can't come back when they were its own:
// they were erased as it was deleted, and are never copied. It still keeps
// to itself, or signs in with the others, as it did; and a proxy of its own
// is set again before any page of it loads, less the password, so none of
// them goes out another way than it used to.

/// A space with what it held, as it was deleted.
struct DeletedSpace: Codable {
    enum CodingKeys: String, CodingKey { case space, pins, folders, row, away, route }

    var space: Space
    /// Its own. The ones every space shows are there without it.
    var pins: [PinDef]
    var folders: [PinFolder]
    /// Its row in each window, as one (see `joined`).
    var row: Session.Shape
    /// Its groups put away (PutAwayGroups).
    var away: [PutAwayGroups.Kept] = []
    /// The proxy it alone went through (SpaceProxy), never its password.
    var route: SpaceProxyRoute? = nil

    /// Nothing in it that would be missed.
    var isEmpty: Bool {
        pins.isEmpty && folders.isEmpty && away.isEmpty && row.tabs.allSatisfy { $0.url.isEmpty || $0.url == "about:blank" }
    }

    /// Nil for one that doesn't read, or with nothing in it.
    static func read(_ file: URL) -> DeletedSpace? {
        guard let data = try? Data(contentsOf: file), let made = try? JSONDecoder().decode(DeletedSpace.self, from: data) else { return nil }
        return made.isEmpty ? nil : made
    }

    // MARK: - as it is deleted

    /// What a space has now, or nil when there is nothing in it to bring
    /// back. `asked`: the window it is being deleted in, whose tabs come
    /// first. Then the other windows' of its profile, those of last launch
    /// not brought back yet, and with none of them open the profile's files.
    /// A private window has none of the space's tabs, nor the space its.
    @MainActor static func of(_ space: Space, asked: Browser? = nil) -> DeletedSpace? {
        let rows = rows(of: space, asked: asked)
        let pins = Pins.defs(space.id)

        // Said as it is now: with another id, or once it isn't the first
        // space or the home, what goes without saying is something else.
        var space = space
        let own = Spaces.ownsStore(space.id)
        space.icon = space.symbol
        space.sharesSignIns = !own
        let made = DeletedSpace(space: space, pins: pins, folders: PinFolders.folders(space.id),
                                row: joined(rows, pins: pins) { LittleWindow.holding($0) != nil },
                                away: PutAwayGroups.shared.kept(in: space.id),
                                route: own ? BrowserProxy.shared.routes[SpaceProxy.key(space: space.id)] : nil)
        return made.isEmpty ? nil : made
    }

    /// Its row in each of those windows, the asked one's first.
    @MainActor static func rows(of space: Space, asked: Browser?) -> [Session.Shape] {
        let others = Browsers.saved.filter { $0 !== asked && $0.profileID == space.profileID }
        let windows = (asked.map { $0.isPopup || $0.isPrivate ? [] : [$0] } ?? []) + others
        // Its pins are the list's, which a row on screen changes as it is
        // written (Browser.writeSession).
        for window in windows where window.spaceID == space.id { window.writeSession(now: true) }
        var rows = windows.compactMap { $0.allRows()[space.id.uuidString] }
        if !windows.contains(where: \.usesFiles) { rows.append(Session.read(space: space.id)) }
        return rows + Browsers.waitingRows(of: space.id)
    }

    /// Kept, before it is deleted. `bySync`: another Mac deleted it. False
    /// when what is in it couldn't be: with no room on the disk, as a rule.
    @MainActor @discardableResult
    static func keep(_ space: Space, asked: Browser? = nil, bySync: Bool) -> Bool {
        guard let made = of(space, asked: asked) else { return true }
        return Backups.own.keep(made, bySync: bySync)
    }

    /// A space's row in several windows as the one it comes back with: each
    /// pin of its own once, a tab every window lists (Twins.swift) once, and
    /// the rest one row after the other, in their groups and splits. A pin
    /// every space shows isn't its to bring back. `open`: whether a tab
    /// lifted into a small window is still there, where it stays.
    static func joined(_ rows: [Session.Shape], pins: [PinDef], open: (UUID) -> Bool = { _ in false }) -> Session.Shape {
        let own = Set(pins.map(\.id))
        var out = Session.Shape(tabs: [], active: -1), groups: [TabGroup] = []
        var seen = Set<UUID>()
        for row in rows {
            var places: [Int: Int] = [:]
            for (index, entry) in row.tabs.enumerated() {
                if entry.pin != nil, entry.pinID.map(own.contains) != true { continue }
                if let lifted = entry.lifted, open(lifted) { continue }
                if let same = entry.pin == nil ? entry.twinID : entry.pinID, !seen.insert(same).inserted { continue }
                places[index] = out.tabs.count
                out.tabs.append(entry)
            }
            if out.active < 0, let front = places[row.active] { out.active = front }
            groups += (row.groups ?? []).filter { group in !groups.contains { $0.id == group.id } }
            out.splits += Session.moved(row.splits, to: places)
        }
        let kept = GroupTree.holding(groups, named: Set(out.tabs.compactMap(\.groupID)))
        out.groups = kept.isEmpty ? nil : kept
        return out
    }

    // MARK: - as it comes back

    /// The same space with new ids, its pins in the same folders and pairs.
    /// The time it was gone doesn't count as time its tabs went unused:
    /// they would close by themselves (Closing.swift) as they came back.
    func renewed(deleted: Date, now: Date = Date()) -> DeletedSpace {
        func new(_ ids: [UUID]) -> [UUID: UUID] { Dictionary(ids.map { ($0, UUID()) }, uniquingKeysWith: { a, _ in a }) }
        let pinIDs = new(pins.map(\.id)), folderIDs = new(folders.map(\.id)), pairs = new(pins.compactMap(\.pair))
        let gone = max(0, now.timeIntervalSince(deleted))
        var out = self
        out.space.id = UUID()
        for at in out.pins.indices {
            out.pins[at].id = pinIDs[pins[at].id] ?? UUID()
            out.pins[at].folder = pins[at].folder.flatMap { folderIDs[$0] }
            out.pins[at].pair = pins[at].pair.flatMap { pairs[$0] }
        }
        for at in out.folders.indices {
            out.folders[at].id = folderIDs[folders[at].id] ?? UUID()
            out.folders[at].parent = folders[at].parent.flatMap { folderIDs[$0] }
            let above = (folders[at].pinsAbove ?? []).compactMap { pinIDs[$0] }
            out.folders[at].pinsAbove = above.isEmpty ? nil : above
        }
        for at in out.row.tabs.indices {
            out.row.tabs[at].pinID = row.tabs[at].pinID.flatMap { pinIDs[$0] }
            // An id every window knows as a closed tab's (Twins.known).
            out.row.tabs[at].twinID = nil
            out.row.tabs[at].lifted = nil
            out.row.tabs[at].touched = row.tabs[at].touched.map { $0 + gone }
            out.row.tabs[at].letGo = row.tabs[at].letGo.map { $0 + gone }
        }
        for at in out.away.indices { out.away[at].space = out.space.id }
        return out
    }

    // MARK: - what is said

    /// What Delete Space says goes, and what can be had back. `own`: its
    /// sign-ins are its own; `kept`: there is something to bring back.
    static func warning(own: Bool, kept: Bool) -> String {
        let goes = own ? "Its tabs and pins close, and its cookies, sign-ins and history are erased from this Mac. Bookmarks stay."
                       : "Its tabs and pins close. Your sign-ins, history and bookmarks stay."
        guard kept else { return goes }
        return goes + " For a week, File › Bring Back a Space brings its tabs and pins back" + (own ? ", but not its sign-ins." : ".")
    }
}

extension DeletedSpace {
    /// A place in a list, empty for what doesn't read there: a tab or a pin
    /// this version can't make out takes nothing else with it.
    private struct Place<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    /// A space's list line, without the look a newer Lun may have given it.
    private struct Plain: Decodable {
        var id: UUID, name: String, icon: String?, sharesSignIns: Bool?, profile: UUID?
    }

    private enum RowKeys: String, CodingKey { case tabs, active, groups, splits }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let whole = try? c.decode(Space.self, forKey: .space) {
            space = whole
        } else {
            let plain = try c.decode(Plain.self, forKey: .space)
            space = Space(id: plain.id, name: plain.name, colour: 0, icon: plain.icon, sharesSignIns: plain.sharesSignIns, profile: plain.profile)
        }
        pins = ((try? c.decode([Place<PinDef>].self, forKey: .pins)) ?? []).compactMap(\.value)
        folders = ((try? c.decode([Place<PinFolder>].self, forKey: .folders)) ?? []).compactMap(\.value)
        away = ((try? c.decode([Place<PutAwayGroups.Kept>].self, forKey: .away)) ?? []).compactMap(\.value)
        route = try? c.decodeIfPresent(SpaceProxyRoute.self, forKey: .route)
        row = Session.Shape(tabs: [], active: -1)
        guard let r = try? c.nestedContainer(keyedBy: RowKeys.self, forKey: .row) else { return }
        // Splits go by their tabs' places in the list, so one that doesn't
        // read keeps its place, as the empty page a row passes over.
        row.tabs = ((try? r.decode([Place<Session.Entry>].self, forKey: .tabs)) ?? [])
            .map { $0.value ?? Session.Entry(url: "about:blank", title: "") }
        row.active = (try? r.decode(Int.self, forKey: .active)) ?? -1
        row.groups = (try? r.decode([Place<TabGroup>].self, forKey: .groups))?.compactMap(\.value)
        row.splits = ((try? r.decode([Place<Session.Split>].self, forKey: .splits)) ?? []).compactMap(\.value)
    }
}

extension Browser {
    /// A deleted space made again in this window's profile, and gone to. Its
    /// tabs are this window's; its pins every window's, as any space's are.
    func bringBackSpace(_ kept: Backups.Kept, now: Date = Date()) {
        // Gone meanwhile, brought back from another window or cleared: the
        // menu will have it off its list in a moment.
        guard showsSpaces, !isPopup, kept.profile == profileID, let had = DeletedSpace.read(kept.file) else { return }
        let back = had.renewed(deleted: kept.at, now: now), id = back.space.id
        if let route = back.route, (try? BrowserProxy.shared.setRoute(route, for: SpaceProxy.key(space: id))) == nil {
            return announce("“\(back.space.name)” can't be brought back: its proxy couldn't be set")
        }
        // What is in it before the list has it: nothing reads a space's row
        // that isn't there yet, and cut off here it can be brought back still.
        PinFolders.set(id, back.folders, from: nil)
        Pins.set(id, back.pins, from: self)
        writeRow(id, back.row, now: true, held: true)
        for group in back.away { PutAwayGroups.shared.add(group) }
        spaces.append(back.space)
        Spaces.write(spaces, profile: profileID)
        // windows.json has the rows of the spaces in the list.
        if !usesFiles { Browsers.save(now: true) }
        // On disk, or a full disk's or a held list's (Store.held) for this
        // run alone: then it is still to be brought back at the next one.
        if !Store.held(Store.file("spaces.json")), Spaces.read(profile: profileID).contains(where: { $0.id == id }),
           readRow(id).tabs.count == back.row.tabs.count {
            Backups.own.drop(kept)
        }
        switchSpace(to: id, keepsPin: false)
    }
}

/// The spaces that can be brought back, for the menu, which is drawn again at
/// every change in the window in front: read off the main thread, at launch
/// and when one is deleted, brought back or cleared, or the day changes.
@MainActor
final class DeletedSpaces: ObservableObject {
    static let shared = DeletedSpaces()

    @Published private(set) var all: [Backups.Kept] = []
    private var bag: Set<AnyCancellable> = []

    private init() {
        for name in [Backups.keptChanged, .NSCalendarDayChanged] {
            NotificationCenter.default.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.read() } }
                .store(in: &bag)
        }
        read()
    }

    private func read() {
        Backups.tidying.async {
            let all = Backups.own.deletedSpaces()
            DispatchQueue.main.async { MainActor.assumeIsolated { DeletedSpaces.shared.all = all } }
        }
    }
}

extension Backups.Kept {
    /// "Work, deleted yesterday", "Home, deleted on another Mac 24 December".
    func title(now: Date = Date(), calendar: Calendar = .current) -> String {
        let day = When.day(at, now: now, calendar: calendar)
        let said = day == "Today" || day == "Yesterday" ? day.lowercased() : day
        return "\(name), deleted \(bySync ? "on another Mac " : "")\(said)"
    }
}

/// File › Bring Back a Space: there while there is one of this window's
/// profile, and only with Spaces on, where it would be seen.
struct BringBackSpaceMenu: View {
    let browser: Browser
    /// Given, not asked of the browser here: the menu isn't drawn again
    /// for it when only the window's own state changes.
    let shows: Bool
    @ObservedObject private var deleted = DeletedSpaces.shared

    var body: some View {
        let mine = shows ? deleted.all.filter { $0.profile == browser.profileID } : []
        if !mine.isEmpty {
            Menu("Bring Back a Space") {
                ForEach(mine) { kept in
                    Button(kept.title()) { browser.bringBackSpace(kept) }
                }
            }
        }
    }
}
