import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The column narrowed by its edge, from its usual width to the least, with
/// a button per space and the fold door on and off (idea 1010): its rows
/// keep their insets on both sides, the foot stays inside it, and the
/// first door of the lights' row stays clear of the zoom button. Drawn in
/// a borderless window far off every screen, never activated; what is
/// measured is the picture itself.
@MainActor
final class NarrowColumnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(250))
        try await super.tearDown()
    }

    /// The column's width while its edge is held, as the window has it.
    private final class Held: ObservableObject {
        @Published var width: CGFloat?
    }

    private struct Column: View {
        let browser: Browser
        @ObservedObject var prefs: Preferences
        @ObservedObject var held: Held
        var body: some View {
            SideBar(browser: browser, prefs: prefs, onDrag: { held.width = $0 })
                .frame(width: held.width ?? prefs.defaultLayout.columnWidth, height: NarrowColumnTests.height)
        }
    }

    static let height: CGFloat = 400

    func testInsetsAndLightsAtEveryWidth() async throws {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesSpaces, prefs.spaceButtons, prefs.foldButton, prefs.sideWidth, prefs.sideHides,
                        prefs.sidePosition)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesSpaces, prefs.spaceButtons, prefs.foldButton, prefs.sideWidth, prefs.sideHides,
             prefs.sidePosition) = previous
        }
        prefs.defaultSidebar = true
        prefs.addressLine = false
        // On the left, where the lights are: a test before this one may have
        // left the column on the right, and its edge's line then drawn at x 0.
        prefs.sidePosition = .left
        prefs.sideHides = false
        prefs.usesSpaces = true
        prefs.sideWidth = Metrics.side
        let zoom = zoomEnd()

        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "A rather long title for a row of the column")
        for name in ["Work", "Home", "Read", "Code"] { browser.addSpace(named: name) }
        browser.switchSpace(index: 0)

        let held = Held()
        let host = NSHostingView(rootView: Column(browser: browser, prefs: prefs, held: held))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: Metrics.side, height: Self.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)

        for (buttons, fold) in [(false, false), (true, false), (false, true), (true, true)] {
            prefs.spaceButtons = buttons
            prefs.foldButton = fold
            var usual: (lead: CGFloat, trail: CGFloat)?
            prefs.sideWidth = Metrics.side
            // The edge held and pulled in, a step at a time, then let go at
            // the least width, as a hand does it (Bench "edgetime").
            let steps = Array(stride(from: Metrics.side, through: Metrics.sideMin, by: -8))
            for (step, width) in (steps + [Metrics.sideMin]).enumerated() {
                let letGo = step == steps.count
                if letGo {
                    prefs.sideWidth = width
                    NotificationCenter.default.post(name: Bench.edgeHeld, object: nil)
                } else {
                    NotificationCenter.default.post(name: Bench.edgeHeld, object: width)
                }
                window.setFrame(NSRect(x: -20_000, y: -20_000, width: width, height: Self.height), display: false)
                try await Task.sleep(for: .milliseconds(500))
                let shot = try picture(host, width: width)
                let label = "space buttons \(buttons), fold door \(fold), width \(Int(width))\(letGo ? " let go" : "")"
                // Under 176, back, forward and reload go down to a row of
                // their own under the lights, and the rows with them.
                let below = SideBar.helmBelow(width, fullScreen: false, prefs: prefs.defaultLayout)
                if let folder = ProcessInfo.processInfo.environment["NARROW_SHOTS"] {
                    let name = "\(folder)/b\(buttons ? 1 : 0)f\(fold ? 1 : 0)-\(Int(width))\(letGo ? "-letgo" : "").png"
                    try shot.rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: name))
                }
                let row = try XCTUnwrap(shot.span(54 + (below ? SideBar.helmRow : 0)), "\(label): the tab's row is drawn")
                let lead = row.lowerBound, trail = width - row.upperBound
                print(String(format: "%@: row lead %.1f trail %.1f, first door %.1f (zoom ends %.1f), foot %.1f–%.1f",
                             label, lead, trail, shot.span(24)?.lowerBound ?? -1, zoom,
                             shot.span(Self.height - 23)?.lowerBound ?? -1, shot.span(Self.height - 23)?.upperBound ?? -1))
                if let usual {
                    XCTAssertEqual(lead, usual.lead, accuracy: 1, "\(label): the row keeps its left inset")
                    XCTAssertEqual(trail, usual.trail, accuracy: 1, "\(label): and its right one")
                } else {
                    usual = (lead, trail)
                    XCTAssertEqual(lead, trail, accuracy: 1, "\(label): at the usual width the insets match")
                }
                // The first door's glyph, at least 4 in from its box: the box
                // clear of the zoom button. Gone down, back, forward and
                // reload stay inside the column, and the lights' row keeps
                // only the fold door, where it fits.
                if below {
                    let strip = prefs.defaultLayout.strip
                    let helm = try XCTUnwrap(shot.span(strip + 13), "\(label): back, forward and reload have their row")
                    XCTAssertGreaterThanOrEqual(helm.lowerBound, Metrics.sideInset, "\(label): back starts inside the rows' inset")
                    XCTAssertLessThanOrEqual(helm.upperBound, width - 6, "\(label): reload ends inside the column")
                    if let door = shot.span(24) {
                        XCTAssertTrue(fold, "\(label): only the fold door stays beside the lights")
                        XCTAssertGreaterThanOrEqual(door.lowerBound, zoom + 4, "\(label): the fold door is clear of the zoom button")
                        XCTAssertLessThanOrEqual(door.upperBound, width - 6, "\(label): and inside the column")
                    }
                } else {
                    let door = try XCTUnwrap(shot.span(24), "\(label): the lights' row has its doors")
                    XCTAssertGreaterThanOrEqual(door.lowerBound, zoom + 4, "\(label): the first door is clear of the zoom button")
                    XCTAssertLessThanOrEqual(door.upperBound, width - 6, "\(label): and the last inside the column")
                }
                if let foot = shot.span(Self.height - 23) {
                    XCTAssertGreaterThanOrEqual(foot.lowerBound, 8, "\(label): the foot starts inside the column")
                    XCTAssertLessThanOrEqual(foot.upperBound, width - 8, "\(label): and ends inside it")
                }
            }
        }
    }

    /// The fold door gives way where the row has no room for it: in full
    /// screen, with no lights, the three doors alone fill the least width,
    /// and before the column could go under 176 that never came up. With
    /// the address above the page the three doors aren't in the column's
    /// row at all, and the fold door has it to itself; back, forward and
    /// reload never go down under the lights there either, where they are
    /// already above the page (Toolbar).
    func testTheFoldDoorGivesWayWhenTheDoorsFillTheRow() {
        let prefs = Shared.prefs
        let saved = (prefs.foldButton, prefs.hidesBack, prefs.hidesForward, prefs.hidesReload,
                     prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace)
        defer {
            (prefs.foldButton, prefs.hidesBack, prefs.hidesForward, prefs.hidesReload,
             prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace) = saved
        }
        prefs.foldButton = true
        prefs.hidesBack = false
        prefs.hidesForward = false
        prefs.hidesReload = false
        prefs.defaultSidebar = true
        prefs.addressLine = true
        prefs.addressPlace = .side
        let layout = prefs.defaultLayout

        // Beside the lights the fold door goes once the lights would have
        // less than their least (72, under 204 with the three doors' 86),
        // and comes back under 176, where the three have gone down a row;
        // with no lights the three doors fill the row alone at the least
        // width (132: the column's insets, the doors and the fold door).
        XCTAssertTrue(SideBar.folds(layout, width: Metrics.sideMin, fullScreen: false))
        XCTAssertFalse(SideBar.folds(layout, width: 176, fullScreen: false))
        XCTAssertFalse(SideBar.folds(layout, width: 203, fullScreen: false))
        XCTAssertTrue(SideBar.folds(layout, width: 204, fullScreen: false))
        XCTAssertFalse(SideBar.folds(layout, width: Metrics.sideMin + 11, fullScreen: true))
        XCTAssertTrue(SideBar.folds(layout, width: Metrics.sideMin + 12, fullScreen: true))

        // Back, forward and reload go down under the lights only in the
        // column: the least width has no room for them beside the lights.
        XCTAssertTrue(SideBar.helmBelow(Metrics.sideMin, fullScreen: false, prefs: layout))
        XCTAssertTrue(SideBar.helmBelow(175, fullScreen: false, prefs: layout))
        XCTAssertFalse(SideBar.helmBelow(176, fullScreen: false, prefs: layout))
        XCTAssertFalse(SideBar.helmBelow(Metrics.sideMin, fullScreen: true, prefs: layout))
        // Gone down, nothing is right of reload in the lights' row: the
        // extensions go to the foot rather than beside the lights alone.
        prefs.addressLine = false
        XCTAssertEqual(SideBar.extensionsPlace(prefs.defaultLayout, width: 170, fullScreen: false), .foot)

        // The address above the page: no doors in the column's row.
        prefs.addressLine = true
        prefs.addressPlace = .page
        XCTAssertFalse(SideBar.helmBelow(Metrics.sideMin, fullScreen: false, prefs: prefs.defaultLayout))
        XCTAssertTrue(SideBar.folds(prefs.defaultLayout, width: Metrics.sideMin, fullScreen: true))
    }

    /// A long title runs as near the row's right end as the icon sits from
    /// its left, ellipsis and all (idea 1032): the row's spacing before a
    /// Spacer kept it 8 points further in, and its ellipsis further still.
    func testLongTitleEndsAsNearTheRightAsTheIconStartsOnTheLeft() async throws {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesSpaces, prefs.sideWidth, prefs.sideHides, prefs.sidePosition)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesSpaces, prefs.sideWidth, prefs.sideHides, prefs.sidePosition) = previous
        }
        prefs.defaultSidebar = true
        prefs.addressLine = false
        prefs.sidePosition = .left
        prefs.sideHides = false
        prefs.usesSpaces = false
        prefs.sideWidth = Metrics.side

        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        browser.tabs.last?.restore(url: URL(string: "about:blank#one")!, title: "A rather long title for a row of the column")
        let held = Held()
        let host = NSHostingView(rootView: Column(browser: browser, prefs: prefs, held: held))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: Metrics.side, height: Self.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)

        for width in stride(from: Metrics.side, through: Metrics.sideMin, by: -12) {
            prefs.sideWidth = width
            window.setFrame(NSRect(x: -20_000, y: -20_000, width: width, height: Self.height), display: false)
            try await Task.sleep(for: .milliseconds(400))
            let shot = try picture(host, width: width)
            // Back, forward and reload gone down under the lights, the row
            // with them.
            let down = SideBar.helmBelow(width, fullScreen: false, prefs: prefs.defaultLayout) ? SideBar.helmRow : 0
            let pill = try XCTUnwrap(shot.span(54 + down), "width \(Int(width)): the tab's row is drawn")
            // The title's ink: what is far darker than the row's grey.
            let ground = shot.colour(Int((pill.lowerBound + 3) * shot.scale), 64 + down)
            var last = -1
            for y in stride(from: 58.0 + down, through: 74.0 + down, by: 0.5) {
                for x in Int((pill.lowerBound + 30) * shot.scale)..<Int((pill.upperBound - 1) * shot.scale) {
                    let c = shot.colour(x, CGFloat(y))
                    if abs(c.redComponent - ground.redComponent) + abs(c.greenComponent - ground.greenComponent)
                        + abs(c.blueComponent - ground.blueComponent) > 0.9 { last = max(last, x) }
                }
            }
            XCTAssertGreaterThan(last, 0, "width \(Int(width)): the title is drawn")
            let trail = pill.upperBound - CGFloat(last + 1) / shot.scale
            print(String(format: "width %.0f: title ends %.1f from the row's end", width, trail))
            // The icon sits 10 in, and the title's room ends as far from the
            // right; its last 16 points fade, so its full ink ends before.
            XCTAssertLessThanOrEqual(trail, 10 + 16, "width \(Int(width)): the title runs as near the right as the icon the left")
        }
    }

    /// Where the zoom button ends, from the column's left edge: the close
    /// button's centre as Lights puts it, and AppKit's own sizes and spacing.
    private func zoomEnd() -> CGFloat {
        let titled = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 300),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        titled.isReleasedWhenClosed = false
        defer { titled.close() }
        guard let close = titled.standardWindowButton(.closeButton)?.frame,
              let zoom = titled.standardWindowButton(.zoomButton)?.frame else { return 79 }
        return Lights.centreX - close.width / 2 + (zoom.minX - close.minX) + zoom.width
    }

    private struct Shot {
        let rep: NSBitmapImageRep
        let scale: CGFloat
        let ground: NSColor

        func colour(_ x: Int, _ y: CGFloat) -> NSColor {
            rep.colorAt(x: x, y: Int(y * scale))?.usingColorSpace(.deviceRGB) ?? ground
        }
        /// Where anything but the column's ground is drawn along a line,
        /// short of the edge's own line at the far end.
        func span(_ y: CGFloat) -> ClosedRange<CGFloat>? {
            let xs = (0..<(rep.pixelsWide - Int(3 * scale))).filter { x in
                let c = colour(x, y)
                return abs(c.redComponent - ground.redComponent) + abs(c.greenComponent - ground.greenComponent)
                    + abs(c.blueComponent - ground.blueComponent) > 0.02
            }
            guard let first = xs.first, let last = xs.last else { return nil }
            return CGFloat(first) / scale...CGFloat(last + 1) / scale
        }
    }

    private func picture(_ host: NSView, width: CGFloat) throws -> Shot {
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / width
        let ground = rep.colorAt(x: rep.pixelsWide / 2, y: Int(300 * scale))?.usingColorSpace(.deviceRGB) ?? .white
        return Shot(rep: rep, scale: scale, ground: ground)
    }
}
