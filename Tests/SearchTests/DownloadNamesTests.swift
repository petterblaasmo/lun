import XCTest
@testable import Search

/// What a file that comes in is called (DownloadNames): a name that is free,
/// told from the taken ones as the disk tells them.
final class DownloadNamesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("names-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func free(_ name: String, past claimed: [String] = []) -> String {
        DownloadNames.free(name, in: folder, past: claimed.map { folder.appendingPathComponent($0) }).lastPathComponent
    }

    private func put(_ name: String) throws {
        try Data("theirs".utf8).write(to: folder.appendingPathComponent(name))
    }

    /// Whether the disk these tests run on takes "Bilde" and "bilde" for one.
    private func disk(takesForOne one: String, _ other: String) throws -> Bool {
        let place = folder.appendingPathComponent("asks", isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: place) }
        try Data().write(to: place.appendingPathComponent(one))
        return FileManager.default.fileExists(atPath: place.appendingPathComponent(other).path)
    }

    func testAFreeNameIsKeptAndATakenOneNumbered() throws {
        XCTAssertEqual(free("report.pdf"), "report.pdf")
        try put("report.pdf")
        XCTAssertEqual(free("report.pdf"), "report 2.pdf")
        try put("report 2.pdf")
        XCTAssertEqual(free("report.pdf"), "report 3.pdf")
        try put("LICENSE")
        XCTAssertEqual(free("LICENSE"), "LICENSE 2")
    }

    func testANameGivenToADownloadIsTakenBeforeItsFileIsThere() throws {
        XCTAssertEqual(free("report.pdf", past: ["report.pdf"]), "report 2.pdf")
        XCTAssertEqual(free("report.pdf", past: ["report.pdf", "report 2.pdf"]), "report 3.pdf")
        try put("report.pdf")
        XCTAssertEqual(free("report.pdf", past: ["report 2.pdf"]), "report 3.pdf", "the disk's and the downloads' together")
        XCTAssertEqual(free("report.pdf", past: ["other.pdf"]), "report 2.pdf")
    }

    func testNamesAreToldApartAsTheDiskTellsThem() throws {
        let caseIsOne = try disk(takesForOne: "Bilde.png", "bilde.png")
        XCTAssertEqual(free("bilde.png", past: ["Bilde.png"]), caseIsOne ? "bilde 2.png" : "bilde.png")
        let composed = "blåbær.png".precomposedStringWithCanonicalMapping
        let apart = "blåbær.png".decomposedStringWithCanonicalMapping
        XCTAssertNotEqual(Array(composed.utf8), Array(apart.utf8))
        XCTAssertTrue(try disk(takesForOne: composed, apart))
        XCTAssertEqual(free(composed, past: [apart]), "blåbær 2.png")
        XCTAssertEqual(free(apart, past: [composed]), "blåbær 2.png")
    }

    func testANameInAnotherFolderIsNoOnesBusinessHere() throws {
        let other = folder.appendingPathComponent("other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let there = other.appendingPathComponent("report.pdf")
        XCTAssertEqual(DownloadNames.free("report.pdf", in: folder, past: [there]).lastPathComponent, "report.pdf")
        XCTAssertEqual(DownloadNames.free("report.pdf", in: other, past: [there]).lastPathComponent, "report 2.pdf")
        // The same folder by another way in: a link to it, as Downloads on
        // another drive often is.
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        XCTAssertEqual(DownloadNames.free("report.pdf", in: link, past: [there]).lastPathComponent, "report 2.pdf")
    }

    func testALinkToNothingIsInTheWayToo() throws {
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("report.pdf"),
                                                   withDestinationURL: folder.appendingPathComponent("gone"))
        XCTAssertEqual(free("report.pdf"), "report 2.pdf")
    }

    // MARK: what it may be called

    func testANameShowsItsRealEnding() {
        XCTAssertEqual(DownloadNames.clean("invoice\u{202E}fdp.app"), "invoice_fdp.app")
        XCTAssertEqual(DownloadNames.clean("\u{202E}fdp.app"), "_fdp.app")
        // Every control and format character, wherever it is.
        for mark in ["\u{0}", "\u{7}", "\n", "\t", "\u{7F}", "\u{85}", "\u{AD}", "\u{61C}", "\u{200B}", "\u{200E}", "\u{200F}",
                     "\u{202A}", "\u{202D}", "\u{2028}", "\u{2029}", "\u{2060}", "\u{2066}", "\u{2069}", "\u{FEFF}", "\u{E0001}", "\u{E0041}"] {
            let code = mark.unicodeScalars.map { String($0.value, radix: 16) }.joined()
            XCTAssertEqual(DownloadNames.clean("a\(mark)b.pdf"), "a_b.pdf", code)
        }
        XCTAssertEqual(DownloadNames.clean("report.pdf\u{200E}"), "report.pdf_", "its ending is not pdf, and says so")
    }

    func testWhatAScriptIsSpelledWithStays() {
        let persian = "می\u{200C}خواهم.pdf", family = "👨\u{200D}👩\u{200D}👧.png", hindi = "क्\u{200D}ष.txt"
        let england = "\u{1F3F4}\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}.png"
        for name in [persian, family, hindi, england, "blåbær – søt.pdf", "請求書.pdf", "חשבונית.pdf", "a  b.txt", "__init__.py", "_.pdf"] {
            XCTAssertEqual(DownloadNames.clean(name), name)
        }
        XCTAssertEqual(DownloadNames.clean("\u{FEFF}report.pdf"), "report.pdf", "a byte order mark is no part of it")
        XCTAssertEqual(DownloadNames.clean("\u{1F3F4}\u{E0067}a\u{E0067}.png"), "\u{1F3F4}\u{E0067}a_.png", "a tag no flag is made of")
    }

    func testANameWithNothingLeftInItIsDownload() {
        for name in [nil, "", " ", ".", "..", "...", "/", "\u{FEFF}", "\u{202E}", "\u{202E}\u{202D}", "\u{200E} \u{200E}", "\u{202E}\u{200D}", "\u{200D}"] {
            XCTAssertEqual(DownloadNames.clean(name), "download", name ?? "nil")
        }
        XCTAssertEqual(DownloadNames.clean("\u{202E}.app"), "download.app")
        XCTAssertEqual(DownloadNames.clean("\u{202E}\u{202D}.tar.gz"), "__.tar.gz")
    }

    func testANameStaysInTheFolderAndInSight() {
        XCTAssertEqual(DownloadNames.clean("../../etc/passwd"), "passwd")
        XCTAssertEqual(DownloadNames.clean("Invoices/march.pdf"), "march.pdf")
        XCTAssertEqual(DownloadNames.clean("a:b.txt"), "a-b.txt")
        XCTAssertEqual(DownloadNames.clean(".zshrc"), "zshrc")
        XCTAssertEqual(DownloadNames.clean("\u{FEFF}..zshrc"), "zshrc")
        XCTAssertEqual(DownloadNames.clean(". .zshrc"), "zshrc")
        XCTAssertEqual(DownloadNames.clean("  report.pdf "), "report.pdf")
    }

    /// The disk says no to a longer one, with the same words as a folder
    /// that refuses.
    func testALongNameIsCutToWhatTheDiskTakesAndKeepsItsEnding() throws {
        for long in [String(repeating: "a", count: 300), String(repeating: "å", count: 250), String(repeating: "한", count: 200),
                     String(repeating: "😀", count: 200), "a" + String(repeating: "\u{301}", count: 400)] {
            let name = DownloadNames.clean(long + ".pdf")
            XCTAssertTrue(name.hasSuffix(".pdf"), name)
            XCTAssertEqual(DownloadNames.clean(name), name)
            try put(name)
            try put(free(name))
        }
        XCTAssertEqual(DownloadNames.clean("a." + String(repeating: "b", count: 300)).count, 240, "no ending is that long")
    }

    func testACleanNameStaysAsItIs() {
        for name in ["invoice\u{202E}fdp.app", "\u{202E}", "\u{202E}.app", ".zshrc", " a:b ", "../x", "\u{FEFF}\u{FEFF}a.txt", ". . a"] {
            let once = DownloadNames.clean(name)
            XCTAssertEqual(DownloadNames.clean(once), once, name)
        }
    }

    /// An extension's folders are names too.
    func testAnExtensionsFoldersAreCleanedAsItsNameIs() {
        XCTAssertEqual(Browser.downloadFolders("in\u{202E}voices/a.pdf"), ["in_voices"])
        XCTAssertEqual(Browser.downloadFolders("\u{FEFF}../a.pdf"), ["download"], "no way up")
        XCTAssertEqual(Browser.downloadFolders(".hidden/a.pdf"), ["hidden"])
    }

    // MARK: what a failure was about

    /// WebKit's errors as macOS 26.6 gives them.
    private func webKits(_ code: Int, over beneath: Int32? = nil) -> NSError {
        guard let beneath else { return NSError(domain: NSURLErrorDomain, code: code) }
        return NSError(domain: NSURLErrorDomain, code: code,
                       userInfo: [NSUnderlyingErrorKey: NSError(domain: NSPOSIXErrorDomain, code: Int(beneath))])
    }

    func testATakenNameIsToldFromAFolderThatRefuses() throws {
        let place = folder.appendingPathComponent("report.pdf")
        let taken = webKits(NSURLErrorCannotCreateFile, over: EEXIST)
        XCTAssertFalse(DownloadNames.wasTaken(place, received: 0, taken), "nothing is there any more")
        try put("report.pdf")
        XCTAssertTrue(DownloadNames.wasTaken(place, received: 0, taken))
        XCTAssertTrue(DownloadNames.wasTaken(place, received: 0, webKits(NSURLErrorCancelled)))
        XCTAssertTrue(DownloadNames.wasTaken(place, received: 0, webKits(NSURLErrorCannotCreateFile)))
        XCTAssertFalse(DownloadNames.wasTaken(place, received: 10, taken), "it had begun: the file is its own")
        XCTAssertFalse(DownloadNames.wasTaken(place, received: 0, webKits(NSURLErrorCannotCreateFile, over: EACCES)))
        XCTAssertFalse(DownloadNames.wasTaken(place, received: 0, webKits(NSURLErrorTimedOut)))
        try Data().write(to: place)
        XCTAssertFalse(DownloadNames.wasTaken(place, received: 0, webKits(NSURLErrorCancelled)), "WebKit's own, maybe")
        XCTAssertTrue(DownloadNames.wasTaken(place, received: 0, taken))
    }

    @MainActor func testOnlyAFolderThatRefusesIsAskedAbout() {
        for beneath in [nil, EACCES, EPERM, EROFS] as [Int32?] {
            XCTAssertTrue(FetchEntry.refusedByFolder(webKits(NSURLErrorCannotCreateFile, over: beneath)), "\(beneath ?? 0)")
        }
        for beneath in [EEXIST, ENAMETOOLONG, EILSEQ, EINVAL] {
            XCTAssertFalse(FetchEntry.refusedByFolder(webKits(NSURLErrorCannotCreateFile, over: beneath)), "\(beneath)")
        }
    }

    /// Replace, answered in the save panel about a file that is another
    /// download's, half-written: that one is left to come in.
    @MainActor func testAFileStillComingInIsNeverMadeWayFor() throws {
        let half = Half(folder.appendingPathComponent("film.mov"))
        Shared.fetches.follow(half)
        try put("film.mov")
        var removed: [URL] = []

        let place = Browser.makingWay(for: folder.appendingPathComponent("film.mov"), remove: { removed.append($0) })

        XCTAssertEqual(place.lastPathComponent, "film 2.mov")
        XCTAssertEqual(removed, [])
        half.claim = nil
        XCTAssertEqual(Shared.fetches.claims.filter { $0.path.hasPrefix(folder.path) }, [])
    }

    @MainActor private final class Half: ComingIn {
        var claim: URL?
        init(_ claim: URL) { self.claim = claim }
    }
}
