import AppKit
import Combine
import SwiftUI
import XCTest
@testable import Search

/// A drag on a space's colour picker costs a step of the picker and the
/// washes, not of the window: the steps never reach the browser's list
/// (LookDraft), and the grain's layer keeps its pattern however far the
/// Grain or the Strength is pulled (GrainTiles). Each step drew the whole
/// window, and tiled the grain again on the CPU, before (Tests/look_pace.py).
@MainActor
final class LookDragTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func browser() -> (Browser, UUID, () -> Void) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let previous = browser.prefs.usesSpaces
        browser.prefs.usesSpaces = true
        let id = browser.space.id
        let was = browser.spaces
        return (browser, id, {
            browser.spaces = was
            browser.writeSpaces()
            browser.prefs.usesSpaces = previous
            browser.closeAll()
        })
    }

    /// Every step of a drag is followed by the window's look, and none of
    /// them is heard by what watches the browser; let go, it is heard once
    /// and written.
    func testADragIsHeardOnceWhenLetGo() throws {
        let (browser, id, done) = browser()
        defer { done() }
        browser.chooseLook(id, .preset(1))
        func written() -> Space? { Spaces.read(profile: browser.profileID).first { $0.id == id } }
        var heard = 0
        let watch = browser.objectWillChange.sink { _ in heard += 1 }
        defer { watch.cancel() }

        for step in 0..<20 {
            let amount = 0.05 + Double(step) * 0.04
            browser.setSpaceGrain(id, to: amount, writes: false)
            browser.setSpaceStrength(id, to: SpaceStrength(snapping: 0.2 + Double(step) * 0.03), writes: false)
            browser.setSpacePoints(id, to: ["#E8A0A0", "#8FB8F0", OKLab(lightness: 0.7, chroma: 0.1, hue: Double(step) * 18).hex],
                                   writes: false)
            browser.setSpaceAngle(id, to: Double(step) * 9, writes: false)
            XCTAssertEqual(browser.washGrain, SpaceGrain(amount).amount, accuracy: 0.0001, "the window follows the knob")
        }
        XCTAssertEqual(heard, 0, "no step was heard by the window")
        XCTAssertEqual(browser.space.fieldColours.count, 3)
        XCTAssertEqual(browser.spaces.first { $0.id == id }?.gradient?.colours.count, 2, "the list waits for the drag")
        XCTAssertEqual(written()?.gradient?.colours.count, 2, "nothing written while it is held")

        browser.writeSpaces()
        XCTAssertGreaterThan(heard, 0, "let go, the window hears it")
        XCTAssertEqual(browser.spaces.first { $0.id == id }?.gradient?.colours.count, 3)
        XCTAssertEqual(written()?.gradient?.angle, 171)
        XCTAssertEqual(written()?.washGrain ?? 0, SpaceGrain(0.81).amount, accuracy: 0.0001)
        XCTAssertNil(browser.lookDraft.space, "the draft is done with")
    }

    /// A look chosen while a drag's draft is still about (a drag that was
    /// never let go) wins over it.
    func testALookChosenWinsOverAStrayDraft() {
        let (browser, id, done) = browser()
        defer { done() }
        browser.chooseLook(id, .preset(1))
        browser.setSpaceGrain(id, to: 0.9, writes: false)
        XCTAssertNotNil(browser.lookDraft.space)
        browser.chooseLook(id, .preset(7))
        XCTAssertNil(browser.lookDraft.space)
        XCTAssertEqual(browser.space.lookChoice, .preset(7))
    }

    /// The grain's layer is given its pattern once: pulling the Grain up to
    /// the old switch's amount, or the Strength anywhere, changes only its
    /// opacity. Past that amount the grains grow, and the pattern with them.
    func testPullingTheGrainKeepsItsPattern() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 300),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.contentView = nil; window.close() }
        let host = NSHostingView(rootView: GrainLayer(amount: 0.05, strength: .rich))
        window.contentView = host
        window.orderFrontRegardless()
        func show(_ amount: Double, _ strength: SpaceStrength = .rich) {
            host.rootView = GrainLayer(amount: amount, strength: strength)
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        show(0.05)
        let first = Grain.laid
        XCTAssertGreaterThan(first, 0, "laid once")
        for step in 1...20 {
            show(0.05 + Double(step) * 0.0125, SpaceStrength(snapping: Double(step) / 20))
        }
        XCTAssertEqual(Grain.laid, first, "an opacity, not a pattern")
        show(1)
        XCTAssertGreaterThan(Grain.laid, first, "coarser grains, a coarser pattern")
    }
}
