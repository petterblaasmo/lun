import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A tab's cross answers the pointer on it, not only the pointer on the tab.
/// Drawn offscreen in an NSHostingView that is never put in a window.
@MainActor
final class TabCrossTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The greatest change in grey between the cross at rest and with the
    /// pointer on it, over `ground`.
    private func step(_ face: @escaping (Bool) -> CrossFace, ground: Color, dark: Bool) throws -> CGFloat {
        let side = 30
        func draw(_ over: Bool) throws -> NSBitmapImageRep {
            let frame = NSRect(x: 0, y: 0, width: side, height: side)
            let host = NSHostingView(rootView: face(over).frame(width: 30, height: 30).background(ground))
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.frame = frame
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: frame))
            host.cacheDisplay(in: frame, to: rep)
            return rep
        }
        let rest = try draw(false), over = try draw(true)
        // On the key above the glyph, where only the key's grey shows.
        let y = rest.pixelsHigh / 2 - rest.pixelsHigh * 11 / 60, x = rest.pixelsWide / 2
        let a = try XCTUnwrap(rest.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        let b = try XCTUnwrap(over.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
        return abs(a.redComponent - b.redComponent)
    }

    func testTheKeyShowsUnderThePointer() throws {
        let key = CrossKey.fitted(height: 28, middle: 14.5)
        for dark in [false, true] {
            for (under, ground) in [("live", Palette.wash), ("hover", Palette.hover)] {
                XCTAssertGreaterThan(try step({ CrossFace(symbol: "xmark", key: key, over: $0) }, ground: ground, dark: dark), 0.06,
                                     "\(under), \(dark ? "dark" : "light")")
            }
        }
    }

    /// As far from the tab's end as from its top, its corners nested in the
    /// tab's, and clear of the room a title is given.
    func testTheKeyIsSetEvenlyIntoTheTabsEnd() {
        for height: CGFloat in [28, 30, 32, 36] {
            let key = CrossKey.fitted(height: height, middle: 14.5)
            let top = (height - key.side) / 2
            let drawn = 14.5 - key.shift
            XCTAssertEqual(drawn - key.side / 2, top, accuracy: 0.01, "\(height): its end as its top")
            XCTAssertEqual(key.end, drawn + key.side / 2, accuracy: 0.01)
            XCTAssertEqual(key.corner, max(6, 10 - top), accuracy: 0.01)
            XCTAssertLessThanOrEqual(key.end, 36, "clear of a title across the top")
        }
        XCTAssertEqual(CrossKey.fitted(height: 40, middle: 14.5).end, 31, "a roomy row's no further in")
    }

    /// The real bar and column, the pointer brought in over them: on the tab
    /// the cross is at rest, on the cross it answers, and off it again it
    /// goes back.
    func testThePointerOnTheCrossChangesItAndOffItPutsItBack() async throws {
        let prefs = Shared.prefs
        let policy = NSApplication.shared.activationPolicy()
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.addressLine)
        NSApp.setActivationPolicy(.prohibited)
        defer {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.addressLine) = previous
            NSApp.setActivationPolicy(policy)
        }
        prefs.usesTabGroups = false
        prefs.splitView = false
        prefs.listsPins = false
        prefs.roomyTabs = false
        prefs.addressLine = false
        for column in [false, true] {
            prefs.defaultSidebar = column
            let browser = Browser(record: WindowRecord())
            defer { browser.closeAll() }
            for word in ["one", "two", "three"] {
                if browser.tabs.last?.isBlank == false { browser.newTab() }
                browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
            }
            let strip = prefs.defaultLayout.strip
            let size = column ? NSSize(width: 250, height: 500) : NSSize(width: 900, height: strip)
            for dark in [false, true] {
                let name = "\(column ? "column" : "top")-\(dark ? "dark" : "light")"
                let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.alphaValue = 0
                window.ignoresMouseEvents = true
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let root = column ? AnyView(SideBar(browser: browser, prefs: prefs)) : AnyView(TabBar(browser: browser))
                let host = NSHostingView(rootView: root.background(Palette.ground))
                window.contentView = host
                window.orderFrontRegardless()
                defer { window.contentView = nil; window.close() }
                try await Task.sleep(for: .milliseconds(500))

                // The second tab: a tab behind, in the middle of its run.
                let row = column ? NSPoint(x: 70, y: size.height - strip - 44) : NSPoint(x: 380, y: strip / 2)
                let cross = column ? NSPoint(x: size.width - 24, y: row.y) : try XCTUnwrap(secondCross(in: host))
                func look(_ point: NSPoint) async throws -> Data {
                    // Out and in again at the new place: SwiftUI takes these
                    // from an event only when it names its tracking area, and
                    // a made-up move can't.
                    for type in [NSEvent.EventType.mouseExited, .mouseEntered] {
                        for area in host.trackingAreas where area.owner === host {
                            let number = Int(bitPattern: Unmanaged.passUnretained(area).toOpaque())
                            let event = try XCTUnwrap(NSEvent.enterExitEvent(
                                with: type, location: type == .mouseExited ? NSPoint(x: -50, y: -50) : point, modifierFlags: [],
                                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                context: nil, eventNumber: 0, trackingNumber: number, userData: nil))
                            type == .mouseExited ? host.mouseExited(with: event) : host.mouseEntered(with: event)
                        }
                        try await Task.sleep(for: .milliseconds(300))
                    }
                    // The cross and a little round it.
                    let around = NSRect(x: cross.x - 13, y: host.isFlipped ? size.height - cross.y - 13 : cross.y - 13, width: 26, height: 26)
                    let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: around))
                    host.cacheDisplay(in: around, to: rep)
                    return try XCTUnwrap(rep.tiffRepresentation)
                }
                let onTab = try await look(row)
                let onCross = try await look(cross)
                let offAgain = try await look(row)
                XCTAssertNotEqual(onTab, onCross, "\(name): the cross answers")
                XCTAssertEqual(onTab, offAgain, "\(name): and goes back")
            }
        }
    }

    /// The middle of the second tab's cross, in the window's terms.
    private func secondCross(in host: NSView) -> NSPoint? {
        var found: [NSPoint] = []
        func walk(_ view: NSView) {
            if view is CloseClick.Cross { found.append(view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)) }
            view.subviews.forEach(walk)
        }
        walk(host)
        found.sort { $0.x < $1.x }
        return found.count > 1 ? found[1] : nil
    }
}
