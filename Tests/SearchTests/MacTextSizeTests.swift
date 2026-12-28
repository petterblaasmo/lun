import XCTest
@testable import Search

/// The Mac's own text size (MacTextSize.swift): the words macOS has for it,
/// whose word counts, and the column's taller rows following it. Nothing
/// here reads this Mac's setting: a test world never does.
@MainActor
final class MacTextSizeTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - the words

    func testTheDictionarysWords() {
        let words: [(String, MacTextSize)] = [
            ("XXXS", .xxxSmall), ("XXS", .xxSmall), ("XS", .xSmall), ("S", .small),
            // 13 points: what macOS counts as its default, and what a tab's
            // title is set in already.
            ("M", .standard), ("DEFAULT", .standard),
            ("L", .large), ("XL", .xLarge), ("XXL", .xxLarge), ("XXXL", .xxxLarge),
            ("AX1", .accessibility1), ("AX2", .accessibility2), ("AX3", .accessibility3),
            ("AX4", .accessibility4), ("AX5", .accessibility5),
        ]
        for (word, size) in words { XCTAssertEqual(MacTextSize(word: word), size, word) }
        XCTAssertEqual(Set(words.map { $0.1 }), Set(MacTextSize.allCases), "every size has its word")
    }

    /// The words an app is told are another ladder: their L is the default,
    /// a step under the dictionary's.
    func testTheWordsAnAppIsTold() {
        let words: [(String, MacTextSize)] = [
            ("XS", .xxSmall), ("S", .xSmall), ("M", .small), ("L", .standard),
            ("XL", .large), ("XXL", .xLarge), ("XXXL", .xxLarge),
            ("AccessibilityM", .accessibility1), ("AccessibilityL", .accessibility2), ("AccessibilityXL", .accessibility3),
            ("AccessibilityXXL", .accessibility4), ("AccessibilityXXXL", .accessibility5),
        ]
        for (word, size) in words { XCTAssertEqual(MacTextSize(word: "UICTContentSizeCategory" + word), size, word) }
        XCTAssertEqual(MacTextSize(word: "AccessibilityM"), .accessibility1, "without its beginning")
        XCTAssertFalse(MacTextSize(word: "UICTContentSizeCategoryL")?.isLarger ?? true)
        XCTAssertTrue(MacTextSize(word: "L")?.isLarger ?? false)
    }

    func testAnyCaseAndNothingMadeUp() {
        XCTAssertEqual(MacTextSize(word: "ax1"), .accessibility1)
        XCTAssertEqual(MacTextSize(word: "Default"), .standard)
        XCTAssertEqual(MacTextSize(word: " xl\n"), .xLarge)
        XCTAssertEqual(MacTextSize(word: "uictcontentsizecategoryxl"), .large)
        XCTAssertEqual(MacTextSize(word: "ACCESSIBILITYXL"), .accessibility3)
        for word in ["", "UseGlobal", "Custom", "3.0", "Huge", "AX6", "UICTContentSizeCategory",
                     "UICTContentSizeCategoryAX1", "_UICTContentSizeCategoryUnspecified", "Accessibility"] {
            XCTAssertNil(MacTextSize(word: word), word)
        }
    }

    func testTheOrder() {
        XCTAssertEqual(MacTextSize.allCases, MacTextSize.allCases.sorted())
        XCTAssertLessThan(MacTextSize.small, .standard)
        XCTAssertLessThan(MacTextSize.xxxLarge, .accessibility1)
        XCTAssertEqual(MacTextSize.allCases.filter(\.isLarger).first, .large, "from the first size past the default")
        XCTAssertFalse(MacTextSize.standard.isLarger)
        XCTAssertFalse(MacTextSize.xxxSmall.isLarger)
    }

    // MARK: - whose word counts

    func testAnEntryForLunComesBeforeEveryApps() {
        let app = "com.example.lun"
        func read(_ sizes: [String: Any]?, told: String? = nil) -> MacTextSize { .read(kept: sizes, app: app, told: told) }

        XCTAssertEqual(read(["global": "XL"]), .xLarge)
        XCTAssertEqual(read(["global": "XL", app: "S"]), .small, "smaller for this app alone")
        XCTAssertEqual(read(["global": "DEFAULT", app: "AX2"]), .accessibility2)
        // Not sizes of their own: what every app has.
        for word in ["UseGlobal", "Custom", "Huge"] {
            XCTAssertEqual(read(["global": "XXL", app: word]), .xxLarge, word)
        }
        XCTAssertEqual(read(["global": "XL", "com.apple.mail": "AX5", "version": "3.0"]), .xLarge, "another app's is its own")
    }

    /// NSApplication's word stays at the default in an app macOS doesn't
    /// list, so it never speaks over what the dictionary says.
    func testWhatTheAppIsToldCountsOnlyWhereNothingElseSays() {
        let told = "UICTContentSizeCategoryXXL"
        XCTAssertEqual(MacTextSize.read(kept: ["global": "AX3"], app: nil, told: "UICTContentSizeCategoryL"), .accessibility3)
        XCTAssertEqual(MacTextSize.read(kept: ["global": "DEFAULT"], app: nil, told: told), .standard)
        XCTAssertEqual(MacTextSize.read(kept: nil, app: nil, told: told), .xLarge)
        XCTAssertEqual(MacTextSize.read(kept: ["com.apple.mail": "AX5"], app: nil, told: told), .xLarge)
    }

    func testAnythingUnknownIsTheDefault() {
        XCTAssertEqual(MacTextSize.read(kept: nil, app: nil, told: nil), .standard)
        XCTAssertEqual(MacTextSize.read(kept: [:], app: "com.example.lun", told: nil), .standard)
        XCTAssertEqual(MacTextSize.read(kept: ["global": 5], app: nil, told: nil), .standard, "no word at all")
        XCTAssertEqual(MacTextSize.read(kept: ["global": "Huge"], app: nil, told: "Huge"), .standard)
    }

    // MARK: - the column's rows

    func testTheRowsFollowIt() {
        XCTAssertEqual(MacTextSize.now, .standard, "never this Mac's own in a test world")
        let prefs = Shared.prefs
        (prefs.defaultSidebar, prefs.sideIcons) = (true, false)
        XCTAssertFalse(prefs.roomyTabs)

        let steps: [(MacTextSize, CGFloat, CGFloat)] = [
            (.large, 40, 14), (.accessibility5, 40, 14), (.standard, 32, 13), (.xLarge, 40, 14), (.small, 32, 13),
        ]
        for (size, row, title) in steps {
            MacTextSize.testSize = size
            prefs.takeTextSize()
            XCTAssertEqual(prefs.roomyTabs, size.isLarger, "\(size)")
            XCTAssertEqual(prefs.defaultLayout.sideRow, row, "\(size)")
            XCTAssertEqual(prefs.sideTitle, title, "\(size)")
        }
        // At launch too, not only as it changes.
        MacTextSize.testSize = .xxLarge
        XCTAssertTrue(Preferences().roomyTabs)
        MacTextSize.testSize = nil
        XCTAssertFalse(Preferences().roomyTabs)
    }

    func testTheSameSizeAgainSetsNothing() {
        let prefs = Shared.prefs
        var sets = 0
        let watching = prefs.objectWillChange.sink { sets += 1 }
        defer { watching.cancel() }
        prefs.takeTextSize()
        XCTAssertEqual(sets, 0, "Lun coming to the front redraws nothing")
        MacTextSize.testSize = .large
        prefs.takeTextSize()
        XCTAssertEqual(sets, 1)
        // One larger size to another: the rows are as tall as they get.
        MacTextSize.testSize = .accessibility1
        prefs.takeTextSize()
        XCTAssertEqual(sets, 1)
    }

    /// No choice of Lun's: nothing is kept, and what the switch kept before
    /// it went is neither read nor put back.
    func testNothingIsKeptAndAnOldChoiceChangesNothing() {
        let key = "sidebar.roomy", aside = RetiredSettings.aside("sidebar.roomy")
        defer { [key, aside].forEach(Store.settings.removeObject) }
        let prefs = Shared.prefs
        MacTextSize.testSize = .xLarge
        prefs.takeTextSize()
        XCTAssertTrue(prefs.roomyTabs)
        XCTAssertNil(Store.settings.object(forKey: key))

        MacTextSize.testSize = nil
        prefs.takeTextSize()
        Store.settings.set(true, forKey: key)
        Store.settings.set(true, forKey: aside)
        prefs.reread()
        XCTAssertFalse(prefs.roomyTabs)
        XCTAssertFalse(Preferences().roomyTabs)
        XCTAssertFalse(RetiredSettings.returned.contains { $0.key == key })
    }

    // MARK: - Settings

    /// No switch: the find field says whose setting it is, by the words
    /// someone who can't read the rows would type.
    func testSettingsSaysWhereItIsSet() throws {
        for words in ["text size", "larger text", "bigger", "accessibility", "roomier tabs", "font"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "note.textSize" }, words)
        }
        let note = try XCTUnwrap(SettingsIndex.item("note.textSize"))
        XCTAssertEqual(note.kind, .note)
        XCTAssertTrue(note.findOnly, "no row on the page")
        XCTAssertEqual(note.page, .appearance)
        XCTAssertNil(SettingsIndex.item("sidebar.roomy"))
    }
}
