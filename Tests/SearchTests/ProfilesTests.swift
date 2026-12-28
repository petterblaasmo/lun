import XCTest
@testable import Search

/// Profiles (Profiles.swift): what each keeps apart in its files — its
/// spaces, its pins every space shows, its history — and what an older
/// Search finds there. WebKit stores are left to Tests/profiles.py, which
/// runs a hidden probe: made here they would land in xctest's own container.
@MainActor
final class ProfilesTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    private func def(_ letter: String) -> PinDef {
        PinDef(id: UUID(), letter: letter, home: "https://\(letter.lowercased()).example/", title: letter)
    }

    // MARK: - --profile at launch (#695)

    func testLaunchProfileTakesBothForms() {
        XCTAssertEqual(try? ProfileLaunchArguments.parse(["Lun", "--profile", "Work"]).get(), "Work")
        XCTAssertEqual(try? ProfileLaunchArguments.parse(["Lun", "--profile=Work"]).get(), "Work")
        XCTAssertEqual(try? ProfileLaunchArguments.parse(["Lun", "--profile", " Two words "]).get(), "Two words")
        // Arguments that aren't --profile are someone else's.
        XCTAssertEqual(try? ProfileLaunchArguments.parse(["Lun", "-NSDocumentRevisionsDebugMode", "YES"]).get(), .some(nil))
        XCTAssertEqual(try? ProfileLaunchArguments.parse(["Lun"]).get(), .some(nil))
    }

    func testLaunchProfileRefusesMissingEmptyAndRepeatedNames() {
        XCTAssertEqual(ProfileLaunchArguments.parse(["Lun", "--profile"]), .failure(.missingName))
        XCTAssertEqual(ProfileLaunchArguments.parse(["Lun", "--profile", "--other"]), .failure(.missingName))
        XCTAssertEqual(ProfileLaunchArguments.parse(["Lun", "--profile="]), .failure(.emptyName))
        XCTAssertEqual(ProfileLaunchArguments.parse(["Lun", "--profile", "  "]), .failure(.emptyName))
        XCTAssertEqual(ProfileLaunchArguments.parse(["Lun", "--profile", "Work", "--profile=Home"]), .failure(.repeated))
    }

    /// The web addresses `--profile NAME <url>` opens there (#1479): never
    /// the name, never anything but http and https with a host.
    func testLaunchProfileLinksAreTheWebAddresses() {
        XCTAssertEqual(ProfileLaunchArguments.links([
            "Lun", "--profile", "https://named.example/", "https://a.example/x?y=1", "-NSDocumentRevisionsDebugMode", "YES",
            "--profile=Work", "HTTP://b.example", "mailto:a@example.com", "file:///tmp/a.html", "https:///nohost", "Work",
        ]).map(\.absoluteString), ["https://a.example/x?y=1", "HTTP://b.example"])
        XCTAssertEqual(ProfileLaunchArguments.links(["https://program.example/"]), [], "the first argument is the program")
    }

    /// The list a second Lun reads, only read: Personal always one of it,
    /// renamed or not, and a damaged file left where it is (#1479).
    func testListedProfilesAreOnlyRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("profiles.json")
        XCTAssertEqual(Profiles.listed(in: folder), [.personal], "no file is Personal alone")

        let uat = Profile(id: UUID(), name: "uat", home: UUID())
        try JSONEncoder().encode([uat]).write(to: file)
        XCTAssertEqual(Profiles.listed(in: folder), [.personal, uat])
        XCTAssertEqual(Profiles.named("UAT", in: Profiles.listed(in: folder)), uat, "a name in any case")
        XCTAssertNil(Profiles.named("prod", in: Profiles.listed(in: folder)))

        let renamed = Profile(id: Profile.personalID, name: "Me", home: Space.firstID)
        try JSONEncoder().encode([uat, renamed]).write(to: file)
        XCTAssertEqual(Profiles.named("me", in: Profiles.listed(in: folder))?.id, Profile.personalID)
        XCTAssertNil(Profiles.named("Personal", in: Profiles.listed(in: folder)))

        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(Profiles.listed(in: folder), [.personal])
        XCTAssertEqual(try Data(contentsOf: file), Data("not json".utf8), "nothing set aside")
    }

    func testLaunchProfileFindsOrMakesTheProfile() throws {
        let existing = Profiles.shared.add(named: "Launch Existing")
        var made: UUID?
        defer {
            LaunchProfile.reset()
            Profiles.shared.delete(existing.id)
            if let made { Profiles.shared.delete(made) }
        }
        LaunchProfile.configure(arguments: ["Lun", "--profile", "launch existing"])
        XCTAssertEqual(LaunchProfile.profileID, existing.id, "a name in any case finds the profile")
        XCTAssertNil(LaunchProfile.error)

        let before = Profiles.shared.list.count
        LaunchProfile.configure(arguments: ["Lun", "--profile=Launch New"])
        made = try XCTUnwrap(LaunchProfile.profileID)
        XCTAssertEqual(Profiles.shared.list.count, before + 1)
        XCTAssertEqual(Profiles.shared.profile(made!).name, "Launch New")
        // Asked for again, the one just made, not a second.
        LaunchProfile.configure(arguments: ["Lun", "--profile", "Launch New"])
        XCTAssertEqual(LaunchProfile.profileID, made)
        XCTAssertEqual(Profiles.shared.list.count, before + 1)
    }

    func testWrongLaunchProfileMakesAndPicksNothing() {
        let names = Profiles.shared.list.map(\.name)
        defer { LaunchProfile.reset() }
        for arguments in [["Lun", "--profile"], ["Lun", "--profile="], ["Lun", "--profile", "A", "--profile=B"]] {
            LaunchProfile.configure(arguments: arguments)
            XCTAssertNil(LaunchProfile.profileID, "\(arguments)")
            XCTAssertNotNil(LaunchProfile.error, "\(arguments)")
        }
        XCTAssertEqual(Profiles.shared.list.map(\.name), names)
    }

    func testLaunchIntoProfileOpensThereAndKeepsWhereTheNextLaunchOpens() {
        let saved = Store.settings.string(forKey: "space.current")
        Store.settings.set(Space.firstID.uuidString, forKey: "space.current")
        let work = Profiles.shared.add(named: "One launch")
        defer {
            LaunchProfile.reset()
            Profiles.shared.delete(work.id)
            Store.settings.set(saved, forKey: "space.current")
        }
        LaunchProfile.configure(arguments: ["Lun", "--profile", "One launch"])
        let launched = Browser(record: nil)
        XCTAssertEqual(launched.profileID, work.id, "the first window opens in the profile named")
        launched.becomePrimary()
        XCTAssertEqual(Store.settings.string(forKey: "space.current"), Space.firstID.uuidString,
                       "the profile the app comes back to is left as it was")
        launched.closeAll()

        // The next launch, given no --profile: back where it was.
        LaunchProfile.configure(arguments: ["Lun"])
        let ordinary = Browser(record: nil)
        defer { ordinary.closeAll() }
        XCTAssertEqual(ordinary.profileID, Profile.personalID)
    }

    func testSharedPinsKeepEachProfileApartAndPersonalWhereItWas() throws {
        let other = UUID()
        let mine = [def("A")], theirs = [def("B")]
        let data = try XCTUnwrap(Pins.encode(bySpace: [:], shared: mine, others: [other: theirs]))
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        // Personal's under "shared", as 1.0.4 to 1.0.6 wrote and read them.
        XCTAssertNotNil(raw["shared"])
        XCTAssertNotNil(raw["shared:\(other.uuidString)"])
        let lists = Pins.sharedLists(data)
        XCTAssertEqual(lists[Profile.personalID], mine)
        XCTAssertEqual(lists[other], theirs)
        // An older reader takes the other profile's key for no space.
        XCTAssertEqual(Pins.decode(data)?.shared, mine)
        XCTAssertEqual(Pins.decode(data)?.bySpace.isEmpty, true)
    }

    func testSpacesFromBeforeProfilesAreAllPersonal() throws {
        let work = Space(id: UUID(), name: "Work", colour: 0, sharesSignIns: false)
        Spaces.write([Space(id: Space.firstID, name: "Personal", colour: 0), work])
        XCTAssertEqual(Spaces.read(profile: Profile.personalID).map(\.id), [Space.firstID, work.id])
        // A space with sign-ins of its own keeps them, inside Personal.
        XCTAssertEqual(Spaces.known[work.id]?.sharesSignIns, false)
        XCTAssertEqual(Spaces.profile(of: work.id), Profile.personalID)
        // Nothing written about profiles until there is a second one.
        XCTAssertFalse(FileManager.default.fileExists(atPath: Store.file("profiles.json").path))
        XCTAssertEqual(Profiles.read().map(\.id), [Profile.personalID])
    }

    func testTheHomeSpaceCanBeMovedAndTheOrderSurvives() throws {
        Store.settings.removeObject(forKey: "spaces.orderKept")
        let work = Space(id: UUID(), name: "Work", colour: 0, sharesSignIns: false)
        // A file from before the order was kept had the home first.
        Spaces.write([Space.first(), work])
        XCTAssertEqual(Spaces.read(profile: Profile.personalID).map(\.id), [Space.firstID, work.id])

        // The user's first reorder is written in that order and marks the
        // setting; a later read must not put the special first space back.
        Store.settings.set(true, forKey: "spaces.orderKept")
        Spaces.write([work, Space.first()])
        XCTAssertEqual(Spaces.read(profile: Profile.personalID).map(\.id), [work.id, Space.firstID])
    }

    func testSettingsProfileMovesPersistAndChangeMergedSpaceOrder() {
        let orderKept = Store.settings.object(forKey: "spaces.orderKept")
        defer { Store.settings.set(orderKept, forKey: "spaces.orderKept") }
        let made = Profiles.shared.add(named: "Ordered profile")
        defer { Profiles.shared.delete(made.id) }
        let second = Space(id: UUID(), name: "Second", colour: 0, profile: made.id)
        Spaces.write(Spaces.read() + [second])
        let prefs = Shared.prefs
        let oneWindow = prefs.profilesInOneWindow
        defer { prefs.profilesInOneWindow = oneWindow }
        prefs.profilesInOneWindow = true
        let browser = Browser(record: WindowRecord(space: Space.firstID))
        defer { browser.closeAll() }

        let before = Profiles.shared.list.map(\.id)
        Profiles.shared.move(made.id, by: -1)
        var expected = before
        expected.swapAt(expected.count - 1, expected.count - 2)
        XCTAssertEqual(Profiles.shared.list.map(\.id), expected)
        XCTAssertEqual(Profiles.read().map(\.id), expected)
        let expectedSpaces = expected.flatMap { Spaces.read(profile: $0).map(\.id) }
        XCTAssertEqual(browser.everySpace.map(\.id), expectedSpaces)
    }

    func testAFileWithoutTheFirstSpaceStillLeavesItsHomeReachable() throws {
        Store.settings.removeObject(forKey: "spaces.orderKept")
        let work = Space(id: UUID(), name: "Work", colour: 0, sharesSignIns: false)
        Spaces.write([work])
        let spaces = Spaces.read(profile: Profile.personalID)
        XCTAssertEqual(spaces.map(\.id), [Space.firstID, work.id])
        XCTAssertTrue(spaces.contains { $0.id == Space.firstID })
    }

    /// spaces.json that doesn't decode reads as the first space alone, and
    /// is set aside as it is read: the next list written doesn't take its
    /// place without a trace. The other spaces' tabs, pins and sign-ins are
    /// still on this Mac, and the file is the way back to them.
    func testASpacesFileThatDoesNotReadIsSetAsideNotWrittenOver() throws {
        let file = Store.file("spaces.json")
        let before = try? Data(contentsOf: file)
        let asides = { (try? FileManager.default.contentsOfDirectory(atPath: Store.folder.path))?
            .filter { $0.hasPrefix("spaces.unreadable-") } ?? [] }
        defer {
            for name in asides() { try? FileManager.default.removeItem(at: Store.file(name)) }
            if let before { try? before.write(to: file) } else { try? FileManager.default.removeItem(at: file) }
        }
        try FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        let bad = Data(#"[{"id":"not a space"#.utf8)
        try bad.write(to: file)
        XCTAssertEqual(Spaces.read(), [Space.first()])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "set aside, not left to be written over")
        XCTAssertEqual(try asides().map { try Data(contentsOf: Store.file($0)) }, [bad])
        XCTAssertEqual(Spaces.read(), [Space.first()])

        let work = Space(id: UUID(), name: "Work", colour: 0)
        Spaces.write([Space.first(), work])
        XCTAssertEqual(Spaces.read().map(\.id), [Space.firstID, work.id])
        let aside = try XCTUnwrap(asides().first)
        XCTAssertEqual(try Data(contentsOf: Store.file(aside)), bad)
        // A list that reads is written over as always.
        Spaces.write([Space.first()])
        XCTAssertEqual(asides().count, 1)
    }

    func testDuplicateHomeEntriesKeepOneHomeInItsChosenPlace() {
        let home = Space(id: Space.firstID, name: "Personal renamed", colour: 1)
        let duplicate = Space(id: Space.firstID, name: "Stray", colour: 2)
        let work = Space(id: UUID(), name: "Work", colour: 0)
        for marked in [false, true] {
            Store.settings.set(marked, forKey: "spaces.orderKept")
            for saved in [[home, work, duplicate], [work, home, duplicate]] {
                Spaces.write(saved)
                let loaded = Spaces.read(profile: Profile.personalID)
                let expected = saved[0].isFirst ? [Space.firstID, work.id] : [work.id, Space.firstID]
                XCTAssertEqual(loaded.map(\.id), expected)
                XCTAssertEqual(loaded.filter(\.isFirst).count, 1)
                XCTAssertEqual(loaded.first(where: \.isFirst)?.name, home.name)
            }
        }
    }

    func testAnExistingOrderedFileIsNotRewrittenByTheNewReader() throws {
        Store.settings.removeObject(forKey: "spaces.orderKept")
        let work = Space(id: UUID(), name: "Work", colour: 0, sharesSignIns: false)
        let another = Profiles.shared.add(named: "Elsewhere")
        defer { Profiles.shared.delete(another.id) }
        let elsewhere = try XCTUnwrap(Spaces.read(profile: another.id).first)
        // The old reader always put the home first. A second profile's home
        // moved within its own block shows that the old writer had persisted
        // a user's order, which this reader must keep.
        let anotherSecond = Space(id: UUID(), name: "Elsewhere Two", colour: 0,
                                  sharesSignIns: true, profile: another.id)
        Spaces.write([Space.first(), work, anotherSecond, elsewhere])
        XCTAssertEqual(Spaces.read(profile: Profile.personalID).map(\.id), [Space.firstID, work.id])
        XCTAssertEqual(Spaces.read(profile: another.id).map(\.id), [anotherSecond.id, elsewhere.id])
    }

    func testAProfilesHomeSpaceIsHomeWhereverItSits() throws {
        let made = Profiles.shared.add(named: "Ordered")
        defer { Profiles.shared.delete(made.id) }
        let second = Space(id: UUID(), name: "Second", colour: 0,
                           sharesSignIns: true, profile: made.id)
        Spaces.write(Spaces.read() + [second])
        Store.settings.removeObject(forKey: "spaces.orderKept")
        let home = try XCTUnwrap(Spaces.read(profile: made.id).first { $0.id == made.home })
        var all = Spaces.read().filter { $0.profileID != made.id }
        all += [second, home]
        Spaces.write(all)
        XCTAssertEqual(Spaces.read(profile: made.id).map(\.id), [second.id, made.home])
    }

    func testASpacesOffWindowOpensOnTheMovedHome() throws {
        Store.settings.removeObject(forKey: "spaces.orderKept")
        let work = Space(id: UUID(), name: "Work", colour: 0, sharesSignIns: false)
        Spaces.write([work, Space.first()])
        let prefs = Shared.prefs
        let previous = prefs.usesSpaces
        defer { prefs.usesSpaces = previous }
        prefs.usesSpaces = false
        let browser = Browser(record: nil)
        defer { browser.closeAll() }
        XCTAssertEqual(browser.spaces.map(\.id), [work.id, Space.firstID])
        XCTAssertEqual(browser.spaceID, Space.firstID,
                       "with spaces off, the window must use the profile home, not the leftmost space")
    }

    func testANewProfileHasItsOwnSpacesHistoryAndBookmarks() throws {
        let made = Profiles.shared.add(named: "Raycast")
        defer { Profiles.shared.delete(made.id) }
        XCTAssertTrue(Profiles.shared.several)
        let theirs = Spaces.read(profile: made.id)
        XCTAssertEqual(theirs.map(\.id), [made.home])
        XCTAssertEqual(theirs.first?.sharesSignIns, true)
        XCTAssertFalse(Spaces.read(profile: Profile.personalID).contains { $0.id == made.home })
        XCTAssertEqual(Spaces.profile(of: made.home), made.id)

        let url = try XCTUnwrap(URL(string: "https://only-raycast.example/"))
        Profiles.history(made.id).record(url, title: "Raycast only")
        XCTAssertTrue(Profiles.history(made.id).everything().contains { $0.url == url })
        XCTAssertFalse(Profiles.history(Profile.personalID).everything().contains { $0.url == url })
        XCTAssertFalse(Profiles.history(Profile.personalID).suggestions(for: "only-ray").contains { $0.url == url })
        XCTAssertFalse(Profiles.bookmarks(made.id) === Profiles.bookmarks(Profile.personalID))
    }

    func testDeletingAProfileTakesItsSpacesAndFiles() throws {
        let made = Profiles.shared.add(named: "Gone")
        let url = try XCTUnwrap(URL(string: "https://gone.example/"))
        Profiles.history(made.id).record(url, title: "Gone")
        Profiles.history(made.id).settle()
        Profiles.shared.delete(made.id)
        Disk.drain()
        // The save waits a moment (History.save); it must not bring the file back.
        let pause = expectation(description: "save window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { pause.fulfill() }
        wait(for: [pause], timeout: 4)
        Disk.drain()
        XCTAssertFalse(Profiles.shared.list.contains { $0.id == made.id })
        XCTAssertTrue(Spaces.read(profile: made.id).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: Store.file("history-\(made.id.uuidString).json").path))
        XCTAssertFalse(Profiles.history(made.id).everything().contains { $0.url == url }, "a deleted profile's history is not read back")
    }
}
