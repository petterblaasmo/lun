import XCTest
@testable import Search

/// Settings › Tabs › Favorites (Preferences.favorites): off until asked for,
/// kept, carried by the settings file and by iCloud, and found by the words
/// Arc's people use for it.
@MainActor
final class FavoritesSettingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func untouched(_ body: () throws -> Void) rethrows {
        let saved = Store.settings.object(forKey: "pins.favorites")
        defer { Store.settings.set(saved, forKey: "pins.favorites") }
        Store.settings.removeObject(forKey: "pins.favorites")
        try body()
    }

    func testOffUntilAskedForAndKeptOnceTurnedOn() {
        untouched {
            let prefs = Preferences()
            XCTAssertFalse(prefs.favorites, "nobody's column changes under them")
            XCTAssertNil(Store.settings.object(forKey: "pins.favorites"), "nothing written just for reading it")
            prefs.favorites = true
            XCTAssertEqual(Store.settings.object(forKey: "pins.favorites") as? Bool, true)
            XCTAssertTrue(Preferences().favorites)
            prefs.favorites = false
            XCTAssertFalse(Preferences().favorites)
        }
    }

    func testTheTilesAndTheSharingEachTakeWhatTheyNeed() {
        let prefs = Preferences()
        let was = (prefs.favorites, prefs.sidebar, prefs.sideIcons, prefs.usesSpaces, prefs.sharesPins)
        defer { (prefs.favorites, prefs.sidebar, prefs.sideIcons, prefs.usesSpaces, prefs.sharesPins) = was }
        prefs.favorites = true
        prefs.sidebar = true
        prefs.sideIcons = false
        prefs.usesSpaces = true
        prefs.sharesPins = true
        XCTAssertTrue(prefs.showsFavoriteTiles)
        XCTAssertTrue(prefs.sharesSquares)
        prefs.sideIcons = true
        XCTAssertFalse(prefs.showsFavoriteTiles, "the column of icons keeps its one width of tile")
        XCTAssertTrue(prefs.sharesSquares, "…and its squares are still the favourites")
        prefs.sideIcons = false
        prefs.sidebar = false
        XCTAssertFalse(prefs.showsFavoriteTiles, "across the top a pin is a tab of the strip")
        XCTAssertTrue(prefs.sharesSquares)
        prefs.sidebar = true
        prefs.usesSpaces = false
        XCTAssertTrue(prefs.showsFavoriteTiles)
        XCTAssertFalse(prefs.sharesSquares, "one space: its squares are its own")
        prefs.usesSpaces = true
        prefs.favorites = false
        XCTAssertFalse(prefs.showsFavoriteTiles || prefs.sharesSquares)
    }

    func testTheSettingsFileCarriesIt() throws {
        let prefs = Preferences()
        let shortcuts = ShortcutStore()
        let was = prefs.favorites
        defer { prefs.favorites = was }
        prefs.favorites = true
        let data = try SettingsFile.data(prefs, shortcuts: shortcuts)
        prefs.favorites = false
        let reading = try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: shortcuts))
        XCTAssertEqual(reading.changes.map(\.key), ["pins.favorites"])
        reading.apply()
        XCTAssertTrue(prefs.favorites)
    }

    func testICloudCarriesIt() {
        let prefs = Preferences()
        let was = prefs.favorites
        defer { prefs.favorites = was }
        prefs.favorites = true
        let items = SyncSettings.items(prefs)
        XCTAssertEqual(items["set:pins.favorites"], "true")
        prefs.favorites = false
        SyncSettings.apply(items, to: prefs)
        XCTAssertTrue(prefs.favorites)
    }

    func testFindASettingFindsIt() {
        for words in ["favorites", "favourites", "favorite", "large icons", "every space"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "pins.favorites" }, words)
        }
        let row = SettingsIndex.item("pins.favorites")
        XCTAssertEqual(row?.page, .tabs, "beside the pins' other settings")
        XCTAssertEqual(row?.findOnly, false)
    }
}
