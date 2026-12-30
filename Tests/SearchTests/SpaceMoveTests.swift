import AppKit
import XCTest
@testable import Search

/// A space given to another profile (SpaceMove.swift, #1958): what is written
/// and in what order, when it is refused, and that no sync takes it for
/// deleted. The windows, the pages and the relaunch are
/// Tests/space_to_profile.py's, which runs the app.
@MainActor
final class SpaceMoveTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    private let work = Profile(id: UUID(), name: "Work", home: UUID())

    private func space(_ name: String, _ profile: UUID? = nil, id: UUID = UUID(), shares: Bool? = nil) -> Space {
        var made = Space(id: id, name: name, colour: 1, sharesSignIns: shares)
        made.profile = profile
        return made
    }

    /// Whether a space has a store of its own, as 0.7.0 reads the two files
    /// (Spaces.ownsStore there): it has to find the same after a move.
    private func owns(_ id: UUID, _ lists: SpaceMove.Lists) -> Bool {
        let space = lists.spaces.first { $0.id == id }
        let profile = space?.profile ?? Profile.personalID
        return !(id == Space.firstID || space?.sharesSignIns == true
            || (profile != Profile.personalID && lists.profiles.first { $0.id == profile }?.home == id && space?.sharesSignIns == nil))
    }

    // MARK: - the order of the writes

    /// Every way a move can start. Lun ending after any of the writes leaves
    /// each space once, in a listed profile, with the store it had.
    func testEndingAfterAnyWriteLeavesEverySpaceReachable() throws {
        let first = Space.first(), sharing = space("Sharing", shares: true), silent = space("Silent"), said = space("Said", shares: false)
        let home = space("Home", work.id, id: work.home, shares: true), side = space("Side", work.id), third = space("Third", work.id, shares: false)
        let ownHome = space("Own home", work.id, id: work.home, shares: false)
        var rehomed = Profile.personal
        rehomed.home = silent.id
        let both = [Profile.personal, work], new = Profile(id: UUID(), name: "New", home: UUID())
        let cases: [(String, Space, Profile, SpaceMove.Lists)] = [
            ("to a profile there is", silent, work, .init(profiles: both, spaces: [first, silent, sharing, said, home, side])),
            ("one that says it is apart", said, work, .init(profiles: both, spaces: [first, said, home])),
            ("to Personal", side, .personal, .init(profiles: both, spaces: [first, sharing, home, side, third])),
            ("the home, the next one saying nothing", ownHome, .personal, .init(profiles: both, spaces: [first, ownHome, side, third])),
            ("Personal's home, its first space deleted", silent, work, .init(profiles: [rehomed, work], spaces: [silent, said, home])),
            ("to a new profile", silent, new, .init(profiles: both, spaces: [first, silent, home])),
            ("a home, to a new profile", ownHome, new, .init(profiles: both, spaces: [first, ownHome, side])),
        ]
        for (name, moved, to, start) in cases {
            var target = to
            if to.id == new.id { target.home = moved.id }
            let stops = SpaceMove.writes(moving: moved.id, to: target, from: start)
            check(stops, after: start, name)
            let end = try XCTUnwrap(stops.last, name)
            XCTAssertEqual(end.spaces.first { $0.id == moved.id }?.profileID, target.id, name)
            XCTAssertEqual(end.spaces.first { $0.id == moved.id }?.sharesSignIns, false, name)
            for profile in end.profiles {
                XCTAssertTrue(end.spaces.contains { $0.id == profile.home && $0.profileID == profile.id }, "\(name): \(profile.name) has its home")
            }

            // And back, to the very lists there were.
            let source = start.profiles.first { $0.id == moved.profileID }!
            let place = start.spaces.filter { $0.profileID == source.id }.firstIndex { $0.id == moved.id }
            let dropping = to.id == new.id
            let back = SpaceMove.writes(moving: moved.id, to: source, place: place, homeAgain: source.home == moved.id, dropping: dropping, from: end)
            check(back, after: end, name + ", back")
            let last = try XCTUnwrap(back.last, name)
            XCTAssertEqual(last.profiles, start.profiles, name)
            for profile in start.profiles {
                XCTAssertEqual(last.spaces.filter { $0.profileID == profile.id }.map(\.id),
                               start.spaces.filter { $0.profileID == profile.id }.map(\.id), "\(name): the order in \(profile.name)")
            }
            XCTAssertEqual(last.spaces.map(\.name).sorted(), start.spaces.map(\.name).sorted(), name)
        }
    }

    private func check(_ stops: [SpaceMove.Lists], after start: SpaceMove.Lists, _ name: String) {
        var was = start
        for (index, now) in stops.enumerated() {
            let at = "\(name), after write \(index + 1)"
            XCTAssertNotEqual(now.profiles == was.profiles, now.spaces == was.spaces, "\(at): one file, and only one")
            XCTAssertEqual(Set(now.spaces.map(\.id)), Set(start.spaces.map(\.id)), at)
            XCTAssertEqual(now.spaces.count, start.spaces.count, "\(at): each once")
            // A launch then, by this version and by one that leaves none out.
            let left = SpaceMove.finished(now.profiles, spaces: now.spaces) { _ in false }
            for space in now.spaces {
                XCTAssertTrue(left.contains { $0.id == space.profileID }, "\(at): \(space.name) is in a listed profile")
                XCTAssertEqual(owns(space.id, now), owns(space.id, start), "\(at): \(space.name) has the store it had")
            }
            for profile in left { XCTAssertTrue(now.spaces.contains { $0.profileID == profile.id }, "\(at): no empty \(profile.name)") }
            was = now
        }
    }

    /// Only what a move cut short left is taken off the list.
    func testOnlyAnEmptyProfileOfAMoveCutShortIsLeftOut() {
        let moved = space("Moved"), made = Profile(id: UUID(), name: "Made", home: moved.id)
        let list = [Profile.personal, work, made]
        let spaces = [Space.first(), moved, space("Home", work.id, id: work.home)]
        XCTAssertEqual(SpaceMove.finished(list, spaces: spaces) { _ in false }, [.personal, work])
        XCTAssertEqual(SpaceMove.finished(list, spaces: spaces) { $0 == made.id }, list, "it holds something")
        XCTAssertEqual(SpaceMove.finished(list, spaces: []) { _ in false }, list, "spaces.json didn't read")
        XCTAssertEqual(SpaceMove.finished(list, spaces: [Space.first()]) { _ in false }, list, "nor all of it")
    }

    // MARK: - when it can't be

    func testNoSpaceLeavesOrEntersAListThatSyncs() {
        let personal = Profile.personalID, other = UUID()
        func refusal(_ from: UUID, _ to: UUID?, spaces: Int = 2, iCloud: Bool = false, folder: Bool = false,
                     synced: Bool = false) -> SpaceMove.Refusal? {
            SpaceMove.refusal(from: from, to: to, spaces: spaces, iCloud: iCloud, folder: folder, synced: synced)
        }
        for (from, to) in [(personal, work.id), (work.id, personal), (work.id, other), (personal, nil), (work.id, nil)] as [(UUID, UUID?)] {
            XCTAssertNil(refusal(from, to))
            XCTAssertEqual(refusal(from, to, folder: true), .folder, "the folder takes every profile")
            XCTAssertEqual(refusal(from, to, iCloud: true), from == personal || to == personal ? .iCloud : nil, "iCloud takes Personal alone")
            XCTAssertEqual(refusal(from, to, spaces: 1), .last)
            XCTAssertEqual(refusal(from, to, synced: true), .synced, "with no sync on")
        }
    }

    func testTheMenuSaysWhy() {
        let was = SpaceMove.Lists.now
        let folder = Store.settings.string(forKey: Sync.folderKey)
        defer {
            Spaces.write(was.spaces)
            Profiles.shared.adopt(was.profiles)
            Store.settings.set(folder, forKey: Sync.folderKey)
        }
        let apart = space("Apart", shares: false), with = space("With", shares: true), home = space("Home", work.id, id: work.home)
        Profiles.shared.adopt([.personal, work])
        Spaces.write([Space.first(), apart, with, home])
        let browser = Browser(record: WindowRecord(space: apart.id))
        defer { browser.closeAll() }
        XCTAssertEqual(SpaceMove.choices(for: apart, in: browser), [.to(work), .new])
        XCTAssertNil(SpaceMove.choices(for: with, in: browser), "its sign-ins are the profile's")
        XCTAssertNil(SpaceMove.choices(for: Space.first(), in: browser))
        // Set, though its disk isn't there: it is on again once that is.
        Store.settings.set("/nowhere/at/all", forKey: Sync.folderKey)
        XCTAssertEqual(SpaceMove.choices(for: apart, in: browser), [.no(SpaceMove.Refusal.folder.line)])
        XCTAssertFalse(SpaceMove.move(apart.id, to: work, in: browser), "nor when asked before")
        XCTAssertEqual(Spaces.profile(of: apart.id), Profile.personalID)
    }

    // MARK: - what has synced, though no sync is on

    private func clearRecords() {
        for name in [SpaceTrail.name, "icloud.json", Sync.stateFile(Sync.scope(work.id)).lastPathComponent,
                     Sync.stateFile(Sync.scope(Profile.personalID)).lastPathComponent] {
            try? FileManager.default.removeItem(at: Store.file(name))
        }
    }

    /// Personal with a space of its own, and Work with its home.
    private func two() -> (apart: Space, home: Space) {
        clearRecords()
        let apart = space("Apart", shares: false), home = space("Home", work.id, id: work.home)
        Profiles.shared.adopt([.personal, work])
        Spaces.write([Space.first(), apart, home])
        return (apart, home)
    }

    private func putBack(_ was: SpaceMove.Lists) {
        Spaces.write(was.spaces)
        Profiles.shared.adopt(was.profiles)
        clearRecords()
    }

    func testARecordOfICloudThatKnowsTheSpaceKeepsItHere() throws {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let personal = Profile.personalID, file = Store.file("icloud.json")
        func put(_ ledger: ICloudLedger) throws { try JSONEncoder().encode(ledger).write(to: file) }

        var (apart, home) = two()
        XCTAssertFalse(SpaceTrail.knows(apart.id, in: [personal, work.id]), "never synced")

        // On, or off without having been emptied.
        var ledger = ICloudLedger(noted: true)
        ledger.values["spaces"] = ICloudMerge.encode([Space.first(), apart])
        try put(ledger)
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal, work.id]))
        XCTAssertFalse(SpaceTrail.knows(home.id, in: [work.id]), "one it never held")
        // Its own emptying doesn't make it forget.
        try put(ledger.fresh())
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal]))

        // Named by its pins alone.
        (apart, home) = two()
        ledger = ICloudLedger(noted: true)
        ledger.joining = ["pins." + apart.id.uuidString]
        try put(ledger)
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal]))

        // Turned off by 0.7.0, which leaves nothing in it: any may have been.
        (apart, home) = two()
        try put(ICloudLedger(folders: true))
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal]))
        // Emptied by this one: only what it noted.
        (apart, home) = two()
        try put(ICloudLedger().fresh())
        XCTAssertFalse(SpaceTrail.knows(apart.id, in: [personal]))

        // There, and not to be read: no, into Personal either.
        for text in ["{half", #"{"device":"a","joined":true,"at":{},"values":{"spaces":"e30="},"fields":{}}"#] {
            (apart, home) = two()
            try Data(text.utf8).write(to: file)
            XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal, work.id]), text)
            XCTAssertTrue(SpaceTrail.knows(home.id, in: [work.id, personal]), text)
        }
    }

    func testARecordOfTheFolderThatKnowsTheSpaceKeepsItHere() throws {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let personal = Profile.personalID
        var (apart, home) = two()
        func put(_ keys: [String], _ profile: UUID) throws {
            let base = Dictionary(uniqueKeysWithValues: keys.map { ($0, SyncEntry(v: nil, t: 1, d: "a")) })
            try JSONEncoder().encode(base).write(to: Sync.stateFile(Sync.scope(profile)))
        }
        try put(["space:" + apart.id.uuidString], personal)
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal, work.id]))
        XCTAssertFalse(SpaceTrail.knows(home.id, in: [work.id]))
        (apart, home) = two()
        try put(["space:" + apart.id.uuidString], work.id)
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal, work.id]), "where it would go")
        XCTAssertFalse(SpaceTrail.knows(apart.id, in: [personal]))
        (apart, home) = two()
        try Data("{half".utf8).write(to: Sync.stateFile(Sync.scope(personal)))
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [personal]))
    }

    /// A real sync, on and off again: the ledger is empty, the note isn't.
    func testICloudTurnedOffIsRemembered() async {
        let mac = MovedMac(), engine = ICloudSyncTests.FakeEngine()
        let moved = Space(id: UUID(), name: "Moved", colour: 1)
        mac.mac.spaceList = [Space.first(), moved]
        let sync = ICloudSync(local: mac, defaults: MemoryDefaults(), file: nil, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        engine.sync = sync
        sync.turnOn()
        await sync.join()
        sync.turnOff()
        XCTAssertEqual(sync.ledger.spaces, [])
        XCTAssertEqual(sync.ledger.noted, true)
        XCTAssertTrue(mac.known.contains(moved.id))
    }

    /// A trail that doesn't read says nothing has not synced.
    func testADamagedTrailLetsNothingGo() throws {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let (apart, _) = two()
        try Data("{half".utf8).write(to: Store.file(SpaceTrail.name))
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [Profile.personalID]))
        XCTAssertTrue(Store.misread.contains(SpaceTrail.name), "and the syncs take it as a list that didn't read")
        XCTAssertTrue(SpaceTrail.knows(apart.id, in: [Profile.personalID]), "the next time too")
    }

    // MARK: - what left, and was deleted since

    func testASpaceThatLeftIsNeverDeletedWhereItWas() {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let personal = Profile.personalID
        let (apart, home) = two()
        SpaceTrail.leaves(apart.id, personal)
        XCTAssertFalse(Spaces.away(from: personal).contains(apart.id), "ended there: it is where it was, and syncs")
        var gone = apart
        gone.profile = work.id
        Spaces.write([Space.first(), home, gone])
        XCTAssertTrue(Spaces.away(from: personal).contains(apart.id))
        XCTAssertFalse(Spaces.away(from: work.id).contains(apart.id))

        // The base another Mac's copy put there, then deleted here.
        let base = Sync.items(of: work.id, base: [:]).filter { $0.key.contains(apart.id.uuidString) }
        XCTAssertNotNil(base["space:" + apart.id.uuidString])
        Spaces.write([Space.first(), home])
        XCTAssertTrue(Spaces.away(from: personal).contains(apart.id), "wherever it is by now")
        let here = SyncMerge.pass(current: Sync.items(of: personal, base: base), base: base.mapValues { SyncEntry(v: $0, t: 1, d: "b") },
                                  theirs: [], device: "a", now: 2)
        XCTAssertNotNil(SyncMerge.live(here)["space:" + apart.id.uuidString], "the folder isn't told so")
        SpaceTrail.settle()
        XCTAssertTrue(Spaces.away(from: personal).contains(apart.id), "nor after a relaunch")

        // Back in Personal, it is Personal's to delete.
        Spaces.write([Space.first(), apart, home])
        SpaceTrail.settle()
        Spaces.write([Space.first(), home])
        XCTAssertFalse(Spaces.away(from: personal).contains(apart.id))
    }

    // MARK: - when it can't be saved

    private var windows: [Browser] = []

    private func open(_ browser: Browser) -> Browser {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        Browsers.register(browser)
        windows.append(browser)
        return browser
    }

    private func closeWindows() {
        for browser in Browsers.all where !windows.contains(where: { $0 === browser }) { windows.append(browser) }
        for browser in windows.reversed() {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.close()
        }
        windows = []
    }

    /// Nothing can be put in its place while it is: a write of it fails, as
    /// on a full disk, and it still reads.
    private func lock(_ name: String, _ on: Bool) throws {
        try FileManager.default.setAttributes([.immutable: on], ofItemAtPath: Store.file(name).path)
    }

    private func inWork(_ apart: Space) -> Browser {
        let entries = ["one", "two"].map { Session.Entry(url: "https://\($0).example/", title: $0) }
        Session.write(now: true, space: apart.id, Session.Shape(tabs: entries, active: 0))
        let browser = open(Browser(record: nil))
        browser.switchSpace(to: apart.id)
        return browser
    }

    func testAMoveThatCannotBeSavedLeavesTheWindowAsItWas() throws {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let (apart, _) = two(), browser = inWork(apart)
        defer { closeWindows() }
        browser.close(try XCTUnwrap(browser.tabs.last))
        XCTAssertEqual(browser.ghosts.count, 1)
        // Copied already, so that the copy isn't what fails.
        Disk.drain()
        XCTAssertTrue(Backups.own.beforeMove())
        try lock("spaces.json", true)
        defer { try? lock("spaces.json", false) }
        XCTAssertFalse(SpaceMove.move(apart.id, to: work, in: browser))
        try lock("spaces.json", false)
        XCTAssertEqual(browser.spaceID, apart.id)
        XCTAssertEqual(browser.ghosts.count, 1, "what was closed there comes back still")
        XCTAssertFalse(browser.retired)
        XCTAssertEqual(Spaces.profile(of: apart.id), Profile.personalID)
        XCTAssertTrue(SpaceTrail.left(Profile.personalID).isEmpty)
    }

    /// A row that didn't read and can't be set aside is never written over.
    func testARowThatIsHeldKeepsTheSpaceWhereItIs() throws {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let (apart, _) = two(), browser = inWork(apart), row = Session.place(apart.id)
        defer { closeWindows() }
        Disk.drain()
        try Data("{half".utf8).write(to: row)
        try lock(row.lastPathComponent, true)
        defer { try? lock(row.lastPathComponent, false) }
        _ = Session.read(space: apart.id)
        XCTAssertTrue(Store.held(row))
        XCTAssertFalse(SpaceMove.move(apart.id, to: work, in: browser))
        XCTAssertEqual(browser.spaceID, apart.id)
        XCTAssertEqual(Spaces.profile(of: apart.id), Profile.personalID)
    }

    /// Undo of a new profile, which goes with its window: not saved, the
    /// window is there and goes on saving.
    func testAnUndoThatCannotBeSavedLeavesItsWindowSaving() throws {
        let was = SpaceMove.Lists.now
        defer { putBack(was) }
        let (apart, _) = two(), browser = inWork(apart)
        defer { closeWindows() }
        let made = Profile(id: UUID(), name: "Made", home: apart.id)
        XCTAssertTrue(SpaceMove.move(apart.id, to: made, in: browser))
        let shown = try XCTUnwrap(Browsers.all.first { $0.profileID == made.id })
        XCTAssertTrue(SpaceMove.canUndo(in: shown))
        Disk.drain()
        XCTAssertTrue(Backups.own.beforeMove())
        try lock("spaces.json", true)
        defer { try? lock("spaces.json", false) }
        SpaceMove.undo(in: shown)
        try lock("spaces.json", false)
        XCTAssertEqual(Spaces.profile(of: apart.id), made.id)
        XCTAssertFalse(shown.retired)
        XCTAssertEqual(shown.spaceID, apart.id)
    }

    // MARK: - sync turned on afterwards

    private typealias FakeMac = ICloudSyncTests.FakeMac

    /// A Mac whose space went to another profile, which iCloud doesn't sync.
    private final class MovedMac: ICloudLocal {
        let mac = FakeMac()
        var away: Set<UUID> = []
        var deviceName: String { mac.deviceName }
        func openTabs() -> [DeviceTabs.Page] { [] }
        func spaces() -> [Space] { mac.spaces() }
        func spacesAway() -> Set<UUID> { away }
        var known: Set<UUID> = []
        func synced(_ spaces: Set<UUID>) { known.formUnion(spaces) }
        func adopt(spaces: [Space], removing: Bool) { mac.adopt(spaces: spaces, removing: removing) }
        func pins(_ space: UUID) -> [PinDef] { mac.pins(space) }
        func adopt(pins: [PinDef], space: UUID) { mac.adopt(pins: pins, space: space) }
        func pinsInEverySpace() -> [PinDef] { [] }
        func pinFolders(_ space: UUID) -> [PinFolder] { mac.pinFolders(space) }
        func adopt(pinFolders: [PinFolder], space: UUID) { mac.adopt(pinFolders: pinFolders, space: space) }
        func bookmarks() -> [Bookmark] { mac.bookmarks() }
        func adopt(bookmarks: [Bookmark]) { mac.adopt(bookmarks: bookmarks) }
        func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool { true }
        func settings() -> SharedSettings { mac.settings() }
        func adopt(settings: SharedSettings) { mac.adopt(settings: settings) }
        func history() -> [DeviceHistory.Place]? { [] }
        func misread() -> Bool { false }
        func copyLists() -> Bool { true }
    }

    /// Off, a space moved out of Personal, on again: the other Mac keeps its
    /// own, with its sign-ins, and it doesn't come back here a second time.
    /// `guarded` false is the same without `spacesAway`: that it is needed.
    func testICloudTurnedOnLaterDeletesNothingOnTheOtherMac() async throws {
        for guarded in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            func device(_ mac: ICloudLocal) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
                let engine = ICloudFolderEngine(folder: folder)
                let sync = ICloudSync(local: mac, defaults: MemoryDefaults(), file: nil, available: true) { owner, _ in
                    engine.owner = owner
                    return engine
                }
                return (sync, engine)
            }
            let moved = Space(id: UUID(), name: "Moved", colour: 1), kept = Space(id: UUID(), name: "Kept", colour: 2)
            let here = MovedMac(), there = FakeMac()
            there.spaceList = [Space.first(), moved, kept]
            here.mac.spaceList = [Space.first(), kept]
            if guarded { here.away = [moved.id] }
            let b = device(there), a = device(here)
            b.sync.turnOn()
            await b.sync.join()
            b.engine.flush()
            a.sync.turnOn()
            await a.sync.join()
            if !guarded {
                XCTAssertTrue(here.mac.spaceList.contains { $0.id == moved.id }, "it would be in two profiles")
                here.mac.spaceList.removeAll { $0.id == moved.id }
            }
            // Something of ours changes, so the list does go up.
            here.mac.spaceList[1].colour = 5
            for _ in 0..<3 {
                a.sync.publish()
                a.engine.flush()
                try await b.engine.fetch()
                b.sync.publish()
                b.engine.flush()
                try await a.engine.fetch()
            }
            XCTAssertEqual(there.spaceList.contains { $0.id == moved.id }, guarded)
            if guarded {
                XCTAssertEqual(there.spaceList.map(\.id), [Space.firstID, moved.id, kept.id])
                XCTAssertEqual(here.mac.spaceList.map(\.id), [Space.firstID, kept.id], "nor twice here")
                XCTAssertEqual(there.spaceList.last?.colour, 5, "what else changed came along")
            }
            a.sync.turnOff()
            b.sync.turnOff()
        }
    }

    func testTheListForICloudKeepsWhatIsAwayWhereItWas() {
        let a = Space.first(), b = space("b"), c = space("c"), d = space("d")
        func names(_ ours: [Space], _ away: [Space], _ record: [Space]) -> [String] {
            ICloudMerge.carrying(ours, away: Set(away.map(\.id)), record: record).map(\.name)
        }
        XCTAssertEqual(names([a, c], [b], [a, b, c]), [a.name, "b", "c"])
        XCTAssertEqual(names([c, a], [b, d], [b, a, d, c]), ["b", "c", a.name, "d"])
        XCTAssertEqual(names([a, c], [b], [a, c]), [a.name, "c"], "one iCloud never had isn't sent")
        XCTAssertEqual(names([a, c], [], [a, b, c]), [a.name, "c"], "and one deleted here is")
    }

    /// The same through a folder, over what `Sync` hands in and takes out.
    func testTheFolderTurnedOnLaterDeletesNothingOnTheOtherMac() {
        let was = SpaceMove.Lists.now
        defer {
            Spaces.write(was.spaces)
            Profiles.shared.adopt(was.profiles)
        }
        let moved = space("Moved", shares: false), kept = space("Kept", shares: true)
        let pin = PinDef(id: UUID(), letter: "M", home: "https://mail.example/", title: "Mail", titled: true)
        let papers = PinFolder(id: UUID(), name: "Papers", collapsed: false, pinsAbove: nil)
        Spaces.write([Space.first(), moved, kept])
        Pins.adopt([moved.id: [pin]], in: [moved.id], shared: [], profile: Profile.personalID)
        PinFolders.set(moved.id, [papers], from: nil)
        defer {
            Pins.adopt([:], in: [moved.id], shared: [], profile: Profile.personalID)
            PinFolders.set(moved.id, [], from: nil)
        }
        // The other Mac has all three, and wrote them there.
        let theirs = Sync.items(of: Profile.personalID, base: [:])
        XCTAssertNotNil(theirs["space:" + moved.id.uuidString])
        var there = SyncMerge.pass(current: theirs, base: nil, theirs: [], device: "there", now: 1_000)

        // Here it lives in Work by now.
        var gone = moved
        gone.profile = work.id
        Profiles.shared.adopt([.personal, Profile(id: work.id, name: "Work", home: moved.id)])
        Spaces.write([Space.first(), kept, gone])
        var here = SyncMerge.pass(current: Sync.items(of: Profile.personalID, base: [:]), base: nil, theirs: [there], device: "here", now: 2_000)
        Sync.apply(SyncMerge.live(here), to: .personal)
        XCTAssertEqual(Spaces.read(profile: Profile.personalID).map(\.id), [Space.firstID, kept.id], "not here a second time")
        XCTAssertEqual(Spaces.read(profile: work.id).map(\.id), [moved.id])
        XCTAssertEqual(Pins.defs(moved.id).map(\.id), [pin.id], "nor are its pins touched")

        // Pass after pass, both ways, and one of ours renamed on the way.
        for round in 1...4 {
            if round == 2 { Spaces.write(Spaces.read().map { var s = $0; if s.id == kept.id { s.name = "Kept on" }; return s }) }
            let mine = Sync.items(of: Profile.personalID, base: SyncMerge.live(here))
            let settled = here
            here = SyncMerge.pass(current: mine, base: here, theirs: [there], device: "here", now: 2_000 + Double(round) * 10)
            if round != 2 { XCTAssertEqual(here, settled, "nothing written again, round \(round)") }
            there = SyncMerge.pass(current: SyncMerge.live(there), base: there, theirs: [here], device: "there", now: 2_005 + Double(round) * 10)
        }
        let live = SyncMerge.live(there)
        for key in theirs.keys where key.contains(moved.id.uuidString) || key.contains(pin.id.uuidString) || key.contains(papers.id.uuidString) {
            XCTAssertNotNil(live[key], "\(key) is there still")
        }
        XCTAssertEqual(live[SyncItems.spacesOrder], theirs[SyncItems.spacesOrder])
        XCTAssertTrue(live["space:" + kept.id.uuidString]?.contains("Kept on") == true)

        // Without it, each would be deleted there.
        let bare = Sync.items(of: Profile.personalID, base: [:])
        XCTAssertNil(SyncMerge.live(SyncMerge.pass(current: bare, base: here, theirs: [], device: "here", now: 3_000))["space:" + moved.id.uuidString])
    }

    // MARK: - what stands around it

    func testWhatWasClosedThereGoesAlong() {
        let moved = UUID(), target = UUID()
        let old = Archive.of(Profile.personalID), new = Archive.of(target)
        defer {
            old.clear()
            Archive.forget(profile: target)
        }
        old.clear()
        old.add(URL(string: "https://one.example/")!, title: "One", by: .you, space: moved)
        old.add(URL(string: "https://two.example/")!, title: "Two")
        old.add(URL(string: "https://three.example/")!, title: "Three", space: moved)
        Archive.move(space: moved, from: Profile.personalID, to: target)
        XCTAssertEqual(old.tabs.map(\.title), ["Two"])
        XCTAssertEqual(new.tabs.map(\.title), ["Three", "One"])
        Archive.move(space: moved, from: target, to: Profile.personalID)
        XCTAssertEqual(old.tabs.map(\.title), ["Three", "Two", "One"])
        XCTAssertTrue(new.tabs.isEmpty)
    }

    func testAClosedWindowsTabsAreInOneProfileOrBoth() throws {
        let file = "closed-windows-move.json", moved = UUID(), other = UUID(), target = UUID()
        defer { try? FileManager.default.removeItem(at: Store.file(file)) }
        let list = ClosedWindows(file: file)
        func row(_ name: String) -> Session.Shape { Session.Shape(tabs: [Session.Entry(url: "https://\(name).example/", title: name)], active: 0) }
        var record = WindowRecord(space: other)
        record.rows = [moved.uuidString: row("moved"), other.uuidString: row("other")]
        list.add(ClosedWindow(record: record, at: Date(), profile: Profile.personalID))
        func titles(_ profile: UUID) -> [String] { list.list.filter { $0.profile == profile }.flatMap { $0.record.rows.values.flatMap { $0.tabs.map(\.title) } }.sorted() }
        list.lend(space: moved, of: Profile.personalID, to: target)
        XCTAssertEqual(titles(Profile.personalID), ["moved", "other"], "not gone from there before the space is")
        XCTAssertEqual(titles(target), ["moved"])
        list.takeOut(space: moved, of: Profile.personalID)
        XCTAssertEqual(titles(Profile.personalID), ["other"])
        // Back into the window it came from.
        list.lend(space: moved, of: target, to: Profile.personalID)
        list.takeOut(space: moved, of: target)
        XCTAssertEqual(titles(Profile.personalID), ["moved", "other"])
        XCTAssertEqual(list.list.count, 1)
    }

    /// Its old profile deleted later: the copies of a space that left it stay.
    func testDeletingTheOldProfileSparesTheMovedSpacesCopies() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let moved = space("Moved", work.id), gone = space("Gone", work.id)
        func put(_ data: Data, _ path: String) throws {
            let file = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        try put(JSONEncoder().encode([moved, gone]), "Backups/2026-12-05/spaces.json")
        for id in [moved.id, gone.id] { try put(Data("row".utf8), "Backups/2026-12-05/session-\(id.uuidString).json") }
        Backups(home: home).forget([work.id], but: [moved.id])
        func there(_ id: UUID) -> Bool {
            FileManager.default.fileExists(atPath: home.appendingPathComponent("Backups/2026-12-05/session-\(id.uuidString).json").path)
        }
        XCTAssertTrue(there(moved.id))
        XCTAssertFalse(there(gone.id))
    }

    // MARK: - what is said

    func testTheQuestionSaysWhatStays() {
        let plain = SpaceMove.detail(from: "Personal", to: "Work", pins: false, unsaved: false, privately: false)
        XCTAssertEqual(plain, "Its tabs, pins, sign-ins and history come along, and its pages reload. "
            + "Bookmarks stay in “Personal”, and it uses the extensions in “Work”.")
        let all = SpaceMove.detail(from: "Personal", to: nil, pins: true, unsaved: true, privately: true)
        for words in ["the pins every space shows stay", "without extensions", "unsaved form entries", "Private tabs in it close"] {
            XCTAssertTrue(all.contains(words), all)
        }
    }

    /// In a profile made from a space there is nothing to be signed in with.
    func testANewSpaceWhereNoneSharesIsSaidToStartSignedOut() {
        let apart = space("Apart", shares: false), with = space("With", shares: true)
        let owns: (UUID) -> Bool = { $0 == apart.id }
        XCTAssertTrue(SignInCopy.apart([apart], owns: owns))
        XCTAssertFalse(SignInCopy.apart([apart, with], owns: owns))
        XCTAssertFalse(SignInCopy.apart([], owns: owns))
        for start in SignInStart.allCases {
            let words = start.saying(apart: true)
            XCTAssertTrue(words.contains("signed out"), words)
            XCTAssertFalse(words.contains("Signed in"), words)
        }
        XCTAssertTrue(Ask.newSpace(apart: true).detail?.contains(SignInStart.noneShared) == true)
        XCTAssertFalse(Ask.newSpace().detail?.contains(SignInStart.noneShared) == true)
    }
}
