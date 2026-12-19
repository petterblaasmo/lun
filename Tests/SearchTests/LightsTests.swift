import AppKit
import XCTest
@testable import Search

/// The traffic lights stay where Lights puts them when one of them is moved
/// back while they are being placed. A window manager that sizes the window
/// the moment it opens (OmniWM, for one) left the zoom button where AppKit
/// lays it out, over the minimise button, until the window was resized: most
/// likely the move came inside Lights.place, was dropped there, and nothing
/// came after it. This moves the button from `moved`, which Lights calls at the end of
/// its pass, still inside it; should that call ever move out of the pass,
/// the move here no longer lands inside one and the test proves nothing,
/// which the check on `inPass` catches.
@MainActor
final class LightsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testButtonTakesClicksWhereItsInsetPutsIt() {
        let bar = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 52))
        bar.wantsLayer = true
        let button = NSButton(frame: NSRect(x: 19, y: 19, width: 14, height: 14))
        bar.addSubview(button)
        Fold.slide(bar, off: false, by: 200, inset: CGSize(width: 8, height: -8))
        XCTAssertTrue(bar.hitTest(NSPoint(x: 34, y: 18)) === button)
        Fold.reset(bar, hidden: false)
        XCTAssertTrue(bar.hitTest(NSPoint(x: 26, y: 26)) === button)
    }

    func testAButtonMovedWhilePlacingIsPutBack() {
        let window = NSWindow(
            contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        defer { window.close() }

        let appKits = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton]
            .compactMap { window.standardWindowButton($0)?.frame.origin }
        XCTAssertEqual(appKits.count, 3)

        var armed = false
        var inPass = false
        Lights.keep(window, centreX: { _ in Lights.centreX }) { [weak window] in
            guard armed, let zoom = window?.standardWindowButton(.zoomButton) else { return }
            armed = false
            inPass = true
            zoom.setFrameOrigin(appKits[2])
        }
        let placed = Bench.lights(of: window)
        XCTAssertEqual(placed.count, 3)
        XCTAssertNotEqual(window.standardWindowButton(.zoomButton)?.frame.origin, appKits[2],
                          "Lights moved the zoom button off AppKit's spot to begin with")

        armed = true
        Lights.refresh(window)
        XCTAssertTrue(inPass, "the zoom button was moved during the pass")

        let settled = expectation(description: "the next turn of the main loop")
        DispatchQueue.main.async { DispatchQueue.main.async { settled.fulfill() } }
        wait(for: [settled], timeout: 1)

        XCTAssertEqual(Bench.lights(of: window), placed, "the three are back where Lights put them")
    }

    /// A window kept again, as when the profiles trade windows in full
    /// screen: the lights follow the second keep's closures.
    func testKeepAgainRebindsTheWindow() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        Lights.keep(window, centreX: { _ in 100 }, moved: {})
        Lights.keep(window, centreX: { _ in 300 }, moved: {})
        Lights.refresh(window)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        XCTAssertEqual(close.frame.midX, 300, accuracy: 1, "the second keep's centre wins")
    }
}
