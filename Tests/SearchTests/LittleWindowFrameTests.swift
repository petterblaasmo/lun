import AppKit
import XCTest
@testable import Search

/// Little Lun opens where and as big as it was last left; the first time,
/// as Zen's Little Zen does, 1200 by 800 centred on the pointer, kept on its
/// screen.
@MainActor
final class LittleWindowFrameTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    private func preview(for browser: Browser) throws -> (LittleWindow, NSWindow) {
        LittleWindow.show(try XCTUnwrap(URL(string: "about:blank")), for: browser, front: false)
        let little = try XCTUnwrap(LittleWindow.all.last)
        let window = try XCTUnwrap(NSApp.window(withWindowNumber: little.windowNumber))
        return (little, window)
    }

    private func keepingFrame(_ body: () throws -> Void) rethrows {
        let saved = Store.settings.object(forKey: "little.frame")
        defer { Store.settings.set(saved, forKey: "little.frame") }
        try body()
    }

    /// Around the pointer, and no further out than the screen lets it be.
    func testItOpensAroundThePointerOnItsScreen() {
        let screen = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let size = NSSize(width: 800, height: 500)
        XCTAssertEqual(LittleWindow.placed(size, around: NSPoint(x: 700, y: 450), in: screen),
                       NSRect(x: 300, y: 200, width: 800, height: 500))
        XCTAssertEqual(LittleWindow.placed(size, around: NSPoint(x: 10, y: 890), in: screen),
                       NSRect(x: 0, y: 400, width: 800, height: 500), "kept on screen at its corner")
        XCTAssertEqual(LittleWindow.placed(size, around: NSPoint(x: 2000, y: 0), in: screen),
                       NSRect(x: 640, y: 25, width: 800, height: 500))
        XCTAssertEqual(LittleWindow.placed(LittleWindow.standard, around: NSPoint(x: 700, y: 450),
                                           in: NSRect(x: 0, y: 0, width: 1000, height: 700)),
                       NSRect(x: 0, y: 0, width: 1000, height: 700), "no larger than the screen")
    }

    func testWhereAndHowBigItWasLeftIsKept() throws {
        try keepingFrame {
            Store.settings.removeObject(forKey: "little.frame")
            XCTAssertNil(LittleWindow.rememberedFrame)
            XCTAssertEqual(LittleWindow.rememberedSize, LittleWindow.standard)
            let browser = Browser(record: WindowRecord())
            let (first, window) = try preview(for: browser)
            let screen = try XCTUnwrap(NSScreen.main).visibleFrame
            let left = NSRect(x: screen.minX + 40, y: screen.minY + 50, width: 620, height: 460)
            window.setFrame(left, display: false)
            first.close()

            XCTAssertEqual(LittleWindow.rememberedFrame, left)
            let (second, reopened) = try preview(for: browser)
            defer { second.close() }
            XCTAssertEqual(reopened.frame, left, "where it was left, not at the pointer")
        }
    }

    /// The frame it was left at, on the screen it was on and kept inside
    /// it; with that screen gone, its size around the pointer; never left
    /// at all, the standard size around the pointer.
    func testItOpensWhereItWasLeftWhileThatScreenIsThere() {
        let main = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let side = NSRect(x: 1440, y: 0, width: 1920, height: 1055)
        let pointer = NSPoint(x: 700, y: 450)
        let left = NSRect(x: 1600, y: 100, width: 800, height: 600)
        XCTAssertEqual(LittleWindow.opening(kept: left, around: pointer, on: main, screens: [main, side]), left,
                       "on the other screen, where it was")
        XCTAssertEqual(LittleWindow.opening(kept: left, around: pointer, on: main, screens: [main]),
                       NSRect(x: 300, y: 150, width: 800, height: 600),
                       "its screen gone: its size, around the pointer")
        XCTAssertEqual(LittleWindow.opening(kept: NSRect(x: 1200, y: 600, width: 800, height: 600), around: pointer,
                                            on: main, screens: [main]),
                       NSRect(x: 640, y: 300, width: 800, height: 600), "half off its screen: pulled back on")
        XCTAssertEqual(LittleWindow.opening(kept: nil, around: pointer, on: main, screens: [main]),
                       LittleWindow.placed(LittleWindow.standard, around: pointer, in: main), "never left: Zen's way")
        XCTAssertNil(LittleWindow.opening(kept: nil, around: pointer, on: nil, screens: []), "no screen at all")
    }

    /// A frame kept from before is read for its size; one too small for a
    /// window is not, and the standard size is used.
    func testAKeptFrameGivesItsSizeAndATooSmallOneIsPassedOver() throws {
        try keepingFrame {
            Store.settings.set(NSStringFromRect(NSRect(x: -30000, y: -30000, width: 650, height: 480)), forKey: "little.frame")
            XCTAssertEqual(LittleWindow.rememberedSize, NSSize(width: 650, height: 480))
            Store.settings.set(NSStringFromRect(NSRect(x: 60, y: 70, width: 10, height: 10)), forKey: "little.frame")
            XCTAssertEqual(LittleWindow.rememberedSize, LittleWindow.standard)
            Store.settings.set("nonsense", forKey: "little.frame")
            XCTAssertEqual(LittleWindow.rememberedSize, LittleWindow.standard)
            XCTAssertNil(LittleWindow.rememberedFrame)
        }
    }

    func testAResizeIsKeptBeforeItCloses() throws {
        try keepingFrame {
            let browser = Browser(record: WindowRecord())
            let (little, window) = try preview(for: browser)
            defer { little.close() }
            let screen = try XCTUnwrap(NSScreen.main).visibleFrame
            window.setFrame(NSRect(x: screen.minX + 80, y: screen.minY + 90, width: 700, height: 500), display: false)
            little.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
            XCTAssertEqual(LittleWindow.rememberedSize, NSSize(width: 700, height: 500))
        }
    }

    /// Named for its page, then Small Window, as Zen names Little Zen; it
    /// grows in as an alert does, and can show over another app's full
    /// screen.
    func testItsNameAndHowItOpens() throws {
        let browser = Browser(record: WindowRecord())
        let (little, window) = try preview(for: browser)
        defer { little.close() }
        XCTAssertTrue(window.title.hasSuffix("Small Window"), window.title)
        XCTAssertEqual(window.animationBehavior, .alertPanel)
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertEqual(window.minSize, NSSize(width: 400, height: 300))
    }

    /// A space's long name is cut in its middle, both ends kept, never half
    /// an emoji.
    func testALongSpaceNameIsCutInItsMiddle() {
        XCTAssertEqual(LittleOpenIn.shortened("Work"), "Work")
        XCTAssertEqual(LittleOpenIn.shortened("Twelve chars"), "Twelve chars")
        XCTAssertEqual(LittleOpenIn.shortened("Research and reading"), "Resear…ading")
        XCTAssertEqual(LittleOpenIn.shortened("👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻"),
                       "👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻…👩‍💻👩‍💻👩‍💻👩‍💻👩‍💻")
        XCTAssertEqual(LittleOpenIn.shortened("Research and reading").count, 12)
    }
}
