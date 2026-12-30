import AppKit
import SwiftUI
import XCTest
@testable import Search

/// ⌘D bookmarks the page and Duplicate Tab has no key, in a Lun opened for
/// the first time. One that ran before keeps each on the key it had, settled
/// once (ShortcutStore.settle), and ⇧⌘B is a second way to bookmark until
/// something else has it. The settling is in a suite of its own.
@MainActor
final class BookmarkKeyTests: XCTestCase {
    private let duplicate = "tabs.duplicate", add = "bookmarks.add", fold = "view.fold"
    private let commandD = KeyCombo("d"), shiftB = KeyCombo("b", shift: true)
    /// A key Lun has nothing on.
    private let free = KeyCombo("y", option: true)
    /// One for the whole class, emptied before each test: every name keeps a
    /// place in macOS's settings service.
    private let suite = "BookmarkKeyTests"
    private var before: UserDefaults!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        before = try XCTUnwrap(UserDefaults(suiteName: suite))
        before.removePersistentDomain(forName: suite)
        ShortcutStore.shared.resetAll()
    }

    override func tearDown() async throws {
        before.removePersistentDomain(forName: suite)
        ShortcutStore.shared.resetAll()
    }

    /// A change as Lun keeps it: a key, or none.
    private struct Entry: Codable { var key: KeyCombo? }

    /// The keys once this build has launched on settings that hold
    /// `changes`, made by a Lun from before it.
    private func launch(_ changes: [String: KeyCombo?] = [:], ranBefore: Bool = true, testing: Bool = false) throws -> ShortcutStore {
        if !changes.isEmpty {
            before.set(try JSONEncoder().encode(changes.mapValues { Entry(key: $0) }), forKey: "shortcuts")
        }
        ShortcutStore.settle(before, testing: testing, ranBefore: ranBefore)
        Store.settings.set(before.data(forKey: "shortcuts"), forKey: "shortcuts")
        return ShortcutStore()
    }

    // MARK: - the defaults

    func testTheDefaults() throws {
        XCTAssertEqual(try XCTUnwrap(Command.named(add)).defaultKey, commandD)
        XCTAssertNil(try XCTUnwrap(Command.named(duplicate)).defaultKey)
    }

    func testNoTwoCommandsShareADefaultKey() {
        let keyed = Command.all.filter { $0.baseKey != nil }
        let shared = Dictionary(grouping: keyed, by: { $0.baseKey! }).mapValues { $0.map(\.id) }.filter { $0.value.count > 1 }
        XCTAssertEqual(shared, [:])
        XCTAssertFalse(keyed.contains { $0.baseKey == shiftB }, "the second key is nobody's first")
    }

    // MARK: - settled once

    func testANewLunHasTheNewKeysAndWritesNone() throws {
        let store = try launch(ranBefore: false)
        XCTAssertEqual(store.key(for: add), commandD)
        XCTAssertNil(store.key(for: duplicate))
        XCTAssertFalse(store.anyChanged)
        XCTAssertNil(before.object(forKey: "shortcuts"))
        XCTAssertTrue(before.bool(forKey: ShortcutStore.settledKey))

        // Its second launch has a session and settings too.
        before.set(true, forKey: "welcomed")
        XCTAssertFalse(try launch().anyChanged)
    }

    func testATestWorldHasTheNewKeys() throws {
        XCTAssertFalse(try launch(testing: true).anyChanged)
    }

    func testALunFromBeforeKeepsItsKeys() throws {
        let store = try launch()
        XCTAssertEqual(store.key(for: duplicate), commandD)
        XCTAssertEqual(store.key(for: add), shiftB)
        XCTAssertNil(store.secondKey(for: add), "⇧⌘B is its first")
        XCTAssertNil(store.customCommand(on: commandD), "a page that uses the key still has it first")
        XCTAssertNil(store.customCommand(on: shiftB))
        XCTAssertFalse(store.isFreed(commandD))
        XCTAssertFalse(store.isFreed(shiftB))
        XCTAssertEqual(store.relabel("Add this page with ⌘D"), "Add this page with ⇧⌘B")
    }

    func testALunFromBeforeIsKnownByItsSettingsAlone() throws {
        for trace in SidebarDefault.traces {
            before.removePersistentDomain(forName: suite)
            before.set(true, forKey: trace)
            XCTAssertEqual(try launch(ranBefore: false).key(for: duplicate), commandD, trace)
        }
    }

    func testItIsSettledOnlyOnce() throws {
        XCTAssertTrue(try launch().anyChanged)
        // The new keys taken in Settings, and Lun opened again.
        before.removeObject(forKey: "shortcuts")
        XCTAssertFalse(try launch().anyChanged)
    }

    /// Lun's folder is looked in before anything is written: a second Lun
    /// on it stops there.
    func testNothingIsWrittenBeforeTheFolderIsLookedIn() {
        var settled: Bool?
        func ran() -> Bool {
            settled = before.bool(forKey: ShortcutStore.settledKey)
            return true
        }
        ShortcutStore.settle(before, testing: false, ranBefore: ran())
        XCTAssertEqual(settled, false)
        XCTAssertTrue(before.bool(forKey: ShortcutStore.settledKey))
    }

    // MARK: - with keys of your own from before

    func testDuplicateTabMovedKeepsItsKeyAndCommandDStaysThePages() throws {
        let store = try launch([duplicate: free])
        XCTAssertEqual(store.key(for: duplicate), free)
        XCTAssertEqual(store.key(for: add), shiftB)
        XCTAssertTrue(store.isFreed(commandD))
    }

    func testDuplicateTabClearedLeavesCommandDThePages() throws {
        let store = try launch([duplicate: nil])
        XCTAssertNil(store.key(for: duplicate))
        XCTAssertFalse(store.isChanged(duplicate), "none is its own now")
        XCTAssertEqual(store.key(for: add), shiftB)
        XCTAssertTrue(store.isFreed(commandD))
    }

    func testAddThisPageMovedOrClearedStaysSo() throws {
        for key in [free, nil] as [KeyCombo?] {
            before.removePersistentDomain(forName: suite)
            let store = try launch([add: key])
            XCTAssertEqual(store.key(for: add), key)
            XCTAssertEqual(store.key(for: duplicate), commandD)
            XCTAssertNil(store.secondKey(for: add))
            XCTAssertTrue(store.isFreed(shiftB), "the page's, as it was")
        }
    }

    func testCommandDGivenToAnotherCommandStaysThere() throws {
        // As Settings writes it, and written by hand with nothing said of
        // the command it was taken from.
        for changes in [[duplicate: nil, fold: commandD], [fold: commandD]] as [[String: KeyCombo?]] {
            before.removePersistentDomain(forName: suite)
            let store = try launch(changes)
            XCTAssertEqual(store.customCommand(on: commandD)?.id, fold)
            XCTAssertNil(store.key(for: duplicate))
            XCTAssertEqual(store.key(for: add), shiftB)
        }
    }

    func testShiftCommandBGivenToAnotherCommandStaysThere() throws {
        let store = try launch([add: nil, fold: shiftB])
        XCTAssertEqual(store.customCommand(on: shiftB)?.id, fold)
        XCTAssertNil(store.key(for: add))
        XCTAssertEqual(store.key(for: duplicate), commandD)
    }

    func testCommandDGivenToAddThisPageAlreadyIsTheNewWay() throws {
        let store = try launch([duplicate: nil, add: commandD])
        XCTAssertFalse(store.anyChanged)
        XCTAssertEqual(store.secondKey(for: add), shiftB)
    }

    // MARK: - to the new way, and back

    func testAddThisPageResetOrGivenCommandDIsTheNewWay() throws {
        var store = try launch()
        store.reset(add)
        XCTAssertFalse(store.anyChanged, "Duplicate Tab gave ⌘D up with it")
        XCTAssertEqual(store.key(for: add), commandD)

        store = try launch()
        XCTAssertEqual(store.owner(of: commandD, except: add)?.id, duplicate)
        store.assign(commandD, to: add)
        XCTAssertFalse(store.anyChanged)

        store = try launch()
        store.resetAll()
        XCTAssertEqual(store.key(for: add), commandD)
        XCTAssertNil(store.key(for: duplicate))
    }

    func testDuplicateTabResetHasNoKeyAndLeavesTheOther() throws {
        let store = try launch()
        store.reset(duplicate)
        XCTAssertNil(store.key(for: duplicate))
        XCTAssertEqual(store.key(for: add), shiftB)
        XCTAssertTrue(store.isFreed(commandD))
    }

    func testCommandDGivenBackToDuplicateTab() {
        let store = ShortcutStore()
        store.assign(commandD, to: duplicate)
        XCTAssertEqual(store.key(for: duplicate), commandD)
        XCTAssertNil(store.key(for: add))
        XCTAssertNil(store.customCommand(on: commandD), "a page that uses it has it first, as before")
        XCTAssertFalse(store.isFreed(commandD))
        XCTAssertFalse(store.has(add, shiftB), "a command with no key has none")
        XCTAssertTrue(store.isFreed(shiftB))
    }

    // MARK: - ⇧⌘B, the second key

    func testTheSecondKeyGoesWhenItIsGivenAway() {
        let store = ShortcutStore()
        XCTAssertTrue(store.has(add, commandD))
        XCTAssertTrue(store.has(add, shiftB))
        XCTAssertFalse(store.isFreed(shiftB))

        store.assign(shiftB, to: fold)
        XCTAssertEqual(store.customCommand(on: shiftB)?.id, fold)
        XCTAssertFalse(store.has(add, shiftB))
        XCTAssertEqual(store.key(for: add), commandD, "its own key stays")

        store.reset(fold)
        XCTAssertTrue(store.has(add, shiftB), "and it is back once nothing has it")
    }

    func testTheSecondKeyGoesWithAKeyOfYourOwnOrNone() {
        let store = ShortcutStore()
        store.assign(free, to: add)
        XCTAssertFalse(store.has(add, shiftB))
        XCTAssertTrue(store.isFreed(shiftB))
        XCTAssertTrue(store.isFreed(commandD))
        store.clear(add)
        XCTAssertTrue(store.isFreed(shiftB))
        store.reset(add)
        XCTAssertTrue(store.has(add, shiftB))
        XCTAssertFalse(store.anyChanged)
    }

    /// An extension's manifest doesn't get it by asking; you can give it.
    func testTheSecondKeyIsAnExtensionsOnlyWhenYouGiveItAway() {
        let store = ShortcutStore()
        XCTAssertTrue(store.keepsFromExtensions(shiftB))
        store.assign(shiftB, to: "ext:bookmark-key:save")
        XCTAssertFalse(store.keepsFromExtensions(shiftB))
        XCTAssertFalse(store.has(add, shiftB))
        XCTAssertEqual(store.key(for: add), commandD)
    }

    func testAPageThatTakesEitherKeyGivesItUpOnTheSecondPress() {
        XCTAssertEqual(PressAgain.command(for: commandD)?.id, add)
        XCTAssertEqual(PressAgain.command(for: shiftB)?.id, add)
        ShortcutStore.shared.assign(shiftB, to: fold)
        XCTAssertEqual(PressAgain.command(for: shiftB)?.id, fold)
    }

    // MARK: - a settings file

    private func file(_ version: Int, _ shortcuts: [String: Any]) throws -> Data {
        let top: [String: Any] = ["format": SettingsFile.format, "version": version,
                                  "settings": [String: Any](), "shortcuts": shortcuts]
        return try PropertyListSerialization.data(fromPropertyList: top, format: .xml, options: 0)
    }

    /// A file says only which keys were changed, so one from an older Lun
    /// means the keys that Lun had.
    func testAFileFromAnOlderLunBringsItsKeys() throws {
        let prefs = Preferences()
        let store = ShortcutStore()
        let old = try file(1, [:])
        let reading = try XCTUnwrap(SettingsFile.read(old, against: prefs, shortcuts: store))
        XCTAssertEqual(reading.shortcutCount, 2)
        reading.apply()
        XCTAssertEqual(store.key(for: duplicate), commandD)
        XCTAssertEqual(store.key(for: add), shiftB)
        XCTAssertEqual(try XCTUnwrap(SettingsFile.read(old, against: prefs, shortcuts: store)).shortcutCount, 0)
    }

    func testAFileFromAnOlderLunWithCommandDTheBookmarksIsTheNewWay() throws {
        let store = ShortcutStore()
        let combo: [String: Any] = ["key": "d", "command": true, "shift": false, "option": false, "control": false]
        let old = try file(1, [duplicate: [String: Any](), add: ["key": combo]])
        XCTAssertEqual(try XCTUnwrap(SettingsFile.read(old, against: Preferences(), shortcuts: store)).shortcutCount, 0)
    }

    func testAFileFromThisLunMeansTheNewKeys() throws {
        let store = try launch()
        let new = try file(SettingsFile.version, [:])
        let reading = try XCTUnwrap(SettingsFile.read(new, against: Preferences(), shortcuts: store))
        XCTAssertEqual(reading.shortcutCount, 2)
        reading.apply()
        XCTAssertFalse(store.anyChanged)
        XCTAssertEqual(store.key(for: add), commandD)
    }

    // MARK: - in a window

    func testCommandDInAWindow() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let place = try XCTUnwrap(URL(string: "about:blank#bookmark-key"))
        browser.tabs[0].restore(url: place, title: "Page")
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        window.orderBack(nil)
        // Said rather than shown on the button's card.
        let hidden = browser.prefs.hidesBookmarksDoor
        browser.prefs.hidesBookmarksDoor = true
        func forget() {
            if let kept = browser.bookmarks.bookmark(for: place) { browser.bookmarks.remove(kept.id) }
        }
        defer {
            forget()
            browser.prefs.hidesBookmarksDoor = hidden
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
        }
        let id = ObjectIdentifier(browser)
        for _ in 0..<50 where ContentView.keyHooks[id] == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        let take = try XCTUnwrap(ContentView.keyHooks[id])
        func press(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent? {
            // Not on the page, which would have the key first.
            window.makeFirstResponder(nil)
            return take(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
        }
        let count = browser.tabs.count

        XCTAssertNil(try press("d", 2, .command))
        XCTAssertTrue(browser.bookmarks.contains(place), "⌘D keeps the page")
        XCTAssertEqual(browser.tabs.count, count, "and copies no tab")
        forget()
        XCTAssertNil(try press("b", 11, [.command, .shift]))
        XCTAssertTrue(browser.bookmarks.contains(place), "⇧⌘B does too")
        forget()

        // As a Lun from before has them.
        ShortcutStore.shared.assign(commandD, to: duplicate)
        ShortcutStore.shared.assign(shiftB, to: add)
        XCTAssertNil(try press("b", 11, [.command, .shift]))
        XCTAssertTrue(browser.bookmarks.contains(place))
        forget()
        XCTAssertNil(try press("d", 2, .command))
        XCTAssertEqual(browser.tabs.count, count + 1, "⌘D is Duplicate Tab's there")
        XCTAssertFalse(browser.bookmarks.contains(place))
    }
}
