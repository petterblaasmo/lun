import AppKit
import WebKit
import XCTest
@testable import Search

/// The frames on a darkened page go by the page around them, not by their own
/// media query (#1606). That says light in a darkened page from macOS 27.3,
/// where a frame keeps its colour scheme, and in a light window, where a
/// Boost's dark darkens the page all the same. Tests/DuskHarness.swift has
/// the frames that are left alone as well, and frames inside frames.
@MainActor
final class DuskFrameTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var appearance: NSAppearance?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        appearance = NSApp.appearance
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        NSApp.appearance = appearance
        try await super.tearDown()
    }

    private static let html = """
    <!doctype html><style>body{background:#fff;color:#111}iframe{width:200px;height:80px;border:0}</style><p>Page</p>
    <iframe srcdoc="<title>light</title><style>body{background:#fff;color:#111}</style><p>Comments</p>"></iframe>
    <iframe srcdoc="<title>dark</title><style>body{background:#111;color:#eee}</style><p>Player</p>"></iframe>
    """

    func testAFrameWhoseMediaQuerySaysLightIsDarkenedWithItsPage() async throws {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let relay = Relay()
        config.userContentController.add(relay, contentWorld: Web.world, name: DuskRelay.name)
        // macOS 27.3's answer, on any macOS.
        config.userContentController.addUserScript(Armed.script("""
        if (window.top !== window) window.matchMedia = function (query) {
          return { media: query, matches: false, addEventListener: function () {} };
        };
        """, .atDocumentStart, mainFrameOnly: false, in: Web.world))
        config.userContentController.addUserScript(
            Armed.script(Dusk.shared.forced(for: "frames.example", true), .atDocumentStart, mainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: .zero, configuration: config)
        relay.web = web
        show(web)
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://frames.example/"))

        let shown = await shown(in: web) { relay.frames }
        XCTAssertEqual(shown, ["light": true, "dark": false])
    }

    func testABoostsDarkTakesThePagesFramesInALightWindow() async throws {
        NSApp.appearance = NSAppearance(named: .aqua)
        let host = "boosted-frames.example"
        let browser = Browser(record: WindowRecord())
        defer { SiteStyles.shared.remove(on: host); browser.closeAll() }
        SiteStyles.shared.set(Boost(dark: true), on: host)
        let tab = browser.benchOpen(URL(string: "about:blank")!)
        show(tab.web)
        tab.web.loadHTMLString(Self.html, baseURL: URL(string: "https://\(host)/"))

        let shown = await shown(in: tab.web) { tab.duskFrames }
        XCTAssertTrue(tab.dusked, "the page itself")
        XCTAssertEqual(shown, ["light": true, "dark": false])
    }

    // MARK: -

    /// In a window off every screen that nobody sees or can press, and given
    /// frames to draw all the same: the measuring waits for one.
    private func show(_ web: WKWebView) {
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occlusion) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(web.method(for: occlusion), to: Setter.self)(web, occlusion, false)
        }
        web.frame = NSRect(x: 0, y: 0, width: 480, height: 320)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 320),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = web
        window.orderFrontRegardless()
        windows.append(window)
    }

    /// Each frame, by its title: whether it is darkened, once both have been
    /// measured, or as far as they came.
    private func shown(in web: WKWebView, _ frames: () -> [WKFrameInfo]) async -> [String: Bool] {
        var shown: [String: Bool] = [:]
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            var measured = 0
            shown = [:]
            for frame in frames() {
                let said = try? await web.evaluateJavaScript(
                    "(function () { var s = window.__officeDusk.state(); return [document.title, s.shown, typeof s.native === 'boolean']; })()",
                    in: frame, contentWorld: Web.world) as? [Any]
                guard let title = said?.first as? String else { continue }
                shown[title] = said?[1] as? Bool
                if said?.last as? Bool == true { measured += 1 }
            }
            if measured == 2 { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return shown
    }

    /// As DuskRelay: a frame that asks is kept, and told whether its page is
    /// darkened, then and whenever that changes.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var web: WKWebView?
        private(set) var frames: [WKFrameInfo] = []
        private var on = false

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let said = message.body as? [String: Any], let web else { return }
            if message.frameInfo.isMainFrame {
                on = said["on"] as? Bool ?? false
            } else {
                frames.append(message.frameInfo)
            }
            for frame in frames { DuskRelay.tell(frame, on, in: web) { _ in } }
        }
    }
}
