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

    /// With no history kept, no tab closed since is to be found in a copy:
    /// of a file with tabs there is only the latest, the pins' as ever.
    func testWithNoHistoryKeptOnlyTheLatestOfTheTabsIs() throws {
        let row = "session-\(UUID().uuidString).json"
        let backups = Backups(home: home, keepsHistory: false)
        for name in [row, "windows.json", "pins.json"] {
            try put(String(repeating: "a", count: 4_000), name, at: noon(1))
            backups.before(replacing: name, with: 2, now: noon(2))
            try put("[]", name, at: noon(2))
            backups.wrote(name, 2)
            XCTAssertEqual(copy("latest/\(name)"), "[]")
        }
        XCTAssertEqual(names("2026-12-02"), ["pins.json"])
        XCTAssertEqual(names("shrunk"), [])
        try files.removeItem(at: home.appendingPathComponent(row))
        backups.tidy(now: noon(3))
        XCTAssertNil(copy("latest/\(row)"))
        XCTAssertEqual(names("2026-12-03"), [])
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

    // MARK: - before sync merges

    /// The three lists, once for each time they differ, and the last 30.
    func testTheListsAreCopiedBeforeAMergeUnlessTheyAre() throws {
        XCTAssertTrue(backups.beforeSync(now: noon(1)), "nothing there is nothing to lose")
        XCTAssertEqual(names("synced"), [])
        try put("spaces", "spaces.json", at: noon(1))
        try put("pins", "pins.json", at: noon(1))
        try put("tabs", "session.json", at: noon(1))
        XCTAssertTrue(backups.beforeSync(now: noon(2)))
        XCTAssertTrue(backups.beforeSync(now: noon(3)))
        let stamp = Int(noon(2).timeIntervalSince1970 * 1000)
        XCTAssertEqual(names("synced"), ["pins.\(stamp).json", "spaces.\(stamp).json"], "each once, and no tabs")
        XCTAssertEqual(backups.copies(of: "pins.json").map { text($0) }, ["pins"], "found when pins.json doesn't read")

        for n in 1...35 {
            try put("pins \(n)", "pins.json", at: noon(3))
            XCTAssertTrue(backups.beforeSync(now: noon(3).addingTimeInterval(Double(n))))
        }
        let pins = names("synced").filter { $0.hasPrefix("pins.") }
        XCTAssertEqual(pins.count, 30)
        XCTAssertEqual(copy("synced/\(pins.last!)"), "pins 35")
        XCTAssertEqual(names("synced").filter { $0.hasPrefix("spaces.") }.count, 1, "one list's don't push out another's")

        backups.wipe()
        XCTAssertEqual(names("synced"), [], "cleared with the rest")
    }

    func testACopyBeforeAMergeThatFailsSaysSo() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        try put("pins", "pins.json")
        try files.createDirectory(at: backups.folder, withIntermediateDirectories: true)
        try close(backups.folder)
        defer { open(backups.folder) }
        XCTAssertFalse(backups.beforeSync())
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
            // Its type said: left to the compiler, `value` was an optional
            // too, and a refused copy one that read, as nil.
            let decode: (Data) -> String? = { data in
                let text = String(decoding: data, as: UTF8.self)
                return broken.contains(text) ? nil : text
            }
            let found: (data: Data, value: String)? = backups.newest(of: "pins.json", decode)
            return found?.value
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

    /// One that can't be moved is read from its copy, and neither it nor the
    /// copy is written, until a save can move it.
    func testAHeldFileIsReadFromItsCopyAndLeftAlone() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        let file = Store.file("pins.json"), decode: (Data) -> [String]? = { try? JSONDecoder().decode([String].self, from: $0) }
        Disk.write(file, now: true) { Data(#"["saved"]"#.utf8) }
        try put("[", "pins.json", in: Store.folder)
        try close(Store.folder)
        XCTAssertEqual(Store.read(file, decode), ["saved"])
        Disk.write(file, now: true) { Data(#"["new"]"#.utf8) }
        open(Store.folder)
        let latest = Backups.own.folder.appendingPathComponent("latest/pins.json")
        XCTAssertTrue(Store.held(file))
        XCTAssertEqual(Store.read(file, decode), ["saved"])
        XCTAssertEqual(text(file), "[")
        XCTAssertEqual(text(latest), #"["saved"]"#)

        Disk.write(file, now: true) { Data(#"["new"]"#.utf8) }
        XCTAssertFalse(Store.held(file))
        XCTAssertEqual(text(file), #"["new"]"#)
        XCTAssertEqual(text(latest), #"["new"]"#)
        let aside = try files.contentsOfDirectory(atPath: Store.folder.path).filter { $0.hasPrefix("pins.unreadable-") }
        XCTAssertEqual(aside.map { text(Store.file($0)) }, ["["])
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

    // MARK: - cleared with what they hold

    /// A copy of each kind, set-aside files and cut-off saves, with their
    /// dates: what goes is whatever has something from the time cleared.
    private func fill() throws {
        try put("open", "session.json", at: noon(10))
        try put("open", "Backups/latest/session.json", at: noon(10))
        try put("pins", "pins.json", at: noon(3))
        try put("pins", "Backups/latest/pins.json", at: noon(3))
        try put("day", "Backups/2026-12-10/session.json", at: noon(9))
        try put("day", "Backups/2026-12-06/session.json", at: noon(5))
        try put("shrunk", "Backups/shrunk/session.1.json", at: noon(8))
        try put("shrunk", "Backups/shrunk/session.2.json", at: noon(4))
        try put("half", "Backups/latest/.session.json.writing", at: noon(9))
        try put("aside", "session.unreadable-1.json", at: noon(9))
        try put("aside", "windows.unreadable-2.json", at: noon(4))
        try put("aside", "closed-windows.unreadable-1.json", at: noon(9))
        try put("cut", ".session.json.7.writing", at: noon(9))
        try put("being written", ".session.json.8.writing", at: noon(10))
        for name in ["history", "bookmarks", "downloads"] { try put("aside", "\(name).unreadable-1.json", at: noon(9)) }
    }

    /// Every file under `home`, by its path in it.
    private func all() -> Set<String> {
        let root = home.resolvingSymlinksInPath().path + "/"
        var found: Set<String> = []
        for case let url as URL in files.enumerator(at: home, includingPropertiesForKeys: [.isRegularFileKey])!
        where (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            found.insert(String(url.resolvingSymlinksInPath().path.dropFirst(root.count)))
        }
        return found
    }

    private let left: Set = ["session.json", "pins.json", ".session.json.8.writing",
                             "history.unreadable-1.json", "bookmarks.unreadable-1.json", "downloads.unreadable-1.json"]

    func testClearingEverythingEmptiesTheCopies() throws {
        try fill()
        backups.wipe(now: noon(10).addingTimeInterval(30))
        // What is open still is copied afresh, with nothing else in it.
        XCTAssertEqual(all(), left.union(["Backups/latest/session.json", "Backups/latest/pins.json"]))
        XCTAssertEqual(copy("latest/session.json"), "open")
    }

    func testClearingARangeTakesTheCopiesWithSomethingOfThatTime() throws {
        try fill()
        backups.wipe(since: noon(8), now: noon(10).addingTimeInterval(30))
        XCTAssertEqual(all(), left.union([
            "Backups/latest/session.json", "Backups/latest/pins.json", "Backups/2026-12-06/session.json",
            "Backups/shrunk/session.2.json", "windows.unreadable-2.json",
        ]))
    }

    /// The history set aside is each profile's own; the downloads' is
    /// everybody's, and the bookmarks aren't where you have been.
    func testClearHistoryTakesTheCopiesAndTheHistorySetAside() throws {
        let other = UUID().uuidString
        let browser = Browser(record: WindowRecord())
        let kept = ["bookmarks.unreadable-1.json", "history-\(other).unreadable-1.json", "archive-\(other).unreadable-1.json"]
        for (range, since) in [(HistoryRange.all, Date.distantPast), (.lastHour, noon(12).addingTimeInterval(-3_600))] {
            let recent = noon(12).addingTimeInterval(-60)
            for name in ["history.unreadable-1.json", "archive.unreadable-1.json", "downloads.unreadable-1.json", "pins.unreadable-1.json",
                         "closed-windows.unreadable-1.json",
                         "Backups/2026-12-12/pins.json", "Backups/shrunk/pins.1.json"] + kept {
                try put("[]", name, at: recent, in: Store.folder)
            }
            try put("[]", "Backups/2026-12-01/pins.json", at: noon(1), in: Store.folder)
            browser.clearHistory(range: range, now: noon(12))
            let names = try files.contentsOfDirectory(atPath: Store.folder.path).filter { $0.contains(".unreadable-") }
            XCTAssertEqual(Set(names), Set(kept), "\(range)")
            let folder = Backups.own.folder
            XCTAssertFalse(files.fileExists(atPath: folder.appendingPathComponent("2026-12-12/pins.json").path), "\(range)")
            XCTAssertFalse(files.fileExists(atPath: folder.appendingPathComponent("shrunk/pins.1.json").path), "\(range)")
            XCTAssertEqual(files.fileExists(atPath: folder.appendingPathComponent("2026-12-01/pins.json").path), since != .distantPast, "\(range)")
            sweep()
        }
    }

    /// A history that couldn't be read nor moved shows nothing, and goes
    /// with everything all the same; not with the last hour.
    func testHistoryHeldWhereItIsGoesWithAllOfIt() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        let browser = Browser(record: WindowRecord()), file = Store.file("archive.json")
        defer { try? files.removeItem(at: file) }
        try put("[", "archive.json", in: Store.folder)
        try close(Store.folder)
        XCTAssertNil(Store.read(file) { try? JSONDecoder().decode([String].self, from: $0) })
        open(Store.folder)
        browser.clearHistory(range: .lastHour)
        XCTAssertEqual(text(file), "[")
        browser.clearHistory()
        XCTAssertFalse(files.fileExists(atPath: file.path))
    }

    func testSigningOutOfEverythingEmptiesTheCopies() throws {
        let browser = Browser(record: WindowRecord())
        try put("[]", "Backups/2026-12-12/pins.json", at: noon(11), in: Store.folder)
        try put("[]", "windows.unreadable-1.json", at: noon(11), in: Store.folder)
        try put("[]", "history.unreadable-1.json", at: noon(11), in: Store.folder)
        browser.clearSites()
        XCTAssertFalse(files.fileExists(atPath: Backups.own.folder.appendingPathComponent("2026-12-12/pins.json").path))
        XCTAssertFalse(files.fileExists(atPath: Store.file("windows.unreadable-1.json").path))
        XCTAssertTrue(files.fileExists(atPath: Store.file("history.unreadable-1.json").path), "the history isn't what was cleared")
    }

    /// Every copy that is a profile's, or names it: its spaces' rows, one it
    /// deleted before among them, and the lists with them in. Copies from
    /// before it was made, and everybody else's, stay.
    func testADeletedProfileTakesItsCopies() throws {
        let profile = UUID(), space = UUID(), earlier = UUID(), other = UUID()
        var gone = Space(id: earlier, name: "Earlier", colour: 0)
        gone.profile = profile
        let spaces = String(decoding: try JSONEncoder().encode([Space.first(), gone]), as: UTF8.self)
        try put(spaces, "Backups/2026-12-05/spaces.json", at: noon(4))
        try put("[]", "Backups/2026-12-01/spaces.json", at: noon(1))
        try put("[]", "Backups/latest/spaces.json", at: noon(9))
        try put(#"{"\#(space.uuidString)":[]}"#, "Backups/2026-12-05/pins.json", at: noon(4))
        try put(#"{"\#(other.uuidString)":[]}"#, "Backups/2026-12-06/pins.json", at: noon(5))
        for id in [space, earlier, other] {
            try put("row", "Backups/2026-12-05/session-\(id.uuidString).json", at: noon(4))
            try put("row", "session-\(id.uuidString).unreadable-1.json", at: noon(4))
        }
        try put("row", "Backups/shrunk/session-\(space.uuidString).1.json", at: noon(4))
        try put("half \(space.uuidString) of it", "windows.unreadable-1.json", at: noon(4))
        try put("half of another", "windows.unreadable-2.json", at: noon(4))
        try put("half \(profile.uuidString) of it", "closed-windows.unreadable-1.json", at: noon(4))
        try put("half of another", "closed-windows.unreadable-2.json", at: noon(4))
        try put("history", "history-\(profile.uuidString).unreadable-1.json", at: noon(4))
        try put("history", "history.unreadable-1.json", at: noon(4))

        backups.forget([profile, space])
        XCTAssertEqual(all(), ["Backups/2026-12-01/spaces.json", "Backups/latest/spaces.json", "Backups/2026-12-06/pins.json",
                               "Backups/2026-12-05/session-\(other.uuidString).json", "session-\(other.uuidString).unreadable-1.json",
                               "windows.unreadable-2.json", "closed-windows.unreadable-2.json", "history.unreadable-1.json"])
    }

    /// Through Settings' own delete: nothing under Backups names it after.
    func testDeletingAProfileLeavesNoCopyOfIt() throws {
        let made = Profiles.shared.add(named: "Gone")
        Session.write(space: made.home, Session.Shape(tabs: [Session.Entry(url: "https://gone.example/", title: "Gone")], active: 0))
        Pins.adopt([made.home: [PinDef(id: UUID(), letter: "G", home: "https://pin.example/", title: "Gone")]],
                   in: [made.home], shared: [], profile: made.id)
        Disk.drain()
        let row = Backups.own.folder.appendingPathComponent("latest/session-\(made.home.uuidString).json")
        XCTAssertTrue(files.fileExists(atPath: row.path))
        Profiles.shared.delete(made.id)
        Disk.drain()
        for case let url as URL in files.enumerator(at: Backups.own.folder, includingPropertiesForKeys: nil)! {
            XCTAssertFalse(url.lastPathComponent.contains(made.home.uuidString), url.path)
            let held = text(url) ?? ""
            XCTAssertFalse(held.contains(made.id.uuidString) || held.contains(made.home.uuidString), url.path)
        }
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
