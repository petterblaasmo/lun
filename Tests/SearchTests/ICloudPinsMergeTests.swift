import CloudKit
import Foundation
import XCTest
@testable import Search

/// A space's pins and pin folders, changed on two Macs that hadn't heard
/// from each other. Each is one record, and the latest used to win whole: a
/// pin made on a Mac that was offline went, its page closed, when the other
/// Mac changed any pin of that space a moment later. Here a Mac and its
/// iCloud agree on a list first; then both sides change it.
@MainActor
final class ICloudPinsMergeTests: XCTestCase {
    private typealias FakeEngine = ICloudSyncTests.FakeEngine
    private typealias FakeMac = ICloudSyncTests.FakeMac

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - stand-ins

    private func settings() -> UserDefaults { SettingsInMemory() }

    private func temporary(_ ending: String = "") -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)\(ending)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func make(_ mac: FakeMac, _ engine: FakeEngine, file: URL? = nil, defaults: UserDefaults? = nil) -> ICloudSync {
        let sync = ICloudSync(local: mac, defaults: defaults ?? settings(), file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        engine.sync = sync
        return sync
    }

    /// A Mac that has joined, its lists taken by iCloud: what both agree on.
    private func agreed(_ pins: [PinDef], _ folders: [PinFolder] = [], spaces: [Space] = [Space.first()]) async
        -> (mac: FakeMac, engine: FakeEngine, sync: ICloudSync) {
        let mac = FakeMac(), engine = FakeEngine()
        mac.spaceList = spaces
        mac.pinList[first] = pins
        mac.folderList[first] = folders
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        XCTAssertTrue(sync.joined)
        engine.saved = []
        return (mac, engine, sync)
    }

    /// A Mac over a folder standing for iCloud.
    private func device(_ mac: FakeMac, _ folder: URL) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
        let engine = ICloudFolderEngine(folder: folder)
        let sync = ICloudSync(local: mac, defaults: settings(), file: nil, available: true) { owner, _ in
            engine.owner = owner
            return engine
        }
        return (sync, engine)
    }

    /// Both on, and each with what the first had.
    private func start(_ macs: [(sync: ICloudSync, engine: ICloudFolderEngine)]) async throws {
        for mac in macs {
            mac.sync.turnOn()
            await mac.sync.join()
            mac.engine.flush()
        }
        try await settle(macs, "at the start")
    }

    /// Fetched, offered and sent until nobody has anything more to say
    /// about pins.
    private func settle(_ macs: [(sync: ICloudSync, engine: ICloudFolderEngine)], _ when: String) async throws {
        for _ in 0..<8 {
            var quiet = true
            for mac in macs {
                try await mac.engine.fetch()
                mac.sync.publish()
                if mac.engine.flush().contains(where: { $0.hasPrefix("pin") }) { quiet = false }
            }
            if quiet { return }
        }
        XCTFail("still writing \(when)")
    }

    /// Two pins as one split, under an id nobody else has.
    private func paired(_ one: PinDef, _ two: PinDef) -> [PinDef] {
        let id = UUID()
        return [one, two].map { var pin = $0; pin.pair = id; return pin }
    }

    /// A launch with sync on, and a ledger from a Lun before the merge: it
    /// joined, and last read or wrote `values` an hour ago.
    private func launched(_ mac: FakeMac, _ engine: FakeEngine, _ values: [String: Data], unsent: Set<String>? = nil) throws -> ICloudSync {
        var saved = ICloudLedger()
        saved.joined = true
        saved.folders = true
        saved.unsent = unsent
        for (key, value) in values {
            saved.values[key] = ICloudMerge.canonical(value)
            saved.at[key] = Date(timeIntervalSinceNow: -3600)
        }
        let file = temporary(".json")
        try JSONEncoder().encode(saved).write(to: file)
        let defaults = settings()
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = make(mac, engine, file: file, defaults: defaults)
        sync.start()
        return sync
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    // MARK: - lists

    private let first = Space.firstID
    private var pinsKey: String { "pins.\(first.uuidString)" }
    private var foldersKey: String { ICloudMerge.foldersKey(first) }

    private func pin(_ letter: String, in folder: UUID? = nil, row: Bool = false) -> PinDef {
        var def = PinDef(id: UUID(), letter: letter, home: "https://\(letter).example/", title: letter)
        def.listed = row || folder != nil ? true : nil
        def.folder = folder
        return def
    }

    private func folder(_ name: String, in parent: UUID? = nil) -> PinFolder { PinFolder(id: UUID(), name: name, parent: parent) }

    private func json<T: Encodable>(_ value: T) -> Data { ICloudMerge.encode(value)! }
    private func json(_ folders: [PinFolder]) -> Data { ICloudMerge.encode(folders.map(ICloudMerge.forCloud))! }

    private func letters(_ mac: FakeMac) -> [String] { mac.pins(first).map(\.letter) }
    private func names(_ mac: FakeMac) -> [String] { mac.pinFolders(first).map(\.name) }

    /// What this Mac last wrote or read: the list the other devices get.
    private func upstairs(_ sync: ICloudSync) -> [String] {
        sync.outgoing(pinsKey).flatMap { ICloudMerge.decode([PinDef].self, $0.data) }?.map(\.letter) ?? []
    }

    private func ahead(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceNow: seconds) }

    /// The server's own fields of a record, as it had it at `date`.
    private func fields(_ key: String, _ date: Date) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        CKRecord(recordType: ICloudSync.recordType, recordID: CKRecord.ID(recordName: key, zoneID: CloudKitEngine.zoneID))
            .encodeSystemFields(with: coder)
        // In place of the date of one never saved: none.
        coder.encode(date as NSDate, forKey: "RecordMtime")
        coder.finishEncoding()
        return coder.encodedData
    }

    // MARK: - both sides changed the list

    /// The report: a pin made here while this Mac was offline, and any pin
    /// of the space changed on the other Mac, whose list gets there first
    /// and is the newer one.
    func testAPinMadeHereIsKeptWhenAnotherMacChangedAnother() async {
        let a = pin("a"), b = pin("b")
        let (mac, engine, sync) = await agreed([a, b])
        engine.accepts = false
        mac.pinList[first]!.append(pin("mine"))
        sync.publish()
        engine.saved = []
        var renamed = b
        renamed.name = "Bee"
        sync.conflict(pinsKey, serverData: json([a, renamed]), serverAt: ahead(60), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "b", "mine"], "nobody unpinned it")
        XCTAssertEqual(mac.pins(first)[1].name, "Bee", "and the change made there is here")
        XCTAssertEqual(engine.saved, [pinsKey], "the two together go up")
        XCTAssertEqual(upstairs(sync), ["a", "b", "mine"])
    }

    /// The same with this Mac's list the newer one: ours went up over
    /// theirs, whole, and their pin was gone on both.
    func testAPinMadeThereIsKeptWhenOursIsTheNewerList() async {
        let a = pin("a"), b = pin("b"), theirs = pin("theirs")
        let (mac, engine, sync) = await agreed([a, b])
        engine.accepts = false
        mac.pinList[first]![0].name = "Ay"
        sync.publish()
        engine.saved = []
        sync.conflict(pinsKey, serverData: json([a, theirs, b]), serverAt: ahead(-5), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "theirs", "b"])
        XCTAssertEqual(mac.pins(first)[0].name, "Ay")
        XCTAssertEqual(engine.saved, [pinsKey])
        XCTAssertEqual(upstairs(sync), ["a", "theirs", "b"])
    }

    /// A pin made in the two seconds before it is offered, as the other
    /// Mac's list comes by itself.
    func testAPinNotYetOfferedIsKeptWhenAListComes() async {
        let a = pin("a")
        let (mac, engine, sync) = await agreed([a])
        mac.pinList[first]!.append(pin("mine"))
        sync.arrived(pinsKey, data: json([a, pin("theirs")]), at: ahead(1), fields: nil)
        XCTAssertEqual(Set(letters(mac)), ["a", "theirs", "mine"])
        XCTAssertEqual(engine.saved, [pinsKey])
        XCTAssertEqual(Set(upstairs(sync)), ["a", "theirs", "mine"])
    }

    func testAFolderMadeHereIsKeptWhenAnotherMacChangedAnother() async {
        let work = folder("Work"), docs = folder("Docs")
        let (mac, engine, sync) = await agreed([pin("a", in: work.id)], [work, docs])
        engine.accepts = false
        let mine = folder("Mine")
        mac.folderList[first]!.append(mine)
        mac.pinList[first]!.append(pin("m", in: mine.id))
        sync.publish()
        engine.saved = []
        var office = work
        office.name = "Office"
        sync.conflict(foldersKey, serverData: json([office, docs]), serverAt: ahead(60), fields: nil)
        XCTAssertEqual(names(mac), ["Office", "Docs", "Mine"])
        XCTAssertEqual(mac.pins(first).last?.folder, mine.id, "its pin still in it")
        XCTAssertEqual(engine.saved, [foldersKey])
    }

    /// Two things about the same pin: neither undoes the other.
    func testARenameHereAndAMoveThereAreBothKept() async {
        let work = folder("Work"), a = pin("a", row: true), b = pin("b", row: true)
        let (mac, engine, sync) = await agreed([a, b], [work])
        engine.accepts = false
        mac.pinList[first]![1].name = "Bee"
        sync.publish()
        engine.saved = []
        var moved = b
        moved.folder = work.id
        sync.conflict(pinsKey, serverData: json([moved, a]), serverAt: ahead(60), fields: nil)
        XCTAssertEqual(letters(mac), ["b", "a"], "moved there")
        XCTAssertEqual(mac.pins(first)[0].folder, work.id, "and filed")
        XCTAssertEqual(mac.pins(first)[0].name, "Bee", "named here")
        XCTAssertEqual(engine.saved, [pinsKey])
    }

    // MARK: - what was unpinned

    func testAPinUnpinnedOnAnotherMacGoesHere() async {
        let a = pin("a"), b = pin("b"), c = pin("c")
        let (mac, engine, sync) = await agreed([a, b, c])
        sync.arrived(pinsKey, data: json([a, c]), at: ahead(5), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "c"])
        XCTAssertEqual(engine.saved, [], "taken, and nothing to answer")
        // The only pin, and none left: that carries too.
        sync.arrived(pinsKey, data: json([PinDef]()), at: ahead(10), fields: nil)
        XCTAssertEqual(letters(mac), [])
        XCTAssertEqual(engine.saved, [])
    }

    func testAPinUnpinnedHereStaysGoneWhenAnotherMacAddsOne() async {
        let a = pin("a"), b = pin("b")
        let (mac, engine, sync) = await agreed([a, b])
        engine.accepts = false
        mac.pinList[first] = [a]
        sync.publish()
        engine.saved = []
        sync.conflict(pinsKey, serverData: json([a, b, pin("theirs")]), serverAt: ahead(60), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "theirs"])
        XCTAssertEqual(engine.saved, [pinsKey])
        XCTAssertEqual(upstairs(sync), ["a", "theirs"])
    }

    func testAFolderDeletedOnAnotherMacGoesHereAndItsPinsStay() async {
        let work = folder("Work"), docs = folder("Docs"), w = pin("w", in: work.id)
        let (mac, engine, sync) = await agreed([w], [work, docs])
        // Its pins first, moved out of it, as Delete Folder does.
        var loose = w
        loose.folder = nil
        sync.arrived(pinsKey, data: json([loose]), at: ahead(5), fields: nil)
        sync.arrived(foldersKey, data: json([docs]), at: ahead(5), fields: nil)
        XCTAssertEqual(names(mac), ["Docs"])
        XCTAssertEqual(letters(mac), ["w"])
        XCTAssertNil(mac.pins(first)[0].folder)
        XCTAssertEqual(engine.saved, [])
    }

    // MARK: - clocks, and what comes late

    /// A Mac an hour behind makes a change after reading a list from one on
    /// time. Stamped with its own clock it was the older one, and the other
    /// Mac put its list back.
    func testAMacWhoseClockIsBehindIsHeard() async throws {
        let a = pin("a"), work = folder("Work"), play = Space(id: UUID(), name: "Play", colour: 2)
        let (mac, engine, sync) = await agreed([a], [work], spaces: [Space.first(), play])
        let hour = ahead(3600)
        for (key, data) in [(pinsKey, json([a, pin("b")])), (foldersKey, json([work, folder("Docs")])),
                            ("spaces", json([Space.first(), play, Space(id: UUID(), name: "Home", colour: 3)])),
                            ("settings", json(SharedSettings(engine: "kagi", custom: "", suggest: "", look: "dark")))] {
            sync.arrived(key, data: data, at: hour, fields: nil)
        }
        engine.saved = []
        mac.pinList[first]!.append(pin("mine"))
        mac.folderList[first]!.append(folder("Mine"))
        mac.spaceList[1].name = "Games"
        mac.shared.look = "light"
        sync.publish()
        for key in [pinsKey, foldersKey, "spaces", "settings"] {
            XCTAssertTrue(engine.saved.contains(key), key)
            XCTAssertGreaterThan(try XCTUnwrap(sync.ledger.at[key]), hour, "\(key) is later than the version it goes over")
        }
    }

    /// A fetch that set out before our last save landed brings the version
    /// from before it. What was just added isn't in it, and nobody deleted
    /// it: for a space, that would be its tabs and sign-ins.
    func testAFetchFromBeforeOurSaveTakesNothing() async {
        let a = pin("a"), work = folder("Work"), play = Space(id: UUID(), name: "Play", colour: 2)
        let (mac, engine, sync) = await agreed([a], [work], spaces: [Space.first(), play])
        let before = Date(timeIntervalSinceNow: -20), after = Date(timeIntervalSinceNow: -10)
        let old = [(pinsKey, json([a])), (foldersKey, json([work])), ("spaces", json([Space.first(), play]))]
        mac.pinList[first]!.append(pin("new"))
        mac.folderList[first]!.append(folder("New"))
        mac.spaceList.append(Space(id: UUID(), name: "New", colour: 3))
        sync.publish()
        for (key, _) in old { sync.saved(key, fields: fields(key, after)) }
        engine.saved = []
        mac.adopted = []
        for (key, data) in old { sync.arrived(key, data: data, at: ahead(60), fields: fields(key, before)) }
        XCTAssertEqual(letters(mac), ["a", "new"])
        XCTAssertEqual(names(mac), ["Work", "New"])
        XCTAssertEqual(mac.spaceList.map(\.name), ["Personal", "Play", "New"], "a space just made, and its tabs")
        XCTAssertEqual(mac.adopted, [])
        XCTAssertEqual(engine.saved, [])
        // Nor when it is handed back with a conflict: ours is sent again.
        sync.conflict(pinsKey, serverData: json([a]), serverAt: ahead(60), fields: fields(pinsKey, before))
        XCTAssertEqual(letters(mac), ["a", "new"])
        XCTAssertEqual(engine.saved, [pinsKey])
    }

    // MARK: - lists that were lost

    /// Three gone and at least half: a list that was lost, or an old one
    /// with a new stamp. What it adds is taken, and nothing goes.
    func testAListThatLostMostTakesNothingAway() async {
        let pins = ["a", "b", "c", "d", "e", "f"].map { pin($0) }
        let (mac, engine, sync) = await agreed(pins)
        let stamp = ahead(300)
        sync.arrived(pinsKey, data: json([pins[0], pins[1], pins[2], pin("new")]), at: stamp, fields: nil)
        XCTAssertEqual(letters(mac).sorted(), ["a", "b", "c", "d", "e", "f", "new"])
        XCTAssertEqual(engine.saved, [pinsKey], "and it goes back up")
        XCTAssertGreaterThan(sync.ledger.at[pinsKey]!, stamp, "later than the one it answers, whatever the clocks say")
        XCTAssertEqual(upstairs(sync).sorted(), ["a", "b", "c", "d", "e", "f", "new"])
        engine.saved = []
        sync.arrived(pinsKey, data: json([PinDef]()), at: ahead(600), fields: nil)
        XCTAssertEqual(mac.pins(first).count, 7, "none at all is no exception")
        XCTAssertEqual(engine.saved, [pinsKey])
    }

    /// Two of six, or one of two, is somebody unpinning.
    func testFewerThanThreeOrLessThanHalfWereUnpinned() async {
        let pins = ["a", "b", "c", "d", "e", "f", "g"].map { pin($0) }
        let (mac, engine, sync) = await agreed(pins)
        sync.arrived(pinsKey, data: json(Array(pins[..<4])), at: ahead(5), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "b", "c", "d"], "three of seven")
        sync.arrived(pinsKey, data: json(Array(pins[..<2])), at: ahead(10), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "b"], "two of four")
        XCTAssertEqual(engine.saved, [])
    }

    // MARK: - an update

    /// The first launch of a Lun that merges, with a pin still to go up:
    /// what the ledger has was never in iCloud, and a list without it says
    /// nothing about it.
    func testAnUpdateWithAPinStillToGoUpKeepsIt() async throws {
        let a = pin("a"), mine = pin("mine")
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [a, mine]
        engine.accepts = false
        engine.cloud = [(pinsKey, json([a, pin("theirs")]), ahead(-600))]
        let sync = try launched(mac, engine, [pinsKey: json([a, mine])], unsent: [pinsKey])
        await until { engine.fetches > 0 && mac.pins(first).count > 2 }
        XCTAssertEqual(Set(letters(mac)), ["a", "theirs", "mine"])
        XCTAssertEqual(Set(upstairs(sync)), ["a", "theirs", "mine"])
        sync.turnOff()
    }

    /// With nothing waiting, the last list kept is what iCloud had, and an
    /// unpinning made while this Mac was quit carries at the first launch.
    func testAnUpdateWithNothingWaitingStillCarriesAnUnpinning() async throws {
        let a = pin("a"), b = pin("b"), work = folder("Work"), docs = folder("Docs")
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [a, b]
        mac.folderList[first] = [work, docs]
        engine.cloud = [(pinsKey, json([a]), ahead(-600)), (foldersKey, json([docs]), ahead(-600))]
        let sync = try launched(mac, engine, [pinsKey: json([a, b]), foldersKey: json([work, docs])])
        await until { engine.fetches > 0 && mac.pins(first).count < 2 }
        XCTAssertEqual(letters(mac), ["a"])
        XCTAssertEqual(names(mac), ["Docs"])
        XCTAssertEqual(engine.saved.filter { $0.hasPrefix("pin") }, [])
        sync.turnOff()
    }

    /// Most of a list missing at launch, where the last one read has it: an
    /// old pins.json put back. It comes back from there; one pin missing was
    /// unpinned just before Lun ended.
    func testAnOldListPutBackIsFilledBeforeAnythingGoesUp() async throws {
        let pins = ["a", "b", "c", "d"].map { pin($0) }, folders = ["e", "f", "g"].map { folder($0) }
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [pins[0]]
        mac.folderList[first] = []
        let sync = try launched(mac, engine, [pinsKey: json(pins), foldersKey: json(folders)])
        XCTAssertEqual(letters(mac), ["a", "b", "c", "d"])
        XCTAssertEqual(names(mac), ["e", "f", "g"])
        await until { engine.fetches > 0 }
        sync.publish()
        XCTAssertEqual(engine.saved.filter { $0.hasPrefix("pin") }, [])
        sync.turnOff()

        mac.pinList[first] = Array(pins[..<3])
        let again = try launched(mac, engine, [pinsKey: json(pins)])
        XCTAssertEqual(letters(mac), ["a", "b", "c"])
        again.turnOff()
    }

    /// The pins of a space not made here yet wait for it, and are taken
    /// whole when it is: this Mac having none of them is no unpinning.
    func testPinsThatCameBeforeTheirSpaceAreTakenWhole() async {
        let (mac, _, sync) = await agreed([pin("a")])
        let work = Space(id: UUID(), name: "Work", colour: 2), pins = [pin("w"), pin("x")]
        sync.arrived("pins.\(work.id.uuidString)", data: json([pins[0]]), at: ahead(1), fields: nil)
        sync.arrived("pins.\(work.id.uuidString)", data: json(pins), at: ahead(2), fields: nil)
        XCTAssertEqual(mac.pins(work.id), [])
        sync.arrived("spaces", data: json([Space.first(), work]), at: ahead(3), fields: nil)
        XCTAssertEqual(mac.pins(work.id), pins)
    }

    // MARK: - copied first

    func testTheListsAreCopiedBeforeTheFirstMergeAndBeforeAPinGoes() async throws {
        let a = pin("a"), b = pin("b"), c = pin("c"), work = folder("Work")
        let (mac, engine, sync) = await agreed([a, b], [work])
        XCTAssertEqual(mac.copies, 1, "before joining")
        sync.arrived(pinsKey, data: json([a, b, c]), at: ahead(5), fields: nil)
        XCTAssertEqual(mac.copies, 1, "none for one that is added")
        sync.arrived(pinsKey, data: json([a, c]), at: ahead(10), fields: nil)
        XCTAssertEqual(mac.copies, 2)
        sync.arrived(foldersKey, data: json([PinFolder]()), at: ahead(10), fields: nil)
        XCTAssertEqual(mac.copies, 3)
        XCTAssertEqual(names(mac), [])

        // A full disk: nothing goes, and ours goes back up.
        mac.copying = false
        engine.saved = []
        sync.arrived(pinsKey, data: json([a]), at: ahead(15), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "c"])
        XCTAssertEqual(engine.saved, [pinsKey])
    }

    func testAnUpdateCopiesTheListsBeforeItMergesAnything() async throws {
        let a = pin("a"), b = pin("b")
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [a, b]
        let sync = try launched(mac, engine, [pinsKey: json([a, b])])
        XCTAssertEqual(mac.copies, 1, "at the first launch, before anything is asked of iCloud")
        XCTAssertEqual(sync.ledger.copied, true)
        sync.turnOff()

        // One that can't: nothing is unpinned until it can.
        mac.copying = false
        let other = try launched(mac, engine, [pinsKey: json([a, b])])
        other.arrived(pinsKey, data: json([a]), at: ahead(5), fields: nil)
        XCTAssertEqual(letters(mac), ["a", "b"])
        XCTAssertNotEqual(other.ledger.copied, true)
        mac.copying = true
        other.arrived(pinsKey, data: json([a]), at: ahead(10), fields: nil)
        XCTAssertEqual(letters(mac), ["a"])
        XCTAssertEqual(other.ledger.copied, true)
        other.turnOff()
    }

    // MARK: - where a folder stands

    /// An older Lun named the pins above a folder by its tabs, whose ids
    /// were its own and new at each launch. Neither says anything to the other:
    /// none goes up, none is taken, and nobody writes for it.
    func testPlacesNamedByTabsStayOnTheirMacAndNeverTakeTurns() async throws {
        let cloud = temporary(), one = FakeMac(), two = FakeMac()
        var work = folder("Work")
        work.pinsAbove = [UUID()]
        one.pinList[first] = [pin("a", row: true)]
        one.folderList[first] = [work]
        let a = device(one, cloud), b = device(two, cloud)
        for mac in [a, b] {
            mac.sync.turnOn()
            await mac.sync.join()
            mac.engine.flush()
        }
        two.folderList[first]![0].pinsAbove = [UUID()]
        let (here, there) = (one.pinFolders(first)[0].pinsAbove, two.pinFolders(first)[0].pinsAbove)
        for _ in 0..<3 {
            for mac in [a, b] {
                try await mac.engine.fetch()
                mac.sync.publish()
                XCTAssertEqual(mac.engine.flush().filter { $0.hasPrefix("pin") }, [])
            }
        }
        // A name does go, and takes no place with it.
        one.folderList[first]![0].name = "Office"
        a.sync.publish()
        a.engine.flush()
        try await b.engine.fetch()
        XCTAssertEqual(names(two), ["Office"])
        XCTAssertEqual(one.pinFolders(first)[0].pinsAbove, here)
        XCTAssertEqual(two.pinFolders(first)[0].pinsAbove, there)
        a.sync.turnOff()
        b.sync.turnOff()
    }

    /// Named by pins, which are the same on every Mac, a folder moved among
    /// them is moved there too, and only once.
    func testAPlaceNamedByPinsGoesUpAndIsTaken() async throws {
        let cloud = temporary(), one = FakeMac(), two = FakeMac()
        let pins = [pin("a", row: true), pin("b", row: true)]
        one.pinList[first] = pins
        one.folderList[first] = [folder("Work")]
        let a = device(one, cloud), b = device(two, cloud)
        for mac in [a, b] {
            mac.sync.turnOn()
            await mac.sync.join()
            mac.engine.flush()
        }
        func settle(_ above: [UUID]?, _ said: String) async throws {
            one.folderList[first]![0].pinsAbove = above
            a.sync.publish()
            XCTAssertEqual(a.engine.flush().filter { $0.hasPrefix("pin") }, [foldersKey], said)
            for mac in [b, a, b] {
                try await mac.engine.fetch()
                mac.sync.publish()
                XCTAssertEqual(mac.engine.flush().filter { $0.hasPrefix("pin") }, [], said)
            }
            XCTAssertEqual(two.pinFolders(first)[0].pinsAbove, above, said)
        }
        try await settle([pins[0].id], "under the first")
        try await settle(pins.map(\.id), "under both")
        try await settle(nil, "above them all")
        a.sync.turnOff()
        b.sync.turnOff()
    }

    /// Every pair of what two Macs may say of a folder's place.
    func testOnlyAPlaceNamedByKnownPinsIsAMove() {
        let known = [UUID(), UUID()], tabs = [UUID(), UUID()], more = [UUID()]
        let work = folder("Work")
        func at(_ above: [UUID]?) -> PinFolder { var out = work; out.pinsAbove = above; return out }
        func met(_ theirs: [UUID]?, _ ours: [UUID]?, _ base: [UUID]?, _ newer: Bool) -> [UUID]? {
            ICloudMerge.merge(folders: [at(theirs)], ours: [at(ours)], base: [at(base)], theirsNewer: newer, pins: Set(known))[0].pinsAbove
        }
        for newer in [true, false] {
            XCTAssertEqual(met(tabs, more, nil, newer), more, "tabs on both: ours as it is here")
            XCTAssertEqual(met(nil, tabs, more, newer), tabs, "none said there, after tabs: no move")
            XCTAssertEqual(met(tabs, [known[0]], [known[0]], newer), [known[0]], "tabs there: nothing said")
            XCTAssertEqual(met([known[0]], tabs, nil, newer), [known[0]], "moved there, tabs here")
            XCTAssertNil(met(nil, [known[0]], [known[0]], newer), "to the top there")
        }
        XCTAssertEqual(met([known[0]], [known[1]], nil, true), [known[0]], "both moved it")
        XCTAssertEqual(met([known[0]], [known[1]], nil, false), [known[1]])

        /// Whether it goes up over what the record says.
        func goes(_ ours: [UUID]?, over record: [UUID]?) -> Bool {
            let last = ICloudMerge.canonical(json([at(record)]))
            let out = ICloudMerge.forCloud([at(ours)], over: last, pins: Set(known))
            return ICloudMerge.outgoing(out, over: last, shape: .folders) != last
        }
        for record in [nil, more, [known[0]]] { XCTAssertFalse(goes(tabs, over: record), "tabs never do") }
        XCTAssertFalse(goes(nil, over: tabs), "nor the top, over tabs that read as the top")
        XCTAssertFalse(goes([known[0], tabs[0]], over: [known[0]]), "nor a pin that is gone")
        XCTAssertTrue(goes([known[0]], over: nil))
        XCTAssertTrue(goes([known[0]], over: tabs))
        XCTAssertTrue(goes([known[1]], over: [known[0]]))
        XCTAssertTrue(goes(nil, over: [known[0]]))
        XCTAssertNil(ICloudMerge.forCloud([at(tabs)], over: nil, pins: Set(known))[0].pinsAbove, "nor with a new folder")
    }

    // MARK: - two lists met, the rules one by one

    func testEachThingAboutAPinIsAChangeOfItsOwn() {
        let a = pin("a"), work = UUID()
        func met(_ theirs: PinDef, _ ours: PinDef, _ newer: Bool) -> PinDef {
            ICloudMerge.merge(pins: [theirs], ours: [ours], base: [a], theirsNewer: newer)[0]
        }
        var page = a, title = a, letter = a, named = a, placed = a, split = a
        (page.home, page.title, page.titled) = ("https://new.example/", "New", true)
        title.title = "a (3)"
        letter.letter = "Z"
        named.name = "Ay"
        (placed.listed, placed.folder) = (true, work)
        split.pair = UUID()
        for newer in [true, false] {
            for (one, other) in [(letter, named), (named, placed), (placed, split), (split, page), (page, letter)] {
                XCTAssertEqual(met(one, other, newer), met(other, one, newer), "one each: both, whoever is newer")
            }
            let both = met(named, placed, newer)
            XCTAssertEqual(both.name, "Ay")
            XCTAssertEqual(both.folder, work)
            XCTAssertEqual(met(title, page, newer).home, page.home, "another page beats a title for the old one")
            XCTAssertEqual(met(page, title, newer).title, "New")
        }
        var other = a
        other.name = "Eh"
        XCTAssertEqual(met(other, named, true).name, "Eh", "both changed it: the newer list's")
        XCTAssertEqual(met(other, named, false).name, "Ay")
    }

    func testAChangeBeatsAnUnpinningAndATitleIsNone() {
        let a = pin("a"), b = pin("b")
        var named = b, titled = b
        named.name = "Bee"
        (titled.title, titled.titled) = ("Inbox (4)", true)
        for newer in [true, false] {
            func met(_ theirs: [PinDef], _ ours: [PinDef]) -> [PinDef] {
                ICloudMerge.merge(pins: theirs, ours: ours, base: [a, b], theirsNewer: newer)
            }
            XCTAssertEqual(met([a], [a, named]), [a, named])
            XCTAssertEqual(met([a, named], [a]), [a, named])
            XCTAssertEqual(met([a], [a, titled]), [a])
            XCTAssertEqual(met([a], [b, a]), [a], "nor is its place in the row")
        }
    }

    /// Pinned on two Macs, one page is one pin, the same one on both.
    func testAPagePinnedOnBothSidesIsOnePin() {
        let a = pin("a"), theirs = pin("n"), ours = pin("n"), twice = pin("n")
        for newer in [true, false] {
            XCTAssertEqual(ICloudMerge.merge(pins: [a, theirs], ours: [ours, a], base: [a], theirsNewer: newer), [a, theirs])
        }
        XCTAssertEqual(ICloudMerge.merge(pins: [a, theirs], ours: [a, ours, twice], base: [a], theirsNewer: true).count, 3,
                       "one for one: pinned twice here on purpose")
    }

    func testTheOrderIsTheOneOfTheSideThatMovedThings() {
        let a = pin("a"), b = pin("b"), c = pin("c"), new = pin("n")
        func met(_ theirs: [PinDef], _ ours: [PinDef], _ base: [PinDef]?) -> [String] {
            ICloudMerge.merge(pins: theirs, ours: ours, base: base, theirsNewer: true).map(\.letter)
        }
        XCTAssertEqual(met([a, b, c], [c, a, b], [a, b, c]), ["c", "a", "b"], "only we moved them")
        XCTAssertEqual(met([b, a, c], [c, a, b], [a, b, c]), ["b", "a", "c"], "both did: the newer's")
        XCTAssertEqual(met([a, b, c], [a, new, b, c], [a, b, c]), ["a", "n", "b", "c"], "a new one after the one it follows")
        XCTAssertEqual(met([a, b], [new], nil), ["a", "b", "n"], "no base: added after")
    }

    /// Kept here with the folder that held it deleted there: at the top.
    func testAFolderMadeInOneDeletedThereIsAtTheTop() {
        let docs = folder("Docs"), new = folder("New", in: docs.id)
        let met = ICloudMerge.merge(folders: [], ours: [docs, new], base: [docs], theirsNewer: true, pins: [])
        XCTAssertEqual(met.map(\.name), ["New"])
        XCTAssertNil(met[0].parent)
    }

    // MARK: - a device that knows no rows

    /// The iPhone's list has neither rows nor folders, and a pin made here
    /// isn't in it: both stay as they are here, and its own changes come.
    func testAnIPhonesListWithNoRowsKeepsOursAndWhatWasPinnedHere() async {
        let work = folder("Work"), filed = pin("w", in: work.id), square = pin("s")
        let (mac, engine, sync) = await agreed([square, filed], [work])
        engine.accepts = false
        mac.pinList[first]!.append(pin("mine", in: work.id))
        sync.publish()
        engine.saved = []
        let phone = """
            [{"home":"https://s.example/","id":"\(square.id.uuidString)","letter":"s","title":"s"},
             {"home":"https://w.example/","id":"\(filed.id.uuidString)","letter":"w","name":"Work mail","title":"w"},
             {"home":"https://p.example/","id":"\(UUID().uuidString)","letter":"p","title":"p"}]
            """
        sync.conflict(pinsKey, serverData: Data(phone.utf8), serverAt: ahead(60), fields: nil)
        XCTAssertEqual(letters(mac).sorted(), ["mine", "p", "s", "w"])
        let pins = Dictionary(mac.pins(first).map { ($0.letter, $0) }, uniquingKeysWith: { a, _ in a })
        XCTAssertEqual(pins["w"]?.name, "Work mail")
        XCTAssertEqual(pins["w"]?.folder, work.id, "still in its folder")
        XCTAssertEqual(pins["w"]?.listed, true)
        XCTAssertEqual(pins["mine"]?.folder, work.id)
        XCTAssertNil(pins["s"]?.listed)
        XCTAssertEqual(engine.saved, [pinsKey], "the rows go back up with it")
    }

    /// The last row of a space made a square again on one Mac: its list says
    /// nothing of rows any more, as an iPhone's doesn't, and the other Mac
    /// kept its row and sent it back.
    func testTheLastRowMadeASquareIsASquareOnTheOtherMacToo() async throws {
        let folder = temporary()
        let one = FakeMac(), two = FakeMac()
        one.pinList[first] = [pin("r", row: true), pin("s")]
        let a = device(one, folder), b = device(two, folder)
        for mac in [a, b] {
            mac.sync.turnOn()
            await mac.sync.join()
            mac.engine.flush()
        }
        XCTAssertEqual(two.pins(first).map(\.listed), [true, nil])
        one.pinList[first]![0].listed = nil
        a.sync.publish()
        a.engine.flush()
        for _ in 0..<2 {
            for mac in [b, a] {
                try await mac.engine.fetch()
                mac.sync.publish()
                mac.engine.flush()
            }
        }
        XCTAssertEqual(one.pins(first).map(\.listed), [nil, nil])
        XCTAssertEqual(two.pins(first).map(\.listed), [nil, nil])
        a.sync.turnOff()
        b.sync.turnOff()
    }

    // MARK: - a split's id

    /// A split is given a new id by each window that reads it back, so a Mac
    /// that was only opened and quit had "changed" both its pins, and that
    /// put back the split somebody unpinned on another Mac.
    func testASplitOnlyReadBackDoesntUndoAnUnpinning() async throws {
        let cloud = temporary(), one = FakeMac(), two = FakeMac()
        let split = paired(pin("p", row: true), pin("q", row: true))
        one.pinList[first] = ["a", "b", "c"].map { pin($0) } + split
        let a = device(one, cloud), b = device(two, cloud)
        defer { [a, b].forEach { $0.sync.turnOff() } }
        try await start([a, b])
        two.pinList[first] = Array(two.pins(first).prefix(3)) + paired(split[0], split[1])
        b.sync.publish()
        one.pinList[first]!.removeLast(2)
        a.sync.publish()
        a.engine.flush()
        try await settle([a, b], "after the split was unpinned")
        XCTAssertEqual(letters(one), ["a", "b", "c"])
        XCTAssertEqual(letters(two), ["a", "b", "c"], "the pins two only had under another id")
    }

    /// Each Mac's windows have an id of their own for the same split:
    /// nothing goes up for it, and neither list is touched.
    func testTwoMacsNeverTakeTurnsWithASplitsId() async throws {
        let cloud = temporary(), one = FakeMac(), two = FakeMac()
        one.pinList[first] = [pin("a")] + paired(pin("p", row: true), pin("q", row: true))
        let macs = [device(one, cloud), device(two, cloud)]
        defer { macs.forEach { $0.sync.turnOff() } }
        try await start(macs)
        for _ in 0..<3 {
            for (mac, side) in zip([one, two], macs) {
                mac.pinList[first] = [mac.pins(first)[0]] + paired(mac.pins(first)[1], mac.pins(first)[2])
                side.sync.publish()
                XCTAssertEqual(side.engine.flush().filter { $0.hasPrefix("pin") }, [], "an id alone is nothing to say")
            }
        }
        let ids = [one, two].map { $0.pins(first)[1].pair }
        // A name does go, and the split is still each Mac's own.
        one.pinList[first]![1].name = "Pea"
        try await settle(macs, "after a name")
        XCTAssertEqual(two.pins(first)[1].name, "Pea")
        XCTAssertEqual([one, two].map { $0.pins(first)[1].pair }, ids)
    }

    /// Which pins stand together is a change, whatever the ids.
    func testASplitMadeOrTakenApartIsAChange() {
        let a = pin("a"), b = pin("b"), c = pin("c")
        let pair = paired(a, b)
        func met(_ theirs: [PinDef], _ ours: [PinDef], _ base: [PinDef]) -> [[String]] {
            let out = ICloudMerge.merge(pins: theirs, ours: ours, base: base, theirsNewer: false)
            return Dictionary(grouping: out.filter { $0.pair != nil }, by: \.pair).values.map { $0.map(\.letter) }
        }
        XCTAssertEqual(met(pair + [c], [a, b, c], [a, b, c]), [["a", "b"]], "made there")
        XCTAssertEqual(met([a, b, c], paired(a, b) + [c], pair + [c]), [], "taken apart there, and only read back here")
        XCTAssertEqual(met(paired(a, b) + [c], [a] + paired(b, c), pair + [c]), [["b", "c"]], "another one made here")
    }

    // MARK: - pins shown in every space

    /// Favorites turned on: four of a space's six pins are shown in every
    /// space of that Mac now, a list that stays there. The other Mac read
    /// two pins as a list that lost most, and sent the four back; they were
    /// left out again; and so on for as long as both ran.
    func testPinsShownInEverySpaceStayInTheirSpaceElsewhere() async throws {
        let cloud = temporary(), one = FakeMac(), two = FakeMac()
        one.pinList[first] = ["g", "h", "i", "j"].map { pin($0) } + [pin("r", row: true), pin("s", row: true)]
        let macs = [device(one, cloud), device(two, cloud)]
        defer { macs.forEach { $0.sync.turnOff() } }
        try await start(macs)
        let taken = Array(one.pins(first).prefix(4))
        one.everySpace = taken
        one.pinList[first]!.removeFirst(4)
        for side in macs {
            side.sync.publish()
            XCTAssertEqual(side.engine.flush().filter { $0.hasPrefix("pin") }, [], "nothing was pinned or unpinned")
        }
        // A pin more on the other Mac goes where it stands there.
        two.pinList[first]!.insert(pin("new"), at: 4)
        try await settle(macs, "after a pin more")
        XCTAssertEqual(letters(one), ["new", "r", "s"], "the four aren't this space's here")
        XCTAssertEqual(letters(two), ["g", "h", "i", "j", "new", "r", "s"])
        // Taken off here, it is unpinned there.
        one.everySpace.removeFirst()
        try await settle(macs, "after one was unpinned")
        XCTAssertEqual(letters(two), ["h", "i", "j", "new", "r", "s"])
        XCTAssertEqual(one.everySpace.map(\.letter), ["h", "i", "j"])
    }

    /// The copies a space had of a page shown in every space now, each with
    /// an id of its own (Pins.gather), stay on the other Mac too.
    func testACopyOfAPageShownInEverySpaceStaysElsewhere() async throws {
        let cloud = temporary(), one = FakeMac(), two = FakeMac()
        one.pinList[first] = [pin("g"), pin("r", row: true)]
        let macs = [device(one, cloud), device(two, cloud)]
        defer { macs.forEach { $0.sync.turnOff() } }
        try await start(macs)
        one.everySpace = [pin("g")]
        one.pinList[first]!.removeFirst()
        try await settle(macs, "after it was gathered")
        XCTAssertEqual(letters(two), ["g", "r"])
        XCTAssertEqual(letters(one), ["r"])
    }

    /// At a launch, a space whose every pin is shown in all of them isn't a
    /// list that didn't load.
    func testASpaceLeftWithNoPinsOfItsOwnIsntFilledAtLaunch() async throws {
        let mac = FakeMac(), engine = FakeEngine()
        mac.everySpace = ["g", "h", "i", "j"].map { pin($0) }
        let sync = try launched(mac, engine, [pinsKey: json(mac.everySpace)])
        await until { sync.joined }
        sync.publish()
        XCTAssertEqual(letters(mac), [])
        XCTAssertFalse(engine.saved.contains(pinsKey))
        XCTAssertEqual(upstairs(sync), ["g", "h", "i", "j"])
        sync.turnOff()
    }

    // MARK: - several Macs, in any order

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Three Macs over one folder standing for iCloud, each pinning,
    /// unpinning, renaming, filing and moving, and offering, sending and
    /// fetching whenever: they end with one list, all that was added in it
    /// and none that was taken away, and then nobody writes any more.
    func testThreeMacsInAnyOrderEndWithOneListAndStop() async throws {
        for seed in 1...25 {
            var dice = Dice(state: UInt64(seed))
            let cloud = temporary()
            let macs = (0..<3).map { _ in FakeMac() }
            macs[0].pinList[first] = (1...40).map { pin("s\($0)", row: $0 > 20) }
            macs[0].folderList[first] = (1...12).map { folder("f\($0)") }
            let devices = macs.map { device($0, cloud) }
            for one in devices {
                one.sync.turnOn()
                await one.sync.join()
                one.engine.flush()
            }
            for one in devices { try await one.engine.fetch() }
            var pins = Set(letters(macs[0])), folders = Set(names(macs[0]))
            var unpinned = Set<String>(), deleted = Set<String>()
            // Even numbers are only ever renamed and moved, odd ones only
            // taken away: a change beats a deletion, whichever came first.
            func even(_ name: String) -> Bool { Int(name.dropFirst())! % 2 == 0 }
            for step in 100..<180 {
                let n = Int.random(in: 0..<3, using: &dice), mac = macs[n], one = devices[n]
                switch Int.random(in: 0..<12, using: &dice) {
                case 0, 1:
                    let new = pin("n\(step)", in: Bool.random(using: &dice) ? mac.pinFolders(first).randomElement(using: &dice)?.id : nil)
                    pins.insert("n\(step)")
                    mac.pinList[first]!.insert(new, at: Int.random(in: 0...mac.pins(first).count, using: &dice))
                case 2:
                    guard unpinned.count < 10, let at = mac.pins(first).firstIndex(where: { !even($0.letter) }) else { break }
                    unpinned.insert(mac.pinList[first]!.remove(at: at).letter)
                case 3:
                    guard let at = mac.pins(first).indices.filter({ even(mac.pins(first)[$0].letter) }).randomElement(using: &dice) else { break }
                    if Bool.random(using: &dice) { mac.pinList[first]![at].name = "named \(step)" } else {
                        mac.pinList[first]![at].listed = true
                        mac.pinList[first]![at].folder = mac.pinFolders(first).randomElement(using: &dice)?.id
                    }
                case 4: mac.pinList[first]!.swapAt(0, mac.pins(first).count - 1)
                case 5:
                    folders.insert("n\(step)")
                    mac.folderList[first]!.append(folder("n\(step)", in: mac.pinFolders(first).randomElement(using: &dice)?.id))
                case 6:
                    guard deleted.count < 4, let at = mac.pinFolders(first).firstIndex(where: { !even($0.name) }) else { break }
                    let gone = PinTree.removing(mac.pinFolders(first)[at].id, folders: mac.pinFolders(first), pins: [])
                    deleted.insert(mac.pinFolders(first)[at].name)
                    // What was in it is moved up, a change of its own.
                    mac.folderList[first] = gone.folders
                case 7, 8: one.sync.publish()
                case 9: try await one.engine.fetch()
                default: one.engine.flush()
                }
            }
            var quiet = false
            for _ in 0..<12 where !quiet {
                quiet = true
                for one in devices {
                    try await one.engine.fetch()
                    one.sync.publish()
                    if one.engine.flush().contains(where: { $0.hasPrefix("pin") }) { quiet = false }
                }
            }
            XCTAssertTrue(quiet, "seed \(seed): never settles")
            for mac in macs {
                XCTAssertEqual(mac.pins(first), macs[0].pins(first), "seed \(seed)")
                XCTAssertEqual(mac.pinFolders(first), macs[0].pinFolders(first), "seed \(seed)")
                XCTAssertEqual(letters(mac).sorted(), pins.subtracting(unpinned).sorted(), "seed \(seed)")
                XCTAssertTrue(folders.subtracting(deleted).isSubset(of: names(mac)), "seed \(seed): a folder nobody deleted is gone")
            }
            for one in devices { one.sync.turnOff() }
        }
    }
}

/// Settings kept nowhere. A test with several Macs gives each its own, and
/// a settings file for each fills the service that keeps them for every app.
final class SettingsInMemory: UserDefaults, @unchecked Sendable {
    nonisolated(unsafe) private var values: [String: Any] = [:]

    init() { super.init(suiteName: nil)! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}
