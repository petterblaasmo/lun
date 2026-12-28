import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Search

/// A list row's missing site icon, asked of the site once a session
/// (SiteIcons.swift), through a fetcher of the test's own: never the
/// network. And Downloads' rows wearing the Mac's own file icons.
@MainActor
final class SiteIconsTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var files: [URL] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        for file in files { try? FileManager.default.removeItem(at: file) }
        files.removeAll()
        try await super.tearDown()
    }

    /// A site no other test has seen, so nothing is kept for it.
    private func site() -> String { "s\(UUID().uuidString.prefix(8).lowercased()).example" }

    private func tile() -> Data { PageIconsDrawnTests.tile("S", .systemPink) }

    /// Waits up to two seconds for `done`.
    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    }

    /// Counts what it is asked, by root address.
    private final class Asked {
        var roots: [URL] = []
    }

    func testARowWithoutAnIconAsksOnceAndNotAgain() async throws {
        _ = NSApplication.shared
        let favicons = Favicons()
        let asked = Asked(), png = tile()
        let icons = SiteIcons(icons: favicons) { root, _ in
            asked.roots.append(root)
            return png
        }
        let host = site()
        let page = try XCTUnwrap(URL(string: "https://name:secret@\(host):8443/deep/page?q=1#top"))
        XCTAssertNil(icons.icon(for: page))
        icons.want(page, route: nil)
        try await until { icons.icon(for: page) != nil }
        XCTAssertNotNil(icons.icon(for: page), "kept, for every page of the site")
        XCTAssertEqual(asked.roots.map(\.absoluteString), ["https://\(host):8443/"], "the site's root alone")
        XCTAssertEqual(icons.arrivals, 1)
        // The row comes on screen again, and another page of the site.
        icons.want(page, route: nil)
        icons.want(try XCTUnwrap(URL(string: "https://\(host):8443/other")), route: nil)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asked.roots.count, 1)
    }

    func testASiteWithNothingIsNotAskedAgainThisSession() async throws {
        _ = NSApplication.shared
        let asked = Asked()
        let icons = SiteIcons(icons: Favicons()) { root, _ in
            asked.roots.append(root)
            // A page that isn't a picture is as good as nothing.
            return root.host()?.hasPrefix("junk") == true ? Data(repeating: 7, count: 500) : nil
        }
        let none = try XCTUnwrap(URL(string: "https://\(site())/a"))
        let junk = try XCTUnwrap(URL(string: "https://junk-\(site())/b"))
        icons.want(none, route: nil)
        icons.want(junk, route: nil)
        try await until { icons.failed.count == 2 }
        XCTAssertEqual(icons.failed, Set([none, junk].compactMap(Favicons.site)))
        for _ in 0..<3 {
            icons.want(none, route: nil)
            icons.want(junk, route: nil)
        }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asked.roots.count, 2, "a failure isn't retried")
        XCTAssertNil(icons.icon(for: none))
    }

    func testFourAtOnceAndOnlyRowsStillOnScreen() async throws {
        _ = NSApplication.shared
        let asked = Asked(), png = tile()
        var gates: [CheckedContinuation<Void, Never>] = []
        let icons = SiteIcons(icons: Favicons()) { root, _ in
            asked.roots.append(root)
            await withCheckedContinuation { gates.append($0) }
            return png
        }
        let pages = try (0..<7).map { _ in try XCTUnwrap(URL(string: "https://\(site())/")) }
        for page in pages { icons.want(page, route: nil) }
        try await until { gates.count == SiteIcons.most }
        XCTAssertEqual(icons.running, SiteIcons.most)
        XCTAssertEqual(asked.roots.count, SiteIcons.most)
        // The sixth row scrolls away before its turn; the fifth is shown twice
        // and only one of the two goes.
        icons.want(pages[4], route: nil)
        icons.unwant(pages[4], route: nil)
        icons.unwant(pages[5], route: nil)
        for gate in gates { gate.resume() }
        gates.removeAll()
        try await until { gates.count == 2 }
        for gate in gates { gate.resume() }
        gates.removeAll()
        try await until { icons.running == 0 }
        XCTAssertEqual(Set(asked.roots), Set([0, 1, 2, 3, 4, 6].compactMap { SiteIcons.root(of: pages[$0]) }))
        // Back on screen, it is asked.
        icons.want(pages[5], route: nil)
        try await until { gates.count == 1 }
        gates.first?.resume()
        try await until { icons.running == 0 }
        XCTAssertEqual(asked.roots.count, 7)
    }

    func testOnlyTheWebsSitesAreAsked() {
        let icons = SiteIcons(icons: Favicons()) { _, _ in nil }
        for address in ["file:///Users/x/a.html", "lun://history", "data:text/html,hi", "about:blank"] {
            icons.want(URL(string: address), route: nil)
        }
        icons.want(nil, route: nil)
        XCTAssertTrue(icons.asked.isEmpty)
    }

    /// A site waiting its turn is asked by the route of a row still on
    /// screen: the first to want it, and the next once that one has gone.
    func testASiteIsAskedTheWayOfARowThatStillWantsIt() async throws {
        _ = NSApplication.shared
        var ways: [String: String?] = [:]
        var gates: [CheckedContinuation<Void, Never>] = []
        let icons = SiteIcons(icons: Favicons()) { root, route in
            ways[root.host() ?? ""] = .some(route)
            await withCheckedContinuation { gates.append($0) }
            return nil
        }
        func page() throws -> URL { try XCTUnwrap(URL(string: "https://\(site())/")) }
        // Four under way, so the rest wait.
        for _ in 0..<SiteIcons.most { icons.want(try page(), route: nil) }
        try await until { gates.count == SiteIcons.most }
        let both = try page(), left = try page(), gone = try page(), plain = try page()
        for shared in [both, left] {
            icons.want(shared, route: "space.work")
            icons.want(shared, route: "space.home")
        }
        icons.unwant(left, route: "space.work")
        icons.want(gone, route: "space.work")
        icons.unwant(gone, route: nil)
        XCTAssertTrue(icons.asked.contains(try XCTUnwrap(Favicons.site(gone))), "no other space's row takes it back")
        icons.unwant(gone, route: "space.work")
        icons.want(plain, route: nil)
        for gate in gates { gate.resume() }
        gates.removeAll()
        try await until { gates.count == 3 }
        for gate in gates { gate.resume() }
        try await until { icons.running == 0 }
        XCTAssertEqual(ways[both.host() ?? ""], "space.work")
        XCTAssertEqual(ways[left.host() ?? ""], "space.home")
        XCTAssertEqual(ways[plain.host() ?? ""], .some(nil))
        XCTAssertNil(ways[gone.host() ?? ""], "never asked")
    }

    /// The window's space decides, and a private window or tab asks none.
    func testAListAsksTheWayItsWindowsSpaceGoes() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        XCTAssertEqual(SiteIconAsking.of(browser), SiteIconAsking(route: SpaceProxy.key(for: browser.spaceID)))
        XCTAssertNil(SiteIconAsking.of(browser, shy: true))
        XCTAssertNil(EnvironmentValues().siteIconAsking, "a list that never said whose it is asks nobody")
    }

    /// The row itself, drawn: asks when it comes on screen, not again when
    /// it comes back, and never in a private window.
    func testARowOnScreenAsksAndAPrivateWindowsDoesnt() async throws {
        _ = NSApplication.shared
        let asked = Asked(), png = tile()
        let before = SiteIcons.shared.fetcher
        defer { SiteIcons.shared.fetcher = before }
        SiteIcons.shared.fetcher = { root, _ in
            asked.roots.append(root)
            return png
        }
        let shown = try XCTUnwrap(URL(string: "https://\(site())/page"))
        let hidden = try XCTUnwrap(URL(string: "https://\(site())/page"))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 100, height: 40),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.orderFrontRegardless()
        func show() {
            window.contentView = NSHostingView(rootView: HStack {
                RowIcon(url: shown).environment(\.siteIconAsking, SiteIconAsking(route: nil))
                RowIcon(url: hidden)
            })
        }
        show()
        try await until { SiteIcons.shared.icon(for: shown) != nil }
        XCTAssertNotNil(SiteIcons.shared.icon(for: shown))
        window.contentView = nil
        try await Task.sleep(for: .milliseconds(100))
        show()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(asked.roots, [SiteIcons.root(of: shown)], "once, and never the private window's")
    }

    func testThePagesIconsAreReadFromItsHead() {
        let html = """
        <!doctype html><html><head>
        <link rel="stylesheet" href="/site.css">
        <link rel="mask-icon" href="/mask.svg" color="#000">
        <LINK REL='icon' type='image/png' sizes='32x32' HREF='/icons/32.png?v=1&amp;b=2'>
        <link href=/apple.png rel=apple-touch-icon sizes=180x180>
        <link rel="icon" media="(prefers-color-scheme: dark)" href="/dark.ico">
        </head><body><link rel="icon" href="/late.png"></body></html>
        """
        let links = SiteIcons.links(in: html)
        XCTAssertEqual(links.map { $0["href"] }, ["/icons/32.png?v=1&b=2", "/apple.png", "/dark.ico", "/late.png"])
        XCTAssertEqual(links.first?["sizes"], "32x32")
        XCTAssertEqual(links[1]["rel"], "apple-touch-icon")
        XCTAssertEqual(links[2]["media"], "(prefers-color-scheme: dark)")
        let ranked = Favicons.rank(links, page: URL(string: "https://example.org/")!, dark: false).map(\.absoluteString)
        XCTAssertEqual(ranked.first, "https://example.org/icons/32.png?v=1&b=2")
        XCTAssertFalse(ranked.contains("https://example.org/dark.ico"), "the dark one isn't the light look's")
        XCTAssertEqual(ranked.last, "https://example.org/favicon.ico")
    }

    /// The fetcher a launch uses, against a loopback site: the icon its
    /// page declares, past one that isn't there; and a site with none.
    func testTheSiteItselfIsAskedForWhatItsPageDeclares() async throws {
        _ = NSApplication.shared
        let png = tile()
        let page = """
        <!doctype html><html><head><title>Fjell</title>
        <link rel="icon" sizes="32x32" href="/gone.png">
        <link rel="apple-touch-icon" href="data:image/png;base64,\(png.base64EncodedString())">
        </head><body>Hello</body></html>
        """
        let site = try LocalPageServer(["/": .init(type: "text/html; charset=utf-8", body: page)])
        defer { site.stop() }
        let found = await SiteIcons.fromSite(site.url("/"), route: nil)
        XCTAssertEqual(found, png)
        XCTAssertEqual(site.requests.first, "/")
        XCTAssertTrue(site.requests.contains("/gone.png"))
        let bare = try LocalPageServer(["/": .init(type: "text/html", body: "<title>Nothing</title>")])
        defer { bare.stop() }
        let none = await SiteIcons.fromSite(bare.url("/"), route: nil)
        XCTAssertNil(none)
        XCTAssertEqual(bare.requests, ["/", "/favicon.ico"])
    }

    // MARK: - Downloads' file icons

    /// A picture's pixels at 32 points, to tell two icons apart.
    private func pixels(_ image: NSImage) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8,
                                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: 32, height: 32))
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.tiffRepresentation)
    }

    func testDownloadsRowsWearTheMacsFileIcons() throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("site-icons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        files.append(folder)
        // A file that is there wears its own icon, one the Finder set on it
        // included: not its kind's.
        let there = folder.appendingPathComponent("report.pdf")
        try Data("%PDF-1.4".utf8).write(to: there)
        let own = NSImage(data: tile())
        XCTAssertTrue(NSWorkspace.shared.setIcon(own, forFile: there.path, options: []))
        let kept = Keep(name: "report.pdf", from: "ledger.example", path: there.path, date: Date(), address: nil)
        XCTAssertEqual(try pixels(kept.icon), try pixels(NSWorkspace.shared.icon(forFile: there.path)))
        XCTAssertNotEqual(try pixels(kept.icon), try pixels(NSWorkspace.shared.icon(for: .pdf)))
        // One that has gone wears its kind's; one of no known kind, a file's.
        let gone = Keep(name: "slides.pdf", from: "", path: folder.appendingPathComponent("slides.pdf").path, date: Date(), address: nil)
        XCTAssertEqual(try pixels(gone.icon), try pixels(NSWorkspace.shared.icon(for: .pdf)))
        let odd = Keep(name: "thing", from: "", path: folder.appendingPathComponent("thing").path, date: Date(), address: nil)
        XCTAssertEqual(try pixels(odd.icon), try pixels(NSWorkspace.shared.icon(for: .data)))
    }
}
