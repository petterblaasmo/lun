import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A tab asleep looks as it does awake, as in Arc: its title, icon and pin
/// at full strength, with Dim sleeping tabs as RetiredSettings fixes it.
/// The column is drawn off every screen with pinned rows and tabs restored
/// from a session, every one asleep but the one you're on, and each title's
/// strongest ink measured. LUN_PICTURES=<folder> keeps the pictures.
@MainActor
final class SleepLooksAwakeDrawnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!
    private var was = (dims: false, lists: false, colours: false, sidebar: false)

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        let prefs = browser.prefs
        was = (prefs.dimsSleepingTabs, prefs.listsPins, prefs.pinColours, prefs.defaultSidebar)
        prefs.defaultSidebar = true
        // As the app has them (RetiredSettings doesn't apply in a test run).
        func fixed(_ key: String) throws -> Bool {
            try XCTUnwrap(RetiredSettings.fixed.first { $0.key == key }?.value as? Bool, key)
        }
        prefs.dimsSleepingTabs = try fixed("tabs.sleep.dim")
        prefs.listsPins = try fixed("pins.list")
        prefs.pinColours = try fixed("pins.colour")
        for (word, pinned) in [("Cloudflare", true), ("GitHub", true), ("Dashboard", false), ("Trappers", false), ("Fjords", false)] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: URL(string: "https://\(word.lowercased()).example/")!, title: word)
            if pinned { browser.pin(tab, listed: true) }
        }
        browser.select(try XCTUnwrap(browser.tabs.first { $0.title == "Dashboard" }))
    }

    override func tearDown() async throws {
        let prefs = browser.prefs
        (prefs.dimsSleepingTabs, prefs.listsPins, prefs.pinColours, prefs.defaultSidebar) = was
        browser.closeAll()
        browser = nil
    }

    func testSleepingRowsAreDrawnAsAwakeOnes() async throws {
        XCTAssertGreaterThanOrEqual(browser.tabs.filter { $0.asleep && $0.id != browser.activeID }.count, 3)
        for dark in [false, true] {
            let rep = try await picture(dark: dark, name: "sleeping-rows")
            let lines = Self.titleStrengths(rep)
            XCTAssertGreaterThanOrEqual(lines.count, 5, "dark \(dark): \(lines)")
            let strongest = try XCTUnwrap(lines.max()), weakest = try XCTUnwrap(lines.min())
            // The address and "+ New Tab" in their muted grey are the
            // weakest lines drawn at full strength; a faded title was half that.
            XCTAssertGreaterThan(weakest / strongest, 0.6, "dark \(dark): a title drawn faded among \(lines)")
        }
    }

    /// In a group too, where a tab holding no page has its icon dimmed: its
    /// title was dimmed with it, to under half of the grey beside it.
    func testAPutAwayTitleInAGroupIsDrawnAsAnyOther() async throws {
        let put = browser.tabs.filter { ["Trappers", "Fjords"].contains($0.title) }
        XCTAssertEqual(put.count, 2)
        let group = browser.addTabGroup(containing: try XCTUnwrap(put.first))
        defer { browser.removeTabGroup(group) }
        browser.move(try XCTUnwrap(put.last), toGroup: group)
        browser.renameTabGroup(group, to: "Norwegian weather")
        browser.editingGroupID = nil
        XCTAssertTrue(put.allSatisfy { $0.asleep && $0.groupID == group })
        for dark in [false, true] {
            let rep = try await picture(dark: dark, name: "put-away-rows")
            // Past the icons of the rows set in under their heading.
            let lines = Self.titleStrengths(rep, from: 54)
            XCTAssertGreaterThanOrEqual(lines.count, 6, "dark \(dark): \(lines)")
            let strongest = try XCTUnwrap(lines.max()), weakest = try XCTUnwrap(lines.min())
            // The quiet grey is about two thirds of the live tab's ink; at
            // 0.45 of that a put-away title was under a third.
            XCTAssertGreaterThan(weakest / strongest, 0.5, "dark \(dark): a title drawn faded among \(lines)")
        }
    }

    private func picture(dark: Bool, name: String) async throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: SideBar(browser: browser, prefs: browser.prefs))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(x: 0, y: 0, width: browser.layout.columnWidth, height: 420)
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

    /// For each line of text in the titles' band, above the foot: the most
    /// any of its pixels stands apart from the line's own ground.
    private static func titleStrengths(_ rep: NSBitmapImageRep, from: CGFloat = 44) -> [CGFloat] {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        let scale = CGFloat(w) / rep.size.width
        func lum(_ x: Int, _ y: Int) -> CGFloat {
            let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) ?? .clear
            return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        }
        // From past the icons to short of the numbers and crosses.
        let xs = Array(stride(from: Int(from * scale), to: Int(CGFloat(w) * 0.6), by: 1))
        var lines: [CGFloat] = []
        var current: CGFloat?
        for y in 0..<(h - Int(120 * scale)) {
            let row = xs.map { lum($0, y) }
            let ground = row.sorted()[row.count / 2]
            let ink = row.map { abs($0 - ground) }.max() ?? 0
            if ink > 0.12 {
                current = max(current ?? 0, ink)
            } else if let line = current {
                lines.append(line)
                current = nil
            }
        }
        if let current { lines.append(current) }
        return lines
    }
}
