import Foundation

// Sync Macs through a folder is gone: what is left of it, and what somebody
// who used it is told.
//
// It wrote a profile's spaces, pins, bookmarks and settings as small files
// into a folder the person picked, in Dropbox or iCloud Drive, for Lun on
// their other Macs to read. No row and nothing running since 0.1.7
// (RetiredSettings puts the folder picked aside at launch); the code went
// later. Sync with iCloud does it now (ICloudSync.swift), though not all of
// it, and the line says what is missing.
//
// Nothing it left is touched, here or in the folder:
//   - "Lun Sync" in the folder picked: every Mac's files, not only this
//     one's. An older Lun on another Mac may still read them.
//   - sync-app.json and sync-profile-<id>.json in Lun's own folder: what
//     this Mac last agreed with the others. Read by nothing.
//   - sync.device and sync.device.mac in the settings: its name in the
//     folder. Read by nothing.
//   - The folder picked, put aside: read for the line below, and only that.

enum FolderSyncGone {
    /// The folder Lun made inside the one picked.
    static let inside = "Lun Sync"

    static let title = "Syncing through a folder is gone"

    /// Under Sync with iCloud in Settings, on a Mac that had a folder picked
    /// when the switch went; nil on any other, one that had turned it off
    /// first included. The place comes last, as a line may be cut (Line has
    /// room for about a hundred characters of it).
    static func line(_ store: UserDefaults = Store.settings, home: String = NSHomeDirectory()) -> String? {
        guard let picked = store.string(forKey: RetiredSettings.aside("sync.folder")), !picked.isEmpty else { return nil }
        return "Sync with iCloud does this now, for the Personal profile only: not the pins every space shows, fewer settings, "
            + "and you need an iCloud account. Its files are still in \(place(picked, home: home))"
    }

    /// The folder's files, as a person would say where they are.
    static func place(_ picked: String, home: String) -> String {
        let whole = URL(fileURLWithPath: picked, isDirectory: true).appendingPathComponent(inside, isDirectory: true).path
        let drive = home + "/Library/Mobile Documents/com~apple~CloudDocs/"
        if whole.hasPrefix(drive) { return "iCloud Drive/" + whole.dropFirst(drive.count) }
        if whole.hasPrefix(home + "/") { return "~/" + whole.dropFirst(home.count + 1) }
        return whole
    }
}
