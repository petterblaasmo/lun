import CloudKit
import Foundation
import XCTest
@testable import Search

/// The nets under Sync with iCloud: a list short of several spaces deletes
/// none, what the person deleted from iCloud isn't put back there, and what
/// iCloud says no to is said and offered again. CloudKit never runs here.
/// `Cloud` stands for it and answers as it does: a save over a version the
/// sender hasn't read is refused, so is one of a record that is gone, and
/// so is every one while there is no zone.
@MainActor
final class ICloudNetsTests: XCTestCase {
    private typealias FakeMac = ICloudSyncTests.FakeMac

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - stand-ins

    /// One person's iCloud.
    @MainActor
    final class Cloud {
        struct Item {
            var data: Data
            var at: Date
            /// By iCloud's own clock: when it was first there, and last saved.
            var made: Date
            var saved: Date
        }

        /// Which zone this is, counted from the first; nil while there is none.
        private(set) var zone: Int?
        private(set) var zonesMade = 0
        private(set) var items: [String: Item] = [:]
        /// What a save is told while there is no zone.
        var goneAs: CKError.Code = .zoneNotFound
        /// Why it makes no zone, when it won't.
        var refusesZone: CKError.Code?
        /// The records it has no room for.
        var full: Set<String> = []
        private var clock = Date(timeIntervalSince1970: 1_798_000_000)

        func makeZone() {
            guard zone == nil else { return }
            zonesMade += 1
            zone = zonesMade
        }

        func deleteZone() {
            zone = nil
            items = [:]
        }

        @discardableResult
        func put(_ key: String, _ data: Data, at: Date) -> Item {
            clock += 60
            let item = Item(data: data, at: at, made: items[key]?.made ?? clock, saved: clock)
            items[key] = item
            return item
        }

        func drop(_ key: String) { items[key] = nil }
    }

    /// CKSyncEngine, as far as one device can tell.
    final class Wire: ICloudEngine {
        weak var sync: ICloudSync?
        /// Another account's, when it changes: nothing waiting for the last
        /// one's is kept, nor where it had got to.
        var cloud: Cloud {
            didSet {
                zoneDue = false
                due = []
                known = nil
                seen = [:]
            }
        }
        /// Waiting to be made, from this run or kept from the last.
        var zoneDue = false
        private(set) var due: [String] = []
        /// Every record handed to it since this was last emptied.
        var asked: [String] = []
        var offline = false
        private(set) var fetches = 0
        /// The zone it last fetched from or saved to, and each record as it
        /// last had it.
        private var known: Int?
        private var seen: [String: Date] = [:]

        init(_ cloud: Cloud) { self.cloud = cloud }

        func makesZone(_ may: Bool) { zoneDue = may }
        func save(_ keys: [String]) {
            asked += keys
            for key in keys where !due.contains(key) { due.append(key) }
        }
        func unsent() -> Set<String> { Set(due) }
        func delete(_ keys: [String]) {
            for key in keys {
                due.removeAll { $0 == key }
                cloud.drop(key)
            }
        }

        func fetch() async throws {
            fetches += 1
            if offline { throw CKError(.networkFailure) }
            guard let zone = cloud.zone else {
                if known != nil { known = nil; sync?.zoneGone() }
                return
            }
            if known != zone { seen = [:] }
            known = zone
            let new = cloud.items.filter { seen[$0.key] != $0.value.saved }.sorted { $0.key < $1.key }
            for (key, item) in new { seen[key] = item.saved }
            sync?.received(new.map { ($0.key, $0.value.data, $0.value.at, fields($0.key, $0.value)) }, gone: [])
        }

        func send() async throws { flush() }

        /// Everything waiting, sent: the zone first, as CKSyncEngine does.
        func flush() {
            for _ in 0..<5 {
                if zoneDue {
                    zoneDue = false
                    if let code = cloud.refusesZone { sync?.zoneRefused(CKError(code)) } else { cloud.makeZone() }
                }
                guard !due.isEmpty, let sync else { return }
                let keys = due
                due = []
                var took: [(key: String, fields: Data?, data: Data?)] = []
                var refused: [(key: String, error: CKError)] = []
                for key in keys {
                    guard let out = sync.outgoing(key) else { continue }
                    guard cloud.zone != nil else { refused.append((key, CKError(cloud.goneAs))); continue }
                    let mine = out.fields.flatMap(saved)
                    if let theirs = cloud.items[key], theirs.saved != mine {
                        refused.append((key, CKError(.serverRecordChanged, userInfo: [
                            CKRecordChangedErrorServerRecordKey: record(key, theirs),
                        ])))
                    } else if cloud.items[key] == nil, mine != nil {
                        refused.append((key, CKError(.unknownItem)))
                    } else if cloud.full.contains(key) {
                        refused.append((key, CKError(.quotaExceeded)))
                    } else {
                        let item = cloud.put(key, out.data, at: out.at)
                        seen[key] = item.saved
                        known = cloud.zone
                        took.append((key, fields(key, item), out.data))
                    }
                }
                sync.answered(saved: took, refused: refused)
            }
        }

        func eraseZone() async throws {
            if offline { throw CKError(.networkFailure) }
            cloud.deleteZone()
        }

        func account() async -> ICloudSync.Account { .signedIn }
        func close() { sync = nil }

        // A record's fields with iCloud's dates in them, which only the
        // server sets: written over as CKRecord archives them.
        private func fields(_ key: String, _ item: Cloud.Item) -> Data {
            let zone = CKRecordZone.ID(zoneName: ICloudSync.zoneName, ownerName: CKCurrentUserDefaultName)
            let record = CKRecord(recordType: ICloudSync.recordType, recordID: CKRecord.ID(recordName: key, zoneID: zone))
            let coder = NSKeyedArchiver(requiringSecureCoding: true)
            record.encodeSystemFields(with: coder)
            coder.encode(item.made as NSDate, forKey: "RecordCtime")
            coder.encode(item.saved as NSDate, forKey: "RecordMtime")
            coder.finishEncoding()
            return coder.encodedData
        }

        private func record(_ key: String, _ item: Cloud.Item) -> CKRecord {
            let record = opened(fields(key, item))!
            record.encryptedValues["data"] = item.data as NSData
            record["at"] = item.at as NSDate
            return record
        }

        private func opened(_ fields: Data) -> CKRecord? {
            guard let coder = try? NSKeyedUnarchiver(forReadingFrom: fields) else { return nil }
            coder.requiresSecureCoding = true
            defer { coder.finishDecoding() }
            return CKRecord(coder: coder)
        }

        private func saved(_ fields: Data) -> Date? { opened(fields)?.modificationDate }
    }

    private func settings() -> UserDefaults { SettingsInMemory() }

    private func temporary() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// A Mac over `cloud`. `engines`: every engine it makes, the last one
    /// the one in use.
    @MainActor
    private final class Device {
        let mac: ICloudSyncTests.FakeMac
        var engines: [Wire] = []
        var sync: ICloudSync!
        var engine: Wire { engines.last! }
        init(_ mac: ICloudSyncTests.FakeMac) { self.mac = mac }
    }

    private func device(_ mac: FakeMac, _ cloud: Cloud, file: URL? = nil, defaults: UserDefaults? = nil,
                        waiting: Bool = false) -> Device {
        let device = Device(mac)
        device.sync = ICloudSync(local: mac, defaults: defaults ?? settings(), file: file, available: true) { [weak device] owner, _ in
            let engine = Wire(cloud)
            engine.zoneDue = waiting
            engine.sync = owner
            device?.engines.append(engine)
            return engine
        }
        return device
    }

    /// One that has joined and sent what it has.
    private func joined(_ mac: FakeMac, _ cloud: Cloud, file: URL? = nil, defaults: UserDefaults? = nil) async -> Device {
        let device = self.device(mac, cloud, file: file, defaults: defaults)
        device.sync.turnOn()
        await device.sync.join()
        XCTAssertTrue(device.sync.joined)
        device.engine.flush()
        device.engine.asked = []
        return device
    }

    /// The same Mac at its next launch, sync on.
    private func launched(_ mac: FakeMac, _ cloud: Cloud, file: URL, waiting: Bool = false) -> Device {
        let defaults = settings()
        defaults.set(true, forKey: ICloudSync.onKey)
        let device = self.device(mac, cloud, file: file, defaults: defaults, waiting: waiting)
        device.sync.start()
        return device
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    private func json<T: Encodable>(_ value: T) -> Data { ICloudMerge.encode(value)! }

    private func space(_ name: String, _ colour: Int = 1) -> Space { Space(id: UUID(), name: name, colour: colour) }

    /// The names in the list iCloud has.
    private func upstairs(_ cloud: Cloud) -> [String] {
        cloud.items["spaces"].flatMap { ICloudMerge.decode([Space].self, $0.data) }?.map(\.name) ?? []
    }

    private func said(_ device: Device) -> String { device.sync.summary(folderSyncOn: false, otherwise: "off") }

    // MARK: - a list short of several spaces

    /// Two spaces missing at once from another Mac's list, one changed and
    /// one new in it. Each missing one was deleted here, with its tabs, its
    /// pins and its sign-ins. A device that hadn't read its own list writes
    /// one like it; what it adds and changes is still its own.
    func testAListShortOfSeveralSpacesDeletesNone() async throws {
        let work = space("Work"), play = space("Play", 2), study = space("Study", 3), new = space("New", 4)
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), work, play, study]
        let here = await joined(mac, cloud)
        var red = study
        red.colour = 7
        // Its clock is ahead of ours.
        let theirs = Date(timeIntervalSinceNow: 300)
        cloud.put("spaces", json([Space.first(), red, new].map(ICloudMerge.forCloud)), at: theirs)
        try await here.engine.fetch()
        XCTAssertEqual(mac.spaceList.map(\.name), ["Personal", "Work", "Play", "Study", "New"])
        XCTAssertEqual(mac.spaceList.first { $0.id == study.id }?.colour, 7, "changed there")
        here.engine.flush()
        XCTAssertEqual(upstairs(cloud), ["Personal", "Work", "Play", "Study", "New"], "and the others get them back")
        XCTAssertGreaterThan(try XCTUnwrap(cloud.items["spaces"]).at, theirs,
                             "stamped after it, for a device that goes by the latest")
        here.sync.turnOff()
    }

    /// One space deleted on another Mac still goes here, and isn't sent back.
    func testOneSpaceDeletedOnAnotherMacStillGoes() async throws {
        let work = space("Work"), play = space("Play", 2)
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), work, play]
        let here = await joined(mac, cloud)
        cloud.put("spaces", json([Space.first(), play].map(ICloudMerge.forCloud)), at: Date(timeIntervalSinceNow: 5))
        try await here.engine.fetch()
        XCTAssertEqual(mac.spaceList.map(\.name), ["Personal", "Play"])
        // And the only other one, which leaves the list a new Lun has.
        cloud.put("spaces", json([Space.first()].map(ICloudMerge.forCloud)), at: Date(timeIntervalSinceNow: 10))
        try await here.engine.fetch()
        XCTAssertEqual(mac.spaceList.map(\.name), ["Personal"])
        here.engine.flush()
        XCTAssertEqual(upstairs(cloud), ["Personal"])
        here.sync.turnOff()
    }

    /// No spaces at all is a list that didn't read: there is always one.
    func testAnEmptyListOfSpacesDeletesNone() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        cloud.put("spaces", Data("[]".utf8), at: Date(timeIntervalSinceNow: 5))
        try await here.engine.fetch()
        XCTAssertEqual(mac.spaceList.map(\.name), ["Personal", "Work"])
        here.engine.flush()
        XCTAssertEqual(upstairs(cloud), ["Personal", "Work"])
        here.sync.turnOff()
    }

    /// Two Macs and a list that lost three spaces: both keep all of them,
    /// and nobody goes on answering.
    func testTwoMacsKeepWhatALostListLacks() async throws {
        let list = [Space.first(), space("Work"), space("Play", 2), space("Study", 3)]
        let one = FakeMac(), other = FakeMac(), cloud = Cloud()
        one.spaceList = list
        let a = await joined(one, cloud), b = await joined(other, cloud)
        XCTAssertEqual(other.spaceList.map(\.id), list.map(\.id))
        cloud.put("spaces", json([Space.first()].map(ICloudMerge.forCloud)), at: Date(timeIntervalSinceNow: 5))
        for _ in 0..<3 {
            for device in [a, b] {
                try await device.engine.fetch()
                device.engine.flush()
            }
        }
        for mac in [one, other] { XCTAssertEqual(mac.spaceList.map(\.id), list.map(\.id)) }
        for device in [a, b] {
            device.engine.asked = []
            try await device.engine.fetch()
            device.sync.publish()
            XCTAssertEqual(device.engine.asked, [], "at rest")
            device.sync.turnOff()
        }
    }

    /// The rule by itself: what was deleted here stays deleted whatever the
    /// list lacks, and the order is ours.
    func testALostListLeavesWhatWasDeletedHere() {
        let work = space("Work"), play = space("Play", 2), study = space("Study", 3), gone = space("Gone", 4)
        let base = [Space.first(), work, play, study, gone]
        for newer in [true, false] {
            let met = ICloudMerge.merge(spaces: [study, gone, Space.first()], ours: [Space.first(), work, play, study],
                                        base: base, theirsNewer: newer)
            XCTAssertEqual(met.map(\.name), ["Personal", "Work", "Play", "Study"], "newer: \(newer)")
        }
        // The first is never counted: any space can go, and it comes back
        // by itself where it is the home.
        XCTAssertEqual(ICloudMerge.merge(spaces: [play], ours: [Space.first(), work, play], base: [Space.first(), work, play],
                                         theirsNewer: true).map(\.name), ["Play"])
    }

    /// Two spaces, and each Mac deleted another one of them, away from the
    /// other: neither meant to be left with none. The list that came of it
    /// was empty, and the space Lun then makes went up with no pins over the
    /// first one's.
    func testTwoSpacesEachDeletedOnOneMacBothStay() async throws {
        // Personal's home is neither of the two, so nothing puts one back.
        Profiles.shared.rehome(Profile.personalID, to: UUID())
        defer { Profiles.shared.rehome(Profile.personalID, to: Space.firstID) }
        let one = FakeMac(), two = FakeMac(), cloud = Cloud()
        let me = Space.first(), work = space("Work")
        func pin(_ name: String) -> PinDef { PinDef(id: UUID(), letter: name, home: "https://\(name).example/", title: name) }
        one.spaceList = [me, work]
        one.pinList = [me.id: [pin("bank"), pin("mail")], work.id: [pin("jira")]]
        let all = one.pinList
        let a = await joined(one, cloud)
        let b = await joined(two, cloud)
        XCTAssertEqual(two.spaceList.map(\.id), [me.id, work.id])
        two.spaceList = [work]
        two.pinList[me.id] = nil
        one.spaceList = [me]
        one.pinList[work.id] = nil
        for device in [a, b, a, b, a, b] {
            device.sync.publish()
            device.engine.flush()
            try await device.engine.fetch()
        }
        for mac in [one, two] {
            XCTAssertEqual(Set(mac.spaceList.map(\.id)), [me.id, work.id])
            XCTAssertEqual(mac.pinList, all, "with the pins they had")
        }
        a.sync.turnOff()
        b.sync.turnOff()
    }

    /// The rule by itself: with one left on either side, a deletion stands.
    func testOnlyAnEmptyListBringsSpacesBack() {
        let work = space("Work"), play = space("Play", 2), base = [Space.first(), work, play]
        func met(_ theirs: [Space], _ ours: [Space]) -> Set<String> {
            Set(ICloudMerge.merge(spaces: theirs, ours: ours, base: base, theirsNewer: true).map(\.name))
        }
        XCTAssertEqual(met([Space.first(), work], [play]), ["Personal", "Work", "Play"])
        XCTAssertEqual(met([Space.first(), work], [work, play]), ["Work"])
    }

    // MARK: - Lun's data deleted from iCloud

    /// The first Mac there is makes the zone, and only once.
    func testTheFirstMacMakesTheZone() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        XCTAssertEqual(cloud.zonesMade, 1)
        XCTAssertEqual(upstairs(cloud), ["Personal", "Work"])
        XCTAssertTrue(here.sync.on)
        here.sync.turnOff()
    }

    /// Deleted on another device while this Mac had something waiting: what
    /// it sends is refused, and it turns off.
    func testWhatWasWaitingDoesntPutDeletedDataBack() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        mac.spaceList.append(space("Made offline", 2))
        here.sync.publish()
        cloud.deleteZone()
        here.engine.flush()
        gone(here, cloud)
        XCTAssertEqual(mac.spaceList.count, 3, "what is on this Mac stays")
    }

    /// The same for a Mac that lost its place in iCloud (CKSyncEngine's
    /// state, not kept or not read by this macOS) while Lun was closed: it
    /// started as if there had never been a zone, made one, and put
    /// everything it has back.
    func testAMacThatLostItsPlaceDoesntMakeADeletedZoneAgain() async throws {
        let mac = FakeMac(), cloud = Cloud(), file = temporary()
        mac.spaceList = [Space.first(), space("Work")]
        let before = await joined(mac, cloud, file: file)
        before.sync.flush()
        XCTAssertNil(before.sync.ledger.state, "no place kept")
        cloud.deleteZone()

        mac.spaceList.append(space("Made since", 2))
        let after = launched(mac, cloud, file: file)
        after.engine.flush()
        after.sync.publish()
        after.engine.flush()
        gone(after, cloud)
        XCTAssertEqual(cloud.zonesMade, 1)
    }

    /// The zone still waiting to be made, in the state kept from an earlier
    /// run: taken back by a Mac that has read or written in it since.
    func testAZoneLeftWaitingToBeMadeIsTakenBack() async throws {
        let mac = FakeMac(), cloud = Cloud(), file = temporary()
        mac.spaceList = [Space.first(), space("Work")]
        let before = await joined(mac, cloud, file: file)
        before.sync.engineState(Data("a state".utf8))
        before.sync.flush()
        cloud.deleteZone()

        mac.spaceList.append(space("Made since", 2))
        let after = launched(mac, cloud, file: file, waiting: true)
        after.engine.flush()
        after.sync.publish()
        after.engine.flush()
        gone(after, cloud)
        XCTAssertEqual(cloud.zonesMade, 1)
    }

    /// Deleted in iCloud's own settings on a device, which CloudKit says
    /// with an error of its own: sync stayed on, and nothing went up again.
    func testDataDeletedInICloudsSettingsTurnsSyncOff() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        cloud.goneAs = .userDeletedZone
        cloud.deleteZone()
        mac.spaceList.append(space("Play", 2))
        here.sync.publish()
        here.engine.flush()
        gone(here, cloud)
    }

    /// Deleted, and sync turned on again on another device, while this Mac
    /// was away: the zone is there, and what this Mac had in it is not. It
    /// sent every list again as new ones. It turns off, as it would have
    /// had it been awake.
    func testAZoneMadeAgainElsewhereIsNotFilledFromHere() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        mac.pinList[Space.firstID] = [PinDef(id: UUID(), letter: "a", home: "https://a.example/", title: "a")]
        let here = await joined(mac, cloud)
        cloud.deleteZone()
        cloud.makeZone()
        cloud.put("settings", json(SharedSettings(engine: "kagi", custom: "", suggest: "", look: "dark")), at: Date())
        mac.spaceList.append(space("Play", 2))
        here.sync.publish()
        here.engine.flush()
        XCTAssertEqual(cloud.items.keys.sorted(), ["settings"], "only what the other device put there")
        XCTAssertFalse(here.sync.on)
        XCTAssertEqual(said(here), ICloudSync.deletedElsewhere)
    }

    /// The same, seen when the other device's lists come: a list made after
    /// the one this Mac had can only be in a new zone.
    func testAZoneMadeAgainElsewhereIsSeenWhenItIsRead() async throws {
        let mac = FakeMac(), cloud = Cloud()
        let work = space("Work")
        mac.spaceList = [Space.first(), work]
        let here = await joined(mac, cloud)
        cloud.deleteZone()
        cloud.makeZone()
        cloud.put("spaces", json([Space.first(), space("New start", 5)].map(ICloudMerge.forCloud)), at: Date(timeIntervalSinceNow: 5))
        try await here.engine.fetch()
        here.engine.flush()
        XCTAssertEqual(upstairs(cloud), ["Personal", "New start"], "nothing of this Mac's put back")
        XCTAssertEqual(mac.spaceList.map(\.id), [Space.firstID, work.id], "and nothing here changed")
        XCTAssertFalse(here.sync.on)
        XCTAssertEqual(said(here), ICloudSync.deletedElsewhere)
    }

    /// A record that is deleted by itself (a device's tabs, a part of a
    /// long list of bookmarks) says nothing about the rest: sent as new.
    func testARecordDeletedByItselfIsSentAgain() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.tabs = [DeviceTabs.Page(url: "https://a.example/", title: "A")]
        let here = await joined(mac, cloud)
        let key = here.sync.ledger.deviceKey
        XCTAssertNotNil(cloud.items[key])
        cloud.drop(key)
        mac.tabs.append(DeviceTabs.Page(url: "https://b.example/", title: "B"))
        here.sync.publish()
        here.engine.flush()
        XCTAssertNotNil(cloud.items[key])
        XCTAssertTrue(here.sync.on)
        here.sync.turnOff()
    }

    /// Signed in to iCloud as somebody else: that iCloud has no zone yet.
    /// None was made in it, and sync turned off over data nobody deleted.
    func testAnotherAccountGetsAZoneOfItsOwn() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        let theirs = Cloud()
        here.sync.accountChanged(.signedOut)
        here.engine.cloud = theirs
        here.sync.accountChanged(.signedIn)
        await until { here.sync.joined }
        here.engine.flush()
        XCTAssertTrue(here.sync.on)
        XCTAssertEqual(upstairs(theirs), ["Personal", "Work"])
        here.sync.turnOff()
    }

    /// Delete Lun's data from iCloud, offline: it is all still there, and
    /// the switch only read as off. It says so, and Delete can be pressed
    /// again, once iCloud can be reached.
    func testDeletingOfflineSaysTheDataIsStillThere() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        here.engine.offline = true
        here.sync.erase()
        await until { said(here).contains("still in iCloud") }
        XCTAssertFalse(here.sync.on)
        XCTAssertNotNil(cloud.zone)
        XCTAssertTrue(said(here).contains("still in iCloud"), said(here))

        here.sync.erase()
        await until { cloud.zone == nil && said(here) == "off" }
        XCTAssertNil(cloud.zone, "gone at the second try")
        XCTAssertEqual(said(here), "off", "and nothing more to say")
        XCTAssertEqual(cloud.zonesMade, 1)
        XCTAssertEqual(mac.spaceList.count, 2)
    }

    /// Lun quit before the data was gone: still said, and still offered,
    /// at the next launch, until it is gone or sync is on again.
    func testADeletionCutShortIsStillSaidAtTheNextLaunch() async throws {
        let mac = FakeMac(), cloud = Cloud(), before = settings(), defaults = settings()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud, defaults: before)
        XCTAssertFalse(here.sync.eraseDue)
        here.engine.offline = true
        here.sync.erase()
        XCTAssertTrue(here.sync.eraseDue)
        XCTAssertTrue(said(here).contains("Deleting"), said(here))

        // As the next launch finds it, with no answer yet.
        for key in [ICloudSync.onKey, ICloudSync.askedKey, ICloudSync.offKey, ICloudSync.eraseKey] {
            defaults.set(before.object(forKey: key), forKey: key)
        }
        let next = device(mac, cloud, defaults: defaults)
        next.sync.start()
        XCTAssertFalse(next.sync.on)
        XCTAssertFalse(next.sync.isScheduled)
        XCTAssertTrue(next.sync.eraseDue, "Delete is offered")
        XCTAssertTrue(said(next).contains("in iCloud"), said(next))

        next.sync.turnOn()
        XCTAssertFalse(next.sync.eraseDue)
        XCTAssertNil(defaults.object(forKey: ICloudSync.eraseKey))
        XCTAssertNil(next.sync.offReason)
        await next.sync.join()
        next.sync.turnOff()
        XCTAssertEqual(said(next), "off")
        XCTAssertNotNil(cloud.zone, "and nothing deleted it by itself")
    }

    /// Each answer by itself.
    func testWhatICloudsAnswersMean() {
        for key in ["spaces", "settings", "bookmarks", "pins.\(UUID())", "pinfolders.\(UUID())"] {
            XCTAssertEqual(ICloudAnswer.to(.unknownItem, saving: key, known: true), .zoneGone, key)
            XCTAssertEqual(ICloudAnswer.to(.unknownItem, saving: key, known: false), .sendAsNew, key)
        }
        for key in ["device.A", "history.A", "bookmarks.2", "bookmarks.11"] {
            XCTAssertEqual(ICloudAnswer.to(.unknownItem, saving: key, known: true), .sendAsNew, key)
        }
        for code in [CKError.Code.zoneNotFound, .userDeletedZone] {
            XCTAssertEqual(ICloudAnswer.to(code, saving: "device.A", known: true), .zoneGone)
        }
        XCTAssertEqual(ICloudAnswer.to(.zoneNotFound, saving: "spaces", known: false, zone: false), .noZone)
        XCTAssertEqual(ICloudAnswer.to(.userDeletedZone, saving: "spaces", known: false, zone: false), .zoneGone)
        XCTAssertEqual(ICloudAnswer.to(.serverRecordChanged, saving: "spaces", known: true), .conflict)
        // What CKSyncEngine tries again by itself, as Apple's own sample has it.
        for code: CKError.Code in [.networkFailure, .networkUnavailable, .serviceUnavailable, .zoneBusy, .notAuthenticated, .operationCancelled] {
            XCTAssertEqual(ICloudAnswer.to(code, saving: "spaces", known: true), .waits)
        }
        XCTAssertEqual(ICloudAnswer.to(.quotaExceeded, saving: "spaces", known: true), .refused)
    }

    /// Off, saying why, with nothing put back.
    private func gone(_ device: Device, _ cloud: Cloud, line: UInt = #line) {
        XCTAssertNil(cloud.zone, "not made again", line: line)
        XCTAssertEqual(cloud.items.keys.sorted(), [], "nothing put back", line: line)
        XCTAssertFalse(device.sync.on, line: line)
        XCTAssertFalse(device.sync.isScheduled, line: line)
        XCTAssertEqual(said(device), ICloudSync.deletedElsewhere, line: line)
    }

    /// A first Mac whose iCloud won't have the zone (a full one): every
    /// record is told there is none, as when it was deleted, and sync went
    /// off with "deleted on another device". Nobody had.
    func testAZoneICloudWontMakeIsntOneSomebodyDeleted() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        cloud.refusesZone = .quotaExceeded
        let here = await joined(mac, cloud)
        XCTAssertTrue(here.sync.on)
        XCTAssertTrue(said(here).contains("iCloud is full"), said(here))
        here.engine.asked = []
        here.sync.caughtUp()
        XCTAssertEqual(here.engine.asked, [], "not asked again at once")

        cloud.refusesZone = nil
        here.sync.caughtUp(now: later(16))
        here.engine.flush()
        XCTAssertEqual(cloud.zonesMade, 1)
        XCTAssertEqual(upstairs(cloud), ["Personal", "Work"])
        XCTAssertFalse(said(here).contains("full"), said(here))
        XCTAssertEqual(mac.spaceList.count, 2)
        here.sync.turnOff()
    }

    /// A record without the field this Lun reads: a newer one may keep the
    /// list elsewhere. It was passed over, and written over at the next
    /// change here.
    func testARecordWithNoDataIsNotWrittenOver() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        let record = CKRecord(recordType: ICloudSync.recordType)
        XCTAssertEqual(CloudKitEngine.contents(record).data, Data())
        cloud.put("spaces", CloudKitEngine.contents(record).data, at: Date(timeIntervalSinceNow: 5))
        try await here.engine.fetch()
        mac.spaceList.append(space("Play", 2))
        here.sync.publish()
        here.engine.flush()
        XCTAssertEqual(cloud.items["spaces"]?.data, Data())
        XCTAssertEqual(mac.spaceList.count, 3)
        XCTAssertTrue(said(here).contains("from a newer Lun"), said(here))
        // A kind of record this Lun doesn't know is nothing to it at all.
        here.sync.received([("later.1", Data(), Date(), nil)], gone: [])
        XCTAssertNil(here.sync.ledger.values["later.1"])
        here.sync.turnOff()
    }

    // MARK: - what iCloud says no to

    private func later(_ minutes: Double) -> Date { Date(timeIntervalSinceNow: minutes * 60) }

    /// iCloud full as this Mac joined: CKSyncEngine drops a save it won't
    /// try again, so the spaces waited for the next launch, or the next
    /// change to them. The line under the switch named no list, and stayed
    /// after they were in.
    func testWhatICloudRefusedIsOfferedAgainAndSaidUntilItIsIn() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        mac.tabs = [DeviceTabs.Page(url: "https://a.example/", title: "A")]
        cloud.full = ["spaces"]
        let here = await joined(mac, cloud)
        XCTAssertNotNil(cloud.items[here.sync.ledger.deviceKey])
        XCTAssertTrue(said(here).contains("iCloud is full"), said(here))

        mac.tabs.append(DeviceTabs.Page(url: "https://b.example/", title: "B"))
        here.sync.publish()
        here.engine.flush()
        here.sync.caughtUp()
        XCTAssertTrue(said(here).contains("iCloud is full"), "the tabs went up, the spaces still aren't in")
        XCTAssertFalse(here.engine.asked.contains("spaces"), "not asked again at once")

        cloud.full = []
        here.engine.asked = []
        here.sync.caughtUp(now: later(16))
        XCTAssertEqual(here.engine.asked, ["spaces"], "a quarter of an hour on, though nothing changed here")
        here.engine.flush()
        XCTAssertEqual(upstairs(cloud), ["Personal", "Work"])
        XCTAssertFalse(said(here).contains("full"), said(here))
        here.engine.asked = []
        here.sync.caughtUp(now: later(600))
        XCTAssertEqual(here.engine.asked, [], "what is in iCloud isn't sent again")
        here.sync.turnOff()
    }

    /// Refused for good: asked less and less often, never in a loop.
    func testARecordRefusedForGoodIsOfferedLessAndLess() async {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        cloud.full = ["spaces"]
        let here = await joined(mac, cloud)
        var minutes: [Int] = []
        for minute in stride(from: 5, through: 24 * 60, by: 5) {
            here.engine.asked = []
            here.sync.caughtUp(now: later(Double(minute) + 0.5))
            if here.engine.asked.contains("spaces") { minutes.append(minute) }
            here.engine.flush()
        }
        XCTAssertEqual(minutes.first, 15)
        XCTAssertGreaterThanOrEqual(minutes.count, 6)
        XCTAssertLessThanOrEqual(minutes.count, 12)
        let waits = zip(minutes.dropFirst(), minutes).map { $0 - $1 }
        XCTAssertEqual(waits, waits.sorted(), "each wait at least as long as the one before")
        XCTAssertLessThanOrEqual(waits.last ?? 0, 245, "and never longer than four hours")
        here.sync.turnOff()
    }

    /// How long between, and the line for each.
    func testTheWaitsAndTheLinesOfWhatWasRefused() {
        XCTAssertEqual((0..<7).map { ICloudSync.resendWait($0) / 60 }, [15, 30, 60, 120, 240, 240, 240])
        XCTAssertEqual(ICloudSync.resendWait(1_000), 4 * 3600)
        XCTAssertEqual(ICloudSync.upload("spaces", failed: CKError(.quotaExceeded)), "Couldn't send spaces: your iCloud is full")
        XCTAssertEqual(ICloudSync.upload("bookmarks.2", failed: CKError(.limitExceeded)),
                       "Couldn't send bookmarks: too big for iCloud to take in one piece")
        XCTAssertEqual(["device.A", "history.A", "pins.A", "pinfolders.A", "settings"].map(ICloudSync.what),
                       ["open tabs", "last places", "pins", "pin folders", "settings"])
    }

    /// Two refused, one let in: the line goes on, about the other.
    func testTheLineStaysForTheOneStillOutside() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        mac.shared = SharedSettings(engine: "bing", custom: "", suggest: "", look: "dark")
        cloud.full = ["spaces", "settings"]
        let here = await joined(mac, cloud)
        XCTAssertEqual(here.sync.problem, "Couldn't send spaces: your iCloud is full")
        cloud.full = ["settings"]
        here.sync.caughtUp(now: later(16))
        here.engine.flush()
        XCTAssertNotNil(cloud.items["spaces"])
        XCTAssertEqual(here.sync.problem, "Couldn't send settings: your iCloud is full")
        XCTAssertEqual(here.sync.ledger.unsent, ["settings"], "for the next launch too")
        here.sync.turnOff()
    }

    /// What the engine still holds, offline, is its own to send.
    func testWhatTheEngineStillHoldsIsLeftToIt() async {
        let mac = FakeMac(), cloud = Cloud()
        let here = await joined(mac, cloud)
        mac.spaceList.append(space("Work"))
        here.sync.publish()
        here.engine.asked = []
        here.sync.caughtUp(now: later(600))
        XCTAssertEqual(here.engine.asked, [])
        here.sync.turnOff()
    }

    /// A newer list offered while a save was on its way isn't in iCloud
    /// because the older one is.
    func testASaveOfAnOlderListConfirmsNothing() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        mac.spaceList[1].colour = 3
        here.sync.publish()
        let older = try XCTUnwrap(here.sync.outgoing("spaces")).data
        mac.spaceList[1].colour = 4
        here.sync.publish()
        let newer = try XCTUnwrap(here.sync.outgoing("spaces")).data
        here.sync.saved("spaces", fields: nil, data: older)
        XCTAssertEqual(here.sync.ledger.unsent?.contains("spaces"), true, "still to go, at the next launch if not before")
        here.sync.saved("spaces", fields: nil, data: newer)
        XCTAssertEqual(here.sync.ledger.unsent?.contains("spaces"), false)
        here.sync.turnOff()
    }

    /// Offered again with the date it had: what another device chose since
    /// is taken, not written over.
    func testWhatIsOfferedAgainLosesToANewerChoice() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.shared = SharedSettings(engine: "bing", custom: "", suggest: "", look: "dark")
        cloud.full = ["settings"]
        let here = await joined(mac, cloud)
        let chosen = try XCTUnwrap(here.sync.outgoing("settings")).at
        cloud.full = []
        let theirs = SharedSettings(engine: "kagi", custom: "", suggest: "", look: "light")
        cloud.put("settings", json(theirs), at: chosen.addingTimeInterval(60))
        here.engine.asked = []
        here.sync.caughtUp(now: later(16))
        XCTAssertEqual(here.engine.asked, ["settings"])
        XCTAssertEqual(try XCTUnwrap(here.sync.outgoing("settings")).at, chosen)
        here.engine.flush()
        XCTAssertEqual(mac.shared, theirs)
        XCTAssertEqual(cloud.items["settings"].flatMap { ICloudMerge.decode(SharedSettings.self, $0.data) }, theirs)
        // Theirs, here and there: nothing left to send.
        here.engine.asked = []
        here.sync.caughtUp(now: later(600))
        XCTAssertEqual(here.engine.asked, [])
        here.sync.turnOff()
    }

    /// A list a newer Lun wrote and this one can't read stays as it is,
    /// whatever is changed here meanwhile.
    func testAListThisLunCantReadIsNotWrittenOver() async throws {
        let mac = FakeMac(), cloud = Cloud()
        mac.spaceList = [Space.first(), space("Work")]
        let here = await joined(mac, cloud)
        let strange = Data(#"{"spaces":"in another shape"}"#.utf8)
        cloud.put("spaces", strange, at: Date(timeIntervalSinceNow: 5))
        try await here.engine.fetch()
        mac.spaceList.append(space("Play", 2))
        here.sync.publish()
        here.engine.flush()
        here.sync.caughtUp(now: later(16))
        here.engine.flush()
        XCTAssertEqual(cloud.items["spaces"]?.data, strange)
        XCTAssertEqual(mac.spaceList.count, 3, "and what is here stays")
        XCTAssertTrue(said(here).contains("Your spaces there are from a newer Lun"), said(here))
        // One that reads again, from the updated Mac: the two are met.
        cloud.put("spaces", json([Space.first(), mac.spaceList[1], space("New", 6)].map(ICloudMerge.forCloud)),
                  at: Date(timeIntervalSinceNow: 10))
        try await here.engine.fetch()
        here.engine.flush()
        XCTAssertEqual(Set(upstairs(cloud)), ["Personal", "Work", "Play", "New"])
        XCTAssertFalse(said(here).contains("newer Lun"), said(here))
        here.sync.turnOff()
    }

    /// The Lun that can read it, updated here: iCloud handed that version
    /// over long ago and won't again, so it is met at the first launch.
    func testAListKeptUnreadIsMetByALunThatCanReadIt() async throws {
        let mac = FakeMac(), cloud = Cloud(), file = temporary()
        let work = space("Work")
        mac.spaceList = [Space.first(), work]
        let before = await joined(mac, cloud, file: file)
        var ledger = before.sync.ledger
        before.sync.turnOff()
        before.sync.flush()

        // Its version, now one that reads; and a space made here meanwhile.
        ledger.unread = ["spaces": ICloudLedger.Unread(
            data: json([Space.first(), work, space("Theirs", 4)].map(ICloudMerge.forCloud)), at: Date(timeIntervalSinceNow: 5))]
        ledger.unsent = ["spaces"]
        try JSONEncoder().encode(ledger).write(to: file)
        mac.spaceList.append(space("Ours", 5))
        let after = launched(mac, cloud, file: file)
        XCTAssertEqual(Set(mac.spaceList.map(\.name)), ["Personal", "Work", "Theirs", "Ours"])
        XCTAssertEqual(after.sync.ledger.unread, [:])
        XCTAssertNotNil(after.sync.outgoing("spaces"), "ours goes up again, with both")
        after.sync.turnOff()
    }

    /// Offline once, and the line under the switch said so until Lun was
    /// opened again.
    func testTheLineAboutBeingOfflineGoesWhenItIsBack() async throws {
        let mac = FakeMac(), cloud = Cloud()
        let here = await joined(mac, cloud)
        here.engine.offline = true
        here.sync.refresh()
        await until { here.sync.problem != nil }
        XCTAssertTrue(said(here).contains("Offline"), said(here))
        here.engine.offline = false
        let fetches = here.engine.fetches
        here.sync.refresh()
        await until { here.engine.fetches > fetches && here.sync.problem == nil }
        XCTAssertNil(here.sync.problem)
        here.sync.turnOff()
    }
}
