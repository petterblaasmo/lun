import AppKit
import WebKit
import XCTest
@testable import Search

/// A page sized while it is seen scaled, as a peek is while it grows in,
/// has the view WebKit draws in put exactly on its bounds (see
/// PageView.setFrameSize). Seen at its own size, AppKit's rounding stays.
/// Tests/peek_crisp.py checks the same in the app, on WebKit's own layers.
@MainActor
final class PeekCrispTests: XCTestCase {
    /// A page in a window, inside a view drawn at `seen` of its size, with
    /// a stand-in for WebKit's view that fills the page give or take `off`.
    private func page(seen: CGFloat, off: CGFloat) -> (PageView, NSView, NSWindow) {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 800),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800))
        holder.setBoundsSize(NSSize(width: 1000 / seen, height: 800 / seen))
        window.contentView = holder
        let web = PageView(frame: NSRect(x: 0, y: 0, width: 838, height: 682), configuration: WKWebViewConfiguration())
        holder.addSubview(web)
        let inner = NSView(frame: web.bounds.insetBy(dx: off, dy: off).offsetBy(dx: off / 3, dy: -off / 2))
        inner.autoresizingMask = [.width, .height]
        web.addSubview(inner)
        return (web, inner, window)
    }

    func testSizedWhileSeenScaledWebKitsViewFillsThePage() {
        let (web, inner, window) = page(seen: 0.97, off: 0.36)
        defer { window.close() }
        XCTAssertNotEqual(inner.frame, web.bounds)
        web.setFrameSize(NSSize(width: 839, height: 683))
        XCTAssertEqual(inner.frame, web.bounds)
    }

    func testSeenAtItsOwnSizeAppKitsRoundingStays() {
        let (web, inner, window) = page(seen: 1, off: 0.25)
        defer { window.close() }
        web.setFrameSize(NSSize(width: 839, height: 683))
        XCTAssertNotEqual(inner.frame, web.bounds, "a Split View side half a point wide keeps AppKit's whole pixels")
        // A pixel is half a point on a Retina screen, a whole one at 1x (CI).
        XCTAssertEqual(inner.frame.width, web.bounds.width - 1 / window.backingScaleFactor, accuracy: 0.001)
    }

    func testAViewNotMeantToFillThePageIsLeftAlone() {
        let (web, inner, window) = page(seen: 0.97, off: 6)
        defer { window.close() }
        web.setFrameSize(NSSize(width: 839, height: 683))
        XCTAssertNotEqual(inner.frame, web.bounds)
    }
}
