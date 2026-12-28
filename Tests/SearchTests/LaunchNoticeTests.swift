import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The line about how the last launches went (LaunchNotice.swift).
@MainActor
final class LaunchNoticeTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var crash: CrashReport {
        get throws { try XCTUnwrap(CrashReport(CrashReportTests.ips(), process: "Lun", bundle: "com.lunbrowser.lun")) }
    }

    func testTheLineGoesOnceSentOrPutAwayAndStaysWhenOnlyRead() throws {
        let notice = LaunchNotice.shared
        defer { notice.setForTest() }
        notice.setForTest(crash: try crash)
        XCTAssertEqual(notice.shown, .crashed)
        XCTAssertEqual(notice.shown?.line, "Lun closed unexpectedly last time.")
        notice.putAway()
        XCTAssertNil(notice.shown)
        // How this launch came up is said first, and the crash after it.
        notice.setForTest(careful: true, crash: try crash)
        XCTAssertEqual(notice.shown, .careful)
        notice.putAway()
        XCTAssertEqual(notice.shown, .crashed)
        notice.putAway()
        XCTAssertNil(notice.shown)
    }

    /// In a column as narrow as it goes the words take more lines, and with
    /// nothing to say neither the card nor the pill takes any room.
    func testTheLineIsDrawnAsTallAsItsWords() throws {
        let prefs = Shared.prefs, notice = LaunchNotice.shared
        defer { notice.setForTest() }
        func size(_ width: CGFloat, icons: Bool = false) -> NSSize {
            let host = NSHostingView(rootView: LaunchNoticeRow(prefs: prefs, icons: icons).frame(width: width))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize
        }
        XCTAssertEqual(size(232).height, 0, "nothing to say, no room taken")
        notice.setForTest(crash: try crash)
        let crashed = size(Metrics.side - 2 * Metrics.sideInset)
        XCTAssertGreaterThan(crashed.height, 50)
        XCTAssertGreaterThan(size(Metrics.sideMin - 2 * Metrics.sideInset).height, crashed.height, "over more lines, not cut off")
        XCTAssertEqual(size(Metrics.sideMin - 2 * Metrics.sideInset).width, Metrics.sideMin - 2 * Metrics.sideInset, accuracy: 0.5, "and no wider")
        XCTAssertLessThan(size(48, icons: true).height, 40)
        notice.setForTest(careful: true)
        XCTAssertGreaterThan(size(Metrics.side - 2 * Metrics.sideInset).height, crashed.height)
        let pill = NSHostingView(rootView: LaunchNoticePill())
        pill.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(pill.fittingSize.width, 80)
        notice.setForTest()
        let none = NSHostingView(rootView: LaunchNoticePill())
        none.layoutSubtreeIfNeeded()
        XCTAssertEqual(none.fittingSize.width, 0)
    }
}
