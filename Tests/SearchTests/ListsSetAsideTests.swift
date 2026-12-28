import AppKit
import XCTest
@testable import Search

/// profiles.json, windows.json, boosts.json and hidden.json that don't
/// read: set aside, never written over (#1401). Each was read as empty, and
/// the next save took what it held with it.
@MainActor
final class ListsSetAsideTests: XCTestCase {
    private let files = FileManager.default

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        sweep()
    }

    override func tearDown() async throws {
        sweep()
        try await super.tearDown()
    }

    /// None of the four, nor anything set aside from them, and nothing
    /// remembered of one that couldn't be.
    private func sweep() {
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Store.folder.path)
        Disk.drain()
        for name in (try? files.contentsOfDirectory(atPath: Store.folder.path)) ?? []
        where ["profiles", "windows", "boosts", "hidden"].contains(where: { name.hasPrefix($0 + ".") }) {
            try? files.removeItem(at: Store.file(name))
        }
        Store.holdNothing()
    }

    /// `text` as one of the files, cut off as a write that stopped halfway
    /// leaves it.
    @discardableResult
    private func damage(_ name: String, _ text: String) throws -> Data {
        let bad = Data(text.utf8)
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        try bad.write(to: Store.file(name))
        return bad
    }

    /// What was set aside from `name`.
    private func aside(_ name: String, in folder: URL = Store.folder) throws -> [Data] {
        let prefix = name.replacingOccurrences(of: ".json", with: ".unreadable-")
        return try files.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            .map { try Data(contentsOf: folder.appendingPathComponent($0)) }
    }

    /// `work` with a folder that takes no rename, as it is while the file
    /// is first read; it takes writes again after, so that only Lun's own
    /// guard is left to keep the file: the next save puts it aside first.
    private func whileLocked(_ work: () -> Void) throws {
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: Store.folder.path)
        work()
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Store.folder.path)
    }

    // MARK: - profiles.json

    private let cutProfiles = #"[{"id":"00000000-0000-0000-0000-0000000000A1","name":"Personal","home":"00000000-0000-0000-0000-000000000001"},{"id":"11111111-2222-3333-4444-555555555555","name":"Work","#

    func testDamagedProfilesAreSetAsideBeforeASaveWritesOver() throws {
        let bad = try damage("profiles.json", cutProfiles)
        XCTAssertEqual(Profiles.read(), [.personal])

        let made = Profiles.shared.add(named: "New")
        XCTAssertEqual(try aside("profiles.json"), [bad])
        XCTAssertEqual(Profiles.read().map(\.name), ["Personal", "New"], "the change is saved as a new list")
        // Back to Personal alone, which is no file at all.
        Profiles.shared.delete(made.id)
        XCTAssertFalse(files.fileExists(atPath: Store.file("profiles.json").path))
        XCTAssertEqual(try aside("profiles.json"), [bad])
    }

    func testProfilesThatCantBeSetAsideAreNeitherWrittenOverNorRemoved() throws {
        let bad = try damage("profiles.json", cutProfiles)
        try whileLocked { XCTAssertEqual(Profiles.read(), [.personal]) }
        let made = Profiles.shared.add(named: "New")
        XCTAssertEqual(try aside("profiles.json"), [bad], "written over")
        XCTAssertEqual(Profiles.read().map(\.name), ["Personal", "New"])
        Profiles.shared.delete(made.id)

        // Held, and back to Personal alone, which is no file at all.
        sweep()
        let other = Profiles.shared.add(named: "Other")
        try? files.removeItem(at: Backups.own.folder)
        try damage("profiles.json", cutProfiles)
        try whileLocked { XCTAssertEqual(Profiles.read(), [.personal]) }
        Profiles.shared.delete(other.id)
        XCTAssertEqual(try aside("profiles.json"), [bad], "removed")
    }

    func testNoProfilesAnEmptyFileAndAReadableOneReadAsBefore() throws {
        XCTAssertEqual(Profiles.read(), [.personal])
        for text in ["", "[]"] {
            try damage("profiles.json", text)
            XCTAssertEqual(Profiles.read(), [.personal], text)
        }
        let work = Profile(id: UUID(), name: "Work", home: UUID())
        try JSONEncoder().encode([work, .personal]).write(to: Store.file("profiles.json"))
        XCTAssertEqual(Profiles.read(), [work, .personal])
        XCTAssertEqual(try aside("profiles.json"), [])
    }

    /// With the list of profiles gone, what each held is left alone: its
    /// spaces, its tabs, its history and bookmarks, and nothing is down to
    /// be erased. With the list put back, it is all there.
    func testLosingTheListErasesNothingOfAProfile() throws {
        let work = Profile(id: UUID(), name: "Work", home: UUID())
        let space = Space(id: work.home, name: "Work", colour: 0, sharesSignIns: true, profile: work.id)
        Spaces.write([Space.first(), space])
        let row = Session.Shape(tabs: [Session.Entry(url: "https://work.example/", title: "Work", pin: nil, name: nil, home: nil)], active: 0)
        Session.write(now: true, space: space.id, row)
        let kept = ["history-\(work.id.uuidString).json", "bookmarks-\(work.id.uuidString).json"]
        for name in kept { try Data("[]".utf8).write(to: Store.file(name)) }
        defer { for name in kept { try? files.removeItem(at: Store.file(name)) } }
        let erasing = Store.settings.stringArray(forKey: "spaces.erasing") ?? []
        let whole = try JSONEncoder().encode([Profile.personal, work])
        try damage("profiles.json", String(decoding: whole.dropLast(20), as: UTF8.self))

        // A run without it: the spaces read, one added to Personal, every
        // one the settings can change written.
        XCTAssertEqual(Profiles.read(), [.personal])
        Spaces.write(Spaces.read(profile: Profile.personalID) + [Space(id: UUID(), name: "Other", colour: 0)], profile: Profile.personalID)
        let made = Profiles.shared.add(named: "New")
        Profiles.shared.delete(made.id)
        Spaces.sweep()
        Disk.drain()
        XCTAssertTrue(Spaces.read().contains { $0.id == space.id && $0.profile == work.id })
        XCTAssertEqual(Session.read(space: space.id).tabs.map(\.url), ["https://work.example/"])
        for name in kept { XCTAssertTrue(files.fileExists(atPath: Store.file(name).path), name) }
        XCTAssertFalse((Store.settings.stringArray(forKey: "spaces.erasing") ?? []).filter { !erasing.contains($0) }
            .contains { $0 == work.id.uuidString || $0 == space.id.uuidString })

        // Put back by hand.
        try whole.write(to: Store.file("profiles.json"))
        XCTAssertEqual(Profiles.read(), [.personal, work])
        XCTAssertEqual(Spaces.read(profile: work.id).map(\.id), [space.id])
    }

    // MARK: - windows.json

    private let cutWindows = #"[{"id":"00000000-0000-0000-0000-00000000000A","rows":{}},{"id":"00000000-0000-0000-0000-00000000000B","rows":{"00000000-0000-0000-0000-000000000001":{"tabs":[{"url":"https://second.example/""#

    /// A window as the first of a launch, off every screen and never shown.
    private func window() -> Browser {
        let browser = Browser(record: nil)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        Browsers.register(browser)
        return browser
    }

    private func close(_ browser: Browser) {
        let window = browser.window
        Browsers.discard(browser)
        browser.closeAll()
        browser.window = nil
        window?.close()
    }

    func testDamagedWindowsAreSetAsideBeforeASaveWritesOver() throws {
        let bad = try damage("windows.json", cutWindows)
        let browser = window()
        defer { close(browser) }
        XCTAssertEqual(try aside("windows.json"), [bad], "at launch, before anything is saved")
        Browsers.save(now: true)
        XCTAssertEqual(try aside("windows.json"), [bad])
        XCTAssertTrue(Browsers.read().contains { $0.id == browser.record.id }, "the windows open are saved as a new list")
    }

    func testWindowsThatCantBeSetAsideAreSoBeforeTheNextSave() throws {
        let browser = window()
        defer { close(browser) }
        Disk.drain()
        // No copy of it to go back to (BackupsTests has that).
        try? files.removeItem(at: Backups.own.folder)
        let bad = try damage("windows.json", cutWindows)
        try whileLocked {
            XCTAssertTrue(Browsers.read().isEmpty)
            Browsers.save(now: true)
            Browsers.startFresh()
        }
        XCTAssertEqual(try? Data(contentsOf: Store.file("windows.json")), bad)
        Browsers.save(now: true)
        XCTAssertEqual(try aside("windows.json"), [bad])
        XCTAssertTrue(Browsers.read().contains { $0.id == browser.record.id })
    }

    func testNoWindowsAnEmptyFileAndAnOlderOneReadAsBefore() throws {
        XCTAssertTrue(Browsers.read().isEmpty)
        for text in ["", "[]"] {
            try damage("windows.json", text)
            XCTAssertTrue(Browsers.read().isEmpty, text)
        }
        // A line from before windows had a merge, a fold or a sidebar of
        // their own, and one that is missing everything.
        try damage("windows.json", #"[{"id":"00000000-0000-0000-0000-00000000000A","space":"00000000-0000-0000-0000-000000000001","rows":{}},{}]"#)
        XCTAssertEqual(Browsers.read().count, 2)
        XCTAssertEqual(try aside("windows.json"), [])
    }

    // MARK: - boosts.json

    private let cutBoosts = #"{"example.com":{"css":"a { color: red }","dark":tr"#

    func testDamagedBoostsAreSetAsideBeforeASaveWritesOver() throws {
        let file = Store.file("boosts.json"), legacy = Store.file("boosts.legacy.json")
        let bad = try damage("boosts.json", cutBoosts)
        // CSS from before Boost, long since taken over or taken away.
        try JSONEncoder().encode(["old.example": "p {}"]).write(to: legacy)

        let styles = SiteStyles(file: file, legacy: legacy)
        XCTAssertEqual(styles.hosts, [])
        XCTAssertEqual(try aside("boosts.json"), [bad])
        XCTAssertEqual(SiteStyles(file: file, legacy: legacy).hosts, [], "styles.json is not read again at the next launch")

        styles.set("b {}", on: "new.example")
        styles.writeNow()
        XCTAssertEqual(SiteStyles(file: file).hosts, ["new.example"])
        XCTAssertEqual(try aside("boosts.json"), [bad])
    }

    func testBoostsThatCantBeSetAsideAreSoBeforeTheNextSave() throws {
        let bad = try damage("boosts.json", cutBoosts)
        var styles: SiteStyles?
        try whileLocked { styles = SiteStyles(file: Store.file("boosts.json")) }
        styles?.set("b {}", on: "new.example")
        styles?.writeNow()
        XCTAssertEqual(try aside("boosts.json"), [bad])
        XCTAssertEqual(SiteStyles(file: Store.file("boosts.json")).hosts, ["new.example"])
    }

    func testNoBoostsAnEmptyFileAndAnOlderOneReadAsBefore() throws {
        let file = Store.file("boosts.json")
        XCTAssertEqual(SiteStyles(file: file).hosts, [])
        for text in ["", "{}"] {
            try damage("boosts.json", text)
            XCTAssertEqual(SiteStyles(file: file).hosts, [], text)
        }
        // CSS by site, as a Search from before Boost kept it.
        try damage("boosts.json", #"{"example.com":"p { color: red }"}"#)
        XCTAssertEqual(SiteStyles(file: file).written(on: "example.com"), "p { color: red }")
        XCTAssertEqual(try aside("boosts.json"), [])
    }

    // MARK: - hidden.json

    private let cutHidden = ##"{"example.com":[{"selector":"#banner","label":"Banner","date":0},{"sel"##

    private func hide(_ curtain: Curtain) {
        curtain.hide(Veil(selector: "#new", label: "New", note: nil, date: Date()), on: "new.example")
        // Written a moment after the change.
        let written = expectation(description: "hidden.json")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { written.fulfill() }
        wait(for: [written], timeout: 5)
    }

    func testDamagedHiddenElementsAreSetAsideBeforeASaveWritesOver() throws {
        let bad = try damage("hidden.json", cutHidden)
        let curtain = Curtain()
        XCTAssertTrue(curtain.byHost.isEmpty)
        hide(curtain)
        XCTAssertEqual(try aside("hidden.json"), [bad])
        XCTAssertEqual(Curtain().byHost.keys.sorted(), ["new.example"])
    }

    func testHiddenElementsThatCantBeSetAsideAreSoBeforeTheNextSave() throws {
        let bad = try damage("hidden.json", cutHidden)
        var curtain: Curtain?
        try whileLocked { curtain = Curtain() }
        if let curtain { hide(curtain) }
        XCTAssertEqual(try aside("hidden.json"), [bad])
        XCTAssertEqual(Curtain().byHost.keys.sorted(), ["new.example"])
    }

    func testNoHiddenElementsAnEmptyFileAndAnOlderOneReadAsBefore() throws {
        XCTAssertTrue(Curtain().byHost.isEmpty)
        for text in ["", "{}"] {
            try damage("hidden.json", text)
            XCTAssertTrue(Curtain().byHost.isEmpty, text)
        }
        // From before an element was checked, or could be moved.
        try damage("hidden.json", ##"{"example.com":[{"selector":"#banner","label":"Banner","date":0}]}"##)
        XCTAssertEqual(Curtain().veils(on: "example.com").map(\.selector), ["#banner"])
        XCTAssertEqual(try aside("hidden.json"), [])
    }
}
