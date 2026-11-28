import AppKit
import XCTest
@testable import Search

/// SwiftUI's window closed while another stays open (Browsers.retire): the
/// browser the scene is given for next time is a new window's, and the
/// session files are the window's that stayed. Made before that window had
/// taken the files, it took them itself, came up with the closed window's
/// tabs, and wrote them back over the open window's whenever it saved: a
/// quit from another space lost that space's tabs for the closed window's.
@MainActor
final class SceneWindowClosedTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    private func window() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func open(_ name: String, in browser: Browser) {
        if browser.tabs.last?.isBlank == false { browser.newTab() }
        browser.tabs.last?.restore(url: URL(string: "https://\(name).example/")!, title: name)
    }

    /// A window's row as it is saved: in the session files, or in its own
    /// record when another window has those.
    private func saved(_ browser: Browser) -> [String] {
        let row = browser.usesFiles ? Session.read(space: browser.spaceID) : browser.allRows()[browser.spaceID.uuidString]
        return row?.tabs.map(\.title) ?? []
    }

    func testTheScenesNextBrowserLeavesTheFilesToTheWindowThatStayed() throws {
        let scene = SceneSlot.shared.browser
        Browsers.register(scene)
        let space = scene.spaceID
        let before = Session.read(space: space)
        let sceneWindow = window()
        scene.window = sceneWindow
        let other = Browser(record: WindowRecord(space: space))
        let otherWindow = window()
        other.window = otherWindow
        Browsers.register(other)
        defer {
            if Browsers.all.contains(where: { $0 === scene }) { Browsers.discard(scene) }
            Browsers.discard(other)
            scene.window = nil
            other.window = nil
            Session.write(now: true, space: space, before)
        }
        XCTAssertTrue(scene.usesFiles, "SwiftUI's window is the oldest: its rows are the session files")
        XCTAssertEqual(other.spaceID, space)
        open("closed", in: scene)
        open("kept", in: other)
        scene.flushSession()
        XCTAssertEqual(Session.read(space: space).tabs.map(\.title), ["closed"])

        Browsers.closing(sceneWindow)

        let next = SceneSlot.shared.browser
        XCTAssertFalse(next === scene, "the scene comes back with a fresh browser")
        XCTAssertFalse(Browsers.all.contains { $0 === scene })
        XCTAssertFalse(next.usesFiles, "the files are the window's that stayed, not the scene's next browser's")
        XCTAssertFalse(next.tabs.contains { $0.title == "closed" }, "a new window, without the closed window's tabs")
        XCTAssertEqual(saved(other), ["kept"])

        // Another window changes the space's pins: every browser follows and
        // saves its row, the scene's too, though it has no window.
        NotificationCenter.default.post(name: Pins.changed, object: other, userInfo: ["space": space])
        Disk.drain()
        XCTAssertFalse(Session.read(space: space).tabs.contains { $0.title == "closed" },
                       "the closed window's tabs are not written back")
        XCTAssertEqual(saved(other), ["kept"], "the window that stayed keeps its row")
    }
}
