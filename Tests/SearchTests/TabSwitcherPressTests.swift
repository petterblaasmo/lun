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
        var count = 0
        for y in max(0, Int(frame.minY * scale))..<min(a.pixelsHigh, Int(frame.maxY * scale)) {
            for x in max(0, Int(frame.minX * scale))..<min(a.pixelsWide, Int(frame.maxX * scale)) {
                guard let p = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent)
                    + abs(p.blueComponent - q.blueComponent) > 0.06 { count += 1 }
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
    /// again, with its cards where they say. A busy Mac can be past the fade
    /// before the test has looked: then it is raised and put away again.
    func testOnlyTheCoverFadesInAndNothingFadingTakesAClick() async throws {
        _ = NSApplication.shared
        let was = (Motion.instant, Motion.testReduceMotion)
        // Reduce Motion keeps a fade: CI's Macs have it on.
        (Motion.instant, Motion.testReduceMotion) = (false, true)
        defer { (Motion.instant, Motion.testReduceMotion) = was }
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

        func pause(_ milliseconds: Int) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }
        func drawn() throws -> NSBitmapImageRep {
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            return rep
        }
        func raise(from current: Search.Tab.ID) {
            switcher.step(row: ids, current: current, backwards: false)
            switcher.step(row: ids, current: current, backwards: false)
        }
        /// What a click there lands on is the page (points, from the top left).
        func reachesThePage(_ x: CGFloat, _ y: CGFloat) -> Bool {
            let point = NSPoint(x: x, y: host.isFlipped ? y : size.height - y)
            return host.hitTest(host.convert(point, to: host.superview)) is Under.Page
        }
        let corner = CGRect(x: 4, y: 4, width: 20, height: 20)

        try await pause(100)
        XCTAssertTrue(reachesThePage(12, 12), "Nothing up: the page's")
        var seen = (coming: false, going: false, again: false)
        for _ in 0..<12 where !(seen.coming && seen.going && seen.again) {
            raise(from: ids[0])
            try await pause(16)
            let first = try drawn()
            try await pause(400)
            let up = try drawn()
            let panel = switcher.panelFrame.insetBy(dx: 8, dy: 8)
            XCTAssertGreaterThan(panel.width, 100)
            XCTAssertEqual(Set(switcher.cardFrames.keys), Set(ids))
            XCTAssertEqual(differs(first, up, in: panel), 0, "The panel is whole from its first frame")
            if differs(first, up, in: corner) > 0 { seen.coming = true }
            XCTAssertFalse(reachesThePage(panel.midX, panel.midY))
            XCTAssertFalse(reachesThePage(12, 12), "Up, a click beside the panel is the cover's")

            switcher.cancel()
            try await pause(16)
            let onPanel = reachesThePage(panel.midX, panel.midY), beside = reachesThePage(12, 12)
            if switcher.fading {
                XCTAssertTrue(onPanel && beside, "Fading, a click is the page's: \(onPanel), \(beside)")
            }
            // The first frame of the fade is still whole, so it is pictured
            // until it is over, and looked at after: telling two pictures
            // apart takes a slow Mac longer than the whole fade. Seen going
            // once, it is raised again sooner the next time round.
            var going: [NSBitmapImageRep] = []
            while switcher.fading, !seen.going, going.count < 12 {
                going.append(try drawn())
                try await pause(8)
            }
            if going.contains(where: { differs($0, up, in: panel) > 0 }) { seen.going = true }

            let fading = switcher.fading
            raise(from: ids[2])
            XCTAssertTrue(switcher.visible)
            try await pause(16)
            let again = try drawn()
            try await pause(250)
            if fading {
                XCTAssertEqual(differs(again, try drawn(), in: panel), 0, "Raised again while it fades, it is whole at once")
                seen.again = true
            }
            XCTAssertTrue(switcher.visible, "The last fade's end takes nothing down")
            XCTAssertEqual(Set(switcher.cardFrames.keys), Set(ids), "and every card says where it is again")
            XCTAssertFalse(reachesThePage(panel.midX, panel.midY))
            switcher.cancel()
            try await pause(400)
            XCTAssertNil(switcher.board)
            XCTAssertTrue(reachesThePage(panel.midX, panel.midY))
        }
        XCTAssertTrue(seen.coming, "The cover was never seen coming in")
        XCTAssertTrue(seen.going, "The panel was never seen going")
        XCTAssertTrue(seen.again, "It was never raised while it faded")
    }
}
