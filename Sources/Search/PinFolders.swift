import Foundation

// Folders among the pinned rows, as in Arc's pinned list: a folder holds
// pinned rows and other folders, folds and opens, and is the space's own.
// Only rows go in one (a square never does, nor a pin every space shows),
// and only while Settings › Spaces & Pins › Pinned rows and Folders in pinned rows are both on
// are they drawn; turned off, the rows come back flat, and their folders
// wait for the switch, as tab groups do.
//
// Which folder a pin is in is the pin's own (PinDef.folder, in pins.json);
// the folders themselves, their names, which one holds which and whether
// they are folded, are kept in pin-folders.json, by space. pins.json stays
// what an older version can read: one that rewrites it drops the folder of
// each pin and keeps the pins.
//
// Inside a folder, or at the top of the rows, the folders and the pins
// are in any order (#539): each folder keeps the pins of its level that
// are drawn above it (PinFolder.pinsAbove) and stands under the last of
// them still there. A folder that keeps none, as every folder made before
// did, is above every pin, so the folders come first as they always did.
// The pins keep their own order, the row's.
//
// A live folder (LiveFolders.swift) is one filled from a web feed rather
// than by hand: it holds the feed's latest posts, never a pin or a folder.

struct PinFolder: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    /// The folder that holds this one; nil at the top of the rows.
    var parent: UUID? = nil
    var collapsed: Bool = false
    /// A live folder's feed. Left out of the file for any other folder; a
    /// version that doesn't know it reads a live folder as an empty one.
    var feed: URL? = nil
    /// A live folder's posts as last fetched, kept so a launch without the
    /// network still has them.
    var items: [FeedItem]? = nil
    /// The pins of its level drawn above it, so a pin unpinned or moved
    /// away leaves it where it is among the rest. Nil above every pin; a
    /// version that doesn't know it reads it so.
    var pinsAbove: [UUID]? = nil

    var isLive: Bool { feed != nil }
}

/// One post of a live folder's feed: opened as a bookmark is, never a pin.
struct FeedItem: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    var link: URL
}

extension PinFolder {
    private enum Keys: String, CodingKey { case id, name, parent, collapsed, feed, items, pinsAbove }

    /// Leniently, as TabGroup: a folder saved without its folded state is
    /// an open one, and a parent that doesn't read is the top.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        parent = try? c.decodeIfPresent(UUID.self, forKey: .parent)
        collapsed = (try? c.decodeIfPresent(Bool.self, forKey: .collapsed)) ?? false
        feed = try? c.decodeIfPresent(URL.self, forKey: .feed)
        items = feed == nil ? nil : (try? c.decodeIfPresent([FeedItem].self, forKey: .items)) ?? nil
        pinsAbove = (try? c.decodeIfPresent([UUID].self, forKey: .pinsAbove)) ?? nil
        if pinsAbove?.isEmpty == true { pinsAbove = nil }
    }
}

/// The shape of the folders, worked out: what is drawn, what may go where.
/// Pure, so the tests can hold it.
enum PinTree {
    // Folders nest as deep as anyone likes, as Arc's do. There was a limit
    // of three, for the column's width; the column now sets each level in
    // by less past the first few (Metrics.nestInset), so a deep folder's
    // name stays readable and nothing needs the bound any more.

    /// One line of the pinned rows: a folder's heading or a pin, with how
    /// far in it is set (0 at the top).
    enum Line: Equatable {
        case folder(PinFolder, depth: Int)
        case pin(UUID, depth: Int)
        /// A live folder's post.
        case item(FeedItem, folder: UUID, depth: Int)

        var id: UUID {
            switch self {
            case .folder(let folder, _): folder.id
            case .pin(let id, _): id
            case .item(let item, _, _): item.id
            }
        }

        var depth: Int {
            switch self {
            case .folder(_, let depth), .pin(_, let depth), .item(_, _, let depth): depth
            }
        }
    }

    /// The folders as they can be trusted: a parent that is gone, or a
    /// folder that would hold itself, puts the folder at the top.
    static func sanitized(_ folders: [PinFolder]) -> [PinFolder] {
        // Each folder's place, found once: the list was gone through again
        // for every step up from every folder, every time the column drew
        // them. The first of a repeated id is the one kept.
        var place: [UUID: Int] = [:]
        place.reserveCapacity(folders.count)
        var out: [PinFolder] = []
        out.reserveCapacity(folders.count)
        for folder in folders where place[folder.id] == nil {
            place[folder.id] = out.count
            out.append(folder)
        }
        for index in out.indices {
            guard let parent = out[index].parent else { continue }
            if let at = place[parent], at != index, !out[at].isLive { continue }
            out[index].parent = nil
        }
        // Cycles: walk up from each; a folder met twice is cut loose there.
        // A folder known to lead to the top ends the walk: nothing above it
        // goes round, and folders nest as deep as anyone likes, so walking
        // all the way up from each was the square of the depth again.
        var rooted = [Bool](repeating: false, count: out.count)
        var met = [Int](repeating: -1, count: out.count)
        for index in out.indices {
            var walked: [Int] = []
            var next: Int? = index
            while let at = next, !rooted[at] {
                guard met[at] != index else {
                    out[index].parent = nil
                    walked = [index]
                    break
                }
                met[at] = index
                walked.append(at)
                next = out[at].parent.flatMap { place[$0] }
            }
            for at in walked { rooted[at] = true }
        }
        return out
    }

    /// The folders above one, nearest first.
    static func ancestors(of id: UUID, in folders: [PinFolder]) -> [UUID] {
        var chain: [UUID] = []
        var current = folders.first { $0.id == id }?.parent
        while let parent = current, !chain.contains(parent), let found = folders.first(where: { $0.id == parent }) {
            chain.append(parent)
            current = found.parent
        }
        return chain
    }

    /// 1 for a folder at the top, 2 for one inside it, and so on.
    static func depth(of id: UUID, in folders: [PinFolder]) -> Int {
        ancestors(of: id, in: folders).count + 1
    }

    /// Whether a folder may go into another (nil: the top): never into
    /// itself, a folder inside it, or a live folder.
    static func canMove(_ id: UUID, into parent: UUID?, in folders: [PinFolder]) -> Bool {
        guard let parent else { return true }
        if isLive(parent, in: folders) { return false }
        return parent != id && !ancestors(of: parent, in: folders).contains(id)
    }

    /// Whether a new folder may be made inside `parent`: any folder there
    /// is but a live one.
    static func canMake(in parent: UUID?, in folders: [PinFolder]) -> Bool {
        guard let parent else { return true }
        return folders.contains { $0.id == parent } && !isLive(parent, in: folders)
    }

    /// Whether a folder is a live one: no pin and no folder goes in it.
    static func isLive(_ id: UUID?, in folders: [PinFolder]) -> Bool {
        guard let id else { return false }
        return folders.contains { $0.id == id && $0.isLive }
    }

    /// A folder taken away: what it held, folders and pins, goes up into
    /// the folder that held it.
    static func removing(_ id: UUID, folders: [PinFolder], pins: [PinDef]) -> (folders: [PinFolder], pins: [PinDef]) {
        guard let gone = folders.first(where: { $0.id == id }) else { return (folders, pins) }
        let kept = folders.filter { $0.id != id }.map { folder -> PinFolder in
            var folder = folder
            if folder.parent == id { folder.parent = gone.parent }
            return folder
        }
        let moved = pins.map { pin -> PinDef in
            var pin = pin
            if pin.folder == id { pin.folder = gone.parent }
            return pin
        }
        return (kept, moved)
    }

    /// The pinned rows as drawn: from the top, each level's folders and
    /// pins in their order (see interleaved), each folder followed by what
    /// it holds unless it is folded. A pin whose folder is gone is at the
    /// top. `pins` are the rows only, in their order; `showing`, a pin
    /// drawn even inside a folded folder, as Arc keeps the page you are on
    /// in sight; `open`, pins drawn there too: a folder is folded to tidy
    /// away what rests in it, not the pages still in use (#461).
    static func lines(pins: [(id: UUID, folder: UUID?)], folders: [PinFolder], showing: UUID? = nil,
                      open: Set<UUID> = []) -> [Line] {
        if folders.isEmpty { return pins.map { .pin($0.id, depth: 0) } }
        let folders = sanitized(folders)
        let home = homes(folders)
        // Each level's folders and pins sorted out once, in their order:
        // looked for again at every folder, a space of Arc's with hundreds
        // of folders and a thousand pins walked them all hundreds of times
        // a draw (#1190).
        let levels = Dictionary(grouping: folders, by: \.parent)
        let homed = Dictionary(grouping: pins, by: { home($0.folder) }).mapValues { $0.map(\.id) }
        var out: [Line] = []
        func walk(_ parent: UUID?, depth: Int, folded: Bool) {
            let level = levels[parent] ?? []
            let byID = Dictionary(level.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let here = homed[parent] ?? []
            for entry in interleaved(pins: here, folders: level) {
                switch entry {
                case .pin(let id):
                    if !folded || id == showing || open.contains(id) { out.append(.pin(id, depth: depth)) }
                case .folder(let id):
                    guard let folder = byID[id] else { continue }
                    if !folded { out.append(.folder(folder, depth: depth)) }
                    if folder.isLive {
                        if !folded && !folder.collapsed {
                            for item in folder.items ?? [] { out.append(.item(item, folder: folder.id, depth: depth + 1)) }
                        }
                        continue
                    }
                    walk(folder.id, depth: depth + 1, folded: folded || folder.collapsed)
                }
            }
        }
        walk(nil, depth: 0, folded: false)
        return out
    }

    /// The folder a pin is drawn in: a pin can't be in a live folder, or
    /// one that is gone, and one that says it is, is at the top.
    private static func homes(_ folders: [PinFolder]) -> (UUID?) -> UUID? {
        let ids = Set(folders.filter { !$0.isLive }.map(\.id))
        return { folder in folder.flatMap { ids.contains($0) ? $0 : nil } }
    }

    // MARK: - each level's order (#539)

    /// One place in a level: a folder, with all it holds, or a pin.
    enum Entry: Hashable {
        case folder(UUID)
        case pin(UUID)

        var id: UUID {
            switch self {
            case .folder(let id), .pin(let id): id
            }
        }
    }

    /// A level's pins, in their order, and its folders, in theirs, as one
    /// run: each folder under the last of its pinsAbove still here, and
    /// never above the folder before it.
    static func interleaved(pins: [UUID], folders: [PinFolder]) -> [Entry] {
        var out: [Entry] = []
        var next = 0
        // Each pin's place, found once: a folder of Arc's keeps every page
        // above it, and a set of those and a walk of the level for each
        // folder was hundreds of thousands of looks a draw (#1190).
        let place = Dictionary(pins.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        for folder in folders {
            let under = (folder.pinsAbove ?? []).compactMap { place[$0] }.max().map { $0 + 1 } ?? 0
            while next < under {
                out.append(.pin(pins[next]))
                next += 1
            }
            out.append(.folder(folder.id))
        }
        out += pins[next...].map { .pin($0) }
        return out
    }

    /// Every level as drawn, folded or not: the top's (nil) and each
    /// folder's but a live one's, which holds only its feed's posts.
    static func levels(pins: [(id: UUID, folder: UUID?)], folders: [PinFolder]) -> [UUID?: [Entry]] {
        let folders = sanitized(folders)
        let home = homes(folders)
        // Sorted out once, as in `lines`.
        let within = Dictionary(grouping: folders, by: \.parent)
        let homed = Dictionary(grouping: pins, by: { home($0.folder) }).mapValues { $0.map(\.id) }
        var out: [UUID?: [Entry]] = [:]
        for parent in [nil] + folders.filter({ !$0.isLive }).map({ Optional($0.id) }) {
            out[parent] = interleaved(pins: homed[parent] ?? [], folders: within[parent] ?? [])
        }
        return out
    }

    /// The levels put back: the pins in the order they are drawn, each with
    /// the folder it is in, and the folders, each with its parent, in its
    /// level's order, keeping the pins drawn above it.
    static func rebuilt(_ levels: [UUID?: [Entry]], folders: [PinFolder])
        -> (pins: [(id: UUID, folder: UUID?)], folders: [PinFolder]) {
        let byID = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var pins: [(id: UUID, folder: UUID?)] = []
        var out: [PinFolder] = []
        var seen = Set<UUID>()
        func walk(_ parent: UUID?) {
            var above: [UUID] = []
            for entry in levels[parent] ?? [] {
                switch entry {
                case .pin(let id):
                    pins.append((id, parent))
                    above.append(id)
                case .folder(let id):
                    guard var folder = byID[id], seen.insert(id).inserted else { continue }
                    folder.parent = parent
                    folder.pinsAbove = above.isEmpty ? nil : above
                    out.append(folder)
                    walk(id)
                }
            }
        }
        walk(nil)
        // One no level reached (none should be) is kept, at the end.
        out += folders.filter { !seen.contains($0.id) }
        return (pins, out)
    }

    /// Pins taken to `place`, in their order: the order every pin is then
    /// drawn in, and the folders with the pins above each counted again,
    /// so the folders stay where they were among the pins that stay.
    /// An anchor that is one of those moving goes to the end of the level.
    static func placing(_ moving: [UUID], at place: Place, pins: [(id: UUID, folder: UUID?)],
                        folders: [PinFolder]) -> (pins: [UUID], folders: [PinFolder]) {
        let folders = sanitized(folders)
        var levels = levels(pins: pins, folders: folders)
        let going = Set(moving)
        for key in levels.keys {
            levels[key]?.removeAll { if case .pin(let id) = $0 { return going.contains(id) }; return false }
        }
        let into = place.folder.flatMap { levels[$0] != nil ? $0 : nil }
        var level = levels[into] ?? []
        let at = place.anchor.flatMap { anchor in level.firstIndex { $0.id == anchor } }
            .map { place.after ? $0 + 1 : $0 } ?? level.count
        level.insert(contentsOf: moving.map { .pin($0) }, at: at)
        levels[into] = level
        let built = rebuilt(levels, folders: folders)
        return (built.pins.map(\.id), built.folders)
    }

    /// A folder taken away: what it held, folders and pins, goes up into
    /// the folder that held it, where the folder was, in its order.
    static func dissolving(_ id: UUID, pins: [(id: UUID, folder: UUID?)], folders: [PinFolder]) -> [PinFolder] {
        let folders = sanitized(folders)
        guard folders.contains(where: { $0.id == id }) else { return folders }
        var levels = levels(pins: pins, folders: folders)
        let held = levels.removeValue(forKey: id) ?? []
        for key in levels.keys {
            guard let at = levels[key]?.firstIndex(of: .folder(id)) else { continue }
            levels[key]?.replaceSubrange(at...at, with: held)
        }
        return rebuilt(levels, folders: folders.filter { $0.id != id }).folders
    }

    /// The pins in the order the lines draw them, for a row whose order on
    /// disk should match what is seen.
    static func ordered(_ pins: [PinDef], folders: [PinFolder]) -> [PinDef] {
        let byID = Dictionary(pins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return orderedIDs(pins.map { ($0.id, $0.folder) }, folders: folders).compactMap { byID[$0] }
    }

    /// The same, by id: every pin, each once, folded folders opened.
    static func orderedIDs(_ pins: [(id: UUID, folder: UUID?)], folders: [PinFolder]) -> [UUID] {
        let open = folders.map { folder -> PinFolder in
            var folder = folder
            folder.collapsed = false
            return folder
        }
        return lines(pins: pins, folders: open).compactMap { line in
            if case .pin(let id, _) = line { return id }
            return nil
        }
    }

    /// The pages a folded folder's peek lists (FolderPeek.swift): the pins
    /// in that folder itself, not in the folders inside it, the one looked
    /// at last first. A pin with no look to go by (`looked` nil) comes after
    /// every one that has, in the order given, the folder's. None for a
    /// folder that is open, live, or gone.
    static func peek(_ id: UUID, pins: [(id: UUID, folder: UUID?, looked: Date?)], folders: [PinFolder]) -> [UUID] {
        guard let folder = sanitized(folders).first(where: { $0.id == id }), folder.collapsed, !folder.isLive else { return [] }
        return pins.enumerated().filter { $0.element.folder == id }.sorted { a, b in
            switch (a.element.looked, b.element.looked) {
            case let (x?, y?) where x != y: return x > y
            case (.some, nil): return true
            case (nil, .some): return false
            default: return a.offset < b.offset
            }
        }.map(\.element.id)
    }

    // MARK: - a pin let go among the rows

    /// Where a pinned row carried among the folders goes: into `folder`
    /// (nil: the top), beside `anchor`, a pin or a folder there — before
    /// it, or after it — or, with no anchor, at the end of that folder.
    struct Place: Equatable {
        var folder: UUID?
        var anchor: UUID? = nil
        var after = false
    }

    /// The place for a pin let go at `y`, given each line drawn and where
    /// (in the same space), and the folder each pin is in. Over a folder's
    /// heading: before it in its upper third, after it in the lower third
    /// of a folded one, into it otherwise (#539). Over another pin: beside
    /// it, in its folder, before it in its upper half, after it in its
    /// lower. Over a live folder's middle or one of its posts, between
    /// lines, or where the carried pin stood: nil, nothing moves. Above
    /// every line: first at the top; below them all: last at the top. The
    /// line under the hand is never the carried pin's own: drawn where the
    /// hand takes it, it is always there, and found first it hid the line
    /// it was over from every pin carried down (#1406).
    static func place(y: CGFloat, lines: [(line: Line, frame: CGRect)], folders pinFolder: [UUID: UUID?],
                      carrying: UUID) -> Place? {
        guard let first = lines.first, let last = lines.last else { return nil }
        if y < first.frame.minY {
            let top = lines.first { $0.line.depth == 0 && $0.line.id != carrying }
            return Place(folder: nil, anchor: top?.line.id)
        }
        if y > last.frame.maxY { return Place(folder: nil) }
        guard let hit = lines.first(where: { line in
            if case .pin(carrying, _) = line.line { return false }
            return y >= line.frame.minY && y <= line.frame.maxY
        }) else { return nil }
        switch hit.line {
        case .folder(let folder, _):
            let third = hit.frame.height / 3
            if y < hit.frame.minY + third { return Place(folder: folder.parent, anchor: folder.id) }
            if folder.collapsed, y > hit.frame.maxY - third { return Place(folder: folder.parent, anchor: folder.id, after: true) }
            return folder.isLive ? nil : Place(folder: folder.id)
        case .pin(let id, _):
            return Place(folder: pinFolder[id] ?? nil, anchor: id, after: y > hit.frame.midY)
        case .item:
            return nil
        }
    }

    // MARK: - a folder let go among the rows

    /// Where a folder carried by its heading goes: into `parent` (nil: the
    /// top), beside `anchor`, a pin or a folder there — before it, or
    /// after it — or with none after that level's other folders, where
    /// a folder put in one by its menu has always gone.
    struct FolderPlace: Equatable {
        var parent: UUID?
        var anchor: UUID? = nil
        var after = false
    }

    /// The place for the folder `carrying` let go at `y`, as `place` works
    /// one out for a pin. Over another folder's heading: before it in the
    /// heading's upper third, after it in the lower third of a folded one,
    /// into it otherwise (a live folder: before it). Over a pin: beside it,
    /// as a pin would go (#539). Above every line: first at the top; below
    /// them all: last at the top. Over itself, anything inside it, or
    /// between lines: nil, nothing moves. The carried heading's own line
    /// is left out: it goes along under the hand, over the lines it passes.
    static func folderPlace(y: CGFloat, lines: [(line: Line, frame: CGRect)], folders: [PinFolder],
                            pinFolder: [UUID: UUID?], carrying: UUID) -> FolderPlace? {
        let folders = sanitized(folders)
        let lines = lines.filter { if case .folder(let folder, _) = $0.line { return folder.id != carrying }; return true }
        guard folders.contains(where: { $0.id == carrying }), let first = lines.first, let last = lines.last else { return nil }
        func inside(_ id: UUID?) -> Bool {
            guard let id else { return false }
            return id == carrying || ancestors(of: id, in: folders).contains(carrying)
        }
        func fits(_ place: FolderPlace) -> FolderPlace? {
            canMove(carrying, into: place.parent, in: folders) ? place : nil
        }
        if y < first.frame.minY {
            return fits(FolderPlace(parent: nil, anchor: lines.first { $0.line.depth == 0 }?.line.id))
        }
        if y > last.frame.maxY {
            let bottom = lines.last { $0.line.depth == 0 }?.line.id
            return fits(FolderPlace(parent: nil, anchor: bottom, after: bottom != nil))
        }
        guard let hit = lines.first(where: { y >= $0.frame.minY && y <= $0.frame.maxY }) else { return nil }
        switch hit.line {
        case .folder(let folder, _):
            guard !inside(folder.id) else { return nil }
            let third = hit.frame.height / 3
            if folder.collapsed, y > hit.frame.maxY - third {
                return fits(FolderPlace(parent: folder.parent, anchor: folder.id, after: true))
            }
            if folder.isLive || y < hit.frame.minY + third {
                return fits(FolderPlace(parent: folder.parent, anchor: folder.id))
            }
            return fits(FolderPlace(parent: folder.id))
        case .pin(let id, _):
            let parent = pinFolder[id] ?? nil
            guard !inside(parent) else { return nil }
            return fits(FolderPlace(parent: parent, anchor: id, after: y > hit.frame.midY))
        case .item:
            return nil
        }
    }

    /// The folders with `id` moved to `place`: its parent changed, and put
    /// beside `place.anchor`, or after the other folders of that level,
    /// among `pins` as they are drawn; the pins stay as they are.
    static func moving(_ id: UUID, to place: FolderPlace, in folders: [PinFolder],
                       pins: [(id: UUID, folder: UUID?)]) -> [PinFolder] {
        let folders = sanitized(folders)
        guard folders.contains(where: { $0.id == id }), place.anchor != id,
              canMove(id, into: place.parent, in: folders) else { return folders }
        var levels = levels(pins: pins, folders: folders)
        for key in levels.keys { levels[key]?.removeAll { $0 == .folder(id) } }
        guard var level = levels[place.parent] else { return folders }
        let at: Int
        if let anchor = place.anchor, let found = level.firstIndex(where: { $0.id == anchor }) {
            at = place.after ? found + 1 : found
        } else {
            at = level.lastIndex { if case .folder = $0 { return true }; return false }.map { $0 + 1 } ?? 0
        }
        level.insert(.folder(id), at: at)
        levels[place.parent] = level
        return rebuilt(levels, folders: folders).folders
    }

    /// The folders less any not in `keeping` that hold no pin, directly or
    /// in a folder inside: an import that found every page of a folder
    /// already pinned makes no empty folder for it.
    static func withoutEmpty(_ folders: [PinFolder], keeping: Set<UUID>, pins: [PinDef]) -> [PinFolder] {
        let holding = Set(pins.compactMap(\.folder))
        var full = Set<UUID>()
        for id in holding where folders.contains(where: { $0.id == id }) {
            full.insert(id)
            full.formUnion(ancestors(of: id, in: folders))
        }
        return folders.filter { keeping.contains($0.id) || full.contains($0.id) || $0.isLive }
    }

    // MARK: - Arc's pinned list

    /// Arc's pinned list as pinned rows in folders: each of its folders a
    /// folder here, made inside `parent` unless one of the same name is
    /// already there, which is filled instead, at every depth Arc has.
    /// Returns the folders as they now are and each page with the folder it
    /// goes in, and the id its pin is to be made with.
    ///
    /// A folder made here stands where Arc has it among the pages of its
    /// level, below those before it and the rows already there (`pins`,
    /// the space's rows, each with its folder): made with no pins above
    /// it, every folder went above every page, and Arc's loose pages all
    /// fell to the end (#1152). One already there keeps its place.
    static func fromArc(_ nodes: [ArcSidebar.Node], into folders: [PinFolder], parent: UUID? = nil,
                        pins: [(id: UUID, folder: UUID?)] = [])
        -> (folders: [PinFolder], pages: [(id: UUID, item: ArcSidebar.Item, folder: UUID?)]) {
        var folders = folders
        var pages: [(id: UUID, item: ArcSidebar.Item, folder: UUID?)] = []
        func take(_ nodes: [ArcSidebar.Node], parent: UUID?) {
            var above = pins.filter { $0.folder == parent }.map(\.id)
            for node in nodes {
                switch node {
                case .item(let item):
                    let id = UUID()
                    pages.append((id, item, parent))
                    above.append(id)
                case .folder(let inner):
                    let id: UUID
                    if let same = folders.first(where: { $0.parent == parent && !$0.isLive && $0.name.localizedCaseInsensitiveCompare(inner.title) == .orderedSame }) {
                        id = same.id
                    } else {
                        id = UUID()
                        folders.append(PinFolder(id: id, name: inner.title, parent: parent, pinsAbove: above.isEmpty ? nil : above))
                    }
                    take(inner.items, parent: id)
                }
            }
        }
        take(nodes, parent: parent)
        return (folders, pages)
    }
}

/// pin-folders.json: each space's folders, shared by every window as the
/// pins are (see Pins.swift), and passed on with Pins.changed.
@MainActor
enum PinFolders {
    private(set) static var bySpace: [UUID: [PinFolder]] = [:]
    private static var loaded = false

    private static var file: URL { Store.file("pin-folders.json") }

    static func folders(_ space: UUID) -> [PinFolder] {
        load()
        return bySpace[space] ?? []
    }

    static func load() {
        guard !loaded else { return }
        loaded = true
        bySpace = read(file)
    }

    /// Read again from the file, as the next launch does: a test's.
    static func readAgain() {
        loaded = false
        load()
    }

    /// A file's folders. One that isn't a list by space at all, or can't be
    /// read, reads as none, and is set aside rather than written over by the
    /// next folder made (Store.read).
    nonisolated static func read(_ file: URL) -> [UUID: [PinFolder]] {
        Store.read(file) { data in
            (try? JSONSerialization.jsonObject(with: data)) is [String: Any] ? decode(data) : nil
        } ?? [:]
    }

    /// A space's folders as they now are, kept and passed to the other
    /// windows when they changed. `always`: passed on even unchanged, for
    /// a live folder whose fetch failed, to say so in its tooltip.
    static func set(_ space: UUID, _ folders: [PinFolder], from browser: Browser?, always: Bool = false) {
        load()
        let folders = PinTree.sanitized(folders)
        if (bySpace[space] ?? []) != folders {
            bySpace[space] = folders.isEmpty ? nil : folders
            save()
        } else if !always {
            return
        }
        NotificationCenter.default.post(name: Pins.changed, object: browser, userInfo: ["space": space])
    }

    /// A space deleted: its folders go with it.
    static func forget(_ space: UUID) {
        load()
        guard bySpace.removeValue(forKey: space) != nil else { return }
        save()
    }

    private static func save() {
        let all = bySpace
        Disk.write(file) { encode(all) }
    }

    /// Leniently: a space whose list won't read is a space with no folders,
    /// never a file that loses every other space's.
    nonisolated static func decode(_ data: Data) -> [UUID: [PinFolder]] {
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out: [UUID: [PinFolder]] = [:]
        for (key, value) in top {
            guard let space = UUID(uuidString: key),
                  let raw = try? JSONSerialization.data(withJSONObject: value),
                  let folders = try? JSONDecoder().decode([PinFolder].self, from: raw), !folders.isEmpty
            else { continue }
            out[space] = folders
        }
        return out
    }

    nonisolated static func encode(_ bySpace: [UUID: [PinFolder]]) -> Data? {
        var out: [String: [PinFolder]] = [:]
        for (space, folders) in bySpace where !folders.isEmpty { out[space.uuidString] = folders }
        return try? JSONEncoder().encode(out)
    }
}
