import Foundation
import WebKit

// Named profiles for agents' headless tabs: open_tab with profile "work"
// opens a headless page whose cookies and storage are kept under that name
// on this Mac, between connections, so you sign in once (in the watch
// window, AgentWatch) and an agent works signed in after that. Never your
// own browsing data: each profile is a store of its own
// (WKWebsiteDataStore(forIdentifier:)), made the first time its name is
// used.
//
// Listed in Settings under Let coding agents use Lun, with when each was
// last used and by which agent, and deleted there — every page open in it
// closed first. Turning the setting off deletes them all, as it forgets
// every agent remembered.

@MainActor
final class AgentProfiles: ObservableObject {
    static let shared = AgentProfiles()

    struct Profile: Codable, Identifiable, Equatable {
        let id: UUID
        var name: String
        let created: Date
        var used: Date
        var usedBy: String
    }

    @Published private(set) var profiles: [Profile] = []
    private var stores: [UUID: WKWebsiteDataStore] = [:]

    /// The most profiles kept.
    static let most = 20

    static var file: URL { Store.file("Agent/profiles.json") }

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let kept = try? JSONDecoder().decode([Profile].self, from: data) {
            profiles = kept
        }
    }

    /// A name as given, trimmed, or nil when it can't be one: 1 to 40
    /// letters, digits, spaces, dashes and underscores.
    static func valid(_ raw: String) -> String? {
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard (1...40).contains(name.count),
              name.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || " -_".unicodeScalars.contains($0) })
        else { return nil }
        return name
    }

    func named(_ name: String) -> Profile? {
        profiles.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// The profile's store, the profile made the first time, and noted as
    /// used now by `client`.
    func store(named raw: String, client: String) throws -> (WKWebsiteDataStore, Profile) {
        guard let name = Self.valid(raw) else {
            throw AgentRefusal(code: "bad_request", message: "A profile's name is 1 to 40 letters, digits, spaces, - or _")
        }
        var profile: Profile
        if let found = named(name) {
            profile = found
        } else {
            guard profiles.count < Self.most else {
                throw AgentRefusal(code: "too_many", message: "Lun keeps \(Self.most) profiles at most",
                                   hint: "Ask the person to delete one in Settings › About › Developer.")
            }
            profile = Profile(id: UUID(), name: name, created: Date(), used: Date(), usedBy: client)
            profiles.append(profile)
        }
        profile.used = Date()
        profile.usedBy = client
        if let index = profiles.firstIndex(where: { $0.id == profile.id }) { profiles[index] = profile }
        save()
        return (store(profile.id), profile)
    }

    /// Whether a store is one of the profiles'.
    func holds(_ store: WKWebsiteDataStore) -> Bool {
        guard let id = store.identifier else { return false }
        return profiles.contains { $0.id == id }
    }

    func profile(of store: WKWebsiteDataStore) -> Profile? {
        guard let id = store.identifier else { return nil }
        return profiles.first { $0.id == id }
    }

    private func store(_ id: UUID) -> WKWebsiteDataStore {
        if let made = stores[id] { return made }
        let made = WKWebsiteDataStore(forIdentifier: id)
        BrowserProxy.shared.attach(made)
        stores[id] = made
        return made
    }

    /// Gone, with everything it kept: its pages closed first.
    func delete(_ id: UUID) async {
        AgentControl.shared.closePages { $0.web.configuration.websiteDataStore.identifier == id }
        profiles.removeAll { $0.id == id }
        save()
        stores[id] = nil
        // WebKit lets a store go only once nothing uses it.
        for _ in 0..<20 {
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: id)
                return
            } catch {
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    func deleteAll() async {
        for profile in profiles { await delete(profile.id) }
    }

    private func save() {
        let folder = Self.file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        try? data.write(to: Self.file, options: .atomic)
    }

    /// As list_profiles gives them.
    var listed: [[String: Any]] {
        let stamp = ISO8601DateFormatter()
        return profiles.map { ["name": $0.name, "created": stamp.string(from: $0.created),
                               "used": stamp.string(from: $0.used), "usedBy": $0.usedBy] }
    }
}
