import AppKit
import XCTest
@testable import Search

/// windows.json while the app is still launching: the windows open written,
/// then last time's not yet brought back, each window once (see
/// Browsers.carried).
@MainActor
final class WindowCarryTests: XCTestCase {
    private func window(_ frame: String) -> WindowRecord {
        var record = WindowRecord()
        record.frame = frame
        return record
    }

    func testSavingDuringLaunchWritesEachWindowOnce() {
        // Last time: the first window, then three others not yet restored.
        let last = [window("old first"), window("a"), window("b"), window("c")]
        var file = last
        // Open before they come back: the first window, a new one, and one
        // of last time's, as they are now.
        var first = window("first 0")
        var opened = window("new 0")
        var a = last[1]
        a.frame = "a now 0"
        for save in 1...6 {
            first.frame = "first \(save)"
            opened.frame = "new \(save)"
            a.frame = "a now \(save)"
            file = Browsers.carried([first, opened, a], over: file)
            let ids = file.map(\.id)
            XCTAssertEqual(ids.count, Set(ids).count, "save \(save) wrote a window twice")
            XCTAssertEqual(ids, [first.id, opened.id, a.id, last[2].id, last[3].id],
                           "save \(save): the open windows, then the ones not yet back, none lost")
            XCTAssertEqual(file[1].frame, "new \(save)")
            XCTAssertEqual(file[2].frame, "a now \(save)", "the open window's state wins over the stored one")
        }
    }

    func testFileAlreadyDoubledUpIsWrittenOnce() {
        let b = window("b"), c = window("c")
        let doubled = [window("old first"), b, c, b, c, b, c]
        let first = window("first")
        XCTAssertEqual(Browsers.carried([first], over: doubled).map(\.id), [first.id, b.id, c.id])
    }

    func testNothingStoredWritesTheOpenWindows() {
        let first = window("first"), other = window("other")
        XCTAssertEqual(Browsers.carried([first, other], over: []).map(\.id), [first.id, other.id])
    }

    /// AppKit's own windows (macOS 26's `_NSGlassEffectWindow`) are not
    /// browser windows at launch (#2003). Neither window is ordered in.
    func testIsBrowserWindowIgnoresSystemWindows() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        let glass = NSWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: 200, height: 40),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        glass.isReleasedWhenClosed = false
        defer { glass.close() }
        XCTAssertFalse(Browsers.isBrowserWindow(glass))
        XCTAssertTrue(Browsers.browserWindows(in: [glass]).isEmpty)

        let scene = NSWindow(
            contentRect: NSRect(x: -30_000, y: -30_000, width: 800, height: 600),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        scene.isReleasedWhenClosed = false
        scene.setFrameAutosaveName(Browsers.sceneID)
        defer {
            scene.setFrameAutosaveName("")
            scene.close()
        }
        XCTAssertTrue(Browsers.isBrowserWindow(scene))
        XCTAssertEqual(Browsers.browserWindows(in: [glass, scene]).count, 1)
        XCTAssertFalse(Browsers.hasShownBrowserWindow(in: [glass, scene]))
    }

    /// A launch makes a missing browser window or brings forward one never
    /// shown after full-screen restoration, and leaves alone a launch with
    /// one in sight, a hidden one, and one for a small window (#2003).
    func testLaunchRecoveryDecisions() {
        func recovery(plain: Bool = true, keptAway: Bool = false, hidden: Bool = false, testing: Bool = false,
                      hasLittle: Bool = false, hasBrowserWindow: Bool, hasShownBrowserWindow: Bool = false,
                      everShown: Bool = false) -> Browsers.LaunchRecovery {
            Browsers.launchRecovery(plain: plain, keptAway: keptAway, hidden: hidden, testing: testing,
                                    hasLittle: hasLittle, hasBrowserWindow: hasBrowserWindow,
                                    hasShownBrowserWindow: hasShownBrowserWindow, everShown: everShown)
        }
        // A plain launch with no browser window at all: one is made.
        XCTAssertEqual(recovery(hasBrowserWindow: false), .summon)
        // One restored out of sight: brought forward.
        XCTAssertEqual(recovery(hasBrowserWindow: true), .front)
        // One in sight: nothing to do.
        XCTAssertEqual(recovery(hasBrowserWindow: true, hasShownBrowserWindow: true), .none)
        // Shown once already, then left: never brought back.
        XCTAssertEqual(recovery(hasBrowserWindow: true, everShown: true), .none)
        // A hidden launch that came to open something, with no window: made, quietly.
        XCTAssertEqual(recovery(plain: false, hidden: true, testing: true, hasBrowserWindow: false), .summon)
        // A hidden launch once the window is there: it stays hidden.
        XCTAssertEqual(recovery(plain: false, hidden: true, hasBrowserWindow: true), .none)
        // A small window's launch, or the link chooser's, keeps browser windows away.
        XCTAssertEqual(recovery(keptAway: true, hasBrowserWindow: false), .none)
        XCTAssertEqual(recovery(hasLittle: true, hasBrowserWindow: false), .none)
    }
}
