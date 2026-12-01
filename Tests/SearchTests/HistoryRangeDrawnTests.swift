import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Clear History's choice of how far back, drawn: the question the History
/// menu and Settings ask with, and History's own clearing card, in a
/// borderless window far off every screen. LUN_PICTURES keeps the pictures.
@available(macOS 15.4, *)
@MainActor
final class HistoryRangeDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func keep(_ rep: NSBitmapImageRep, _ name: String, dark: Bool) throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    func testTheQuestionOffersTheFourRangesUnderItsWords() async throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            let question = HistoryClearing.made()
            XCTAssertEqual(question.choice?.options, HistoryRange.allCases.map(\.title))
            XCTAssertEqual(question.choice?.label, "Clear:")
            XCTAssertEqual([question.confirm, question.cancel], ["Clear", "Cancel"])
            let host = NSHostingView(rootView: QuestionCard(question: question).background(Palette.frame))
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 420, height: 300),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.setContentSize(host.fittingSize)
            window.orderFrontRegardless()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            XCTAssertGreaterThan(rep.size.height, 100)
            try keep(rep, "clear-history-question", dark: dark)
        }
    }

    func testHistorysClearingCardHasTheRangeBesideClear() async throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.recalling = true
        browser.recallMode = .clearing
        for dark in [false, true] {
            let host = NSHostingView(rootView: HistoryPanel(browser: browser).environment(\.asTab, true)
                .frame(width: 900, height: 440).background(Palette.ground))
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 900, height: 440),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try keep(rep, "history-clearing", dark: dark)
        }
    }
}
