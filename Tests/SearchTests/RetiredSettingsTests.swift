import XCTest
@testable import Search

/// Settings after the cut: the switches Lun took out are neither drawn nor
/// found and read as Lun has them, eleven pages are nine, and each page is
/// its few choices and actions, with nothing behind More options.
@MainActor
final class RetiredSettingsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var rail: [SettingsPanel.Page] { SettingsPanel.Page.blocks.flatMap { $0 } }

    func testRetiredRowsAreNeitherListedNorFound() {
        let listed = Set(SettingsIndex.items.map(\.id))
        XCTAssertTrue(listed.isDisjoint(with: RetiredSettings.rows), "\(listed.intersection(RetiredSettings.rows))")
        for words in ["downloads button", "shorter tab bar", "backspace", "glass style", "reduce animations", "news by email"] {
            XCTAssertTrue(SettingsIndex.find(words).allSatisfy { !RetiredSettings.rows.contains($0.id) }, words)
        }
        XCTAssertTrue(SettingsIndex.find("backspace goes back").isEmpty)
    }

    func testStoredChoicesArePutAsideOnce() throws {
        let name = "retired-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(true, forKey: "tabs.compact")
        store.set("always", forKey: "pages.120.mode")
        store.set(false, forKey: "pins.home")
        store.set("letters", forKey: "glyph")
        store.set(true, forKey: "spaces")

        RetiredSettings.settle(store)
        XCTAssertNil(store.object(forKey: "tabs.compact"))
        XCTAssertNil(store.object(forKey: "pages.120.mode"))
        XCTAssertNil(store.object(forKey: "pins.home"))
        XCTAssertEqual(store.object(forKey: RetiredSettings.aside("tabs.compact")) as? Bool, true)
        XCTAssertEqual(store.string(forKey: RetiredSettings.aside("pages.120.mode")), "always")
        // The mark of an install from before, and a setting that is kept.
        XCTAssertEqual(store.string(forKey: "glyph"), "letters")
        XCTAssertTrue(store.bool(forKey: "spaces"))

        // Again, with nothing stored: what was put aside is not overwritten.
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: RetiredSettings.aside("tabs.compact")) as? Bool, true)
    }

    func testTheFixedOnesAreWrittenOn() throws {
        let name = "fixed-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set("tab", forKey: "downloads.open")
        store.set(false, forKey: "tabs.give")

        RetiredSettings.settle(store)
        XCTAssertEqual(RetiredSettings.fixed.count, 45)
        // Not HTTPS first: sites without HTTPS stayed blank while it was on.
        XCTAssertFalse(RetiredSettings.fixed.contains { $0.key == "privacy.httpsFirst" })
        XCTAssertTrue(RetiredSettings.keys.contains("privacy.httpsFirst"))
        for (key, value) in RetiredSettings.fixed {
            XCTAssertEqual(store.object(forKey: key) as? NSObject, value as? NSObject, key)
        }
        XCTAssertEqual(store.string(forKey: "downloads.open").flatMap(DownloadsOpening.init), .popover)
        // What was chosen before is kept aside; what was never set has nothing to keep.
        XCTAssertEqual(store.string(forKey: RetiredSettings.aside("downloads.open")), "tab")
        XCTAssertEqual(store.object(forKey: RetiredSettings.aside("tabs.give")) as? Bool, false)
        XCTAssertNil(store.object(forKey: RetiredSettings.aside("commandbar")))

        // The column's slow slide was fixed on for a day: off again, so
        // ⌘S is as quick as it was.
        XCTAssertNil(Motion.slide(out: true))
        store.set(true, forKey: Motion.slidesKey)
        RetiredSettings.settle(store)
        XCTAssertNil(store.object(forKey: Motion.slidesKey))

        // Little Lun's switch is back, off unless asked for: a choice made
        // is no longer put aside.
        XCTAssertNotNil(SettingsIndex.item("links.little"))
        store.set(true, forKey: Preferences.littleKey)
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: Preferences.littleKey) as? Bool, true)
        store.removeObject(forKey: Preferences.littleKey)

        // Again: already as fixed, nothing more is put aside.
        RetiredSettings.settle(store)
        XCTAssertEqual(store.string(forKey: RetiredSettings.aside("downloads.open")), "tab")
    }

    /// The downloads button is always there (29 Nov 2026): fixed on, where
    /// it was retired at off with no row to turn it on. Still no row and no
    /// offer; an "off" from before is put aside, and with it on the button
    /// has its place with nothing coming in.
    func testTheDownloadsButtonIsFixedOn() throws {
        XCTAssertNil(SettingsIndex.item("downloads.button"))
        XCTAssertTrue(RetiredSettings.rows.contains("downloads.button"))
        XCTAssertTrue(RetiredSettings.fixed.contains { $0.key == "downloads.button" && $0.value as? Bool == true })
        XCTAssertFalse(RetiredSettings.keys.contains("downloads.button"))

        let name = "downloads-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        // Nothing stored, as it is for whoever updates: retiring it at off
        // cleared the key.
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: "downloads.button") as? Bool, true)
        XCTAssertNil(store.object(forKey: RetiredSettings.aside("downloads.button")))
        store.set(false, forKey: "downloads.button")
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: "downloads.button") as? Bool, true)
        XCTAssertEqual(store.object(forKey: RetiredSettings.aside("downloads.button")) as? Bool, false)

        let prefs = Preferences()
        let was = prefs.alwaysShowsDownloads
        defer { prefs.alwaysShowsDownloads = was }
        let fetches = Fetches()
        prefs.alwaysShowsDownloads = false
        XCTAssertFalse(FetchDoor.shows(fetches, prefs), "as it was: only while a file comes in")
        prefs.alwaysShowsDownloads = true
        XCTAssertTrue(FetchDoor.shows(fetches, prefs), "nothing coming in, and the button is there")
    }

    /// A tab asleep looks as it does awake: Dim sleeping tabs, fixed on in
    /// 0.1.7, is fixed off, and the "on" written then is turned off.
    func testSleepingTabsAreNotDimmed() throws {
        XCTAssertNil(SettingsIndex.item("tabs.sleep.dim"))
        XCTAssertTrue(RetiredSettings.fixed.contains { $0.key == "tabs.sleep.dim" && $0.value as? Bool == false })

        let name = "sleep-dim-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(true, forKey: "tabs.sleep.dim")
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: "tabs.sleep.dim") as? Bool, false)
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: "tabs.sleep.dim") as? Bool, false)
    }

    /// Your own style for a site is Boost, which has no switch (1 Dec 2026):
    /// fixed on, an "off" from before put aside, and pages wear their Boost.
    func testSiteStylesAreFixedOnForBoost() throws {
        XCTAssertNil(SettingsIndex.item("sites.styles"))
        XCTAssertTrue(RetiredSettings.rows.contains("sites.styles"))
        XCTAssertTrue(RetiredSettings.fixed.contains { $0.key == "sites.styles" && $0.value as? Bool == true })
        XCTAssertFalse(RetiredSettings.keys.contains("sites.styles"), "fixed, not put aside at its default")

        let name = "styles-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(false, forKey: "sites.styles")
        RetiredSettings.settle(store)
        XCTAssertEqual(store.object(forKey: "sites.styles") as? Bool, true)
        XCTAssertEqual(store.object(forKey: RetiredSettings.aside("sites.styles")) as? Bool, false)
    }

    /// Roomier tabs is retired at off: no row, nothing found, a stored "on"
    /// put aside, and a tab's row the one height. The code behind it stays.
    func testRoomierTabsIsRetiredAtTheOneHeight() throws {
        XCTAssertNil(SettingsIndex.item("sidebar.roomy"))
        XCTAssertTrue(SettingsIndex.find("roomier tabs").allSatisfy { $0.id != "sidebar.roomy" })
        XCTAssertFalse(RetiredSettings.fixed.contains { $0.key == "sidebar.roomy" })

        let name = "roomy-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        store.set(true, forKey: "sidebar.roomy")
        RetiredSettings.settle(store)
        XCTAssertNil(store.object(forKey: "sidebar.roomy"))
        XCTAssertEqual(store.object(forKey: RetiredSettings.aside("sidebar.roomy")) as? Bool, true)

        let prefs = Preferences()
        let was = (prefs.roomyTabs, prefs.defaultSidebar, prefs.sideIcons)
        defer { (prefs.roomyTabs, prefs.defaultSidebar, prefs.sideIcons) = was }
        (prefs.roomyTabs, prefs.defaultSidebar, prefs.sideIcons) = (false, true, false)
        XCTAssertEqual(prefs.defaultLayout.sideRow, 32)
        XCTAssertEqual(prefs.sideTitle, 13)
    }

    /// Hiding the column at the edge and asking which space are Lun's call,
    /// off: no row, nothing found, a stored "on" put aside.
    func testHidingAtTheEdgeAndAskingWhichSpaceAreOff() throws {
        let name = "edge-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        for key in ["sidebar.hides", "links.ask"] {
            XCTAssertNil(SettingsIndex.item(key), key)
            XCTAssertFalse(RetiredSettings.fixed.contains { $0.key == key }, key)
            store.set(true, forKey: key)
        }
        XCTAssertTrue(SettingsIndex.find("hide the column").allSatisfy { $0.id != "sidebar.hides" })
        XCTAssertTrue(SettingsIndex.find("which space").allSatisfy { $0.id != "links.ask" })
        RetiredSettings.settle(store)
        for key in ["sidebar.hides", "links.ask"] {
            XCTAssertNil(store.object(forKey: key), key)
            XCTAssertEqual(store.object(forKey: RetiredSettings.aside(key)) as? Bool, true, key)
            XCTAssertFalse(store.bool(forKey: key), "read as off: \(key)")
        }
    }

    /// Switches that came back: their row again, and the choice put aside
    /// when they were retired put back, once.
    func testReturnedSwitchesGetTheirChoiceBack() throws {
        for (key, wasFixed) in RetiredSettings.returned {
            XCTAssertFalse(RetiredSettings.keys.contains(key), key)
            XCTAssertFalse(RetiredSettings.fixed.contains { $0.key == key }, key)
            XCTAssertTrue(SettingsIndex.items.contains { $0.keys.contains(key) }, "\(key) has its row")

            let name = "returned-\(UUID().uuidString)"
            let store = try XCTUnwrap(UserDefaults(suiteName: name))
            defer { store.removePersistentDomain(forName: name) }
            // What was put aside: an "on" for one retired at its default,
            // an "off" for one fixed on, which wrote "on" over it.
            let chosen = !wasFixed
            store.set(chosen, forKey: RetiredSettings.aside(key))
            if wasFixed { store.set(true, forKey: key) }
            RetiredSettings.settle(store)
            XCTAssertEqual(store.object(forKey: key) as? Bool, chosen, key)
            XCTAssertNil(store.object(forKey: RetiredSettings.aside(key)), key)
            // Once: what is chosen on its row from then on stands.
            store.set(!chosen, forKey: key)
            RetiredSettings.settle(store)
            XCTAssertEqual(store.object(forKey: key) as? Bool, !chosen, key)

            // Nothing put aside: one fixed on is at its default again.
            let fresh = "returned-\(UUID().uuidString)"
            let other = try XCTUnwrap(UserDefaults(suiteName: fresh))
            defer { other.removePersistentDomain(forName: fresh) }
            if wasFixed { other.set(true, forKey: key) }
            RetiredSettings.settle(other)
            XCTAssertNil(other.object(forKey: key), key)
        }
    }

    func testEveryRetiredKeyBelongedToARetiredRow() {
        // A key of a row that is still drawn must never be put aside.
        let kept = Set(SettingsIndex.items.flatMap(\.keys))
        XCTAssertTrue(kept.isDisjoint(with: RetiredSettings.keys), "\(kept.intersection(RetiredSettings.keys))")
        let fixed = Set(RetiredSettings.fixed.map(\.key))
        XCTAssertTrue(kept.isDisjoint(with: fixed), "\(kept.intersection(fixed))")
        XCTAssertTrue(fixed.isDisjoint(with: RetiredSettings.keys), "fixed on and put aside at once")
    }

    func testNinePagesAndTheOldNamesStillOpenOne() {
        XCTAssertEqual(rail, [.general, .appearance, .tabs, .browsing, .privacy, .extensions, .developer, .keyboard, .about])
        XCTAssertEqual(rail, SettingsPanel.Page.allCases)
        // Where agents and Developer were: an address or a session that
        // names one of those opens it still, and there is one by name.
        XCTAssertEqual(SettingsPanel.Page.named("general"), .general)
        XCTAssertEqual(SettingsPanel.Page.named("about"), .about)
        XCTAssertEqual(SettingsPanel.Page.named("agents"), .developer)
        XCTAssertEqual(SettingsPanel.Page.named("developer"), .developer)
        XCTAssertEqual(SettingsPanel.Page.named("themes"), .appearance)
        XCTAssertEqual(SettingsPanel.Page.named("spaces"), .tabs)
        XCTAssertEqual(SettingsPanel.Page.named("passwords"), .privacy)
        XCTAssertEqual(SettingsPanel.Page.named("mouse"), .browsing)
        XCTAssertEqual(SettingsPanel.Page.named("keyboard"), .keyboard)
        XCTAssertEqual(SettingsPanel.Page.keyboard.title, "Shortcuts")
        XCTAssertNil(SettingsPanel.Page.named("ai"), "Lun has no AI page")
        for item in SettingsIndex.items { XCTAssertTrue(rail.contains(item.page), item.id) }
    }

    func testThemingIsAllOnAppearance() {
        for id in ["look", "window.glass", "space.colour", "tabs.layout", "address.shown", "bookmarks.bar"] {
            XCTAssertEqual(SettingsIndex.item(id)?.page, .appearance, id)
        }
    }

    /// Each page is its choices and its actions, all of them on the page:
    /// nothing behind More options, and no Developer line to open.
    func testEachPageIsAFewChoicesWithNothingBehindALine() throws {
        let rows: [SettingsPanel.Page: [String]] = Dictionary(uniqueKeysWithValues: rail.map { page in
            (page, SettingsIndex.groups(of: page).flatMap { SettingsIndex.items(in: $0.id) }.map(\.id))
        })
        XCTAssertEqual(rows[.general], ["general.default", "mail.webmail", "general.import", "general.exportSpaces",
                                        "icloud", "handoff", "downloads.folder"])
        // The six of the mockup, and App icon (0.1.11), whose one row opens
        // the picker. Hiding the column at the edge is Lun's call: off.
        XCTAssertEqual(Set(rows[.appearance] ?? []), ["space.colour", "look", "tabs.layout", "address.shown", "bookmarks.bar",
                                                       "window.glass", "app.icon"])
        // The six. Asking which space for links from other apps is Lun's
        // call: off.
        XCTAssertEqual(Set(rows[.tabs] ?? []), ["tabs.close.after", "newtab.floating", "spaces", "profiles", "spaces.links",
                                                 "pins.favorites"])
        // Links from other apps open in a small window came back (Zen has it).
        XCTAssertEqual(rows[.browsing], ["search.engine", "search.keywords", "links.little", "media.click", "launcher.on"])
        // Four choices and five actions, and filling in your contact
        // details, which can't be fixed on without macOS's question.
        XCTAssertEqual(Set(rows[.privacy] ?? []), ["shield", "privacy.cookieBanners", "passwords.save", "passwords.apple",
                                                    "passwords.open", "privacy.forget", "clear.history", "clear.cookies",
                                                    "clear.cache", "contacts.fill"])
        XCTAssertEqual(rows[.developer], ["agents", "devtools", "bench", "sites.scripts"])
        XCTAssertEqual(rows[.about], ["updates.version", "updates.auto", "about.notes", "about.feedback", "about.licences"])
        XCTAssertNil(SettingsIndex.item("arc.setup"))
    }

    /// Coding agents and Developer share a page: agents first and in its
    /// name, for whoever uses one and is no developer. The same one row,
    /// found by the same words.
    func testCodingAgentsComeFirstOnThePageTheyShareWithDeveloper() throws {
        XCTAssertEqual(SettingsIndex.groups(of: .developer).map(\.title), ["Coding agents", "Developer"])
        XCTAssertEqual(SettingsPanel.Page.developer.title, "Agents & Developer")
        let agents = try XCTUnwrap(SettingsIndex.item("agents"))
        XCTAssertEqual(agents.page, .developer)
        XCTAssertEqual(SettingsIndex.items(in: agents.group).map(\.id), ["agents"])
        for words in ["claude code", "codex", "mcp", "cursor", "claude desktop"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "agents" }, words)
        }
    }

    /// Where a text sends someone is a page there is: Settings' own texts,
    /// and what agents, their helper, their plugin and the README say.
    func testEveryPageATextNamesIsThere() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func files(_ folder: String, _ prefix: String) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)
                .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }
        }
        var texts = SettingsIndex.items.map { ($0.id, "\($0.detail) \($0.more ?? "")") }
        for path in try files("Sources/Search", "Agent") + files("Sources/LunAgent", "") + ["README.md", "plugins/lun/bin/lun-mcp"] {
            let lines = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8).components(separatedBy: "\n")
            texts += lines.filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.map { (path, $0) }
        }
        let pages = SettingsPanel.Page.allCases.map(\.title)
        var named = 0
        for (place, text) in texts {
            let own = text.replacingOccurrences(of: "System Settings › ", with: "")
            for said in own.components(separatedBy: "Settings › ").dropFirst() {
                named += 1
                XCTAssertTrue(pages.contains { said.hasPrefix($0) }, "\(place): Settings › \(said.prefix(40))")
                // And a heading named after it is on that page.
                let under = said.components(separatedBy: " › ").dropFirst().first ?? ""
                let headings = SettingsIndex.groups.filter { under.hasPrefix($0.title) }
                XCTAssertTrue(headings.isEmpty || headings.contains { said.hasPrefix($0.page.title) }, "\(place): Settings › \(said.prefix(60))")
            }
        }
        XCTAssertGreaterThan(named, 10, "the texts were read")
    }

    func testTheBookmarksBarIsOneChoiceOverTwoKeys() {
        let prefs = Preferences()
        let was = (prefs.defaultSidebar, prefs.bookmarksBar, prefs.bookmarksInSidebar)
        defer { prefs.defaultSidebar = was.0; prefs.bookmarksBar = was.1; prefs.bookmarksInSidebar = was.2 }
        prefs.defaultSidebar = true
        prefs.bookmarksPlace = .side
        XCTAssertTrue(prefs.bookmarksBar && prefs.bookmarksInSidebar)
        XCTAssertEqual(prefs.bookmarksPlace, .side)
        prefs.bookmarksPlace = .above
        XCTAssertTrue(prefs.bookmarksBar && !prefs.bookmarksInSidebar)
        prefs.bookmarksPlace = .off
        XCTAssertFalse(prefs.bookmarksBar)
        // Across the top there is no sidebar: a bar kept for it shows above.
        prefs.bookmarksPlace = .side
        prefs.defaultSidebar = false
        XCTAssertEqual(prefs.bookmarksPlace, .above)
        XCTAssertEqual(BookmarksPlace.choices(sidebar: false), [.off, .above])
        XCTAssertTrue(SettingsIndex.apply("bookmarks.bar", "off", to: prefs))
        XCTAssertEqual(SettingsIndex.values(prefs)["bookmarks.bar"] as? String, "off")
    }

    /// Close tabs you leave alone: Never, 12 hours, a day or a week. A
    /// month chosen before stays chosen, so no tab closes sooner for it.
    /// Tabs: Left, Right or Top. A column of icons only stays chosen, and
    /// drawn as it was, for whoever has it.
    func testTabsAreLeftRightOrTopAndIconsOnlyStays() {
        XCTAssertEqual(TabsLayout.offered(keeping: .left), [.left, .right, .top])
        XCTAssertEqual(TabsLayout.offered(keeping: .top), [.left, .right, .top])
        XCTAssertEqual(TabsLayout.offered(keeping: .icons), [.left, .right, .top, .icons])
    }

    func testCloseTabsKeepsAMonthForWhoeverChoseIt() {
        XCTAssertEqual(TabLife.offered(keeping: .never), [.never, .halfDay, .day, .week])
        XCTAssertEqual(TabLife.offered(keeping: .week), [.never, .halfDay, .day, .week])
        XCTAssertEqual(TabLife.offered(keeping: .month), [.never, .halfDay, .day, .week, .month])
    }

    /// Save and fill passwords: one switch over the two keys, on while
    /// either is, so nobody's saving or filling changes until it is moved.
    /// Touch ID is always asked first.
    func testSaveAndFillIsOneSwitchOverTwoKeys() {
        XCTAssertEqual(SettingsIndex.item("passwords.save")?.keys, ["passwords.save", "passwords.fill"])
        XCTAssertNil(SettingsIndex.item("passwords.fill"))
        XCTAssertNil(SettingsIndex.item("passwords.fill.prove"))
        XCTAssertTrue(RetiredSettings.fixed.contains { $0.key == "passwords.fill.prove" && $0.value as? Bool == true })
        let prefs = Preferences()
        let was = (prefs.savesPasswords, prefs.fillsPasswords)
        defer { (prefs.savesPasswords, prefs.fillsPasswords) = was }
        for (save, fill) in [(true, true), (true, false), (false, true), (false, false)] {
            (prefs.savesPasswords, prefs.fillsPasswords) = (save, fill)
            XCTAssertEqual(prefs.savesAndFillsPasswords, save || fill, "\(save) \(fill)")
            XCTAssertEqual(prefs.savesPasswords, save, "reading writes nothing")
        }
        prefs.savesAndFillsPasswords = true
        XCTAssertTrue(prefs.savesPasswords && prefs.fillsPasswords)
        prefs.savesAndFillsPasswords = false
        XCTAssertFalse(prefs.savesPasswords || prefs.fillsPasswords)
    }

    func testOldPageNamesStillWorkAsCommands() {
        let names = SettingsPanel.Page.allCases.flatMap { AddressCommand.page($0).aliases }
        for name in ["Themes Settings", "Passwords Settings", "Spaces & Pins Settings", "Keyboard & Mouse Settings", "Shortcuts Settings"] {
            XCTAssertTrue(names.contains(name), name)
        }
    }

    func testRowsLeft() {
        let drawn = SettingsIndex.items.filter { !$0.findOnly }
        print("ROWS drawn=\(drawn.count) developer=\(SettingsIndex.items(in: "developer").count)")
        for page in rail {
            let rows = SettingsIndex.groups(of: page).flatMap { SettingsIndex.items(in: $0.id) }
            print("ROWS \(page.rawValue) \(rows.count): \(rows.map(\.id).joined(separator: " "))")
        }
        // 41 since the cut of 1 Dec 2026, from 96: about thirty choices,
        // the actions beside them (Import…, Clear…, Your passwords and the
        // rest) and Developer's three. A row added takes
        // one of Lun's calls back, so it is counted here. 43 in 0.1.11: App
        // icon, one row that opens the icon picker, and Links from other apps
        // open in a small window (Zen's switch for the same thing), off unless
        // turned on. 44 with Run your own page scripts (from upstream's
        // #2019), off unless turned on, beside Developer's other switches.
        XCTAssertLessThanOrEqual(drawn.count, 44)
    }
}
