import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The line at the foot of the window while nothing can be saved
/// (SavingLine.swift). When it comes and goes is DiskFailureTests'.
@MainActor
final class SavingLineTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws {
        SavingTrouble.shared.follow(nil)
        try await super.tearDown()
    }

    /// The height of a stack of a 10-point box and the line, as the window
    /// (ContentView.bars) and the small window (LittleView) stack them.
    private func height(spacing: CGFloat, under: CGFloat) -> CGFloat {
        let host = NSHostingView(rootView: VStack(spacing: spacing) {
            Color.clear.frame(width: 10, height: 10)
            SavingLine().padding(.bottom, under)
        })
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testItTakesNoRoomUntilThereIsSomethingToSay() {
        XCTAssertEqual(height(spacing: 8, under: 0), 10, "The lines over it stay where they always were")
        XCTAssertEqual(height(spacing: 0, under: 24), 10)
        SavingTrouble.shared.follow(.full)
        XCTAssertEqual(height(spacing: 8, under: 0), 10 + 8 + 26)
    }

    func testWhatItSays() {
        XCTAssertEqual(Disk.Trouble.full.words, "Lun can't save: the disk is full")
        XCTAssertEqual(Disk.Trouble.other.words, "Lun can't save its tabs and history")
    }
}
