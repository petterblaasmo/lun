import AppKit
import XCTest
@testable import Search

/// What an earlier Lun saved still opens whole after code it wrote for is
/// gone: a line nobody reads any more is passed over and left where it is,
/// never an error, and nothing beside it is lost.
///
/// Tests/SavedFiles was written by Lun 0.6.14 itself, in a world of its own
/// with every switch in `old` turned on: its settings as its second quit left them,
/// the file File › Export Settings… made, and its bookmarks.
@MainActor
final class SavedFilesTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The switches of code that has gone from Lun, on, as someone who had
    /// chosen all of it has them: the walls, stickers and tiles of a new tab,
    /// a tab's card on hover, Reduce animations, and the email sign-up.
    private let old: [String: Any] = [
        "home.theme": "openRoad", "home.theme.image": "/Users/you/Library/Application Support/Lun/Theme/home.png",
        "home.shuffle": true, "home.tuning": #"{"intensity":0.7,"pack":"space"}"#,
        "home.grid": true, "home.tiles": true, "motion.instant": true, "pins.preview": true,
        "optin.joined": true, "optin.iphoneBeta": true, "iphoneask.dismissed": true,
    ]

    private func saved(_ name: String) throws -> Data {
        try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SavedFiles/0.6.14-\(name)"))
    }

    private func plist(_ name: String) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: saved(name), format: nil) as? [String: Any])
    }

    /// Launches on `settings`: written as they lie, settled as the app does
    /// before it reads anything, and read. What was in the store and the
    /// app's own look come back after.
    private func launch(on settings: [String: Any], _ look: (Preferences, UserDefaults) throws -> Void) rethrows {
        let store = Store.settings
        let touched = Set(settings.keys).union(RetiredSettings.fixed.map(\.key)).union(RetiredSettings.keys)
        let all = touched.union(touched.map(RetiredSettings.aside)).union(RetiredSettings.returned.map { RetiredSettings.back($0.key) })
        let before = all.map { ($0, store.object(forKey: $0)) }
        let appearance = NSApplication.shared.appearance
        defer {
            for (key, value) in before {
                if let value { store.set(value, forKey: key) } else { store.removeObject(forKey: key) }
            }
            NSApplication.shared.appearance = appearance
        }
        for (key, value) in settings { store.set(value, forKey: key) }
        RetiredSettings.settle(store)
        try look(Preferences(), store)
    }

    /// The choices made in that world, each read as it was made.
    private func assertTheChoices(_ prefs: Preferences) {
        XCTAssertEqual(prefs.look, .dark)
        XCTAssertEqual(prefs.engine, .kagi)
        XCTAssertTrue(prefs.defaultSidebar)
        XCTAssertEqual(prefs.sidePosition, .right)
        XCTAssertEqual(prefs.sideWidth, 251)
        XCTAssertEqual(prefs.awakeSites, ["music.example.com", "calls.example.com"])
        XCTAssertEqual(prefs.keywords.map(\.template), ["https://en.wikipedia.org/wiki/%s"])
        XCTAssertEqual(prefs.glassGrain, 0.35)
        XCTAssertTrue(prefs.usesSpaces)
        XCTAssertTrue(prefs.bookmarksBar)
        XCTAssertFalse(prefs.floatingNewTab)
    }

    func testTheSettingsAreReadAndEveryLineOfThemIsLeft() throws {
        let was = try plist("settings.plist")
        for key in old.keys {
            XCTAssertTrue(was[key] != nil || was[RetiredSettings.aside(key)] != nil, "\(key) is in the file this tests with")
        }
        launch(on: was) { prefs, store in
            assertTheChoices(prefs)
            for (key, value) in was {
                XCTAssertEqual(store.object(forKey: key) as? NSObject, value as? NSObject, key)
            }
        }
    }

    /// From a Lun before those switches were retired: nothing had put them
    /// aside yet.
    func testSettingsWithTheOldSwitchesStillOnAreReadToo() throws {
        let was = try plist("settings.plist").filter { !$0.key.hasPrefix("retired.") }.merging(old) { _, on in on }
        launch(on: was) { prefs, store in
            assertTheChoices(prefs)
            for (key, value) in old {
                let kept = [key, RetiredSettings.aside(key)].compactMap { store.object(forKey: $0) as? NSObject }
                XCTAssertTrue(kept.contains(value as! NSObject), "\(key): \(kept)")
            }
        }
    }

    func testAnExportedFileIsReadWithOnlyTheOldLinesPassedOver() throws {
        let prefs = Preferences()
        let whole = try XCTUnwrap(SettingsFile.read(saved("exported.plist"), against: prefs, shortcuts: ShortcutStore()))
        XCTAssertEqual(whole.ignored, [])
        XCTAssertTrue(Set(whole.changes.map(\.key)).isSuperset(of: ["search.engine", "tabs.awakeSites", "search.keywords", "window.glass.grain"]))

        var file = try plist("exported.plist")
        file["settings"] = try XCTUnwrap(file["settings"] as? [String: Any]).merging(old) { _, on in on }
        let data = try PropertyListSerialization.data(fromPropertyList: file, format: .xml, options: 0)
        let older = try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: ShortcutStore()))
        XCTAssertEqual(older.ignored, old.keys.sorted())
        XCTAssertEqual(older.changes.map(\.key), whole.changes.map(\.key))
    }

    /// The folder called Home, whose sites a new tab showed, is a folder
    /// like any other: all of it kept, and written back as it was.
    func testTheBookmarksAreAllThereWithTheFolderCalledHome() throws {
        let data = try saved("bookmarks.json")
        let name = "bookmarks-saved-files.json"
        try data.write(to: Store.file(name))
        defer { try? FileManager.default.removeItem(at: Store.file(name)) }
        let list = Bookmarks(file: name)
        XCTAssertEqual(list.roots, try JSONDecoder().decode([Bookmark].self, from: data))
        XCTAssertEqual(list.roots.map(\.title), ["Home", "Reading", "Loose"])
        XCTAssertEqual(list.roots.first?.children?.map(\.label), ["Example", "example.org/news", "Deeper"])
    }
}
