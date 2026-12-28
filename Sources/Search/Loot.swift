import Foundation
import AppKit
import UniformTypeIdentifiers

// What you have kept. Downloads work already; this is only the memory of them,
// so a file you fetched an hour ago is one click from the Finder rather than a
// hunt through a folder.

struct Keep: Codable, Identifiable, Equatable {
    var name: String
    var from: String
    var path: String
    var date: Date
    /// Where the file came from, for Copy Address. Nil for a file listed
    /// before this was noted, one from inside its page or from a private tab,
    /// and one whose address went with the history.
    var address: String?
    /// What an extension knows it by (chrome.downloads), the same for as long
    /// as it is listed. Nil in a list an older Lun wrote, until it is loaded.
    var number: Int?

    var id: String { path }

    var url: URL { URL(fileURLWithPath: path) }
    var stillThere: Bool { FileManager.default.fileExists(atPath: path) }

    /// The Mac's own icon for the file: the file's while it is there (an
    /// app's, a disk image's, one set in the Finder), its kind's once gone.
    var icon: NSImage {
        stillThere ? NSWorkspace.shared.icon(forFile: path)
            : NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }

    /// What the row carries when dragged out of the list (idea 566): the
    /// file itself, as a Finder file's drag does, so a page takes it as an
    /// upload and another app as the file. None once it has gone from where
    /// it was saved.
    var dragged: NSItemProvider? {
        guard stillThere else { return nil }
        let provider = NSItemProvider(object: url as NSURL)
        provider.suggestedName = name
        return provider
    }

    /// The address as another app can fetch it. A blob: or data: one means
    /// nothing outside its page, and a data: one is the whole file again. A
    /// password in the address goes in neither the list's file nor the
    /// clipboard.
    static func address(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.user = nil
        parts.password = nil
        return parts.string
    }
}

extension Shared {
    /// History cleared or a profile deleted: where files came from goes too,
    /// from the list and from what is still coming in. No Keep says which
    /// profile it is from, so this is every profile's, as Clear History's
    /// icons are.
    /// `since`: only the files fetched then or after, for a range of the
    /// history. What is still coming in started now, inside any range.
    @MainActor static func forgetDownloadAddresses(since: Date = .distantPast) {
        loot.forgetAddresses(since: since)
        fetches.entries.forEach { $0.addressForgotten = true }
    }
}

@MainActor
final class Loot: ObservableObject {
    @Published private(set) var kept: [Keep] = []

    init() { load() }

    /// The next download's number. They only go up, across launches too and
    /// whatever has left the list since: a number an extension kept names
    /// its own file or nothing, never a later one.
    static func nextNumber() -> Int {
        let number = Store.settings.integer(forKey: counter) + 1
        Store.settings.set(number, forKey: counter)
        return number
    }

    private static let counter = "downloads.numbered"

    func add(_ keep: Keep) {
        var keep = keep
        if keep.number == nil { keep.number = Loot.nextNumber() }
        kept.removeAll { $0.path == keep.path }
        kept.insert(keep, at: 0)
        // Fifty is more than anybody scrolls back through.
        if kept.count > 50 { kept.removeLast(kept.count - 50) }
        save()
    }

    func forget(_ keep: Keep) {
        kept.removeAll { $0.id == keep.id }
        save()
    }

    /// Only the list is emptied. Files you asked for are yours, and deleting
    /// them is the Finder's business, not a browser's.
    func forgetAll() {
        kept = []
        save()
    }

    /// History cleared: the addresses are a list of where you have been, and
    /// can carry a signed link. The files stay listed.
    func forgetAddresses(since: Date = .distantPast) {
        guard kept.contains(where: { $0.address != nil && $0.date >= since }) else { return }
        for index in kept.indices where kept[index].date >= since { kept[index].address = nil }
        save()
    }

    func reveal(_ keep: Keep) {
        NSWorkspace.shared.activateFileViewerSelecting([keep.url])
    }

    func open(_ keep: Keep) {
        NSWorkspace.shared.open(keep.url)
    }

    private static var file: URL { Store.file("downloads.json") }

    private func load() {
        guard let data = try? Data(contentsOf: Loot.file),
              let list = try? JSONDecoder().decode([Keep].self, from: data)
        else { return }
        kept = Loot.numbered(list)
        if kept != list { save() }
    }

    /// Every file with a number of its own: those an older Lun listed are
    /// given theirs in the order they came, oldest first.
    static func numbered(_ list: [Keep]) -> [Keep] {
        var list = list
        // Settings reset under a list that stayed: on from the highest there.
        let highest = list.compactMap(\.number).max() ?? 0
        if Store.settings.integer(forKey: counter) < highest { Store.settings.set(highest, forKey: counter) }
        for index in list.indices.reversed() where list[index].number == nil { list[index].number = nextNumber() }
        return list
    }

    private func save() {
        let snapshot = kept
        // One after another, the newest last (see Disk).
        Disk.write(Loot.file) { try? JSONEncoder().encode(snapshot) }
    }
}
