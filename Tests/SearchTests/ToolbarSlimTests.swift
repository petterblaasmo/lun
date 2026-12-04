import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The address above the page with the tabs down a side is a line, not a
/// toolbar (#396): the 28-point address and a little air, its doors and
/// text on the row's middle, the hairline at its foot. A press on the
/// address is a click, carried off it moves the window (DragOrClick).
/// LUN_PICTURES keeps the pictures.
@MainActor
final class ToolbarSlimTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser?
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override func tearDown() async throws {
        for window in windows {
            window.contentView = nil
            window.close()
        }
        windows = []
        browser?.closeAll()
        browser = nil
        restore?()
        restore = nil
        try await super.tearDown()
    }

    func testTheRowIsTheAddressAndALittleAir() {
        let prefs = Shared.prefs
        let before = prefs.defaultSidebar
        defer { prefs.defaultSidebar = before }
        prefs.defaultSidebar = true
        XCTAssertEqual(Toolbar.height, 36)
        XCTAssertEqual((Toolbar.height - 28) / 2, 4, "four points above and below the address")
        XCTAssertLessThan(Toolbar.height, Shared.prefs.defaultLayout.strip, "slimmer than the column's top row")
        XCTAssertLessThanOrEqual(Toolbar.inCard, Toolbar.height, "in the card it was slim already")
    }

    func testTheDoorsAndTheAddressAreOnTheRowsMiddle() throws {
        for dark in [false, true] {
            let rep = try picture(dark: dark)
            let look = dark ? "dark" : "light"
            let scale = CGFloat(rep.pixelsHigh) / rep.size.height
            let row = Int(Toolbar.height * scale)
            // Back, forward and reload, then the address after them.
            let doors = try XCTUnwrap(ink(rep, x: 10...92, rows: 0..<row), "\(look): the doors are drawn")
            let address = try XCTUnwrap(ink(rep, x: 112...300, rows: 0..<row), "\(look): the address is drawn")
            let middle = CGFloat(row) / 2
            XCTAssertEqual(CGFloat(doors.lowerBound + doors.upperBound) / 2, middle, accuracy: 1.5 * scale,
                           "\(look): the doors are on the row's middle")
            XCTAssertEqual(CGFloat(address.lowerBound + address.upperBound) / 2, middle, accuracy: 2 * scale,
                           "\(look): the address is on the row's middle")
            XCTAssertGreaterThan(doors.lowerBound, 0, "\(look): nothing cut off at the top")
            let ground = try XCTUnwrap(rep.colorAt(x: 3, y: Int(2 * scale)))
            let foot = try XCTUnwrap(rep.colorAt(x: 3, y: row - 1))
            XCTAssertGreaterThan(distance(ground, foot), 0.01, "\(look): the hairline along the row's foot")
        }
    }

    /// Clicked, the address's card and its ring stay inside the window's
    /// top and lie over the page under the row, not cut off by it.
    func testTheRingIsNotCutOff() throws {
        for dark in [false, true] {
            let rep = try picture(dark: dark, editing: true)
            let look = dark ? "dark" : "light"
            let scale = CGFloat(rep.pixelsHigh) / rep.size.height
            // Over 0.6 from the ground, the ring itself: the card's shadow
            // lies fainter above it.
            let ring = try XCTUnwrap(ink(rep, x: 500...504, rows: 0..<rep.pixelsHigh, over: 0.6), "\(look): the ring is drawn")
            XCTAssertGreaterThan(ring.lowerBound, 0, "\(look): clear of the window's top")
            // With no space colour the ring is the ground's soft ink
            // (Palette.accent): pale grey in the dark, too near the white
            // page to tell by this much. It lies where the light one does.
            guard !dark else { continue }
            XCTAssertGreaterThan(CGFloat(ring.upperBound), Toolbar.height * scale, "\(look): out over the page")
        }
    }

    /// A press let go where it went down is a click, a shaky one too.
    func testAPressLetGoInPlaceIsAClick() throws {
        let (window, grip, clicks) = gripped()
        grip.mouseDown(with: try event(.leftMouseDown, at: NSPoint(x: 100, y: 14), in: window))
        grip.mouseDragged(with: try event(.leftMouseDragged, at: NSPoint(x: 102, y: 15), in: window))
        grip.mouseUp(with: try event(.leftMouseUp, at: NSPoint(x: 102, y: 15), in: window))
        XCTAssertEqual(clicks(), 1, "the address is edited")
        XCTAssertEqual(window.drags, 0, "the window stays put")
    }

    /// Carried off, the press moves the window and edits nothing.
    func testAPressCarriedOffMovesTheWindow() throws {
        let (window, grip, clicks) = gripped()
        window.isMovable = false
        grip.mouseDown(with: try event(.leftMouseDown, at: NSPoint(x: 100, y: 14), in: window))
        grip.mouseDragged(with: try event(.leftMouseDragged, at: NSPoint(x: 120, y: 14), in: window))
        grip.mouseDragged(with: try event(.leftMouseDragged, at: NSPoint(x: 140, y: 14), in: window))
        grip.mouseUp(with: try event(.leftMouseUp, at: NSPoint(x: 140, y: 14), in: window))
        XCTAssertEqual(window.drags, 1, "one drag of the window, handed the press")
        XCTAssertEqual(window.movableWhileDragged, true, "movable for the drag")
        XCTAssertEqual(clicks(), 0, "the address isn't edited")
        // The next press starts afresh.
        grip.mouseDown(with: try event(.leftMouseDown, at: NSPoint(x: 100, y: 14), in: window))
        grip.mouseUp(with: try event(.leftMouseUp, at: NSPoint(x: 100, y: 14), in: window))
        XCTAssertEqual(clicks(), 1)
    }

    func testOnlyALeftPressIsTheGrips() throws {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 10, height: 10),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let at = NSPoint(x: 5, y: 5)
        XCTAssertTrue(DragOrClick.takes(try event(.leftMouseDown, at: at, in: window)))
        XCTAssertFalse(DragOrClick.takes(try event(.leftMouseDown, at: at, flags: .control, in: window)), "⌃-click: its menu")
        XCTAssertFalse(DragOrClick.takes(try event(.rightMouseDown, at: at, in: window)), "its menu")
        XCTAssertFalse(DragOrClick.takes(try event(.mouseMoved, at: at, in: window)), "the line's hover")
        XCTAssertFalse(DragOrClick.takes(nil))
    }

    // MARK: - harness

    private final class DragWindow: NSWindow {
        var drags = 0
        var movableWhileDragged: Bool?

        override func performDrag(with event: NSEvent) {
            drags += 1
            movableWhileDragged = isMovable
        }
    }

    private func gripped() -> (DragWindow, DragOrClick.Grip, () -> Int) {
        let window = DragWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 28),
                                styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let grip = DragOrClick.Grip(frame: NSRect(x: 0, y: 0, width: 400, height: 28))
        window.contentView?.addSubview(grip)
        var count = 0
        grip.act = { count += 1 }
        return (window, grip, { count })
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint, flags: NSEvent.ModifierFlags = [],
                       in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                         clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }

    /// The rows (from the top, in pixels) where something other than the
    /// row's ground is drawn between the columns `x` (in points), `over`
    /// this far from it.
    private func ink(_ rep: NSBitmapImageRep, x: ClosedRange<CGFloat>, rows: Range<Int>,
                     over: CGFloat = 0.25) -> ClosedRange<Int>? {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        var first: Int?
        var last: Int?
        for y in rows {
            guard let ground = rep.colorAt(x: Int(3 * scale), y: y) else { continue }
            let inked = stride(from: Int(x.lowerBound * scale), through: Int(x.upperBound * scale), by: 1).contains { px in
                rep.colorAt(x: px, y: y).map { distance($0, ground) > over } ?? false
            }
            if inked {
                first = first ?? y
                last = y
            }
        }
        guard let first, let last else { return nil }
        return first...last
    }

    private func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
            + abs(a.blueComponent - b.blueComponent) + abs(a.alphaComponent - b.alphaComponent)
    }

    /// The row edge to edge over the top of a white page, as with the
    /// column folded away.
    private func picture(dark: Bool, editing: Bool = false) throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.glass)
        restore = { (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.glass) = before }
        browser?.closeAll()
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.welcoming = false
        prefs.defaultSidebar = true
        prefs.addressLine = true
        prefs.addressPlace = .page
        prefs.glass = false
        let tab = try XCTUnwrap(browser.active ?? browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://en.wikipedia.org/wiki/Typography")), title: "Typography")
        let size = NSSize(width: 720, height: Toolbar.height + 40)
        if editing {
            browser.edit()
            browser.inlineEdit = true
        }
        // Over the page, as the window lays it (ContentView, zIndex 2).
        let host = NSHostingView(rootView: ZStack(alignment: .top) {
            Color.white.padding(.top, Toolbar.height)
            Toolbar(browser: browser, prefs: prefs)
        }
        .frame(width: size.width, height: size.height)
        .background(Palette.frame))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        windows.append(window)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("address-row\(editing ? "-editing" : "")-\(dark ? "dark" : "light").png"))
        }
        return rep
    }
}
