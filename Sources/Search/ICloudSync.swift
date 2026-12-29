import AppKit
import CloudKit
import Combine
import CryptoKit
import IOKit

// Sync with iCloud: the same open tabs, pins, spaces, bookmarks and a few
// settings on this Mac, Search on the iPhone, and other Macs, through the
// person's own iCloud. On for a new install once the welcome is left, off
// for anyone who had Search before until they turn it on (SyncDefault.swift;
// Settings › General › Sync with iCloud, or the What's New card). The rules
// are SYNC.md, followed to the letter. It is the only copy, for the iPhone's
// app too: a rule changes there first, then in both apps.
//
//   - CloudKit container iCloud.com.lunbrowser.lun, the private
//     database, one zone "Search", one record type "Item". CKSyncEngine.
//   - A record's name says what it holds: device.<uuid> (one device's open
//     tabs), history.<uuid> (the places it visited last), pins.<space>, pinfolders.<space> (the folders a space's pinned
//     rows are in, see PinFolders.swift), spaces, bookmarks, settings. A
//     record name a build doesn't know is kept and never applied, so a
//     Search from before pinfolders (1.0.16 and older) and the iPhone pass
//     it over and leave it be. Its JSON goes in
//     encryptedValues["data"]; "at" is when the device that wrote it changed
//     it. No other field, ever.
//   - The latest write wins, record by record; spaces, pins, pin folders
//     and bookmarks are merged one by one instead (PinMerge.swift,
//     BookmarkMerge.swift). Joining merges: the first
//     fetch comes before anything goes up, pins and bookmarks here are added
//     to iCloud's, and iCloud's settings win. Nothing is sent that is the
//     same JSON as the last one written or read (no echo).
//   - A join is over, record by record, once iCloud has taken this Mac's
//     first write of it. Until then another device's version is merged
//     with ours as joining merges, whatever the stamps say: two Macs
//     turned on at the same moment each keep what the other had.
//   - "Nothing" (no pins, pin folders or bookmarks, the one space or the
//     settings a new install has) goes up only when the last one is
//     removed here: never as where a Mac starts, nor for a file it
//     couldn't read.
//   - A record is written again over the last version read: this Mac's own
//     fields as it has them, anyone else's riding along untouched.
//   - Search's zone deleted (Delete Search's data from iCloud, anywhere):
//     sync turns off here and says why; nothing is put back.
//
// Only the Personal profile syncs: its spaces, each space's own pins, its
// bookmarks; the pins every space shows (Settings › Spaces & Pins) stay on
// this Mac. Open tabs go up as one list, every window's of every space,
// never a private tab, never a pinned one (pins travel as pins). History
// goes as each device's last places, the Personal profile's shared history
// only, read by the others and never merged into theirs. Passwords, cookies
// and site data never sync.
//
// The folder sync (Sync.swift, "Sync Macs through a folder") is the other way
// to do part of this. The two are never on together: each switch is off
// limits while the other is on, so they can't take turns undoing each
// other's changes.
//
// CloudKit needs the iCloud entitlements, which need a provisioning profile
// that carries the container. build.sh signs with them only when the
// profile does; a build without them says so in Settings and never touches
// CloudKit (creating a CKContainer there would end the app). Test runs
// (SEARCH_PROBE) never do either.

// MARK: - the shapes SYNC.md adds to the Mac's own (PinDef, Bookmark, Space)

/// One device's open tabs, as the other devices see them.
struct DeviceTabs: Codable, Equatable {
    struct Page: Codable, Equatable, Hashable {
        var url: String
        var title: String
        /// The tab group it is in on that device (idea 1093), one of
        /// `groups`. Absent for a tab in none, and from a device that has
        /// no groups or a Search from before them, which reads it as none.
        var group: UUID? = nil
    }

    /// A tab group on that device: its tabs are the pages that name it, in
    /// the order `tabs` has them.
    struct Group: Codable, Equatable, Hashable {
        var id: UUID
        var name: String
        /// Its colour's number, as the Mac's TabGroup keeps it; absent: none.
        var colour: Int? = nil
        var collapsed: Bool? = nil
        /// The group holding it on that device (a group can sit inside
        /// another); absent at the top, and from a device whose groups
        /// don't nest, so its JSON stays what it was. A reader that
        /// doesn't know it lists the group with the others.
        var parent: UUID? = nil
    }

    var name: String
    /// "ios" or "macos".
    var platform: String
    var at: Date
    var tabs: [Page]
    /// Absent while no tab is in a group (or groups are off there), so a
    /// device without them writes the same JSON it always has.
    var groups: [Group]? = nil

    /// The pages by group, in the groups' order, then those in none; a
    /// page naming a group the list doesn't have is in none.
    var sections: [(group: Group?, pages: [Page])] {
        let known = groups ?? []
        let ids = Set(known.map(\.id))
        let grouped = known.map { group in (group: Optional(group), pages: tabs.filter { $0.group == group.id }) }
            .filter { !$0.pages.isEmpty }
        let loose = tabs.filter { $0.group.map { !ids.contains($0) } ?? true }
        return grouped + (loose.isEmpty ? [] : [(group: nil, pages: loose)])
    }
}

/// The places one device visited last, as the other devices see them: its
/// newest, at most `limit`. Only that device writes it, so it is never
/// merged; the others offer what's in it as they offer its open tabs.
struct DeviceHistory: Codable, Equatable {
    struct Place: Codable, Equatable, Hashable {
        var url: String
        var title: String
        var count: Int
        var last: Date
    }

    var name: String
    var at: Date
    var places: [Place]

    /// About 100 KB of JSON, well under what one record may hold (1 MB).
    static let limit = 500

    /// Places as they go up: newest first, at most `limit`, addresses too
    /// long to be worth sending left out, long titles cut.
    static func trimmed(_ places: [Place]) -> [Place] {
        places.filter { $0.url.count <= 2048 }
            .sorted { $0.last > $1.last }
            .prefix(limit)
            .map { place in
                var place = place
                if place.title.count > 300 { place.title = String(place.title.prefix(300)) }
                return place
            }
    }
}

/// The settings every device shares, and only these.
struct SharedSettings: Codable, Equatable {
    /// Engine's raw value.
    var engine: String?
    /// The custom engine's template.
    var custom: String?
    /// The custom engine's suggestions address: https, with %s where the
    /// words go. Nil or empty, and it has none, as before.
    var suggest: String? = nil
    /// Look's raw value.
    var look: String?
}

// MARK: - what is kept between launches

/// What sync remembers: when each record last changed, its last JSON (in
/// this app's canonical encoding), the server's fields for each record, and
/// the engine's place. Pure: the rules live here and are tested here.
struct ICloudLedger: Codable, Equatable {
    var device = UUID().uuidString
    /// The first full fetch is done: from then on, what changes here goes up.
    var joined = false
    var at: [String: Date] = [:]
    var values: [String: Data] = [:]
    /// Each record's system fields, archived (CKRecord.encodeSystemFields),
    /// so a save isn't taken for a stranger's.
    var fields: [String: Data] = [:]
    /// CKSyncEngine.State.Serialization, encoded.
    var state: Data?
    /// Kept by a build that applies pinfolders records. A ledger kept by
    /// one from before (1.0.16) may hold such records, read and set aside:
    /// they are merged in once, before anything goes up (ICloudSync.catchUp).
    /// Optional, so a ledger without it still reads, and an older build
    /// reading this one passes it over.
    var folders: Bool?
    /// Kept by a build that knows a pinned split's name (PinDef.pairName)
    /// and the way it lies (PinDef.stacked), for the same reason: see
    /// ICloudSync.catchUpNames.
    var pairNames: Bool?
    /// Which Mac kept this ledger: ThisMac.fingerprint, a hash, never the
    /// hardware UUID itself, and never sent anywhere. Optional, so a ledger
    /// from before it still reads.
    var mac: String?
    /// Offered, and not yet taken by iCloud: handed to the engine again at
    /// the next launch (ICloudSync.begin), since a quit, or a crash, may
    /// come before the engine has sent them or kept that it should.
    /// Optional, so a ledger from before it still reads.
    var unsent: Set<String>?
    /// Records this Mac is still joining: its first write of each (the
    /// join's own, or one with nothing read under it) is not yet taken by
    /// iCloud, so another device's version has never met this Mac's list.
    /// One that comes meanwhile is merged, not weighed by its stamp
    /// (ICloudSync.arrived). Optional, so a ledger from before it reads.
    var joining: Set<String>?
    /// The spaces list as iCloud last had it, as far as this Mac knows: the
    /// last one read, or the last one iCloud took from here. What changed
    /// on each side since is told apart against it, so another Mac's list
    /// is merged space by space (ICloudMerge.merge(spaces:)). Optional, so
    /// a ledger from before it still reads.
    var spacesBase: Data?
    /// The bookmarks as iCloud last had them, by record: each as last read,
    /// or as last taken from here. Never what is still on its way up. What
    /// is missing from a list that comes was deleted there only if it is in
    /// this one (ICloudMerge.merge(bookmarks:)). Optional, so a ledger from
    /// before it still reads (ICloudSync.bookmarksBase).
    var bookmarksBase: [String: Data]?
    /// Each space's pins and pin folders as iCloud last had them, by
    /// record, as `bookmarksBase` (ICloudMerge.merge(pins:)). Optional, so a
    /// ledger from before it still reads (ICloudSync.pinsBase).
    var pinsBase: [String: Data]?
    /// The spaces, pins and pin folders were copied before the first merge
    /// under this ledger (ICloudSync.copyFirst). Optional, as above: one
    /// from before the copies takes them before the next merge.
    var copied: Bool?
    /// Times this Mac's history was cleared in (Clear History): another
    /// device's places from then are not offered here either, though that
    /// device still has them. Optional, so a ledger from before it reads.
    var cleared: [Cleared]?
    /// Lists every device shares whose version in iCloud this Lun can't
    /// read, as they came: a newer Lun wrote them. Ours isn't sent over one
    /// (ICloudSync.outgoing), and a Lun that can read it takes it at its
    /// first launch (`reread`), since iCloud won't hand it over again.
    /// Optional, so a ledger from before it reads.
    var unread: [String: Unread]?
    /// Kept by a build that notes every space it ever held (SpaceTrail),
    /// this one's emptying included. An older build drops it, and its
    /// ledger, empty or not, may have held any of Personal's.
    var noted: Bool?

    struct Unread: Codable, Equatable {
        var data: Data
        var at: Date
    }

    struct Cleared: Codable, Equatable {
        var from: Date
        var to: Date
    }

    /// This Mac has read or written a record in Lun's zone, so the zone has
    /// been there. Gone now, somebody deleted it, and this Mac may not make
    /// it again (ICloudSync.begin).
    var knowsZone: Bool { !fields.isEmpty }

    var deviceKey: String { "device." + device }
    var historyKey: String { "history." + device }

    /// This ledger, as `mac`'s own. One that came from another Mac
    /// (Migration Assistant, a backup restored on a new Mac) carries that
    /// Mac's device id, and the two would take each other's tabs for their
    /// own and never see each other: it starts again as a new device,
    /// joining, as turning sync on does. What is on this Mac stays; the
    /// other Mac's record in iCloud is left alone. A ledger from before the
    /// fingerprint is taken as this Mac's.
    func claimed(by mac: String?) -> ICloudLedger {
        guard let mac, self.mac != mac else { return self }
        if self.mac == nil {
            var mine = self
            mine.mac = mac
            return mine
        }
        return ICloudLedger(folders: true, mac: mac, noted: true)
    }

    /// Something here, offered: true when it differs from the last JSON
    /// written or read, and is now stamped and due to go up. Nothing before
    /// the first fetch.
    mutating func offer(_ key: String, _ data: Data, now: Date) -> Bool {
        guard joined, values[key] != data else { return false }
        values[key] = data
        at[key] = now
        return true
    }

    enum Arrival: Equatable {
        /// Ours is newer: ignored, and ours goes up again.
        case stale
        /// Taken: kept, and applied here.
        case taken
    }

    /// A record from iCloud. `canonical` is its JSON as this app writes it.
    mutating func arrive(_ key: String, canonical: Data, at stamp: Date) -> Arrival {
        if let ours = at[key], ours > stamp, values[key] != nil { return .stale }
        values[key] = canonical
        at[key] = stamp
        return .taken
    }

    /// A save refused because the server has another version: true when
    /// ours is the newer one and goes up again over it.
    func oursWins(_ key: String, serverAt: Date) -> Bool {
        guard let ours = at[key], values[key] != nil else { return false }
        return ours > serverAt
    }

    mutating func removed(_ key: String) {
        values[key] = nil
        at[key] = nil
        fields[key] = nil
        if key == "spaces" { spacesBase = nil }
        pinsBase?[key] = nil
        if ICloudMerge.bookmarksPart(key) != nil {
            bookmarksBase?[key] = nil
            unsent?.remove(key)
            joining?.remove(key)
        }
    }

    /// Everything forgotten but which device this is.
    func fresh() -> ICloudLedger { ICloudLedger(device: device, folders: true, mac: mac, noted: true) }
}

/// Something that tells this Mac from one set up from it with Migration
/// Assistant, which copies Search's files and settings: a hash of the
/// hardware UUID, salted, cut short. Kept only beside the sync ids, on this
/// Mac; nil where IOKit says nothing.
enum ThisMac {
    nonisolated static let fingerprint: String? = {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard let uuid = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String, !uuid.isEmpty else { return nil }
        return hash(uuid)
    }()

    nonisolated static func hash(_ uuid: String) -> String {
        SHA256.hash(data: Data(("search.sync.mac:" + uuid).utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - the rules, worked out

enum ICloudMerge {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    static func encode<T: Encodable>(_ value: T) -> Data? { try? encoder.encode(value) }

    /// What a record holds, for passing through what this Mac doesn't know.
    enum Shape {
        case device, pins, folders, bookmarks, spaces, settings
    }

    /// The fields each shape's Mac type writes: its own, which it sets or
    /// clears. Any other field in a record is someone else's and rides
    /// along untouched (SYNC.md, "Fields a device doesn't know ride along").
    /// ICloudSyncTests checks these against the types themselves.
    static let known: [Shape: Set<String>] = [
        .pins: ["id", "letter", "home", "title", "name", "listed", "folder", "pair", "stacked", "pairName"],
        .folders: ["id", "name", "parent", "feed", "pinsAbove"],
        .bookmarks: ["id", "title", "url", "children"],
        .spaces: ["id", "name", "colour", "icon", "sharesSignIns", "downloads", "profile", "gradient", "strength", "dial", "ownColour", "grain",
                  "appearance"],
        .settings: ["engine", "custom", "suggest", "look"],
    ]

    /// JSON as both apps compare it: sorted keys, by one writer, so what was
    /// read and what goes up are alike byte for byte when they say the same.
    static func canonical(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    }

    /// This Mac's value as it goes up: its own fields as it has them, laid
    /// over the last version written or read, so fields it doesn't know
    /// stay as they were. A pin, a bookmark or a space is matched by id;
    /// a bookmark wherever it now is in the tree.
    static func outgoing<T: Encodable>(_ value: T, over last: Data?, shape: Shape) -> Data? {
        guard let data = encode(value) else { return nil }
        guard shape != .device, let keys = known[shape], let last,
              let before = try? JSONSerialization.jsonObject(with: last),
              let mine = try? JSONSerialization.jsonObject(with: data)
        else { return canonical(data) }

        func keep(_ mine: [String: Any], _ before: [String: Any]?) -> [String: Any] {
            var out = mine
            for (key, value) in before ?? [:] where !keys.contains(key) { out[key] = value }
            // A row made a square, or taken out of its folder, is said: with
            // the last one just left out, the list would say nothing of rows
            // and read as one from a device that has none (`carryRows`).
            if shape == .pins {
                for key in ["listed", "folder"] where out[key] == nil && before?[key] != nil { out[key] = NSNull() }
            }
            return out
        }
        func byID(_ list: Any?) -> [String: [String: Any]] {
            var out: [String: [String: Any]] = [:]
            func walk(_ nodes: [[String: Any]]) {
                for node in nodes {
                    if let id = node["id"] as? String { out[id] = node }
                    if shape == .bookmarks, let children = node["children"] as? [[String: Any]] { walk(children) }
                }
            }
            walk(list as? [[String: Any]] ?? [])
            return out
        }
        let merged: Any
        switch shape {
        case .settings:
            merged = keep(mine as? [String: Any] ?? [:], before as? [String: Any])
        case .pins, .folders, .spaces, .bookmarks:
            let old = byID(before)
            func each(_ nodes: [[String: Any]]) -> [[String: Any]] {
                nodes.map { node in
                    var out = keep(node, (node["id"] as? String).flatMap { old[$0] })
                    if shape == .bookmarks, let children = node["children"] as? [[String: Any]] { out["children"] = each(children) }
                    return out
                }
            }
            merged = each(mine as? [[String: Any]] ?? [])
        case .device:
            merged = mine
        }
        guard let out = try? JSONSerialization.data(withJSONObject: merged, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return canonical(data) }
        return out
    }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? { try? JSONDecoder().decode(type, from: data) }

    /// The tabs that go up: ordinary web pages, no pin, never a private tab,
    /// each address once.
    static func pages(_ tabs: [(url: URL?, title: String, shy: Bool, pinned: Bool)]) -> [DeviceTabs.Page] {
        pages(tabs.map { (url: $0.url, title: $0.title, shy: $0.shy, pinned: $0.pinned, group: nil) })
    }

    /// The same, each with the group it is in (idea 1093).
    static func pages(_ tabs: [(url: URL?, title: String, shy: Bool, pinned: Bool, group: UUID?)]) -> [DeviceTabs.Page] {
        var seen = Set<String>()
        return tabs.compactMap { tab in
            guard !tab.shy, !tab.pinned, let url = tab.url,
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  seen.insert(url.absoluteString).inserted
            else { return nil }
            return DeviceTabs.Page(url: url.absoluteString, title: tab.title, group: tab.group)
        }
    }

    /// The groups that go up with the pages: those a page that goes up is
    /// in, in the order the pages first name them, each once. Nil when
    /// there is none, so the record is the same JSON as before groups.
    static func groups(_ all: [TabGroup], for pages: [DeviceTabs.Page]) -> [DeviceTabs.Group]? {
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<UUID>()
        // A page's group, then each group around it not already listed,
        // so the tree comes across whole.
        let out = pages.compactMap(\.group).flatMap { id -> [DeviceTabs.Group] in
            var chain: [DeviceTabs.Group] = []
            var next: UUID? = id
            while let current = next, seen.insert(current).inserted, let group = byID[current] {
                chain.append(DeviceTabs.Group(id: group.id, name: group.name, colour: group.colour,
                                              collapsed: group.collapsed ? true : nil, parent: group.parent))
                next = group.parent
            }
            return chain
        }
        return out.isEmpty ? nil : out
    }

    /// Joining: iCloud's pins, then each of ours not already there by id or
    /// by address.
    static func union(pins theirs: [PinDef], _ ours: [PinDef]) -> [PinDef] {
        theirs + ours.filter { mine in !theirs.contains { $0.id == mine.id || $0.home == mine.home } }
    }

    /// The spaces a new install has, and a spaces.json that didn't read
    /// gives: the first one, as it is made. Not a list anyone chose.
    static func isStart(spaces: [Space]) -> Bool { spaces.map(forCloud) == [Space.first()] }

    /// The settings a new install has.
    static let startSettings = SharedSettings(engine: Engine.standard.rawValue, custom: "", suggest: "",
                                              look: Look.system.rawValue)

    /// Joining: iCloud's spaces, then ours it doesn't have.
    static func union(spaces theirs: [Space], _ ours: [Space]) -> [Space] {
        theirs + ours.filter { mine in !theirs.contains { $0.id == mine.id } }
    }

    /// Ours as they go up: with those of the record that live in another
    /// profile here (`away`), as it has them and where. Left out, they would
    /// read as deleted, and every other Mac would delete them, sign-ins and
    /// all.
    static func carrying(_ ours: [Space], away: Set<UUID>, record: [Space]) -> [Space] {
        let mine = Set(ours.map(\.id))
        var out = ours
        for (at, space) in record.enumerated() where away.contains(space.id) && !mine.contains(space.id) {
            let after = record[..<at].last { before in out.contains { $0.id == before.id } }
            out.insert(space, at: after.flatMap { before in out.firstIndex { $0.id == before.id } }.map { $0 + 1 } ?? 0)
        }
        return out
    }

    /// Another Mac's spaces met with ours, space by space (#520). `base` is
    /// the list iCloud had as this Mac last knew it: what changed on one
    /// side since then is kept, whichever list is newer. A space made on
    /// either side stays, one deleted on either side goes, and one changed
    /// on both is the newer list's. Taking the newer list whole lost a space
    /// made on one Mac, and a colour changed there, to a list the other Mac
    /// wrote without them. The order is the one of the side that changed
    /// it. With no base nothing is taken for deleted, nor from a lost list
    /// (`isLost`): what it adds and changes is taken, in our order. Nor may
    /// the two deletions leave none: each Mac kept a space, so both stay.
    /// The one Lun makes when it finds none would go up in their place, and
    /// empty the pins of the first.
    static func merge(spaces theirs: [Space], ours: [Space], base: [Space]?, theirsNewer: Bool) -> [Space] {
        func byID(_ list: [Space]) -> [UUID: Space] { Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }) }
        let was = byID(base ?? []), mine = byID(ours), their = byID(theirs)
        let lost = isLost(spaces: theirs, ours: ours, base: base)
        func kept(_ id: UUID) -> Space? {
            switch (mine[id], their[id]) {
            case let (m?, t?):
                guard let before = was[id].map(forCloud) else { return theirsNewer ? t : m }
                let ourChange = forCloud(m) != before, theirChange = forCloud(t) != before
                if ourChange != theirChange { return ourChange ? m : t }
                return theirsNewer ? t : m
            case let (m?, nil): return was[id] == nil || lost ? m : nil
            case let (nil, t?): return was[id] == nil ? t : nil
            case (nil, nil): return nil
            }
        }
        // The order of the spaces all three have, to tell who moved them.
        func order(_ list: [Space]) -> [UUID] {
            list.map(\.id).filter { was[$0] != nil && mine[$0] != nil && their[$0] != nil }
        }
        let oursLead = lost || (order(ours) != order(base ?? []) && order(theirs) == order(base ?? []))
        let lead = oursLead ? ours : theirs, other = oursLead ? theirs : ours
        var ids = lead.map(\.id)
        // The other side's new ones after the space they follow there.
        for (at, space) in other.enumerated() where !ids.contains(space.id) {
            let after = other[..<at].last { ids.contains($0.id) }.flatMap { ids.firstIndex(of: $0.id) }
            ids.insert(space.id, at: after.map { $0 + 1 } ?? 0)
        }
        let met = ids.compactMap(kept)
        return met.isEmpty ? (base ?? []).compactMap { mine[$0.id] ?? their[$0.id] } : met
    }

    /// Whether a list of spaces from another device was lost rather than
    /// changed: two or more of the spaces here that iCloud had are missing
    /// from it at once, or it has none at all, when there is always one.
    /// The first never counts, as it is never taken away. Each space it
    /// lacks would go from this Mac with its tabs, its pins and its
    /// sign-ins, and spaces are deleted one at a time. The price: two
    /// deleted while this Mac was away come back (SYNC.md).
    static func isLost(spaces theirs: [Space], ours: [Space], base: [Space]?) -> Bool {
        if theirs.isEmpty { return true }
        let was = Set((base ?? []).map(\.id)), there = Set(theirs.map(\.id))
        return ours.filter { !$0.isFirst && was.contains($0.id) && !there.contains($0.id) }.count >= 2
    }

    // MARK: pin folders

    /// The record of a space's pin folders: pinfolders.<space>.
    static func foldersKey(_ space: UUID) -> String { "pinfolders." + space.uuidString }

    /// A pin folder as it goes up: what it is and where, never how this
    /// Mac shows it. Whether it is folded stays on each Mac, as a tab
    /// group's does; a live folder's posts are fetched by each Mac itself
    /// (two Macs fetching a minute apart would otherwise take turns
    /// writing them).
    struct CloudFolder: Codable, Equatable {
        var id: UUID
        var name: String
        var parent: UUID?
        var feed: URL?
        var pinsAbove: [UUID]?
    }

    static func forCloud(_ folder: PinFolder) -> CloudFolder {
        CloudFolder(id: folder.id, name: folder.name, parent: folder.parent, feed: folder.feed, pinsAbove: folder.pinsAbove)
    }

    /// The folders iCloud has, made this Mac's: each one folded or not as
    /// it is here, and a live folder's posts kept while its feed is the
    /// same. `joining`: ours iCloud doesn't have yet come after, so a Mac
    /// joining loses none of its own.
    static func adopt(folders theirs: [PinFolder], local: [PinFolder], joining: Bool) -> [PinFolder] {
        var out = theirs.map { folder -> PinFolder in
            var folder = folder
            let mine = local.first { $0.id == folder.id }
            folder.collapsed = mine?.collapsed ?? false
            folder.items = folder.feed != nil && mine?.feed == folder.feed ? mine?.items : nil
            return folder
        }
        if joining { out += local.filter { mine in !theirs.contains { $0.id == mine.id } } }
        return out
    }

    /// A space as it goes up: nothing only this Mac's (its downloads folder)
    /// and no profile (only Personal's go).
    static func forCloud(_ space: Space) -> Space {
        var space = space
        space.downloads = nil
        space.profile = nil
        return space
    }

    /// The spaces iCloud has, made this Mac's: each one's downloads folder,
    /// and whether it has sign-ins of its own (fixed once it is made: a
    /// store can't change under its open tabs), kept from here; the first
    /// space never taken away.
    static func adopt(spaces theirs: [Space], local: [Space]) -> [Space] {
        var out = theirs.map { space -> Space in
            var space = forCloud(space)
            if let mine = local.first(where: { $0.id == space.id }) {
                space.downloads = mine.downloads
                space.sharesSignIns = mine.sharesSignIns
            }
            return space
        }
        // Unless it was deleted here, and Personal's home is another space.
        if !out.contains(where: \.isFirst), Spaces.home(of: Profile.personalID) == Space.firstID {
            out.insert(local.first(where: \.isFirst) ?? Space.first(), at: 0)
        }
        return out
    }

    /// Pins from a device that doesn't know rows or pin folders (the
    /// iPhone's PinDef has neither): the ones here keep theirs, so a change
    /// made there doesn't undo how this Mac shows them. Only when nothing in
    /// what came says either.
    static func carryRows(_ incoming: [PinDef], raw: Data, local: [PinDef]) -> [PinDef] {
        guard let list = try? JSONSerialization.jsonObject(with: raw) as? [[String: Any]],
              !list.contains(where: { $0["listed"] != nil || $0["folder"] != nil })
        else { return incoming }
        return incoming.map { def in
            guard let mine = local.first(where: { $0.id == def.id }) else { return def }
            var def = def
            def.listed = mine.listed
            def.folder = mine.folder
            return def
        }
    }

    /// `pins`, a split with no name of its own under the one the record has
    /// for the same pins, and one above the other where it lies so there
    /// (ICloudSync.catchUpNames).
    static func splitNames(_ pins: [PinDef], from record: [PinDef]) -> [PinDef] {
        pins.map { pin in
            guard pin.pair != nil, let known = record.first(where: { $0.id == pin.id && $0.pair != nil }) else { return pin }
            var pin = pin
            pin.pairName = pin.pairName ?? known.pairName
            pin.stacked = pin.stacked ?? known.stacked
            return pin
        }
    }

    @MainActor static func settings(_ prefs: Preferences) -> SharedSettings {
        SharedSettings(engine: prefs.engine.rawValue, custom: prefs.customEngine,
                       suggest: prefs.customSuggest, look: prefs.look.rawValue)
    }

    /// iCloud's settings here: only the four, and only values this build
    /// knows.
    @MainActor static func apply(_ settings: SharedSettings, to prefs: Preferences) {
        if let raw = settings.engine, let engine = Engine(rawValue: raw), engine != prefs.engine { prefs.engine = engine }
        if let custom = settings.custom, custom != prefs.customEngine { prefs.customEngine = custom }
        if let suggest = settings.suggest, suggest != prefs.customSuggest { prefs.customSuggest = suggest }
        if let raw = settings.look, let look = Look(rawValue: raw), look != prefs.look { prefs.look = look }
    }
}

// MARK: - the two sides it stands between

/// CloudKit, or a stand-in for it in the tests.
@MainActor
protocol ICloudEngine: AnyObject {
    func save(_ keys: [String])
    func delete(_ keys: [String])
    /// Everything new in iCloud: arrives through ICloudSync.arrived.
    func fetch() async throws
    func send() async throws
    /// Search's zone, gone from iCloud for every device.
    func eraseZone() async throws
    func account() async -> ICloudSync.Account
    /// Whether Lun's zone may be made by this Mac. True makes it, if it
    /// isn't there; false takes back one still waiting to be made, in the
    /// state kept from an earlier run.
    func makesZone(_ may: Bool)
    /// The records it still has to send by itself. One offered, not in
    /// iCloud and not here either was refused, and let go of.
    func unsent() -> Set<String>
    func close()
}

extension ICloudEngine {
    /// None, for a stand-in that sends what it is given.
    func unsent() -> Set<String> { [] }
    /// Nothing to do, for a stand-in with no zone.
    func makesZone(_ may: Bool) {}
}

/// What sync reads and changes on this Mac, or a stand-in in the tests.
@MainActor
protocol ICloudLocal: AnyObject {
    var deviceName: String { get }
    func openTabs() -> [DeviceTabs.Page]
    /// The groups the open tabs are in (see ICloudMerge.groups).
    func openGroups(for pages: [DeviceTabs.Page]) -> [DeviceTabs.Group]?
    func spaces() -> [Space]
    /// The spaces of other profiles, which don't sync, and those moved to
    /// one, deleted there or not. One iCloud has was Personal's once
    /// (SpaceMove).
    func spacesAway() -> Set<UUID>
    /// iCloud has, or is about to have, these: they stay in Personal from
    /// now on (SpaceTrail).
    func synced(_ spaces: Set<UUID>)
    /// `removing`: spaces here and not in `spaces` are deleted, as Delete
    /// Space does.
    func adopt(spaces: [Space], removing: Bool)
    func pins(_ space: UUID) -> [PinDef]
    func adopt(pins: [PinDef], space: UUID)
    /// The pins this Mac shows in every space, in none's own list.
    func pinsInEverySpace() -> [PinDef]
    /// A space's pin folders (PinFolders.swift), kept whether or not this
    /// Mac draws them: with Folders in pinned rows off they wait for the
    /// switch, as the folders this Mac made itself do.
    func pinFolders(_ space: UUID) -> [PinFolder]
    func adopt(pinFolders: [PinFolder], space: UUID)
    func bookmarks() -> [Bookmark]
    func adopt(bookmarks: [Bookmark])
    /// Before sync takes `losing` out of `bookmarks`: they are kept in a
    /// file on this Mac (KeptBookmarks.swift). False when they couldn't be.
    func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool
    func settings() -> SharedSettings
    func adopt(settings: SharedSettings)
    /// The places this Mac visited, newest first; nil while the history is
    /// still being read from its file, when what it holds isn't known yet.
    func history() -> [DeviceHistory.Place]?
    /// Whether the spaces, pins or pin folders didn't read since this was
    /// last asked, and are an older copy or none (Store.misread).
    func misread() -> Bool
    /// The files of the spaces, pins and pin folders copied as they are,
    /// before another device's are merged in (Backups.beforeSync). False
    /// when they couldn't be.
    func copyLists() -> Bool
}

extension ICloudLocal {
    /// Never, for a stand-in with no files.
    func misread() -> Bool { false }
    /// Nothing to copy, for the same.
    func copyLists() -> Bool { true }
    /// None, for a stand-in with one profile.
    func spacesAway() -> Set<UUID> { [] }
    func synced(_ spaces: Set<UUID>) {}
    /// None, for a stand-in whose spaces each have their own.
    func pinsInEverySpace() -> [PinDef] { [] }
    /// None, for a stand-in that has no groups.
    func openGroups(for pages: [DeviceTabs.Page]) -> [DeviceTabs.Group]? { nil }
    /// Not known, for a stand-in that has no history: none goes up.
    func history() -> [DeviceHistory.Place]? { nil }
}

// MARK: - sync

@MainActor
final class ICloudSync: ObservableObject {
    static let shared = ICloudSync(
        local: MacSide(),
        defaults: Store.settings,
        file: Store.file("icloud.json"),
        // Never in a test run, and only in a build signed for it.
        available: !Store.testing && ICloudSync.entitled,
        makeEngine: { owner, state in CloudKitEngine(owner: owner, state: state) }
    )

    nonisolated static let containerID = "iCloud.com.lunbrowser.lun"
    nonisolated static let zoneName = "Search"
    nonisolated static let recordType = "Item"
    nonisolated static let onKey = "icloud.sync"
    /// Why sync turned itself off, for the setting's line until it is
    /// turned on again.
    nonisolated static let offKey = "icloud.off"
    /// Set when the switch was turned on in a build that could sync
    /// (`turnOn`), and not by a choice that waited: what `start` goes by
    /// while SyncDefault.asksFirst.
    nonisolated static let askedKey = "icloud.sync.asked"

    /// Set from when Lun's data was to be deleted from iCloud until it was.
    nonisolated static let eraseKey = "icloud.erase.due"

    enum Account: Equatable {
        /// Not asked yet.
        case unknown
        case signedIn, signedOut, restricted
        /// Signed in to iCloud, with iCloud turned off for Search.
        case offForSearch
        /// CKAccountStatus.temporarilyUnavailable: the Apple Account wants
        /// something (terms, a password) before iCloud carries on.
        case needsAttention
        /// CKAccountStatus.couldNotDetermine, or asking failed: tried again
        /// later (`retryLater`).
        case unreachable
    }

    /// CloudKit's answer, as this Mac tells it. `signedInToICloud`: the
    /// Mac has an iCloud account at all (FileManager's ubiquity token), so
    /// "no account" for Search's container means iCloud is off for Search.
    nonisolated static func account(_ status: CKAccountStatus?, signedInToICloud: Bool) -> Account {
        guard let status else { return .unreachable }
        switch status {
        case .available: return .signedIn
        case .noAccount: return signedInToICloud ? .offForSearch : .signedOut
        case .restricted: return .restricted
        case .temporarilyUnavailable: return .needsAttention
        case .couldNotDetermine: return .unreachable
        @unknown default: return .unreachable
        }
    }

    /// Why it isn't syncing, under "Sync with iCloud" (idea 1330). None
    /// while signed in, or before iCloud has been asked.
    nonisolated static func line(_ account: Account) -> String? {
        switch account {
        case .signedIn, .unknown: return nil
        case .signedOut: return "Sign in to iCloud in System Settings"
        case .offForSearch: return "Turn on iCloud for Lun in System Settings › Apple Account › iCloud"
        case .restricted: return "iCloud is restricted on this Mac"
        case .needsAttention: return "Your Apple Account needs attention in System Settings"
        case .unreachable: return "Couldn't reach iCloud. Trying again."
        }
    }

    /// The wait before the next try after iCloud couldn't be reached:
    /// 30 s, doubling, at most 15 min.
    nonisolated static func backoff(_ attempt: Int) -> TimeInterval {
        min(30 * pow(2, Double(min(attempt, 10))), 900)
    }

    /// The line under the row about which profile goes to iCloud: only
    /// with more than one profile. `elsewhere`: the window in front is
    /// another profile's, whose tabs, pins and bookmarks don't sync.
    nonisolated static func profileLine(several: Bool, name: String, elsewhere: Bool) -> String? {
        guard several else { return nil }
        return elsewhere ? "Syncs the \(name) profile · Switch to \(name) to sync" : "Syncs the \(name) profile"
    }

    /// Turned on in Settings.
    @Published private(set) var on: Bool
    /// The other devices' open tabs, by device id.
    @Published private(set) var others: [String: DeviceTabs] = [:]
    /// The other devices' last places, by device id.
    @Published private(set) var othersHistory: [String: DeviceHistory] = [:]
    @Published private(set) var lastSynced: Date?
    @Published private(set) var problem: String?
    @Published private(set) var account: Account = .unknown
    /// Lun's data was to be deleted from iCloud, and may still be there: the
    /// Mac was offline, or Lun was quit first. Off since, and Delete is
    /// still offered (Settings), until it is gone or sync is on again.
    @Published private(set) var eraseDue: Bool
    /// It is being deleted now.
    @Published private var erasing = false

    /// This build can: signed with the iCloud entitlements, not a test run.
    let available: Bool

    private(set) var ledger = ICloudLedger()
    private(set) var engine: ICloudEngine?
    private let local: ICloudLocal
    private let defaults: UserDefaults
    private let file: URL?
    private let makeEngine: (ICloudSync, Data?) -> ICloudEngine
    /// ThisMac.fingerprint, or a stand-in in the tests.
    private let mac: String?
    private var bag: Set<AnyCancellable> = []
    private var timer: Timer?
    private var pending: DispatchWorkItem?
    private var joining = false
    private var ticks = 0
    /// The next try after iCloud couldn't be reached, and how many came
    /// before it; one at a time.
    private var retry: DispatchWorkItem?
    private(set) var retries = 0
    /// The wait before that try, for the tests and the bench.
    private(set) var retryDelay: TimeInterval?
    /// Shrinks the waits in the tests.
    var retryScale: TimeInterval = 1
    /// How often this Mac's history goes up while it browses: every page
    /// would be a write. A clearing goes up at once (`historyCleared`).
    var historyPace: TimeInterval = 300
    /// History was cleared here: the next publish sends it whatever the pace.
    private var historyDue = false

    init(local: ICloudLocal, defaults: UserDefaults, file: URL?, available: Bool,
         mac: String? = ThisMac.fingerprint,
         makeEngine: @escaping (ICloudSync, Data?) -> ICloudEngine) {
        self.local = local
        self.defaults = defaults
        self.file = file
        self.available = available
        self.mac = mac
        self.makeEngine = makeEngine
        ledger.mac = mac
        on = defaults.bool(forKey: ICloudSync.onKey)
        eraseDue = defaults.bool(forKey: ICloudSync.eraseKey)
    }

    /// Anything running, waiting or listening: nothing while it's off.
    var isScheduled: Bool { engine != nil || timer != nil || pending != nil || !bag.isEmpty }

    var joined: Bool { ledger.joined }

    // MARK: never from inside CloudKit's callbacks
    //
    // CloudKit stops the app ("Cannot await a call into CKSyncEngine from
    // within a delegate callback…") when a call that comes back to the
    // delegate is awaited inside one of its callbacks, and a plain Task
    // started from a callback counts as inside it: it inherits the
    // callback's context. Sign-in arrives as a callback, and joining
    // awaits a fetch. So all work that awaits the engine starts in a
    // detached task, and every awaited call into the engine is made from
    // one, whoever calls; what it changes here is changed on the main
    // actor, after.

    /// Work that awaits the engine, in a task of its own.
    private func detach(_ work: @escaping @MainActor (ICloudSync) async -> Void) {
        Task.detached { [weak self] in
            guard let self else { return }
            await work(self)
        }
    }

    /// One awaited call into the engine, in a task of its own.
    private static func outside<T>(_ call: @escaping @Sendable () async throws -> T) async throws -> T {
        try await Task.detached { try await call() }.value
    }

    /// The running process's own signature, as for passkeys
    /// (Preferences.entitledToPasskeys): the container, with CloudKit.
    nonisolated static var entitled: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let containers = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil)
        let services = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil)
        return ((containers as? [String]) ?? []).contains(containerID)
            && ((services as? [String]) ?? []).contains("CloudKit")
    }

    // MARK: on and off

    /// At launch: carries on if it was on.
    func start() {
        guard on, available, engine == nil, !Sync.shared.on else { return }
        let saved = load()
        // A choice that waited: made on the welcome, on by default there,
        // in a build that couldn't sync. Not taken up by the first build
        // that can (SyncDefault.asksFirst): the switch reads off, and on is
        // a click in Settings. Not a Mac that has synced: its ledger says
        // it joined, or its switch was turned on where it could.
        if SyncDefault.asksFirst, !defaults.bool(forKey: ICloudSync.askedKey), saved?.joined != true {
            on = false
            defaults.removeObject(forKey: ICloudSync.onKey)
            return
        }
        if let saved {
            ledger = saved.claimed(by: mac)
            // Its spaces, and those it may have had, were noted just before
            // (SpaceTrail.settle, at launch).
            ledger.noted = true
            if ledger != saved { save() }
        } else {
            ledger = ledger.fresh()
        }
        recover()
        begin()
    }

    /// A launch that finds nothing where the last record written or read
    /// has something: a space with no pins or no pin folders, no
    /// bookmarks, the first space alone. Its file didn't read, or was put
    /// back empty. Nobody removed them (that is seen while Lun runs, and
    /// goes up then, or is kept at quit: `flush`), so they come back from
    /// that record, as a Mac joining takes iCloud's, before anything goes
    /// up (SYNC.md, "Nothing is never where a device starts"). Spaces
    /// first, so the rest have theirs: a space comes back under its own
    /// id, which its tabs, pins and sign-ins on this Mac are kept by.
    ///
    /// Lists back from an older copy (Backups) are no more a place to start
    /// from, and aren't empty to be told by: they are met the same way,
    /// iCloud's first. What was deleted here since that copy was made can
    /// come back; what was added since would have gone from every device.
    ///
    /// Bookmarks come back when most of them are missing as well: an old
    /// bookmarks.json put back would go up as the newest list (#1743).
    /// Fewer missing are taken for deleted just before Lun ended, and the
    /// list as it was is kept in a file in case they weren't. A space's pins
    /// and pin folders the same, but for that file.
    private func recover() {
        guard ledger.joined else { return }
        copyFirst()
        if ledger.pinsBase == nil {
            ledger.pinsBase = pinsBase()
            save()
        }
        let behind = local.misread()
        if behind || ICloudMerge.isStart(spaces: local.spaces()) { apply("spaces", joining: true) }
        for space in local.spaces() {
            let foldersKey = ICloudMerge.foldersKey(space.id), pinsKey = "pins." + space.id.uuidString
            let folders = local.pinFolders(space.id)
            let pins = ICloudMerge.whole(local.pins(space.id), over: ledger.values[pinsKey], everySpace: local.pinsInEverySpace())
            let knownFolders = ledger.values[foldersKey].flatMap { ICloudMerge.decode([PinFolder].self, $0) } ?? []
            let knownPins = ledger.values[pinsKey].flatMap { ICloudMerge.decode([PinDef].self, $0) } ?? []
            if behind || folders.isEmpty || ICloudMerge.isLost(knownFolders, in: folders) { apply(foldersKey, joining: true) }
            if behind || pins.isEmpty || ICloudMerge.isLost(knownPins, in: pins) { apply(pinsKey, joining: true) }
        }
        let known = ICloudMerge.bookmarks(in: ledger.values), marks = local.bookmarks()
        if ledger.bookmarksBase == nil {
            // From a Lun that took the first record for the whole list: what
            // the others hold was set aside, and never shown here.
            let aside = ICloudMerge.bookmarksParts(ledger.values).filter { $0.key != "bookmarks" }
            ledger.bookmarksBase = bookmarksBase()
            let met = ICloudMerge.union(bookmarks: marks, ICloudMerge.bookmarks(in: aside))
            if met != marks, !marks.isEmpty { local.adopt(bookmarks: met) }
            save()
        }
        let mine = local.bookmarks()
        if mine.isEmpty || ICloudMerge.isLost(known, in: mine) {
            joinBookmarks()
        } else {
            let gone = ICloudMerge.gone(known, from: mine)
            if !gone.isEmpty { _ = local.keep(known, losing: gone) }
        }
    }

    /// What iCloud has, and what only this Mac has, together.
    private func joinBookmarks() {
        let mine = local.bookmarks()
        let met = ICloudMerge.union(bookmarks: ICloudMerge.bookmarks(in: ledger.values), mine)
        if met != mine { local.adopt(bookmarks: met) }
    }

    /// Quitting: a change of the last two seconds, still waiting to be
    /// offered, is stamped now and kept with the ledger, and the next
    /// launch hands it to iCloud (`begin`). Left waiting, the last pin
    /// unpinned, the last bookmark deleted or the last other space closed
    /// would read at that launch as a list that didn't load, and come
    /// back (`recover`).
    func flush() {
        if pending != nil {
            pending?.cancel()
            pending = nil
            publish()
        }
        if saving { write(now: true) }
    }

    /// The switch turned on: always as a device joining.
    func turnOn() {
        guard available, !on, !Sync.shared.on else { return }
        on = true
        defaults.set(true, forKey: ICloudSync.onKey)
        defaults.set(true, forKey: ICloudSync.askedKey)
        defaults.removeObject(forKey: ICloudSync.offKey)
        forgetErasing()
        // A new id each time: turning off took the old one's record away,
        // and two Macs cloned before ICloudLedger.mac part this way.
        ledger = ICloudLedger(folders: true, mac: mac, noted: true)
        save()
        begin()
    }

    /// On from the welcome or the What's New card. As `turnOn` where this
    /// build can reach iCloud; where it can't (a build not signed for it,
    /// a test run), the choice is kept and waits, with no engine and no
    /// error: Settings says why, as it does for the switch. A later build
    /// that can starts it at launch (`start`). Never with the folder sync.
    func turnOnOrWait() {
        guard !on, !Sync.shared.on else { return }
        if available { turnOn(); return }
        on = true
        defaults.set(true, forKey: ICloudSync.onKey)
        defaults.removeObject(forKey: ICloudSync.askedKey)
        defaults.removeObject(forKey: ICloudSync.offKey)
        forgetErasing()
    }

    /// Off: this device's tabs leave the others; everything else stays, in
    /// iCloud and here.
    func turnOff() {
        guard on else { return }
        on = false
        defaults.removeObject(forKey: ICloudSync.onKey)
        defaults.removeObject(forKey: ICloudSync.askedKey)
        let engine = self.engine
        stop()
        if let engine, ledger.joined {
            // This Mac's history leaves the others with its tabs, when it
            // ever went up.
            engine.delete([ledger.deviceKey] + (ledger.values[ledger.historyKey] == nil ? [] : [ledger.historyKey]))
            Task.detached { _ = try? await ICloudSync.outside { try await engine.send() }; await engine.close() }
        } else {
            engine?.close()
        }
        ledger = ledger.fresh()
        save()
        others = [:]
        othersHistory = [:]
        lastSynced = nil
        problem = nil
    }

    /// Everything Search keeps in iCloud, gone, for every device; sync off
    /// here. What is on each device stays. Until iCloud has said it is gone
    /// the line under the switch says it isn't, and this can be asked
    /// again. Never tried again by itself: another device may have started
    /// again meanwhile, and that would be deleted.
    func erase() {
        guard available, !erasing, engine != nil || eraseDue else { return }
        // Off since a try that failed: an engine for this alone.
        let engine = self.engine ?? makeEngine(self, nil)
        stop()
        on = false
        defaults.removeObject(forKey: ICloudSync.onKey)
        defaults.set(true, forKey: ICloudSync.eraseKey)
        defaults.set(ICloudSync.eraseCutShort, forKey: ICloudSync.offKey)
        eraseDue = true
        erasing = true
        detach { sync in
            var failure: Error?
            do { try await ICloudSync.outside { try await engine.eraseZone() } } catch { failure = error }
            engine.close()
            sync.erased(failure)
        }
        ledger = ledger.fresh()
        save()
        others = [:]
        othersHistory = [:]
        lastSynced = nil
        problem = nil
    }

    private func erased(_ failure: Error?) {
        // Turned on again meanwhile: that says how it stands.
        guard !on else { erasing = false; return }
        if let failure {
            defaults.set(ICloudSync.notErased(failure), forKey: ICloudSync.offKey)
        } else {
            defaults.removeObject(forKey: ICloudSync.offKey)
            forgetErasing()
        }
        erasing = false
    }

    private func forgetErasing() {
        defaults.removeObject(forKey: ICloudSync.eraseKey)
        eraseDue = false
    }

    /// Lun ended before iCloud answered.
    private static let eraseCutShort = "Off, but Lun's data may still be in iCloud. Delete again to be sure"

    /// Why Lun's data is still in iCloud, and what to do.
    static func notErased(_ error: Error) -> String {
        let still = "Off, but Lun's data is still in iCloud"
        switch (error as? CKError)?.code {
        case .networkFailure?, .networkUnavailable?: return still + ": this Mac is offline. Delete again when it's back"
        default: return still + ". Try Delete again. \(say(error))"
        }
    }

    private func begin() {
        engine = makeEngine(self, ledger.state)
        lastOffer = Date()
        // A Mac that hasn't joined settles it when it has (`join`), once it
        // has seen whether there is one.
        if ledger.joined || ledger.knowsZone { engine?.makesZone(!ledger.knowsZone) }
        reread()
        // What the last run offered and never saw taken (a quit came first).
        if let unsent = ledger.unsent, !unsent.isEmpty { engine?.save(unsent.sorted()) }
        let poke: (Notification) -> Void = { [weak self] _ in self?.schedule() }
        for name in [Spaces.changed, Pins.changed, Bookmarks.saved] {
            NotificationCenter.default.publisher(for: name).sink(receiveValue: poke).store(in: &bag)
        }
        // Only the Personal profile's shared history goes up (MacSide.history).
        NotificationCenter.default.publisher(for: History.cleared)
            .sink { [weak self] note in
                guard let history = note.object as? History, history === Profiles.history(Profile.personalID),
                      let since = note.userInfo?["since"] as? Date else { return }
                self?.historyCleared(since: since)
            }.store(in: &bag)
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.account == .signedIn { self.refresh() } else { self.recheck() }
            }.store(in: &bag)
        // Signed in, out, or iCloud turned on for Search in System Settings.
        NotificationCenter.default.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.recheck() }.store(in: &bag)
        Shared.prefs.objectWillChange.sink { [weak self] in self?.schedule() }.store(in: &bag)
        // Tabs open and close without telling anyone: looked at every half
        // minute, sent only when the list differs. iCloud asked again every
        // five.
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.ticks += 1
                if self.ticks % 10 == 0 { self.refresh() } else { self.publish() }
            }
        }
        // Slack, so macOS can wake for this and others at once.
        timer?.tolerance = 3
        // Joined before (a relaunch): what changed meanwhile, both ways.
        // Otherwise the first fetch, then the merge.
        detach { sync in
            if sync.ledger.joined {
                guard let engine = sync.engine else { return }
                let now = (try? await ICloudSync.outside { await engine.account() }) ?? .unreachable
                guard sync.engine === engine else { return }
                sync.noted(now)
                guard now == .signedIn else { return }
                sync.refresh()
                sync.publish()
            } else {
                await sync.join()
            }
        }
    }

    private func stop() {
        bag.removeAll()
        timer?.invalidate()
        timer = nil
        pending?.cancel()
        pending = nil
        engine = nil
        joining = false
        retry?.cancel()
        retry = nil
        retries = 0
        retryDelay = nil
        forgetRefusals()
    }

    /// What iCloud said about the account: the line for it, and another
    /// try later when it couldn't be reached. Never a tight loop: one try
    /// waiting at a time, each wait longer than the last.
    func noted(_ now: Account) {
        account = now
        if now == .unreachable {
            problem = ICloudSync.line(now)
            retryLater()
            return
        }
        retry?.cancel()
        retry = nil
        retries = 0
        retryDelay = nil
        if let line = ICloudSync.line(now) {
            problem = line
        } else if let problem, ICloudSync.isAccountLine(problem) {
            self.problem = nil
        }
    }

    private static func isAccountLine(_ text: String) -> Bool {
        [Account.signedOut, .offForSearch, .restricted, .needsAttention, .unreachable].contains { line($0) == text }
    }

    private func retryLater() {
        guard engine != nil, retry == nil else { return }
        let delay = ICloudSync.backoff(retries)
        retries += 1
        retryDelay = delay
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.retry = nil
                self.recheck()
            }
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay * retryScale, execute: work)
    }

    /// iCloud asked again about the account: on CKAccountChanged, back in
    /// front while not signed in, and after a wait when it couldn't be
    /// reached. Joins when it can.
    func recheck() {
        guard let engine else { return }
        retry?.cancel()
        retry = nil
        guard ledger.joined else { detach { await $0.join() }; return }
        detach { sync in
            let now = (try? await ICloudSync.outside { await engine.account() }) ?? .unreachable
            guard sync.engine === engine else { return }
            sync.noted(now)
            if now == .signedIn { sync.refresh() }
        }
    }

    private func schedule(after delay: TimeInterval = 2) {
        guard engine != nil else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.pending = nil
                self?.publish()
            }
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Back in front, or now and then: anything new from the other devices.
    func refresh() {
        guard let engine else { return }
        guard ledger.joined else { detach { await $0.join() }; return }
        detach { sync in
            do {
                try await ICloudSync.outside { try await engine.fetch() }
                // Turned off meanwhile, or by what came.
                guard sync.engine === engine else { return }
                sync.caughtUp()
            } catch {
                guard sync.engine === engine else { return }
                sync.problem = ICloudSync.say(error)
            }
        }
    }

    /// The first fetch, then what is here goes up, merged. A fetch that
    /// fails leaves it unjoined, to try again: nothing is written over
    /// before iCloud has been read.
    func join() async {
        guard let engine, !ledger.joined, !joining else { return }
        joining = true
        defer { joining = false }
        retry?.cancel()
        retry = nil
        let now = (try? await ICloudSync.outside { await engine.account() }) ?? .unreachable
        guard self.engine === engine else { return }
        // Every answer but "signed in" says why under the switch, and
        // "couldn't reach" tries again (idea 1330): never a quiet stop.
        noted(now)
        guard now == .signedIn else { return }
        do {
            try await ICloudSync.outside { try await engine.fetch() }
        } catch {
            problem = ICloudSync.say(error)
            return
        }
        guard self.engine === engine else { return }
        // Nothing of Lun's in this iCloud: this is the first device, and
        // makes the zone.
        engine.makesZone(!ledger.knowsZone)
        // What came, merged with what is here: spaces first, so pins have
        // their space.
        copyFirst()
        let keys = ledger.values.keys.sorted { order($0) < order($1) }
        for key in keys { apply(key, joining: true) }
        ledger.joined = true
        ledger.folders = true
        ledger.bookmarksBase = ledger.bookmarksBase ?? [:]
        ledger.pinsBase = ledger.pinsBase ?? [:]
        problem = nil
        synced()
        save()
        publish(joining: true)
    }

    /// Spaces first, so pins have their space; then the folders, so pins
    /// land in theirs at once.
    private func order(_ key: String) -> Int {
        key == "spaces" ? 0 : key.hasPrefix("pinfolders.") ? 1 : key.hasPrefix("pins.") ? 2 : 3
    }

    /// A ledger kept by a Search from before pinfolders records (1.0.16):
    /// any it read then, set aside, merged in now as a Mac joining merges,
    /// before anything goes up, so neither this Mac's folders nor the
    /// other Macs' are written over. Once.
    func catchUp() {
        guard ledger.joined, ledger.folders != true else { return }
        let keys = ledger.values.keys.filter { $0.hasPrefix("pinfolders.") }.sorted()
        for key in keys { apply(key, joining: true) }
        ledger.folders = true
        save()
    }

    /// A Lun from before a pinned split could have a name, or lie one above
    /// the other, kept what another Mac made of it in the record, as fields
    /// it doesn't know, and nowhere else. Taken from there before anything
    /// goes up, or this Mac's pins, with neither in them, would take it away
    /// on every Mac. Once.
    private func catchUpNames() {
        guard ledger.joined, ledger.pairNames != true else { return }
        for space in local.spaces() {
            guard let record = ledger.values["pins." + space.id.uuidString].flatMap({ ICloudMerge.decode([PinDef].self, $0) }) else { continue }
            let mine = local.pins(space.id), named = ICloudMerge.splitNames(mine, from: record)
            if named != mine { local.adopt(pins: named, space: space.id) }
        }
        ledger.pairNames = true
        save()
    }

    // MARK: what changes here

    /// Everything this Mac has, offered: only what differs goes up, and
    /// is returned. `joining`: the join's own, what was here merged with
    /// what iCloud had.
    @discardableResult
    func publish(joining: Bool = false) -> [String] {
        guard engine != nil, ledger.joined else { return [] }
        catchUp()
        catchUpNames()
        let now = Date()
        var due: [String] = []
        // The tabs, stamped only when the list itself changed: the stamp in
        // the JSON would otherwise make every look a change.
        let pages = local.openTabs()
        let groups = local.openGroups(for: pages)
        let last = ledger.values[ledger.deviceKey].flatMap { ICloudMerge.decode(DeviceTabs.self, $0) }
        if last?.tabs != pages || last?.groups != groups || last?.name != local.deviceName || last?.platform != "macos",
           let data = ICloudMerge.outgoing(DeviceTabs(name: local.deviceName, platform: "macos", at: now, tabs: pages,
                                                      groups: groups),
                                           over: nil, shape: .device),
           ledger.offer(ledger.deviceKey, data, now: now) {
            due.append(ledger.deviceKey)
        }
        offerHistory(now: now, into: &due)
        let spaces = local.spaces()
        // `nothing`: no pins, folders or bookmarks, the one space or the
        // settings a new install has. It goes up only over a record this
        // Mac has read or written, when the last one is removed here.
        // Sent as where a Mac starts (a new one, a space come before its
        // pins), it would be the latest, and clear every other device's:
        // for spaces, their tabs and sign-ins too (SYNC.md).
        func put<T: Encodable>(_ key: String, _ value: T, _ shape: ICloudMerge.Shape, nothing: Bool) {
            let first = joining || ledger.values[key] == nil
            guard !nothing || ledger.values[key] != nil,
                  let data = ICloudMerge.outgoing(value, over: ledger.values[key], shape: shape),
                  ledger.offer(key, data, now: later(than: ledger.at[key], now)) else { return }
            due.append(key)
            // Until iCloud takes it, no other device has seen what this
            // Mac had (see ICloudLedger.joining).
            if first { ledger.joining = (ledger.joining ?? []).union([key]) }
        }
        let listed = ICloudMerge.carrying(spaces, away: local.spacesAway(),
                                          record: ledger.values["spaces"].flatMap { ICloudMerge.decode([Space].self, $0) } ?? [])
        put("spaces", listed.map(ICloudMerge.forCloud), .spaces, nothing: ICloudMerge.isStart(spaces: spaces))
        let everySpace = local.pinsInEverySpace()
        for space in spaces {
            // The folders before the pins, as they are applied.
            let foldersKey = ICloudMerge.foldersKey(space.id), pinsKey = "pins." + space.id.uuidString
            let folders = local.pinFolders(space.id)
            let pins = ICloudMerge.whole(local.pins(space.id), over: ledger.values[pinsKey], everySpace: everySpace)
            put(foldersKey, ICloudMerge.forCloud(folders, over: ledger.values[foldersKey], pins: pinIDs(space.id)), .folders,
                nothing: folders.isEmpty)
            put(pinsKey, ICloudMerge.forCloud(pins, over: ledger.values[pinsKey]), .pins, nothing: pins.isEmpty)
        }
        let settings = local.settings()
        due += offer(bookmarks: local.bookmarks(), joining: joining, now: now)
        put("settings", settings, .settings, nothing: settings == ICloudMerge.startSettings)
        guard !due.isEmpty else { return [] }
        ledger.unsent = (ledger.unsent ?? []).union(due)
        save()
        engine?.save(due)
        return due
    }

    /// The stamp of a change made now over a version stamped `at`: later
    /// than that one, whatever this Mac's clock says. One an hour behind was
    /// otherwise overruled by the very list it had read and changed.
    private func later(than at: Date?, _ now: Date) -> Date { max(now, (at ?? .distantPast).addingTimeInterval(1)) }

    /// The bookmarks, as the records that hold them: what differs from what
    /// was last written or read is stamped and returned, to go up. Nothing
    /// is, while the records together say this list already, wherever they
    /// were cut: two devices that cut a little differently would otherwise
    /// answer each other for ever. `beside`: an older version, for the
    /// fields this Mac doesn't know of bookmarks the last one lacks.
    ///
    /// None goes up only over a record this Mac has read or written, as in
    /// `publish`. The stamp is always later than the version it goes over,
    /// whatever the clocks say: a device that takes the latest list whole
    /// would otherwise put its own back.
    private func offer(bookmarks roots: [Bookmark], beside: Data? = nil, joining: Bool = false, now: Date) -> [String] {
        let kept = ICloudMerge.bookmarksParts(ledger.values)
        let last = ICloudMerge.joined(kept)
        guard !roots.isEmpty || !kept.isEmpty,
              let whole = ICloudMerge.outgoing(roots, over: ICloudMerge.together(beside, last), shape: .bookmarks),
              whole != last else { return [] }
        // One already cut stays cut while it is past what each part is
        // filled to, as the iPhone cuts it: not one record here and two
        // there, turn about.
        var parts = ICloudMerge.split(bookmarks: whole, limit: kept.count > 1 ? ICloudMerge.bookmarksBudget : ICloudMerge.bookmarksLimit)
        // A record after the last is emptied, never deleted: iCloud refuses
        // a save over what another device just put there, and not a deletion.
        while parts.count < (kept.keys.compactMap(ICloudMerge.bookmarksPart).max() ?? 1) { parts.append(Data("[]".utf8)) }
        let stamp = later(than: kept.keys.compactMap { ledger.at[$0] }.max(), now)
        var due: [String] = []
        for (n, data) in parts.enumerated() {
            let key = ICloudMerge.bookmarksKey(n + 1)
            if ledger.offer(key, data, now: stamp) { due.append(key) }
        }
        // Until iCloud takes it, no other device has seen what this Mac
        // had (see ICloudLedger.joining).
        if joining || kept.isEmpty { ledger.joining = (ledger.joining ?? []).union(due) }
        return due
    }

    /// This Mac's last places, when the pace allows or it was just cleared,
    /// and only when they changed. Nothing while the history is still being
    /// read: an empty list then would clear this Mac's places everywhere.
    /// None goes up until there is one to send.
    private func offerHistory(now: Date, into due: inout [String]) {
        let key = ledger.historyKey
        if !historyDue, let at = ledger.at[key], now.timeIntervalSince(at) < historyPace { return }
        guard let places = local.history().map(DeviceHistory.trimmed) else { return }
        let last = ledger.values[key].flatMap { ICloudMerge.decode(DeviceHistory.self, $0) }
        guard last != nil || !places.isEmpty else { return }
        historyDue = false
        // As JSON: a date read back from it may differ from the one here
        // by a hair, and every look would be a change.
        guard ICloudMerge.encode(last?.places) != ICloudMerge.encode(places) || last?.name != local.deviceName,
              let data = ICloudMerge.outgoing(DeviceHistory(name: local.deviceName, at: now, places: places),
                                              over: nil, shape: .device),
              ledger.offer(key, data, now: now) else { return }
        due.append(key)
    }

    /// History cleared here from `since` on (Clear History): this Mac's
    /// places go up at once, and the other devices' from that time are no
    /// longer offered here.
    func historyCleared(since: Date, now: Date = Date()) {
        ledger.cleared = (ledger.cleared ?? []) + [ICloudLedger.Cleared(from: since, to: now)]
        historyDue = true
        save()
        schedule(after: 0.5)
    }

    // MARK: what comes in

    /// What one fetch brought, by the engine: the bookmarks' records are one
    /// list and are met as one, or a list newly cut in two would read as
    /// half of it deleted.
    func fetched(_ arrivals: [(key: String, data: Data, at: Date, fields: Data?)], gone: [String]) {
        var marks: [BookmarksChange] = []
        // A folder's place is told by pins that may come after it.
        coming = Set(arrivals.filter { $0.key.hasPrefix("pins.") }
            .flatMap { ICloudMerge.decode([PinDef].self, $0.data)?.map(\.id) ?? [] })
        defer { coming = [] }
        for record in arrivals {
            guard ICloudMerge.bookmarksPart(record.key) != nil else {
                arrived(record.key, data: record.data, at: record.at, fields: record.fields)
                continue
            }
            // A fetch that set out before our last save landed brings the
            // version from before it: what we had just added isn't in it,
            // and nobody deleted it.
            if CloudKitEngine.isOlder(record.fields, than: ledger.fields[record.key]) { continue }
            if let fields = record.fields { ledger.fields[record.key] = fields }
            marks.append((record.key, record.data, record.at))
        }
        for key in gone {
            if ICloudMerge.bookmarksPart(key) != nil { marks.append((key, nil, .distantPast)) } else { removed(key) }
        }
        receive(bookmarks: marks)
    }

    /// A record of the bookmarks, as it came; no data when it is gone.
    private typealias BookmarksChange = (key: String, data: Data?, at: Date)

    /// The bookmarks as iCloud last had them, as far as this Mac knows. A
    /// ledger from before that was kept (0.6.11) has the records last read
    /// or written, but for one still on its way up: that may hold what
    /// iCloud never had, and a list without it would read as a deletion.
    private func bookmarksBase() -> [String: Data] {
        if let base = ledger.bookmarksBase { return base }
        let unsure = (ledger.unsent ?? []).union(ledger.joining ?? [])
        return ICloudMerge.bookmarksParts(ledger.values).filter { !unsure.contains($0.key) }
    }

    /// Bookmarks from another device, fetched or handed back with a
    /// conflict, met with this Mac's bookmark by bookmark, whichever list
    /// is newer (#1743). Ours goes up again when theirs lacked anything.
    ///
    /// Everything is worked out before anything is kept. The list goes to
    /// the disk before the ledger does (`write`), and iCloud's place in the
    /// same ledger: ended halfway, Lun reads the same records again.
    private func receive(bookmarks changes: [BookmarksChange]) {
        guard !changes.isEmpty else { return }
        defer { save() }
        let before = bookmarksBase(), kept = ICloudMerge.bookmarksParts(ledger.values)
        var cloud = before
        // Unsure of what iCloud had: in a list cut into several, some of
        // ours may have landed and some not, beside another device's. A
        // bookmark each had cut into the other part is then in none.
        var complete = max(before.count, kept.count) < 2 || before == kept
        var read: [String] = []
        for change in changes {
            if let data = change.data {
                // One this Mac can't read is left as it is.
                guard let canonical = canonical(change.key, data) else { complete = false; continue }
                cloud[change.key] = canonical
            } else {
                cloud[change.key] = nil
                ledger.fields[change.key] = nil
            }
            read.append(change.key)
        }
        guard !read.isEmpty else { return }
        let ourStamp = read.compactMap { ledger.at[$0] }.max() ?? .distantPast
        let theirStamp = changes.filter { read.contains($0.key) }.map(\.at).max() ?? .distantPast
        let joining = !(ledger.joining ?? []).filter { ICloudMerge.bookmarksPart($0) != nil }.isEmpty

        for key in Set(kept.keys).union(before.keys) where cloud[key] == nil { ledger.removed(key) }
        for (key, data) in cloud { ledger.values[key] = data }
        for change in changes where change.data != nil && read.contains(change.key) { ledger.at[change.key] = change.at }
        ledger.bookmarksBase = cloud
        // Before the first fetch is over: kept, merged when it is. With no
        // record left there is no list to meet: ours goes up as a first one.
        guard ledger.joined, !cloud.isEmpty else { return }
        for key in cloud.keys { ledger.unsent?.remove(key) }

        if !ICloudMerge.isWhole(cloud) { complete = false }
        let theirs = ICloudMerge.bookmarks(in: cloud), base = ICloudMerge.bookmarks(in: before)
        let mine = local.bookmarks()
        var met: [Bookmark]
        if joining {
            met = ICloudMerge.union(bookmarks: theirs, mine)
        } else {
            // A change here not yet offered is newer than any stamp of ours.
            let offered = ICloudMerge.bookmarks(in: kept) == mine
            let newer = theirStamp >= (offered ? ourStamp : max(Date(), ourStamp))
            func merged(_ complete: Bool) -> [Bookmark] {
                ICloudMerge.merge(bookmarks: theirs, ours: mine, base: base, theirsNewer: newer, complete: complete)
            }
            met = merged(complete)
            let gone = ICloudMerge.gone(mine, from: met)
            // Nothing is taken away that couldn't be kept in a file first.
            if !gone.isEmpty, !local.keep(mine, losing: gone) { met = merged(false) }
        }
        if met != mine { local.adopt(bookmarks: met) }
        let due = offer(bookmarks: met, beside: ICloudMerge.joined(before), joining: joining, now: Date())
        // Theirs has all of ours: nothing to send, and the join is over.
        for key in cloud.keys where !due.contains(key) { ledger.joining?.remove(key) }
        guard !due.isEmpty else { return }
        ledger.unsent = (ledger.unsent ?? []).union(due)
        engine?.save(due)
    }

    /// A record fetched from iCloud, by the engine.
    func arrived(_ key: String, data: Data, at stamp: Date, fields: Data?) {
        if ICloudMerge.bookmarksPart(key) != nil {
            fetched([(key, data, stamp, fields)], gone: [])
            return
        }
        // A fetch that set out before our last save landed brings the version
        // from before it: a space or a pin just made isn't in it, and nobody
        // deleted it.
        if CloudKitEngine.isOlder(fields, than: ledger.fields[key]) { return }
        if let fields { ledger.fields[key] = fields }
        guard let canonical = canonical(key, data) else { save(); return }
        // What iCloud has, from now on what the next list is merged against.
        let base = spacesBase().flatMap { ICloudMerge.decode([Space].self, $0) }
        if key == "spaces" { ledger.spacesBase = canonical }
        let pinsBefore = pinsBase()
        if ICloudMerge.holdsPins(key) { ledger.pinsBase = pinsBefore.merging([key: canonical]) { $1 } }
        guard ledger.joined else {
            // Before the first fetch is over: kept, merged when it is.
            ledger.values[key] = canonical
            ledger.at[key] = stamp
            raw[key] = data
            save()
            return
        }
        let copied = !(key == "spaces" || ICloudMerge.holdsPins(key)) || copyFirst()
        if ledger.joining?.contains(key) == true {
            // Another device's list, and this Mac's own not yet taken by
            // iCloud: the two have never met (both turned on at the same
            // moment). Whichever stamp is later, taking one would lose
            // the other, so they are merged as joining merges, and the
            // two together go up. When that adds nothing to theirs there
            // is nothing to send, and the join is over for this record.
            ledger.values[key] = canonical
            ledger.at[key] = stamp
            raw[key] = data
            apply(key, joining: true)
            if !publish().contains(key) { ledger.joining?.remove(key) }
            save()
            return
        }
        if key == "spaces" {
            // Space by space, never the newer list whole (#520): ours goes
            // up again with what theirs lacked, when it lacked anything.
            let theirsNewer = ledger.at[key].map { stamp >= $0 } ?? true
            ledger.values[key] = canonical
            ledger.at[key] = stamp
            raw[key] = data
            apply(key, joining: false, base: base, theirsNewer: theirsNewer)
            publish()
            save()
            return
        }
        if ICloudMerge.holdsPins(key) {
            meet(key, came: data, canonical, at: stamp, base: pinsBefore[key], keeps: !copied)
            save()
            return
        }
        switch ledger.arrive(key, canonical: canonical, at: stamp) {
        case .stale:
            engine?.save([key])
        case .taken:
            raw[key] = data
            apply(key, joining: false)
        }
        save()
    }

    /// The spaces list iCloud last had, as far as this Mac knows. A ledger
    /// kept before there was one (0.1.12) has the last list read or taken
    /// by iCloud, unless one offered since is still unsent. Without it, a
    /// space deleted on the other Mac read as one only this Mac had, and
    /// came back on both.
    private func spacesBase() -> Data? {
        if let base = ledger.spacesBase { return base }
        guard ledger.unsent?.contains("spaces") != true, ledger.joining?.contains("spaces") != true else { return nil }
        return ledger.values["spaces"]
    }

    /// A space's pins or pin folders from another device, fetched or handed
    /// back with a conflict, met with this Mac's one by one, whichever list
    /// is newer. Ours goes up again when theirs lacked anything. `base`: the
    /// list iCloud had before this one. `keeps`: nothing may go from here,
    /// as the lists couldn't be copied.
    private func meet(_ key: String, came: Data, _ canonical: Data, at stamp: Date, base: Data?, keeps: Bool) {
        let kept = ledger.values[key], ourStamp = ledger.at[key]
        ledger.values[key] = canonical
        ledger.at[key] = stamp
        confirmed(key)
        // Kept until its space is here, and then taken whole (`apply`).
        guard let space = UUID(uuidString: String(key.drop { $0 != "." }.dropFirst())),
              local.spaces().contains(where: { $0.id == space }) else { return }

        /// `list` is what both make of it, `up` how it goes up over a record.
        func settle<Item: Equatable>(_ mine: [Item], id: (Item) -> UUID, list: (_ theirsNewer: Bool, _ keeps: Bool) -> [Item],
                                     up: ([Item], _ over: Data?) -> Data?, adopt: ([Item]) -> Void) {
            // A change here not yet offered is newer than any stamp of ours.
            let now = Date(), offered = kept != nil && up(mine, kept) == kept
            let newer = stamp >= (offered ? ourStamp ?? .distantPast : max(now, ourStamp ?? now))
            var met = list(newer, keeps)
            // Nothing is taken away that couldn't be copied first.
            if !keeps, !Set(mine.map(id)).isSubset(of: met.map(id)), !local.copyLists() { met = list(newer, true) }
            if met != mine { adopt(met) }
            guard let data = up(met, ICloudMerge.together(kept, canonical)), ledger.offer(key, data, now: later(than: stamp, now))
            else { return }
            ledger.unsent = (ledger.unsent ?? []).union([key])
            engine?.save([key])
        }
        if key.hasPrefix("pins.") {
            let own = local.pins(space), everySpace = local.pinsInEverySpace()
            let mine = ICloudMerge.whole(own, over: kept, everySpace: everySpace)
            // Shown in every space here already: in the record, not in this
            // space's own.
            let away = Set((mine + everySpace).map(\.id)).subtracting(own.map(\.id))
            let theirs = ICloudMerge.carryRows(ICloudMerge.decode([PinDef].self, canonical) ?? [], raw: came, local: mine)
            let before = base.flatMap { ICloudMerge.decode([PinDef].self, $0) }
            settle(mine, id: \.id, list: { ICloudMerge.merge(pins: theirs, ours: mine, base: before, theirsNewer: $0, keeps: $1) },
                   up: { ICloudMerge.outgoing(ICloudMerge.forCloud($0, over: $1), over: $1, shape: .pins) },
                   adopt: { local.adopt(pins: $0.filter { !away.contains($0.id) }, space: space) })
        } else {
            let mine = local.pinFolders(space), pins = pinIDs(space)
            let theirs = ICloudMerge.decode([PinFolder].self, canonical) ?? []
            let before = base.flatMap { ICloudMerge.decode([PinFolder].self, $0) }
            settle(mine, id: \.id, list: { ICloudMerge.merge(folders: theirs, ours: mine, base: before, theirsNewer: $0, pins: pins, keeps: $1) },
                   up: { ICloudMerge.outgoing(ICloudMerge.forCloud($0, over: $1, pins: pins), over: $1, shape: .folders) },
                   adopt: { local.adopt(pinFolders: $0, space: space) })
        }
    }

    /// Each space's pins and pin folders as iCloud last had them, as far as
    /// this Mac knows. A ledger from before that was kept has the records
    /// last read or written, as `bookmarksBase`; and before pinfolders were
    /// read (`catchUp`), those were only set aside.
    private func pinsBase() -> [String: Data] {
        if let base = ledger.pinsBase { return base }
        let unsure = (ledger.unsent ?? []).union(ledger.joining ?? [])
        return ledger.values.filter { key, _ in
            ICloudMerge.holdsPins(key) && !unsure.contains(key) && (ledger.folders == true || key.hasPrefix("pins."))
        }
    }

    /// Every pin a space's lists know: its own here, the record's, and those
    /// the fetch under way brings (`coming`). What tells where a pin folder
    /// stands from ids that say nothing (ICloudMerge.place).
    private func pinIDs(_ space: UUID) -> Set<UUID> {
        let record = ledger.values["pins." + space.uuidString].flatMap { ICloudMerge.decode([PinDef].self, $0) } ?? []
        return coming.union((local.pins(space) + record).map(\.id))
    }

    private var coming: Set<UUID> = []

    /// Before the first merge on this Mac, joining or since Lun was updated,
    /// its spaces, pins and pin folders are copied as they are. True once
    /// they have been; asked again before the next merge when they couldn't.
    @discardableResult
    private func copyFirst() -> Bool {
        if ledger.copied != true, local.copyLists() {
            ledger.copied = true
            save()
        }
        return ledger.copied == true
    }

    /// What came, as it came, until it is applied: the pins' rows are read
    /// from it (ICloudMerge.carryRows).
    private var raw: [String: Data] = [:]

    /// The JSON as both apps compare it, fields this Mac doesn't know and
    /// all (they ride along when it writes the record again), or nil for a
    /// record it can't read.
    private func canonical(_ key: String, _ data: Data) -> Data? {
        // A record a newer Search writes: kept, never applied.
        guard let readable = isReadable(key, data) else { return data.isEmpty ? nil : data }
        return readable ? ICloudMerge.canonical(data) : nil
    }

    /// Whether this Lun can read what a record holds; nil for a record it
    /// doesn't know.
    private func isReadable(_ key: String, _ data: Data) -> Bool? {
        if key.hasPrefix("device.") {
            return ICloudMerge.decode(DeviceTabs.self, data) != nil
        } else if key.hasPrefix("history.") {
            return ICloudMerge.decode(DeviceHistory.self, data) != nil
        } else if key.hasPrefix("pins.") {
            return ICloudMerge.decode([PinDef].self, data) != nil
        } else if key.hasPrefix("pinfolders.") {
            return ICloudMerge.decode([PinFolder].self, data) != nil
        } else if key == "spaces" {
            return ICloudMerge.decode([Space].self, data) != nil
        } else if ICloudMerge.bookmarksPart(key) != nil {
            return ICloudMerge.decode([Bookmark].self, data) != nil
        } else if key == "settings" {
            return ICloudMerge.decode(SharedSettings.self, data) != nil
        }
        return nil
    }

    /// The version iCloud has now, before it is met: kept as it came when
    /// this Lun can't read it, so nothing here goes over it.
    private func note(_ key: String, _ data: Data, at stamp: Date, fields: Data?) {
        // A device's own records are only ever written by that device.
        guard ICloudAnswer.staysInZone(key) || ICloudMerge.bookmarksPart(key) != nil,
              !CloudKitEngine.isOlder(fields, than: ledger.fields[key]) else { return }
        if isReadable(key, data) == false {
            ledger.unread = (ledger.unread ?? [:]).merging([key: ICloudLedger.Unread(data: data, at: stamp)]) { $1 }
        } else {
            ledger.unread?[key] = nil
        }
    }

    /// Versions the Lun before this one couldn't read, and this one can:
    /// met as if they had just come.
    private func reread() {
        let found = (ledger.unread ?? [:]).filter { isReadable($0.key, $0.value.data) == true }
        guard !found.isEmpty else { return }
        for key in found.keys { ledger.unread?[key] = nil }
        fetched(found.sorted { (order($0.key), $0.key) < (order($1.key), $1.key) }
            .map { (key: $0.key, data: $0.value.data, at: $0.value.at, fields: ledger.fields[$0.key]) }, gone: [])
    }

    /// The value kept for a key, made this Mac's.
    private func apply(_ key: String, joining: Bool, base: [Space]? = nil, theirsNewer: Bool = true) {
        guard let data = ledger.values[key] else { return }
        let came = raw.removeValue(forKey: key) ?? data
        if key.hasPrefix("device.") {
            let id = String(key.dropFirst("device.".count))
            guard id != ledger.device, let tabs = ICloudMerge.decode(DeviceTabs.self, data) else { return }
            others[id] = tabs
        } else if key.hasPrefix("history.") {
            let id = String(key.dropFirst("history.".count))
            guard id != ledger.device, let history = ICloudMerge.decode(DeviceHistory.self, data) else { return }
            othersHistory[id] = history
        } else if key.hasPrefix("pins."), let space = UUID(uuidString: String(key.dropFirst("pins.".count))) {
            guard local.spaces().contains(where: { $0.id == space }),
                  var defs = ICloudMerge.decode([PinDef].self, data) else { return }
            let mine = local.pins(space)
            defs = ICloudMerge.carryRows(defs, raw: came, local: mine)
            if joining { defs = ICloudMerge.union(pins: defs, mine) }
            let away = Set(local.pinsInEverySpace().map(\.id)).subtracting(mine.map(\.id))
            defs.removeAll { away.contains($0.id) }
            // A pin keeps its folder's id even while that folder isn't
            // here yet (its record still to come, or never): it is drawn
            // at the top of the rows until the folder comes, then in it.
            if defs != mine { local.adopt(pins: defs, space: space) }
        } else if key.hasPrefix("pinfolders."), let space = UUID(uuidString: String(key.dropFirst("pinfolders.".count))) {
            guard local.spaces().contains(where: { $0.id == space }),
                  let theirs = ICloudMerge.decode([PinFolder].self, data) else { return }
            let mine = local.pinFolders(space)
            let folders = ICloudMerge.adopt(folders: theirs, local: mine, joining: joining)
            if folders != mine { local.adopt(pinFolders: folders, space: space) }
        } else if key == "spaces" {
            guard let came = ICloudMerge.decode([Space].self, data) else { return }
            // Not one that lives in another profile here: `publish` carries it.
            let away = local.spacesAway(), theirs = came.filter { !away.contains($0.id) }
            let before = local.spaces()
            let met = joining ? ICloudMerge.union(spaces: theirs, before)
                : ICloudMerge.merge(spaces: theirs, ours: before, base: base, theirsNewer: theirsNewer)
            let list = ICloudMerge.adopt(spaces: met, local: before)
            if list != before { local.adopt(spaces: list, removing: !joining) }
            // Folders and pins that came before their space did.
            for space in list where !before.contains(where: { $0.id == space.id }) {
                for key in [ICloudMerge.foldersKey(space.id), "pins." + space.id.uuidString] where ledger.values[key] != nil {
                    apply(key, joining: joining)
                }
            }
        } else if ICloudMerge.bookmarksPart(key) != nil {
            // Only ever joining: a list that comes later is met in `receive`.
            joinBookmarks()
        } else if key == "settings" {
            // iCloud's win, joining or not.
            if let settings = ICloudMerge.decode(SharedSettings.self, data), settings != local.settings() {
                local.adopt(settings: settings)
            }
        }
    }

    /// A record gone from iCloud.
    func removed(_ key: String) {
        if ICloudMerge.bookmarksPart(key) != nil { receive(bookmarks: [(key, nil, .distantPast)]); return }
        ledger.removed(key)
        if key.hasPrefix("device.") { others[String(key.dropFirst("device.".count))] = nil }
        if key.hasPrefix("history.") { othersHistory[String(key.dropFirst("history.".count))] = nil }
        save()
    }

    /// The engine's record for a key, to send: its JSON and its stamp. None
    /// over a version this Lun can't read: that would delete what a newer
    /// one put there. It waits, unsent, until there is one it can.
    func outgoing(_ key: String) -> (data: Data, at: Date, fields: Data?)? {
        guard let data = ledger.values[key], ledger.unread?[key] == nil else { return nil }
        return (data, ledger.at[key] ?? Date(), ledger.fields[key])
    }

    /// Saved in iCloud: the server's fields for next time. `data`: what was
    /// saved, when the engine says; else what was last offered.
    func saved(_ key: String, fields: Data?, data: Data? = nil) {
        ledger.fields[key] = fields
        if key == "spaces" { ledger.spacesBase = data.flatMap(ICloudMerge.canonical) ?? ledger.values[key] }
        if ICloudMerge.bookmarksPart(key) != nil, let kept = ledger.values[key] {
            var base = bookmarksBase()
            base[key] = data.flatMap(ICloudMerge.canonical) ?? kept
            ledger.bookmarksBase = base
        }
        if ICloudMerge.holdsPins(key), let kept = ledger.values[key] {
            ledger.pinsBase = pinsBase().merging([key: data.flatMap(ICloudMerge.canonical) ?? kept]) { $1 }
        }
        // One of an older value says nothing about a newer one offered since.
        if data == nil || data == ledger.values[key] { confirmed(key) }
        ledger.joining?.remove(key)
        save()
    }

    /// A save refused for another version on the server: the newer stays.
    func conflict(_ key: String, serverData: Data?, serverAt: Date, fields: Data?) {
        // Read a later one since, by a fetch: ours is only sent again.
        if serverData != nil, CloudKitEngine.isOlder(fields, than: ledger.fields[key]) {
            engine?.save([key])
            return
        }
        if ICloudMerge.bookmarksPart(key) != nil, let serverData {
            // Met bookmark by bookmark, as a fetched one is (#1743).
            fetched([(key, serverData, serverAt, fields)], gone: [])
            return
        }
        ledger.fields[key] = fields
        // Still joining for it: theirs is merged in, not weighed (`arrived`).
        let merging = ledger.joining?.contains(key) == true && serverData != nil
        if key == "spaces" || ICloudMerge.holdsPins(key), !merging, let serverData {
            // Met one by one, as an arrival is (#520): the newer list
            // written whole over the server's lost what only it had.
            arrived(key, data: serverData, at: serverAt, fields: fields)
            return
        }
        if !merging, ledger.oursWins(key, serverAt: serverAt) {
            engine?.save([key])
            save()
        } else if let serverData {
            ledger.at[key] = nil
            arrived(key, data: serverData, at: serverAt, fields: fields)
        }
    }

    /// The record's fields are stale (it was deleted on the server): sent
    /// again as new.
    func forgetFields(_ key: String) {
        ledger.fields[key] = nil
        if ledger.values[key] != nil { ledger.unsent = (ledger.unsent ?? []).union([key]) }
        engine?.save([key])
        save()
    }

    func engineState(_ state: Data?) {
        guard on else { return }
        ledger.state = state
        save()
    }

    func synced() {
        lastSynced = Date()
    }

    /// Everything new in iCloud is here. It was reached, so a line saying it
    /// couldn't be is over; one about what it wouldn't take isn't.
    func caughtUp(now: Date = Date()) {
        lastSynced = now
        problem = refusal
        resend(now: now)
    }

    // MARK: what iCloud wouldn't take

    /// The records it said no to and hasn't taken since, each with the line
    /// about it. They are in `ledger.unsent` too, for the next launch.
    private var refused: [String: String] = [:]
    /// When something was last offered again, or first refused, and how
    /// often it was in vain.
    private var lastOffer = Date.distantPast
    private var resends = 0
    /// Why there is no zone, when iCloud wouldn't make one.
    private var zoneRefusal: CKError?

    /// The line to show: one of them, the same one each time.
    private var refusal: String? { refused.min { (order($0.key), $0.key) < (order($1.key), $1.key) }?.value }

    /// iCloud said no: said under the switch until it is in, and offered
    /// again (`resend`). CKSyncEngine lets go of it.
    private func refuse(_ records: [(key: String, line: String)], now: Date = Date()) {
        // Nothing here to send for it any more: nothing to say.
        let ours = records.filter { ledger.values[$0.key] != nil }
        guard !ours.isEmpty else { return }
        if refused.isEmpty { lastOffer = now; resends = 0 }
        for record in ours { refused[record.key] = record.line }
        ledger.unsent = (ledger.unsent ?? []).union(ours.map(\.key))
        problem = refusal
        save()
    }

    /// iCloud has what this Mac has for `key`.
    private func confirmed(_ key: String) {
        ledger.unsent?.remove(key)
        guard refused.removeValue(forKey: key) != nil else { return }
        // It takes again what it refused: the others needn't wait long.
        resends = 0
        problem = refusal
    }

    /// Off, or another account: a new start.
    private func forgetRefusals() {
        refused = [:]
        resends = 0
        zoneRefusal = nil
    }

    /// What iCloud hasn't taken and the engine no longer has, offered again:
    /// a full iCloud may have room now, and the record would otherwise wait
    /// for the next launch or the next change to it. Less and less often,
    /// as one may be refused every time (too big). Always after a fetch,
    /// and with the date it had: what another device chose since is newer,
    /// and wins.
    private func resend(now: Date) {
        guard let engine, ledger.joined, now.timeIntervalSince(lastOffer) >= ICloudSync.resendWait(resends) else { return }
        let due = (ledger.unsent ?? []).subtracting(engine.unsent()).filter { outgoing($0) != nil }
        let zone = zoneRefusal != nil && !ledger.knowsZone
        guard zone || !due.isEmpty else { return }
        lastOffer = now
        resends += 1
        zoneRefusal = nil
        if zone { engine.makesZone(true) }
        engine.save(due.sorted())
    }

    /// The wait before a refused record is offered again: a quarter of an
    /// hour, doubling, at most four hours.
    nonisolated static func resendWait(_ resends: Int) -> TimeInterval {
        min(900 * pow(2, Double(min(resends, 10))), 4 * 3600)
    }

    /// What one fetch brought, as CloudKit handed it over.
    func received(_ arrivals: [(key: String, data: Data, at: Date, fields: Data?)], gone: [String]) {
        // Off, with an engine still deleting something from iCloud: nothing
        // more is taken from it.
        guard on else { return }
        if arrivals.contains(where: { isRemade($0.key, $0.fields) }) { zoneGone(); return }
        for record in arrivals { note(record.key, record.data, at: record.at, fields: record.fields) }
        for key in gone { ledger.unread?[key] = nil }
        fetched(arrivals, gone: gone)
        for record in arrivals { settled(record.key, record.data) }
        for key in gone where ledger.values[key] == nil { confirmed(key) }
        synced()
    }

    /// A version from iCloud, met: when that left this Mac with the same,
    /// nothing is left to send for it.
    private func settled(_ key: String, _ data: Data) {
        guard ledger.unsent?.contains(key) == true || refused[key] != nil,
              let theirs = ICloudMerge.canonical(data), ledger.values[key] == theirs else { return }
        confirmed(key)
        save()
    }

    /// A record this Mac had in iCloud, there again as a younger one: Lun's
    /// data was deleted, and sync turned on again on another device, while
    /// this Mac was away. Met with that, this Mac's lists would all go back.
    private func isRemade(_ key: String, _ fields: Data?) -> Bool {
        ledger.joined && ICloudAnswer.staysInZone(key) && CloudKitEngine.isYounger(fields, than: ledger.fields[key])
    }

    /// What iCloud said to the records sent: those it took, and those it
    /// didn't, with why.
    func answered(saved took: [(key: String, fields: Data?, data: Data?)], refused: [(key: String, error: CKError)]) {
        guard on else { return }
        for record in took { saved(record.key, fields: record.fields, data: record.data) }
        var problems: [(key: String, line: String)] = []
        for (key, error) in refused {
            switch ICloudAnswer.to(error.code, saving: key, known: ledger.fields[key] != nil, zone: ledger.knowsZone) {
            case .conflict:
                guard let theirs = error.serverRecord else { continue }
                let found = CloudKitEngine.contents(theirs), fields = CloudKitEngine.fields(of: theirs)
                if isRemade(key, fields) { zoneGone(); return }
                note(key, found.data, at: found.at, fields: fields)
                conflict(key, serverData: found.data, serverAt: found.at, fields: fields)
                settled(key, found.data)
            case .zoneGone:
                zoneGone()
                return
            case .noZone:
                zoneRefusal = zoneRefusal ?? error
                problems.append((key, ICloudSync.upload(key, failed: zoneRefusal ?? error)))
            case .sendAsNew:
                forgetFields(key)
            case .waits:
                break
            case .refused:
                problems.append((key, ICloudSync.upload(key, failed: error)))
            }
        }
        refuse(problems)
        if problems.isEmpty, !took.isEmpty { synced() }
    }

    /// iCloud wouldn't make Lun's zone: why is said, and it is asked again
    /// with what was to go in it (`resend`). One it couldn't be reached for,
    /// CKSyncEngine makes by itself.
    func zoneRefused(_ error: CKError) {
        guard on, !ledger.knowsZone, ICloudAnswer.to(error.code, saving: "spaces", known: false, zone: false) != .waits else { return }
        zoneRefusal = error
        refuse((ledger.unsent ?? []).sorted { (order($0), $0) < (order($1), $1) }.prefix(1)
            .map { ($0, ICloudSync.upload($0, failed: error)) })
    }

    /// Signed in, out, or as someone else.
    func accountChanged(_ now: Account) {
        switch now {
        case .signedIn:
            noted(now)
            problem = nil
            // Arrives as a CloudKit callback: joining awaits a fetch, so
            // it starts detached (see `detach`).
            detach { await $0.join() }
        case .signedOut, .restricted, .offForSearch:
            // Another person's iCloud, or none: nothing of the last one stays.
            noted(now)
            forgetRefusals()
            ledger = ledger.fresh()
            others = [:]
            othersHistory = [:]
            save()
        case .needsAttention, .unreachable:
            noted(now)
        case .unknown:
            recheck()
        }
    }

    /// Search's zone deleted, from another device (Delete Search's data
    /// from iCloud) or in iCloud's settings, and made again since or not:
    /// sync turns off here and says why. The zone isn't made again and
    /// nothing goes back up; what is on this Mac stays (SYNC.md).
    func zoneGone() {
        guard on else { return }
        engine?.close()
        stop()
        on = false
        defaults.removeObject(forKey: ICloudSync.onKey)
        defaults.set(ICloudSync.deletedElsewhere, forKey: ICloudSync.offKey)
        ledger = ledger.fresh()
        save()
        others = [:]
        othersHistory = [:]
        lastSynced = nil
        problem = nil
    }

    static let deletedElsewhere = "Off: Lun's data was deleted from iCloud, on another device. Turn on to start again"

    /// Why it is off, when it turned itself off.
    var offReason: String? { on ? nil : defaults.string(forKey: ICloudSync.offKey) }

    // MARK: kept on disk

    private var saving = false
    /// The spaces `local` has been told have synced.
    private var told: Set<UUID> = []

    private func save() {
        // Before anything empties the ledger: the others have them still.
        if let known = ledger.spaces, !known.isSubset(of: told) {
            told.formUnion(known)
            local.synced(known)
        }
        guard file != nil, !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated { self?.write() }
        }
    }

    /// The ledger on disk. After the lists it speaks of, on the queue that
    /// writes them: one that says a bookmark was read, beside a
    /// bookmarks.json from before it, would send that bookmark's deletion
    /// at the next launch. Nor while the disk is full and one of the lists
    /// didn't fit (`behind`). `now`: quitting, once that queue is empty.
    private func write(now: Bool = false) {
        saving = false
        guard let file else { return }
        let ledger = ledger
        Disk.write(file, now: now, behind: true) { try? JSONEncoder().encode(ledger) }
    }

    private func load() -> ICloudLedger? {
        guard let file else { return nil }
        guard let data = Disk.contents(of: file),
              let saved = try? JSONDecoder().decode(ICloudLedger.self, from: data) else { return nil }
        // Copied from another Mac: its tabs are that Mac's, not this one's.
        let own = saved.claimed(by: mac).deviceKey
        for (key, value) in saved.values where key.hasPrefix("device.") && key != own {
            if let tabs = ICloudMerge.decode(DeviceTabs.self, value) { others[String(key.dropFirst("device.".count))] = tabs }
        }
        let ownHistory = saved.claimed(by: mac).historyKey
        for (key, value) in saved.values where key.hasPrefix("history.") && key != ownHistory {
            if let history = ICloudMerge.decode(DeviceHistory.self, value) {
                othersHistory[String(key.dropFirst("history.".count))] = history
            }
        }
        return saved
    }

    // MARK: for Settings and the menus

    /// The other devices with something open, newest first.
    var devices: [(id: String, tabs: DeviceTabs)] {
        others.filter { !$0.value.tabs.isEmpty }
            .sorted { $0.value.at > $1.value.at }
            .map { ($0.key, $0.value) }
    }

    static func title(_ device: DeviceTabs) -> String {
        device.name.isEmpty ? (device.platform == "ios" ? "iPhone" : "Mac") : device.name
    }

    /// Tabs open on the other devices that match what was typed, for the
    /// address field.
    func offers(for typed: String, limit: Int = 2) -> [Suggestion] {
        let words = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard on, words.count >= 2 else { return [] }
        var out: [Suggestion] = []
        for (_, device) in devices {
            for page in device.tabs {
                guard let url = URL(string: page.url), page.title.lowercased().contains(words)
                    || page.url.lowercased().contains(words) || Address.displayed(url).lowercased().contains(words) else { continue }
                out.append(Suggestion(key: Address.editable(url), title: "On \(ICloudSync.title(device))", url: url, kind: .elsewhere))
                if out.count == limit { return out }
            }
        }
        return out
    }

    #if DEBUG
    /// Another device's places, as if fetched, for the drawn tests: the
    /// address field asks the shared sync, which never runs in a test.
    func pretend(history: DeviceHistory?, from id: String) { othersHistory[id] = history }
    #endif

    /// Places the other devices visited, for what was typed: the address
    /// field lists them under this Mac's own places and the other devices'
    /// tabs. A site's name typed from its start comes first, then the
    /// places visited most. None from a time this Mac's history was
    /// cleared in.
    func historyOffers(for typed: String, limit: Int = 2) -> [Suggestion] {
        let words = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard on, words.count >= 2, limit > 0 else { return [] }
        let cleared = ledger.cleared ?? []
        var found: [(place: DeviceHistory.Place, url: URL, device: String, fits: Bool)] = []
        var seen = Set<String>()
        for (_, device) in othersHistory.sorted(by: { $0.value.at > $1.value.at }) {
            for place in device.places where !cleared.contains(where: { $0.from <= place.last && place.last <= $0.to }) {
                guard let url = URL(string: place.url), let host = url.host()?.lowercased() else { continue }
                let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                let fits = bare.hasPrefix(words) || Hosts.display(bare).hasPrefix(words)
                guard fits || place.title.lowercased().contains(words) || place.url.lowercased().contains(words)
                        || Address.displayed(url).lowercased().contains(words),
                      seen.insert(History.identity(for: url)).inserted else { continue }
                found.append((place, url, device.name.isEmpty ? "Mac" : device.name, fits))
            }
        }
        return found
            .sorted { ($0.fits ? 1 : 0, $0.place.count, $0.place.last) > ($1.fits ? 1 : 0, $1.place.count, $1.place.last) }
            .prefix(limit)
            .map { Suggestion(key: Address.editable($0.url), title: "Visited on \($0.device)", url: $0.url, kind: .elsewhere) }
    }

    /// The line under the switch.
    func summary(folderSyncOn: Bool, otherwise: String) -> String {
        guard available else {
            // A signed build in a test run is a build that could: it says so.
            return Store.testing && ICloudSync.entitled ? "Off in a test run" : "Needs a build of Lun signed for iCloud"
        }
        if folderSyncOn && !on { return "Turn off Sync Macs through a folder first" }
        guard on else { return erasing ? "Deleting Lun's data from iCloud…" : offReason ?? otherwise }
        // Both on (from before the switches kept them apart): `start`
        // leaves iCloud off, and says so here rather than "Checking".
        if folderSyncOn && engine == nil { return "Not syncing while Sync Macs through a folder is on. Turn that off" }
        switch account {
        case .unknown: return problem ?? "Checking iCloud…"
        case .signedOut, .offForSearch, .restricted, .needsAttention, .unreachable:
            return ICloudSync.line(account) ?? "Checking iCloud…"
        case .signedIn:
            if let problem = problem ?? unreadLine { return "Signed in to iCloud · \(problem)" }
            guard let lastSynced else { return "Signed in to iCloud · syncing…" }
            let when = RelativeDateTimeFormatter().localizedString(for: lastSynced, relativeTo: Date())
            let count = devices.count
            let with = count == 0 ? "" : count == 1 ? " · 1 other device" : " · \(count) other devices"
            return "Signed in to iCloud · synced \(when)\(with)"
        }
    }

    /// Why a list here isn't in step though all is well with iCloud.
    private var unreadLine: String? {
        guard let key = ledger.unread?.keys.min(by: { (order($0), $0) < (order($1), $1) }) else { return nil }
        return "Your \(ICloudSync.what(key)) there are from a newer Lun. Update this one to sync them"
    }

    /// What a record is, for the line when it can't go up.
    nonisolated static func what(_ key: String) -> String {
        if key.hasPrefix("device.") { return "open tabs" }
        if key.hasPrefix("history.") { return "last places" }
        if key.hasPrefix("pinfolders.") { return "pin folders" }
        if key.hasPrefix("pins.") { return "pins" }
        if ICloudMerge.bookmarksPart(key) != nil { return "bookmarks" }
        return key == "spaces" ? "spaces" : "settings"
    }

    /// The line for a record iCloud refused: which, and why.
    nonisolated static func upload(_ key: String, failed error: CKError) -> String {
        let why = say(error)
        return "Couldn't send \(what(key)): \(why.prefix(1).lowercased() + why.dropFirst())"
    }

    nonisolated static func say(_ error: Error) -> String {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .notAuthenticated: return "Sign in to iCloud in System Settings to sync"
        case .quotaExceeded: return "Your iCloud is full"
        case .limitExceeded: return "Too big for iCloud to take in one piece"
        case .networkFailure, .networkUnavailable: return "Offline. Sync carries on when you're back"
        default: return error.localizedDescription
        }
    }
}

// MARK: - what iCloud says no to

/// What an error to a record sent asks of this Mac. Pure, so the tests can
/// hold it without CloudKit.
enum ICloudAnswer: Equatable {
    /// Another version on the server: the two are met.
    case conflict
    /// Lun's zone was deleted: sync turns off (SYNC.md).
    case zoneGone
    /// There has been none yet, and iCloud wouldn't make it: nobody deleted
    /// anything.
    case noZone
    /// The record was deleted on the server: sent again as a new one.
    case sendAsNew
    /// The engine keeps it and tries again by itself.
    case waits
    /// The engine lets go of it: said under the switch.
    case refused

    /// `known`: this Mac has the server's fields for the record, so the
    /// server has had it. `zone`: it has read or written one there at all.
    static func to(_ code: CKError.Code, saving key: String, known: Bool, zone: Bool = true) -> ICloudAnswer {
        switch code {
        case .serverRecordChanged: return .conflict
        case .zoneNotFound: return zone ? .zoneGone : .noZone
        // Deleted in iCloud's own settings.
        case .userDeletedZone: return .zoneGone
        // The zone is there, and what this Mac had in it is not.
        case .unknownItem: return known && staysInZone(key) ? .zoneGone : .sendAsNew
        case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy,
             .notAuthenticated, .operationCancelled: return .waits
        default: return .refused
        }
    }

    /// A record no device ever deletes by itself: gone, or there again and
    /// younger, the zone was deleted and another device has made a new one.
    /// The others are deleted alone: a device's own, when sync is turned
    /// off there, and the later parts of a long list of bookmarks.
    static func staysInZone(_ key: String) -> Bool {
        ["spaces", "settings", "bookmarks"].contains(key) || key.hasPrefix("pins.") || key.hasPrefix("pinfolders.")
    }
}

// MARK: - this Mac

/// The Personal profile's spaces, pins and bookmarks, the shared settings,
/// and every ordinary window's open tabs.
@MainActor
final class MacSide: ICloudLocal {
    var deviceName: String { Sync.macName }

    func openTabs() -> [DeviceTabs.Page] {
        // Each tab's group while groups are on (idea 1093); off, none, and
        // the record is as it was before groups.
        let grouped = Shared.prefs.usesTabGroups
        let windows = Browsers.all.filter { $0.profileID == Profile.personalID && !$0.isPopup }
        var rows: [(url: URL?, title: String, shy: Bool, pinned: Bool, group: UUID?)] = []
        for browser in windows {
            for tab in browser.tabs + browser.parkedTabs where !tab.bench {
                let group: UUID? = grouped && tab.pin == nil ? tab.groupID : nil
                rows.append((url: tab.address, title: tab.title, shy: tab.shy, pinned: tab.pin != nil, group: group))
            }
        }
        return ICloudMerge.pages(rows)
    }

    /// Every group of every window's spaces, the one on screen and the
    /// parked ones.
    func openGroups(for pages: [DeviceTabs.Page]) -> [DeviceTabs.Group]? {
        guard Shared.prefs.usesTabGroups else { return nil }
        let windows = Browsers.all.filter { $0.profileID == Profile.personalID && !$0.isPopup }
        var all: [TabGroup] = []
        for browser in windows {
            all += browser.tabGroups
            for (space, row) in browser.parked { all += row.groups ?? browser.readRow(space).groups ?? [] }
        }
        return ICloudMerge.groups(all, for: pages)
    }

    func spaces() -> [Space] { Spaces.read(profile: Profile.personalID) }

    func spacesAway() -> Set<UUID> { Spaces.away(from: Profile.personalID) }

    func synced(_ spaces: Set<UUID>) { SpaceTrail.note(spaces, in: Profile.personalID) }

    func adopt(spaces list: [Space], removing: Bool) {
        let before = spaces()
        if removing {
            // What came first: the only space there is isn't deleted, and
            // the home goes to one that is there. Left without either, Lun
            // made the first space anew, and sent it and its no pins to the
            // other Macs over the one they had.
            let new = list.filter { space in !before.contains { $0.id == space.id } }
            if !new.isEmpty { Spaces.write(before + new, profile: Profile.personalID) }
            // The first as well, once Personal's home is another here: left in
            // the list by ICloudMerge.adopt while it is this one.
            let home = Spaces.home(of: Profile.personalID)
            for gone in before where !(gone.isFirst && gone.id == home) && !list.contains(where: { $0.id == gone.id }) {
                remove(gone)
            }
        }
        // The order is iCloud's, wherever the home is in it. A space made
        // the home just now has been told whose sign-ins it has.
        let now = Dictionary(spaces().map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = list.map { space in
            var space = space
            if space.sharesSignIns == nil { space.sharesSignIns = now[space.id]?.sharesSignIns }
            return space
        }
        Store.settings.set(true, forKey: "spaces.orderKept")
        Spaces.write(kept, profile: Profile.personalID)
    }

    /// A space deleted on another Mac: as Delete Space does here (and as
    /// the folder sync does, Sync.removeSpace).
    private func remove(_ space: Space) {
        let profile = Profile.personalID
        if let window = Browsers.all.first(where: { $0.profileID == profile && !$0.isPopup && $0.spaces.contains { $0.id == space.id } }) {
            window.deleteSpace(space.id, bySync: true)
            return
        }
        DeletedSpace.keep(space, bySync: true)
        var left = Spaces.read(profile: profile).filter { $0.id != space.id }
        if Spaces.home(of: profile) == space.id, let next = left.first {
            if next.sharesSignIns == nil { left[0].sharesSignIns = false }
            Profiles.shared.rehome(profile, to: next.id)
        }
        Spaces.write(left, profile: profile)
        // Emptied for the first, as Delete Space does.
        if space.isFirst { Session.write(now: true, space: space.id, Session.Shape(tabs: [], active: 0)) } else { Session.erase(space: space.id) }
        // Its tabs don't come back with a window closed, either.
        Browsers.forgetClosed(of: profile, in: [space.id], since: .distantPast)
        Pins.forget(space.id)
        if space.sharesSignIns != true { Spaces.erase(space.id) }
    }

    func pins(_ space: UUID) -> [PinDef] { Pins.defs(space) }

    func adopt(pins defs: [PinDef], space: UUID) {
        Pins.adopt([space: defs], in: [space], shared: Pins.shared(Profile.personalID), profile: Profile.personalID)
    }

    /// Kept with the switch for them off too (Prefs.showsSharedPins): they
    /// come back with it.
    func pinsInEverySpace() -> [PinDef] { Pins.shared(Profile.personalID) }

    func pinFolders(_ space: UUID) -> [PinFolder] { PinFolders.folders(space) }

    /// Kept, and every window told, which files its rows in them.
    func adopt(pinFolders folders: [PinFolder], space: UUID) { PinFolders.set(space, folders, from: nil) }

    func bookmarks() -> [Bookmark] { Profiles.bookmarks(Profile.personalID).roots }

    func adopt(bookmarks roots: [Bookmark]) { Profiles.bookmarks(Profile.personalID).adopt(roots) }

    func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool { KeptBookmarks.keep(bookmarks, losing: losing) }

    func settings() -> SharedSettings { ICloudMerge.settings(Shared.prefs) }

    func adopt(settings: SharedSettings) { ICloudMerge.apply(settings, to: Shared.prefs) }

    /// What was last saved, once it has landed. No copy of one that waits
    /// for room on the disk: the file there is from before it.
    func copyLists() -> Bool {
        guard Backups.mergedLists.allSatisfy({ Disk.waiting(for: Store.file($0)) == nil }) else { return false }
        return Backups.own.beforeSync()
    }

    func misread() -> Bool {
        _ = Spaces.read()
        _ = SpaceTrail.read()
        Pins.load()
        PinFolders.load()
        defer { Store.misread = [] }
        return !Store.misread.isEmpty
    }

    /// The Personal profile's own history: never a space signed out of the
    /// others (Spaces.history), whose pages stay in that space.
    func history() -> [DeviceHistory.Place]? {
        let history = Profiles.history(Profile.personalID)
        guard history.loaded else { return nil }
        return history.everything().prefix(DeviceHistory.limit).map {
            DeviceHistory.Place(url: $0.url.absoluteString, title: $0.title, count: $0.count, last: $0.last)
        }
    }
}

// MARK: - CloudKit

/// CKSyncEngine on the private database, handing everything to ICloudSync.
/// Made only by a build signed for iCloud, with the switch on; never in a
/// test run.
final class CloudKitEngine: ICloudEngine, CKSyncEngineDelegate, @unchecked Sendable {
    nonisolated static let zoneID = CKRecordZone.ID(zoneName: ICloudSync.zoneName, ownerName: CKCurrentUserDefaultName)

    // Read from CKSyncEngine's own queue as well as the main thread; set
    // once, and cleared only by close().
    nonisolated(unsafe) private weak var owner: ICloudSync?
    nonisolated(unsafe) private var container: CKContainer
    nonisolated(unsafe) private var engine: CKSyncEngine!
    /// What iCloud said to deleting the zone, from the event that says so.
    nonisolated(unsafe) private var zoneDeletion: Result<Void, CKError>?

    @MainActor
    init(owner: ICloudSync, state: Data?) {
        self.owner = owner
        container = CKContainer(identifier: ICloudSync.containerID)
        let serialization = state.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
        var config = CKSyncEngine.Configuration(database: container.privateCloudDatabase,
                                                stateSerialization: serialization, delegate: self)
        config.automaticallySync = true
        engine = CKSyncEngine(config)
        // CloudKit's pushes, so a change elsewhere arrives without waiting.
        NSApp.registerForRemoteNotifications()
    }

    nonisolated private static func id(_ key: String) -> CKRecord.ID { CKRecord.ID(recordName: key, zoneID: zoneID) }

    func save(_ keys: [String]) {
        engine.state.add(pendingRecordZoneChanges: keys.map { .saveRecord(CloudKitEngine.id($0)) })
    }

    func delete(_ keys: [String]) {
        engine.state.add(pendingRecordZoneChanges: keys.map { .deleteRecord(CloudKitEngine.id($0)) })
    }

    func unsent() -> Set<String> {
        Set(engine.state.pendingRecordZoneChanges.compactMap { change -> String? in
            guard case .saveRecord(let id) = change else { return nil }
            return id.recordName
        })
    }

    func fetch() async throws { try await engine.fetchChanges() }

    func send() async throws { try await engine.sendChanges() }

    /// Gone, or an error. A deletion the engine would go on trying by itself
    /// is taken back, as it is closed after this (ICloudSync.erase), and so
    /// is whatever else was on its way up.
    func eraseZone() async throws {
        let deletion = CKSyncEngine.PendingDatabaseChange.deleteZone(CloudKitEngine.zoneID)
        makesZone(false)
        engine.state.remove(pendingRecordZoneChanges: engine.state.pendingRecordZoneChanges)
        zoneDeletion = nil
        engine.state.add(pendingDatabaseChanges: [deletion])
        defer { engine.state.remove(pendingDatabaseChanges: [deletion]) }
        var failure: Error?
        do { try await engine.sendChanges() } catch { failure = error }
        switch zoneDeletion {
        case .success?: return
        case .failure(let error)?: throw error
        case nil:
            // No word of it: said by the send, or still waiting to go.
            if let failure { throw failure }
            if engine.state.pendingDatabaseChanges.contains(deletion) { throw CKError(.networkUnavailable) }
        }
    }

    func account() async -> ICloudSync.Account {
        let status = try? await container.accountStatus()
        // An iCloud account on this Mac at all: "no account" for Search's
        // container then means iCloud is off for Search.
        let signedIn = status == .noAccount && FileManager.default.ubiquityIdentityToken != nil
        return ICloudSync.account(status, signedInToICloud: signedIn)
    }

    func makesZone(_ may: Bool) {
        // Never two waiting; and by its id, as a zone read back from the
        // state may not equal one made here.
        let waiting = engine.state.pendingDatabaseChanges.filter { change -> Bool in
            guard case .saveZone(let zone) = change else { return false }
            return zone.zoneID == CloudKitEngine.zoneID
        }
        if may {
            guard waiting.isEmpty else { return }
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudKitEngine.zoneID))])
        } else {
            engine.state.remove(pendingDatabaseChanges: waiting)
        }
    }

    func close() { owner = nil }

    // MARK: records

    nonisolated static func fields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    nonisolated private static func record(fields: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: fields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    /// Whether a version of a record is from before another, by the time
    /// iCloud took each. Not known of either: no.
    nonisolated static func isOlder(_ fields: Data?, than other: Data?) -> Bool {
        guard let fields, let other, let one = record(fields: fields)?.modificationDate,
              let two = record(fields: other)?.modificationDate else { return false }
        return one < two
    }

    /// Whether a version is of a record made after another was: the same
    /// name, and not the same record. By iCloud's own clock, with a second
    /// between them for how a date is kept. Not known of either: no.
    nonisolated static func isYounger(_ fields: Data?, than other: Data?) -> Bool {
        guard let fields, let other, let one = record(fields: fields)?.creationDate,
              let two = record(fields: other)?.creationDate else { return false }
        return one > two.addingTimeInterval(1)
    }

    /// What a record holds. One without the field this Lun reads holds what
    /// a newer one put elsewhere: no data, which reads as no list, so that
    /// it is kept and nothing goes over it (ICloudSync.note).
    nonisolated static func contents(_ record: CKRecord) -> (data: Data, at: Date) {
        (record.encryptedValues["data"] as? Data ?? Data(), record["at"] as? Date ?? record.modificationDate ?? .distantPast)
    }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        guard let owner else { return }
        switch event {
        case .stateUpdate(let update):
            let data = try? JSONEncoder().encode(update.stateSerialization)
            await MainActor.run { owner.engineState(data) }
        case .accountChange(let change):
            let now: ICloudSync.Account
            switch change.changeType {
            case .signIn: now = .signedIn
            case .signOut, .switchAccounts: now = .signedOut
            @unknown default: now = .unknown
            }
            await MainActor.run { owner.accountChanged(now) }
            // Someone else's iCloud now: theirs, from the start.
            if case .switchAccounts = change.changeType { await MainActor.run { owner.accountChanged(.signedIn) } }
        case .fetchedDatabaseChanges(let changes):
            if changes.deletions.contains(where: { $0.zoneID == CloudKitEngine.zoneID }) {
                await MainActor.run { owner.zoneGone() }
            }
        case .sentDatabaseChanges(let changes):
            if changes.deletedZoneIDs.contains(CloudKitEngine.zoneID) {
                zoneDeletion = .success(())
            } else if let error = changes.failedZoneDeletes[CloudKitEngine.zoneID] {
                // Gone already is what was asked for.
                zoneDeletion = error.code == .zoneNotFound || error.code == .userDeletedZone ? .success(()) : .failure(error)
            } else if let failed = changes.failedZoneSaves.first(where: { $0.zone.zoneID == CloudKitEngine.zoneID }) {
                await MainActor.run { owner.zoneRefused(failed.error) }
            }
        case .fetchedRecordZoneChanges(let changes):
            let arrivals = changes.modifications.map { modification -> (key: String, data: Data, at: Date, fields: Data?) in
                let record = modification.record, found = CloudKitEngine.contents(record)
                return (record.recordID.recordName, found.data, found.at, CloudKitEngine.fields(of: record))
            }
            let gone = changes.deletions.map(\.recordID.recordName)
            await MainActor.run { owner.received(arrivals, gone: gone) }
        case .sentRecordZoneChanges(let changes):
            let saved = changes.savedRecords.map {
                (key: $0.recordID.recordName, fields: CloudKitEngine.fields(of: $0) as Data?, data: $0.encryptedValues["data"] as? Data)
            }
            let refused = changes.failedRecordSaves.map { (key: $0.record.recordID.recordName, error: $0.error) }
            await MainActor.run { owner.answered(saved: saved, refused: refused) }
        default:
            break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                   syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { [weak self] id in
            guard let owner = self?.owner else { return nil }
            guard let out = await MainActor.run(body: { owner.outgoing(id.recordName) }) else {
                // Nothing to send for it any more.
                syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(id)])
                return nil
            }
            let record = out.fields.flatMap { CloudKitEngine.record(fields: $0) }
                ?? CKRecord(recordType: ICloudSync.recordType, recordID: id)
            record.encryptedValues["data"] = out.data as NSData
            record["at"] = out.at as NSDate
            return record
        }
    }
}
