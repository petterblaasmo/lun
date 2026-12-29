import AppKit
import WebKit
import XCTest
@testable import Search

/// Downloads of one name, asked for in the same moment (#1773): WebKit makes
/// a file a moment after it is told where, so a name already given out has to
/// count as taken. Given the same place, one of the two failed with "Cannot
/// create file" or "cancelled", or never ended at all.
@MainActor
final class DownloadSameNameTests: XCTestCase {
    private var world: DownloadWorld!
    private var browser: Browser { world.browser }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        world = try DownloadWorld()
    }

    override func tearDown() async throws {
        await world?.close()
        world = nil
        Browser.checksFolderForTest = nil
        Browser.picksForTest = nil
        try await super.tearDown()
    }

    /// Two files the server answers for in the same moment.
    private func twins(_ round: Int, _ one: String = "fixture.bin", _ other: String = "fixture.bin") -> [String] {
        let paths = ["/twin-\(round)-a.bin", "/twin-\(round)-b.bin"]
        func named(_ name: String) -> String {
            "attachment; filename*=UTF-8''" + name.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        }
        world.fixture.answer(paths[0], .init(disposition: named(one), bytes: 40_000, with: paths[1]))
        world.fixture.answer(paths[1], .init(disposition: named(other), bytes: 50_000, with: paths[0]))
        return paths
    }

    func testTwoOfOneNameAtOnceAreTwoFiles() async throws {
        let tab = try await world.page()
        for round in 1...6 {
            for path in twins(round) { await world.start(path, in: tab) }
            try await world.wait("round \(round)") { world.quiet && browser.loot.kept.count == 2 * round }
        }
        XCTAssertEqual(world.saved.count, 12)
        XCTAssertEqual(Set(world.saved), Set(["fixture.bin"] + (2...12).map { "fixture \($0).bin" }))
        XCTAssertEqual(world.saved.compactMap(world.size).sorted(), Array(repeating: 40_000, count: 6) + Array(repeating: 50_000, count: 6))
        XCTAssertEqual(browser.prefs.downloads.standardizedFileURL, world.folder.standardizedFileURL)
    }

    func testNamesTheDiskTakesForOneAreTwoFilesToo() async throws {
        let tab = try await world.page()
        let pairs = [("Bilde.png", "bilde.png"),
                     ("blå.png".precomposedStringWithCanonicalMapping, "blå.png".decomposedStringWithCanonicalMapping)]
        for (round, pair) in pairs.enumerated() {
            for path in twins(round, pair.0, pair.1) { await world.start(path, in: tab) }
            try await world.wait(pair.0) { world.quiet && browser.loot.kept.count == 2 * (round + 1) }
        }
        XCTAssertEqual(world.saved.compactMap(world.size).sorted(), [40_000, 40_000, 50_000, 50_000])
    }

    /// A private window's download has no row, and its name is as taken.
    func testAPrivateWindowsNameIsTakenForAllTheOthers() async throws {
        let open = try await world.page(), shy = try await world.page(shy: true)
        let paths = twins(1)
        await world.start(paths[0], in: open)
        await world.start(paths[1], in: shy)
        try await world.wait { world.quiet && world.saved.count == 2 }
        XCTAssertEqual(world.saved.compactMap(world.size).sorted(), [40_000, 50_000])
        XCTAssertEqual(browser.loot.kept.count, 1, "the private one is listed nowhere")
    }

    /// However a download ends, its name is there for the next one.
    func testANameIsGivenBackWhenItsDownloadEnds() async throws {
        let tab = try await world.page()
        func claimed() -> [String] {
            browser.fetches.claims.filter { $0.deletingLastPathComponent().standardizedFileURL == world.folder.standardizedFileURL }
                .map(\.lastPathComponent).sorted()
        }
        // Finished, and its file taken away.
        await world.start("/done.bin", in: tab)
        // On a quick Mac it can be saved before the first look at its claim.
        try await world.wait { !claimed().isEmpty || !world.saved.isEmpty }
        try await world.wait { world.quiet && !world.saved.isEmpty }
        XCTAssertEqual(claimed(), [])
        try FileManager.default.removeItem(at: world.folder.appendingPathComponent("fixture.bin"))

        // Cancelled.
        let entry = await world.start("/cancel.bin", in: tab)
        try await world.wait { (entry?.completedBytes ?? 0) > 0 }
        XCTAssertEqual(claimed(), ["fixture.bin"])
        browser.cancelDownload(try XCTUnwrap(entry))
        try await world.wait { world.quiet }
        XCTAssertEqual(claimed(), [])
        XCTAssertEqual(world.saved, [])

        // Failed: tried again it has its own name, not a number.
        let failed = await world.start("/retry.bin", in: tab)
        try await world.wait { failed?.state == .failed }
        XCTAssertEqual(claimed(), [])
        browser.retryDownload(try XCTUnwrap(failed))
        XCTAssertEqual(claimed(), ["fixture.bin"], "its again from the moment it is asked for")
        try await world.wait { world.quiet }
        XCTAssertEqual(world.saved, ["fixture.bin"])

        // The save panel called off.
        browser.prefs.asksWhereToSave = true
        Browser.picksForTest = { _, _ in nil }
        await world.start("/called-off.bin", in: tab)
        try await world.wait { world.quiet }
        XCTAssertEqual(claimed(), [])
    }

    /// Asked for again by Lun itself, after the downloads folder refused it,
    /// a private window's download came back as anyone's: listed in
    /// downloads.json, with its address, and saying on the file where it was
    /// from.
    func testAPrivateDownloadAskedForAgainIsStillPrivate() async throws {
        let shy = try await world.page(shy: true)
        let picked = FileManager.default.temporaryDirectory.appendingPathComponent("picked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: picked) }
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: world.folder.path)
        Browser.checksFolderForTest = { _ in true }
        Browser.picksForTest = { name, _ in picked.appendingPathComponent(name) }
        world.fixture.answer("/private.bin", .init())

        await world.start("/private.bin", in: shy)
        let file = picked.appendingPathComponent("fixture.bin")
        try await world.wait { FileManager.default.fileExists(atPath: file.path) && browser.downloading.isEmpty }

        XCTAssertTrue(browser.fetches.entries.isEmpty)
        XCTAssertTrue(browser.loot.kept.isEmpty, "a private download was listed")
        XCTAssertNil(MarkDownloadedTests.whereFrom(file), "a private download said where it was from")
    }

    /// A file another app puts there after the name was given and before
    /// WebKit makes its own: the download takes the next name. The folder is
    /// not at fault, so no other is asked for, and yours stays your own.
    func testANameTakenOnTheWayIsNotAFolderThatRefuses() async throws {
        let tab = try await world.page()
        let theirs = world.folder.appendingPathComponent("fixture.bin")
        var asked = 0
        Browser.picksForTest = { _, _ in asked += 1; return nil }
        // Asked just before WebKit is told where.
        Browser.checksFolderForTest = { _ in
            if !FileManager.default.fileExists(atPath: theirs.path) { try? Data("theirs".utf8).write(to: theirs) }
            return true
        }
        world.fixture.answer("/taken.bin", .init(bytes: 40_000))

        await world.start("/taken.bin", in: tab)
        try await world.wait { world.quiet && browser.loot.kept.count == 1 }

        XCTAssertEqual(asked, 0, "asked where to save it")
        XCTAssertEqual(browser.prefs.downloads.standardizedFileURL, world.folder.standardizedFileURL)
        XCTAssertEqual(world.saved, ["fixture 2.bin", "fixture.bin"])
        XCTAssertEqual(try Data(contentsOf: theirs), Data("theirs".utf8))
        XCTAssertEqual(world.size("fixture 2.bin"), 40_000)
        XCTAssertEqual(world.fixture.count("/taken.bin"), 2)
    }

    /// Every way a file comes in: the server's word for it, an extension's,
    /// a link's, and the bar over a PDF. WebKit leaves the mark in, which
    /// writes "invoice", "fdp.app" as "invoiceppa.pdf".
    func testAHiddenDirectionMarkShowsHoweverTheNameComes() async throws {
        let tab = try await world.page()
        world.fixture.answer("/server.bin", .init(disposition: "attachment; filename*=UTF-8''invoice%E2%80%AEfdp.app"))
        await world.start("/server.bin", in: tab)
        try await world.wait("the server's") { world.quiet && world.saved == ["invoice_fdp.app"] }
        XCTAssertEqual(browser.loot.kept.first?.name, "invoice_fdp.app")

        browser.namedDownloads[world.fixture.url("/named.bin")] = "for\u{2067}you/bill\u{202E}fdp.app"
        world.fixture.answer("/named.bin", .init())
        await world.start("/named.bin", in: tab)
        let named = world.folder.appendingPathComponent("for_you/bill_fdp.app")
        try await world.wait("the extension's") { world.quiet && FileManager.default.fileExists(atPath: named.path) }

        for (kind, address) in [("data", "'data:application/octet-stream,hello'"),
                                ("blob", "URL.createObjectURL(new Blob(['hello'], { type: 'application/octet-stream' }))")] {
            let click = """
            const link = document.createElement('a')
            link.href = \(address)
            link.download = '\(kind)' + String.fromCharCode(0x202E) + 'fdp.app'
            document.body.append(link)
            link.click()
            """
            try await world.run(click, in: tab)
            try await world.wait("the \(kind) link's") { world.quiet && world.size("\(kind)_fdp.app") == 5 }
        }

        browser.webView(tab.web, saveDataToFile: Data("%PDF".utf8), suggestedFilename: "pdf\u{202E}ppa.pdf",
                        mimeType: "application/pdf", originatingURL: nil)
        XCTAssertTrue(world.saved.contains("pdf_ppa.pdf"), "\(world.saved)")
    }

    /// The PDF bar writes its file at once, past a name given out.
    func testThePDFBarsFileGoesPastADownloadsName() async throws {
        let tab = try await world.page()
        let entry = await world.start("/cancel.bin", in: tab)
        try await world.wait { entry?.destination != nil }
        browser.webView(tab.web, saveDataToFile: Data("%PDF".utf8), suggestedFilename: "fixture.bin",
                        mimeType: "application/pdf", originatingURL: nil)
        XCTAssertTrue(world.saved.contains("fixture 2.bin"), "\(world.saved)")
    }
}
