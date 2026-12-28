import XCTest
@testable import Search

/// Which rows of a group several screens tall are made (SideBar.groupRows):
/// those in sight and round the tab in front, the rest their room alone.
@MainActor
final class GroupWindowTests: XCTestCase {
    private let ids = (0..<100).map { _ in UUID() }

    private func pieces(_ steps: [CGFloat], top: CGFloat = 0, bands: [(CGFloat, CGFloat)]?, kept: [Int] = []) -> [SideBar.Piece] {
        SideBar.pieces(ids: Array(ids.prefix(steps.count)), steps: steps, top: top, bands: bands, kept: kept)
    }

    func testASmallerGroupStaysWholeAsTheWindowGrows() {
        XCTAssertTrue(SideBar.groupIsWindowed(height: 3000, room: 500))
        XCTAssertFalse(SideBar.groupIsWindowed(height: 3000, room: 900))
        let all = pieces([30, 58, 30], top: 100, bands: nil)
        XCTAssertEqual(all.map(\.lines), [0..<1, 1..<2, 2..<3])
        XCTAssertTrue(all.allSatisfy(\.made))
    }

    func testPairsAndTheRowsBetweenTwoBandsKeepTheirRoom() {
        // Tops at 100, 130, 188, 218, 248 and 306. Only part of the pair at
        // 130 is in sight; the tab in front is in the other band.
        let drawn = pieces([30, 58, 30, 30, 58, 30], top: 100, bands: [(180, 191), (270, 300)])
        XCTAssertEqual(drawn.map(\.lines), [0..<1, 1..<2, 2..<3, 3..<4, 4..<5, 5..<6])
        XCTAssertEqual(drawn.map(\.made), [false, true, true, false, true, false])
    }

    func testWithTheHeadingAloneInSightTheRowsAreOneRoom() {
        let drawn = pieces([30, 58, 30], top: 100, bands: [(0, 90)])
        XCTAssertEqual(drawn.map(\.lines), [0..<3])
        XCTAssertEqual(drawn.map(\.made), [false])
    }

    func testARowInTwoBandsIsMadeOnceAndTheHeldOneAlways() {
        let drawn = pieces(Array(repeating: 30, count: 100), bands: [(125, 172), (152, 205)], kept: [90])
        XCTAssertEqual(drawn.filter(\.made).map(\.lines.lowerBound), [4, 5, 6, 90])
        XCTAssertEqual(drawn.filter { !$0.made }.map(\.lines), [0..<4, 7..<90, 91..<100])
        // Each piece is named for itself, a room apart from its first row.
        XCTAssertEqual(Set(drawn.map(\.id)).count, drawn.count)
        XCTAssertFalse(drawn.contains { !$0.made && $0.id == AnyHashable(ids[$0.lines.lowerBound]) })
    }
}
