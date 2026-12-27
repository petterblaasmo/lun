import XCTest
@testable import Search

/// Sync with iCloud and Handoff on for a new install, left as they were for
/// one from before (SyncDefault.swift), and nothing started before the
/// welcome is left. Each case in a settings suite of its own, removed
/// afterwards; CloudKit never runs (ICloudSyncTests' stand-ins).
@MainActor
final class SyncDefaultTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var suite = ""
    private var store: UserDefaults!

    private var asksFirst = SyncDefault.asksFirst

    override func setUp() {
        super.setUp()
        suite = "com.lunbrowser.lun.test.sync-default-\(getpid())-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
        // As it is meant to be in the end, on for a new install; what holds
        // while sync starts only from its own switch is under "asks first".
        asksFirst = SyncDefault.asksFirst
        SyncDefault.asksFirst = false
    }

    override func tearDown() {
        SyncDefault.asksFirst = asksFirst
        store.removePersistentDomain(forName: suite)
        store = nil
        super.tearDown()
    }

    private func sync(available: Bool = true, engine given: ICloudSyncTests.FakeEngine? = nil, file: URL? = nil) -> ICloudSync {
        let engine = given ?? ICloudSyncTests.FakeEngine()
        let sync = ICloudSync(local: ICloudSyncTests.FakeMac(), defaults: store, file: file, available: available) { owner, _ in
            engine.sync = owner
            return engine
        }
        engine.sync = sync
        return sync
    }

    /// Where the welcome's switches start at this launch.
    private func starts(ranBefore: Bool = false) -> (sync: Bool, handoff: Bool) {
        SyncDefault.settle(store, ranBefore: ranBefore)
        return SyncDefault.starts(new: SyncDefault.isNew(store), welcomed: store.bool(forKey: "welcomed"),
                                  syncOn: store.bool(forKey: ICloudSync.onKey), handoffOn: store.bool(forKey: "handoff"))
    }

    // MARK: - new or not

    func testAFreshInstallStartsWithBothOn() {
        XCTAssertTrue(starts() == (true, true))
        XCTAssertEqual(store.string(forKey: SyncDefault.key), SyncDefault.new)
        // Nothing is on yet: only the welcome's switches are.
        XCTAssertNil(store.object(forKey: ICloudSync.onKey))
        XCTAssertNil(store.object(forKey: "handoff"))
    }

    func testAFreshInstallQuitDuringTheWelcomeIsStillNewAtItsNextLaunch() {
        _ = starts()
        // What the first launch leaves behind before the welcome is left.
        store.set(true, forKey: "passkeys.for")
        store.set("{{0, 0}, {1200, 800}}", forKey: "NSWindow Frame search")
        XCTAssertTrue(starts(ranBefore: true) == (true, true))
    }

    func testOnceWelcomedTheSwitchesStartAsTheyAre() {
        _ = starts()
        store.set(true, forKey: "welcomed")
        store.set(false, forKey: "handoff")
        XCTAssertTrue(starts(ranBefore: true) == (false, false))
    }

    func testAnInstallFromBeforeIsExistingByAnyTrace() {
        for trace in SyncDefault.traces {
            store.removePersistentDomain(forName: suite)
            store.set(trace == "glyph" ? "letters" as Any : true as Any, forKey: trace)
            SyncDefault.settle(store, ranBefore: false)
            XCTAssertEqual(store.string(forKey: SyncDefault.key), SyncDefault.existing, trace)
        }
    }

    func testAnInstallFromBeforeIsExistingByItsFolderAlone() {
        SyncDefault.settle(store, ranBefore: true)
        XCTAssertFalse(SyncDefault.isNew(store))
    }

    func testSettledOnceAndForAll() {
        store.set(true, forKey: "passkeys.for")
        SyncDefault.settle(store, ranBefore: false)
        store.removeObject(forKey: "passkeys.for")
        SyncDefault.settle(store, ranBefore: false)
        XCTAssertFalse(SyncDefault.isNew(store))
    }

    // MARK: - existing users keep what they had

    func testExistingWithSyncOffStaysOff() {
        store.set(true, forKey: "welcomed")
        store.set(true, forKey: "passkeys.for")
        XCTAssertTrue(starts(ranBefore: true) == (false, false))
        let icloud = sync()
        XCTAssertFalse(icloud.on)
        XCTAssertFalse(icloud.isScheduled)
        XCTAssertNil(store.object(forKey: ICloudSync.onKey))
        // The welcome opened again from the menu and left as it started.
        let prefs = Shared.prefs
        let handoff = prefs.handoff
        defer { prefs.handoff = handoff }
        prefs.handoff = false
        SyncDefault.welcomeLeft(sync: false, handoff: false, prefs: prefs, icloud: icloud)
        XCTAssertFalse(icloud.on)
        XCTAssertFalse(prefs.handoff)
    }

    func testExistingWithSyncOnStaysOn() {
        store.set(true, forKey: "welcomed")
        store.set(true, forKey: ICloudSync.onKey)
        store.set(true, forKey: "handoff")
        XCTAssertTrue(starts(ranBefore: true) == (true, true))
        XCTAssertFalse(SyncDefault.isNew(store))
        let icloud = sync()
        XCTAssertTrue(icloud.on)
        XCTAssertEqual(store.object(forKey: ICloudSync.onKey) as? Bool, true)
    }

    // MARK: - nothing before the welcome is left

    func testNothingStartsUntilTheWelcomeIsLeft() {
        _ = starts()
        let engine = ICloudSyncTests.FakeEngine()
        let icloud = sync(engine: engine)
        // The welcome is up, its switches on: nothing runs, nothing is kept.
        XCTAssertFalse(icloud.on)
        XCTAssertFalse(icloud.isScheduled)
        XCTAssertTrue(engine.saved.isEmpty && engine.fetches == 0)

        let prefs = Shared.prefs
        let handoff = prefs.handoff
        defer { prefs.handoff = handoff; icloud.turnOff() }
        prefs.handoff = false
        SyncDefault.welcomeLeft(sync: true, handoff: true, prefs: prefs, icloud: icloud)
        XCTAssertTrue(icloud.on)
        XCTAssertTrue(icloud.isScheduled)
        XCTAssertEqual(store.object(forKey: ICloudSync.onKey) as? Bool, true)
        XCTAssertTrue(prefs.handoff)
    }

    func testBothTurnedOffInTheWelcomeStayOff() {
        _ = starts()
        let icloud = sync()
        let prefs = Shared.prefs
        let handoff = prefs.handoff
        defer { prefs.handoff = handoff }
        prefs.handoff = false
        SyncDefault.welcomeLeft(sync: false, handoff: false, prefs: prefs, icloud: icloud)
        XCTAssertFalse(icloud.on)
        XCTAssertFalse(icloud.isScheduled)
        XCTAssertNil(store.object(forKey: ICloudSync.onKey))
        XCTAssertFalse(prefs.handoff)
    }

    // MARK: - without iCloud: waits, quietly

    func testWithoutICloudInThisBuildTheChoiceWaits() {
        let icloud = sync(available: false)
        icloud.turnOnOrWait()
        XCTAssertTrue(icloud.on)
        XCTAssertFalse(icloud.isScheduled)
        XCTAssertNil(icloud.engine)
        XCTAssertNil(icloud.problem)
        XCTAssertTrue(["Needs a build of Lun signed for iCloud", "Off in a test run"]
            .contains(icloud.summary(folderSyncOn: false, otherwise: "off")))
        // And it can be turned off again.
        icloud.turnOff()
        XCTAssertFalse(icloud.on)
        XCTAssertNil(store.object(forKey: ICloudSync.onKey))
    }

    func testSignedOutWaitsWithoutAnError() async {
        let engine = ICloudSyncTests.FakeEngine()
        engine.state = .signedOut
        let icloud = sync(engine: engine)
        defer { icloud.turnOff() }
        icloud.turnOnOrWait()
        await icloud.join()
        await icloud.join()
        XCTAssertFalse(icloud.joined)
        // Not an error, but a reason under the switch (idea 1330).
        XCTAssertEqual(icloud.problem, "Sign in to iCloud in System Settings")
        XCTAssertEqual(engine.fetches, 0)
        XCTAssertTrue(engine.saved.isEmpty)
        XCTAssertEqual(icloud.summary(folderSyncOn: false, otherwise: "off"), "Sign in to iCloud in System Settings")
    }

    // MARK: - an update turns sync on for nobody

    /// The launch after an update, in a build that can sync.
    private func updated(file: URL? = nil) -> (sync: ICloudSync, engine: ICloudSyncTests.FakeEngine) {
        SyncDefault.settle(store, ranBefore: true)
        let engine = ICloudSyncTests.FakeEngine()
        let icloud = sync(engine: engine, file: file)
        icloud.start()
        return (icloud, engine)
    }

    private func staysOff(_ launch: (sync: ICloudSync, engine: ICloudSyncTests.FakeEngine), file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(launch.sync.on, file: file, line: line)
        XCTAssertFalse(launch.sync.isScheduled, file: file, line: line)
        XCTAssertNil(launch.sync.engine, file: file, line: line)
        XCTAssertNil(store.object(forKey: ICloudSync.onKey), file: file, line: line)
        XCTAssertTrue(launch.engine.saved.isEmpty && launch.engine.fetches == 0, file: file, line: line)
    }

    func testAnUpdateStartsNothingWhereSyncWasNeverChosen() {
        store.set(true, forKey: "welcomed")
        store.set(true, forKey: "passkeys.for")
        staysOff(updated())
        XCTAssertTrue(starts(ranBefore: true) == (false, false))
    }

    /// Everyone who installed Lun while the welcome's switch started off
    /// (29 Nov 2026 until it was offered) and left it so. They are new as
    /// SyncDefault counts it, and past the welcome.
    func testAnUpdateStartsNothingForANewInstallThatLeftTheSwitchOff() {
        _ = starts()
        let prefs = Shared.prefs
        let handoff = prefs.handoff
        defer { prefs.handoff = handoff }
        SyncDefault.welcomeLeft(sync: false, handoff: false, prefs: prefs, icloud: sync())
        store.set(true, forKey: "welcomed")
        XCTAssertTrue(SyncDefault.isNew(store))
        staysOff(updated())
        // Nor does the welcome opened again from the menu offer to.
        XCTAssertFalse(starts(ranBefore: true).sync)
    }

    /// Left on in the welcome by a build that couldn't sync: the first
    /// build that can, maybe months later, doesn't start it for them.
    func testAChoiceThatWaitedIsNotTakenUp() {
        let waited = sync(available: false)
        waited.turnOnOrWait()
        XCTAssertEqual(store.object(forKey: ICloudSync.onKey) as? Bool, true)

        let next = updated()
        staysOff(next)
        // And the switch in Settings turns it on.
        next.sync.turnOn()
        defer { next.sync.turnOff() }
        XCTAssertTrue(next.sync.on)
        XCTAssertTrue(next.sync.isScheduled)
    }

    func testTurnedOffStaysOffAfterAnUpdate() {
        let before = sync()
        before.turnOn()
        XCTAssertEqual(store.object(forKey: ICloudSync.askedKey) as? Bool, true)
        before.turnOff()
        // A later choice that waits is a choice that waited.
        XCTAssertNil(store.object(forKey: ICloudSync.askedKey))
        staysOff(updated())
    }

    /// Turned on in Settings or the welcome, in a build that can sync: it
    /// carries on at the next launch, joined yet or not.
    func testSyncThatIsOnCarriesOnAfterAnUpdate() {
        let before = sync()
        before.turnOn()
        defer { before.turnOff() }

        let next = updated()
        defer { next.sync.turnOff() }
        XCTAssertTrue(next.sync.on)
        XCTAssertTrue(next.sync.isScheduled)
    }

    /// On since before the switch was noted (ICloudSync.askedKey): told by
    /// its ledger, which says this Mac has synced.
    func testAMacThatHasSyncedCarriesOnWithoutTheNote() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sync-default-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        var ledger = ICloudLedger()
        ledger.joined = true
        ledger.folders = true
        ledger.mac = ThisMac.fingerprint
        try JSONEncoder().encode(ledger).write(to: file)
        store.set(true, forKey: ICloudSync.onKey)

        let next = updated(file: file)
        defer { next.sync.turnOff() }
        XCTAssertTrue(next.sync.on)
        XCTAssertTrue(next.sync.isScheduled)
        XCTAssertTrue(next.sync.joined)
    }

    // MARK: - what Settings says of it

    /// The row says who has it on, and promises no more than Apple does:
    /// without Advanced Data Protection, Apple holds the keys.
    func testSettingsSaysWhoHasItOnAndWhoCanReadIt() throws {
        let row = try XCTUnwrap(SettingsIndex.items.first { $0.id == "icloud" })
        let more = try XCTUnwrap(row.more)
        XCTAssertTrue(more.contains("In a new Lun its switch is on in the welcome"), more)
        XCTAssertTrue(more.contains("in a Lun you had before it is off until you turn it on"), more)
        XCTAssertFalse(more.contains("here or in the welcome"), more)
        XCTAssertTrue(more.contains("with Advanced Data Protection on for your Apple Account, neither can Apple"), more)
        XCTAssertFalse(more.lowercased().contains("end to end") || more.lowercased().contains("end-to-end"), more)
    }
}
