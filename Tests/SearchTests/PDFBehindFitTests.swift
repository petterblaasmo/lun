import AppKit
import WebKit
import XCTest
@testable import Search

/// #1560: WebKit's PDF viewer fits the pages to the width the view has as
/// it first lays them out, and keeps that scale through every resize. A
/// tab's page used to be born at no size, so a PDF opened in a tab behind
/// fitted nothing and stayed a thin strip in the middle of the window. A
/// tab's page now starts at the size pages last had in a window.
@MainActor
final class PDFBehindFitTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        Browsers.register(browser)
    }

    override func tearDown() async throws {
        browser.window = nil
        browser.closeAll()
        Browsers.discard(browser)
        browser = nil
    }

    private func window(_ size: NSSize) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: size.width, height: size.height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func pdf() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("pdf-behind-\(UUID().uuidString).pdf")
        var box = CGRect(x: 0, y: 0, width: 720, height: 405)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<3 {
            context.beginPDFPage(nil)
            context.setFillColor(NSColor.black.cgColor)
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    /// The share of the view's width the pages' dark fill spans.
    private func span(_ web: WKWebView) async throws -> Double {
        let image = try await web.takeSnapshot(configuration: WKSnapshotConfiguration())
        let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        var low = Int.max, high = -1
        for y in stride(from: 0, to: rep.pixelsHigh, by: 6) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 3) {
                if let colour = rep.colorAt(x: x, y: y), colour.brightnessComponent < 0.2 {
                    low = min(low, x); high = max(high, x)
                }
            }
        }
        return high < low ? 0 : Double(high - low) / Double(rep.pixelsWide)
    }

    func testANewTabsPageStartsAtTheLastPageSize() throws {
        let size = NSSize(width: 1000, height: 700)
        let shown = window(size)
        browser.window = shown
        defer { shown.close() }
        let page = PageView(frame: NSRect(origin: .zero, size: NSSize(width: 10, height: 10)),
                            configuration: WKWebViewConfiguration())
        shown.contentView?.addSubview(page)
        page.frame = NSRect(origin: .zero, size: size)
        XCTAssertEqual(PageView.lastSize, size)
        page.removeFromSuperview()

        let tab = Tab()
        XCTAssertEqual(tab.web.frame.size, size, "a tab's page is born at the last page size, not at none")
    }

    /// The floating video's window, a small window's: a tab is never that size.
    func testAPageInAnotherWindowDoesNotSetTheSize() {
        let before = PageView.lastSize
        let other = window(NSSize(width: 480, height: 270))
        defer { other.close() }
        let page = PageView(frame: .zero, configuration: WKWebViewConfiguration())
        other.contentView?.addSubview(page)
        page.frame = NSRect(x: 0, y: 0, width: 480, height: 270)
        XCTAssertEqual(PageView.lastSize, before)
    }

    /// How wide a PDF's pages come out in the window, opened in a tab in
    /// front or in one behind that is shown once the PDF is there.
    private func share(of url: URL, behind: Bool, in shown: NSWindow) async throws -> Double {
        let size = try XCTUnwrap(shown.contentView).bounds.size
        let tab = Tab()
        let web = tab.web
        defer { web.removeFromSuperview() }
        func show() {
            shown.contentView?.addSubview(web)
            web.frame = NSRect(origin: .zero, size: size)
        }
        if !behind { show() }
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        try await Task.sleep(nanoseconds: 2_500_000_000)
        if behind { show() }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let share = try await span(web)
        print("PDFFIT behind \(behind) share \(share) frame \(web.frame.size) zoom \(web.pageZoom) magnification \(web.magnification) last \(PageView.lastSize) scale \(shown.backingScaleFactor)")
        return share
    }

    /// Against the same PDF opened in front, not a width of its own: how much
    /// of the window WebKit fills with it differs between macOS versions
    /// (26.7.3 leaves more room beside a PDF of several pages than 26.6.1).
    func testAPDFLoadedBehindIsAsWideAsOneOpenedInFront() async throws {
        let size = NSSize(width: 1000, height: 700)
        let shown = window(size)
        // In dark, the viewer's own ground is as dark as the pages.
        shown.appearance = NSAppearance(named: .aqua)
        browser.window = shown
        defer { shown.close() }
        let seed = PageView(frame: .zero, configuration: WKWebViewConfiguration())
        shown.contentView?.addSubview(seed)
        seed.frame = NSRect(origin: .zero, size: size)
        seed.removeFromSuperview()

        let url = try pdf()
        defer { try? FileManager.default.removeItem(at: url) }
        let front = try await share(of: url, behind: false, in: shown)
        let behind = try await share(of: url, behind: true, in: shown)
        XCTAssertGreaterThan(front, 0.3, "the PDF is there at all")
        XCTAssertEqual(behind, front, accuracy: 0.05, "as wide as in front, not a thin strip")
    }
}
