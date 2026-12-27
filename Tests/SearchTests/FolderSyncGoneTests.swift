import XCTest
@testable import Search

/// Sync Macs through a folder is gone: somebody who used it is told so where
/// they would look, and nothing it left is touched (FolderSyncGone.swift).
@MainActor
final class FolderSyncGoneTests: XCTestCase {
    private var suite = ""
    private var store = UserDefaults()

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        suite = "folder-sync-\(UUID().uuidString)"
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    /// Straight from a Lun that still synced through a folder (0.1.6 and
    /// older): the folder picked is put aside at launch, and the line has it.
    func testSomebodyWhoUsedItIsToldWhereTheirFilesAre() throws {
        store.set("/Users/me/Dropbox", forKey: "sync.folder")
        RetiredSettings.settle(store)
        XCTAssertNil(store.object(forKey: "sync.folder"))
        XCTAssertEqual(store.string(forKey: "retired.sync.folder"), "/Users/me/Dropbox", "still there to read")

        let line = try XCTUnwrap(FolderSyncGone.line(store, home: "/Users/me"))
        XCTAssertTrue(line.hasPrefix("Sync with iCloud does this now"), line)
        XCTAssertTrue(line.hasSuffix("Its files are still in ~/Dropbox/Lun Sync"), line)
        // What it doesn't do that the folder did.
        for missing in ["Personal profile only", "not the pins every space shows", "fewer settings", "an iCloud account"] {
            XCTAssertTrue(line.contains(missing), missing)
        }
        // Launched again, it still says so.
        RetiredSettings.settle(store)
        XCTAssertEqual(FolderSyncGone.line(store, home: "/Users/me"), line)
    }

    func testNobodyElseIsToldAnything() {
        XCTAssertNil(FolderSyncGone.line(store))
        store.set("", forKey: "retired.sync.folder")
        XCTAssertNil(FolderSyncGone.line(store))
    }

    func testTheFolderIsNamedAsThePersonKnowsIt() {
        let home = "/Users/me"
        XCTAssertEqual(FolderSyncGone.place("/Users/me/Library/Mobile Documents/com~apple~CloudDocs", home: home), "iCloud Drive/Lun Sync")
        XCTAssertEqual(FolderSyncGone.place("/Users/me/Library/Mobile Documents/com~apple~CloudDocs/Macs", home: home), "iCloud Drive/Macs/Lun Sync")
        XCTAssertEqual(FolderSyncGone.place("/Volumes/Shared/", home: home), "/Volumes/Shared/Lun Sync")
        XCTAssertEqual(FolderSyncGone.place("/Users/mel/Dropbox", home: home), "/Users/mel/Dropbox/Lun Sync", "another person's folder")
    }

    /// "Fewer settings" is so: these four. One added here, and the line and
    /// SYNC.md want another look.
    func testICloudSharesFourSettings() {
        XCTAssertEqual(Mirror(reflecting: SharedSettings()).children.compactMap(\.label), ["engine", "custom", "suggest", "look"])
    }

    /// The words somebody would look for it by lead to Sync with iCloud,
    /// and the row it had is nowhere.
    func testItsWordsFindSyncWithICloud() {
        for words in ["folder", "dropbox", "icloud drive", "sync macs", "sync folder", "sync macs through a folder"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "icloud" }, words)
        }
        XCTAssertNil(SettingsIndex.item("sync"))
    }

    /// Settings asks with nothing: this Mac's own settings and home folder.
    func testItReadsThisMacsOwnSettings() {
        let key = "retired.sync.folder"
        let kept = Store.settings.object(forKey: key)
        defer { Store.settings.set(kept, forKey: key) }
        Store.settings.removeObject(forKey: key)
        XCTAssertNil(FolderSyncGone.line())
        Store.settings.set(NSHomeDirectory() + "/Dropbox", forKey: key)
        XCTAssertEqual(FolderSyncGone.line()?.hasSuffix(" ~/Dropbox/Lun Sync"), true)
    }
}
