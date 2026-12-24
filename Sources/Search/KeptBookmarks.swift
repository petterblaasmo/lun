import Foundation

// The bookmarks as they were before iCloud took some away. Nothing in a list
// from another device says whether what it lacks was deleted there or lost
// (ICloudMerge.isLost guesses, and can guess wrong), so before any go from
// here the whole list is written to a file, the last five of them kept.
//
// A bookmarks page (.html), which Bring Things Over › File… reads: it puts
// back what is missing and leaves what is there. In a folder of its own in
// Lun's, only the person's to read. Only the Personal profile's bookmarks
// sync, so only they are ever in it: no tabs, no history, nothing of a
// private window. It goes with Lun's folder; nothing in Lun clears the
// Personal profile's bookmarks, and Delete Lun's data from iCloud leaves
// what is on each Mac.

enum KeptBookmarks {
    static let limit = 5

    static var folder: URL { Store.folder.appendingPathComponent("Bookmarks Before Sync", isDirectory: true) }

    /// The files, newest first.
    static func files(in folder: URL = folder) -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ file: URL) -> Date {
            (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
        }
        return found.filter { $0.pathExtension == "html" }.map { ($0, date($0)) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.lastPathComponent > $1.0.lastPathComponent }.map(\.0)
    }

    /// `bookmarks` in a file, before `losing` go from them; true once they
    /// are safe. No new file when the ones there have them already: five
    /// deleted one by one on a phone would push out the one worth having.
    static func keep(_ bookmarks: [Bookmark], losing: [Bookmark], in folder: URL = folder, now: Date = Date()) -> Bool {
        let links = Set(losing.compactMap(\.url).map(BookmarksFile.link))
        // Taken apart once: looking a thousand addresses up in the text of a
        // big list, one by one, held the main thread for seconds.
        if files(in: folder).prefix(limit).contains(where: { file in
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
            return links.isSubset(of: BookmarksFile.links(in: text))
        }) { return true }

        let manager = FileManager.default
        let owner: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try? manager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: owner)
        try? manager.setAttributes(owner, ofItemAtPath: folder.path)
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let name = "Bookmarks \(day.string(from: now))"
        var file = folder.appendingPathComponent(name + ".html"), n = 2
        while manager.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(name) \(n).html")
            n += 1
        }
        // Written beside it and put in its place whole.
        let aside = folder.appendingPathComponent(".writing")
        try? manager.removeItem(at: aside)
        guard manager.createFile(atPath: aside.path, contents: Data(BookmarksFile.write(bookmarks).utf8),
                                 attributes: [.posixPermissions: 0o600]),
              (try? manager.moveItem(at: aside, to: file)) != nil else { return false }
        for old in files(in: folder).filter({ $0.lastPathComponent != file.lastPathComponent }).dropFirst(limit - 1) {
            try? manager.removeItem(at: old)
        }
        return true
    }
}
