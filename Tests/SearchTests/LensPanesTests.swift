import SwiftUI
import XCTest
@testable import Search

/// The panes of Liquid Glass under the live tab (LensPanes): which there
/// are, and the way each comes and goes.
@MainActor
final class LensPanesTests: XCTestCase {
    private var reduce: Bool?
    private var instant = false
    private let up = CGRect(x: 0, y: 0, width: 200, height: 36)
    private let down = CGRect(x: 0, y: 111, width: 200, height: 36)

    override func setUp() async throws {
        (reduce, instant) = (Motion.testReduceMotion, Motion.instant)
        (Motion.testReduceMotion, Motion.instant) = (false, false)
    }

    override func tearDown() async throws {
        (Motion.testReduceMotion, Motion.instant) = (reduce, instant)
    }

    func testTheTabPickedGetsAPaneFromTheLastTabsSide() async throws {
        let panes = LensPanes()
        panes.aim(up, tab: "a", space: 1)
        XCTAssertEqual(panes.all.map(\.from), [nil], "simply there the first time")
        panes.aim(down, tab: "b", space: 1)
        XCTAssertEqual(panes.all.map(\.tab), ["a", "b"])
        XCTAssertEqual(panes.all[0].leaving, CGSize(width: 0, height: 1), "the old one drifts down")
        XCTAssertEqual(panes.all[0].left, up, "from where it was")
        XCTAssertEqual(panes.all[1].from, CGSize(width: 0, height: -1), "the new one comes from above")
        try await Task.sleep(for: .seconds(Motion.lensGone + 0.2))
        XCTAssertEqual(panes.all.map(\.tab), ["b"], "and the old one is taken away")
    }

    func testAScrollMakesNoPane() {
        let panes = LensPanes()
        panes.aim(up, tab: "a", space: 1)
        let before = panes.all
        panes.aim(down, tab: "a", space: 1)
        XCTAssertEqual(panes.all, before)
        XCTAssertEqual(panes.rect, down)
    }

    func testAnotherSpaceAndReduceMotionHaveItSimplyThere() {
        let panes = LensPanes()
        panes.aim(up, tab: "a", space: 1)
        panes.aim(down, tab: "b", space: 2)
        XCTAssertEqual(panes.all.map(\.tab), ["b"])
        XCTAssertNil(panes.all[0].from)
        Motion.testReduceMotion = true
        panes.aim(up, tab: "c", space: 2)
        XCTAssertEqual(panes.all.map(\.tab), ["c"])
        XCTAssertNil(panes.all[0].from)
        panes.leave()
        XCTAssertTrue(panes.all.isEmpty)
    }

    func testTabsGoneThroughQuicklyLeaveNoTrail() {
        let panes = LensPanes()
        for tab in 0..<8 {
            panes.aim(CGRect(x: 0, y: CGFloat(tab) * 37, width: 200, height: 36), tab: tab, space: 1)
        }
        XCTAssertLessThanOrEqual(panes.all.count, 3)
        XCTAssertEqual(panes.all.filter { $0.leaving == nil }.map(\.tab), [7])
    }

    /// A pin picked: the pane fades. Back again, with nowhere to come from,
    /// it settles where it is.
    func testLeavingForAPinAndComingBack() {
        let panes = LensPanes()
        panes.aim(up, tab: "a", space: 1)
        panes.leave()
        XCTAssertEqual(panes.all.map(\.leaving), [.zero])
        panes.aim(up, tab: "a", space: 1)
        XCTAssertEqual(panes.all.last?.from, .zero)
        XCTAssertNil(panes.all.last?.leaving)
    }

    func testTheWayIsAlongTheRowsOrTheStrip() {
        XCTAssertEqual(LensPanes.way(from: down, to: up), CGSize(width: 0, height: -1))
        XCTAssertEqual(LensPanes.way(from: up, to: up.offsetBy(dx: 300, dy: 0)), CGSize(width: 1, height: 0))
        XCTAssertEqual(LensPanes.way(from: up, to: up), .zero)
    }
}
