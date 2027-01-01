import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// A file asked for when it is here already, or on its way (SameDownload):
/// what counts as the same, what is asked, and what is left behind.
@MainActor
final class SameDownloadTests: XCTestCase {
    private var world: DownloadWorld!
    private var browser: Browser { world.browser }
    /// Each question asked, and what answers it.
    private var asked: [(question: Question, answer: (Bool) -> Void)] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        world = try DownloadWorld()
        browser.prefs.downloadsOpening = .popover
        asked = []
        SameDownload.shownInTest = []
        SameDownload.asksInTest = { [unowned self] question, answer in asked.append((question, answer)) }
    }

    override func tearDown() async throws {
        SameDownload.asksInTest = nil
        for left in asked where left.question.answered == nil { left.answer(false) }
        asked = []
        await world?.close()
        world = nil
        try await super.tearDown()
    }

    // MARK: the decision, on its own

    private func get(_ address: String, _ change: (inout URLRequest) -> Void = { _ in }) -> URLRequest {
        var request = URLRequest(url: URL(string: address)!)
        change(&request)
        return request
    }

    func testOnlyAPlainWebAddressIsEverTheSame() {
        XCTAssertEqual(SameDownload.address(of: get("https://a.test/report.pdf?v=2")), "https://a.test/report.pdf?v=2")
        XCTAssertEqual(SameDownload.address(of: get("https://a.test/report.pdf#page=3")), "https://a.test/report.pdf")
        XCTAssertEqual(SameDownload.address(of: get("https://me:made-up@a.test/report.pdf")), "https://a.test/report.pdf")
        XCTAssertNil(SameDownload.address(of: nil))
        XCTAssertNil(SameDownload.address(of: get("https://a.test/form") { $0.httpMethod = "POST" }))
        XCTAssertNil(SameDownload.address(of: get("https://a.test/form") { $0.httpBody = Data("a=1".utf8) }))
        XCTAssertNil(SameDownload.address(of: get("https://a.test/report.pdf") { $0.httpMethod = "HEAD" }))
        for other in ["blob:https://a.test/1b2c", "data:text/plain,hello", "file:///tmp/report.pdf"] {
            XCTAssertNil(SameDownload.address(of: get(other)), other)
        }
    }

    private func keep(_ name: String, _ address: String?, ago: TimeInterval = 86_400) -> Keep {
        Keep(name: name, from: "a.test", path: "/made-up/Downloads/\(name)", date: Date(timeIntervalSinceNow: -ago), address: address)
    }

    func testAFinishedFileIsTheSameByAddressAndSize() {
        let address = "https://a.test/report.pdf"
        let kept = [keep("other.pdf", "https://a.test/other.pdf"), keep("report.pdf", address), keep("report 2.pdf", address)]
        func same(_ name: String = "report.pdf", bytes: Int64? = 900, on disk: [String: Int64]) -> String? {
            SameDownload.finished(address, named: name, bytes: bytes, among: kept, size: { disk[$0.name] })?.name
        }
        XCTAssertEqual(same(on: ["report.pdf": 900, "report 2.pdf": 900]), "report.pdf", "the newest")
        XCTAssertEqual(same(on: ["report 2.pdf": 900]), "report 2.pdf", "the one that is still there")
        XCTAssertNil(same(on: [:]), "gone")
        XCTAssertNil(same(on: ["report.pdf": 901]), "another size")
        XCTAssertEqual(same("renamed.pdf", on: ["report.pdf": 900]), "report.pdf", "you may have saved it under a name of your own")
        // The server doesn't say how large it is: its name for it decides.
        XCTAssertEqual(same(bytes: nil, on: ["report.pdf": 900]), "report.pdf")
        XCTAssertEqual(same(bytes: nil, on: ["report 2.pdf": 900]), "report 2.pdf")
        XCTAssertNil(same("report-tuesday.pdf", bytes: nil, on: ["report.pdf": 900]))
        // The address went with the history.
        XCTAssertNil(SameDownload.finished(address, named: "report.pdf", bytes: 900, among: [keep("report.pdf", nil)], size: { _ in 900 }))
        XCTAssertNotNil(SameDownload.finished(address, named: "report.pdf", bytes: 900, among: [keep("report.pdf", address + "#page=2")], size: { _ in 900 }))
    }

    func testANumberedNameIsTheSameName() {
        XCTAssertTrue(SameDownload.isName("report 12.pdf", of: "report.pdf"))
        XCTAssertTrue(SameDownload.isName("LICENSE 2", of: "LICENSE"))
        for other in ["report 1.pdf", "report 2.zip", "report two.pdf", "report2.pdf", "reports.pdf", "report .pdf"] {
            XCTAssertFalse(SameDownload.isName(other, of: "report.pdf"), other)
        }
    }

    func testTheSizeIsTheServersOnlyWhenItIsTheFiles() {
        func bytes(_ headers: [String: String]) -> Int64? {
            SameDownload.bytes(of: HTTPURLResponse(url: URL(string: "https://a.test/a")!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
        }
        XCTAssertEqual(bytes(["Content-Length": "900"]), 900)
        XCTAssertNil(bytes([:]))
        XCTAssertNil(bytes(["Content-Length": "900", "Content-Encoding": "gzip"]), "packed on the way")
    }

    func testAPathThatIsNoFileIsNotThere() throws {
        let file = world.folder.appendingPathComponent("report.pdf")
        let kept = Keep(name: "report.pdf", from: "", path: file.path, date: Date())
        XCTAssertNil(SameDownload.size(kept))
        try Data(count: 12).write(to: file)
        XCTAssertEqual(SameDownload.size(kept), 12)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertNil(SameDownload.size(kept), "a folder of that name")
    }

    /// Whichever way it is on its way in, and not once it has given up.
    func testWhatIsStillComingIn() async throws {
        let web = WKWebView(), elsewhere = WKWebView(frame: .zero, configuration: {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return configuration
        }())
        let address = "https://a.test/film.mov"
        let entry = FetchEntry(name: "film.mov", request: get(address), webView: web)
        func same(_ view: WKWebView? = nil) -> Bool {
            SameDownload.comingIn(address, on: (view ?? web).configuration.websiteDataStore, among: [entry]) === entry
        }
        XCTAssertTrue(same())
        XCTAssertFalse(same(elsewhere), "other cookies")
        XCTAssertNil(SameDownload.comingIn("https://a.test/other.mov", on: web.configuration.websiteDataStore, among: [entry]))
        _ = entry.preparingToStop(.pause)
        XCTAssertTrue(same())
        entry.stopped(.pause, data: Data("resume".utf8))
        XCTAssertTrue(same(), "paused, with Resume on its row")
        _ = entry.preparingToStart()
        XCTAssertTrue(same())
        _ = entry.preparingToStop(.cancel)
        XCTAssertFalse(same(), "on its way out")
        entry.failed(URLError(.timedOut), resumeData: nil)
        XCTAssertFalse(same())

        let forgotten = FetchEntry(name: "film.mov", request: get(address), webView: web)
        forgotten.addressForgotten = true
        let form = FetchEntry(name: "film.mov", request: get(address) { $0.httpMethod = "POST" }, webView: web)
        XCTAssertNil(SameDownload.comingIn(address, on: web.configuration.websiteDataStore, among: [forgotten, form]))
    }

    func testTheQuestionSaysWhenAndWhere() throws {
        // Days of its own: by today's, 40 days ago is last year until February.
        func noon(_ month: Int) throws -> Date {
            try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: month, day: 15, hour: 12)))
        }
        let june = try noon(6), january = try noon(1)
        func detail(_ ago: TimeInterval, before now: Date? = nil) -> String? {
            let now = now ?? june
            return SameDownload.question(about: Keep(name: "report.pdf", from: "", path: "/made-up/Downloads/report.pdf",
                                                     date: now.addingTimeInterval(-ago)), now: now).detail
        }
        XCTAssertEqual(detail(5), "Downloaded just now, and still in Downloads.")
        XCTAssertEqual(detail(300), "Downloaded 5 min ago, and still in Downloads.")
        XCTAssertEqual(detail(86_400), "Downloaded yesterday, and still in Downloads.")
        XCTAssertEqual(detail(40 * 86_400), "Downloaded on 6 May, and still in Downloads.")
        XCTAssertEqual(detail(40 * 86_400, before: january), "Downloaded on 6 December 2025, and still in Downloads.")
    }

    /// Return shows the file, Escape does nothing, and only a click on it
    /// downloads it again.
    func testReturnShowsTheFileAndNeverDownloadsIt() {
        let kept = keep("report.pdf", nil)
        let shown = SameDownload.question(about: kept)
        shown.pressReturn()
        XCTAssertEqual(shown.answered, true)
        XCTAssertFalse(shown.tookOther)
        let cancelled = SameDownload.question(about: kept)
        cancelled.pressEscape()
        XCTAssertEqual(cancelled.answered, false)
        let again = SameDownload.question(about: kept)
        again.pressOther()
        XCTAssertEqual(again.answered, true)
        XCTAssertTrue(again.tookOther)
        shown.pressOther()
        XCTAssertFalse(shown.tookOther, "answered once")
    }

    /// The three buttons whole, side by side, with the row's gaps.
    func testTheCardHasRoomForItsButtons() {
        func width(_ pill: Pill) -> CGFloat { NSHostingView(rootView: pill).fittingSize.width }
        let question = SameDownload.question(about: keep("report.pdf", nil))
        let row = width(Pill(question.other!, large: true) {}) + width(Pill(question.cancel!, large: true) {})
            + width(Pill(question.confirm, filled: true, large: true) {}) + 3 * 8
        XCTAssertLessThanOrEqual(row, QuestionCard.wide - 2 * 18)
        XCTAssertGreaterThan(row, QuestionCard.width - 2 * 18, "it would fit without being wider")
    }

    // MARK: still coming in

    func testALinkClickedTwiceComesInOnce() async throws {
        let tab = try await world.page()
        let gate = DispatchSemaphore(value: 0)
        world.fixture.answer("/slow.bin", .init(bytes: 1 << 20, gate: gate))
        try await world.click("/slow.bin", in: tab)
        try await world.wait("the first") { (browser.fetches.entries.first?.completedBytes ?? 0) > 0 }
        let entry = try XCTUnwrap(browser.fetches.entries.first)
        XCTAssertFalse(entry.lit)

        try await world.click("/slow.bin", in: tab)
        try await world.wait("its row to light") { entry.lit }
        XCTAssertTrue(browser.downloadsHanging, "Downloads opened")
        XCTAssertEqual(browser.fetches.entries.map(\.id), [entry.id], "no second row")
        XCTAssertEqual(browser.downloading.count, 1)
        XCTAssertEqual(browser.activeID, tab.id, "you are where you were")
        try await world.wait("it to go out") { !entry.lit }

        for _ in 0..<4 { gate.signal() }
        try await world.wait { world.quiet }
        XCTAssertEqual(world.saved, ["fixture.bin"])
        XCTAssertEqual(browser.loot.kept.count, 1)
        XCTAssertEqual(asked.count, 0)
    }

    /// Nothing of a private window's is shown in Downloads, and nothing in
    /// Downloads is told to one: each brings in its own.
    func testAPrivateWindowAndTheOthersNeverKnowOfEachOther() async throws {
        let open = try await world.page(), shy = try await world.page(shy: true)
        let gate = DispatchSemaphore(value: 0)
        world.fixture.answer("/slow.bin", .init(bytes: 1 << 20, gate: gate))
        try await world.click("/slow.bin", in: open)
        try await world.wait("the first") { (browser.fetches.entries.first?.completedBytes ?? 0) > 0 }
        try await world.click("/slow.bin", in: shy)
        try await world.wait("the private one") { browser.downloading.count == 2 }
        XCTAssertFalse(browser.fetches.entries.contains { $0.lit })
        for _ in 0..<4 { gate.signal() }
        try await world.wait { world.quiet }
        XCTAssertEqual(world.saved, ["fixture 2.bin", "fixture.bin"])

        // Here since before, and asked for in private: it just comes in.
        try await world.click("/slow.bin", in: shy)
        for _ in 0..<4 { gate.signal() }
        try await world.wait { world.quiet && world.saved.count == 3 }
        XCTAssertEqual(browser.loot.kept.count, 1)
        // And downloaded in private before: nothing knows.
        world.fixture.answer("/secret.bin", .init())
        try await world.click("/secret.bin", in: shy)
        try await world.wait { world.quiet && world.saved.count == 4 }
        try await world.click("/secret.bin", in: open)
        try await world.wait { world.quiet && world.saved.count == 5 }
        XCTAssertEqual(asked.count, 0)
    }

    // MARK: here since before

    /// Comes in once, by a click.
    private func bring(_ path: String, _ answer: LocalDownloadServer.Answer = .init(), in tab: Search.Tab) async throws {
        world.fixture.answer(path, answer)
        let before = world.saved.count
        try await world.click(path, in: tab)
        try await world.wait("\(path) the first time") { world.quiet && world.saved.count == before + 1 }
    }

    func testAFileThatIsHereIsAskedAbout() async throws {
        let tab = try await world.page()
        try await bring("/report.bin", in: tab)
        func question(_ number: Int) async throws -> (question: Question, answer: (Bool) -> Void) {
            try await world.click("/report.bin", in: tab)
            try await world.wait("question \(number)") { asked.count == number }
            // Whatever it is answered, WebKit isn't kept waiting for it, and
            // nothing of the download is left.
            XCTAssertTrue(world.quiet)
            XCTAssertFalse(browser.fetches.showing)
            return asked[number - 1]
        }

        let first = try await question(1)
        XCTAssertEqual(first.question.title, "Download “fixture.bin” again?")
        first.question.pressEscape()
        first.answer(false)
        XCTAssertEqual(world.saved, ["fixture.bin"])
        XCTAssertEqual(browser.loot.kept.count, 1)

        let second = try await question(2)
        second.question.pressReturn()
        second.answer(true)
        XCTAssertEqual(SameDownload.shownInTest, [world.folder.appendingPathComponent("fixture.bin").path])
        XCTAssertTrue(world.quiet)

        let third = try await question(3)
        third.question.pressOther()
        third.answer(true)
        try await world.wait("it again") { world.quiet && browser.loot.kept.count == 2 }
        XCTAssertEqual(world.saved, ["fixture 2.bin", "fixture.bin"])
        XCTAssertEqual(browser.loot.kept.first?.address, world.fixture.url("/report.bin").absoluteString)
        XCTAssertEqual(asked.count, 3, "not asked about Download Again itself")
        XCTAssertEqual(SameDownload.shownInTest.count, 1)
    }

    /// Clicked again behind its own question, nothing more happens; another
    /// address comes in as it did, rather than as a second question.
    func testOneQuestionAtATime() async throws {
        let tab = try await world.page()
        try await bring("/one.bin", in: tab)
        try await bring("/two.bin", in: tab)
        try await world.click("/one.bin", in: tab)
        try await world.wait("the question") { asked.count == 1 }
        try await world.click("/one.bin", in: tab)
        try await world.wait("the second click to be heard") { world.fixture.count("/one.bin") == 3 }
        try await world.click("/two.bin", in: tab)
        try await world.wait("the other file") { world.quiet && world.saved.count == 3 }
        XCTAssertEqual(asked.count, 1)
        asked[0].answer(false)
        try await world.click("/two.bin", in: tab)
        try await world.wait("its own question") { asked.count == 2 }
        XCTAssertEqual(world.saved.count, 3)
    }

    /// A page behind doesn't put its question over the one you are reading.
    func testATabBehindAsksWhenYouGoToIt() async throws {
        let behind = try await world.page()
        try await bring("/report.bin", in: behind)
        _ = try await world.page()
        try await world.click("/report.bin", in: behind)
        try await world.wait { world.fixture.count("/report.bin") == 2 && !(browser.heldDialogs[behind.id] ?? []).isEmpty }
        XCTAssertTrue(world.quiet)
        XCTAssertEqual(asked.count, 0)
        browser.select(behind)
        try await world.wait("the question") { asked.count == 1 }
    }

    // MARK: not the same

    func testAnotherFileAtTheSameAddressComesIn() async throws {
        let tab = try await world.page()
        try await bring("/latest.bin", .init(bytes: 40_000), in: tab)
        // Another size.
        try await bring("/latest.bin", .init(bytes: 50_000), in: tab)
        XCTAssertEqual(asked.count, 0)
        // No size said, and another name for it.
        let tuesday = LocalDownloadServer.Answer(disposition: "attachment; filename=\"tuesday.bin\"", bytes: 50_000, saysLength: false)
        try await bring("/latest.bin", tuesday, in: tab)
        XCTAssertEqual(asked.count, 0)
        // No size said, and the name it has.
        try await world.click("/latest.bin", in: tab)
        try await world.wait { asked.count == 1 }
        XCTAssertEqual(world.saved, ["fixture 2.bin", "fixture.bin", "tuesday.bin"])
    }

    func testAFileThatHasGoneComesInAgain() async throws {
        let tab = try await world.page()
        try await bring("/report.bin", in: tab)
        try FileManager.default.removeItem(at: world.folder.appendingPathComponent("fixture.bin"))
        try await bring("/report.bin", in: tab)
        XCTAssertEqual(world.saved, ["fixture.bin"])
        XCTAssertEqual(asked.count, 0)
    }

    func testAFormsAnswerAndAPagesOwnFileComeInEachTime() async throws {
        let tab = try await world.page()
        world.fixture.answer("/form.bin", .init())
        let send = """
        const form = document.createElement('form')
        form.method = 'POST'
        form.action = '/form.bin'
        document.body.append(form)
        form.submit()
        """
        for round in 1...2 {
            try await world.run(send, in: tab)
            try await world.wait("the form, round \(round)") { world.quiet && world.saved.count == round }
        }
        for (kind, address) in [("data", "'data:application/octet-stream,hello'"),
                                ("blob", "URL.createObjectURL(new Blob(['hello'], { type: 'application/octet-stream' }))")] {
            try await world.run("window.link = document.createElement('a'); link.href = \(address); link.download = '\(kind).bin'", in: tab)
            for round in 1...2 {
                try await world.run("link.click()", in: tab)
                try await world.wait("\(kind), round \(round)") { world.quiet && world.size(round == 1 ? "\(kind).bin" : "\(kind) 2.bin") == 5 }
            }
        }
        XCTAssertEqual(asked.count, 0)
    }

    func testClearHistoryForgetsWhatWasDownloaded() async throws {
        let tab = try await world.page()
        try await bring("/report.bin", in: tab)
        Shared.forgetDownloadAddresses()
        try await bring("/report.bin", in: tab)
        XCTAssertEqual(asked.count, 0)

        // One still coming in is forgotten too.
        let gate = DispatchSemaphore(value: 0)
        world.fixture.answer("/slow.bin", .init(bytes: 1 << 20, gate: gate))
        try await world.click("/slow.bin", in: tab)
        try await world.wait { (browser.fetches.entries.first?.completedBytes ?? 0) > 0 }
        Shared.forgetDownloadAddresses()
        try await world.click("/slow.bin", in: tab)
        try await world.wait("a second row") { browser.fetches.entries.count == 2 }
        XCTAssertFalse(browser.fetches.entries.contains { $0.lit })
        for _ in 0..<4 { gate.signal() }
        try await world.wait { world.quiet }
    }

    // MARK: not yours

    /// An extension's, a page an agent works in, and one tried again are
    /// told nothing and asked nothing: they'd never be answered.
    func testExtensionsAgentsAndRetryAreNeverAsked() async throws {
        let tab = try await world.page()
        try await bring("/report.bin", in: tab)

        // As chrome.downloads.download asks (ExtensionShims).
        await world.start("/report.bin", in: tab)
        try await world.wait("the extension's") { world.quiet && world.saved.count == 2 }

        tab.agentWorking = true
        try await bring("/report.bin", in: tab)
        tab.agentWorking = false

        // Retry, of a file that is here from another time too.
        let entry = await world.start("/retry.bin", in: tab)
        try await world.wait("it to fail") { entry?.state == .failed }
        let there = world.folder.appendingPathComponent("retry.bin")
        try world.fixture.expectedBytes().write(to: there)
        browser.loot.add(Keep(name: "retry.bin", from: "", path: there.path, date: Date(),
                              address: world.fixture.url("/retry.bin").absoluteString))
        browser.retryDownload(try XCTUnwrap(entry))
        try await world.wait("it to come in") { world.quiet && world.saved.count == 5 }
        XCTAssertEqual(asked.count, 0)
    }

    func testAnExtensionsStillComingInDoesntStopAnother() async throws {
        let tab = try await world.page()
        let gate = DispatchSemaphore(value: 0)
        world.fixture.answer("/slow.bin", .init(bytes: 1 << 20, gate: gate))
        await world.start("/slow.bin", in: tab)
        await world.start("/slow.bin", in: tab)
        try await world.wait { browser.fetches.entries.filter { $0.completedBytes > 0 }.count == 2 }
        for _ in 0..<4 { gate.signal() }
        try await world.wait { world.quiet }
        XCTAssertEqual(world.saved, ["fixture 2.bin", "fixture.bin"])
    }

    /// The save panel is a question already.
    func testNothingIsAskedBeforeTheSavePanel() async throws {
        let tab = try await world.page()
        try await bring("/report.bin", in: tab)
        browser.prefs.asksWhereToSave = true
        defer { browser.prefs.asksWhereToSave = false; Browser.picksForTest = nil }
        let folder = world.folder
        Browser.picksForTest = { _, _ in folder.appendingPathComponent("mine.bin") }
        try await bring("/report.bin", in: tab)
        XCTAssertEqual(world.saved, ["fixture.bin", "mine.bin"])
        XCTAssertEqual(asked.count, 0)
    }
}
