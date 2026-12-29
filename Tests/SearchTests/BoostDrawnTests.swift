import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Boost, drawn: the site controls at rest and boosted, each part of its
/// panel, and its row in the site card, light and dark, in a borderless
/// window far off every screen. LUN_PICTURES keeps the pictures.
@MainActor
final class BoostDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private let host = "boost-drawn.example"
    private let quiet = "quiet-drawn.example"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.boosting = nil; browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        Shared.curtain.restoreAll(on: host)
        SiteStyles.shared.remove(on: host)
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    private func keep(_ rep: NSBitmapImageRep, _ name: String, dark: Bool) throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    /// A browser on `site`, with three things hidden and a Boost on `host`.
    private func browser(on site: String) throws -> (Browser, Search.Tab) {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: "https://\(site)/")), title: "Site")
        browser.select(tab)
        return (browser, tab)
    }

    private func dress() {
        let curtain = Shared.curtain
        curtain.restoreAll(on: host)
        curtain.hide(Veil(selector: "#cookies", label: "Cookie banner", note: "1280×96 · bottom centre", date: Date()), on: host)
        curtain.hide(Veil(selector: "#promo", label: "Newsletter sign-up", note: "420×300 · middle right", date: Date()), on: host)
        curtain.hide(Veil(selector: "aside.related", label: "Related stories", note: "300×1200 · top right", date: Date()), on: host)
        SiteStyles.shared.set(Boost(name: "Vibes", colour: Tint(hue: 320, saturation: 0.55, brightness: 0.6, contrast: 0.45, turn: 40),
                                    dark: true, font: .georgia, size: 110, textCase: .lower,
                                    css: "article p {\n  line-height: 1.7;\n  max-width: 38em;\n}"), on: host)
    }

    private func draw<V: View>(_ view: V, size: CGSize, name: String, dark: Bool) async throws -> NSBitmapImageRep {
        let root = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Palette.frame))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = root
        window.orderFrontRegardless()
        windows.append(window)
        try await waitToLookRight(.milliseconds(500), keptIn: "LUN_PICTURES")
        root.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: rep)
        try keep(rep, name, dark: dark)
        return rep
    }

    /// Boost has no button of its own: the site controls wear a dot in
    /// the space's colour for a boosted site, the puzzle beside them.
    func testTheSiteControlsAtRestAndBoosted() async throws {
        dress()
        Shared.curtain.restoreAll(on: quiet)
        SiteStyles.shared.remove(on: quiet)
        let (lit, litTab) = try browser(on: host)
        let (still, stillTab) = try browser(on: quiet)
        XCTAssertTrue(BoostDoor.strong(host, curtain: Shared.curtain, styles: .shared))
        XCTAssertFalse(BoostDoor.strong(quiet, curtain: Shared.curtain, styles: .shared))
        XCTAssertTrue(SiteDoor.boosted(litTab, curtain: Shared.curtain, styles: .shared))
        XCTAssertFalse(SiteDoor.boosted(stillTab, curtain: Shared.curtain, styles: .shared))
        for dark in [false, true] {
            for (browser, tab, name) in [(still, stillTab, "site-controls-rest"), (lit, litTab, "site-controls-boosted")] {
                let row = HStack(spacing: 2) {
                    SiteDoor(browser: browser, tab: tab) {}
                    Door(icon: "puzzlepiece.extension", help: "Extensions", nudge: 1) {}
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(Palette.ground)
                .environment(\.greys, .white)
                let rep = try await draw(row, size: CGSize(width: 84, height: 36), name: name, dark: dark)
                XCTAssertGreaterThan(rep.pixelsWide, 0)
            }
        }
    }

    /// The panel, its finer colour open, and each page it opens; and the
    /// panel for a site with no Boost yet.
    func testEachPartOfThePanel() async throws {
        dress()
        SiteStyles.shared.remove(on: quiet)
        let (boosted, _) = try browser(on: host)
        let (fresh, _) = try browser(on: quiet)
        let tall: [BoostPanel.Section: CGFloat] = [.main: 800, .advanced: 920, .zap: 420, .code: 420, .share: 520]
        for dark in [false, true] {
            for section in BoostPanel.Section.allCases {
                boosted.boostSection = section
                let panel = BoostPanel(browser: boosted, host: host)
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                let size = CGSize(width: BoostPlace.wide + 48, height: tall[section] ?? 600)
                let rep = try await draw(panel, size: size, name: "boost-\(section.rawValue)", dark: dark)
                XCTAssertGreaterThan(rep.pixelsHigh, 0)
            }
            fresh.boostSection = .main
            let empty = BoostPanel(browser: fresh, host: quiet)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            _ = try await draw(empty, size: CGSize(width: BoostPlace.width + 48, height: 800), name: "boost-new", dark: dark)
        }
    }

    /// The faces, one of them chosen, larger than the panel draws them.
    func testTheFaceGrid() async throws {
        for dark in [false, true] {
            let grid = FaceGrid(chosen: .georgia) { _ in }
                .frame(width: 236)
                .padding(16)
                .scaleEffect(2, anchor: .topLeading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            _ = try await draw(grid, size: CGSize(width: 536, height: 400), name: "boost-faces", dark: dark)
        }
    }

    /// Opening a Boost file: the card that asks.
    func testTheReceiveCard() async throws {
        let file = BoostFile.make(site: "news.example.com",
                                  boost: Boost(name: "Calm", colour: Tint(hue: 150, saturation: 0.6, brightness: 0.55, contrast: 0.5, turn: 30),
                                               font: .charter, size: 110),
                                  veils: [Veil(selector: "#cookies", label: "Cookie banner", note: nil, date: Date())])
        for dark in [false, true] {
            let card = BoostReceiveCard(file: file, replaces: false, add: {}, close: {})
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            _ = try await draw(card, size: CGSize(width: 420, height: 520), name: "boost-receive", dark: dark)
        }
    }

    /// A page as the colour pad takes it, before and after, in the
    /// panel's own preview of Zen's maths.
    func testAPageBeforeAndAfter() async throws {
        let tint = Tint(hue: 320, saturation: 0.55, brightness: 0.6, contrast: 0.45, turn: 40)
        for dark in [false, true] {
            let pair = HStack(spacing: 16) {
                BoostSummary(file: BoostFile(site: "example.com", boost: Boost(css: "p {}")))
                BoostSummary(file: BoostFile(site: "example.com", boost: Boost(colour: tint)))
            }
            .frame(width: 440)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            _ = try await draw(pair, size: CGSize(width: 480, height: 220), name: "boost-summary-pair", dark: dark)
        }
    }

    func testTheEmptyZap() async throws {
        Shared.curtain.restoreAll(on: quiet)
        let (browser, _) = try browser(on: quiet)
        browser.boostSection = .zap
        for dark in [false, true] {
            let panel = BoostPanel(browser: browser, host: quiet)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            _ = try await draw(panel, size: CGSize(width: BoostPlace.wide + 48, height: 300), name: "boost-zap-empty", dark: dark)
        }
    }

    func testTheSiteCardRow() async throws {
        dress()
        let (browser, tab) = try browser(on: host)
        for dark in [false, true] {
            let card = SiteCard(browser: browser, tab: tab) {}
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            _ = try await draw(card, size: CGSize(width: 360, height: 420), name: "boost-site-card", dark: dark)
        }
    }
}
