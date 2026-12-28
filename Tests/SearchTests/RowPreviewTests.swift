import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A row's glance (#350): a pinned row and a loose row ask for the card a
/// pin's square gives, say where they are only while the pointer is on
/// them, and the card stands beside the row as it does beside a square.
/// Drawn in a borderless window far off every screen, never activated.
/// LUN_PICTURES, when set, keeps the pictures there as PNGs.
@MainActor
final class RowPreviewTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        PinPreview.hide()
        for window in windows { window.contentView = nil; window.close() }
        // Its pins unpinned: pins are the space's, and the next test's
        // window would open with them.
        for browser in browsers {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        restore?()
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testTheCardStandsBesideTheRow() {
        let screen = NSRect(x: 0, y: 0, width: 1600, height: 1000)
        let window = NSRect(x: 100, y: 100, width: 1200, height: 800)
        let size = NSSize(width: 260, height: 200)
        // The column on the left: the card on the page's side, its top in
        // line with the row's.
        let left = NSRect(x: 110, y: 700, width: 220, height: 32)
        let right = PinPreview.place(size, beside: left, in: window, visible: screen)
        XCTAssertEqual(right.x, left.maxX + Metrics.cardGap)
        XCTAssertEqual(right.y + size.height, left.maxY)
        // The column on the right: the card to its left.
        let onRight = NSRect(x: 1070, y: 700, width: 220, height: 32)
        let leftOf = PinPreview.place(size, beside: onRight, in: window, visible: screen)
        XCTAssertEqual(leftOf.x + size.width, onRight.minX - Metrics.cardGap)
        // A row low in the window: the card is kept on the screen.
        let low = NSRect(x: 110, y: 40, width: 220, height: 32)
        XCTAssertEqual(PinPreview.place(size, beside: low, in: window, visible: screen).y, screen.minY + 4)
    }

    func testRowsAskForTheCardAndSayWhereTheyAre() async throws {
        let (browser, pinned, loose) = makeBrowser()
        let window = makeWindow(browser, dark: false)
        try await settle()

        for tab in [pinned, loose] {
            XCTAssertNil(PinPreview.spot(for: tab.id, in: window), "\(tab.title): no place kept before the pointer comes")
            let hover = try XCTUnwrap(Bench.hoverRows[tab.id], "\(tab.title): drawn as a row")
            hover(true)
            try await settle()
            let spot = try XCTUnwrap(PinPreview.spot(for: tab.id, in: window), "\(tab.title): its place, under the pointer")
            XCTAssertGreaterThan(spot.width, 100, "\(tab.title): the row, not a square")
            XCTAssertLessThanOrEqual(spot.maxX, window.frame.width)
            // It asked as a square asks: here the window isn't in front, so
            // the card was refused for that and nothing else.
            try await Task.sleep(for: .milliseconds(Int(PinPreview.firstDelay * 1000) + 300))
            XCTAssertEqual(PinPreview.last["tab"] as? String, tab.id.uuidString, "\(tab.title): the row asked for its card")
            XCTAssertEqual(PinPreview.last["why"] as? String, "window not in front")
            XCTAssertFalse(PinPreview.isShown)
            hover(false)
            try await settle()
            XCTAssertNil(PinPreview.spot(for: tab.id, in: window), "\(tab.title): its place let go with the pointer")
        }
    }

    func testRefusedForTheTabInFrontAndOtherSpaces() {
        let (browser, _, loose) = makeBrowser()
        let prefs = browser.prefs
        prefs.pinPreviews = true
        browser.select(loose)
        XCTAssertEqual(PinPreview.refusal(loose, in: browser), "the tab in front")
        XCTAssertEqual(PinPreview.refusal(Search.Tab(), in: browser), "not in this space")
        prefs.pinPreviews = false
        XCTAssertEqual(PinPreview.refusal(loose, in: browser), "off")
    }

    /// Before: a row under the pointer and nothing more. After: the card
    /// beside it, where the panel puts it, over a page.
    func testPictures() async throws {
        let (browser, _, loose) = makeBrowser()
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            let window = makeWindow(browser, dark: dark)
            try await settle()
            let hover = try XCTUnwrap(Bench.hoverRows[loose.id])
            hover(true)
            try await settle()
            let column = try XCTUnwrap(capture(try XCTUnwrap(window.contentView)))
            let spot = try XCTUnwrap(PinPreview.spot(for: loose.id, in: window))
            let rowTop = window.frame.height - spot.maxY
            hover(false)
            window.contentView = nil
            window.close()
            windows.removeAll { $0 === window }

            let picture = try XCTUnwrap(capture(NSHostingView(rootView: Page(dark: dark)), dark: dark))
            let card = PinPreviewCard(tab: loose, unread: nil, picture: picture)
            let before = Scene(column: column, card: nil, rowTop: rowTop, rowEnd: spot.maxX)
            let after = Scene(column: column, card: card, rowTop: rowTop, rowEnd: spot.maxX)
            let shut = try XCTUnwrap(capture(NSHostingView(rootView: before), dark: dark, name: "row-preview-before-\(look)"))
            let open = try XCTUnwrap(capture(NSHostingView(rootView: after), dark: dark, name: "row-preview-after-\(look)"))
            XCTAssertEqual(shut.size, open.size)
        }
    }

    /// Two squares side by side show nothing of their split's name
    /// (TabSplit.name): the glance does, over the page's title.
    func testTheGlanceSaysTheSplitsName() {
        let tab = Search.Tab()
        func height(_ split: String?) -> CGFloat {
            NSHostingView(rootView: PinPreviewCard(tab: tab, unread: nil, picture: nil, split: split)).fittingSize.height
        }
        XCTAssertGreaterThan(height("Money"), height(nil) + 10)
    }

    // MARK: - making

    private func makeBrowser() -> (Browser, pinned: Search.Tab, loose: Search.Tab) {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.sideHides, prefs.sidePosition, prefs.glass, prefs.listsPins,
                   prefs.usesTabGroups, prefs.pinPreviews, prefs.sharesPins)
        restore = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.sideHides, prefs.sidePosition, prefs.glass, prefs.listsPins,
             prefs.usesTabGroups, prefs.pinPreviews, prefs.sharesPins) = was
        }
        prefs.tabsLayout = .left
        prefs.sideHides = false
        prefs.glass = false
        prefs.listsPins = true
        prefs.usesTabGroups = false
        prefs.pinPreviews = true
        prefs.sharesPins = false
        // Each test its own tabs, not the last window's session.
        Disk.drain()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: Store.folder.path)) ?? []
        where name.hasPrefix("session") && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: Store.folder.appendingPathComponent(name))
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        for (word, title) in [("journal", "Journal"), ("tides", "Tide tables"), ("notes", "Field notes from the coast")] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://example.com/\(word)")!, title: title)
        }
        let pinned = browser.tabs[0]
        browser.pin(pinned, listed: true)
        browser.select(browser.tabs[1])
        let loose = browser.tabs[2]
        return (browser, pinned, loose)
    }

    private func makeWindow(_ browser: Browser, dark: Bool) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: Metrics.side, height: 440),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: Column(browser: browser, prefs: browser.prefs))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        windows.append(window)
        return window
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    private func capture(_ view: NSView, dark: Bool? = nil, name: String? = nil) -> NSImage? {
        if let dark {
            view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            view.frame = NSRect(origin: .zero, size: view.fittingSize)
        }
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let name, let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - drawing

    private struct Column: View {
        let browser: Browser
        @ObservedObject var prefs: Preferences
        var body: some View {
            ZStack {
                Palette.ground
                SideBar(browser: browser, prefs: prefs, onDrag: { _ in })
            }
        }
    }

    /// A made-up page for the card's picture: a heading and lines of text.
    private struct Page: View {
        let dark: Bool
        var body: some View {
            VStack(alignment: .leading, spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(Palette.ink.opacity(0.8)).frame(width: 150, height: 14)
                ForEach(0..<7, id: \.self) { line in
                    RoundedRectangle(cornerRadius: 2).fill(Palette.muted.opacity(0.45))
                        .frame(width: line % 3 == 2 ? 140 : 220, height: 7)
                }
            }
            .padding(20)
            .frame(width: PinPreviewCard.width, height: PinPreviewCard.width * 0.62, alignment: .topLeading)
            .background(Palette.ground)
        }
    }

    /// The column, the page beside it, and the card where the panel stands.
    private struct Scene: View {
        let column: NSImage
        let card: PinPreviewCard?
        let rowTop: CGFloat
        let rowEnd: CGFloat
        var body: some View {
            HStack(spacing: 0) {
                Image(nsImage: column)
                Rectangle().fill(Palette.ink.opacity(0.06)).frame(width: 340)
            }
            .overlay(alignment: .topLeading) {
                if let card {
                    card.offset(x: rowEnd + Metrics.cardGap - PinPreviewCard.margin, y: rowTop - PinPreviewCard.margin)
                }
            }
            .background(Palette.ground)
        }
    }
}
