import XCTest
@testable import Search

/// The Library over the column (#1236): the downloads list and the
/// Downloads folder read together, and nothing kept of its own.
final class LibraryTests: XCTestCase {
    private func keep(_ name: String, _ path: String, _ ago: TimeInterval, from: String = "") -> Keep {
        Keep(name: name, from: from, path: path, date: Date(timeIntervalSinceNow: -ago))
    }

    func testTheListAndTheFolderTogetherNewestFirst() {
        let kept = [keep("report.pdf", "/d/report.pdf", 60, from: "example.com")]
        let folder = [keep("photo.jpg", "/d/photo.jpg", 10), keep("old.zip", "/d/old.zip", 3_600)]
        let files = Library.files(kept: kept, folder: folder, exists: { _ in true })
        XCTAssertEqual(files.map(\.name), ["photo.jpg", "report.pdf", "old.zip"])
    }

    func testAFileInBothIsTheListsWhichKnowsWhereItCameFrom() {
        let kept = [keep("report.pdf", "/d/report.pdf", 60, from: "example.com")]
        let folder = [keep("report.pdf", "/d/./report.pdf", 5)]
        let files = Library.files(kept: kept, folder: folder, exists: { _ in true })
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(files.first?.from, "example.com")
    }

    func testOnlyFilesStillThere() {
        let kept = [keep("gone.pdf", "/d/gone.pdf", 60), keep("here.pdf", "/d/here.pdf", 120)]
        let files = Library.files(kept: kept, folder: [], exists: { $0 != "/d/gone.pdf" })
        XCTAssertEqual(files.map(\.name), ["here.pdf"])
    }

    /// The place left open is where the next window's Library opens.
    @MainActor
    func testTheLastPlaceIsRemembered() {
        TestWorld.enter()
        let was = Store.settings.object(forKey: LibraryPlace.key)
        defer { Store.settings.set(was, forKey: LibraryPlace.key) }
        Store.settings.removeObject(forKey: LibraryPlace.key)
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        XCTAssertEqual(browser.libraryPlace, .downloads, "never opened")
        browser.libraryPlace = .archive
        let next = Browser(record: WindowRecord())
        defer { next.closeAll() }
        XCTAssertEqual(next.libraryPlace, .archive)
    }

    /// The column of icons is too narrow for it: its door there hangs it over
    /// the page, and nothing comes in the rows' place.
    @MainActor
    func testInTheColumnOfIconsItHangsOffItsDoor() {
        TestWorld.enter()
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let was = prefs.sideIcons
        Motion.testReduceMotion = true
        defer {
            Motion.testReduceMotion = nil
            prefs.sideIcons = was
            browser.closeAll()
        }
        browser.sidebar = true
        prefs.sideIcons = true
        XCTAssertTrue(browser.layout.iconColumn)
        browser.toggleLibrary()
        XCTAssertTrue(browser.librarySlide.hangs)
        XCTAssertFalse(browser.libraryOpen, "the rows stay")
        XCTAssertEqual(browser.librarySlide.place, .away)
        browser.toggleLibrary()
        XCTAssertFalse(browser.librarySlide.hangs, "and a second press puts it away")

        prefs.sideIcons = false
        browser.toggleLibrary()
        XCTAssertTrue(browser.libraryOpen, "with titles, in the column's place as before")
        XCTAssertFalse(browser.librarySlide.hangs)
        browser.toggleLibrary()
        XCTAssertFalse(browser.libraryOpen)
    }

    func testAtMostSoMany() {
        let folder = (0..<(Library.most + 20)).map { keep("f\($0).txt", "/d/f\($0).txt", TimeInterval($0)) }
        XCTAssertEqual(Library.files(kept: [], folder: folder, exists: { _ in true }).count, Library.most)
    }

    func testMediaIsPicturesAndFilms() {
        XCTAssertTrue(Library.isMedia("a.png"))
        XCTAssertTrue(Library.isMedia("b.JPG"))
        XCTAssertTrue(Library.isMedia("c.mov"))
        XCTAssertTrue(Library.isMedia("d.mp4"))
        XCTAssertFalse(Library.isMedia("e.pdf"))
        XCTAssertFalse(Library.isMedia("f.zip"))
        XCTAssertFalse(Library.isMedia("no-extension"))
    }

    func testEveryWordInTheNameOrWhereItCameFrom() {
        let files = [keep("Holiday photo.jpg", "/d/1", 1, from: "photos.example"), keep("invoice.pdf", "/d/2", 2, from: "shop.example")]
        XCTAssertEqual(Library.matching(files, "").count, 2)
        XCTAssertEqual(Library.matching(files, "holiday").map(\.path), ["/d/1"])
        XCTAssertEqual(Library.matching(files, "shop invoice").map(\.path), ["/d/2"])
        XCTAssertEqual(Library.matching(files, "holiday shop"), [])
    }

    func testTheFolderLeavesOutFoldersHiddenFilesAndDownloadsComingIn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("A folder"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["picture.png", ".hidden", "big.zip.download", "notes.txt"] {
            try Data("x".utf8).write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(Set(Library.folder(folder).map(\.name)), ["picture.png", "notes.txt"])
    }
}
