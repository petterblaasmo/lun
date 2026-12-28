import AppKit
import XCTest
@testable import Search

/// Lun's actions in Shortcuts and Spotlight (LunIntents.swift): which spaces
/// they offer, where words go, what waits for a window, and which tabs a
/// shortcut may be given. The actions themselves are run in a hidden app by
/// Tests/app_intents.py.
@MainActor
final class LunIntentsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    private var made: [Browser] = []

    override func tearDown() async throws {
        for browser in made {
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.window = nil
            if !browser.isPrivate {
                Session.write(now: true, space: browser.spaceID, Session.Shape(tabs: [], active: 0))
            }
        }
        made = []
    }

    private func window(privately: Bool = false) -> Browser {
        let browser = Browser(record: WindowRecord(), privately: privately)
        browser.welcoming = false
        made.append(browser)
        return browser
    }

    private func add(_ address: String, _ title: String, to browser: Browser, shy: Bool = false) throws {
        let tab = shy ? Tab(shy: true) : Tab()
        tab.restore(url: try XCTUnwrap(URL(string: address)), title: title)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
    }

    // MARK: - spaces

    private func row(_ name: String, _ profile: String, _ symbol: String = "briefcase") -> LinkChooser.Row {
        LinkChooser.Row(space: UUID(), name: name, symbol: symbol, tint: nil, profile: profile, digit: nil)
    }

    func testEverySpaceIsOfferedInItsOrder() {
        let rows = [row("Personal", "Personal", "house"), row("Work", "Personal")]
        let offered = SpaceEntity.offered(rows, on: true)
        XCTAssertEqual(offered.map(\.id), rows.map(\.space))
        XCTAssertEqual(offered.map(\.name), ["Personal", "Work"])
        XCTAssertEqual(offered.map(\.symbol), ["house", "briefcase"])
        XCTAssertEqual(offered.map(\.profile), [nil, nil], "one profile goes without saying")
    }

    func testAProfileIsNamedOnceThereAreMore() {
        let offered = SpaceEntity.offered([row("Home", "Personal"), row("Home", "Studio")], on: true)
        XCTAssertEqual(offered.map(\.profile), ["Personal", "Studio"])
    }

    func testNoSpaceIsOfferedWhileSpacesAreOff() {
        XCTAssertEqual(SpaceEntity.offered([row("Personal", "Personal")], on: false), [])
    }

    func testASpaceFromAShortcutsOwnWords() {
        let spaces = SpaceEntity.offered([row("Work", "A"), row("Homework", "A"), row("Reading", "A")], on: true)
        func named(_ words: String) -> [String] { SpaceEntity.named(words, among: spaces).map(\.name) }
        XCTAssertEqual(named("work"), ["Work"], "the one called that, not every one with it in its name")
        XCTAssertEqual(named(" Reading\n"), ["Reading"])
        XCTAssertEqual(named("home"), ["Homework"])
        XCTAssertEqual(named(""), ["Work", "Homework", "Reading"])
        XCTAssertEqual(named("Garden"), [])
    }

    // MARK: - words

    func testWordsGoWhereTheAddressFieldSendsThem() {
        let browser = window()
        XCTAssertNil(LunIntents.place(for: nil, in: browser))
        XCTAssertNil(LunIntents.place(for: " \n", in: browser))
        XCTAssertEqual(LunIntents.place(for: "lun.example/one\n", in: browser)?.host(), "lun.example")
        XCTAssertEqual(LunIntents.place(for: "https://lun.example/a?b=c", in: browser)?.absoluteString, "https://lun.example/a?b=c")
        XCTAssertEqual(LunIntents.place(for: "cats and dogs", in: browser), browser.searchURL(for: "cats and dogs"))
        XCTAssertEqual(LunIntents.place(for: "search://settings", in: browser).flatMap(InternalPage.init(url:))?.kind, .settings)
        // Words a shortcut was handed by something else are never run in a page.
        XCTAssertNotEqual(LunIntents.place(for: "javascript:alert(1)", in: browser)?.scheme, "javascript")
    }

    // MARK: - waiting

    func testAnActionWaitsForWhatIsNotThereYet() async {
        var looks = 0
        let there = await LunIntents.wait(until: { looks += 1; return looks == 4 }, looks: 10, every: .milliseconds(1))
        XCTAssertTrue(there)
        XCTAssertEqual(looks, 4)
    }

    func testAnActionGivesUpInTheEnd() async {
        let there = await LunIntents.wait(until: { false }, looks: 3, every: .milliseconds(1))
        XCTAssertFalse(there)
    }

    func testNothingIsToldToMacOSFromATest() {
        XCTAssertFalse(LunIntents.told)
    }

    // MARK: - the tabs a shortcut is given

    func testATabFoundIsNeverAPrivateOne() throws {
        let browser = window()
        try add("https://one.example/cats", "Cats", to: browser)
        try add("https://two.example/cats", "Secret cats", to: browser, shy: true)
        try add("https://three.example/dogs", "Dogs", to: browser)
        XCTAssertEqual(FoundTab.matching("cats", in: browser).map(\.title), ["Cats"])
        XCTAssertEqual(Set(FoundTab.matching("", in: browser).map(\.title)), ["Cats", "Dogs"])
        XCTAssertEqual(FoundTab.matching("birds", in: browser).count, 0)
    }

    func testAPrivateWindowHasNoTabsToGive() throws {
        let browser = window(privately: true)
        try add("https://one.example/cats", "Cats", to: browser, shy: true)
        XCTAssertEqual(FoundTab.matching("", in: browser).count, 0)
    }

    func testAnAddressIsGivenWithoutItsPassword() throws {
        let url = try XCTUnwrap(URL(string: "https://ola:hemmelig@one.example/a?b=c"))
        XCTAssertEqual(FoundTab.open(url)?.absoluteString, "https://one.example/a?b=c")
    }

    // MARK: - the build

    /// macOS reads the actions from what scripts/app-intents.sh writes: a
    /// release without it has none, and a dev build with it puts its own
    /// beside the real Lun's.
    func testOnlyARealBuildPutsItsActionsInShortcuts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        let step = try XCTUnwrap(build.range(of: """
        if [ "$DEV" != 1 ] || [ "${SEARCH_INTENTS:-}" = 1 ]; then
          scripts/app-intents.sh "$APP" "$BINARY" "$ARCH" "$MINIMUM" "$APPID"
        fi
        """))
        let signing = try XCTUnwrap(build.range(of: #"--sign "$IDENTITY" "$APP""#))
        XCTAssertLessThan(step.lowerBound, signing.lowerBound, "what is put in after signing breaks the signature")
    }
}
