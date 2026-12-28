import AppKit
import XCTest
@testable import Search

/// Every list Lun keeps, each with a file that is there and can't be read:
/// cut off halfway, closed to Lun, and so in a folder that takes no rename.
/// Six of them took such a file for no file and wrote over it at the next
/// change: the tabs, the pins, their folders, the bookmarks, the archive and
/// the downloads. The spaces and the history had half of it.
/// (profiles.json, windows.json, boosts.json and hidden.json are in
/// ListsSetAsideTests.)
@MainActor
final class HeldListsTests: XCTestCase {
    private let files = FileManager.default
    /// What was in the fixed files before the test, put back after it.
    private var before: [String: Data] = [:]

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        for list in lists { before[list.name] = try? Data(contentsOf: Store.file(list.name)) }
        sweep()
    }

    override func tearDown() async throws {
        sweep()
        for (name, data) in before { try data.write(to: Store.file(name)) }
        before = [:]
        Pins.readAgain()
        PinFolders.readAgain()
        Disk.drain()
        try await super.tearDown()
    }

    /// None of the lists' files, nor anything set aside from them, nor a
    /// copy of one to go back to (BackupsTests has those), and none held:
    /// what follows is another launch.
    private func sweep() {
        try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Store.folder.path)
        Disk.drain()
        try? files.removeItem(at: Backups.own.folder)
        let stems = lists.map { String($0.name.dropLast(5)) }
        for name in (try? files.contentsOfDirectory(atPath: Store.folder.path)) ?? []
        where stems.contains(where: { name == $0 + ".json" || name.hasPrefix($0 + ".unreadable-") }) {
            try? files.removeItem(at: Store.file(name))
        }
        Store.holdNothing()
    }

    // MARK: - the lists

    /// One of the lists: its file as the version before this wrote it, and
    /// how it is opened as a launch opens it, for what it then holds and for
    /// one change to it, saved.
    private struct List {
        let name: String
        let file: String
        /// What it holds with nothing to read.
        var none = 0
        let open: @MainActor () -> (count: Int, change: @MainActor () -> Void)
    }

    private static let space = UUID(uuidString: "5C000000-0000-4000-8000-000000000001")!
    private static let profile = "5C000000-0000-4000-8000-000000000002"
    private static let row = #"{"tabs":[{"url":"https:\/\/one.example\/","title":"One","muted":false},{"url":"https:\/\/two.example\/","title":"Two","name":"Second","muted":true}],"active":1,"splits":[]}"#

    private static func session(_ space: UUID) -> (count: Int, change: @MainActor () -> Void) {
        (Session.read(space: space).tabs.count, {
            Session.write(space: space, Session.Shape(tabs: [Session.Entry(url: "https://new.example/", title: "New")], active: 0))
        })
    }

    private var lists: [List] { Self.lists }
    private static let lists: [List] = [
        List(name: "session.json", file: row) { session(Space.firstID) },
        List(name: "session-\(space.uuidString).json", file: row) { session(space) },
        List(name: "pins.json", file: #"{"00000000-0000-0000-0000-000000000001":[{"id":"5C000000-0000-4000-8000-0000000000A1","letter":"M","home":"https:\/\/mail.example\/","title":"Mail"},{"id":"5C000000-0000-4000-8000-0000000000A2","letter":"C","home":"https:\/\/cal.example\/","title":"Calendar","listed":true}]}"#) {
            Pins.readAgain()
            return (Pins.defs(Space.firstID).count, {
                Pins.adopt([Space.firstID: [PinDef(id: UUID(), letter: "N", home: "https://new.example/", title: "New")]],
                           in: [Space.firstID], shared: [], profile: Profile.personalID)
            })
        },
        List(name: "pin-folders.json", file: #"{"00000000-0000-0000-0000-000000000001":[{"id":"5C000000-0000-4000-8000-0000000000B1","name":"Work","collapsed":false},{"id":"5C000000-0000-4000-8000-0000000000B2","name":"Docs","parent":"5C000000-0000-4000-8000-0000000000B1","collapsed":true}]}"#) {
            PinFolders.readAgain()
            return (PinFolders.folders(Space.firstID).count, {
                PinFolders.set(Space.firstID, [PinFolder(id: UUID(), name: "New", parent: nil, collapsed: false)], from: nil)
            })
        },
        List(name: "bookmarks-\(profile).json", file: #"[{"id":"5C000000-0000-4000-8000-0000000000C1","title":"One","url":"https:\/\/one.example\/"},{"id":"5C000000-0000-4000-8000-0000000000C2","title":"Folder","children":[{"id":"5C000000-0000-4000-8000-0000000000C3","title":"Two","url":"https:\/\/two.example\/"}]}]"#) {
            let bookmarks = Bookmarks(file: "bookmarks-\(profile).json")
            return (bookmarks.roots.count, { bookmarks.adopt([.site("New", URL(string: "https://new.example/")!)]) })
        },
        List(name: "archive-\(profile).json", file: """
            [{"id":"5C000000-0000-4000-8000-0000000000D1","url":"https:\\/\\/one.example\\/","title":"One","closed":"\(archived)"},
            {"id":"5C000000-0000-4000-8000-0000000000D2","url":"https:\\/\\/two.example\\/","title":"Two","closed":"\(archived)"}]
            """) {
            let archive = Archive(file: "archive-\(profile).json")
            return (archive.tabs.count, { archive.add(URL(string: "https://new.example/")!, title: "New") })
        },
        List(name: "downloads.json", file: #"[{"name":"one.pdf","from":"one.example","path":"\/tmp\/one.pdf","date":700000000,"number":1},{"name":"two.pdf","from":"two.example","path":"\/tmp\/two.pdf","date":700000000,"address":"https:\/\/two.example\/two.pdf","number":2}]"#) {
            let loot = Loot()
            return (loot.kept.count, { loot.add(Keep(name: "new.pdf", from: "new.example", path: "/tmp/new.pdf", date: Date())) })
        },
        List(name: "history-\(profile).json", file: #"[{"url":"https:\/\/one.example\/","key":"https:\/\/one.example\/","title":"One","count":3,"last":700000000},{"url":"https:\/\/two.example\/","key":"https:\/\/two.example\/","title":"Two","count":1,"last":700000000}]"#) {
            let history = History(file: "history-\(profile).json")
            history.settleLoad()
            return (history.everything().count, {
                history.record(URL(string: "https://new.example/")!, title: "New")
                history.flush()
            })
        },
        // With nothing to read there is always the first space.
        List(name: "spaces.json", file: #"[{"id":"00000000-0000-0000-0000-000000000001","name":"Personal","colour":0},{"id":"5C000000-0000-4000-8000-000000000001","name":"Work","colour":2,"sharesSignIns":true}]"#, none: 1) {
            (Spaces.read().count, { Spaces.write([Space.first(), Space(id: UUID(), name: "New", colour: 0), Space(id: UUID(), name: "Newer", colour: 1)]) })
        },
    ]

    /// A date the archive still keeps, as it writes one.
    private static let archived = ISO8601DateFormatter().string(from: Date())

    private func aside(_ name: String) throws -> [Data] {
        try files.contentsOfDirectory(atPath: Store.folder.path)
            .filter { $0.hasPrefix(name.dropLast(5) + ".unreadable-") && $0.hasSuffix(".json") }
            .map { name in
                try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: Store.file(name).path)
                return try Data(contentsOf: Store.file(name))
            }
    }

    private func put(_ data: Data, _ list: List, closed: Bool = false) throws {
        try data.write(to: Store.file(list.name))
        if closed { try files.setAttributes([.posixPermissions: 0], ofItemAtPath: Store.file(list.name).path) }
    }

    private func onDisk(_ list: List) -> Data? {
        Disk.drain()
        try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: Store.file(list.name).path)
        return try? Data(contentsOf: Store.file(list.name))
    }

    /// The first half of it, as a write that stopped there leaves it.
    private func half(_ list: List) -> Data {
        let whole = Data(list.file.utf8)
        return whole.prefix(whole.count / 2)
    }

    // MARK: - what holds for each

    func testYesterdaysFileReadsAndIsSavedOver() throws {
        for list in lists {
            let whole = Data(list.file.utf8)
            try put(whole, list)
            let opened = list.open()
            XCTAssertEqual(opened.count, 2, list.name)
            XCTAssertEqual(onDisk(list), whole, "\(list.name): reading it changes nothing")
            opened.change()
            XCTAssertNotEqual(onDisk(list), whole, "\(list.name): a change is saved")
            XCTAssertEqual(try aside(list.name), [], list.name)
            sweep()
        }
    }

    func testAHalfWrittenFileIsSetAsideBeforeTheNextSave() throws {
        for list in lists {
            let bad = half(list)
            try put(bad, list)
            let opened = list.open()
            XCTAssertEqual(opened.count, list.none, list.name)
            XCTAssertEqual(try aside(list.name), [bad], list.name)
            opened.change()
            XCTAssertNotNil(onDisk(list), "\(list.name): the change is saved, as a new list")
            XCTAssertEqual(try aside(list.name), [bad], list.name)
            sweep()
        }
    }

    func testAnEmptyFileIsAsGoodAsNone() throws {
        for list in lists {
            try put(Data(), list)
            let opened = list.open()
            XCTAssertEqual(opened.count, list.none, list.name)
            opened.change()
            XCTAssertNotEqual(onDisk(list), Data(), "\(list.name): the change is saved")
            XCTAssertEqual(try aside(list.name), [], "\(list.name): there was nothing to keep")
            sweep()
        }
    }

    func testAFileClosedToLunIsSetAsideWhole() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        for list in lists {
            let whole = Data(list.file.utf8)
            try put(whole, list, closed: true)
            let opened = list.open()
            XCTAssertEqual(opened.count, list.none, list.name)
            opened.change()
            XCTAssertNotNil(onDisk(list), list.name)
            XCTAssertEqual(try aside(list.name), [whole], "\(list.name): nothing was wrong with what it held")
            sweep()
        }
    }

    /// `work` with a folder that takes no rename.
    private func whileLocked(_ work: () throws -> Void) throws {
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: Store.folder.path)
        defer { try? files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Store.folder.path) }
        try work()
    }

    /// The folder takes no rename while the file is first read, and takes
    /// writes again after: only Lun's own guard is left to keep the file. The
    /// next save puts it aside whole and is itself on disk, the damaged one
    /// and the one that had nothing wrong with it but that it didn't open.
    func testAFileThatCantBeSetAsideIsSoByTheFirstSaveThatCan() throws {
        try XCTSkipIf(geteuid() == 0, "nothing is closed to root")
        for list in lists {
            for (what, data, closed) in [("cut off", half(list), false), ("closed", Data(list.file.utf8), true)] {
                try put(data, list, closed: closed)
                var opened: (count: Int, change: @MainActor () -> Void)?
                try whileLocked { opened = list.open() }
                XCTAssertEqual(opened?.count, list.none, "\(list.name) \(what)")
                XCTAssertTrue(Store.held(Store.file(list.name)), "\(list.name) \(what)")
                XCTAssertEqual(try aside(list.name), [], "\(list.name) \(what)")
                opened?.change()
                let saved = onDisk(list)
                XCTAssertNotNil(saved, "\(list.name) \(what): the run saves nothing")
                XCTAssertNotEqual(saved, data, "\(list.name) \(what): the run saves nothing")
                XCTAssertEqual(try aside(list.name), [data], "\(list.name) \(what): written over")
                XCTAssertFalse(Store.held(Store.file(list.name)), "\(list.name) \(what)")
                sweep()
            }
        }
    }

    /// Mended while it was held, it reads for whoever asks next; the list in
    /// memory is still one that was made without it, and doesn't go over it.
    func testAFileMendedWhileItWasHeldIsNotWrittenOver() throws {
        let file = Store.file("session.json"), whole = Data(Self.row.utf8)
        let mine = Session.Shape(tabs: [Session.Entry(url: "https://new.example/", title: "New")], active: 0)
        try whole.prefix(40).write(to: file)
        try whileLocked {
            XCTAssertEqual(Session.read().tabs.count, 0)
            Session.write(now: true, mine)
        }
        XCTAssertEqual(try Data(contentsOf: file), whole.prefix(40), "nothing to be done about it yet")
        try whole.write(to: file)
        XCTAssertEqual(Session.read().tabs.count, 2)
        Session.write(now: true, mine)
        XCTAssertEqual(try aside("session.json"), [whole])
        XCTAssertEqual(Session.read().tabs.map(\.url), ["https://new.example/"])
        Session.write(now: true, Session.Shape(tabs: [], active: 0))
        XCTAssertEqual(try aside("session.json"), [whole], "once, and then saved as ever")
    }

    /// One gone since is held no longer.
    func testAFileGoneWhileItWasHeldLeavesItsPlaceFree() throws {
        let file = Store.file("session.json")
        try Data("{".utf8).write(to: file)
        try whileLocked { _ = Session.read() }
        XCTAssertTrue(Store.held(file))
        try files.removeItem(at: file)
        XCTAssertFalse(Store.held(file))
    }

    // MARK: - what is used meanwhile

    /// pins.json held where it is: the pins the tabs' files have are this
    /// run's, and they are not saved as if there had been no pins.json.
    func testPinsFromTheTabsAreNotWrittenOverPinsThatDidntRead() throws {
        let pin = Session.Entry(url: "https://mail.example/inbox", title: "Mail", pin: "M", home: "https://mail.example/", pinID: UUID())
        Session.write(now: true, Session.Shape(tabs: [pin], active: 0))
        let list = try XCTUnwrap(lists.first { $0.name == "pins.json" })
        let bad = half(list)

        try put(bad, list)
        try whileLocked {
            Pins.readAgain()
            Disk.drain()
        }
        XCTAssertEqual(Pins.defs(Space.firstID).map(\.home), ["https://mail.example/"])
        XCTAssertEqual(onDisk(list), bad)

        // Set aside, those pins are the ones there are.
        Pins.readAgain()
        Disk.drain()
        XCTAssertEqual(try aside("pins.json"), [bad])
        XCTAssertEqual(Pins.decode(try Data(contentsOf: Store.file("pins.json")))?.bySpace[Space.firstID]?.map(\.home), ["https://mail.example/"])
    }

    /// The spaces changed while spaces.json is held: the change holds in the
    /// run, and the file is as it was, until it can be set aside.
    func testSpacesChangedWhileTheFileIsHeldAreKeptInTheRun() throws {
        let list = try XCTUnwrap(lists.first { $0.name == "spaces.json" })
        let bad = half(list)
        try put(bad, list)
        let made = Space(id: UUID(), name: "Made", colour: 1), more = Space(id: UUID(), name: "More", colour: 2)
        try whileLocked {
            XCTAssertEqual(Spaces.read().map(\.id), [Space.firstID])
            Spaces.write([Space.first(), made])
            XCTAssertEqual(Spaces.read().map(\.id), [Space.firstID, made.id])
        }
        XCTAssertEqual(Spaces.read().map(\.id), [Space.firstID, made.id])
        XCTAssertEqual(onDisk(list), bad)
        Spaces.write(Spaces.read() + [more])
        XCTAssertEqual(try aside("spaces.json"), [bad])
        XCTAssertEqual(try JSONDecoder().decode([Space].self, from: XCTUnwrap(onDisk(list))).map(\.id), [Space.firstID, made.id, more.id])
    }

    // MARK: - a file that wouldn't open for a moment

    /// The error a file gives with as many files open as Lun may have.
    private func tooManyOpen(_ file: URL) throws -> Error {
        var limit = rlimit()
        getrlimit(RLIMIT_NOFILE, &limit)
        var none = limit
        none.rlim_cur = 1
        setrlimit(RLIMIT_NOFILE, &none)
        defer { setrlimit(RLIMIT_NOFILE, &limit) }
        do {
            _ = try Data(contentsOf: file)
        } catch {
            return error
        }
        throw XCTSkip("the file opened all the same")
    }

    func testAFileThatWontOpenForAMomentIsTriedAgain() throws {
        let file = Store.file("session.json")
        try Data(Self.row.utf8).write(to: file)
        let busy = try tooManyOpen(file)
        var tries = 0
        let read = Store.read(file, { String(decoding: $0, as: UTF8.self) }, from: {
            tries += 1
            if tries < 3 { throw busy }
            return try Data(contentsOf: $0)
        })
        XCTAssertEqual(read, Self.row)
        XCTAssertEqual(tries, 3)
        XCTAssertFalse(Store.held(file))
        XCTAssertEqual(try aside("session.json"), [])
    }

    /// Still so after half a second: set aside, whole, and not left where no
    /// save of the run could land.
    func testAFileThatGoesOnNotOpeningIsSetAsideAndTheRunIsSaved() throws {
        let file = Store.file("session.json")
        try Data(Self.row.utf8).write(to: file)
        let busy = try tooManyOpen(file)
        XCTAssertNil(Store.read(file, { $0 }, from: { _ in throw busy }))
        XCTAssertFalse(Store.held(file))
        Session.write(now: true, Session.Shape(tabs: [Session.Entry(url: "https://new.example/", title: "New")], active: 0))
        XCTAssertEqual(Session.read().tabs.map(\.url), ["https://new.example/"])
        XCTAssertEqual(try aside("session.json"), [Data(Self.row.utf8)])
    }

    /// Every file taken that Lun may have open, and still so at the next
    /// list: each is read all the same, and saved.
    func testListsAreReadAndSavedWithEveryFileTaken() throws {
        let file = Store.file("session.json")
        try Data(Self.row.utf8).write(to: file)
        // The launch's first list, with the one kept back.
        XCTAssertEqual(Session.read().tabs.count, 2)

        var limit = rlimit()
        getrlimit(RLIMIT_NOFILE, &limit)
        var fewer = limit
        fewer.rlim_cur = min(limit.rlim_cur, 1024)
        setrlimit(RLIMIT_NOFILE, &fewer)
        var taken: [Int32] = [], full: Int32 = 0
        while true {
            let one = Darwin.open("/dev/null", O_RDONLY)
            guard one >= 0 else {
                full = errno
                break
            }
            taken.append(one)
        }
        let first = Session.read().tabs.count
        Session.write(now: true, Session.Shape(tabs: [Session.Entry(url: "https://new.example/", title: "New")], active: 0))
        let second = Session.read().tabs.map(\.url)
        taken.forEach { close($0) }
        setrlimit(RLIMIT_NOFILE, &limit)

        XCTAssertEqual(full, EMFILE)
        XCTAssertEqual(first, 2)
        XCTAssertEqual(second, ["https://new.example/"])
        XCTAssertEqual(try aside("session.json"), [])
    }

    /// One closed to Lun is the same in a moment: no launch waits for it.
    func testAFileClosedToLunIsNotTriedAgain() throws {
        let file = Store.file("session.json")
        try Data(Self.row.utf8).write(to: file)
        var tries = 0
        XCTAssertNil(Store.read(file, { $0 }, from: { _ in
            tries += 1
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                          userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))])
        }))
        XCTAssertEqual(tries, 2, "once, and once more with nobody else at the file")
        XCTAssertEqual(try aside("session.json"), [Data(Self.row.utf8)])
    }

    /// Set aside twice in one second: both are kept.
    func testTwoSetAsideInOneSecondAreBothKept() throws {
        let file = Store.file("session.json")
        for text in ["{", "["] {
            try Data(text.utf8).write(to: file)
            Store.quarantine(file)
        }
        XCTAssertEqual(Set(try aside("session.json")), [Data("{".utf8), Data("[".utf8)])
    }
}
