import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Lun's own pages — History, Downloads, Bookmarks, Passwords, Archived
/// Tabs, Extensions and Bring Things Over — drawn in a tab, light and dark,
/// in a borderless window far off every screen, with made-up things in
/// them and nothing of anyone's. LUN_PICTURES keeps the pictures.
@MainActor
final class PagesLookDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var files: [String] = []
    private var folders: [URL] = []
    private var added: [Keep] = []

    private let width: CGFloat = 960
    private let height: CGFloat = 560

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for keep in added { Shared.loot.forget(keep) }
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        for name in files { try? FileManager.default.removeItem(at: Store.file(name)) }
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        added.removeAll()
        windows.removeAll()
        browsers.removeAll()
        files.removeAll()
        folders.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func picture(_ view: some View, _ name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view
            .environment(\.asTab, true)
            .environment(\.locale, Locale(languageCode: .english, languageRegion: Locale.current.region))
            .frame(width: width, height: height)
            .background(Palette.ground))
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
        window.contentView = nil
        return rep
    }

    /// How many pixels in a band of the picture (points from the top) are
    /// not the ground's: something is drawn there.
    private func drawn(_ rep: NSBitmapImageRep, rows: Range<Int>) -> Int {
        let scale = rep.pixelsWide / max(1, Int(rep.size.width))
        guard let ground = rep.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB) else { return 0 }
        var count = 0
        for y in stride(from: rows.lowerBound * scale, to: min(rep.pixelsHigh, rows.upperBound * scale), by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(c.redComponent - ground.redComponent) > 0.03 { count += 1 }
            }
        }
        return count
    }

    private func browser() -> Browser {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        return browser
    }

    private func folder(_ name: String) throws -> URL {
        let folder = TestWorld.home.appendingPathComponent("\(name)-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder
    }

    /// Both looks of a page, each with something drawn under its title.
    private func both(_ name: String, _ view: () -> some View) async throws {
        for dark in [false, true] {
            let rep = try await picture(view(), name, dark: dark)
            XCTAssertGreaterThan(drawn(rep, rows: 100..<300), 500, "\(name) \(dark ? "dark" : "light"): the list is drawn")
        }
    }

    func testHistory() async throws {
        let browser = browser()
        for (title, address) in [("Deploying, Fjell docs", "https://docs.fjell.example/deploying"),
                                 ("Packing list", "https://ledger.example/d/packing"),
                                 ("koselig, adjective", "https://ord.example/koselig"),
                                 ("Where to eat in Ålesund", "https://atlas.example/alesund"),
                                 ("Bus 450, Bergen to Odda", "https://kart.example/routes/450")] {
            browser.history.record(try XCTUnwrap(URL(string: address)), title: title)
        }
        try await both("page-history") { HistoryPanel(browser: browser) }
    }

    func testDownloads() async throws {
        let browser = browser()
        let folder = try folder("pages-downloads")
        for (name, from, bytes, days) in [("hurtigruten-deck-plans.pdf", "kart.example", 4_800_000, 14.0),
                                          ("week-48.ics", "tide.example", 3_000, 1),
                                          ("waffle-iron-manual.pdf", "kettle.example", 1_200_000, 0.1),
                                          ("trip-budget-west-norway.csv", "ledger.example", 14_000, 0.02)] {
            let file = folder.appendingPathComponent(name)
            try Data(count: bytes).write(to: file)
            let keep = Keep(name: name, from: from, path: file.path, date: Date().addingTimeInterval(-days * 86_400))
            added.append(keep)
            browser.loot.add(keep)
        }
        try await both("page-downloads") { DownloadsPanel(browser: browser, loot: browser.loot) }
    }

    /// A download still coming in, as a line of the page: its progress a
    /// line under its name, as far along as the download is.
    func testDownloadComingInShowsHowFar() async throws {
        let entry = FetchEntry(name: "lofoten-at-midnight.mov", request: nil, webView: nil)
        let progress = Progress(totalUnitCount: 40_000_000)
        progress.completedUnitCount = 15_000_000
        entry.record(progress, trackFile: false)
        XCTAssertEqual(entry.fraction ?? 0, 0.375, accuracy: 0.001)
        let row = VStack(alignment: .leading, spacing: 2) {
            ListHeading("Coming in")
            DownloadsPanel.FetchRow(entry: entry, onPage: true, pause: {}, resume: {}, retry: {}, cancel: {})
        }
        .padding(.horizontal, 32)
        .padding(.top, 120)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        for dark in [false, true] {
            let rep = try await picture(row, "page-downloads-coming-in", dark: dark)
            XCTAssertGreaterThan(drawn(rep, rows: 120..<200), 500, "\(dark ? "dark" : "light"): the row is drawn")
        }
    }

    func testBookmarks() async throws {
        let browser = browser()
        let name = "pages-bookmarks-\(UUID()).json"
        files.append(name)
        let bookmarks = Bookmarks(file: name)
        func site(_ title: String, _ address: String) throws -> Bookmark { .site(title, try XCTUnwrap(URL(string: address))) }
        bookmarks.insert(.folder("Trip west", [try site("Ferry times", "https://tide.example/ferries"),
                                              try site("Bus 450", "https://kart.example/routes/450")]), into: nil)
        bookmarks.insert(.folder("Cooking", [try site("Waffles", "https://kettle.example/waffles")]), into: nil)
        bookmarks.insert(try site("Fjell docs", "https://docs.fjell.example"), into: nil)
        bookmarks.insert(try site("Ordbok", "https://ord.example"), into: nil)
        try await both("page-bookmarks") { BookmarksPanel(browser: browser, bookmarks: bookmarks) }
    }

    func testPasswords() async throws {
        let browser = browser()
        let made = [Kept(host: "atlas.example", user: "ingrid@vik.example"),
                    Kept(host: "kart.example", user: "ingrid@vik.example"),
                    Kept(host: "ledger.example", user: "ingrid.vik"),
                    Kept(host: "tide.example", user: "ingrid.vik")]
        try await both("page-passwords") { PasswordsPanel(browser: browser, made: made) }
    }

    /// Remove… asks on the page before anything leaves the keychain: the
    /// question under the account, with Cancel and Remove beside it.
    func testPasswordsRemoveAsksFirst() async throws {
        let browser = browser()
        let made = [Kept(host: "atlas.example", user: "ingrid@vik.example"), Kept(host: "kart.example", user: "")]
        XCTAssertEqual(PasswordsPanel.removing(made[0]), "Remove ingrid@vik.example's password for atlas.example?")
        XCTAssertEqual(PasswordsPanel.removing(made[1]), "Remove the password for kart.example?")
        for dark in [false, true] {
            let resting = try await picture(PasswordsPanel(browser: browser, made: made), "page-passwords-resting", dark: dark)
            let asking = try await picture(PasswordsPanel(browser: browser, made: made, asksToRemove: true), "page-passwords-remove", dark: dark)
            // The question's card, where Remove… alone was.
            XCTAssertGreaterThan(drawn(asking, rows: 220..<320), drawn(resting, rows: 220..<320) + 2_000,
                                 "\(dark ? "dark" : "light"): the question is drawn")
        }
    }

    func testArchive() async throws {
        let browser = browser()
        let name = "pages-archive-\(UUID()).json"
        files.append(name)
        let archive = Archive(file: name)
        for (index, page) in [("Deploying, Fjell docs", "docs.fjell.example/deploying"),
                              ("Packing list", "ledger.example/d/packing"),
                              ("koselig, adjective", "ord.example/koselig"),
                              ("Where to eat in Ålesund", "atlas.example/alesund")].enumerated() {
            archive.add(try XCTUnwrap(URL(string: "https://\(page.1)")), title: page.0,
                        at: Date().addingTimeInterval(-Double(index) * 20 * 3_600))
        }
        try await both("page-archive") { ArchivePanel(browser: browser, archive: archive) }
    }

    func testExtensions() async throws {
        let browser = browser()
        try await both("page-extensions") { ExtensionsPanel(browser: browser) }
    }

    func testImport() async throws {
        let browser = browser()
        // A made-up Chrome profile in the run's own world, where a test
        // run looks for other browsers (Chromium.base).
        let profile = Chromium.base.appendingPathComponent("Google/Chrome/Default", isDirectory: true)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        folders.append(Chromium.base.appendingPathComponent("Google", isDirectory: true))
        try Data(#"{"roots":{"bookmark_bar":{"children":[],"type":"folder","name":"Bar"}},"version":1}"#.utf8)
            .write(to: profile.appendingPathComponent("Bookmarks"))
        try await both("page-import") { ImportPanel(browser: browser) }
    }
}
