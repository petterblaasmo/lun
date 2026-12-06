import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// In full screen the menu bar comes down over the window's top, and the
/// bars come down out of its way, over the page's top, as Safari's do: the
/// page stays where it is, laid out as it was, and only its top is cut
/// under them (#449). Pushed down with the bars, it jumped and was laid out
/// again each time the pointer went to the top. In both layouts, in Split
/// View and with a video filling the screen. Nothing goes full screen: the
/// window is told it is, and how far the reveal came down (`revealInset`,
/// which FullScreenReveal measures in a real one). In a borderless window
/// far off every screen; LUN_PICTURES keeps the pictures, the page's own
/// drawing put in where the stage shows it.
@MainActor
final class FullScreenRevealPageTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var browsers: [Browser] = []
    private var restore: (() -> Void)?
    private static let reveal: CGFloat = 60

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restore?()
        restore = nil
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    func testTabsOnTopThePageStaysWhereItIs() async throws {
        let browser = makeBrowser(sidebar: false)
        let window = try await host(browser, dark: false)
        try await checkStaysPut(browser, in: window, cut: Self.reveal)
    }

    func testColumnThePageStaysWhereItIs() async throws {
        let browser = makeBrowser(sidebar: true)
        let window = try await host(browser, dark: false)
        try await checkStaysPut(browser, in: window, cut: Self.reveal)
    }

    func testSplitBothPagesStayWhereTheyAre() async throws {
        let browser = makeBrowser(sidebar: true, split: true)
        let window = try await host(browser, dark: false)
        XCTAssertEqual(stages(in: window).count, 2, "Two pages side by side")
        try await checkStaysPut(browser, in: window, cut: Self.reveal)
    }

    /// A video filling the screen: no bars come down over it, so nothing of
    /// it is cut, and it doesn't move either.
    func testVideoFillingTheScreenStaysWhereItIs() async throws {
        let browser = makeBrowser(sidebar: false)
        let window = try await host(browser, dark: false)
        try XCTUnwrap(browser.active).immersed = true
        try await Task.sleep(for: .milliseconds(500))
        try await checkStaysPut(browser, in: window, cut: 0)
    }

    /// Settings' menu bar over the page (#2112): the bars stay where they
    /// are too, under the menu bar, and nothing of the page is cut.
    func testMenuBarOverThePageNothingMoves() async throws {
        for sidebar in [false, true] {
            let browser = makeBrowser(sidebar: sidebar)
            browser.prefs.menuBarOverPage = true
            let window = try await host(browser, dark: false)
            try await checkStaysPut(browser, in: window, cut: 0)
        }
    }

    /// Before and after, in each layout, light and dark, and with the menu
    /// bar over the page: kept only with LUN_PICTURES set.
    func testPictures() async throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else {
            throw XCTSkip("Pictures only with LUN_PICTURES set")
        }
        for (name, sidebar, over) in [("top", false, false), ("column", true, false), ("top-over", false, true), ("column-over", true, true)] {
            for dark in [false, true] {
                let browser = makeBrowser(sidebar: sidebar)
                browser.prefs.menuBarOverPage = over
                let window = try await host(browser, dark: dark)
                let look = dark ? "dark" : "light"
                try await picture(window, to: "\(folder)/reveal-\(name)-rest-\(look).png", reveal: 0)
                browser.revealInset = Self.reveal
                try await Task.sleep(for: .milliseconds(500))
                try await picture(window, to: "\(folder)/reveal-\(name)-down-\(look).png", reveal: Self.reveal)
                browser.revealInset = 0
                window.contentView = nil
                window.close()
                windows.removeAll { $0 === window }
            }
        }
    }

    // MARK: - helpers

    /// The menu bar comes down, and goes again: each page is laid out where
    /// it was throughout, and while it is down, `cut` of its top is hidden.
    private func checkStaysPut(_ browser: Browser, in window: NSWindow, cut: CGFloat) async throws {
        let rest = stages(in: window)
        let webs = webFrames(browser, in: window)
        XCTAssertFalse(webs.isEmpty, "The page's own view in the window")
        XCTAssertFalse(rest.isEmpty, "A page on the stage")
        for page in rest { XCTAssertEqual(page.seen, page.laid, "At rest, all of the page is seen") }

        browser.revealInset = Self.reveal
        try await Task.sleep(for: .milliseconds(500))
        let down = stages(in: window)
        XCTAssertEqual(down.map(\.laid), rest.map(\.laid), "The page is laid out where it was, the same size")
        XCTAssertEqual(webFrames(browser, in: window), webs, "Its web view hasn't moved or changed size")
        for page in down {
            // The window's own terms: its top is the rect's maxY.
            XCTAssertEqual(page.seen.maxY, page.laid.maxY - cut, accuracy: 0.5, "Its top is cut under the bars")
            XCTAssertEqual(page.seen.minY, page.laid.minY, accuracy: 0.5, "and its foot is where it was")
        }

        browser.revealInset = 0
        try await Task.sleep(for: .milliseconds(500))
        let back = stages(in: window)
        XCTAssertEqual(back.map(\.laid), rest.map(\.laid), "Gone again: still where it was")
        for page in back { XCTAssertEqual(page.seen, page.laid, "and all of it seen again") }
    }

    private func makeBrowser(sidebar: Bool, split: Bool = false) -> Browser {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let saved = (prefs.defaultSidebar, prefs.splitView, prefs.sideHides, prefs.addressLine, prefs.glass, prefs.usesSpaces)
        let over = prefs.menuBarOverPage
        // As the test found them: a second browser of the same test would
        // otherwise keep what the first one set.
        if restore == nil {
            restore = {
                (prefs.defaultSidebar, prefs.splitView, prefs.sideHides, prefs.addressLine, prefs.glass, prefs.usesSpaces) = saved
                prefs.menuBarOverPage = over
            }
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = sidebar
        browser.prefs.splitView = split
        browser.prefs.sideHides = false
        browser.prefs.glass = false
        browser.prefs.usesSpaces = false
        browser.folded = false
        browser.welcoming = false
        browser.newsShowing = false
        browser.tabs.last?.restore(url: URL(string: "https://first.example/")!, title: "Fjords")
        if split, let first = browser.tabs.first {
            browser.newTab()
            browser.tabs.last?.restore(url: URL(string: "https://second.example/")!, title: "Ferries")
            if let second = browser.tabs.last, second !== first { browser.pair(second, with: first, onLeft: false) }
        }
        return browser
    }

    private func host(_ browser: Browser, dark: Bool) async throws -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1180, height: 760),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        // Awake, or the stage keeps a sleeping tab's page off it.
        for tab in browser.tabs { _ = tab.wake() }
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(600))
        // Told once the window is set up, which reads it from the window's
        // own style (ContentView.setUp).
        browser.fullScreen = true
        // Over whatever its own address left: nothing answers there.
        for (index, tab) in browser.tabs.enumerated() {
            tab.web.loadHTMLString(Self.page(index, dark: dark), baseURL: URL(string: "https://p\(index).example/"))
        }
        let deadline = Date().addingTimeInterval(10)
        while browser.tabs.enumerated().contains(where: { $1.web.isLoading || $1.web.url?.host() != "p\($0).example" }),
              Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(500))
        return window
    }

    /// A page with its top to be seen: a heading, then a line every 20
    /// points with how far down it is.
    private static func page(_ index: Int, dark: Bool) -> String {
        let ink = dark ? "#eee" : "#222"
        let ground = dark ? "#1c1c1e" : "#fff"
        let lines = (1...30).map { "<div class=l>\($0 * 20) pt from the page's top</div>" }.joined()
        return """
        <html><head><style>
        body{margin:0;font:13px -apple-system;color:\(ink);background:\(ground)}
        h1{margin:0;height:40px;line-height:40px;padding:0 12px;font-size:17px;background:\(index == 0 ? "#3b82f6" : "#10b981");color:#fff}
        .l{height:19px;border-bottom:1px solid rgba(127,127,127,.35);padding-left:12px;line-height:19px}
        </style></head><body><h1>Page \(index + 1): its first line</h1>\(lines)</body></html>
        """
    }

    /// Each page's stage in the window: where it is laid out, and what is
    /// seen of it, less what the stage cuts off it (StageView.applyCard).
    private func stages(in window: NSWindow) -> [(laid: CGRect, seen: CGRect)] {
        window.contentView?.layoutSubtreeIfNeeded()
        var found: [NSView] = []
        func walk(_ view: NSView) {
            if view is StageView, !view.isHiddenOrHasHiddenAncestor { found.append(view) }
            view.subviews.forEach(walk)
        }
        window.contentView.map(walk)
        return found.map { stage in
            (stage.convert(stage.bounds, to: nil), stage.convert(stage.layer?.mask?.frame ?? stage.bounds, to: nil))
        }
    }

    private func webFrames(_ browser: Browser, in window: NSWindow) -> [CGRect] {
        webViews(in: window).map { $0.convert($0.bounds, to: nil) }
    }

    /// The pages' own views on show in the window.
    private func webViews(in window: NSWindow) -> [WKWebView] {
        var found: [WKWebView] = []
        func walk(_ view: NSView) {
            if let web = view as? WKWebView {
                if !web.isHiddenOrHasHiddenAncestor { found.append(web) }
                return
            }
            view.subviews.forEach(walk)
        }
        window.contentView.map(walk)
        return found
    }

    /// The window as drawn, each page's own drawing put in where its stage
    /// shows it (WebKit draws out of this process, which a cached display
    /// of the window doesn't reach), and macOS's menu bar, which only a real
    /// full screen brings, stood in for as a grey band `reveal` tall.
    private func picture(_ window: NSWindow, to path: String, reveal: CGFloat) async throws {
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        var shots: [(NSImage, CGRect, CGRect)] = []
        for web in webViews(in: window) {
            var stage: NSView? = web.superview
            while let view = stage, !(view is StageView) { stage = view.superview }
            guard let stage else { continue }
            let seen = stage.convert(stage.layer?.mask?.frame ?? stage.bounds, to: nil)
            let image: NSImage = try await withCheckedThrowingContinuation { done in
                web.takeSnapshot(with: nil) { shot, error in
                    if let shot { done.resume(returning: shot) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                }
            }
            shots.append((image, web.convert(web.bounds, to: nil), seen))
        }
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        // Under what SwiftUI drew over the page: only where the stage shows
        // it, which is where nothing else of the window is.
        for (image, frame, seen) in shots {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: seen).addClip()
            image.draw(in: frame)
            NSGraphicsContext.restoreGraphicsState()
        }
        if reveal > 0 {
            let band = CGRect(x: 0, y: host.bounds.height - reveal, width: host.bounds.width, height: reveal)
            NSColor(white: 0.5, alpha: 0.92).setFill()
            band.fill()
            let words = NSAttributedString(string: "macOS menu bar and window buttons (stand-in)", attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white,
            ])
            words.draw(at: CGPoint(x: 16, y: band.midY - 8))
        }
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: path))
    }
}
