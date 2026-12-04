import AppKit
import SwiftUI
import XCTest
@testable import Search

/// #359: Settings › Appearance › New Tab row under the tabs. On, the column
/// draws the "+ New Tab" row under the last tab, as before; off, the tabs
/// end the column's rows, with titles and with icons only alike. The column
/// is drawn off every screen and the lowest line with anything on it, above
/// the foot, found. LUN_PICTURES=<folder> keeps the pictures.
@MainActor
final class NewTabRowTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        for word in ["one", "two", "three"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://example.com/\(word)")!, title: word)
        }
        // A page in front: on an empty tab the row is out of sight anyway.
        browser.select(browser.tabs[1])
    }

    override func tearDown() async throws {
        browser.closeAll()
        browser = nil
    }

    func testOnByDefault() {
        let store = Store.settings
        let was = store.object(forKey: "sidebar.newTabRow")
        defer {
            if let was { store.set(was, forKey: "sidebar.newTabRow") } else { store.removeObject(forKey: "sidebar.newTabRow") }
        }
        store.removeObject(forKey: "sidebar.newTabRow")
        XCTAssertTrue(Preferences().showsNewTabRow)
    }

    func testOffLeavesOutTheRowWithTitles() async throws {
        browser.prefs.tabsLayout = .left
        try await holdsTheRow(name: "column")
    }

    func testOffLeavesOutTheRowWithIconsOnly() async throws {
        browser.prefs.tabsLayout = .icons
        try await holdsTheRow(name: "icons")
    }

    /// Lun's call: on, with no row (RetiredSettings).
    func testOnWithNoRow() {
        XCTAssertNil(SettingsIndex.item("sidebar.newTabRow"))
        XCTAssertTrue(RetiredSettings.keys.contains("sidebar.newTabRow"))
        XCTAssertTrue(Preferences().showsNewTabRow)
    }

    // MARK: -

    /// The row's line and the gap above it go with the switch, and nothing
    /// else moves.
    private func holdsTheRow(name: String) async throws {
        browser.prefs.showsNewTabRow = true
        let on = try await lowestDrawn(name: "\(name)-new-tab-on")
        browser.prefs.showsNewTabRow = false
        let off = try await lowestDrawn(name: "\(name)-new-tab-off")
        let row = browser.layout.sideRow
        XCTAssertGreaterThan(on - off, row - 6, "\(name): the row is still drawn (on \(on), off \(off))")
        XCTAssertLessThan(on - off, row + 8, "\(name): more than the row went (on \(on), off \(off))")
    }

    /// The lowest point, from the top, of anything drawn over the column's
    /// ground above its foot, light and dark alike.
    private func lowestDrawn(name: String) async throws -> CGFloat {
        var found: [CGFloat] = []
        for dark in [false, true] {
            let rep = try await picture(dark: dark, name: name)
            found.append(Self.lowest(rep))
        }
        XCTAssertEqual(found[0], found[1], accuracy: 2, name)
        return found[0]
    }

    private func picture(dark: Bool, name: String) async throws -> NSBitmapImageRep {
        let width = browser.layout.columnWidth
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: width, height: 420)
        for _ in 0..<6 {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(60))
        }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// The last line of pixels, above the bottom 120 points (the foot and
    /// its buttons), with ink unlike the margin's at its left edge. Ink, not
    /// a tile's faint ground: that ground is a shade apart in dark and less
    /// in light, so counting it put the two 4 points apart once a sleeping
    /// tab's square stopped being faded (#415).
    private static func lowest(_ rep: NSBitmapImageRep) -> CGFloat {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let scale = CGFloat(w) / rep.size.width
        func px(_ x: Int, _ y: Int) -> [CGFloat] {
            let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) ?? .clear
            return [c.redComponent * c.alphaComponent, c.greenComponent * c.alphaComponent,
                    c.blueComponent * c.alphaComponent, c.alphaComponent]
        }
        let footTop = h - Int(120 * scale)
        var last = 0
        for y in 0..<footTop {
            let margin = px(1, y)
            for x in stride(from: Int(4 * scale), to: w - Int(4 * scale), by: 1)
            where zip(px(x, y), margin).contains(where: { abs($0 - $1) > 0.15 }) {
                last = y
                break
            }
        }
        return CGFloat(last) / scale
    }
}
