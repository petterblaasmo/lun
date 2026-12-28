import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Where a peek comes from (PeekOrigin): the press that asked for it, as a
/// share of the panel, and the middle for one nobody pressed for.
@MainActor
final class PeekOriginTests: XCTestCase {
    /// 800 by 600, from (300, 50) in the window.
    private let panel = CGRect(x: 300, y: 50, width: 800, height: 600)

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testAPressInsideThePanelIsItsShareOfIt() {
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 500, y: 200)).anchor(in: panel), UnitPoint(x: 0.25, y: 0.25))
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 300, y: 50)).anchor(in: panel), .topLeading)
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 1100, y: 650)).anchor(in: panel), .bottomTrailing)
    }

    /// A link in the page's margin lies outside the panel: the nearest
    /// point of the panel, never one outside it.
    func testAPressBesideThePanelIsTheNearestPointOfIt() {
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 210, y: 350)).anchor(in: panel), UnitPoint(x: 0, y: 0.5))
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 700, y: 690)).anchor(in: panel), UnitPoint(x: 0.5, y: 1))
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 1300, y: 10)).anchor(in: panel), .topTrailing)
    }

    func testNoPressIsTheMiddle() {
        XCTAssertEqual(PeekOrigin().anchor(in: panel), .center)
        XCTAssertEqual(PeekOrigin(last: nil).anchor(in: panel), .center)
        XCTAssertEqual(PeekOrigin(press: CGPoint(x: 500, y: 200)).anchor(in: .zero), .center, "a room not laid out yet")
    }

    func testAnOldPressWasForSomethingElse() {
        let at = CGPoint(x: 500, y: 200)
        XCTAssertEqual(PeekOrigin(last: (at, 100), now: 100.2).press, at)
        XCTAssertEqual(PeekOrigin(last: (at, 100), now: 101.9).press, at)
        XCTAssertNil(PeekOrigin(last: (at, 100), now: 102).press)
        XCTAssertNil(PeekOrigin(last: (at, 100), now: 160).press)
    }

    /// What is scaled is all the room a peek has: the point that stays put
    /// has to be the pressed one there too.
    func testThePointThatStaysPutIsTheOnePressed() {
        let room = CGRect(x: 208, y: 40, width: 1000, height: 700)
        let rest = PeekPanel.rest(in: room.size)
        let press = CGPoint(x: room.minX + rest.minX + 100, y: room.minY + rest.minY + 60)
        let share = PeekLayer.anchor(PeekOrigin(press: press), in: room)
        XCTAssertEqual(room.minX + share.x * room.width, press.x, accuracy: 0.001)
        XCTAssertEqual(room.minY + share.y * room.height, press.y, accuracy: 0.001)

        let middle = PeekLayer.anchor(PeekOrigin(), in: room)
        XCTAssertEqual(middle.x * room.width, rest.midX, accuracy: 0.001)
        XCTAssertEqual(middle.y * room.height, rest.midY, accuracy: 0.001)
    }

    /// The window's own last press, and what is said for a link menu's.
    func testAPeekRemembersThePressItWasAskedWith() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closePeek(); browser.closeAll() }
        let tab = browser.open(URL(string: "about:blank#one")!, foreground: true)
        let url = try XCTUnwrap(URL(string: "about:blank#peeked"))

        browser.lastPress = (CGPoint(x: 40, y: 50), CACurrentMediaTime())
        browser.peek(url, from: tab)
        XCTAssertEqual(browser.peekOrigin.press, CGPoint(x: 40, y: 50))
        XCTAssertNotNil(browser.lastPress, "a download's flight may still set off from it")
        browser.closePeek()

        browser.peek(url, from: tab, at: CGPoint(x: 7, y: 8))
        XCTAssertEqual(browser.peekOrigin.press, CGPoint(x: 7, y: 8), "where the menu was, not the click on the item")
        browser.closePeek()

        browser.lastPress = (CGPoint(x: 40, y: 50), CACurrentMediaTime() - 5)
        browser.peek(url, from: tab)
        XCTAssertNil(browser.peekOrigin.press, "not where the last peek was asked for either")
    }
}
