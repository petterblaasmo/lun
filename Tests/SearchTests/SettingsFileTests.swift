import XCTest
@testable import Search

/// File › Export › Settings… and Import Settings… (SettingsFile): what goes
/// into the file and what stays out, a file read back into settings that
/// moved since, and a file with lines this Lun doesn't take. All in the
/// unit tests' own settings suite (TestWorld), never the app's.
@MainActor
final class SettingsFileTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func plist(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func file(_ settings: [String: Any], shortcuts: Any? = nil) throws -> Data {
        var top: [String: Any] = ["format": SettingsFile.format, "version": SettingsFile.version, "settings": settings]
        if let shortcuts { top["shortcuts"] = shortcuts }
        return try PropertyListSerialization.data(fromPropertyList: top, format: .xml, options: 0)
    }

    /// Every key Prefs.swift writes is in the file, left out on purpose, or
    /// retired: a setting added later can't slip in or out unnoticed.
    func testEveryKeyPrefsWritesIsInTheFileOrLeftOut() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/Search/Prefs.swift"),
                                encoding: .utf8)
        let literal = try NSRegularExpression(pattern: #"forKey: "([^"]+)""#)
        let named = try NSRegularExpression(pattern: #"forKey: ([A-Za-z][A-Za-z.]*)\)"#)
        let whole = NSRange(source.startIndex..., in: source)
        var written = Set(literal.matches(in: source, range: whole).compactMap { Range($0.range(at: 1), in: source).map { String(source[$0]) } })
        // The keys Prefs.swift names through a constant, each by its value.
        let constants: [String: String?] = [
            "Self.agentsOffKey": Preferences.agentsOffKey,
            "DevMode.localKey": DevMode.localKey, "Motion.instantKey": Motion.instantKey, "Motion.lightKey": Motion.lightKey,
            "Motion.makesRoomKey": Motion.makesRoomKey,
            "Motion.slidesKey": Motion.slidesKey, "PageTranslator.alwaysKey": PageTranslator.alwaysKey,
            "Preferences.backspaceKey": Preferences.backspaceKey, "Preferences.confirmQuitKey": Preferences.confirmQuitKey,
            "Preferences.tabLinksKey": Preferences.tabLinksKey,
            "Preferences.freshKey": Preferences.freshKey, "Preferences.littleKey": Preferences.littleKey,
            "littleKey": Preferences.littleKey, "Preferences.spaceButtonsKey": Preferences.spaceButtonsKey,
            "Preferences.spacesOnCommandKey": Preferences.spacesOnCommandKey, "Preferences.waitsKey": Preferences.waitsKey,
            "Preferences.soundKey": Preferences.soundKey,
            "Screenshots.key": Screenshots.key, "SleepPace.key": SleepPace.key, "SpaceRoutes.key": SpaceRoutes.key,
            "TabKeyPins.key": TabKeyPins.key,
            "SpaceRoutes.declinedKey": SpaceRoutes.declinedKey,
            "SpaceRoutes.otherKey": SpaceRoutes.otherKey, "SpaceRoutes.rulesKey": SpaceRoutes.rulesKey,
            "UpdateNotice.hiddenKey": UpdateNotice.hiddenKey, "UpdateNotice.key": UpdateNotice.key,
            "Updater.installKey": Updater.installKey, "autocorrectKey": Preferences.autocorrectKey,
            "inlinePredictionsKey": Preferences.inlinePredictionsKey, "settledKey": SidebarDefault.settledKey,
            "NewTabDefault.settledKey": NewTabDefault.settledKey,
            // The loop variable over the assistant's old keys, removed and never written.
            "key": nil,
        ]
        for match in named.matches(in: source, range: whole) {
            let name = String(source[Range(match.range(at: 1), in: source)!])
            let value = try XCTUnwrap(constants[name], "a new key constant in Prefs.swift: \(name)")
            if let value { written.insert(value) }
        }
        let retired = Set(RetiredSettings.keys + RetiredSettings.fixed.map(\.key))
        let unplaced = written.subtracting(SettingsFile.keys).subtracting(SettingsFile.leftOut).subtracting(retired)
        XCTAssertEqual(unplaced, [], "in the file, or left out with a reason (SettingsFile.leftOut)")
        XCTAssertTrue(written.count > 150, "\(written.count)")
    }

    func testTheListIsOneLinePerKeyAndNoneIsLeftOutOrRetired() {
        XCTAssertEqual(SettingsFile.keys.count, SettingsFile.lines.count)
        XCTAssertTrue(SettingsFile.keys.isDisjoint(with: SettingsFile.leftOut))
        XCTAssertTrue(SettingsFile.keys.isDisjoint(with: RetiredSettings.keys))
        XCTAssertTrue(SettingsFile.keys.isDisjoint(with: RetiredSettings.fixed.map(\.key)))
    }

    func testTheFileHasTheSettingsAndLeavesOutWhatIsNoChoice() throws {
        let prefs = Preferences()
        let top = try plist(SettingsFile.data(prefs, shortcuts: ShortcutStore()))
        XCTAssertEqual(top["format"] as? String, "lun-settings")
        let settings = try XCTUnwrap(top["settings"] as? [String: Any])
        XCTAssertEqual(Set(settings.keys), SettingsFile.keys)
        for key in ["look", "search.engine", "sidebar", "shield", "tabs.close.after", "search.keywords", "launcher.key", "address.place"] {
            XCTAssertNotNil(settings[key], key)
        }
        for key in ["bench", "agents", "welcomed", "downloads", "sidebar.width", "sidepanel.width", "sidebar.narrowed",
                    "home.theme.image", "links.ask.last", "panel.recent", "spaces.links.rules", "update.notice.hidden", "sidebar.settled",
                    "passkeys.for", "shortcuts", "icloud.sync", "NSWindow Frame search"] {
            XCTAssertNil(settings[key], key)
        }
        XCTAssertNotNil(top["shortcuts"] as? [String: Any])
    }

    /// Exported, moved, read back: each setting is what it was, through its
    /// own property, and reading the file once more finds nothing to do.
    func testAFileBringsBackWhatItSays() throws {
        let prefs = Preferences()
        let shortcuts = ShortcutStore()
        let was = (prefs.engine, prefs.defaultSidebar, prefs.awakeSites, prefs.keywords, prefs.tabLife,
                   prefs.glassGrain, prefs.launcherKey)
        defer {
            (prefs.engine, prefs.defaultSidebar, prefs.awakeSites, prefs.keywords, prefs.tabLife,
             prefs.glassGrain, prefs.launcherKey) = was
            prefs.glassDark = 0
            shortcuts.resetAll()
        }
        prefs.engine = .kagi
        prefs.defaultSidebar = true
        prefs.awakeSites = ["music.example.com", "calls.example.com"]
        prefs.keywords = [Keyword(keyword: "w", template: "https://en.wikipedia.org/wiki/%s")]
        prefs.tabLife = .week
        prefs.glassGrain = 0.35
        prefs.glassDark = 0.6
        prefs.launcherKey = .suggested
        shortcuts.assign(KeyCombo("y", shift: true, option: true), to: "view.fold")
        let data = try SettingsFile.data(prefs, shortcuts: shortcuts)

        prefs.engine = .bing
        prefs.defaultSidebar = false
        prefs.awakeSites = []
        prefs.keywords = []
        prefs.tabLife = .never
        prefs.glassGrain = 0.2
        prefs.glassDark = 0
        prefs.launcherKey = nil
        shortcuts.resetAll()

        let reading = try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: shortcuts))
        XCTAssertEqual(Set(reading.changes.map(\.key)), ["search.engine", "sidebar", "tabs.awakeSites",
                                                         "search.keywords", "tabs.close.after", "window.glass.grain", "window.glass.dark",
                                                         "launcher.key"])
        XCTAssertEqual(reading.shortcutCount, 1)
        XCTAssertEqual(reading.ignored, [])
        XCTAssertEqual(SettingsFile.said(reading), "8 settings and 1 shortcut")
        // Nothing moves until it is taken.
        XCTAssertEqual(prefs.engine, .bing)
        reading.apply()
        XCTAssertEqual(prefs.engine, .kagi)
        XCTAssertTrue(prefs.defaultSidebar)
        XCTAssertEqual(prefs.awakeSites, ["music.example.com", "calls.example.com"])
        XCTAssertEqual(prefs.keywords.map(\.template), ["https://en.wikipedia.org/wiki/%s"])
        XCTAssertEqual(prefs.tabLife, .week)
        XCTAssertEqual(prefs.glassGrain, 0.35)
        XCTAssertEqual(prefs.glassDark, 0.6)
        XCTAssertEqual(prefs.launcherKey, .suggested)
        XCTAssertEqual(shortcuts.key(for: "view.fold"), KeyCombo("y", shift: true, option: true))
        // Through the property, so the settings' own line says it too.
        XCTAssertEqual(Store.settings.string(forKey: "search.engine"), "kagi")
        XCTAssertEqual(try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: shortcuts)).count, 0)
    }

    /// A key this Lun doesn't know, a value of the wrong kind, a choice it
    /// doesn't have and a switch a file may not turn on are all passed over;
    /// the one good line still takes.
    func testWhatThisLunDoesntTakeIsPassedOver() throws {
        let prefs = Preferences()
        let shortcuts = ShortcutStore()
        let was = (prefs.engine, prefs.defaultSidebar, prefs.look, prefs.glassGrain, prefs.pageZoom, prefs.awakeSites, prefs.tabLife)
        defer {
            (prefs.engine, prefs.defaultSidebar, prefs.look, prefs.glassGrain, prefs.pageZoom, prefs.awakeSites, prefs.tabLife) = was
            shortcuts.resetAll()
        }
        prefs.engine = .google
        let data = try file([
            "search.engine": "duckduckgo",
            "sidebar": "yes",
            "look": "plaid",
            "window.glass.grain": 7.0,
            "autocorrect": "on",
            "tabs.awakeSites": ["fine.example.com", 3],
            "tabs.close.after": 5,
            "bench": true,
            "agents": true,
            "made.up": 1,
        ], shortcuts: [
            "no.such.command": ["key": ["key": "k", "command": true, "shift": false, "option": false, "control": false]],
            "view.fold": "⌘S",
            // ⌘Q is the Mac's to give, not a file's.
            "view.sidebar": ["key": ["key": "q", "command": true, "shift": false, "option": false, "control": false]],
        ])
        let reading = try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: shortcuts))
        XCTAssertEqual(reading.changes.map(\.key), ["search.engine"])
        XCTAssertEqual(Set(reading.ignored), ["sidebar", "look", "window.glass.grain", "autocorrect", "tabs.awakeSites",
                                              "tabs.close.after", "bench", "agents", "made.up"])
        XCTAssertEqual(reading.shortcutCount, 0)
        reading.apply()
        XCTAssertEqual(prefs.engine, .duckduckgo)
        XCTAssertEqual(prefs.defaultSidebar, was.1)
        XCTAssertEqual(prefs.look, was.2)
        XCTAssertFalse(prefs.bench)
        XCTAssertFalse(prefs.agents)
        XCTAssertNil(Store.settings.object(forKey: "made.up"))
        XCTAssertFalse(shortcuts.anyChanged)
        XCTAssertTrue(SettingsFile.details(reading).contains("9 lines this Lun doesn't take are left out"))
    }

    /// A file from before the cut (1 Dec 2026): the old switches' keys land
    /// on the choice that holds them now, and a key Lun decides is passed
    /// over, its setting left as Lun has it.
    func testAFileFromBeforeTheCutStillReads() throws {
        let prefs = Preferences()
        let shortcuts = ShortcutStore()
        let was = (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.bookmarksBar, prefs.bookmarksInSidebar,
                   prefs.homeGrid, prefs.darkensPages)
        defer {
            (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.bookmarksBar, prefs.bookmarksInSidebar,
             prefs.homeGrid, prefs.darkensPages) = was
        }
        prefs.defaultSidebar = true
        prefs.addressBar = .hidden
        prefs.bookmarksPlace = .off
        let grid = prefs.homeGrid
        let dusk = prefs.darkensPages
        let data = try file([
            // Appearance's: Always show the address bar and Address bar
            // above the page; Show the bookmarks bar and …in the sidebar.
            "address.shown": true, "address.place": "page",
            "bookmarks.bar": true, "bookmarks.side": true,
            // Lun's call then, and a choice again since the offer (DuskOffer).
            "pages.dusk": !dusk,
            // Lun's call now.
            "home.grid": !grid, "bookmarks.iconsOnly": true, "fold.loadingLine": false,
            "pins.list": false, "tabs.mirror": true, "pageZoom": 1.5, "links.peek": false,
            "passwords.fill.prove": false, "sites.keep": true,
        ])
        let reading = try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: shortcuts))
        XCTAssertEqual(Set(reading.ignored), ["home.grid", "bookmarks.iconsOnly", "fold.loadingLine",
                                              "pins.list", "tabs.mirror", "pageZoom", "links.peek",
                                              "passwords.fill.prove", "sites.keep"])
        reading.apply()
        XCTAssertEqual(prefs.addressBar, .above)
        XCTAssertEqual(prefs.bookmarksPlace, .side)
        XCTAssertEqual(prefs.homeGrid, grid)
        XCTAssertEqual(prefs.darkensPages, !dusk)
    }

    func testOnlyALunSettingsFileIsRead() throws {
        let prefs = Preferences()
        let shortcuts = ShortcutStore()
        XCTAssertNil(SettingsFile.read(Data("not a list".utf8), against: prefs, shortcuts: shortcuts))
        XCTAssertNil(SettingsFile.read(Data(#"{"format": "lun-settings"}"#.utf8), against: prefs, shortcuts: shortcuts))
        let other = try PropertyListSerialization.data(fromPropertyList: ["sidebar": true], format: .xml, options: 0)
        XCTAssertNil(SettingsFile.read(other, against: prefs, shortcuts: shortcuts))
        let huge = try file(["search.custom": String(repeating: "x", count: SettingsFile.limit)])
        XCTAssertNil(SettingsFile.read(huge, against: prefs, shortcuts: shortcuts))
    }
}
