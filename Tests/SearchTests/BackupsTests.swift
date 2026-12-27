import AppKit
import XCTest
@testable import Search

/// The copies of the files that hold the shape of the browser (Backups):
/// what is kept and for how long, that a save never waits on one or fails
/// for one, and that a file that doesn't read comes back as its newest copy
/// that does (Store.read). Dates and folders are given, never waited for.
@MainActor
final class BackupsTests: XCTestCase {
    private let files = FileManager.default
    /// A folder of its own, for what needs no launch.
    private var home: URL!
    private var backups: Backups { Backups(home: home) }

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        home = files.temporaryDirectory.appendingPathComponent("backups-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: home, withIntermediateDirectories: true)
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        sweep()
    }

    override func tearDown() async throws {
        open(home)
        try? files.removeItem(at: home)
        sweep()
        Pins.readAgain()
        PinFolders.readAgain()
        Disk.drain()
        try await super.tearDown()
    }

    /// None of the files kept in the run's own folder, nor what was set
    /// aside or copied from them.
    private func sweep() {
        open(Store.folder)
        open(Backups.own.folder)
        Disk.drain()
        Backups.tidying.sync {}
        try? files.removeItem(at: Backups.own.folder)
        for name in (try? files.contentsOfDirectory(atPath: Store.folder.path)) ?? []
        where Backups.keeps(name) || name.contains(".unreadable-") {
            try? files.removeItem(at: Store.file(name))
        }
    }

    private func open(_ folder: URL) { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
    private func close(_ folder: URL) throws { try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path) }

    /// `text` as one of the files, as if saved at `date`.
    private func put(_ text: String, _ name: String, at date: Date = Date(), in folder: URL? = nil) throws {
        let file = (folder ?? home).appendingPathComponent(name)
        try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        try files.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func copy(_ path: String) -> String? { text(backups.folder.appendingPathComponent(path)) }
    private func names(_ path: String) -> [String] {
        ((try? files.contentsOfDirectory(atPath: backups.folder.appendingPathComponent(path).path)) ?? []).sorted()
    }

    /// A save as Disk makes it, with its two copies.
    private func save(_ text: String, _ name: String, at date: Date) throws {
        backups.before(replacing: name, with: text.utf8.count, now: date)
        try put(text, name, at: date)
        backups.wrote(name, text.utf8.count)
    }

    private func noon(_ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: day, hour: 12))!
    }

    // MARK: - what is kept

    func testTheFilesKeptAreThoseThatHoldTheShapeOfTheBrowser() {
        let id = UUID().uuidString
        for name in ["spaces.json", "pins.json", "pin-folders.json", "windows.json", "profiles.json", "put-away-groups.json",
                     "session.json", "session-\(id).json"] {
            XCTAssertTrue(Backups.keeps(name), name)
        }
        // Never a cookie, and never what is history.
        for name in ["session-cookies-\(id).json", "session-cookies-default.json", "session-\(id).unreadable-1.json", "session-.json",
                     "history.json", "archive.json", "downloads.json", "bookmarks.json", "installed.json", "icloud.json"] {
            XCTAssertFalse(Backups.keeps(name), name)
        }
    }

    func testTheFirstSaveOfADayKeepsTheFileAsItWasAndEveryoneKeepsTheLatest() throws {
        try save("monday", "pins.json", at: noon(1))
        XCTAssertEqual(names(""), ["latest"], "nothing was there before it")
        try save("tuesday, early", "pins.json", at: noon(2))
        try save("tuesday, late", "pins.json", at: noon(2).addingTimeInterval(60))
        XCTAssertEqual(copy("2026-12-02/pins.json"), "monday", "yesterday's, however often it is saved today")
        XCTAssertEqual(copy("latest/pins.json"), "tuesday, late")
        try save("wednesday", "pins.json", at: noon(3))
        XCTAssertEqual(copy("2026-12-03/pins.json"), "tuesday, late")
        XCTAssertEqual(names(""), ["2026-12-02", "2026-12-03", "latest"])
        XCTAssertEqual(names("latest"), ["pins.json"], "nothing half made is left beside it")
    }

    func testAnEmptyFileIsNotCopied() throws {
        try put("", "pins.json", at: noon(1))
        backups.before(replacing: "pins.json", with: 10, now: noon(2))
        XCTAssertEqual(names(""), [])
    }

    /// A row of a hundred tabs saved over by none, later the same day.
    func testAFileThatLosesMostOfWhatItHeldIsKeptAsItWas() throws {
        let full = String(repeating: "x", count: 5_000)
        try save("start", "session.json", at: noon(1))
        try save(full, "session.json", at: noon(2))
        try save(String(repeating: "y", count: 1_300), "session.json", at: noon(2).addingTimeInterval(10))
        XCTAssertEqual(names("shrunk"), [], "a quarter is kept, or more")
        try save(full, "session.json", at: noon(2).addingTimeInterval(20))
        try save("[]", "session.json", at: noon(2).addingTimeInterval(30))
        let stamp = Int(noon(2).addingTimeInterval(30).timeIntervalSince1970 * 1000)
        XCTAssertEqual(names("shrunk"), ["session.\(stamp).json"])
        XCTAssertEqual(copy("shrunk/session.\(stamp).json"), full)
        // A small file is not one that lost much.
        try save("start", "pins.json", at: noon(1))
        try save(String(repeating: "z", count: 1_000), "pins.json", at: noon(2))
        try save("a", "pins.json", at: noon(2).addingTimeInterval(1))
        XCTAssertEqual(names("shrunk").count, 1)
    }

    /// The day's first save is one that empties it: the day has it, once.
    func testAFileEmptiedByTheFirstSaveOfADayIsKeptOnce() throws {
        let full = String(repeating: "x", count: 5_000)
        try save(full, "session.json", at: noon(1))
        try save("[]", "session.json", at: noon(2))
        XCTAssertEqual(copy("2026-12-02/session.json"), full)
        XCTAssertEqual(names("shrunk"), [])
    }

    func testFourteenDaysAndThirtyThatShrankAreKept() throws {
        let full = String(repeating: "x", count: 5_000)
        for day in 1...20 { try save("day \(day)", "pins.json", at: noon(day)) }
        backups.prune()
        XCTAssertEqual(names("").filter { $0 != "latest" }, (7...20).map { String(format: "2026-12-%02d", $0) })

        for second in 0..<35 {
            try save(full, "session.json", at: noon(21).addingTimeInterval(Double(second * 2)))
            try save("[]", "session.json", at: noon(21).addingTimeInterval(Double(second * 2 + 1)))
        }
        let kept = names("shrunk")
        XCTAssertEqual(kept.count, 30)
        XCTAssertEqual(kept.last, "session.\(Int(noon(21).addingTimeInterval(69).timeIntervalSince1970 * 1000)).json", "the oldest went")
    }

    // MARK: - a copy that can't be made

    func testACopyThatFailsLosesNeitherTheOldCopyNorTheSave() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        try put(#"["old"]"#, "pins.json", in: Store.folder)
        Disk.write(Store.file("pins.json"), now: true) { Data(#"["older"]"#.utf8) }
        let latest = Backups.own.folder.appendingPathComponent("latest")
        XCTAssertEqual(text(latest.appendingPathComponent("pins.json")), #"["older"]"#)
        try close(latest)
        defer { open(latest) }
        Disk.write(Store.file("pins.json"), now: true) { Data(#"["newer"]"#.utf8) }
        XCTAssertEqual(text(Store.file("pins.json")), #"["newer"]"#, "saved all the same")
        XCTAssertEqual(text(latest.appendingPathComponent("pins.json")), #"["older"]"#, "and the copy there was is still whole")
    }

    /// Something in the way of the whole folder, a full disk's worst.
    func testASaveLandsWithNowhereToPutACopy() throws {
        try Data().write(to: Backups.own.folder)
        try put(#"["old"]"#, "pins.json", in: Store.folder)
        Disk.write(Store.file("pins.json"), now: true) { Data(#"["new"]"#.utf8) }
        XCTAssertEqual(text(Store.file("pins.json")), #"["new"]"#)
    }

    /// The save failed, or a newer one landed: what is there isn't what
    /// was just saved, and the copy waits for the save it is of.
    func testTheLatestCopyIsOnlyOfWhatWasJustSaved() throws {
        try save("saved", "pins.json", at: noon(1))
        try put("someone else's, longer", "pins.json", at: noon(2))
        backups.wrote("pins.json", 5)
        XCTAssertEqual(copy("latest/pins.json"), "saved")
    }

    // MARK: - as Disk saves

    func testEveryFileKeptIsCopiedAsItIsSavedAndNoOther() throws {
        let row = "session-\(UUID().uuidString).json", cookies = "session-cookies-\(UUID().uuidString).json"
        defer { try? files.removeItem(at: Store.file(cookies)) }
        for name in Backups.lists + ["session.json", row, cookies, "archive-test.json"] {
            Disk.write(Store.file(name), brisk: true) { Data("[1]".utf8) }
            Disk.write(Store.file(name)) { Data("[2]".utf8) }
        }
        defer { try? files.removeItem(at: Store.file("archive-test.json")) }
        Disk.drain()
        let latest = Backups.own.folder.appendingPathComponent("latest")
        XCTAssertEqual(try files.contentsOfDirectory(atPath: latest.path).sorted(), (Backups.lists + ["session.json", row]).sorted())
        for name in Backups.lists { XCTAssertEqual(text(latest.appendingPathComponent(name)), "[2]", name) }

        // One of these names anywhere else (a folder that is synced, say).
        Disk.write(home.appendingPathComponent("spaces.json"), now: true) { Data("[1]".utf8) }
        XCTAssertEqual(try files.contentsOfDirectory(atPath: home.path), ["spaces.json"])
    }

    /// Spaces and profiles wrote their files themselves: through Disk now,
    /// so theirs are copied as every other is.
    func testTheAppsOwnSavesAreCopied() throws {
        let latest = Backups.own.folder.appendingPathComponent("latest")
        let work = Space(id: UUID(), name: "Work", colour: 2)
        Spaces.write([Space.first(), work])
        XCTAssertEqual(text(latest.appendingPathComponent("spaces.json")), text(Store.file("spaces.json")))
        let made = Profiles.shared.add(named: "New")
        XCTAssertEqual(text(latest.appendingPathComponent("profiles.json")), text(Store.file("profiles.json")))
        Profiles.shared.delete(made.id)
        XCTAssertFalse(files.fileExists(atPath: Store.file("profiles.json").path), "Personal alone is no file")
        Session.write(space: work.id, Session.Shape(tabs: [Session.Entry(url: "https://work.example/", title: "Work")], active: 0))
        Session.startFresh(spaces: [work.id])
        Disk.drain()
        let row = "session-\(work.id.uuidString).json"
        XCTAssertEqual(text(latest.appendingPathComponent(row)), text(Store.file(row)))
    }

    /// A private window writes no row and no line of windows.json, so
    /// nothing of it is ever there to copy.
    func testNothingOfAPrivateWindowIsInACopy() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let ordinary = window(Browser(record: nil)), hidden = window(Browser(record: WindowRecord(), privately: true))
        defer { close(ordinary); close(hidden) }
        for (browser, address) in [(ordinary, "https://seen.example/"), (hidden, "https://unseen.example/")] {
            browser.tabs.last?.restore(url: URL(string: address)!, title: "A page")
            browser.writeSession(now: true)
        }
        Browsers.save(now: true)
        Disk.drain()
        var found = ""
        for case let url as URL in files.enumerator(at: Backups.own.folder, includingPropertiesForKeys: nil)! { found += text(url) ?? "" }
        XCTAssertTrue(found.replacingOccurrences(of: "\\/", with: "/").contains("https://seen.example/"))
        XCTAssertFalse(found.contains("unseen.example"))
    }

    private func window(_ browser: Browser) -> Browser {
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

    // MARK: - what comes back

    func testTheNewestCopyThatReadsIsTheOneTaken() throws {
        try put("latest", "Backups/latest/pins.json", at: noon(5))
        try put("day", "Backups/2026-12-05/pins.json", at: noon(4))
        try put("shrunk", "Backups/shrunk/pins.1764849600000.json", at: noon(3))
        try put("another's", "Backups/shrunk/pin-folders.1764849600001.json", at: noon(6))
        try put("half made", "Backups/latest/.pins.json.writing", at: noon(6))
        try put("oldest", "Backups/2026-12-02/pins.json", at: noon(1))
        XCTAssertEqual(backups.copies(of: "pins.json").map { text($0) }, ["latest", "day", "shrunk", "oldest"])

        func newest(refusing broken: Set<String>) -> String? {
            backups.newest(of: "pins.json") { data in
                let text = String(decoding: data, as: UTF8.self)
                return broken.contains(text) ? nil : text
            }?.value
        }
        XCTAssertEqual(newest(refusing: []), "latest")
        XCTAssertEqual(newest(refusing: ["latest"]), "day")
        XCTAssertEqual(newest(refusing: ["latest", "day"]), "shrunk")
        XCTAssertEqual(newest(refusing: ["latest", "day", "shrunk", "oldest"]), nil)
        // One saved that day, before it was emptied, is newer than the day's own.
        try put("shrunk", "Backups/shrunk/pins.1764849600000.json", at: noon(4).addingTimeInterval(60))
        XCTAssertEqual(newest(refusing: ["latest"]), "shrunk")
        // An empty copy is none.
        try put("", "Backups/latest/pins.json", at: noon(5))
        XCTAssertEqual(newest(refusing: []), "shrunk")
    }

    /// Each file kept, cut off, emptied and closed to Lun: back as its
    /// newest copy has it, the bad one beside it, and read so from then on.
    func testAFileThatDoesNotReadComesBackAsItWasLastSaved() throws {
        let row = "session-\(UUID().uuidString).json"
        let decode: (Data) -> [String]? = { try? JSONDecoder().decode([String].self, from: $0) }
        for name in Backups.lists + ["session.json", row] {
            let file = Store.file(name)
            for (what, bad) in [("cut off", #"["one","tw"#), ("empty", ""), ("closed", #"["closed"]"#)] {
                if what == "closed", geteuid() == 0 { continue }
                Disk.write(file, now: true) { Data(#"["one"]"#.utf8) }
                Disk.write(file, now: true) { Data(#"["one","two"]"#.utf8) }
                try put(bad, name, in: Store.folder)
                if what == "closed" { try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path) }

                XCTAssertEqual(Store.read(file, decode), ["one", "two"], "\(name) \(what)")
                XCTAssertEqual(text(file), #"["one","two"]"#, "\(name) \(what): back in its place")
                XCTAssertFalse(Store.held(file))
                XCTAssertEqual(Store.read(file, decode), ["one", "two"])
                let aside = try files.contentsOfDirectory(atPath: Store.folder.path)
                    .filter { $0.hasPrefix(name.dropLast(5) + ".unreadable-") }
                for name in aside { try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: Store.file(name).path) }
                XCTAssertEqual(aside.map { text(Store.file($0)) }, bad.isEmpty ? [] : [bad], "\(name) \(what)")
                sweep()
            }
        }
    }

    /// The last save was the broken one, so its copy is as broken: the
    /// day's own comes back, and with none that reads, nothing does.
    func testABrokenCopyIsPassedOver() throws {
        let file = Store.file("pins.json"), decode: (Data) -> [String]? = { try? JSONDecoder().decode([String].self, from: $0) }
        Disk.write(file, now: true) { Data(#"["yesterday"]"#.utf8) }
        Disk.write(file, now: true) { Data(#"["today"#.utf8) }
        XCTAssertEqual(Store.read(file, decode), ["yesterday"])
        XCTAssertEqual(Store.read(file, decode), ["yesterday"])

        sweep()
        Disk.write(file, now: true) { Data("{".utf8) }
        Disk.write(file, now: true) { Data("[".utf8) }
        XCTAssertNil(Store.read(file, decode))
        XCTAssertFalse(files.fileExists(atPath: file.path), "set aside, with nothing to put in its place")
    }

    /// One that can't be moved is read from its copy for this run, and
    /// neither it nor the copy is written.
    func testAHeldFileIsReadFromItsCopyAndLeftAlone() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        let file = Store.file("pins.json"), decode: (Data) -> [String]? = { try? JSONDecoder().decode([String].self, from: $0) }
        Disk.write(file, now: true) { Data(#"["saved"]"#.utf8) }
        try put("[", "pins.json", in: Store.folder)
        try close(Store.folder)
        XCTAssertEqual(Store.read(file, decode), ["saved"])
        open(Store.folder)
        XCTAssertTrue(Store.held(file))
        XCTAssertEqual(Store.read(file, decode), ["saved"])
        Disk.write(file, now: true) { Data(#"["new"]"#.utf8) }
        XCTAssertEqual(text(file), "[")
        XCTAssertEqual(text(Backups.own.folder.appendingPathComponent("latest/pins.json")), #"["saved"]"#)
    }

    /// A file that isn't there is one nothing was ever saved in, or that
    /// was taken away for a reason (Personal alone is no profiles.json).
    func testAFileThatIsGoneStaysGone() throws {
        let file = Store.file("profiles.json")
        Disk.write(file, now: true) { Data("[]".utf8) }
        Disk.remove(file, now: true)
        XCTAssertNil(Store.read(file) { $0 })
        XCTAssertFalse(files.fileExists(atPath: file.path))
    }

    /// The shape of the browser, all of it damaged at once, as the launch
    /// after finds it.
    func testSpacesPinsFoldersAndTabsAllComeBack() throws {
        let work = Space(id: UUID(), name: "Work", colour: 2)
        let folder = PinFolder(id: UUID(), name: "Docs")
        var pin = PinDef(id: UUID(), letter: "M", home: "https://mail.example/", title: "Mail")
        pin.folder = folder.id
        Spaces.write([Space.first(), work])
        PinFolders.set(work.id, [folder], from: nil)
        Pins.adopt([work.id: [pin]], in: [work.id], shared: [], profile: Profile.personalID)
        Session.write(space: work.id, Session.Shape(tabs: [Session.Entry(url: "https://one.example/", title: "One")], active: 0))
        Disk.drain()
        for name in ["spaces.json", "pins.json", "pin-folders.json", "session-\(work.id.uuidString).json"] {
            let whole = try Data(contentsOf: Store.file(name))
            try whole.prefix(whole.count / 2).write(to: Store.file(name))
        }
        Pins.readAgain()
        PinFolders.readAgain()
        XCTAssertEqual(Spaces.read().map(\.name), ["Personal", "Work"])
        XCTAssertEqual(Pins.defs(work.id), [pin])
        XCTAssertEqual(PinFolders.folders(work.id), [folder])
        XCTAssertEqual(Session.read(space: work.id).tabs.map(\.url), ["https://one.example/"])
    }

    // MARK: - what a sync is told

    func testListsThatDidntReadAreRememberedForTheSync() throws {
        XCTAssertEqual(Store.misread, [])
        try put("[", "session.json", in: Store.folder)
        _ = Session.read()
        XCTAssertEqual(Store.misread, [], "tabs are never synced this way")
        for name in ["spaces.json", "pins.json", "pin-folders.json"] { try put("[", name, in: Store.folder) }
        _ = Spaces.read()
        _ = Spaces.read()
        XCTAssertEqual(Store.misread, ["spaces.json"])
        Pins.readAgain()
        PinFolders.readAgain()
        XCTAssertEqual(Set(Store.misread), ["spaces.json", "pins.json", "pin-folders.json"])
        XCTAssertTrue(MacSide().misread())
        XCTAssertFalse(MacSide().misread(), "met once")
        XCTAssertEqual(Store.misread, [])
    }

    // MARK: - a launch

    /// The files of someone who has just updated have no copies yet, and
    /// one that isn't changed would go on having none.
    func testALaunchCopiesWhatHasNoCopy() throws {
        let row = "session-\(UUID().uuidString).json"
        try put("spaces", "spaces.json")
        try put("row", row)
        try put("cookies", "session-cookies-default.json")
        try put("", "pins.json")
        try put("saved", "windows.json")
        try put("copied", "Backups/latest/windows.json")
        backups.tidy(now: noon(1))
        XCTAssertEqual(names("latest"), [row, "spaces.json", "windows.json"].sorted())
        XCTAssertEqual(copy("latest/spaces.json"), "spaces")
        XCTAssertEqual(copy("latest/windows.json"), "copied", "one there is stays")
    }

    /// The latest copy of a file that is gone goes with the days.
    func testTheCopyOfAFileThatIsGoneGoesWithTheDays() throws {
        let row = "session-\(UUID().uuidString).json"
        try put("gone", "Backups/latest/\(row)", at: noon(1))
        for day in 1...14 { try put("day", "Backups/\(String(format: "2026-12-%02d", day))/pins.json") }
        backups.tidy(now: noon(15))
        XCTAssertEqual(names("latest"), [])
        XCTAssertEqual(copy("2026-12-15/\(row)"), "gone")
        XCTAssertEqual(names("").count, 15, "\(names(""))")
        XCTAssertFalse(names("").contains("2026-12-01"))
        // Nothing to copy, nothing made.
        try? files.removeItem(at: backups.folder)
        backups.tidy(now: noon(15))
        XCTAssertFalse(files.fileExists(atPath: backups.folder.path))
    }
}
