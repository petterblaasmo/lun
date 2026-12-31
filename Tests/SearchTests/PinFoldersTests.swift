import XCTest
@testable import Search

/// Folders among the pinned rows (PinFolders.swift): the files staying
/// readable both ways, what is drawn, what may go where, and Arc's nested
/// folders coming in nested. In memory only.
final class PinFoldersTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func def(_ letter: String, folder: UUID? = nil) -> PinDef {
        PinDef(id: UUID(), letter: letter, home: "https://\(letter.lowercased()).example/",
               title: letter, name: nil, listed: true, folder: folder)
    }

    private func folder(_ name: String, in parent: UUID? = nil, collapsed: Bool = false) -> PinFolder {
        PinFolder(id: UUID(), name: name, parent: parent, collapsed: collapsed)
    }

    // MARK: - the files

    func testAPinInNoFolderIsWrittenAsItAlwaysWas() throws {
        let data = try JSONEncoder().encode(def("A"))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertFalse(keys.contains("folder"))
    }

    func testAPinsFolderRoundTripsAndAnOldPinReadsAsInNone() throws {
        let f = UUID()
        let a = def("A", folder: f)
        XCTAssertEqual(try JSONDecoder().decode(PinDef.self, from: JSONEncoder().encode(a)), a)
        let old = #"{"id":"\#(UUID().uuidString)","letter":"G","home":"https://g.example/","title":"G"}"#
        XCTAssertNil(try JSONDecoder().decode(PinDef.self, from: Data(old.utf8)).folder)
    }

    func testAPinsFileWithFoldersStillReadsAsPins() throws {
        let space = UUID()
        let a = def("A", folder: UUID())
        let data = try XCTUnwrap(Pins.encode(bySpace: [space: [a]], shared: []))
        XCTAssertEqual(Pins.decode(data)?.bySpace[space], [a])
    }

    func testAFolderSavedWithoutItsStateIsOpenAtTheTop() throws {
        let id = UUID()
        let json = #"{"id":"\#(id.uuidString)","name":"Work","parent":"not an id"}"#
        let read = try JSONDecoder().decode(PinFolder.self, from: Data(json.utf8))
        XCTAssertEqual(read, PinFolder(id: id, name: "Work", parent: nil, collapsed: false))
    }

    func testASpaceWhoseFoldersDontReadLosesNoOtherSpace() throws {
        let good = UUID(), bad = UUID()
        let work = folder("Work")
        let encoded = try XCTUnwrap(PinFolders.encode([good: [work]]))
        var top = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        top[bad.uuidString] = [["name": 3]]
        top["not a space"] = []
        let read = PinFolders.decode(try JSONSerialization.data(withJSONObject: top))
        XCTAssertEqual(read, [good: [work]])
    }

    /// pin-folders.json that isn't a list by space at all reads as no
    /// folders, and is set aside, not left for the next folder made to
    /// write over. One bad space in it is no reason to move the file.
    func testAFoldersFileThatDoesNotReadIsSetAside() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pin-folders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("pin-folders.json")
        let bad = Data("[1, 2".utf8)
        try bad.write(to: file)
        XCTAssertEqual(PinFolders.read(file), [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let aside = try XCTUnwrap(FileManager.default.contentsOfDirectory(atPath: folder.path)
            .first { $0.hasPrefix("pin-folders.unreadable-") })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(aside)), bad)

        let space = UUID(), work = self.folder("Work")
        var top = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(PinFolders.encode([space: [work]]))) as? [String: Any])
        top[UUID().uuidString] = [["name": 3]]
        try JSONSerialization.data(withJSONObject: top).write(to: file)
        XCTAssertEqual(PinFolders.read(file), [space: [work]])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "a file that reads stays where it is")
    }

    func testSharingAPinTakesItOutOfItsFolder() {
        let a = def("A", folder: UUID())
        let moved = Pins.share(a.id, own: [a], shared: [])
        XCTAssertNil(moved.shared.first?.folder)
    }

    // MARK: - what is drawn

    func testFoldersComeFirstThenPinsEachFolderFollowedByWhatItHolds() {
        let work = folder("Work"), docs = folder("Docs", in: work.id)
        let a = def("A"), b = def("B", folder: work.id), c = def("C", folder: docs.id)
        let lines = PinTree.lines(pins: [a, b, c].map { ($0.id, $0.folder) }, folders: [work, docs])
        XCTAssertEqual(lines, [
            .folder(work, depth: 0),
            .folder(docs, depth: 1),
            .pin(c.id, depth: 2),
            .pin(b.id, depth: 1),
            .pin(a.id, depth: 0),
        ])
    }

    func testAFoldedFolderHidesWhatItHoldsButThePageYouAreOn() {
        let work = folder("Work", collapsed: true), docs = folder("Docs", in: work.id)
        let b = def("B", folder: work.id), c = def("C", folder: docs.id)
        let pins = [b, c].map { ($0.id, $0.folder) }
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work, docs]), [.folder(work, depth: 0)])
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work, docs], showing: c.id),
                       [.folder(work, depth: 0), .pin(c.id, depth: 2)])
    }

    /// #461: a folded folder still shows its pins holding a page, under
    /// it; pins at rest fold away, and opening it shows all, as before.
    func testAFoldedFolderKeepsItsOpenPinsInSight() {
        var work = folder("Work", collapsed: true)
        let docs = folder("Docs", in: work.id)
        let a = def("A", folder: work.id), b = def("B", folder: work.id), c = def("C", folder: docs.id)
        let pins = [a, b, c].map { ($0.id, $0.folder) }
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work, docs], open: [b.id, c.id]),
                       [.folder(work, depth: 0), .pin(c.id, depth: 2), .pin(b.id, depth: 1)])
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work, docs], open: []), [.folder(work, depth: 0)])
        work.collapsed = false
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work, docs], open: [b.id]),
                       PinTree.lines(pins: pins, folders: [work, docs]))
    }

    func testAPinWhoseFolderIsGoneIsAtTheTop() {
        let a = def("A", folder: UUID())
        XCTAssertEqual(PinTree.lines(pins: [(a.id, a.folder)], folders: []), [.pin(a.id, depth: 0)])
    }

    func testOrderedPutsThePinsInTheOrderTheyAreDrawn() {
        let work = folder("Work")
        let a = def("A"), b = def("B", folder: work.id)
        XCTAssertEqual(PinTree.ordered([a, b], folders: [work]), [b, a])
    }

    // MARK: - what may go where

    func testAFolderThatWouldHoldItselfOrHasNoParentGoesToTheTop() {
        var x = folder("X"), y = folder("Y")
        x.parent = y.id
        y.parent = x.id
        let lost = folder("Lost", in: UUID())
        let clean = PinTree.sanitized([x, y, lost])
        XCTAssertTrue(clean.contains { $0.parent == nil && ($0.id == x.id || $0.id == y.id) })
        XCTAssertNil(clean.first { $0.id == lost.id }?.parent)
        XCTAssertEqual(PinTree.lines(pins: [], folders: [x, y, lost]).count, 3)
    }

    func testRepeatedFolderIDsKeepTheFirstAndRowsStayInOrder() {
        let work = folder("Work"), child = folder("Notes", in: work.id)
        var duplicate = work
        duplicate.name = "Other"
        duplicate.collapsed = true
        var live = folder("Feed")
        live.feed = URL(string: "https://example.org/feed")
        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), e = UUID()
        let rows: [(id: UUID, folder: UUID?)] = [
            (a, live.id), (b, work.id), (c, UUID()), (d, child.id), (e, work.id)
        ]
        XCTAssertEqual(PinTree.lines(pins: rows, folders: [child, work, duplicate, live]), [
            .folder(work, depth: 0), .folder(child, depth: 1), .pin(d, depth: 2),
            .pin(b, depth: 1), .pin(e, depth: 1), .folder(live, depth: 0),
            .pin(a, depth: 0), .pin(c, depth: 0)
        ])
        XCTAssertEqual(PinTree.lines(pins: rows, folders: []), rows.map { .pin($0.id, depth: 0) })
        let levels = PinTree.levels(pins: rows, folders: [child, work, duplicate, live])
        XCTAssertEqual(levels[nil], [.folder(work.id), .folder(live.id), .pin(a), .pin(c)])
        XCTAssertEqual(levels[work.id], [.folder(child.id), .pin(b), .pin(e)])
        XCTAssertEqual(levels[child.id], [.pin(d)])
        XCTAssertNil(levels[live.id], "a live folder holds no level of its own")
    }

    /// Which folder of a ring is cut loose, and one outside it that only
    /// leads into it, goes by the order they are in: as it did when every
    /// step looked the whole list through.
    func testARingIsCutWhereTheFirstFolderToMeetItStands() {
        var a = folder("A"), b = folder("B"), c = folder("C")
        a.parent = b.id
        b.parent = c.id
        c.parent = b.id
        XCTAssertEqual(PinTree.sanitized([a, b, c]).map(\.parent), [nil, nil, b.id])
        XCTAssertEqual(PinTree.sanitized([b, c, a]).map(\.parent), [nil, b.id, b.id])
        XCTAssertEqual(PinTree.sanitized([c, a, b]).map(\.parent), [nil, b.id, c.id])
    }

    func testAFolderHundredsDeepStaysWhereItIsWhicheverComesFirst() {
        let deep = chain(400)
        XCTAssertEqual(PinTree.sanitized(deep), deep)
        let upsideDown = Array(deep.reversed())
        XCTAssertEqual(PinTree.sanitized(upsideDown), upsideDown)
        XCTAssertEqual(PinTree.lines(pins: [], folders: upsideDown).map(\.depth), Array(0..<400))
        // A ring at the very top of it takes only the ring apart.
        var ring = deep
        ring[0].parent = deep[1].id
        XCTAssertEqual(PinTree.sanitized(ring), deep)
    }

    /// Folders `count` deep, each inside the one before: 1 › 2 › 3 › …
    private func chain(_ count: Int) -> [PinFolder] {
        var out: [PinFolder] = []
        for level in 1...count { out.append(folder("\(level)", in: out.last?.id)) }
        return out
    }

    func testFoldersNestDeeperThanThreeAndStayWhereTheyAre() {
        let deep = chain(9)
        let clean = PinTree.sanitized(deep)
        XCTAssertEqual(clean, deep)
        XCTAssertEqual(PinTree.depth(of: deep[8].id, in: clean), 9)
        XCTAssertEqual(PinTree.lines(pins: [], folders: deep).map { line -> Int in
            if case .folder(_, let depth) = line { return depth }; return -1
        }, Array(0..<9))
    }

    /// Eight levels, there and back through iCloud.
    func testADeepTreeOfPinFoldersComesBackWhole() throws {
        var deep: [PinFolder] = []
        for level in 1...8 { deep.append(PinFolder(id: UUID(), name: "L\(level)", parent: deep.last?.id)) }
        let record = try XCTUnwrap(ICloudMerge.encode(deep.map { ICloudMerge.forCloud($0) }))
        let theirs = try XCTUnwrap(ICloudMerge.decode([PinFolder].self, record))
        XCTAssertEqual(PinTree.sanitized(ICloudMerge.adopt(folders: theirs, local: [], joining: false)), deep)
    }

    func testNestingGoesOnAndNeverInsideItself() {
        let deep = chain(5)
        let other = folder("Other"), inner = folder("Inner", in: other.id)
        let all = deep + [other, inner]
        XCTAssertTrue(PinTree.canMake(in: deep[4].id, in: all))
        XCTAssertTrue(PinTree.canMove(other.id, into: deep[4].id, in: all))
        XCTAssertFalse(PinTree.canMove(deep[0].id, into: deep[4].id, in: all), "into a folder inside it")
        XCTAssertFalse(PinTree.canMove(deep[1].id, into: deep[3].id, in: all), "into a folder inside it")
        XCTAssertFalse(PinTree.canMove(deep[0].id, into: deep[0].id, in: all), "into itself")
        XCTAssertTrue(PinTree.canMove(deep[4].id, into: nil, in: all))
        XCTAssertTrue(PinTree.canMove(deep[4].id, into: inner.id, in: all))
    }

    func testAMenuSetsADeepFolderInNoFurtherThanTheColumnDoes() {
        let titles = PinFolderMenu.entries(chain(9)).map(\.title)
        XCTAssertEqual(titles[3], String(repeating: " ", count: 12) + "4")
        XCTAssertEqual(titles[8], String(repeating: " ", count: 4 * Metrics.nestDeepest) + "9")
    }

    func testTheInsetGrowsByLessPastTheFirstLevelsAndStops() {
        let insets = (0...12).map(Metrics.nestInset)
        XCTAssertEqual(insets[0], 0)
        XCTAssertEqual(insets[3], 3 * Metrics.nestStep)
        XCTAssertEqual(insets[4] - insets[3], Metrics.nestStepDeep)
        XCTAssertEqual(insets[12], insets[Metrics.nestDeepest])
        XCTAssertEqual(insets, insets.sorted(), "never less in for a deeper line")
        // A column of 176, the least before it went down to Metrics.sideMin
        // (#767), still leaves a title its room at any depth: the column's
        // insets, the row's own air, the fold mark, the icon.
        let left = 176 - 2 * Metrics.sideInset - 2 * 10 - insets[12] - 10 - 6 - 17 - 8
        XCTAssertGreaterThanOrEqual(left, Metrics.tabTitleRoom)
    }

    func testRemovingAFolderHandsWhatItHeldToItsParent() {
        let work = folder("Work"), docs = folder("Docs", in: work.id), old = folder("Old", in: docs.id)
        let a = def("A", folder: docs.id), b = def("B", folder: work.id)
        let after = PinTree.removing(docs.id, folders: [work, docs, old], pins: [a, b])
        XCTAssertEqual(after.folders.map(\.id), [work.id, old.id])
        XCTAssertEqual(after.folders.last?.parent, work.id)
        XCTAssertEqual(after.pins.map(\.folder), [work.id, work.id])
    }

    func testAnImportMakesNoEmptyFolder() {
        let mine = folder("Mine"), work = folder("Work"), docs = folder("Docs", in: work.id), empty = folder("Empty")
        let a = def("A", folder: docs.id)
        let kept = PinTree.withoutEmpty([mine, work, docs, empty], keeping: [mine.id], pins: [a])
        XCTAssertEqual(kept.map(\.id), [mine.id, work.id, docs.id])
    }

    // MARK: - a pin let go among the rows

    /// Work (a heading) at 0–24, its pin B at 30–62, then A at 68–100.
    private func measured(_ work: PinFolder, _ b: PinDef, _ a: PinDef) -> [(line: PinTree.Line, frame: CGRect)] {
        [(.folder(work, depth: 0), CGRect(x: 0, y: 0, width: 200, height: 24)),
         (.pin(b.id, depth: 1), CGRect(x: 0, y: 30, width: 200, height: 32)),
         (.pin(a.id, depth: 0), CGRect(x: 0, y: 68, width: 200, height: 32))]
    }

    func testLetGoOverAFoldersHeadingGoesIntoIt() {
        let work = folder("Work"), b = def("B", folder: work.id), a = def("A")
        let place = PinTree.place(y: 10, lines: measured(work, b, a), folders: [b.id: work.id, a.id: nil], carrying: a.id)
        XCTAssertEqual(place, PinTree.Place(folder: work.id))
    }

    func testLetGoOverAPinGoesBesideItInItsFolder() {
        let work = folder("Work"), b = def("B", folder: work.id), a = def("A")
        let lines = measured(work, b, a)
        let folders: [UUID: UUID?] = [b.id: work.id, a.id: nil]
        XCTAssertEqual(PinTree.place(y: 35, lines: lines, folders: folders, carrying: a.id),
                       PinTree.Place(folder: work.id, anchor: b.id, after: false))
        XCTAssertEqual(PinTree.place(y: 60, lines: lines, folders: folders, carrying: a.id),
                       PinTree.Place(folder: work.id, anchor: b.id, after: true))
    }

    func testLetGoOnItselfOrBetweenLinesMovesNothing() {
        let work = folder("Work"), b = def("B", folder: work.id), a = def("A")
        let lines = measured(work, b, a)
        let folders: [UUID: UUID?] = [b.id: work.id, a.id: nil]
        XCTAssertNil(PinTree.place(y: 80, lines: lines, folders: folders, carrying: a.id))
        XCTAssertNil(PinTree.place(y: 27, lines: lines, folders: folders, carrying: a.id))
    }

    /// The carried pin is drawn under the hand, its line measured there:
    /// carried down over A, it is found over A too, and A still takes it
    /// (#1406: it came first, and nothing moved).
    func testThePinCarriedNeverHidesTheLineUnderIt() {
        let work = folder("Work"), b = def("B", folder: work.id), a = def("A")
        var lines = measured(work, b, a)
        lines[1].frame.origin.y = 66
        let folders: [UUID: UUID?] = [b.id: work.id, a.id: nil]
        XCTAssertEqual(PinTree.place(y: 90, lines: lines, folders: folders, carrying: b.id),
                       PinTree.Place(folder: nil, anchor: a.id, after: true))
        XCTAssertEqual(PinTree.place(y: 75, lines: lines, folders: folders, carrying: b.id),
                       PinTree.Place(folder: nil, anchor: a.id, after: false))
    }

    func testLetGoPastEitherEndGoesToTheTop() {
        let work = folder("Work"), b = def("B", folder: work.id), a = def("A")
        let lines = measured(work, b, a)
        let folders: [UUID: UUID?] = [b.id: work.id, a.id: nil]
        XCTAssertEqual(PinTree.place(y: 400, lines: lines, folders: folders, carrying: b.id), PinTree.Place(folder: nil))
        XCTAssertEqual(PinTree.place(y: -10, lines: lines, folders: folders, carrying: b.id),
                       PinTree.Place(folder: nil, anchor: work.id), "first at the top, above the folders too (#539)")
    }

    // MARK: - pins and folders in any order (#539)

    func testAFolderStandsUnderThePinsKeptAboveIt() {
        let a = def("A"), b = def("B"), c = def("C")
        var work = folder("Work")
        let pins = [a, b, c].map { ($0.id, $0.folder) }
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work]).first, .folder(work, depth: 0), "none kept: first, as always")
        work.pinsAbove = [a.id, b.id]
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work]),
                       [.pin(a.id, depth: 0), .pin(b.id, depth: 0), .folder(work, depth: 0), .pin(c.id, depth: 0)])
        // A pin kept above it gone: it stays under the rest.
        XCTAssertEqual(PinTree.lines(pins: [a, c].map { ($0.id, $0.folder) }, folders: [work]),
                       [.pin(a.id, depth: 0), .folder(work, depth: 0), .pin(c.id, depth: 0)])
        XCTAssertEqual(PinTree.lines(pins: [c].map { ($0.id, $0.folder) }, folders: [work]),
                       [.folder(work, depth: 0), .pin(c.id, depth: 0)], "all gone: first")
        // Never above the folder before it.
        var home = folder("Home")
        home.pinsAbove = [a.id]
        XCTAssertEqual(PinTree.lines(pins: pins, folders: [work, home]),
                       [.pin(a.id, depth: 0), .pin(b.id, depth: 0), .folder(work, depth: 0), .folder(home, depth: 0), .pin(c.id, depth: 0)])
    }

    func testAPinGoesBeforeAFolderAndTheFoldersStayAmongTheRest() {
        let work = folder("Work")
        let a = def("A"), b = def("B", folder: work.id), c = def("C")
        let pins = [a, b, c].map { ($0.id, $0.folder) }
        // C before Work: the top is C, Work (B), A.
        let first = PinTree.placing([c.id], at: PinTree.Place(folder: nil, anchor: work.id), pins: pins, folders: [work])
        XCTAssertEqual(first.pins, [c.id, b.id, a.id])
        XCTAssertEqual(first.folders.first?.pinsAbove, [c.id])
        let drawn = first.pins.map { id in (id, id == b.id ? Optional(work.id) : nil) }
        XCTAssertEqual(PinTree.lines(pins: drawn, folders: first.folders).map(\.id), [c.id, work.id, b.id, a.id])
        // A up above C: Work stays under C.
        let second = PinTree.placing([a.id], at: PinTree.Place(folder: nil, anchor: c.id), pins: drawn, folders: first.folders)
        XCTAssertEqual(second.pins, [a.id, c.id, b.id])
        XCTAssertEqual(second.folders.first?.pinsAbove, [a.id, c.id])
        // C into Work: Work now under A alone.
        let third = PinTree.placing([c.id], at: PinTree.Place(folder: work.id), pins: second.pins.map { ($0, $0 == b.id ? Optional(work.id) : nil) },
                                    folders: second.folders)
        XCTAssertEqual(third.folders.first?.pinsAbove, [a.id])
        XCTAssertEqual(third.pins, [a.id, b.id, c.id])
    }

    func testAFolderGoesBesideAPinOrLastAtTheTop() {
        let work = folder("Work"), home = folder("Home")
        let a = def("A"), b = def("B")
        let pins = [a, b].map { ($0.id, $0.folder) }
        let after = PinTree.moving(work.id, to: PinTree.FolderPlace(parent: nil, anchor: a.id, after: true), in: [work, home], pins: pins)
        XCTAssertEqual(PinTree.lines(pins: pins, folders: after).map(\.id), [home.id, a.id, work.id, b.id])
        let last = PinTree.moving(home.id, to: PinTree.FolderPlace(parent: nil, anchor: b.id, after: true), in: after, pins: pins)
        XCTAssertEqual(PinTree.lines(pins: pins, folders: last).map(\.id), [a.id, work.id, b.id, home.id])
        // Its menu's Move Folder To › Top: after the top's folders, as ever.
        let docs = folder("Docs", in: work.id)
        let out = PinTree.moving(docs.id, to: PinTree.FolderPlace(parent: nil), in: last + [docs], pins: pins)
        XCTAssertEqual(PinTree.lines(pins: pins, folders: out).map(\.id), [a.id, work.id, b.id, home.id, docs.id])
    }

    func testAPinOverAHeadingGoesBeforeItOrAfterAFoldedOne() {
        let work = folder("Work"), folded = folder("Old", collapsed: true), a = def("A"), b = def("B", folder: work.id)
        let lines: [(line: PinTree.Line, frame: CGRect)] = [
            (.folder(work, depth: 0), CGRect(x: 0, y: 0, width: 200, height: 30)),
            (.pin(b.id, depth: 1), CGRect(x: 0, y: 32, width: 200, height: 30)),
            (.folder(folded, depth: 0), CGRect(x: 0, y: 64, width: 200, height: 30)),
            (.pin(a.id, depth: 0), CGRect(x: 0, y: 96, width: 200, height: 30))]
        let owners: [UUID: UUID?] = [a.id: nil, b.id: work.id]
        XCTAssertEqual(PinTree.place(y: 4, lines: lines, folders: owners, carrying: a.id), PinTree.Place(folder: nil, anchor: work.id))
        XCTAssertEqual(PinTree.place(y: 15, lines: lines, folders: owners, carrying: a.id), PinTree.Place(folder: work.id))
        XCTAssertEqual(PinTree.place(y: 27, lines: lines, folders: owners, carrying: a.id), PinTree.Place(folder: work.id),
                       "an open one's foot: into it, what it holds being under it")
        XCTAssertEqual(PinTree.place(y: 91, lines: lines, folders: owners, carrying: b.id),
                       PinTree.Place(folder: nil, anchor: folded.id, after: true))
        XCTAssertEqual(PinTree.place(y: 79, lines: lines, folders: owners, carrying: b.id), PinTree.Place(folder: folded.id))
        // A folder over the foot of a folded one: after it.
        XCTAssertEqual(PinTree.folderPlace(y: 91, lines: lines, folders: [work, folded], pinFolder: owners, carrying: work.id),
                       PinTree.FolderPlace(parent: nil, anchor: folded.id, after: true))
        // Below every line: last at the top.
        XCTAssertEqual(PinTree.folderPlace(y: 200, lines: lines, folders: [work, folded], pinFolder: owners, carrying: work.id),
                       PinTree.FolderPlace(parent: nil, anchor: a.id, after: true))
    }

    func testADeletedFolderHandsWhatItHeldOverWhereItWas() {
        var work = folder("Work"), home = folder("Home")
        let a = def("A"), b = def("B", folder: work.id), c = def("C")
        work.pinsAbove = [a.id]
        home.pinsAbove = [a.id]
        // A, Work (B), Home, C: Work gone, B is where it was, Home under B.
        let left = PinTree.dissolving(work.id, pins: [a, b, c].map { ($0.id, $0.folder) }, folders: [work, home])
        XCTAssertEqual(left.map(\.id), [home.id])
        XCTAssertEqual(left.first?.pinsAbove, [a.id, b.id])
    }

    func testWhereAFolderStandsIsKeptAndReadByAnOlderFile() throws {
        var work = folder("Work")
        let pin = UUID()
        work.pinsAbove = [pin]
        let data = try XCTUnwrap(PinFolders.encode([UUID(): [work]]))
        XCTAssertEqual(PinFolders.decode(data).values.first, [work])
        XCTAssertFalse(String(decoding: try XCTUnwrap(PinFolders.encode([UUID(): [folder("Plain")]])), as: UTF8.self).contains("pinsAbove"),
                       "a folder above every pin is written as it always was")
        // Synced, both ways.
        let up = try XCTUnwrap(ICloudMerge.encode([ICloudMerge.forCloud(work)]))
        let down = try XCTUnwrap(ICloudMerge.decode([PinFolder].self, up))
        XCTAssertEqual(ICloudMerge.adopt(folders: down, local: [], joining: false).first?.pinsAbove, [pin])
    }

    // MARK: - a folder carried by its heading

    /// Work at 0–30 holding Docs at 32–62 (its pin B at 64–94), then Home
    /// at 96–126, then the pin A at 128–158.
    private func carried(_ work: PinFolder, _ docs: PinFolder, _ home: PinFolder, _ b: PinDef, _ a: PinDef)
        -> [(line: PinTree.Line, frame: CGRect)] {
        [(.folder(work, depth: 0), CGRect(x: 0, y: 0, width: 200, height: 30)),
         (.folder(docs, depth: 1), CGRect(x: 0, y: 32, width: 200, height: 30)),
         (.pin(b.id, depth: 2), CGRect(x: 0, y: 64, width: 200, height: 30)),
         (.folder(home, depth: 0), CGRect(x: 0, y: 96, width: 200, height: 30)),
         (.pin(a.id, depth: 0), CGRect(x: 0, y: 128, width: 200, height: 30))]
    }

    func testAFolderLetGoOverAHeadingGoesBeforeItOrIntoIt() {
        let work = folder("Work"), docs = folder("Docs", in: work.id), home = folder("Home")
        let b = def("B", folder: docs.id), a = def("A")
        let lines = carried(work, docs, home, b, a)
        let all = [work, docs, home]
        let owners: [UUID: UUID?] = [b.id: docs.id, a.id: nil]
        // Home over Work's upper third: before it, at the top; lower: into it.
        XCTAssertEqual(PinTree.folderPlace(y: 4, lines: lines, folders: all, pinFolder: owners, carrying: home.id),
                       PinTree.FolderPlace(parent: nil, anchor: work.id))
        XCTAssertEqual(PinTree.folderPlace(y: 20, lines: lines, folders: all, pinFolder: owners, carrying: home.id),
                       PinTree.FolderPlace(parent: work.id))
        // Docs, nested, carried out over a pin at the top: beside it there.
        XCTAssertEqual(PinTree.folderPlace(y: 140, lines: lines, folders: all, pinFolder: owners, carrying: docs.id),
                       PinTree.FolderPlace(parent: nil, anchor: a.id))
        XCTAssertEqual(PinTree.folderPlace(y: 150, lines: lines, folders: all, pinFolder: owners, carrying: docs.id),
                       PinTree.FolderPlace(parent: nil, anchor: a.id, after: true))
        // Docs before Work: reordered at the top.
        XCTAssertEqual(PinTree.folderPlace(y: -5, lines: lines, folders: all, pinFolder: owners, carrying: docs.id),
                       PinTree.FolderPlace(parent: nil, anchor: work.id))
        // Home over B, in Docs: into Docs, before B.
        XCTAssertEqual(PinTree.folderPlace(y: 70, lines: lines, folders: all, pinFolder: owners, carrying: home.id),
                       PinTree.FolderPlace(parent: docs.id, anchor: b.id))
    }

    func testAFolderNeverGoesIntoItself() {
        let work = folder("Work"), docs = folder("Docs", in: work.id), home = folder("Home")
        let b = def("B", folder: docs.id), a = def("A")
        let lines = carried(work, docs, home, b, a)
        let owners: [UUID: UUID?] = [b.id: docs.id, a.id: nil]
        // Work over its own Docs, or a pin inside it: nothing.
        XCTAssertNil(PinTree.folderPlace(y: 50, lines: lines, folders: [work, docs, home], pinFolder: owners, carrying: work.id))
        XCTAssertNil(PinTree.folderPlace(y: 70, lines: lines, folders: [work, docs, home], pinFolder: owners, carrying: work.id))
        // Work let go where it was: it stays where it is drawn.
        let still = PinTree.folderPlace(y: 10, lines: lines, folders: [work, docs, home], pinFolder: owners, carrying: work.id)
        let kept = still.map { PinTree.moving(work.id, to: $0, in: [work, docs, home], pins: []) } ?? [work, docs, home]
        XCTAssertEqual(PinTree.lines(pins: [], folders: kept), PinTree.lines(pins: [], folders: [work, docs, home]))
        // Home holding a level of its own goes into Docs (2 deep), 4 deep at its foot.
        let inner = folder("Inner", in: home.id)
        XCTAssertEqual(PinTree.folderPlace(y: 50, lines: lines, folders: [work, docs, home, inner], pinFolder: owners, carrying: home.id),
                       PinTree.FolderPlace(parent: docs.id))
        // Docs carried over B, in itself: nothing.
        XCTAssertNil(PinTree.folderPlace(y: 70, lines: lines, folders: [work, docs, home], pinFolder: owners, carrying: docs.id))
        // Between lines: nothing.
        XCTAssertNil(PinTree.folderPlace(y: 31, lines: lines, folders: [work, docs, home], pinFolder: owners, carrying: home.id))
    }

    func testMovingAFolderReordersItAmongItsLevel() {
        let work = folder("Work"), docs = folder("Docs", in: work.id), home = folder("Home"), more = folder("More")
        let all = [work, docs, home, more]
        // More before Work.
        XCTAssertEqual(PinTree.moving(more.id, to: .init(parent: nil, anchor: work.id), in: all, pins: []).map(\.name),
                       ["More", "Work", "Docs", "Home"])
        // Work after the top's folders.
        let last = PinTree.moving(work.id, to: .init(parent: nil), in: all, pins: [])
        XCTAssertEqual(PinTree.lines(pins: [], folders: last).compactMap { line -> String? in
            if case .folder(let f, _) = line { return f.name }; return nil
        }, ["Home", "More", "Work", "Docs"])
        // Home into Work, after Docs.
        let into = PinTree.moving(home.id, to: .init(parent: work.id), in: all, pins: [])
        XCTAssertEqual(into.first { $0.id == home.id }?.parent, work.id)
        XCTAssertEqual(PinTree.lines(pins: [], folders: into).compactMap { line -> String? in
            if case .folder(let f, _) = line { return f.name }; return nil
        }, ["Work", "Docs", "Home", "More"])
    }

    func testOrderedIDsOpenFoldedFolders() {
        let work = folder("Work", collapsed: true)
        let a = def("A"), b = def("B", folder: work.id)
        XCTAssertEqual(PinTree.orderedIDs([(a.id, a.folder), (b.id, b.folder)], folders: [work]), [b.id, a.id])
    }

    // MARK: - a folded folder's peek

    /// Its own pages only, the one looked at last first; one never looked
    /// at after them all, in the folder's order, as are two looked at at
    /// once. Times are made up: no clock is read.
    func testAPeekListsTheFoldersOwnPagesLookedAtLastFirst() {
        let work = folder("Work", collapsed: true), inner = folder("Inner", in: work.id)
        let ids = (0..<7).map { _ in UUID() }
        let t = Date(timeIntervalSinceReferenceDate: 0)
        let pins: [(id: UUID, folder: UUID?, looked: Date?)] = [
            (ids[0], work.id, t), (ids[1], work.id, nil), (ids[2], work.id, t.addingTimeInterval(60)),
            (ids[3], inner.id, t.addingTimeInterval(600)), (ids[4], nil, t.addingTimeInterval(900)),
            (ids[5], work.id, nil), (ids[6], work.id, t),
        ]
        XCTAssertEqual(PinTree.peek(work.id, pins: pins, folders: [work, inner]), [ids[2], ids[0], ids[6], ids[1], ids[5]])
        XCTAssertEqual(PinTree.peek(work.id, pins: Array(pins.reversed()), folders: [work, inner]), [ids[2], ids[6], ids[0], ids[5], ids[1]])
    }

    func testNoPeekForAnOpenLiveEmptyOrGoneFolder() {
        let open = folder("Open"), empty = folder("Empty", collapsed: true)
        var live = folder("Live", collapsed: true)
        live.feed = URL(string: "https://feed.example/rss")
        let pins: [(id: UUID, folder: UUID?, looked: Date?)] = [(UUID(), open.id, nil), (UUID(), live.id, nil)]
        let folders = [open, empty, live]
        XCTAssertEqual(PinTree.peek(open.id, pins: pins, folders: folders), [])
        XCTAssertEqual(PinTree.peek(live.id, pins: pins, folders: folders), [])
        XCTAssertEqual(PinTree.peek(empty.id, pins: pins, folders: folders), [])
        XCTAssertEqual(PinTree.peek(UUID(), pins: pins, folders: folders), [])
    }

    func testTheMenuListsFoldersSetInUnderTheirParents() {
        let work = folder("Work"), docs = folder("Docs", in: work.id), home = folder("Home")
        XCTAssertEqual(PinFolderMenu.entries([work, docs, home]).map(\.title), ["Work", "    Docs", "Home"])
    }

    // MARK: - Arc

    /// A StorableSidebar.json with one space whose pinned list is a page and
    /// a folder `deep` levels down, each level holding a page.
    private func arcFile(deep: Int = 4) throws -> Data {
        var items: [[String: Any]] = []
        func tab(_ id: String, _ url: String) -> [String: Any] {
            ["id": id, "title": id, "data": ["tab": ["savedURL": url, "savedTitle": id]]]
        }
        func list(_ id: String, _ children: [String]) -> [String: Any] {
            ["id": id, "title": id, "childrenIds": children, "data": ["list": [:] as [String: Any]]]
        }
        items.append(["id": "pinned", "childrenIds": ["top", "L1"], "data": [:] as [String: Any]])
        items.append(tab("top", "https://top.example/"))
        for level in 1...deep {
            items.append(list("L\(level)", ["p\(level)"] + (level < deep ? ["L\(level + 1)"] : [])))
            items.append(tab("p\(level)", "https://p\(level).example/"))
        }
        let space: [String: Any] = ["id": "s", "title": "Work", "containerIDs": ["pinned", "pinned"]]
        let main: [String: Any] = ["spaces": ["s", space], "items": items, "topAppsContainerIDs": [] as [Any]]
        return try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": [["global": [:] as [String: Any]], main]]])
    }

    func testArcsParserKeepsTheNesting() throws {
        let sidebar = try XCTUnwrap(Arc.parse(arcFile(), profile: nil))
        let pinned = try XCTUnwrap(sidebar.spaces.first?.pinned)
        XCTAssertEqual(pinned.count, 2)
        guard case .folder(let l1) = pinned[1], case .folder(let l2) = l1.items[1],
              case .folder(let l3) = l2.items[1], case .folder(let l4) = l3.items[1]
        else { return XCTFail("folders not nested: \(pinned)") }
        XCTAssertEqual([l1.title, l2.title, l3.title, l4.title], ["L1", "L2", "L3", "L4"])
        XCTAssertEqual(sidebar.pinnedCount, 5)
    }

    func testArcsFoldersComeInWithTheWholeTree() throws {
        let sidebar = try XCTUnwrap(Arc.parse(arcFile(deep: 5), profile: nil))
        let filed = PinTree.fromArc(try XCTUnwrap(sidebar.spaces.first?.pinned), into: [])
        // L1 › L2 › L3 › L4 › L5, each page in its own level.
        XCTAssertEqual(filed.folders.map(\.name), ["L1", "L2", "L3", "L4", "L5"])
        let byName = Dictionary(uniqueKeysWithValues: filed.folders.map { ($0.name, $0) })
        XCTAssertNil(byName["L1"]?.parent)
        for level in 2...5 { XCTAssertEqual(byName["L\(level)"]?.parent, byName["L\(level - 1)"]?.id) }
        XCTAssertEqual(PinTree.depth(of: try XCTUnwrap(byName["L5"]).id, in: filed.folders), 5)
        let where_ = Dictionary(uniqueKeysWithValues: filed.pages.map { ($0.item.url.host() ?? "", $0.folder) })
        XCTAssertEqual(where_["top.example"], .some(nil))
        for level in 1...5 { XCTAssertEqual(where_["p\(level).example"], byName["L\(level)"]?.id) }
        XCTAssertEqual(filed.pages.map(\.item.url.absoluteString).first, "https://top.example/")
        // As written and read again: the same tree.
        let space = UUID()
        let back = PinFolders.decode(try XCTUnwrap(PinFolders.encode([space: filed.folders])))
        XCTAssertEqual(back[space], filed.folders)
        XCTAssertEqual(PinTree.sanitized(filed.folders), filed.folders)
    }

    func testBringingArcInAgainFillsTheFoldersThereAre() throws {
        let sidebar = try XCTUnwrap(Arc.parse(arcFile(), profile: nil))
        let pinned = try XCTUnwrap(sidebar.spaces.first?.pinned)
        let first = PinTree.fromArc(pinned, into: [])
        let again = PinTree.fromArc(pinned, into: first.folders)
        XCTAssertEqual(again.folders, first.folders)
        XCTAssertEqual(again.pages.map(\.folder), first.pages.map(\.folder))
    }

    func testArcsFoldersGoInsideADeepFolderWhole() {
        let deep = chain(4)
        let nodes: [ArcSidebar.Node] = [.folder(.init(title: "Arc", items: [
            .folder(.init(title: "Inner", items: [.item(.init(title: "x", url: URL(string: "https://x.example/")!))])),
        ]))]
        let filed = PinTree.fromArc(nodes, into: deep, parent: deep[3].id)
        // 4 deep already: Arc's folder at 5, its own inside at 6.
        let arc = try? XCTUnwrap(filed.folders.first { $0.name == "Arc" })
        let inner = try? XCTUnwrap(filed.folders.first { $0.name == "Inner" })
        XCTAssertEqual(arc?.parent, deep[3].id)
        XCTAssertEqual(inner?.parent, arc?.id)
        XCTAssertEqual(PinTree.depth(of: inner?.id ?? UUID(), in: filed.folders), 6)
        XCTAssertEqual(filed.pages.first?.folder, inner?.id)
    }

    /// A space shaped as the one in #1152: loose pages first, then a folder,
    /// loose pages between folders, a folder inside one; and the file as
    /// Arc can leave it, a folder's childrenIds still naming a page moved
    /// out of it to the top (its parentID says so) and missing one moved in.
    private func arcSpaceWithLoosePages() throws -> Data {
        func tab(_ id: String, parent: String) -> [String: Any] {
            ["id": id, "parentID": parent, "title": id, "data": ["tab": ["savedURL": "https://\(id.lowercased()).example/", "savedTitle": id]]]
        }
        func list(_ id: String, parent: String, _ children: [String]) -> [String: Any] {
            ["id": id, "parentID": parent, "title": id, "childrenIds": children, "data": ["list": [:] as [String: Any]]]
        }
        let items: [[String: Any]] = [
            ["id": "pinned", "childrenIds": ["HyloNew", "Swifty", "PullRequests", "Swift", "HyloOld", "Solvers", "Parsers"],
             "data": ["itemContainer": [:] as [String: Any]]],
            // Stale: HyloNew was dragged out to the top, and PR3 dragged in
            // without the folder's own list catching up.
            list("PullRequests", parent: "pinned", ["PR1", "HyloNew", "PR2"]),
            tab("HyloNew", parent: "pinned"),
            tab("Swifty", parent: "pinned"),
            tab("PR1", parent: "PullRequests"),
            tab("PR2", parent: "PullRequests"),
            tab("PR3", parent: "PullRequests"),
            tab("Swift", parent: "pinned"),
            tab("HyloOld", parent: "pinned"),
            list("Solvers", parent: "pinned", ["Z3", "Theory"]),
            tab("Z3", parent: "Solvers"),
            list("Theory", parent: "Solvers", ["SMT"]),
            tab("SMT", parent: "Theory"),
            list("Parsers", parent: "pinned", ["Memo", "TreeSitter"]),
            tab("Memo", parent: "Parsers"),
            tab("TreeSitter", parent: "Parsers"),
        ]
        let space: [String: Any] = ["id": "s", "title": "Hylo", "newContainerIDs": ["pinned", "pinned"]]
        let main: [String: Any] = ["spaces": ["s", space], "items": items, "topAppsContainerIDs": [] as [Any]]
        return try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": [["global": [:] as [String: Any]], main]]])
    }

    func testArcsPagesAreInTheFolderTheirParentNames() throws {
        let pinned = try XCTUnwrap(Arc.parse(arcSpaceWithLoosePages(), profile: nil)?.spaces.first?.pinned)
        func shape(_ nodes: [ArcSidebar.Node]) -> [String] {
            nodes.map { node in
                switch node {
                case .item(let item): item.title
                case .folder(let folder): "\(folder.title)(\(shape(folder.items).joined(separator: " ")))"
                }
            }
        }
        XCTAssertEqual(shape(pinned), ["HyloNew", "Swifty", "PullRequests(PR1 PR2 PR3)", "Swift", "HyloOld",
                                       "Solvers(Z3 Theory(SMT))", "Parsers(Memo TreeSitter)"])
    }

    func testArcsFoldersStandAmongItsPagesAsInArc() throws {
        let pinned = try XCTUnwrap(Arc.parse(arcSpaceWithLoosePages(), profile: nil)?.spaces.first?.pinned)
        // A row the space already had stays above all of it.
        let mine = UUID()
        let filed = PinTree.fromArc(pinned, into: [], pins: [(mine, nil)])
        let pins = [(id: mine, folder: UUID?.none)] + filed.pages.map { ($0.id, $0.folder) }
        let names = Dictionary(uniqueKeysWithValues: filed.pages.map { ($0.id, $0.item.title) } + [(mine, "Mine")])
        let drawn = PinTree.lines(pins: pins, folders: filed.folders).map { line -> String in
            let indent = String(repeating: "  ", count: line.depth)
            switch line {
            case .folder(let folder, _): return indent + folder.name + "/"
            case .pin(let id, _): return indent + (names[id] ?? "?")
            case .item: return "?"
            }
        }
        XCTAssertEqual(drawn, [
            "Mine", "HyloNew", "Swifty",
            "PullRequests/", "  PR1", "  PR2", "  PR3",
            "Swift", "HyloOld",
            "Solvers/", "  Z3", "  Theory/", "    SMT",
            "Parsers/", "  Memo", "  TreeSitter",
        ])
    }
}
