import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Dragging one along the bookmarks bar to a new place (#512): which side of
/// the one under the pointer it lands on, what the order is after, and the
/// line drawn while it is carried, light and dark, in a borderless window
/// far off every screen. LUN_PICTURES keeps the pictures.
@MainActor
final class BookmarksBarDragTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var files: [String] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        for name in files { try? FileManager.default.removeItem(at: Store.file(name)) }
        windows.removeAll()
        browsers.removeAll()
        files.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func made() throws -> Bookmarks {
        let name = "bar-drag-\(UUID()).json"
        files.append(name)
        let bookmarks = Bookmarks(file: name)
        func site(_ title: String, _ address: String) throws -> Bookmark { .site(title, try XCTUnwrap(URL(string: address))) }
        bookmarks.insert(try site("Fjell docs", "https://docs.fjell.example"), into: nil)
        bookmarks.insert(.folder("Trip west", [try site("Ferry times", "https://tide.example/ferries")]), into: nil)
        bookmarks.insert(try site("Ordbok", "https://ord.example"), into: nil)
        bookmarks.insert(try site("Kart", "https://kart.example"), into: nil)
        return bookmarks
    }

    private func titles(_ bookmarks: Bookmarks) -> [String] { bookmarks.roots.map(\.title) }

    func testTheHalfUnderThePointerSaysWhichSide() {
        XCTAssertEqual(BookmarksBar.zone(at: 10, width: 80, isFolder: false), .before)
        XCTAssertEqual(BookmarksBar.zone(at: 41, width: 80, isFolder: false), .after)
        // A folder's middle takes it in; its ends are still beside it.
        XCTAssertEqual(BookmarksBar.zone(at: 10, width: 80, isFolder: true), .before)
        XCTAssertEqual(BookmarksBar.zone(at: 40, width: 80, isFolder: true), .into)
        XCTAssertEqual(BookmarksBar.zone(at: 70, width: 80, isFolder: true), .after)
    }

    func testADropMovesItAlongTheBar() throws {
        let bookmarks = try made()
        let kart = try XCTUnwrap(bookmarks.roots.last)
        let docs = try XCTUnwrap(bookmarks.roots.first)
        // Kart to before the first.
        BookmarksBar.land(kart.id, on: docs, at: 0, .before, in: bookmarks)
        XCTAssertEqual(titles(bookmarks), ["Kart", "Fjell docs", "Trip west", "Ordbok"])
        // Kart back to after Ordbok, the last: counted as the bar read before.
        let ordbok = try XCTUnwrap(bookmarks.roots.last)
        BookmarksBar.land(kart.id, on: ordbok, at: 3, .after, in: bookmarks)
        XCTAssertEqual(titles(bookmarks), ["Fjell docs", "Trip west", "Ordbok", "Kart"])
        // Fjell docs after Trip west, its neighbour: one place on.
        let trip = bookmarks.roots[1]
        BookmarksBar.land(docs.id, on: trip, at: 1, .after, in: bookmarks)
        XCTAssertEqual(titles(bookmarks), ["Trip west", "Fjell docs", "Ordbok", "Kart"])
    }

    func testADropOnAFolderPutsItIn() throws {
        let bookmarks = try made()
        let ordbok = bookmarks.roots[2]
        let trip = bookmarks.roots[1]
        BookmarksBar.land(ordbok.id, on: trip, at: 1, .into, in: bookmarks)
        XCTAssertEqual(titles(bookmarks), ["Fjell docs", "Trip west", "Kart"])
        XCTAssertEqual(bookmarks.roots[1].children?.map(\.title), ["Ferry times", "Ordbok"])
    }

    private func picture(_ bar: BookmarksBar, _ name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let width: CGFloat = 520, height = BookmarksBar.height
        let host = NSHostingView(rootView: bar.frame(width: width, height: height).background(Palette.ground))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(700))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        window.contentView = nil
        return rep
    }

    /// Pixels that differ between two pictures of the same size.
    private func differ(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: min(a.pixelsHigh, b.pixelsHigh), by: 1) {
            for x in stride(from: 0, to: min(a.pixelsWide, b.pixelsWide), by: 1) {
                guard let p = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.blueComponent - q.blueComponent) > 0.06 { count += 1 }
            }
        }
        return count
    }

    func testACarriedOneShowsWhereItWillGo() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let bookmarks = try made()
        let kart = bookmarks.roots[3], docs = bookmarks.roots[0], trip = bookmarks.roots[1]
        for dark in [false, true] {
            let resting = try await picture(BookmarksBar(browser: browser, bookmarks: bookmarks), "bar-drag-resting", dark: dark)
            let between = try await picture(
                BookmarksBar(browser: browser, bookmarks: bookmarks, carried: (kart.id, .init(id: docs.id, zone: .after))),
                "bar-drag-between", dark: dark)
            let into = try await picture(
                BookmarksBar(browser: browser, bookmarks: bookmarks, carried: (kart.id, .init(id: trip.id, zone: .into))),
                "bar-drag-into", dark: dark)
            XCTAssertGreaterThan(differ(resting, between), 40, "\(dark ? "dark" : "light"): the line and the faded one are drawn")
            XCTAssertGreaterThan(differ(resting, into), 40, "\(dark ? "dark" : "light"): the folder is washed")
        }
    }
}
