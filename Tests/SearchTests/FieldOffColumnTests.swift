import XCTest
@testable import Search

/// ⌘T's, ⌘L's and an empty tab's field stand in the middle of the page
/// beside the column, and never over the column (#1286).
final class FieldOffColumnTests: XCTestCase {
    /// The field's left and right edges on a window this wide.
    private func edges(_ window: CGFloat, clear: CGFloat, far: CGFloat = 8, onRight: Bool = false) -> (CGFloat, CGFloat) {
        let place = Omnibox.place(across: window, clear: clear, far: far, onRight: onRight)
        let left = (window - place.width) / 2 + place.shift
        return (left, left + place.width)
    }

    func testWideWindowPutsTheFieldInTheMiddleOfThePage() {
        for onRight in [false, true] {
            let place = Omnibox.place(across: 1400, clear: 240, far: 8, onRight: onRight)
            XCTAssertEqual(place.width, Omnibox.width)
            let (left, right) = edges(1400, clear: 240, onRight: onRight)
            XCTAssertEqual(left - (onRight ? 8 : 240), 1400 - (onRight ? 240 : 8) - right, accuracy: 0.001)
        }
    }

    func testNoColumnKeepsTheFieldInTheMiddle() {
        let place = Omnibox.place(across: 700, clear: 0)
        XCTAssertEqual(place.width, Omnibox.width(in: CGSize(width: 700, height: 0)))
        XCTAssertEqual(place.shift, 0)
    }

    func testNarrowWindowNeverCoversTheColumn() {
        for window in stride(from: CGFloat(400), through: 1400, by: 10) {
            for clear in [CGFloat(60), 240, 320] where window - clear > 100 {
                let (left, right) = edges(window, clear: clear)
                XCTAssertGreaterThanOrEqual(left, clear + 14 - 0.001, "left column, window \(window), column \(clear)")
                XCTAssertLessThanOrEqual(right, window - 8 - 14 + 0.001, "left column, window \(window), column \(clear)")
                let (l, r) = edges(window, clear: clear, onRight: true)
                XCTAssertLessThanOrEqual(r, window - clear - 14 + 0.001, "right column, window \(window), column \(clear)")
                XCTAssertGreaterThanOrEqual(l, 8 + 14 - 0.001, "right column, window \(window), column \(clear)")
            }
        }
    }

    /// Narrowed all the way, it is as far in from the page's two edges.
    func testNarrowedItSitsInTheMiddleOfThePage() {
        let (left, right) = edges(700, clear: 240)
        XCTAssertEqual(left - 240, 700 - 8 - right, accuracy: 0.001)
    }

    /// Narrowing the window moves the field by a little at a time, never in
    /// a jump from the middle to beside the column.
    func testTheFieldMovesWithoutAJump() {
        var last = edges(1400, clear: 240)
        for window in stride(from: CGFloat(1399), through: 500, by: -1) {
            let now = edges(window, clear: 240)
            XCTAssertLessThanOrEqual(abs(now.0 - last.0), 1.001, "window \(window)")
            XCTAssertLessThanOrEqual(abs(now.1 - last.1), 1.001, "window \(window)")
            last = now
        }
    }
}
