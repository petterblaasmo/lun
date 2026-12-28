import AppKit
import XCTest
@testable import Search

/// File › Bring Back a Space (BringBackSpace.swift): what is kept of a space
/// before it is deleted, for how long, and that all of it comes back.
/// Dates and folders are given, never waited for.
@MainActor
final class BringBackSpaceTests: XCTestCase {
    private let files = FileManager.default
    /// A folder of its own, for what needs no window.
    private var home: URL!
    private var backups: Backups { Backups(home: home) }
    private var windows: [Browser] = []

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        home = files.temporaryDirectory.appendingPathComponent("deleted-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        Shared.prefs.usesSpaces = true
    }

    override func tearDown() async throws {
        for browser in windows.reversed() {
            let window = browser.window
            Browsers.discard(browser)
            browser.closeAll()
            browser.window = nil
            window?.close()
        }
        windows = []
        for kept in PutAwayGroups.shared.all { _ = PutAwayGroups.shared.take(kept.id) }
        Pins.adopt([:], in: [], shared: [], profile: Profile.personalID)
        // Its home deleted, the profile has another (deleteSpace).
        Profiles.shared.rehome(Profile.personalID, to: Space.firstID)
        try? files.removeItem(at: home)
        Disk.drain()
        try await super.tearDown()
    }

    // MARK: - a space with something of everything in it

    private let work = Space(id: UUID(), name: "Work", colour: 3, icon: "book", sharesSignIns: true)
    private let mail = UUID(), notes = UUID(), plans = UUID(), left = UUID(), right = UUID(), shared = UUID()
    private let outer = UUID(), inner = UUID(), pair = UUID()
    private let trip = UUID(), days = UUID()

    private func tab(_ name: String, pin: UUID? = nil, group: UUID? = nil, twin: UUID? = nil) -> Session.Entry {
        var entry = Session.Entry(url: "https://\(name).example/", title: name)
        entry.groupID = group
        entry.twinID = twin
        if let pin {
            entry.pin = "P"
            entry.pinID = pin
            entry.home = entry.url
        }
        return entry
    }

    private func pin(_ name: String, _ id: UUID, folder: UUID? = nil, pair: UUID? = nil) -> PinDef {
        PinDef(id: id, letter: "P", home: "https://\(name).example/", title: name, listed: folder == nil && pair == nil ? nil : true,
               folder: folder, pair: pair, titled: true)
    }

    private var pins: [PinDef] {
        [pin("mail", mail), pin("notes", notes, folder: outer), pin("plans", plans, folder: inner),
         pin("left", left, pair: pair), pin("right", right, pair: pair)]
    }

    private var folders: [PinFolder] {
        [PinFolder(id: outer, name: "Papers", collapsed: true, pinsAbove: nil), PinFolder(id: inner, name: "Drafts", parent: outer, pinsAbove: [notes])]
    }

    /// The first window's row: its pins, one every space shows, two loose
    /// tabs, two side by side in a group inside another.
    private var row: Session.Shape {
        Session.Shape(tabs: [tab("everywhere", pin: shared), tab("mail", pin: mail), tab("notes", pin: notes), tab("plans", pin: plans),
                             tab("left", pin: left), tab("right", pin: right),
                             tab("one"), tab("two"), tab("east", group: days), tab("west", group: days)],
                      active: 7,
                      groups: [TabGroup(id: trip, name: "Trip", collapsed: false), TabGroup(id: days, name: "Days", collapsed: false, colour: 2, parent: trip)],
                      splits: [Session.Split(tabs: [8, 9], sizes: [0.3, 0.7], focused: 9)])
    }

    /// Another window's of the same space: the same pins, and tabs of its own.
    private var second: Session.Shape {
        Session.Shape(tabs: [tab("everywhere", pin: shared), tab("mail", pin: mail), tab("three"), tab("four")], active: 2,
                      splits: [Session.Split(tabs: [2, 3], sizes: [0.5, 0.5])])
    }

    private func names(_ row: Session.Shape) -> [String] { row.tabs.map(\.title) }

    private func deletedSpace(_ space: Space? = nil, tabs: [Session.Entry]? = nil) -> DeletedSpace {
        DeletedSpace(space: space ?? work, pins: [], folders: [], row: Session.Shape(tabs: tabs ?? [tab("one")], active: 0))
    }

    private func put(_ data: Data, _ path: String) throws {
        let file = home.appendingPathComponent(path)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }

    private func count(_ folder: String) -> Int {
        ((try? files.contentsOfDirectory(atPath: home.appendingPathComponent("Backups/\(folder)").path)) ?? []).count
    }

    // MARK: - the rows of several windows

    func testTheRowsOfSeveralWindowsAreOne() {
        let one = DeletedSpace.joined([row, second], pins: pins)
        XCTAssertEqual(names(one), ["mail", "notes", "plans", "left", "right", "one", "two", "east", "west", "three", "four"],
                       "each pin once, none that every space shows, and every tab")
        XCTAssertEqual(one.tabs[one.active].title, "two", "the first window's tab in front")
        XCTAssertEqual(one.splits.map { $0.tabs.map { one.tabs[$0].title } }, [["east", "west"], ["three", "four"]])
        XCTAssertEqual(one.splits.first?.sizes, [0.3, 0.7])
        XCTAssertEqual(one.splits.first?.focused.map { one.tabs[$0].title }, "west")
        XCTAssertEqual(one.groups?.map(\.name), ["Trip", "Days"], "the group around a group too")
    }

    /// With every window listing the same tabs (Twins), each is there once,
    /// and a tab still open in a small window isn't gone.
    func testATabEveryWindowListsComesBackOnce() {
        let same = UUID(), little = UUID()
        var away = tab("small"), closed = tab("was small")
        away.lifted = little
        closed.lifted = UUID()
        let rows = [Session.Shape(tabs: [tab("a", twin: same), away, closed], active: 0), Session.Shape(tabs: [tab("a", twin: same), tab("b", twin: UUID())], active: 1)]
        XCTAssertEqual(names(DeletedSpace.joined(rows, pins: []) { $0 == little }), ["a", "was small", "b"])
    }

    // MARK: - kept and read

    func testASpaceKeptIsReadAsItWas() throws {
        let now = Date()
        let made = DeletedSpace(space: work, pins: pins, folders: folders, row: DeletedSpace.joined([row, second], pins: pins),
                                away: [PutAwayGroups.Kept(id: trip, name: "Later", space: work.id, at: now, shape: Session.Shape(tabs: [tab("later")], active: 0))],
                                route: .custom(ProxySettingsValue(mode: .socks5, host: "proxy.example", port: "1080")))
        XCTAssertTrue(backups.keep(made, bySync: false, now: now))
        let kept = try XCTUnwrap(backups.deletedSpaces(now: now).first)
        XCTAssertEqual(kept.name, "Work")
        XCTAssertEqual(kept.profile, Profile.personalID)
        XCTAssertFalse(kept.bySync)
        XCTAssertEqual(kept.at.timeIntervalSince(now), 0, accuracy: 0.002)
        let read = try XCTUnwrap(DeletedSpace.read(kept.file))
        XCTAssertEqual(read.space, work)
        XCTAssertEqual(read.pins, pins)
        XCTAssertEqual(read.folders, folders)
        XCTAssertEqual(names(read.row), names(made.row))
        XCTAssertEqual(read.row.active, made.row.active)
        XCTAssertEqual(read.row.groups, made.row.groups)
        XCTAssertEqual(read.row.splits.map(\.tabs), made.row.splits.map(\.tabs))
        XCTAssertEqual(read.away.map(\.name), ["Later"])
        XCTAssertEqual(read.route, made.route)
        backups.drop(kept)
        XCTAssertEqual(backups.deletedSpaces(now: now), [], "brought back, it is off the list")
        XCTAssertEqual(count("deleted"), 0)
    }

    /// The file as the first version with it writes it, and with keys from a
    /// newer one: read by every version after.
    func testAFileAsFirstWrittenIsRead() throws {
        let id = UUID(), pin = UUID(), group = UUID()
        let text = """
        {"space":{"id":"\(id.uuidString)","name":"Home","colour":2,"icon":"house","sharesSignIns":false,"newer":1},
         "pins":[{"id":"\(pin.uuidString)","letter":"M","home":"https://mail.example/","title":"Mail"}],
         "folders":[{"id":"\(UUID().uuidString)","name":"Papers","collapsed":true}],
         "row":{"tabs":[{"url":"https://one.example/","title":"One","muted":false,"groupID":"\(group.uuidString)"}],"active":0,
                "groups":[{"id":"\(group.uuidString)","name":"Trip","collapsed":false}],"splits":[]},
         "away":[],"newer":{"a":1}}
        """
        let at = Date()
        try put(Data(text.utf8), "Backups/removed/\(id.uuidString).\(Int(at.timeIntervalSince1970 * 1000)).json")
        let kept = try XCTUnwrap(backups.deletedSpaces(now: at).first)
        XCTAssertTrue(kept.bySync)
        let read = try XCTUnwrap(DeletedSpace.read(kept.file))
        XCTAssertEqual(read.space.name, "Home")
        XCTAssertEqual(read.space.sharesSignIns, false)
        XCTAssertEqual(read.pins.map(\.id), [pin])
        XCTAssertEqual(read.folders.map(\.name), ["Papers"])
        XCTAssertEqual(names(read.row), ["One"])
        XCTAssertEqual(read.row.groups?.map(\.id), [group])
    }

    /// A half-written file, an empty one and one with nothing in it aren't
    /// offered, and take none of the others with them.
    func testWhatDoesNotReadIsNotListed() throws {
        let now = Date()
        XCTAssertTrue(backups.keep(deletedSpace(), bySync: false, now: now))
        let whole = try Data(contentsOf: XCTUnwrap(backups.deletedSpaces(now: now).first).file)
        let stamp = Int(now.timeIntervalSince1970 * 1000)
        try put(whole.prefix(whole.count / 2), "Backups/deleted/\(UUID().uuidString).\(stamp).json")
        try put(Data(), "Backups/deleted/\(UUID().uuidString).\(stamp).json")
        try put(JSONEncoder().encode(deletedSpace(tabs: [])), "Backups/deleted/\(UUID().uuidString).\(stamp).json")
        try put(Data("[]".utf8), "Backups/removed/\(UUID().uuidString).\(stamp).json")
        XCTAssertEqual(backups.deletedSpaces(now: now).map(\.name), ["Work"])
    }

    /// One tab, pin or group that doesn't read takes nothing else with it,
    /// and the splits stay with their own tabs.
    func testOnePartThatDoesNotReadLosesOnlyItself() throws {
        let made = DeletedSpace(space: work, pins: pins, folders: folders, row: row)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
        var space = try XCTUnwrap(json["space"] as? [String: Any])
        space["grain"] = ["a grain of a newer kind"]
        json["space"] = space
        var held = try XCTUnwrap(json["row"] as? [String: Any])
        var tabs = try XCTUnwrap(held["tabs"] as? [[String: Any]])
        tabs[6] = ["title": "no address"]
        held["tabs"] = tabs
        held["groups"] = (held["groups"] as? [Any] ?? []) + ["not a group"]
        json["row"] = held
        json["pins"] = (json["pins"] as? [Any] ?? []) + [["letter": "X"]]
        let read = try JSONDecoder().decode(DeletedSpace.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(read.space.id, work.id)
        XCTAssertEqual(read.space.name, "Work")
        XCTAssertEqual(read.space.sharesSignIns, true)
        XCTAssertEqual(read.pins, pins)
        XCTAssertEqual(read.row.tabs.count, 10)
        XCTAssertEqual(read.row.tabs[6].url, "about:blank")
        XCTAssertEqual(read.row.splits.map { $0.tabs.map { read.row.tabs[$0].title } }, [["east", "west"]])
        XCTAssertEqual(read.row.groups?.map(\.name), ["Trip", "Days"])
        XCTAssertFalse(read.isEmpty)
    }

    // MARK: - for how long

    func testOneDeletedHereIsKeptAWeek() {
        let at = Date(timeIntervalSince1970: 1_798_000_000)
        XCTAssertTrue(backups.keep(deletedSpace(), bySync: false, now: at))
        let before = at + Backups.week - 60, after = at + Backups.week + 60
        backups.prune(now: before)
        XCTAssertEqual(backups.deletedSpaces(now: before).count, 1)
        XCTAssertEqual(backups.deletedSpaces(now: after).count, 0, "not offered, though the file is there yet")
        XCTAssertEqual(count("deleted"), 1)
        backups.prune(now: after)
        XCTAssertEqual(count("deleted"), 0)
    }

    func testOneDeletedOnAnotherMacIsKeptThirtyDaysAndThirtyOfThem() {
        let at = Date(timeIntervalSince1970: 1_798_000_000)
        for index in 0...Backups.most {
            var space = work
            space.id = UUID()
            space.name = "\(index)"
            XCTAssertTrue(backups.keep(deletedSpace(space), bySync: true, now: at + Double(index)))
        }
        let listed = backups.deletedSpaces(now: at + 60)
        XCTAssertEqual(listed.map(\.name), (1...Backups.most).reversed().map(String.init), "the last first, and the oldest gone")
        XCTAssertEqual(count("removed"), Backups.most)
        XCTAssertEqual(backups.deletedSpaces(now: at + Backups.month - 60).count, Backups.most)
        backups.prune(now: at + Backups.month + 60)
        XCTAssertEqual(count("removed"), 0)
    }

    // MARK: - as it comes back

    func testItComesBackUnderNewIDsWithEverythingWhereItWas() throws {
        let deleted = Date(timeIntervalSince1970: 1_798_000_000), now = deleted + 3 * 24 * 60 * 60
        var had = DeletedSpace(space: work, pins: pins, folders: folders, row: DeletedSpace.joined([row, second], pins: pins))
        had.row.tabs[5].touched = deleted - 60
        had.row.tabs[5].letGo = deleted - 30
        had.row.tabs[5].twinID = UUID()
        had.away = [PutAwayGroups.Kept(id: trip, name: "Later", space: work.id, at: deleted, shape: Session.Shape(tabs: [tab("later")], active: 0))]
        let back = had.renewed(deleted: deleted, now: now)

        XCTAssertNotEqual(back.space.id, work.id)
        var space = back.space
        space.id = work.id
        XCTAssertEqual(space, work, "its name, icon, look and sign-in choice")
        // Neither sync can take any of it for what was deleted.
        let old = Set(pins.map(\.id) + folders.map(\.id) + pins.compactMap(\.pair))
        XCTAssertTrue(old.isDisjoint(with: back.pins.map(\.id) + back.folders.map(\.id) + back.pins.compactMap(\.pair)))
        XCTAssertEqual(back.pins.map(\.title), pins.map(\.title))
        let folder = Dictionary(uniqueKeysWithValues: back.folders.map { ($0.id, $0.name) })
        XCTAssertEqual(back.pins.map { $0.folder.flatMap { folder[$0] } }, [nil, "Papers", "Drafts", nil, nil])
        XCTAssertEqual(back.folders.map { $0.parent.flatMap { folder[$0] } }, [nil, "Papers"])
        XCTAssertEqual(back.folders.map(\.collapsed), [true, false])
        XCTAssertEqual(back.folders[1].pinsAbove, [back.pins[1].id])
        XCTAssertNotNil(back.pins[3].pair)
        XCTAssertEqual(back.pins[3].pair, back.pins[4].pair)
        // Each pin's own tab, and the loose ones as they were.
        XCTAssertEqual(back.row.tabs.prefix(5).compactMap(\.pinID), back.pins.map(\.id))
        XCTAssertEqual(names(back.row), names(had.row))
        XCTAssertEqual(back.row.groups, had.row.groups)
        XCTAssertEqual(back.row.splits.map(\.tabs), had.row.splits.map(\.tabs))
        XCTAssertNil(back.row.tabs[5].twinID)
        XCTAssertEqual(back.away.map(\.space), [back.space.id])
        // A minute unused when it went is a minute unused now.
        XCTAssertEqual(back.row.tabs[5].touched, now - 60)
        XCTAssertEqual(back.row.tabs[5].letGo, now - 30)
    }

    // MARK: - through the app

    private func open(_ browser: Browser) -> Browser {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        Browsers.register(browser)
        windows.append(browser)
        return browser
    }

    /// Work beside the first space, with all that is above in it: the first
    /// window on it, and another with a row of its own.
    private func fill(_ space: Space) -> (first: Browser, other: Browser) {
        Spaces.write([Space.first(), space])
        Pins.adopt([space.id: pins], in: [space.id], shared: [pin("everywhere", shared)], profile: Profile.personalID)
        // As a folder of a folder stands first: above its pins.
        PinFolders.set(space.id, folders.map { PinFolder(id: $0.id, name: $0.name, parent: $0.parent, collapsed: $0.collapsed) }, from: nil)
        Session.write(now: true, space: space.id, row)
        let first = open(Browser(record: nil))
        first.switchSpace(to: space.id)
        var record = WindowRecord(space: space.id)
        record.rows[space.id.uuidString] = second
        return (first, open(Browser(record: record)))
    }

    /// By their addresses: a tab in front has started loading, and its title
    /// is its page's from then on.
    private func sites(_ urls: [URL?]) -> [String] { urls.compactMap { $0?.host()?.replacingOccurrences(of: ".example", with: "") } }
    private func sites(_ browser: Browser) -> [String] { sites(browser.tabs.map { $0.pending ?? $0.address }) }
    private func sites(_ row: Session.Shape) -> [String] { sites(row.tabs.map { URL(string: $0.url) }) }

    func testADeletedSpaceComesBackWhole() throws {
        let (first, other) = fill(work)
        XCTAssertEqual(first.spaceID, work.id)
        XCTAssertEqual(other.spaceID, work.id)
        let hidden = open(Browser(record: WindowRecord(space: work.id), privately: true))
        hidden.tabs.last?.restore(url: URL(string: "https://secret.example/")!, title: "Secret")
        PutAwayGroups.shared.add(PutAwayGroups.Kept(id: UUID(), name: "Later", space: work.id, at: Date(), shape: Session.Shape(tabs: [tab("later")], active: 0)))

        first.deleteSpace(work.id)
        XCTAssertFalse(Spaces.read().contains { $0.id == work.id })
        XCTAssertTrue(Pins.defs(work.id).isEmpty)
        XCTAssertFalse(files.fileExists(atPath: Store.file("session-\(work.id.uuidString).json").path))
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        XCTAssertEqual(Backups.own.deletedSpaces().count, 1)
        XCTAssertFalse(kept.bySync)
        let had = try XCTUnwrap(DeletedSpace.read(kept.file))
        // The row as the window had it: pins as their folders draw them, then
        // the groups, then the loose tabs.
        XCTAssertEqual(sites(had.row), ["mail", "plans", "notes", "left", "right", "east", "west", "one", "two", "three", "four"])
        XCTAssertEqual(had.row.groups?.map(\.name), ["Trip", "Days"], "the group around a group too")
        XCTAssertFalse(try String(contentsOf: kept.file, encoding: .utf8).lowercased().contains("secret"), "nothing of a private window")

        first.bringBackSpace(kept)
        let back = try XCTUnwrap(first.spaces.last)
        XCTAssertEqual(first.spaces.count, 2)
        XCTAssertEqual([back.name, back.icon], ["Work", "book"])
        XCTAssertEqual(back.colour, 3)
        XCTAssertNotEqual(back.id, work.id)
        XCTAssertEqual(first.spaceID, back.id, "gone to")
        XCTAssertEqual(Spaces.read(), first.spaces)
        XCTAssertEqual(sites(first).filter { $0 != "everywhere" }, sites(had.row))
        XCTAssertEqual(sites([first.active.flatMap { $0.pending ?? $0.address }]), ["two"], "the tab that was in front")
        XCTAssertEqual(first.tabGroups.map(\.name), ["Trip", "Days"])
        let grouped = first.tabs.filter { $0.groupID != nil }
        XCTAssertEqual(grouped.map(\.title), ["east", "west"])
        let split = try XCTUnwrap(first.splits.first { $0.tabs == grouped.map(\.id) })
        XCTAssertEqual(split.fraction, 0.3, accuracy: 0.001)
        XCTAssertEqual(Pins.defs(back.id).map(\.title), ["mail", "plans", "notes", "left", "right"])
        XCTAssertEqual(PinFolders.folders(back.id).map(\.name), ["Papers", "Drafts"])
        XCTAssertEqual(PutAwayGroups.shared.kept(in: back.id).map(\.name), ["Later"])
        XCTAssertEqual(Backups.own.deletedSpaces(), [], "off the list")
        XCTAssertEqual(other.spaces, first.spaces, "the other window has it too")

        // Nothing more comes of choosing it again, in a menu not redrawn yet.
        first.bringBackSpace(kept)
        XCTAssertEqual(first.spaces.count, 2)
    }

    /// The first space keeps its id's file, emptied rather than removed.
    func testTheFirstSpaceComesBackToo() throws {
        let other = Space(id: UUID(), name: "Other", colour: 0, sharesSignIns: true)
        Spaces.write([Space.first(), other])
        Session.write(now: true, space: Space.firstID, Session.Shape(tabs: [tab("one"), tab("two")], active: 1))
        let browser = open(Browser(record: nil))
        browser.switchSpace(to: Space.firstID)
        browser.deleteSpace(Space.firstID)
        XCTAssertTrue(Session.read(space: Space.firstID).tabs.isEmpty)
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        browser.bringBackSpace(kept)
        let back = try XCTUnwrap(browser.spaces.last)
        XCTAssertEqual(browser.spaces.map(\.name), ["Other", "Personal"])
        XCTAssertNotEqual(back.id, Space.firstID)
        XCTAssertEqual(back.icon, "house", "the icon it showed, though it never had one of its own")
        XCTAssertEqual(back.sharesSignIns, true)
        XCTAssertEqual(sites(browser), ["one", "two"])
        XCTAssertEqual(sites(Session.read(space: back.id)), ["one", "two"])
    }

    /// In a window that isn't the first, whose rows are in windows.json.
    func testItComesBackInAnotherWindowAndIsSavedThere() throws {
        let (_, other) = fill(work)
        other.deleteSpace(work.id)
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        other.bringBackSpace(kept)
        let back = try XCTUnwrap(other.spaces.last)
        XCTAssertEqual(other.spaceID, back.id)
        XCTAssertTrue(Set(sites(other)).isSuperset(of: ["one", "four"]))
        Disk.drain()
        let saved = try XCTUnwrap(Browsers.read().compactMap { $0.rows[back.id.uuidString] }.first)
        XCTAssertTrue(Set(sites(saved)).isSuperset(of: ["one", "four"]))
        XCTAssertEqual(Backups.own.deletedSpaces(), [])
    }

    func testASpaceWithNothingInItIsNotKept() throws {
        let empty = Space(id: UUID(), name: "Empty", colour: 0, sharesSignIns: true)
        Spaces.write([Space.first(), empty])
        let browser = open(Browser(record: nil))
        XCTAssertNil(DeletedSpace.of(empty, asked: browser))
        browser.switchSpace(to: empty.id)
        browser.deleteSpace(empty.id)
        XCTAssertEqual(Backups.own.deletedSpaces(), [])
    }

    /// With no room for the copy it is brought back from, a space stays, and
    /// all that is in it.
    func testASpaceThatCantBeKeptIsNotDeleted() async throws {
        let (first, other) = fill(work)
        // The question before it asks what would be kept, and the pins are
        // written in the row's order with it.
        XCTAssertNotNil(DeletedSpace.of(work, asked: first))
        let before = (first.spaces, sites(first), Pins.defs(work.id).map(\.id), PinFolders.folders(work.id).map(\.id))
        try files.createDirectory(at: Backups.own.folder, withIntermediateDirectories: true)
        for name in ["deleted", "removed"] {
            // A file where the folder should be: nothing can be made in it.
            try? files.removeItem(at: Backups.own.folder.appendingPathComponent(name))
            try Data().write(to: Backups.own.folder.appendingPathComponent(name))
        }
        defer { for name in ["deleted", "removed"] { try? files.removeItem(at: Backups.own.folder.appendingPathComponent(name)) } }
        first.deleteSpace(work.id)
        XCTAssertEqual(first.spaceID, work.id)
        XCTAssertEqual(first.spaces, before.0)
        XCTAssertEqual(other.spaces, before.0)
        XCTAssertEqual(sites(first), before.1)
        XCTAssertEqual(Pins.defs(work.id).map(\.id), before.2)
        XCTAssertEqual(PinFolders.folders(work.id).map(\.id), before.3)
        XCTAssertTrue(Spaces.read().contains { $0.id == work.id })
        // Said when what was said before it has been up long enough to read
        // (SaidLines.least).
        for _ in 0..<100 where first.announcement?.contains("wasn't deleted") != true { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(first.announcement?.contains("wasn't deleted"), true)
    }

    /// One deleted on another Mac goes with no room for its copy too, which
    /// is written once there is some.
    func testTheCopyOfASpaceAnotherMacDeletedWaitsForRoom() throws {
        try deletedElsewhereWithNoRoom { _ in }
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        XCTAssertEqual(kept.name, "Work")
        XCTAssertTrue(kept.bySync)
        XCTAssertTrue(sites(try XCTUnwrap(DeletedSpace.read(kept.file)).row).contains("one"))
        XCTAssertNil(Disk.unsaved())
    }

    func testACopyThatWaitsForRoomGoesWithTheHistory() throws {
        try deletedElsewhereWithNoRoom { $0.clearHistory() }
        XCTAssertEqual(Backups.own.deletedSpaces(), [])
    }

    private func deletedElsewhereWithNoRoom(_ meanwhile: (Browser) -> Void) throws {
        let (first, _) = fill(work)
        let removed = Backups.own.folder.appendingPathComponent("removed")
        try files.createDirectory(at: Backups.own.folder, withIntermediateDirectories: true)
        try? files.removeItem(at: removed)
        try Data().write(to: removed)
        first.deleteSpace(work.id, bySync: true)
        XCTAssertFalse(first.spaces.contains { $0.id == work.id })
        Disk.drain()
        XCTAssertEqual(Backups.own.deletedSpaces(), [])
        meanwhile(first)
        try files.removeItem(at: removed)
        Disk.drain()
    }

    /// Another profile's isn't this window's to bring back, and with Spaces
    /// off there is nowhere to see it.
    func testItIsOnlyBroughtBackWhereItBelongs() throws {
        let browser = open(Browser(record: nil))
        let profile = UUID(), elsewhere = Space(id: UUID(), name: "Elsewhere", colour: 0, sharesSignIns: true, profile: profile)
        XCTAssertTrue(Backups.own.keep(deletedSpace(elsewhere), bySync: false))
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: false))
        let count = browser.spaces.count
        for kept in Backups.own.deletedSpaces() where kept.profile != browser.profileID { browser.bringBackSpace(kept) }
        XCTAssertEqual(browser.spaces.count, count)
        Shared.prefs.usesSpaces = false
        for kept in Backups.own.deletedSpaces() { browser.bringBackSpace(kept) }
        XCTAssertEqual(browser.spaces.count, count)
        XCTAssertEqual(Backups.own.deletedSpaces().count, 2)
    }

    // MARK: - deleted on another Mac

    /// iCloud's, with a window of the profile open and with none.
    func testASpaceAnotherMacDeletedInICloudIsKept() throws {
        let side = MacSide()
        _ = fill(work)
        side.adopt(spaces: [Space.first()], removing: true)
        XCTAssertFalse(Spaces.read().contains { $0.id == work.id })
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        XCTAssertTrue(kept.bySync)
        XCTAssertEqual(try sites(XCTUnwrap(DeletedSpace.read(kept.file)).row).count, 11, "both windows' tabs")
    }

    func testASpaceAnotherMacDeletedWithNoWindowOpenIsKept() throws {
        Spaces.write([Space.first(), work])
        Session.write(now: true, space: work.id, row)
        Pins.adopt([work.id: pins], in: [work.id], shared: [], profile: Profile.personalID)
        MacSide().adopt(spaces: [Space.first()], removing: true)
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        XCTAssertTrue(kept.bySync)
        let had = try XCTUnwrap(DeletedSpace.read(kept.file))
        XCTAssertEqual(had.pins, pins)
        XCTAssertEqual(had.row.tabs.count, 9)
    }

    /// The first space goes as any other where Personal's home is another:
    /// its tabs and pins were left behind, in no space and not kept.
    func testTheFirstSpaceAnotherMacDeletedIsKept() throws {
        Spaces.write([Space.first(), work])
        Profiles.shared.rehome(Profile.personalID, to: work.id)
        Session.write(now: true, space: Space.firstID, row)
        Pins.adopt([Space.firstID: pins], in: [Space.firstID], shared: [], profile: Profile.personalID)
        MacSide().adopt(spaces: [work], removing: true)
        XCTAssertEqual(Spaces.read().map(\.id), [work.id])
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        XCTAssertTrue(kept.bySync)
        let had = try XCTUnwrap(DeletedSpace.read(kept.file))
        XCTAssertEqual(had.pins, pins)
        XCTAssertEqual(had.row.tabs.count, 9)
        XCTAssertTrue(Session.read(space: Space.firstID).tabs.isEmpty, "none of them left in its file")
        XCTAssertTrue(Pins.defs(Space.firstID).isEmpty)
    }

    /// This Mac's only space deleted on another one, and one made there in
    /// the list: it goes as any does, and the home is the one that came. A
    /// window doesn't delete the only space it has, so the home was left at
    /// a space that was gone; Lun made the first anew, and sent it with no
    /// pins over the one the other Macs had.
    func testTheOnlySpaceHereGivesWayToTheOneThatCame() throws {
        for open in [false, true] {
            let only = Space(id: UUID(), name: "Only", colour: 3, sharesSignIns: true)
            Pins.adopt([only.id: pins], in: [only.id], shared: [], profile: Profile.personalID)
            Spaces.write([only])
            Profiles.shared.rehome(Profile.personalID, to: only.id)
            Session.write(now: true, space: only.id, Session.Shape(tabs: [tab("one")], active: 0))
            let window = open ? self.open(Browser(record: nil)) : nil
            let kept = Backups.own.deletedSpaces().count
            // From before spaces could share sign-ins: it has its own.
            let came = Space(id: UUID(), name: "Came", colour: 1)
            MacSide().adopt(spaces: [came], removing: true)
            XCTAssertEqual(Spaces.read().map(\.id), [came.id], "window: \(open)")
            XCTAssertEqual(Spaces.home(of: Profile.personalID), came.id, "window: \(open)")
            XCTAssertEqual(Spaces.read().first?.sharesSignIns, false, "it keeps the sign-ins it has: window \(open)")
            XCTAssertEqual(Backups.own.deletedSpaces().count, kept + 1, "window: \(open)")
            XCTAssertTrue(Pins.defs(only.id).isEmpty, "window: \(open)")
            if let window {
                XCTAssertEqual(window.spaces.map(\.id), [came.id])
                XCTAssertEqual(window.spaceID, came.id)
            }
        }
    }

    /// The home is never taken from under this Mac, whatever a list says.
    func testTheFirstSpaceStaysWhereItIsTheHome() {
        Spaces.write([Space.first(), work])
        Session.write(now: true, space: Space.firstID, row)
        let kept = Backups.own.deletedSpaces().count
        MacSide().adopt(spaces: [work], removing: true)
        XCTAssertEqual(Backups.own.deletedSpaces().count, kept)
        XCTAssertEqual(Session.read(space: Space.firstID).tabs.count, row.tabs.count)
        Session.write(now: true, space: Space.firstID, Session.Shape(tabs: [], active: 0))
    }

    /// The folder's, in a profile with no window open; and deleting that
    /// profile leaves nothing of it to bring back.
    func testASpaceAnotherMacDeletedInTheFolderIsKept() throws {
        let profile = Profiles.shared.add(named: "Studio")
        var gone = work
        gone.profile = profile.id
        Spaces.write(Spaces.read() + [gone])
        Session.write(now: true, space: gone.id, Session.Shape(tabs: [tab("one")], active: 0))
        let live = Sync.items(of: profile.id, base: [:]).filter { !$0.key.contains(gone.id.uuidString) }
        Sync.apply(live, to: profile)
        XCTAssertEqual(Spaces.read(profile: profile.id).map(\.id), [profile.home])
        let kept = try XCTUnwrap(Backups.own.deletedSpaces().first)
        XCTAssertTrue(kept.bySync)
        XCTAssertEqual(kept.profile, profile.id)
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: false))
        Profiles.shared.delete(profile.id)
        XCTAssertEqual(Backups.own.deletedSpaces().map(\.profile), [Profile.personalID])
    }

    // MARK: - cleared with what it holds

    func testClearingHistoryTakesTheProfilesOwn() throws {
        let own = Space(id: UUID(), name: "Apart", colour: 0, sharesSignIns: false)
        Spaces.write([Space.first(), own])
        let browser = open(Browser(record: nil)), now = Date()
        let profile = UUID(), elsewhere = Space(id: UUID(), name: "Elsewhere", colour: 0, sharesSignIns: true, profile: profile)
        XCTAssertTrue(Backups.own.keep(deletedSpace(elsewhere), bySync: false, now: now - 60))
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: false, now: now - 60))
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: true, now: now - 2 * 24 * 60 * 60))
        // The history a space keeps alone was never any deleted space's.
        browser.clearHistory(in: own.id)
        XCTAssertEqual(Backups.own.deletedSpaces().count, 3)
        browser.clearHistory(range: .lastHour, now: now)
        XCTAssertEqual(Set(Backups.own.deletedSpaces().map(\.bySync)), [false, true], "one deleted before that time stays")
        XCTAssertEqual(Backups.own.deletedSpaces().filter { $0.profile == Profile.personalID }.map(\.bySync), [true])
        browser.clearHistory()
        XCTAssertEqual(Backups.own.deletedSpaces().map(\.profile), [profile])
    }

    /// The question says that cookies go, and nothing of these.
    func testSigningOutOfEverythingLeavesThem() {
        let browser = open(Browser(record: nil))
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: false))
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: true))
        browser.clearSites()
        XCTAssertEqual(Set(Backups.own.deletedSpaces().map(\.bySync)), [false, true])
    }

    // MARK: - what is said

    /// The menu's list follows without being asked, read off the main thread.
    func testTheMenuFollows() {
        func wait(for names: [String]) {
            let end = Date() + 10
            while DeletedSpaces.shared.all.map(\.name) != names, Date() < end {
                RunLoop.main.run(mode: .default, before: Date() + 0.01)
            }
            XCTAssertEqual(DeletedSpaces.shared.all.map(\.name), names)
        }
        XCTAssertTrue(Backups.own.keep(deletedSpace(), bySync: false))
        wait(for: ["Work"])
        Backups.own.drop(DeletedSpaces.shared.all[0])
        wait(for: [])
    }

    func testTheMenuSaysWhenAndWhere() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Oslo"))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 12)))
        func title(_ days: Int, bySync: Bool = false) throws -> String {
            let at = try XCTUnwrap(calendar.date(byAdding: .day, value: -days, to: now))
            return Backups.Kept(file: home, name: "Work", profile: Profile.personalID, at: at, bySync: bySync).title(now: now, calendar: calendar)
        }
        XCTAssertEqual(try title(0), "Work, deleted today")
        XCTAssertEqual(try title(1), "Work, deleted yesterday")
        XCTAssertEqual(try title(3), "Work, deleted 24 December")
        XCTAssertEqual(try title(3, bySync: true), "Work, deleted on another Mac 24 December")
    }

    func testTheQuestionPromisesOnlyWhatIsKept() {
        for own in [true, false] {
            XCTAssertTrue(DeletedSpace.warning(own: own, kept: true).contains("For a week, File › Bring Back a Space"))
            XCTAssertFalse(DeletedSpace.warning(own: own, kept: false).contains("Bring Back"))
        }
        XCTAssertTrue(DeletedSpace.warning(own: true, kept: true).hasSuffix("but not its sign-ins."))
        XCTAssertTrue(DeletedSpace.warning(own: false, kept: true).contains("Your sign-ins, history and bookmarks stay."))
    }
}
