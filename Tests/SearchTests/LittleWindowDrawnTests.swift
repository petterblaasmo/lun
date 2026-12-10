import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Little Lun, drawn: its line over the page as Zen's Little Zen lays it
/// out, with the intro in its corner, light and dark, in a borderless window
/// far off every screen. LUN_PICTURES keeps the pictures. The page itself is
/// WebKit's to draw and is left blank here.
@MainActor
final class LittleWindowDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await super.tearDown()
    }

    private func draw<V: View>(_ view: V, size: CGSize, name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let root = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = root
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(500))
        root.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    func testLittleLunDrawn() async throws {
        let prefs = Shared.prefs
        let store = Store.settings
        let saved = (prefs.usesSpaces, Spaces.known, store.object(forKey: LittleIntro.key))
        defer {
            (prefs.usesSpaces, Spaces.known) = (saved.0, saved.1)
            store.set(saved.2, forKey: LittleIntro.key)
        }
        _ = NSApplication.shared
        prefs.usesSpaces = true
        let work = Space(id: UUID(), name: "Work", colour: 1)
        Spaces.known[work.id] = work
        store.removeObject(forKey: LittleIntro.key)

        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let tab = Search.Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: try XCTUnwrap(URL(string: "https://links.example/page")), title: "A test page")
        let openIn = LittleOpenIn()
        openIn.read(chosen: work.id)
        XCTAssertEqual(openIn.name, "Work")
        XCTAssertEqual(openIn.current, work.id)

        for dark in [false, true] {
            let view = LittleView(tab: tab, note: LittleNote(), keep: {}, openIn: openIn, keepIn: { _ in })
            let rep = try await draw(view, size: CGSize(width: 900, height: 330), name: "little-lun", dark: dark)
            XCTAssertGreaterThan(rep.pixelsWide, 0)
        }
        tab.close()
    }

    /// A link that is a file says so in place of a white page: its name once
    /// it is asked for, and where it is once it has come.
    func testAFileIsSaidAndAPageTakesItsPlace() async throws {
        _ = NSApplication.shared
        let file = LittleFile()
        XCTAssertNil(file.name)
        file.name = "invoice.pdf"
        for dark in [false, true] {
            let card = LittleFileCard(file: file) {}
            let white = LittleFileCard(file: LittleFile()) {}
            let size = CGSize(width: 600, height: 330)
            let drawn = try await draw(card, size: size, name: "little-file-coming", dark: dark)
            let empty = try await draw(white, size: size, name: "little-file-none", dark: dark)
            XCTAssertNotEqual(drawn.tiffRepresentation, empty.tiffRepresentation)
        }
        let saved = URL(fileURLWithPath: "/tmp/Downloads/invoice 2.pdf")
        file.ended(saved)
        XCTAssertEqual(file.name, "invoice 2.pdf")
        XCTAssertEqual(file.state, .saved(saved))
        for dark in [false, true] {
            _ = try await draw(LittleFileCard(file: file) {}, size: CGSize(width: 600, height: 330), name: "little-file-saved", dark: dark)
        }
        file.ended(nil)
        XCTAssertEqual(file.state, .failed)
        file.clear()
        XCTAssertNil(file.name)
    }
}
