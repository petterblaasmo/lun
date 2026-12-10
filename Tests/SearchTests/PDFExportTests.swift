import AppKit
import PDFKit
import WebKit
import XCTest
@testable import Search

@MainActor
final class PDFExportTests: XCTestCase {
    private var browsers: [Browser] = []
    private var servers: [LocalPageServer] = []
    private var folder: URL!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Search-PDF-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        servers.forEach { $0.stop() }
        servers.removeAll()
        browsers.forEach { $0.closeAll() }
        browsers.removeAll()
        try? FileManager.default.removeItem(at: folder)
        XCTAssertTrue(NSApp.windows.allSatisfy { !$0.isVisible }, "a window was shown")
        XCTAssertFalse(NSApp.isActive)
    }

    func testExportKeepsRequestedTabAfterActiveTabChanges() async throws {
        let browser = Browser(record: WindowRecord())
        let requested = try await page("Requested page", in: browser)
        let other = try await page("Different active page", in: browser)
        browser.activeID = requested.id
        let captured = try XCTUnwrap(browser.active)
        browser.activeID = other.id

        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Search-PDF-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let worked = await withCheckedContinuation { continuation in
            browser.exportPDF(captured, to: file) { continuation.resume(returning: $0) }
        }
        XCTAssertTrue(worked)
        let text = try XCTUnwrap(PDFDocument(url: file)?.string)
        XCTAssertTrue(text.contains("Requested page"), "Exported the wrong tab: \(text)")
        XCTAssertFalse(text.contains("Different active page"))
    }

    // MARK: - a PDF open in the tab (#1392)

    func testAPDFFromTheWebIsSavedWholeWithoutAskingForItAgain() async throws {
        let server = try serve(["/bill.pdf": .init(type: "application/pdf", body: Self.bill, once: true)])
        let browser = browser()
        let tab = try await pdf(at: server.url("/bill.pdf"), in: browser)
        let asked = server.requests.filter { $0 == "/bill.pdf" }
        try await expectWhole(tab, in: browser, from: [server.url("/bill.pdf").absoluteString])
        XCTAssertEqual(server.requests.filter { $0 == "/bill.pdf" }, asked, "the PDF was asked for a second time")
    }

    func testAPDFOnThisMacIsSavedWhole() async throws {
        let file = folder.appendingPathComponent("bill.pdf")
        try Data(Self.bill.utf8).write(to: file)
        let browser = browser()
        let tab = try await pdf(at: file, in: browser)
        let saved = try await expectWhole(tab, in: browser, from: nil)
        XCTAssertNil(MarkDownloadedTests.mark(saved), "a PDF from this Mac was marked as downloaded")
    }

    /// What a page answers a form with can't be asked for again.
    func testAPDFAnsweredToAFormIsSavedWhole() async throws {
        let server = try serve([
            "/form": .init(type: "text/html", body: "<form method=post action=/answer><input name=a value=b></form><script>onload=()=>setTimeout(()=>document.forms[0].submit(),50)</script>"),
            "/answer": .init(type: "application/pdf", body: Self.bill, once: true),
        ])
        let browser = browser()
        let tab = try await pdf(at: server.url("/form"), in: browser)
        let asked = server.requests.filter { $0 == "/answer" }
        try await expectWhole(tab, in: browser, from: [server.url("/answer").absoluteString])
        XCTAssertEqual(server.requests.filter { $0 == "/answer" }, asked, "the form was sent a second time")
    }

    /// A PDF a page made itself: blob:, and data: in a web view's own load,
    /// which is how one gets to a tab (WebKit stops a link to one).
    func testAPDFAPageMadeIsSavedWhole() async throws {
        let base64 = Data(Self.bill.utf8).base64EncodedString()
        let server = try serve(["/maker": .init(type: "text/html", body: """
            <script>onload = () => setTimeout(() => {
              const bytes = Uint8Array.from(atob("\(base64)"), c => c.charCodeAt(0));
              location.href = URL.createObjectURL(new Blob([bytes], { type: "application/pdf" }));
            }, 50)</script>
            """)])
        let browser = browser()
        let blob = try await pdf(at: server.url("/maker"), in: browser)
        XCTAssertEqual(blob.web.url?.scheme, "blob")
        try await expectWhole(blob, in: browser, from: nil)

        let data = try await pdf(at: try XCTUnwrap(URL(string: "data:application/pdf;base64,\(base64)")), in: browser)
        XCTAssertEqual(data.web.url?.scheme, "data")
        try await expectWhole(data, in: browser, from: nil)
    }

    /// The private tab's file says nothing of where it came from.
    func testAPrivateTabsPDFIsSavedWholeAndSaysNothing() async throws {
        let server = try serve(["/bill.pdf": .init(type: "application/pdf", body: Self.bill, once: true)])
        let browser = browser()
        let tab = try await pdf(at: server.url("/bill.pdf"), in: browser, privately: true)
        XCTAssertTrue(tab.shy)
        try await expectWhole(tab, in: browser, from: nil)
    }

    func testALockedPDFIsSavedLocked() async throws {
        let open = try XCTUnwrap(PDFDocument(data: Data(Self.bill.utf8)))
        let file = folder.appendingPathComponent("locked.pdf")
        XCTAssertTrue(open.write(to: file, withOptions: [.userPasswordOption: "open sesame", .ownerPasswordOption: "open sesame"]))
        let browser = browser()
        let tab = try await pdf(at: file, in: browser)
        let saved = try await export(tab, in: browser)
        XCTAssertTrue(saved.worked)
        XCTAssertEqual(try Data(contentsOf: saved.file), try Data(contentsOf: file))
        let document = try XCTUnwrap(PDFDocument(url: saved.file))
        XCTAssertTrue(document.isLocked)
        XCTAssertTrue(document.unlock(withPassword: "open sesame"))
        XCTAssertEqual(document.pageCount, 12)
    }

    /// Half a PDF is never written: not while the rest is on its way, not
    /// when the connection broke, and not when you stopped it.
    func testAPDFNotAllHereIsNotSaved() async throws {
        let long = Self.bill + String(repeating: "% more of it\n", count: 40_000)
        let server = try serve([
            "/slow.pdf": .init(type: "application/pdf", body: long, breaksOff: 300_000, holds: 4),
            "/broken.pdf": .init(type: "application/pdf", body: long, breaksOff: 300_000, holds: 0.5),
        ])
        let browser = browser()
        let slow = try await pdf(at: server.url("/slow.pdf"), in: browser, finished: false)
        try await expectNothing(slow, in: browser, saying: "still loading")
        // WebKit's viewer now and then asks for a stretch of the PDF by
        // itself, and goes on saying it loads when stopped meanwhile: then
        // that is what is said, and still nothing is written.
        func missing(_ tab: Search.Tab) -> String { tab.web.isLoading ? "still loading" : "didn't all arrive" }
        slow.web.stopLoading()
        try? await until("stopped", seconds: 2) { !slow.web.isLoading }
        try await expectNothing(slow, in: browser, saying: missing(slow))

        let broken = browser.open(server.url("/broken.pdf"), foreground: true)
        broken.web.frame = NSRect(x: 0, y: 0, width: 700, height: 300)
        try? await until("broken off", seconds: 5) { broken.failure != nil && !broken.web.isLoading }
        if broken.showsPDF { try await expectNothing(broken, in: browser, saying: missing(broken)) }
    }

    // MARK: - Save Page As… on one (#1414)

    /// The same file as Export as PDF… makes, not an archive of the viewer.
    func testSavePageAsOnAPDFSavesThePDF() async throws {
        let server = try serve(["/bill.pdf": .init(type: "application/pdf", body: Self.bill, once: true)])
        let browser = browser()
        let tab = try await pdf(at: server.url("/bill.pdf"), in: browser)
        // Named as an archive: the PDF came while the name was being chosen.
        let file = folder.appendingPathComponent("Bill.webarchive")
        let taken = folder.appendingPathComponent("Bill.pdf")
        try Data("mine".utf8).write(to: taken)
        let worked = await save(tab, to: file, in: browser)
        XCTAssertTrue(worked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a PDF was saved as a web archive")
        XCTAssertEqual(try Data(contentsOf: taken), Data("mine".utf8), "a file already there was written over")
        let saved = folder.appendingPathComponent("Bill 2.pdf")
        let data = try Data(contentsOf: saved)
        XCTAssertEqual(PDFDocument(data: data)?.pageCount, 12)
        XCTAssertTrue(data == Data(Self.bill.utf8), "not the PDF as it came: \(data.count) bytes, not \(Self.bill.utf8.count)")
        XCTAssertEqual(MarkDownloadedTests.whereFrom(saved), [server.url("/bill.pdf").absoluteString])
    }

    /// Said from the menu before a name is asked for, and nothing written.
    func testSavePageAsOnAPDFStillLoadingSaysSo() async throws {
        let long = Self.bill + String(repeating: "% more of it\n", count: 40_000)
        let server = try serve(["/slow.pdf": .init(type: "application/pdf", body: long, breaksOff: 300_000, holds: 4)])
        let browser = browser()
        let tab = try await pdf(at: server.url("/slow.pdf"), in: browser, finished: false)
        browser.savePage(in: nil)
        XCTAssertTrue(browser.announcement?.contains("still loading") == true, "said \(browser.announcement ?? "nothing")")
        let worked = await save(tab, to: folder.appendingPathComponent("Slow.webarchive"), in: browser)
        XCTAssertFalse(worked)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [], "part of a PDF was written")
    }

    // MARK: - plumbing

    private func save(_ tab: Search.Tab, to file: URL, in browser: Browser) async -> Bool {
        await withCheckedContinuation { continuation in
            browser.savePage(tab, to: file) { continuation.resume(returning: $0) }
        }
    }

    private static let bill = PDFPagesTests.pdf(pages: 12)

    private func serve(_ pages: [String: LocalPageServer.Page]) throws -> LocalPageServer {
        let server = try LocalPageServer(pages)
        servers.append(server)
        return server
    }

    private func browser() -> Browser {
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        browsers.append(browser)
        return browser
    }

    /// A tab on a PDF, in a view shorter than one of its pages.
    private func pdf(at url: URL, in browser: Browser, privately: Bool = false, finished: Bool = true) async throws -> Search.Tab {
        let tab: Search.Tab
        if privately {
            browser.openShy(url)
            tab = try XCTUnwrap(browser.active)
        } else {
            tab = browser.open(url, foreground: true)
        }
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 300)
        try await until("a PDF at \(url.absoluteString.prefix(80))") { tab.showsPDF && (!finished || !tab.web.isLoading) }
        return tab
    }

    private func export(_ tab: Search.Tab, in browser: Browser) async throws -> (file: URL, worked: Bool) {
        let file = folder.appendingPathComponent("\(UUID().uuidString).pdf")
        let worked = await withCheckedContinuation { continuation in
            browser.exportPDF(tab, to: file) { continuation.resume(returning: $0) }
        }
        return (file, worked)
    }

    /// Byte for byte what the tab was given, with `from` as its Where from.
    @discardableResult
    private func expectWhole(_ tab: Search.Tab, in browser: Browser, from: [String]?) async throws -> URL {
        let saved = try await export(tab, in: browser)
        XCTAssertTrue(saved.worked)
        let data = try Data(contentsOf: saved.file)
        XCTAssertEqual(PDFDocument(data: data)?.pageCount, 12, "only part of the PDF was exported")
        XCTAssertTrue(data == Data(Self.bill.utf8), "not the PDF as it came: \(data.count) bytes, not \(Self.bill.utf8.count)")
        XCTAssertEqual(MarkDownloadedTests.whereFrom(saved.file), from)
        return saved.file
    }

    private func expectNothing(_ tab: Search.Tab, in browser: Browser, saying: String) async throws {
        let saved = try await export(tab, in: browser)
        XCTAssertFalse(saved.worked)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.file.path), "part of a PDF was written")
        XCTAssertTrue(browser.announcement?.contains(saying) == true, "said \(browser.announcement ?? "nothing")")
    }

    private func until(_ what: String, seconds: Double = 20, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else {
                throw NSError(domain: "PDFExportTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "never: \(what)"])
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func page(_ text: String, in browser: Browser) async throws -> Search.Tab {
        let tab = browser.open(try XCTUnwrap(URL(string: "about:blank")), foreground: true)
        tab.web.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        tab.web.loadHTMLString("<html><body><h1>\(text)</h1></body></html>", baseURL: URL(string: "https://example.invalid/"))
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if !tab.web.isLoading,
               let body = try? await tab.web.evaluateJavaScript("document.body.innerText"),
               (body as? String)?.contains(text) == true {
                XCTAssertFalse(tab.isBlank)
                return tab
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NSError(domain: "PDFExportTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Page did not load"])
    }
}
