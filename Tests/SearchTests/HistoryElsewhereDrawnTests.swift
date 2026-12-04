import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Places another Mac visited, through Sync with iCloud (#665): the address
/// field offers them under this Mac's own, as "Visited on" that Mac. Drawn
/// off every screen, before the other Mac's places are known and after;
/// LUN_PICTURES keeps the pictures, light and dark.
@MainActor
final class HistoryElsewhereDrawnTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!
    private var hides = false

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        browser.welcoming = false
        browser.newsShowing = false
        hides = browser.prefs.fieldHidesPage
        browser.prefs.fieldHidesPage = false
    }

    override func tearDown() async throws {
        ICloudSync.shared.pretend(history: nil, from: "STUDIO")
        ICloudSync.shared.turnOff()
        browser.editing = false
        browser.prefs.fieldHidesPage = hides
        browser.closeAll()
        browser = nil
    }

    func testTheOtherMacsPlacesAreOfferedUnderThisMacs() throws {
        // A place of this Mac's own, which stays on top.
        let own = try XCTUnwrap(URL(string: "https://soupkitchen.example/menu"))
        browser.history.record(own, title: "Soup kitchen menu")
        defer {
            browser.history.forget(History.identity(for: own))
            browser.history.forget(History.identity(for: URL(string: "https://soupkitchen.example/")!))
        }
        browser.newTab()
        browser.edit()
        browser.typed = "soup"
        let size = CGSize(width: 900, height: 520)
        for dark in [false, true] { _ = try picture(dark: dark, size: size, name: "history-elsewhere-before") }
        XCTAssertFalse(browser.offers.contains { $0.kind == .elsewhere })

        ICloudSync.shared.turnOnOrWait()
        ICloudSync.shared.pretend(history: DeviceHistory(name: "Studio Mac", at: Date(), places: [
            DeviceHistory.Place(url: "https://soupsite.example/leek", title: "Leek soup", count: 3, last: Date()),
            DeviceHistory.Place(url: "https://recipes.example/soup/tomato", title: "Tomato soup", count: 1, last: Date()),
        ]), from: "STUDIO")
        browser.typed = ""
        browser.typed = "soup"
        let elsewhere = browser.offers.filter { $0.kind == .elsewhere }
        XCTAssertEqual(elsewhere.map(\.url.absoluteString),
                       ["https://soupsite.example/leek", "https://recipes.example/soup/tomato"])
        XCTAssertEqual(elsewhere.first?.title, "Visited on Studio Mac")
        XCTAssertEqual(browser.offers.first?.url.host(), own.host(), "this Mac's own places stay on top")
        for dark in [false, true] { _ = try picture(dark: dark, size: size, name: "history-elsewhere-after") }
    }

    /// The field over a white page, drawn off every screen.
    private func picture(dark: Bool, size: CGSize, name: String) throws -> NSBitmapImageRep {
        let view = ZStack {
            Color.white
            Omnibox(browser: browser, over: true, high: true)
        }.frame(width: size.width, height: size.height)
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = host.appearance
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }
}
