import AppKit
import SwiftUI
import XCTest
@testable import Search

/// ⌘K's Search Tabs lists every other open tab, and every one that answers
/// to what is typed (#533): it stopped at six, and at three once typing
/// began, so a tab past them could not be reached from it at all. A long
/// list scrolls inside the card, which keeps the height it had. LUN_PICTURES
/// keeps the pictures, light and dark.
@MainActor
final class SearchTabsEveryTabTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!
    private var hides = false

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        hides = browser.prefs.fieldHidesPage
        browser.prefs.fieldHidesPage = false
    }

    override func tearDown() async throws {
        browser.editing = false
        browser.prefs.fieldHidesPage = hides
        browser.closeAll()
        browser = nil
    }

    func testTheEmptyFieldOffersEveryOtherTab() throws {
        try open(12)
        browser.summon()
        XCTAssertEqual(browser.offers.count, 11, "every tab but the one ⌘K is pressed over")
        XCTAssertFalse(browser.offers.contains { $0.tab == browser.activeID })
        XCTAssertEqual(browser.picked, 0)
    }

    func testTypingOffersEveryTabThatAnswers() throws {
        try open(8)
        browser.summon()
        browser.typed = "article"
        // Seven tabs answer; the last row opens the words in a new tab.
        XCTAssertEqual(browser.offers.filter { $0.tab != nil }.count, 7)
    }

    func testCommandKHeldWalksPastTheSixth() throws {
        try open(10)
        browser.summon()
        for _ in 0..<8 { browser.stepSummon() }
        XCTAssertEqual(browser.picked, 8, "the ninth tab in the list")
    }

    /// A pair's empty page keeps its three open tabs above the places to
    /// load: only ⌘K lists them all.
    func testAPairsEmptyPageStillOffersThree() throws {
        try open(8)
        XCTAssertEqual(Array(browser.openPages(matching: "article").prefix(3)).count, 3)
        XCTAssertEqual(browser.openPages(matching: "article").count, 7)
    }

    func testALongListKeepsTheCardItsHeight() throws {
        try open(20)
        browser.summon()
        let size = CGSize(width: 900, height: 900)
        for dark in [false, true] {
            let rep = try picture(dark: dark, size: size, name: "search-tabs-twenty")
            guard !dark else { continue }
            // The card's white, at its left edge inside the padding, ends
            // where eight rows and the field end.
            let x = (size.width - Omnibox.width(in: size)) / 2 + 4
            let top = Omnibox.top(in: size)
            var bottom = top + 30
            while bottom < size.height - 1, grey(rep, x, bottom + 1) >= 253 { bottom += 1 }
            XCTAssertGreaterThan(bottom - top, 300, "the list is there")
            XCTAssertLessThan(bottom - top, 520, "and scrolls, rather than running down the window")
        }
    }

    // MARK: -

    /// `count` tabs at pages named "article", and one other in front.
    private func open(_ count: Int) throws {
        for index in 0..<count {
            browser.newTab()
            let tab = try XCTUnwrap(browser.active)
            let name = index == count - 1 ? "front" : "article"
            tab.restore(url: try XCTUnwrap(URL(string: "https://site\(index).example/\(name)")),
                        title: index == count - 1 ? "Front page" : "Article \(index + 1)")
        }
    }

    /// The field over a white page, drawn off every screen.
    private func picture(dark: Bool, size: CGSize, name: String) throws -> NSBitmapImageRep {
        let view = ZStack {
            Color.white
            Omnibox(browser: browser, over: true, high: true)
        }.frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// 0…255 at a point from the picture's top left.
    private func grey(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        let white = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)?.redComponent ?? -1
        return (white * 255).rounded()
    }
}
