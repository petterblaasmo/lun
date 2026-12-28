import Foundation

// iCloud played by a folder, for Tests/icloud_two_macs.py: two hidden probes,
// two test worlds, standing for two Macs on one iCloud account. Each runs a
// Sync with iCloud of its own (ICloudSync with this Mac's real side,
// MacSide, so pins, folders and rows go where they really go) over this
// engine instead of CloudKit: a record saved is a file in the shared
// folder, a fetch reads the files another probe wrote. CloudKit is never
// reached, nothing is signed in, and the real ICloudSync.shared stays off.
// Test runs only: the bench refuses it anywhere else.

@MainActor
final class ICloudFolderEngine: ICloudEngine {
    private struct Stored: Codable {
        var data: Data
        var at: Date
    }

    weak var owner: ICloudSync?
    let folder: URL
    /// The next fetches take only records whose names start so: a record
    /// held back, as iCloud may hand them over in any order.
    var only: String?
    private var due: [String] = []
    /// Each record as last read or written, so a fetch hands over only
    /// what changed.
    private var seen: [String: Data] = [:]

    init(folder: URL) { self.folder = folder }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".json") }

    func save(_ keys: [String]) {
        for key in keys where !due.contains(key) { due.append(key) }
    }

    func unsent() -> Set<String> { Set(due) }

    func delete(_ keys: [String]) {
        for key in keys {
            due.removeAll { $0 == key }
            try? FileManager.default.removeItem(at: file(key))
            seen[key] = nil
        }
    }

    func fetch() async throws {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var arrivals: [(key: String, data: Data, at: Date, fields: Data?)] = []
        for name in names.sorted() where name.hasSuffix(".json") {
            let key = String(name.dropLast(".json".count))
            if let only, !key.hasPrefix(only) { continue }
            guard let raw = try? Data(contentsOf: file(key)), seen[key] != raw,
                  let stored = try? JSONDecoder().decode(Stored.self, from: raw) else { continue }
            seen[key] = raw
            arrivals.append((key, stored.data, stored.at, nil))
        }
        // Records another device deleted since.
        let gone = seen.keys.filter { !names.contains($0 + ".json") && (only.map($0.hasPrefix) ?? true) }.sorted()
        for key in gone { seen[key] = nil }
        owner?.fetched(arrivals, gone: gone)
    }

    /// Everything due, written; the keys written, in order. A record
    /// another device wrote since this one last read it is not written
    /// over: it is handed back as CloudKit hands back a save it refuses
    /// (serverRecordChanged), and what its owner saves in answer is
    /// written in the same flush, as CKSyncEngine sends it again.
    @discardableResult
    func flush() -> [String] {
        var written: [String] = []
        for _ in 0..<3 where !due.isEmpty {
            let keys = due
            due = []
            for key in keys {
                if let theirs = try? Data(contentsOf: file(key)), seen[key] != theirs,
                   let stored = try? JSONDecoder().decode(Stored.self, from: theirs) {
                    seen[key] = theirs
                    owner?.conflict(key, serverData: stored.data, serverAt: stored.at, fields: nil)
                    continue
                }
                guard let out = owner?.outgoing(key), let raw = try? JSONEncoder().encode(Stored(data: out.data, at: out.at)) else { continue }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard (try? raw.write(to: file(key), options: .atomic)) != nil else { continue }
                seen[key] = raw
                owner?.saved(key, fields: nil, data: out.data)
                written.append(key)
            }
        }
        return written
    }

    func send() async throws { flush() }
    func eraseZone() async throws {}
    func account() async -> ICloudSync.Account { .signedIn }
    func close() {}
}
