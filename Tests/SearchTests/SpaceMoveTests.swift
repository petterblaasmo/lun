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
        func refusal(_ from: UUID, _ to: UUID?, spaces: Int = 2, iCloud: Bool = false, folder: Bool = false) -> SpaceMove.Refusal? {
            SpaceMove.refusal(from: from, to: to, spaces: spaces, iCloud: iCloud, folder: folder)
        }
        for (from, to) in [(personal, work.id), (work.id, personal), (work.id, other), (personal, nil), (work.id, nil)] as [(UUID, UUID?)] {
            XCTAssertNil(refusal(from, to))
            XCTAssertEqual(refusal(from, to, folder: true), .folder, "the folder takes every profile")
            XCTAssertEqual(refusal(from, to, iCloud: true), from == personal || to == personal ? .iCloud : nil, "iCloud takes Personal alone")
            XCTAssertEqual(refusal(from, to, spaces: 1), .last)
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
