import Foundation

/// What has to be remembered of spaces for one to be moved between profiles
/// (SpaceMove) without a sync taking it for deleted, which would delete it on
/// every other Mac, sign-ins and all: space-trail.json, which an older Lun
/// neither reads nor writes.
///
/// `synced`: the spaces a sync of each profile has known. Turning sync off
/// empties its own record, but the other devices still have them, and an older
/// Lun with sync on would send one that is gone as deleted. So such a space
/// never moves (SpaceMove.Refusal.synced).
///
/// `left`: those moved out of each profile. None had synced from this Mac,
/// but a Mac copied to another before either synced leaves two with the same
/// spaces. However it goes with the space later, deleted too, the profile it
/// left never says that it is gone (Spaces.away).
struct SpaceTrail: Codable, Equatable {
    /// By profile, as ids in text.
    var synced: [String: Set<String>] = [:]
    var left: [String: Set<String>] = [:]
    /// Which icloud.json is in `synced` already: its size and date.
    var ledger: String?

    static let name = "space-trail.json"
    private static var file: URL { Store.file(name) }

    static func read() -> SpaceTrail {
        let there = FileManager.default.fileExists(atPath: file.path)
        if let kept = Store.read(file, { try? JSONDecoder().decode(SpaceTrail.self, from: $0) }) { return kept }
        guard there else { return SpaceTrail() }
        // Damaged: any space may have synced. What had left is lost, and the
        // syncs go on as with any list that didn't read (Store.misread).
        var all = SpaceTrail()
        for space in Spaces.read() { all.synced[space.profileID.uuidString, default: []].insert(space.id.uuidString) }
        all.write()
        return all
    }

    private func write() {
        let trail = self
        Disk.write(Self.file, now: true) { try? JSONEncoder().encode(trail) }
    }

    private static func change(_ change: (inout SpaceTrail) -> Void) {
        let was = read()
        var now = was
        change(&now)
        if now != was { now.write() }
    }

    // MARK: - what synced

    static func note(_ spaces: Set<UUID>, in profile: UUID) {
        guard !spaces.isEmpty else { return }
        change { $0.synced[profile.uuidString, default: []].formUnion(spaces.map(\.uuidString)) }
    }

    /// Whether a sync of one of those profiles knows the space, or may.
    static func knows(_ id: UUID, in profiles: [UUID]) -> Bool {
        let unread = settle(), trail = read()
        return profiles.contains { unread.contains($0) || trail.synced[$0.uuidString]?.contains(id.uuidString) == true }
    }

    /// What the syncs' own records on this Mac say (iCloud's, and what syncing
    /// through a folder left, FolderSyncGone), taken in: at launch, and
    /// before a space moves, as an older Lun may have run since. The profiles
    /// with a record that can't be read. A space back in a profile, or never
    /// gone from it because Lun ended first, hasn't left it.
    @discardableResult
    static func settle() -> Set<UUID> {
        let spaces = Spaces.read(), records = FileManager.default
        var unread = Set<UUID>()
        change { trail in
            for (profile, left) in trail.left {
                let gone = left.subtracting(spaces.filter { $0.profileID.uuidString == profile }.map(\.id.uuidString))
                trail.left[profile] = gone.isEmpty ? nil : gone
            }
            for profile in Set(spaces.map(\.profileID)).union(Profiles.read().map(\.id)) {
                let record = FolderSyncGone.record(of: profile)
                guard records.fileExists(atPath: record.path) else { continue }
                guard let known = Disk.contents(of: record).flatMap(FolderSyncGone.spaces) else {
                    unread.insert(profile)
                    continue
                }
                trail.synced[profile.uuidString, default: []].formUnion(known.map(\.uuidString))
            }
            let ledger = Store.file("icloud.json"), personal = Profile.personalID
            guard records.fileExists(atPath: ledger.path) else { return }
            let about = try? records.attributesOfItem(atPath: ledger.path)
            let stamp = "\(about?[.size] ?? 0) \((about?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0)"
            guard trail.ledger != stamp else { return }
            guard let data = Disk.contents(of: ledger), let saved = try? JSONDecoder().decode(ICloudLedger.self, from: data),
                  var known = saved.spaces else {
                unread.insert(personal)
                return
            }
            // From a Lun that didn't note them, and emptied since, perhaps:
            // each of Personal's may have been in it.
            if saved.noted != true { known.formUnion(spaces.filter { $0.profileID == personal }.map(\.id)) }
            trail.synced[personal.uuidString, default: []].formUnion(known.map(\.uuidString))
            trail.ledger = stamp
        }
        return unread
    }

    // MARK: - what left

    static func left(_ profile: UUID) -> Set<UUID> {
        Set((read().left[profile.uuidString] ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Before the list of spaces says so: ended between the two, Lun finds
    /// the space where it was (`Spaces.away`, `settle`).
    static func leaves(_ id: UUID, _ profile: UUID) {
        change { $0.left[profile.uuidString, default: []].insert(id.uuidString) }
    }

    /// Back, or never gone.
    static func back(_ id: UUID, in profile: UUID) {
        change { trail in
            trail.left[profile.uuidString]?.remove(id.uuidString)
            if trail.left[profile.uuidString]?.isEmpty == true { trail.left[profile.uuidString] = nil }
        }
    }
}

extension ICloudLedger {
    /// Every space it names. Nil when the list in it is one this Lun can't read.
    var spaces: Set<UUID>? {
        struct Named: Decodable { var id: UUID }
        var out = Set<UUID>()
        for list in [values["spaces"], spacesBase, unread?["spaces"]?.data].compactMap({ $0 }) {
            guard let named = try? JSONDecoder().decode([Named].self, from: list) else { return nil }
            out.formUnion(named.map(\.id))
        }
        let keys = [Array(values.keys), Array(fields.keys), Array((joining ?? []).union(unsent ?? [])),
                    Array((pinsBase ?? [:]).keys), Array((unread ?? [:]).keys)].joined()
        for key in keys {
            for kind in ["pins.", "pinfolders."] where key.hasPrefix(kind) {
                if let id = UUID(uuidString: String(key.dropFirst(kind.count))) { out.insert(id) }
            }
        }
        return out
    }
}
