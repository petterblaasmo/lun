import AppKit
import PDFKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// A PDF's pages and contents beside WebKit's viewer (PDFPages.swift, #650):
/// the outline read in order, the PDF read again from a local http address
/// as the page has it, a page gone to through the address without a Back
/// step, and a page that isn't a PDF said so. In a borderless window far off
/// every screen; LUN_PICTURES keeps the pictures, before and after.
@MainActor
final class PDFPagesTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var server: LocalPageServer!
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        server = try LocalPageServer([
            "/guide.pdf": .init(type: "application/pdf", body: Self.pdf(pages: 12)),
            "/page": .init(type: "text/html; charset=utf-8", body: "<!doctype html><title>Not a PDF</title><p>Hello"),
        ])
    }

    override func tearDown() async throws {
        server.stop()
        server = nil
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        try await super.tearDown()
    }

    func testTheContentsAreReadInOrderWithTheirPages() throws {
        let document = try XCTUnwrap(PDFDocument(data: Data(Self.pdf(pages: 12).utf8)))
        let pages = PDFPages(document: document)
        XCTAssertEqual(pages.state, .read(count: 12))
        XCTAssertEqual(pages.contents.map(\.title), ["Getting started", "Installing", "Your first page", "Reference"])
        XCTAssertEqual(pages.contents.map(\.page), [0, 1, 3, 8])
        XCTAssertEqual(pages.contents.map(\.depth), [0, 1, 1, 0])
        XCTAssertNotNil(pages.picture(0, width: 120))
    }

    func testTheShownPDFIsReadAndAPageGoneToWithoutABackStep() async throws {
        let web = try await open("/guide.pdf")
        XCTAssertEqual(web.value(forKey: "_isDisplayingPDF") as? Bool, true)
        let pages = PDFPages()
        pages.read(from: web, address: server.url("/guide.pdf"))
        try await until { pages.state != .reading }
        XCTAssertEqual(pages.state, .read(count: 12))
        XCTAssertEqual(pages.contents.count, 4)

        try await go(web, to: 9)
        XCTAssertEqual(web.url?.fragment, "page=9")
        try await go(web, to: 4)
        XCTAssertEqual(web.url?.fragment, "page=4")
        try await go(web, to: 4)
        XCTAssertEqual(web.url?.fragment, "page=4", "the same page again stays where it is asked to be")
        XCTAssertTrue(web.backForwardList.backList.isEmpty, "Back leaves the PDF, not the pages gone to")
    }

    func testAPageThatIsNotAPDFIsSaidSo() async throws {
        let web = try await open("/page")
        let pages = PDFPages()
        pages.read(from: web, address: server.url("/page"))
        try await until { pages.state != .reading }
        XCTAssertEqual(pages.state, .failed)
    }

    func testATabSaysWhenItShowsAPDF() async throws {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.newsShowing = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        tab.web.load(URLRequest(url: server.url("/guide.pdf")))
        try await until(seconds: 15) { tab.showingPDF }
        tab.web.load(URLRequest(url: server.url("/page")))
        try await until(seconds: 15) { !tab.showingPDF }
    }

    func testPictures() async throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else {
            throw XCTSkip("LUN_PICTURES not set")
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.newsShowing = false
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        let document = try XCTUnwrap(PDFDocument(data: Data(Self.pdf(pages: 12).utf8)))
        let size = NSSize(width: 900, height: 640)
        for dark in [false, true] {
            let look = NSAppearance(named: dark ? .darkAqua : .aqua)
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = look
            windows.append(window)
            let web = tab.web
            web.frame = NSRect(origin: .zero, size: size)
            window.contentView = web
            window.orderFrontRegardless()
            if web.url == nil {
                web.load(URLRequest(url: server.url("/guide.pdf")))
                try await until(seconds: 15) { tab.showingPDF }
            }
            try await Task.sleep(for: .milliseconds(600))
            let page: NSImage = try await withCheckedThrowingContinuation { done in
                web.takeSnapshot(with: nil) { image, error in
                    if let image { done.resume(returning: image) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                }
            }
            window.contentView = nil
            let before = ZStack { Image(nsImage: page).resizable() }
            let after = ZStack {
                Image(nsImage: page).resizable()
                PDFColumn(tab: tab, pages: PDFPages(document: document))
            }
            let name = dark ? "dark" : "light"
            try draw(before, size: size, look: look, to: URL(fileURLWithPath: folder).appendingPathComponent("pdf-before-\(name).png"))
            try draw(after, size: size, look: look, to: URL(fileURLWithPath: folder).appendingPathComponent("pdf-after-\(name).png"))
        }
    }

    // MARK: - plumbing

    private func draw<V: View>(_ view: V, size: NSSize, look: NSAppearance?, to file: URL) throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        host.appearance = look
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = look
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: file)
    }

    private func go(_ web: WKWebView, to number: Int) async throws {
        _ = try await web.evaluateJavaScript(PDFPages.jump(number) + ";0", in: nil, contentWorld: .defaultClient)
        try await until { web.url?.fragment == "page=\(number)" }
    }

    private func until(seconds: Double = 8, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            guard Date() < end else { return XCTFail("waited \(seconds) s") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    private var holding: [Loaded] = []

    private func open(_ path: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.orderFrontRegardless()
        windows.append(window)
        let loaded = Loaded()
        holding.append(loaded)
        web.navigationDelegate = loaded
        web.load(URLRequest(url: server.url(path)))
        try await loaded.wait()
        return web
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        private var done = false

        func wait() async throws {
            if done { return }
            try await withCheckedThrowingContinuation { self.continuation = $0 }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !done else { return }
            done = true
            continuation?.resume()
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard !done else { return }
            done = true
            continuation?.resume(throwing: error)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard !done else { return }
            done = true
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }

    /// A PDF written out by hand, all ASCII so the page server can send it
    /// as text: `pages` pages saying their number, and a contents of two
    /// chapters, the first with two sections.
    static func pdf(pages count: Int) -> String {
        var objects: [String] = []
        // 1 catalog, 2 pages, 3 outlines, 4-7 outline items, 8 font, then
        // each page and its contents.
        let firstPage = 9
        func page(_ index: Int) -> Int { firstPage + index * 2 }
        let kids = (0..<count).map { "\(page($0)) 0 R" }.joined(separator: " ")
        objects.append("<< /Type /Catalog /Pages 2 0 R /Outlines 3 0 R >>")
        objects.append("<< /Type /Pages /Kids [\(kids)] /Count \(count) >>")
        objects.append("<< /Type /Outlines /First 4 0 R /Last 7 0 R /Count 4 >>")
        objects.append("<< /Title (Getting started) /Parent 3 0 R /Next 7 0 R /First 5 0 R /Last 6 0 R /Count 2 /Dest [\(page(0)) 0 R /Fit] >>")
        objects.append("<< /Title (Installing) /Parent 4 0 R /Next 6 0 R /Dest [\(page(1)) 0 R /Fit] >>")
        objects.append("<< /Title (Your first page) /Parent 4 0 R /Prev 5 0 R /Dest [\(page(3)) 0 R /Fit] >>")
        objects.append("<< /Title (Reference) /Parent 3 0 R /Prev 4 0 R /Dest [\(page(8)) 0 R /Fit] >>")
        objects.append("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
        for index in 0..<count {
            let stream = "BT /F1 40 Tf 72 690 Td (Page \(index + 1)) Tj ET 0.85 g 72 120 468 520 re f"
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 8 0 R >> >> /Contents \(page(index) + 1) 0 R >>")
            objects.append("<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream")
        }
        var out = "%PDF-1.4\n"
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xref = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets { out += String(format: "%010d 00000 n \n", offset) }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
        return out
    }
}
