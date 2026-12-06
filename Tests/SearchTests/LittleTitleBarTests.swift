import AppKit
import XCTest
@testable import Search

/// Little Lun's line along its top is its title bar: a double-click there
/// fills the screen and back, as on any window's. The page's view took the
/// clicks the title bar would have had, and a double-click did nothing
/// (#2104). Its window is made without being shown (`front: false`).
@MainActor
final class LittleTitleBarTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        for little in LittleWindow.all { little.close() }
    }

    /// What a press at `point` (the window's) lands on.
    private func hit(_ point: NSPoint, in window: NSWindow) -> NSView? {
        guard let frame = window.contentView?.superview else { return nil }
        return frame.hitTest(frame.convert(point, from: nil))
    }

    func testTheLineIsTitleBarAndItsButtonsAreNot() throws {
        let saved = Store.settings.object(forKey: "little.frame")
        defer { Store.settings.set(saved, forKey: "little.frame") }
        Store.settings.removeObject(forKey: "little.frame")
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        LittleWindow.show(try XCTUnwrap(URL(string: "about:blank")), for: browser, front: false)
        let little = try XCTUnwrap(LittleWindow.all.last)
        let window = try XCTUnwrap(NSApp.window(withWindowNumber: little.windowNumber))
        XCTAssertFalse(window.isVisible)
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))

        let size = try XCTUnwrap(window.contentView?.bounds.size)
        let line = size.height - LittleBar.height / 2
        // The site in its field, and the field's start: title bar, which
        // answers the double-click itself.
        for x in [size.width / 2, Metrics.sideLights + 20] {
            let view = hit(NSPoint(x: x, y: line), in: window)
            XCTAssertTrue(view is DragStrip.Strip, "x \(x): \(String(describing: view))")
        }
        // Open in, at the trailing end, is its own to press.
        XCTAssertFalse(hit(NSPoint(x: size.width - 40, y: line), in: window) is DragStrip.Strip)
        // Right of the site, two runs the strip leaves alone: Copy at the
        // field's end, then Open in.
        var runs = 0, inRun = false
        for x in stride(from: size.width / 2, to: size.width - 2, by: 2) {
            let own = !(hit(NSPoint(x: x, y: line), in: window) is DragStrip.Strip)
            if own, !inRun { runs += 1 }
            inRun = own
        }
        XCTAssertEqual(runs, 2, "Copy and Open in")
        // The page below the line is the page's.
        XCTAssertFalse(hit(NSPoint(x: size.width / 2, y: size.height / 2), in: window) is DragStrip.Strip)
    }
}
