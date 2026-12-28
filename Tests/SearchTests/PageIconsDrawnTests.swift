import AppKit
import SwiftUI
import XCTest
@testable import Search

/// History, Downloads, Bookmarks and Archived Tabs drawn as pages, each
/// listing sites whose icons were never kept: only one of them was open in a
/// tab. Their icons are coloured letter tiles made here, handed over by a
/// fetcher of the test's own, never the network. In a borderless window far
/// off every screen; LUN_PICTURES keeps the pictures.
@MainActor
final class PageIconsDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var files: [URL] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        for file in files { try? FileManager.default.removeItem(at: file) }
        windows.removeAll()
        browsers.removeAll()
        files.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// Made-up sites, each with its own colour.
    static let sites: [(host: String, title: String, letter: String, colour: NSColor)] = [
        ("docs.fjell.example", "Deploying, Fjell docs", "F", .systemIndigo),
        ("ledger.example", "Packing list", "L", .systemGreen),
        ("ord.example", "koselig, adjective", "O", .systemOrange),
        ("atlas.example", "Where to eat in Ålesund", "A", .systemRed),
        ("kart.example", "Bus 450, Bergen to Odda", "K", .systemTeal),
        ("vaer.example", "Weather for Bergen", "V", .systemBlue),
        ("bokhylle.example", "Reading list", "B", .systemPurple),
    ]

    /// A site's icon as a site would send it: a 64-pixel PNG, its letter on
    /// its colour.
    static func tile(_ letter: String, _ colour: NSColor) -> Data {
        let side = 64
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let box = NSRect(x: 0, y: 0, width: side, height: side)
        colour.usingColorSpace(.deviceRGB)!.setFill()
        NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14).fill()
        let words = NSAttributedString(string: letter, attributes: [
            .font: NSFont.systemFont(ofSize: 40, weight: .bold),
            .foregroundColor: NSColor.white,
        ])
        let size = words.size()
        words.draw(at: NSPoint(x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])!
    }

    private func picture(_ view: some View, name: String, dark: Bool) async throws {
        let host = NSHostingView(rootView: view.environment(\.asTab, true)
            .environment(\.siteIconAsking, SiteIconAsking(route: nil)).frame(width: 900, height: 600).background(Palette.ground))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(900))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        window.contentView = nil
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    /// The sites the page listed now wear their own icons.
    private func worn(_ hosts: [String], file: StaticString = #filePath, line: UInt = #line) {
        for host in hosts {
            XCTAssertNotNil(Favicons.shared.cached(host), "\(host)'s icon", file: file, line: line)
        }
    }

    /// One site's icon kept, as an open tab would have left it.
    private func world() async throws -> Browser {
        _ = NSApplication.shared
        Favicons.shared.forgetAll()
        let tiles = Dictionary(uniqueKeysWithValues: Self.sites.map { ($0.host, Self.tile($0.letter, $0.colour)) })
        await Favicons.shared.adopt(try XCTUnwrap(tiles["docs.fjell.example"]), for: "docs.fjell.example")
        // The rest come from the sites, as rows come on screen.
        SiteIcons.shared.forget()
        SiteIcons.shared.fetcher = { root, _ in tiles[root.host() ?? ""] }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        return browser
    }

    func testHistory() async throws {
        let browser = try await world()
        browser.history.forget()
        let now = Date()
        for (index, site) in Self.sites.enumerated() {
            browser.history.take(try XCTUnwrap(URL(string: "https://\(site.host)/\(index)")), title: site.title,
                                 count: 1 + index % 3, last: now.addingTimeInterval(-Double(index) * 1_800))
        }
        for dark in [false, true] {
            try await picture(HistoryPanel(browser: browser), name: "history", dark: dark)
        }
        worn(Self.sites.map(\.host))
    }

    func testDownloads() async throws {
        let browser = try await world()
        let loot = browser.loot
        loot.forgetAll()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("page-icons-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        files.append(folder)
        let now = Date()
        let made: [(name: String, from: String, there: Bool)] = [
            ("Fjell-2.4.dmg", "docs.fjell.example", true),
            ("packing-list.pdf", "ledger.example", true),
            ("ord-export.csv", "ord.example", true),
            ("alesund-route.pages", "atlas.example", true),
            ("route-450.zip", "kart.example", true),
            ("forecast.json", "vaer.example", false),
        ]
        for (index, file) in made.enumerated().reversed() {
            let path = folder.appendingPathComponent(file.name)
            if file.there { try Data(repeating: 1, count: 1_000 * (index + 1)).write(to: path) }
            loot.add(Keep(name: file.name, from: file.from, path: path.path, date: now.addingTimeInterval(-Double(index) * 600),
                          address: "https://\(file.from)/files/\(file.name)"))
        }
        defer { loot.forgetAll() }
        for dark in [false, true] {
            try await picture(DownloadsPanel(browser: browser, loot: loot), name: "downloads", dark: dark)
        }
        worn(made.map(\.from))
    }

    func testBookmarks() async throws {
        let browser = try await world()
        let before = browser.bookmarks.roots
        defer { browser.bookmarks.adopt(before) }
        browser.bookmarks.adopt(Self.sites.map { .site($0.title, URL(string: "https://\($0.host)/")!) })
        for dark in [false, true] {
            try await picture(BookmarksPanel(browser: browser, bookmarks: browser.bookmarks), name: "bookmarks", dark: dark)
        }
        worn(Self.sites.prefix(5).map(\.host))
    }

    func testArchivedTabs() async throws {
        let browser = try await world()
        let name = "page-icons-archive-\(UUID().uuidString).json"
        files.append(Store.file(name))
        let archive = Archive(file: name)
        let today = Calendar.current.startOfDay(for: Date())
        for (index, site) in Self.sites.prefix(6).enumerated() {
            archive.add(try XCTUnwrap(URL(string: "https://\(site.host)/\(index)")), title: site.title,
                        at: today.addingTimeInterval(-3_600 * Double(index + 1)))
        }
        for dark in [false, true] {
            try await picture(ArchivePanel(browser: browser, archive: archive), name: "archived", dark: dark)
        }
        worn(Self.sites.prefix(6).map(\.host))
    }
}
