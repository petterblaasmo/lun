import Foundation
import Combine

/// Groups put away with Put Group Away (#1407): a named group and its tabs
/// out of the row, with no page or web view of their own, kept here until
/// brought back from Put-Away Groups (the column's menu, the History menu).
/// One list for the whole app, so every window of a space offers the same
/// groups and each is brought back once. Written whole at every change, as
/// a space's row is, so a group put away is still there after a quit.
@MainActor
final class PutAwayGroups: ObservableObject {
    static let shared = PutAwayGroups()

    /// One group put away: the groups it held went with it, its tabs as a
    /// row's file keeps them (the groups and splits among them only).
    struct Kept: Codable, Identifiable {
        /// The outermost group's.
        var id: UUID
        var name: String
        /// The space it was put away from, and the only one that offers it:
        /// its tabs' sign-ins are that space's.
        var space: UUID
        var at: Date
        var shape: Session.Shape
    }

    @Published private(set) var all: [Kept]

    private let file: URL

    init(file: URL = Store.file("put-away-groups.json")) {
        self.file = file
        all = Store.read(file) { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
    }

    /// A space's groups put away, the newest first.
    func kept(in space: UUID) -> [Kept] {
        all.filter { $0.space == space }.sorted { $0.at > $1.at }
    }

    func add(_ kept: Kept) {
        all.removeAll { $0.id == kept.id }
        all.append(kept)
        write()
    }

    /// Taken out of the list to be brought back: nil if another window
    /// brought it back first.
    func take(_ id: UUID) -> Kept? {
        guard let at = all.firstIndex(where: { $0.id == id }) else { return nil }
        let kept = all.remove(at: at)
        write()
        return kept
    }

    private func write() {
        let all = all
        Disk.write(file, now: true) { try? JSONEncoder().encode(all) }
    }
}
