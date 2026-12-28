import AppKit
import WebKit
import XCTest
@testable import Search

@available(macOS 15.4, *)
@MainActor
final class ExtensionPopupSizingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testKeptSizesAreBoundedAndForgottenOnUninstall() {
        let key = "extensionPopupSizes"
        let before = Store.settings.object(forKey: key)
        defer { Store.settings.set(before, forKey: key) }
        Store.settings.set([
            "zero": [0.0, 0.0],
            "negative": [-5.0, -5.0],
            "huge": [1e6, 1e6],
            "nan": [Double.nan, 300.0],
            "valid": [360.0, 480.0],
            "short": [360.0],
            "strip": [25.0, 600.0],
            "line": [360.0, 25.0],
        ], forKey: key)
        let kept = ExtensionPopup.lastSize
        for empty in ["zero", "negative", "strip", "line"] {
            XCTAssertNil(kept[empty], "\(empty): an empty page's size is never one to start from")
        }
        XCTAssertEqual(kept["huge"], NSSize(width: 800, height: 600))
        XCTAssertNil(kept["nan"], "a size that isn't a number is dropped")
        XCTAssertNil(kept["short"])
        XCTAssertEqual(kept["valid"], NSSize(width: 360, height: 480))
        XCTAssertNil(ExtensionPopup.bounded(NSSize(width: 300, height: CGFloat.infinity)))

        Extensions.shared.remove("valid")
        XCTAssertNil(ExtensionPopup.lastSize["valid"], "uninstalling forgets the popup's size")
        let stored = Store.settings.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        XCTAssertNil(stored["valid"])
        XCTAssertEqual(stored["huge"], [800, 600])
    }

    func testScrollbarDoesNotBecomeThePopupsExplicitWidth() async throws {
        try await eitherScrollBars { try await self.scrollbarDoesNotBecomeThePopupsExplicitWidth() }
    }

    private func scrollbarDoesNotBecomeThePopupsExplicitWidth() async throws {
        let (web, window) = try await page("""
            html { overflow-y: scroll; } ::-webkit-scrollbar { width: 15px; }
            footer { width: 400px; padding: 10px; }
            """, "<footer>Translation options</footer>")
        defer { window.close() }
        let viewport = try await web.evaluateJavaScript("[innerWidth, document.documentElement.clientWidth]") as? [Double]
        XCTAssertEqual(viewport, [25, 10], "the fixture must reserve space for a scrollbar")
        for _ in 0..<3 {
            let size = try await measure(web)
            XCTAssertEqual(size[0], 435, "the footer, not the scrollbar-reduced viewport, determines the width")
        }
        let fits = try await web.evaluateJavaScript("document.documentElement.scrollWidth <= document.documentElement.clientWidth && document.documentElement.scrollHeight <= document.documentElement.clientHeight") as? Bool
        XCTAssertEqual(fits, true, "the scrollbar must not hide the footer")
        let reach = try await web.evaluateJavaScript("\(ExtensionPopup.reach)('width')") as? Double
        XCTAssertEqual(reach, 435)
        let style = try await web.evaluateJavaScript("document.documentElement.style.cssText") as? String
        XCTAssertEqual(style, "", "measurement must restore the page's own styling")
    }

    func testExplicitWidthCanShrinkAndGrowWithScrollbars() async throws {
        try await eitherScrollBars { try await self.explicitWidthCanShrinkAndGrowWithScrollbars() }
    }

    private func explicitWidthCanShrinkAndGrowWithScrollbars() async throws {
        for doctype in [true, false] {
            let (web, window) = try await page("""
                html { width: 360px; overflow-y: scroll; } ::-webkit-scrollbar { width: 15px; }
                """, "<p>Vault</p>", doctype: doctype)
            defer { window.close() }
            for width in [360, 280, 480, 280] {
                _ = try await web.evaluateJavaScript("document.documentElement.style.width = '\(width)px'")
                for _ in 0..<2 {
                    let size = try await measure(web)
                    XCTAssertEqual(size[0], Double(width + 15))
                }
            }
        }
    }

    func testFlexibleDelayedAndOversizedContent() async throws {
        try await eitherScrollBars { try await self.flexibleDelayedAndOversizedContent() }
    }

    private func flexibleDelayedAndOversizedContent() async throws {
        let (web, window) = try await page("#content { display:flex; }", "<div id=content><div style='width:240px;flex:none;height:80px'>Loading</div></div>")
        defer { window.close() }
        var size = try await measure(web)
        XCTAssertEqual(size, [240, 80])
        _ = try await web.evaluateJavaScript("document.querySelector('#content').innerHTML = '<div style=\"width:460px;flex:none;height:200px\">Ready</div>'")
        size = try await measure(web)
        XCTAssertEqual(size, [460, 200])
        _ = try await web.evaluateJavaScript("document.querySelector('#content').innerHTML = '<div style=\"width:1000px;flex:none;height:900px\">Large</div>'")
        size = try await measure(web)
        XCTAssertEqual(size, [800, 600])
    }

    /// A popup too tall for 600 points scrolls: a scroll bar shown always
    /// takes its room across, so nothing is cut off at the side.
    func testTallContentLeavesRoomForAScrollBar() async throws {
        try await eitherScrollBars {
            let (web, window) = try await self.page("", "<div style='width:300px;height:1500px'>Long list</div>")
            defer { window.close() }
            let size = try await self.measure(web)
            let gap = try await web.evaluateJavaScript("innerWidth - document.documentElement.clientWidth")
            let bar = try XCTUnwrap(gap as? Double)
            XCTAssertEqual(size, [300 + bar, 600])
            let fits = try await web.evaluateJavaScript("document.documentElement.scrollWidth <= document.documentElement.clientWidth") as? Bool
            XCTAssertEqual(fits, true, "the scroll bar must not push the list sideways")
        }
    }

    // MARK: - the first size, from full height

    /// Bitwarden's popup picks its layout once, from the height it starts
    /// with: cramped under 600 points, for as long as it is open.
    func testAPopupThatPicksItsLayoutAtStartupFindsFullHeight() async throws {
        try await first([480, 600], """
            html { width:480px; height:100%; min-height:600px; overflow:hidden } html.compact { min-height:240px } main { height:180px }
            """, "<main>Vault</main><script>window.found = innerHeight; document.documentElement.classList.toggle('compact', innerHeight < 600)</script>") { web in
            let found = try await web.evaluateJavaScript("window.found") as? Double
            XCTAssertEqual(found, 600)
        }
    }

    /// What only fills the room it is given takes none for itself.
    func testAShortPopupThatFillsItsViewStaysShort() async throws {
        let list = "<div style='width:300px;height:200px'>List</div>"
        try await first([300, 200], "", list)
        try await first([300, 200], "html, body { height:100% }", list)
        try await first([300, 200], "html { min-height:100% }", list)
        try await first([300, 200], "html { min-height:100vh }", list)
        try await first([300, 200], "body { min-height:100vh }", list)
        try await first([300, 200], "footer { position:fixed; bottom:0; left:0; right:0; height:20px }", list + "<footer>Foot</footer>")
        try await first([300, 200], "#cover { position:fixed; inset:0 }", list + "<div id=cover></div>")
    }

    /// A height of its own is kept, whatever fills the view beside it.
    func testAPopupsOwnHeightIsKept() async throws {
        let list = "<div style='width:300px;height:200px'>List</div>"
        try await first([300, 600], "html { height:600px }", list)
        try await first([300, 400], "html { height:400px }", list)
        try await first([300, 320], "html { min-height:320px } footer { position:fixed; bottom:0; left:0; right:0; height:20px }", list + "<footer>Foot</footer>")
        try await first([300, 600], "", "<div style='width:300px;height:900px'>Long</div>", across: true)
    }

    /// Nothing but the room it is given, as an app drawn in a root of 100vh:
    /// it gets all of it, not a strip.
    func testAPopupOfNothingButItsRoomGetsAllOfIt() async throws {
        let (web, window) = try await page("#app { width:360px; height:100vh; overflow:auto }", "<div id=app></div>", tall: true)
        defer { window.close() }
        let size = await ExtensionPopup.firstSize(of: web, force: true) { true }
        XCTAssertEqual(size?.width, 360)
        XCTAssertGreaterThanOrEqual(size?.height ?? 0, 600)
    }

    func testAnEmptyPageAsTallAsItsViewCountsAsEmpty() async throws {
        let (web, window) = try await page("body { min-height:100vh }", "", tall: true)
        defer { window.close() }
        let found = await ExtensionPopup.firstSize(of: web, force: true) { true }
        let size = try XCTUnwrap(found)
        XCTAssertGreaterThan(size.height, 500, "as tall as its view, with nothing in it")
        XCTAssertTrue(ExtensionPopup.isEmpty(size))
        XCTAssertFalse(ExtensionPopup.isEmpty(NSSize(width: 200, height: 40)))
    }

    /// Shown while it was being measured, it is left at the size it has.
    func testAPopupShownMeanwhileIsNoLongerMeasured() async throws {
        let (web, window) = try await page("body { min-height:100vh }", "<div style='width:300px;height:200px'>List</div>", tall: true)
        defer { window.close() }
        web.setFrameSize(NSSize(width: 310, height: 410))
        let size = await ExtensionPopup.firstSize(of: web, force: true) { false }
        XCTAssertNil(size)
        XCTAssertEqual(web.frame.size, NSSize(width: 310, height: 410))
    }

    /// The size a page gets while still unseen; `across` lets a scroll bar
    /// take its room beside a page that is taller than a popup.
    private func first(_ expected: [Double], _ css: String, _ body: String, across: Bool = false,
                       line: UInt = #line, then: (WKWebView) async throws -> Void = { _ in }) async throws {
        let (web, window) = try await page(css, body, tall: true)
        defer { window.close() }
        let found = await ExtensionPopup.firstSize(of: web, force: true) { true }
        let size = try XCTUnwrap(found, css, line: line)
        XCTAssertEqual(Double(size.width), expected[0], accuracy: across ? 20 : 0.5, css, line: line)
        XCTAssertEqual(Double(size.height), expected[1], accuracy: 0.5, css, line: line)
        try await then(web)
    }

    /// Each case with System Settings › Appearance › Show scroll bars as
    /// both kinds, whatever this Mac is set to: overlay scroll bars, and
    /// the classic ones "Always" gives, which took room while the popup
    /// was measured at its starting square (#1311).
    private func eitherScrollBars(_ run: () async throws -> Void) async throws {
        for style in [NSScroller.Style.overlay, .legacy] {
            ScrollerStyleOverride.force(style)
            defer { ScrollerStyleOverride.restore() }
            try await run()
        }
    }

    private func page(_ css: String, _ body: String, doctype: Bool = true, tall: Bool = false) async throws -> (WKWebView, NSWindow) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let start = NSRect(x: 0, y: 0, width: 25, height: tall ? ExtensionPopup.Room.full : 25)
        let web = WKWebView(frame: start, configuration: config)
        let window = NSWindow(contentRect: start.offsetBy(dx: -20_000, dy: -20_000),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.orderFrontRegardless()
        web.loadHTMLString("\(doctype ? "<!doctype html>" : "")<style>body { margin:0 } \(css)</style>\(body)<script>window.ready=true</script>", baseURL: nil)
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.ready")) as? Bool == true { return (web, window) }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        window.close()
        throw NSError(domain: "Popup fixture did not load", code: 1)
    }

    private func measure(_ web: WKWebView) async throws -> [Double] {
        let value = try await web.evaluateJavaScript("(\(ExtensionPopup.preferred))()")
        let size = try XCTUnwrap(value as? [Double])
        XCTAssertEqual(size.count, 2)
        web.setFrameSize(NSSize(width: size[0], height: size[1]))
        try await Task.sleep(nanoseconds: 30_000_000)
        return size
    }
}

@MainActor
private enum ScrollerStyleOverride {
    private final class Forced: NSObject {
        nonisolated(unsafe) static var style: NSScroller.Style = .overlay
        @objc class func forcedPreferredScrollerStyle() -> NSScroller.Style { style }
    }
    private static var original: IMP?

    static func force(_ style: NSScroller.Style) {
        Forced.style = style
        let method = class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle))!
        let forced = class_getClassMethod(Forced.self, #selector(Forced.forcedPreferredScrollerStyle))!
        let previous = method_setImplementation(method, method_getImplementation(forced))
        if original == nil { original = previous }
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }

    static func restore() {
        guard let original else { return }
        method_setImplementation(class_getClassMethod(NSScroller.self, #selector(getter: NSScroller.preferredScrollerStyle))!, original)
        Self.original = nil
        NotificationCenter.default.post(name: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil)
    }
}
