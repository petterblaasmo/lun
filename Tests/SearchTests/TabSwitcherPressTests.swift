import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The ⌃Tab switcher drawn, and a card pressed where it is drawn: the frames
/// the cards send up are the ones a press is matched against, the card
/// pressed is drawn smaller (it gives), and the tab is taken when the button
/// comes up. In a borderless window far off every screen, never activated.
/// LUN_PICTURES keeps the pictures.
@MainActor
final class TabSwitcherPressTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func picture(_ host: NSView, dark: Bool, name: String) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// How many pixels differ between two pictures inside `frame` (points,
    /// from the top left).
    private func differs(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, in frame: CGRect) -> Int {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return Int.max }
        let scale = CGFloat(a.pixelsWide) / a.size.width
        let across = max(0, Int(frame.minX * scale))..<min(a.pixelsWide, Int(frame.maxX * scale))
        let down = max(0, Int(frame.minY * scale))..<min(a.pixelsHigh, Int(frame.maxY * scale))
        // The bytes themselves: a colour object for every pixel took a slow
        // Mac seconds a picture.
        guard a.bitsPerSample == 8, b.bitsPerSample == 8, !a.isPlanar, !b.isPlanar,
              a.bitsPerPixel == b.bitsPerPixel, a.bitmapFormat == b.bitmapFormat,
              let p = a.bitmapData, let q = b.bitmapData else { return Int.max }
        let size = a.bitsPerPixel / 8
        var count = 0
        for y in down {
            for x in across {
                let one = p + y * a.bytesPerRow + x * size, other = q + y * b.bytesPerRow + x * size
                var apart = 0
                for at in 0..<size { apart += abs(Int(one[at]) - Int(other[at])) }
                if apart > 15 { count += 1 }
            }
        }
        return count
    }

    func testACardDrawnGivesWhereItIsPressed() async throws {
        _ = NSApplication.shared
        let was = Motion.testReduceMotion
        Motion.testReduceMotion = false
        defer { Motion.testReduceMotion = was }
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            // Pages that are never loaded: a card's mark and its title.
            let tabs = ["Seven fjords worth the ferry", "Brown cheese waffles, done properly", "Trip budget, West Norway"]
                .enumerated().map { index, title in
                    let tab = Search.Tab()
                    tab.restore(url: URL(string: "about:blank#\(index)")!, title: title)
                    return tab
                }
            let ids = tabs.map(\.id)
            let switcher = TabSwitcher()
            switcher.step(row: ids, current: ids[0], backwards: false)
            switcher.step(row: ids, current: ids[0], backwards: false)
            XCTAssertTrue(switcher.visible, look)
            var taken: [Search.Tab.ID] = []

            let overlay = TabSwitcherOverlay(switcher: switcher, tab: { id in tabs.first { $0.id == id } }, current: nil,
                                             pick: { taken.append($0) })
            let host = NSHostingView(rootView: overlay.frame(width: 720, height: 300).background(Palette.ground))
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 720, height: 300),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)

            let rest = try await picture(host, dark: dark, name: "switcher")
            XCTAssertEqual(Set(switcher.cardFrames.keys), Set(ids), "\(look): every card says where it is")
            let frame = try XCTUnwrap(switcher.cardFrames[ids[2]])
            XCTAssertTrue(switcher.panelFrame.contains(frame), "\(look): in the panel")

            // The card the keys are on, pressed: nothing else changes, so
            // what differs is the give.
            XCTAssertEqual(switcher.selectedID, ids[2], look)
            XCTAssertTrue(switcher.press(at: CGPoint(x: frame.midX, y: frame.midY)), look)
            XCTAssertEqual(switcher.pressedID, ids[2], look)
            let held = try await picture(host, dark: dark, name: "switcher-pressed")
            XCTAssertGreaterThan(differs(rest, held, in: frame), 40, "\(look): the card pressed is drawn smaller")
            let beside = try XCTUnwrap(switcher.cardFrames[ids[0]])
            XCTAssertEqual(differs(rest, held, in: beside), 0, "\(look): and no other card moves")

            XCTAssertTrue(switcher.lift(at: CGPoint(x: frame.midX, y: frame.midY)) { switcher.finish(picking: $0).map { taken.append($0) } }, look)
            XCTAssertEqual(taken, [ids[2]], "\(look): taken when the button comes up")
            XCTAssertFalse(switcher.visible, look)

            window.contentView = nil
        }
    }

    /// The whole way, through the window's own monitor, which takes the
    /// click before any view does: a real mouse down on a card leaves the
    /// switcher up with that card pressed and the tab unchanged, and the
    /// mouse up takes the tab. Sent through the app, as a hand's arrive.
    func testAClickThroughTheWindowTakesTheTabWhenTheButtonComesUp() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        for number in 1...3 {
            if number > 1 { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(number)")!, title: "Tab \(number)")
        }
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        window.orderFrontRegardless()
        defer {
            ContentView.forget(browser)
            window.contentView = nil
            window.close()
            browser.closeAll()
        }
        func wait(_ what: @autoclosure () -> String, until done: () -> Bool) async throws {
            for _ in 0..<150 where !done() { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(done(), what())
        }
        // The monitor is in once the window's keys are watched.
        try await wait("the window watches its keys") { ContentView.keyHooks[ObjectIdentifier(browser)] != nil }

        let switcher = browser.tabSwitcher
        let start = try XCTUnwrap(browser.activeID)
        browser.switchTabs(backwards: false)
        browser.switchTabs(backwards: false)
        XCTAssertTrue(switcher.visible)
        // However many cards there are: a run before this one may have
        // left pins that every window shows.
        XCTAssertGreaterThanOrEqual(switcher.candidates.count, 3)
        try await wait("every card says where it is: \(switcher.cardFrames.count) of \(switcher.candidates.count), panel \(switcher.panelFrame)") {
            Set(switcher.cardFrames.keys).isSuperset(of: switcher.candidates) && switcher.panelFrame != .zero
        }
        let target = try XCTUnwrap(switcher.candidates.first { $0 != start && $0 != switcher.selectedID })
        let frame = try XCTUnwrap(switcher.cardFrames[target])
        let height = try XCTUnwrap(window.contentView).bounds.height
        let spot = NSPoint(x: frame.midX, y: height - frame.midY)
        func mouse(_ type: NSEvent.EventType) throws {
            NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: spot, modifierFlags: [.control], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1)))
        }

        try mouse(.leftMouseDown)
        XCTAssertEqual(switcher.pressedID, target, "The card under the button is pressed")
        XCTAssertEqual(switcher.selectedID, target)
        XCTAssertTrue(switcher.visible, "The switcher is still up while the button is down")
        XCTAssertEqual(browser.activeID, start, "and the tab is not taken yet")

        try mouse(.leftMouseUp)
        XCTAssertFalse(switcher.visible, "Let go on the card: the switcher goes")
        XCTAssertNil(switcher.pressedID)
        XCTAssertEqual(browser.activeID, target, "and the tab is the card's")
    }

    // MARK: fading away

    /// Something under the switcher that takes a click, as the page does.
    private struct Under: NSViewRepresentable {
        final class Page: NSView {}
        func makeNSView(context: Context) -> Page { Page() }
        func updateNSView(_ view: Page, context: Context) {}
    }

    /// The panel is there at once and whole, its cover coming in behind it;
    /// put away, both fade over the page under them, which takes the clicks
    /// from the first moment; and raised again meanwhile, the panel is whole
    /// again, with its cards where they say. Each fade looked at is held open
    /// (Motion.testReveal), so none is over before a slow Mac has pictured it.
    func testOnlyTheCoverFadesInAndNothingFadingTakesAClick() async throws {
        _ = NSApplication.shared
        let was = (Motion.testReduceMotion, Motion.testReveal)
        // Reduce Motion keeps a fade: CI's Macs have it on.
        Motion.testReduceMotion = true
        defer { (Motion.testReduceMotion, Motion.testReveal) = was }
        let held: TimeInterval = 30, quick: TimeInterval = 0.01
        let tabs = (1...3).map { number in
            let tab = Search.Tab()
            tab.restore(url: URL(string: "about:blank#\(number)")!, title: "Tab \(number)")
            return tab
        }
        let ids = tabs.map(\.id)
        let switcher = TabSwitcher()
        let overlay = TabSwitcherOverlay(switcher: switcher, tab: { id in tabs.first { $0.id == id } }, current: nil, pick: { _ in })
        let size = NSSize(width: 720, height: 300)
        // On red, which neither the cover nor a card is.
        let host = NSHostingView(rootView: ZStack {
            Under()
            Palette.danger.allowsHitTesting(false)
            overlay
        }.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)

        func until(_ what: String, line: UInt = #line, _ met: () throws -> Bool) async throws {
            let end = Date().addingTimeInterval(20)
            while Date() < end {
                if try met() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTFail("never: \(what)", line: line)
        }
        func drawn() throws -> NSBitmapImageRep {
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        /// Up, a reveal taking `length`, and every card saying where it is.
        func raise(from current: Search.Tab.ID, _ length: TimeInterval) async throws {
            Motion.testReveal = length
            switcher.step(row: ids, current: current, backwards: false)
            switcher.step(row: ids, current: current, backwards: false)
            XCTAssertTrue(switcher.visible)
            try await until("every card says where it is") {
                host.layoutSubtreeIfNeeded()
                return Set(switcher.cardFrames.keys) == Set(ids) && switcher.panelFrame != .zero
            }
        }
        func putAway() async throws {
            Motion.testReveal = quick
            switcher.cancel()
            try await until("gone once it has faded") { switcher.board == nil && reachesThePage(size.width / 2, size.height / 2) }
        }
        /// What a click there lands on is the page (points, from the top left).
        func reachesThePage(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let point = NSPoint(x: x, y: host.isFlipped ? y : size.height - y)
            return host.hitTest(host.convert(point, to: host.superview)) is Under.Page
        }
        let corner = CGRect(x: 4, y: 4, width: 20, height: 20)

        try await until("nothing up: the page's") { reachesThePage(12, 12) }
        let bare = try drawn()

        // Coming, held: the panel is whole while its cover has hardly begun.
        try await raise(from: ids[0], held)
        let first = try drawn()
        try await putAway()
        try await raise(from: ids[0], quick)
        try await until("the cover comes in") { differs(first, try drawn(), in: corner) > 0 }
        let up = try drawn()
        let panel = switcher.panelFrame.insetBy(dx: 8, dy: 8)
        XCTAssertGreaterThan(panel.width, 100)
        XCTAssertGreaterThan(differs(bare, up, in: panel), 0)
        XCTAssertEqual(differs(first, up, in: panel), 0, "The panel is whole from its first frame")
        XCTAssertFalse(reachesThePage(panel.midX, panel.midY))
        XCTAssertFalse(reachesThePage(12, 12), "Up, a click beside the panel is the cover's")
        try await putAway()

        // The same three raised from the last, as they are once at rest.
        try await raise(from: ids[2], quick)
        let other = try drawn()
        try await putAway()

        // Going, held: seen on its way, neither whole nor gone.
        try await raise(from: ids[0], quick)
        Motion.testReveal = held
        switcher.cancel()
        try await until("fading, a click is the page's") {
            reachesThePage(panel.midX, panel.midY) && reachesThePage(12, 12)
        }
        try await until("the panel is seen going") { differs(up, try drawn(), in: panel) > 0 }
        XCTAssertGreaterThan(differs(bare, try drawn(), in: panel), 0, "It fades, and isn't gone at once")
        XCTAssertTrue(switcher.fading, "All that while it was fading")

        // Raised again in the middle of that: whole at once, though a reveal
        // still takes as long.
        try await raise(from: ids[2], held)
        XCTAssertEqual(differs(other, try drawn(), in: panel), 0, "Raised again while it fades, it is whole at once")
        XCTAssertFalse(reachesThePage(panel.midX, panel.midY))

        // Put away and raised in one turn, so the last fade ends under it.
        Motion.testReveal = quick
        switcher.cancel()
        XCTAssertTrue(switcher.fading)
        try await raise(from: ids[2], quick)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(switcher.visible, "The last fade's end takes nothing down")
        XCTAssertEqual(Set(switcher.cardFrames.keys), Set(ids), "and every card says where it is again")
        XCTAssertEqual(differs(other, try drawn(), in: panel), 0, "and is whole")
        XCTAssertFalse(reachesThePage(panel.midX, panel.midY))
        try await putAway()
        XCTAssertNil(switcher.board)
    }
}
