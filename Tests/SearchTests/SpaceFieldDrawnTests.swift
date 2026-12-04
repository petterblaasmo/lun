import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The Colour… picker with its field (SpaceField.swift), drawn offscreen in
/// an NSHostingView that is never shown: one, two and three points, the
/// grain from fine to coarse, light and dark, and a window whose space is
/// Dark on a light Mac. LUN_PICTURES keeps the pictures.
@MainActor
final class SpaceFieldDrawnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func picture(_ host: NSView, name: String) throws -> NSBitmapImageRep {
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if !name.isEmpty, !name.hasPrefix("-"), let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    private func picture(_ view: some View, dark: Bool, name: String) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return try picture(host, name: name.isEmpty ? "" : "\(name)-\(dark ? "dark" : "light")")
    }

    private func grey(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let c = rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB) else { return -1 }
        return (c.redComponent + c.greenComponent + c.blueComponent) / 3
    }

    /// How far neighbouring pixels differ along a row: the grain's bite.
    private func roughness(_ rep: NSBitmapImageRep, row y: CGFloat, from x0: CGFloat, to x1: CGFloat) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        var total: CGFloat = 0, count: CGFloat = 0
        var last: CGFloat?
        for x in Int(x0 * scale)..<Int(x1 * scale) {
            guard let c = rep.colorAt(x: x, y: Int(y * scale))?.usingColorSpace(.sRGB) else { continue }
            let g = c.redComponent + c.greenComponent + c.blueComponent
            if let last { total += abs(g - last); count += 1 }
            last = g
        }
        return count > 0 ? total / count : 0
    }

    private func browser() -> (Browser, UUID, () -> Void) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let previous = (browser.prefs.usesSpaces, browser.prefs.glass, browser.prefs.defaultSidebar)
        browser.prefs.usesSpaces = true
        browser.prefs.glass = false
        browser.prefs.defaultSidebar = true
        let id = browser.space.id
        let was = browser.spaces
        return (browser, id, {
            browser.spaces = was
            browser.writeSpaces()
            (browser.prefs.usesSpaces, browser.prefs.glass, browser.prefs.defaultSidebar) = previous
            browser.closeAll()
        })
    }

    private func picker(_ browser: Browser, _ id: UUID) -> some View {
        SpaceLookPicker(browser: browser, id: id).background(Palette.raised)
    }

    func testThePickerAsItsPointsAndGrainChange() throws {
        let (browser, id, done) = browser()
        defer { done() }
        browser.setSpaceStrength(id, to: .rich)
        let states: [(String, () -> Void)] = [
            ("field-one", { browser.setSpacePoints(id, to: ["#1A7F5A"]) }),
            ("field-two", { browser.chooseLook(id, .preset(1)) }),
            ("field-three", { browser.chooseLook(id, .preset(7)) }),
            ("field-grain-fine", { browser.setSpaceGrain(id, to: 0.15) }),
            ("field-grain-coarse", { browser.setSpaceGrain(id, to: 1) }),
        ]
        for (name, make) in states {
            make()
            for dark in [false, true] {
                let rep = try picture(picker(browser, id), dark: dark, name: name)
                XCTAssertGreaterThan(rep.size.height, 300, name)
            }
        }
    }

    /// The grain in the field grows coarser and stronger with its amount.
    func testTheGrainShowsInTheField() throws {
        let (browser, id, done) = browser()
        defer { done() }
        browser.chooseLook(id, .preset(1))
        func bite(_ amount: Double) throws -> CGFloat {
            browser.setSpaceGrain(id, to: amount)
            let rep = try picture(SpaceColourField(browser: browser, id: id, selected: .constant(0)), dark: false, name: "")
            // Along the top, clear of the wheel's dots and the points.
            return roughness(rep, row: 6, from: 20, to: 230)
        }
        let none = try bite(0), fine = try bite(SpaceGrain.legacy), coarse = try bite(1)
        XCTAssertGreaterThan(fine, none)
        XCTAssertGreaterThan(coarse, fine)
    }

    /// A space set to Dark on a light Mac: its window goes dark, and so
    /// does what is drawn in it, the picker beside it as the Mac is.
    func testADarkSpaceOnALightMac() throws {
        let (browser, id, done) = browser()
        defer { done() }
        let before = NSApp.appearance
        NSApp.appearance = NSAppearance(named: .aqua)
        defer { NSApp.appearance = before }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560), styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        browser.window = window
        defer { browser.window = nil }
        browser.chooseLook(id, .preset(3))
        browser.setSpaceStrength(id, to: .vivid)
        browser.setSpaceAppearance(id, to: .dark)
        XCTAssertEqual(window.appearance?.name, .darkAqua)

        let host = NSHostingView(rootView: picker(browser, id))
        window.contentView = host
        let rep = try picture(host, name: "field-dark-space-light-mac")
        XCTAssertLessThan(grey(rep, 4, 4), 0.3, "the window's ground is dark")

        browser.setSpaceAppearance(id, to: .auto)
        XCTAssertNil(window.appearance, "as the app is again")
        let back = try picture(host, name: "")
        XCTAssertGreaterThan(grey(back, 4, 4), 0.7)
    }

    /// Settings' picker, the chips and the amounts beside the pad rather
    /// than under it: as wide as the card, no taller than the pad and its bar.
    func testTheWidePicker() throws {
        let (browser, id, done) = browser()
        defer { done() }
        browser.setSpaceStrength(id, to: .vivid)
        browser.setSpaceGrain(id, to: SpaceGrain.legacy)
        for (name, look) in [("aurora", SpaceLookChoice.preset(7)), ("ember", .preset(5))] {
            browser.chooseLook(id, look)
            for dark in [false, true] {
                let view = SpaceLookPicker(browser: browser, id: id, wide: true).frame(width: 524).padding(16).background(Palette.raised)
                let rep = try picture(view, dark: dark, name: "picker-wide-\(name)")
                XCTAssertGreaterThan(rep.size.width, 540, name)
                XCTAssertLessThan(rep.size.height, SpaceColourField.wideSize.height + 80, "beside, not under")
            }
        }
    }
}
