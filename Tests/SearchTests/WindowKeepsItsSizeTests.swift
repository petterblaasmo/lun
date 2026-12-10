import AppKit
import XCTest
@testable import Search

/// A window's content view no longer hears the end of its layout passes
/// (NSWindow.keepSizeFromContent), where SwiftUI set the window's frame:
/// resized while its content animated, it went round past AppKit's limit and
/// the app quit. SwiftUI listens only in an app of its own, which a test
/// isn't, so views that listen stand in for its. Nothing reaches the screen.
@MainActor
final class WindowKeepsItsSizeTests: XCTestCase {
    override class func setUp() { TestWorld.enter(); super.setUp() }

    private final class Listening: NSView {
        private(set) var heard = 0

        func listen(to window: NSWindow) {
            NotificationCenter.default.addObserver(self, selector: #selector(passed), name: NSWindow.didLayout, object: window)
        }

        @objc private func passed() { heard += 1 }
    }

    func testOnlyTheContentViewStopsHearingLayoutPasses() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let content = Listening(), inside = Listening()
        content.addSubview(inside)
        window.contentView = content
        content.listen(to: window)
        inside.listen(to: window)
        NotificationCenter.default.post(name: NSWindow.didLayout, object: window)
        XCTAssertEqual([content.heard, inside.heard], [1, 1])
        window.keepSizeFromContent()
        NotificationCenter.default.post(name: NSWindow.didLayout, object: window)
        XCTAssertEqual([content.heard, inside.heard], [1, 2])
    }
}
