import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The address row above the page has its hairline along its foot, on glass
/// as off it. On glass the row draws no ground, so the hairline was all its
/// background held: one point tall, and centred by `.background`, it ran
/// across the middle of the row, through the buttons and the address (#357).
@MainActor
final class ToolbarHairlineTests: XCTestCase {
    private var window: NSWindow?
    private var browser: Browser?
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window?.close()
        browser?.closeAll()
        restore?()
        window = nil
        browser = nil
        try await Task.sleep(for: .milliseconds(300))
        try await super.tearDown()
    }

    func testTheHairlineIsAtTheRowsFootOnGlass() async throws {
        for dark in [false, true] {
            let rep = try await row(glass: true, dark: dark)
            try assertFootOnly(rep, dark: dark)
        }
    }

    func testTheHairlineIsAtTheRowsFootOffGlass() async throws {
        for dark in [false, true] {
            let rep = try await row(glass: false, dark: dark)
            try assertFootOnly(rep, dark: dark)
        }
    }

    /// In the row's padding before its first button, where only the
    /// background draws: the middle is the same as near the top, and the
    /// bottom point is the line.
    private func assertFootOnly(_ rep: NSBitmapImageRep, dark: Bool) throws {
        let x = 3 * rep.pixelsWide / Int(rep.size.width)
        let scale = CGFloat(rep.pixelsHigh) / rep.size.height
        let top = try XCTUnwrap(rep.colorAt(x: x, y: Int(4 * scale)))
        let middle = try XCTUnwrap(rep.colorAt(x: x, y: rep.pixelsHigh / 2))
        let foot = try XCTUnwrap(rep.colorAt(x: x, y: rep.pixelsHigh - 1))
        let look = dark ? "dark" : "light"
        XCTAssertLessThan(distance(top, middle), 0.01, "\(look): nothing across the middle of the row")
        XCTAssertGreaterThan(distance(top, foot), 0.01, "\(look): the hairline along the row's foot")
    }

    private func distance(_ a: NSColor, _ b: NSColor) -> CGFloat {
        abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
            + abs(a.blueComponent - b.blueComponent) + abs(a.alphaComponent - b.alphaComponent)
    }

    /// The row alone, on the window's own ground as glass would show it.
    private func row(glass: Bool, dark: Bool) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.glass)
        restore = { (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.glass) = before }
        window?.contentView = nil
        window?.close()
        browser?.closeAll()
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        prefs.defaultSidebar = true
        prefs.addressLine = true
        prefs.addressPlace = .page
        prefs.glass = glass
        let height = Toolbar.height
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 600, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: Toolbar(browser: browser, prefs: prefs)
            .frame(width: 600, height: height)
            .background(Palette.frame))
        window.contentView = host
        window.orderFrontRegardless()
        self.window = window
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            let name = "toolbar-\(glass ? "glass" : "plain")-\(dark ? "dark" : "light").png"
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        return rep
    }
}
