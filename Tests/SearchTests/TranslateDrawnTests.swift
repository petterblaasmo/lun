import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The Translate sign beside a tab's title, and the card it opens, in
/// every state a translation has: drawn off screen, light and dark, in a
/// borderless window far off every screen. The card is drawn on a float
/// of its own, as the popover it hangs in doesn't draw off screen.
/// LUN_PICTURES keeps the pictures, one pair per state.
@MainActor
final class TranslateDrawnTests: XCTestCase {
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

    private static let states: [(String, TranslationMark)] = [
        ("starting", TranslationMark(from: nil, to: "en", phase: .working)),
        ("translating", TranslationMark(from: "no", to: "en", phase: .working)),
        ("translated", TranslationMark(from: "no", to: "en", phase: .done)),
        ("failed", TranslationMark(from: "no", to: "en", phase: .failed(
            "Norwegian wasn't translated. The language may still need to be downloaded, in System Settings › General › Language & Region › Translation Languages"))),
        ("unknown", TranslationMark(from: nil, to: "en", phase: .failed("Lun couldn't tell which language this page is in"))),
        ("unavailable", TranslationMark(from: "no", to: "en", phase: .failed("Norwegian to English can't be translated on this Mac"))),
    ]

    /// What each state says, and its one thing to do.
    func testEachStateSaysThePairAndItsAction() {
        let states = Dictionary(uniqueKeysWithValues: Self.states)
        XCTAssertEqual(TranslateMenu.pair(states["translated"]!), "Norwegian → English")
        XCTAssertEqual(TranslateMenu.pair(states["starting"]!), "Into English")
        XCTAssertEqual(TranslateMenu.eyebrow(states["translating"]!), "Translating…")
        XCTAssertEqual(TranslateMenu.eyebrow(states["translated"]!), "Translated")
        XCTAssertEqual(TranslateMenu.eyebrow(states["failed"]!), "Not translated")
        XCTAssertEqual(TranslateMenu.eyebrow(states["unavailable"]!), "Can't translate")
        XCTAssertFalse(TranslateMenu.lasting("Lun couldn't tell which language this page is in"))
        XCTAssertTrue(TranslateMenu.lasting("This page is already in English"))
        XCTAssertTrue(TranslateMenu.lasting("Translate Page needs macOS 15 or later"))
    }

    func testEveryStateDraws() async throws {
        _ = NSApplication.shared
        for (name, mark) in Self.states {
            let tab = Search.Tab(bench: true)
            tab.translation = mark
            try await draw("translate-\(name)", tab: tab)
        }
    }

    private func picture(_ tab: Search.Tab) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TranslateSign(tab: tab, shown: true)
                Text(verbatim: "Sju fjorder verdt fergen")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 10)
            .frame(width: 220, height: 30, alignment: .leading)
            .background(Palette.wash, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            TranslateMenu(tab: tab) {}
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .elevated(.float, in: RoundedRectangle(cornerRadius: 12, style: .continuous), fill: Palette.ground)
        }
        .padding(32)
        .background(Palette.frame)
    }

    private func draw(_ name: String, tab: Search.Tab) async throws {
        for dark in [false, true] {
            let host = NSHostingView(rootView: picture(tab))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: host.frame.size),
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
            guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                  let png = rep.representation(using: .png, properties: [:]) else { continue }
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
    }
}
