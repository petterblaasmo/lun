import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column folded away with the address above the page: the window's
/// buttons stay, at the start of that row, with back, forward and reload
/// after them (#1380). The whole window's view, in a titled window far off
/// every screen and clear; Tests/lights_in_row.py has the slide itself.
@MainActor
final class LightsInRowTests: XCTestCase {
    /// Left where it is put: AppKit brings a titled window back on screen.
    private final class FarWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?

    private static let corner = [[19, 24], [42, 24], [65, 24]]
    private static let row = [[19, 18], [42, 18], [65, 18]]

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        Motion.testReduceMotion = nil
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.window = nil; browser.closeAll() }
        windows = []
        browsers = []
        restore?()
        restore = nil
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testTheyStayInTheRowAndTakeTheirClicksThere() async throws {
        for privately in [false, true] {
            let (browser, window) = try await open(privately: privately)
            XCTAssertEqual(Bench.lights(of: window), Self.corner, "the column out: in its corner")
            browser.folded = true
            try await settle()
            let bar = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
            XCTAssertFalse(bar.isHidden, "they went with the column")
            XCTAssertEqual(Bench.lights(of: window), Self.row)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                let button = try XCTUnwrap(window.standardWindowButton(type))
                let middle = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
                XCTAssertTrue(hit(middle, in: window) === button, "\(type) is pressed where it is drawn")
            }
            // Title bar all round them: a press moves the window, and a
            // double-click does what a title bar's does (DragStrip).
            // (Not in the window's own corner, where its edges are pulled.)
            for x in [12, 37, 60, 83] as [CGFloat] {
                for down in [14, 18, 33] as [CGFloat] {
                    let under = hit(NSPoint(x: x, y: window.frame.height - down), in: window)
                    XCTAssertTrue(under is DragStrip.Strip, "\(x), \(down): \(String(describing: under))")
                }
            }
            // Back, forward and reload after them, as far as in the column.
            let back = hit(NSPoint(x: Metrics.sideInset + Metrics.sideLights + 13, y: window.frame.height - 18), in: window)
            XCTAssertFalse(back is DragStrip.Strip, "the first door starts where the column's would")
            XCTAssertFalse(back is NSButton)

            browser.folded = false
            try await settle()
            XCTAssertEqual(Bench.lights(of: window), Self.corner, "and back")
        }
    }

    /// Only where the row is: alone over a page they cover its own corner.
    func testWithoutTheRowTheyGoWithTheColumn() async throws {
        let (browser, window) = try await open()
        browser.folded = true
        try await settle()
        let bar = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
        XCTAssertFalse(bar.isHidden)
        browser.prefs.addressPlace = .side
        try await settle()
        XCTAssertTrue(bar.isHidden, "the address moved into the column")
        browser.prefs.addressPlace = .page
        try await settle()
        XCTAssertFalse(bar.isHidden, "and back above the page")
        XCTAssertEqual(Bench.lights(of: window), Self.row)
        browser.prefs.addressLine = false
        try await settle()
        XCTAssertTrue(bar.isHidden, "no address")
    }

    /// Reduce Motion, and the column fading rather than sliding under it:
    /// no slide to ride on, and the buttons are in the row all the same.
    func testUnderReduceMotion() async throws {
        for slides in [false, true] {
            let (browser, window) = try await open()
            browser.prefs.slidesColumn = slides
            Motion.testReduceMotion = true
            let bar = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
            browser.toggleFold()
            try await settle()
            XCTAssertTrue(browser.folded)
            XCTAssertFalse(bar.isHidden, "slides \(slides)")
            XCTAssertEqual(bar.alphaValue, 1)
            XCTAssertEqual(Bench.lights(of: window), Self.row, "slides \(slides)")
            browser.toggleFold()
            try await settle()
            XCTAssertFalse(bar.isHidden)
            XCTAssertEqual(Bench.lights(of: window), Self.corner, "slides \(slides)")
        }
    }

    /// And with the column on the right, whose corner the row can't have
    /// them in: they fade in at the other place, and are whole there.
    func testUnderReduceMotionFromTheOtherSide() async throws {
        let (browser, window) = try await open()
        browser.prefs.sidePosition = .right
        Motion.testReduceMotion = true
        try await settle()
        let bar = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
        let corner = Bench.lights(of: window)
        browser.toggleFold()
        try await settle()
        XCTAssertFalse(bar.isHidden)
        XCTAssertNil(bar.layer?.animation(forKey: "fold"))
        XCTAssertEqual(Bench.lights(of: window), Self.row)
        browser.toggleFold()
        try await settle()
        XCTAssertFalse(bar.isHidden)
        XCTAssertNil(bar.layer?.animation(forKey: "fold"))
        XCTAssertEqual(Bench.lights(of: window), corner)
    }

    /// With no row to stay in they fade with the column, in their place,
    /// and are gone when it is.
    func testUnderReduceMotionTheyFadeWithTheColumn() async throws {
        let (browser, window) = try await open()
        browser.prefs.addressPlace = .side
        Motion.testReduceMotion = true
        try await settle()
        let bar = try XCTUnwrap(window.standardWindowButton(.closeButton)?.superview)
        browser.toggleFold()
        XCTAssertFalse(bar.isHidden, "still there: the column hasn't begun to go")
        var fade: CABasicAnimation?
        for _ in 0..<200 where fade == nil {
            fade = bar.layer?.animation(forKey: "fold") as? CABasicAnimation
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(fade?.keyPath, "opacity")
        XCTAssertEqual(fade?.duration, Motion.fade)
        try await settle()
        XCTAssertTrue(bar.isHidden)
        browser.toggleFold()
        try await settle()
        XCTAssertFalse(bar.isHidden)
        XCTAssertNil(bar.layer?.animation(forKey: "fold"))
        XCTAssertEqual(Bench.lights(of: window), Self.corner)
    }

    /// A window handed from one profile's browser to another's, whose column
    /// is out: the buttons are in its corner, not where the row had them.
    func testAWindowTradedToAnotherBrowserHasThemInItsCorner() async throws {
        let (first, window) = try await open()
        first.folded = true
        try await settle()
        XCTAssertEqual(Bench.lights(of: window), Self.row)
        let second = Browser(record: WindowRecord())
        browsers.append(second)
        second.folded = false
        second.welcoming = false
        first.window = nil
        second.window = window
        window.contentView = NSHostingView(rootView: ContentView(browser: second))
        try await settle()
        XCTAssertEqual(Bench.lights(of: window), Self.corner)
        XCTAssertEqual(window.standardWindowButton(.closeButton)?.superview?.isHidden, false)
    }

    func testWhoHasTheButtons() {
        _ = NSApplication.shared
        keepPrefs()
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let prefs = browser.prefs
        (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.sidePosition) = (true, true, .page, .left)
        XCTAssertFalse(browser.lightsInRow, "the column is out")
        browser.folded = true
        XCTAssertTrue(browser.lightsInRow)
        browser.peeking = true
        XCTAssertFalse(browser.lightsInRow, "the column out over the row's start has them")
        XCTAssertTrue(browser.rowKeepsLights, "which keeps their room, so nothing in it moves")
        prefs.sidePosition = .right
        XCTAssertTrue(browser.lightsInRow, "from the right it is clear of them")
        browser.peeking = false
        browser.fullScreen = true
        XCTAssertFalse(browser.lightsInRow, "full screen: macOS's")
        browser.fullScreen = false
        prefs.defaultSidebar = false
        XCTAssertFalse(browser.lightsInRow, "tabs across the top")
    }

    /// The edge that brings the column out leaves their corner alone: going
    /// for the red one, the column came out over it.
    func testTheEdgeLeavesTheirCornerAlone() {
        XCTAssertTrue(Fold.besideLights(0))
        XCTAssertTrue(Fold.besideLights(Toolbar.height - 1))
        XCTAssertFalse(Fold.besideLights(Toolbar.height))
    }

    // MARK: - harness

    private func keepPrefs() {
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.sidePosition, prefs.sideIcons,
                   prefs.foldsToIcons, prefs.slidesColumn, prefs.glass, prefs.cards, prefs.sideHides)
        restore = restore ?? {
            (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.sidePosition, prefs.sideIcons,
             prefs.foldsToIcons, prefs.slidesColumn, prefs.glass, prefs.cards, prefs.sideHides) = was
        }
    }

    private func open(privately: Bool = false) async throws -> (Browser, NSWindow) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        keepPrefs()
        let browser = Browser(record: WindowRecord(), privately: privately)
        browsers.append(browser)
        let prefs = browser.prefs
        (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.sidePosition, prefs.sideIcons,
         prefs.foldsToIcons, prefs.slidesColumn, prefs.glass, prefs.cards, prefs.sideHides)
            = (true, true, .page, .left, false, false, false, false, true, false)
        browser.folded = false
        browser.welcoming = false
        browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "one")
        let window = FarWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 560),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        windows.append(window)
        window.orderBack(nil)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        try await settle()
        return (browser, window)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(700))
    }

    private func hit(_ point: NSPoint, in window: NSWindow) -> NSView? {
        guard let frame = window.contentView?.superview else { return nil }
        return frame.hitTest(frame.convert(point, from: nil))
    }
}
