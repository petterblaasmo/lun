import AppKit
import WebKit
import XCTest
@testable import Search

/// Float Videos as You Scroll, on the site card (ScrolledPast.swift): the
/// list of sites, and a page scrolled past its video in a window nobody sees,
/// from what it says to where the video is. macOS's own picture in picture
/// never comes up: the video is dressed up for it, as in NativePiPTests.
/// Tests/float_as_you_scroll.py has the rest, in the app itself.
@MainActor
final class ScrolledPastTests: XCTestCase {
    private static let host = "scrolled-past.invalid"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        ScrolledPast.said = []
    }

    override func tearDown() async throws {
        ScrolledPast.set(false, for: Self.host)
        Grounded.set(false, for: Self.host)
    }

    // MARK: - the list

    func testOffUntilASiteIsChosenAndNeverInAPrivateOrAnAgentsTab() throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let url = try XCTUnwrap(URL(string: "https://\(Self.host)/watch"))
        func page(shy: Bool = false, bench: Bool = false) -> Tab {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let tab = Tab(shy: shy, bench: bench, configuration: configuration)
            tab.setAddressOptimistically(url)
            return tab
        }
        let tab = page()
        XCTAssertFalse(ScrolledPast.applies(to: tab), "off until asked for")
        ScrolledPast.set(true, for: Self.host)
        XCTAssertTrue(ScrolledPast.applies(to: tab))
        XCTAssertFalse(ScrolledPast.applies(to: page(shy: true)), "a private tab remembers nothing")
        XCTAssertFalse(ScrolledPast.applies(to: page(bench: true)), "nobody watches what a script scrolls past")

        Grounded.set(true, for: Self.host)
        XCTAssertFalse(ScrolledPast.applies(to: tab), "Don't Float Videos Here wins")
        XCTAssertTrue(ScrolledPast.holds(Self.host), "and the choice is kept for when it is off again")
        Grounded.set(false, for: Self.host)

        browser.forgetCaptureChoices()
        XCTAssertFalse(ScrolledPast.holds(Self.host), "forgotten with the other site choices")
        XCTAssertNil(Store.settings.object(forKey: ScrolledPast.prefix + Self.host))
    }

    // MARK: - a page scrolled past its video

    func testItGoesOutStaysOutAcrossItsTabAndIsHomeOnceInSight() async throws {
        try await withFilm { browser, tab, other in
            try await self.scroll(tab, to: 2000)
            try await self.waitFor { browser.scrolledOut }
            XCTAssertEqual(browser.pictured, tab.id, "scrolled past, it goes into picture in picture")
            XCTAssertEqual(ScrolledPast.said, [true], "said once")

            browser.select(other)
            XCTAssertEqual(browser.pictured, tab.id, "its tab left: still out")
            try await Task.sleep(for: .milliseconds(400))
            XCTAssertNil(browser.floating, "and not lifted into Lun's window as well")
            browser.select(tab)
            XCTAssertTrue(browser.scrolledOut, "back, still scrolled past it: still out")
            browser.returnSpaceVideo()
            XCTAssertTrue(browser.scrolledOut, "its space come back to: still out")

            try await self.scroll(tab, to: 0)
            try await self.waitFor { browser.pictured == nil }
            XCTAssertNil(browser.pictured, "in sight again, it is home")
            XCTAssertEqual(ScrolledPast.said, [true, false])
            try await self.waitFor { try await self.mode(tab) == "inline" }
            let mode = try await self.mode(tab)
            XCTAssertEqual(mode, "inline")
        }
    }

    func testClosedThereItIsNoLongerOutAndStaysWhereItIs() async throws {
        try await withFilm { browser, tab, _ in
            try await self.scroll(tab, to: 2000)
            try await self.waitFor { browser.scrolledOut }
            browser.webView(tab.web, hasVideoInPictureInPictureDidChange: true)
            // Its cross: the video is inline again, and WebKit says so.
            _ = try await self.inPage(tab, "document.querySelector('video').webkitPresentationMode = 'inline'; true;")
            browser.webView(tab.web, hasVideoInPictureInPictureDidChange: false)
            XCTAssertNil(browser.pictured)
            XCTAssertFalse(browser.scrolledOut)
            try await self.scroll(tab, to: 2400)
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertNil(browser.pictured, "not again until it has been seen in the page")
            XCTAssertEqual(ScrolledPast.said, [true])
        }
    }

    /// Still on its way out here, which is when it stands at the page's edge.
    func testItsOwnButtonShowsItsTabAndGoesToTheVideo() async throws {
        try await withFilm { browser, tab, other in
            try await self.scroll(tab, to: 2000)
            try await self.waitFor { browser.scrolledOut }
            browser.select(other)
            browser.webViewFullscreenMayReturnToInline(tab.web)
            XCTAssertEqual(browser.activeID, tab.id)
            XCTAssertNil(browser.pictured)
            try await self.waitFor { (try await self.inPage(tab, "scrollY") as? Double ?? 2000) < 300 }
            let top = try await self.inPage(tab, "scrollY") as? Double
            XCTAssertLessThan(try XCTUnwrap(top), 300, "the page has gone to it")
        }
    }

    func testOneAlreadyOutStaysTheOne() async throws {
        let elsewhere = WKWebView()
        try await withFilm { browser, tab, _ in
            browser.webView(elsewhere, hasVideoInPictureInPictureDidChange: true)
            defer { browser.webView(elsewhere, hasVideoInPictureInPictureDidChange: false) }
            try await self.scroll(tab, to: 2000)
            try await self.waitFor { ScrolledPast.said == [true] }
            XCTAssertEqual(ScrolledPast.said, [true])
            XCTAssertNil(browser.pictured, "another page's video is in picture in picture")
        }
    }

    func testNothingLeavesAWindowOutOfSight() async throws {
        try await withFilm { browser, tab, _ in
            (browser.window as? Seen)?.sight = []
            try await self.scroll(tab, to: 2000)
            try await self.waitFor { ScrolledPast.said == [true] }
            XCTAssertNil(browser.pictured, "nobody was looking at the page")
        }
    }

    func testOnATestRunOnlyAVideoDressedUpForItGoes() async throws {
        try await withFilm(dressed: false) { browser, tab, _ in
            try await self.scroll(tab, to: 2000)
            try await self.waitFor { ScrolledPast.said == [true] }
            try await self.waitFor { browser.pictured == nil }
            XCTAssertNil(browser.pictured, "refused: it stays in its page")
            let mode = try await self.mode(tab)
            XCTAssertEqual(mode, "inline")
        }
    }

    // MARK: - the page

    /// Shown on the desktop in view, its sight as told.
    private final class Seen: NSWindow {
        var sight: NSWindow.OcclusionState = .visible
        override var occlusionState: NSWindow.OcclusionState { sight }
    }

    /// A long page of a chosen site with a film that is heard (its sound
    /// track is silence) at the top, in front, and another tab.
    private func withFilm(dressed: Bool = true, _ body: (Browser, Tab, Tab) async throws -> Void) async throws {
        ScrolledPast.set(true, for: Self.host)
        let browser = Browser(record: WindowRecord())
        let leaves = browser.prefs.floatsOnLeave
        browser.prefs.floatsOnLeave = true
        let away = Float.benchAway
        Float.benchAway = NSPoint(x: -30000, y: -30000)
        let screen = try XCTUnwrap(NSScreen.main, "needs a screen")
        let window = Seen(contentRect: NSRect(origin: screen.frame.origin, size: NSSize(width: 800, height: 600)),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        func open(_ url: String) throws -> Tab {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let tab = Tab(shy: false, configuration: configuration)
            tab.setAddressOptimistically(try XCTUnwrap(URL(string: url)))
            browser.prepare(tab)
            browser.insert(tab, at: browser.tabs.count)
            return tab
        }
        let tab = try open("https://\(Self.host)/"), other = try open("https://other.invalid/")
        defer {
            browser.prefs.floatsOnLeave = leaves
            Float.benchAway = away
            browser.closeAll()
            window.close()
        }
        browser.activeID = tab.id
        Web.occlusionDetection(tab.web, enabled: false)
        window.contentView = tab.web
        window.orderFrontRegardless()
        tab.web.loadHTMLString("""
            <style>body { margin: 0 } video { display: block; width: 640px; height: 360px }</style>
            <video muted playsinline></video><div style='height: 4000px'></div>
            <canvas width=64 height=36 style='display: none'></canvas>
            <script>
              var canvas = document.querySelector('canvas'), paint = canvas.getContext('2d'), n = 0;
              setInterval(function () {
                paint.fillStyle = 'hsl(' + (n++ * 7 % 360) + ', 80%, 50%)';
                paint.fillRect(0, 0, 64, 36);
              }, 33);
              document.querySelector('video').srcObject = canvas.captureStream(30);
            </script>
            """, baseURL: URL(string: "https://\(Self.host)/"))
        try await waitFor { try await self.inPage(tab, "!!document.querySelector('video').srcObject") as? Bool == true }
        if dressed {
            _ = try await inPage(tab, """
                Object.defineProperties(document.querySelector('video'), {
                    webkitPresentationMode: {value: 'inline', writable: true},
                    webkitSupportsPresentationMode: {value: function () { return true; }},
                    webkitSetPresentationMode: {value: function (mode) { this.webkitPresentationMode = mode; }}
                }); true;
                """)
        }
        // A script Lun runs counts as the click a page needs for sound.
        _ = try await inPage(tab, """
            var sound = new AudioContext(), tone = sound.createOscillator(), none = sound.createGain();
            var out = sound.createMediaStreamDestination(), video = document.querySelector('video');
            none.gain.value = 0;
            tone.connect(none).connect(out);
            tone.start();
            video.srcObject.addTrack(out.stream.getAudioTracks()[0]);
            video.muted = false;
            video.play();
            true;
            """)
        // Put in once the page says its video plays, and it has been seen.
        try await waitFor { try await self.inPage(tab, "!!(window.__officePast && window.__officePast.video())") as? Bool == true }
        let watched = try await inPage(tab, "!!(window.__officePast && window.__officePast.video())") as? Bool
        XCTAssertEqual(watched, true, "the page watches its video")
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(ScrolledPast.said, [], "in sight, there is nothing to say")
        try await body(browser, tab, other)
    }

    private func scroll(_ tab: Tab, to y: Int) async throws {
        _ = try await inPage(tab, "window.scrollTo(0, \(y)); true;")
    }

    private func mode(_ tab: Tab) async throws -> String? {
        try await inPage(tab, "document.querySelector('video').webkitPresentationMode") as? String
    }

    private func inPage(_ tab: Tab, _ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Any?, Error>) in
            tab.web.evaluateJavaScript(script, in: nil, in: Web.world) { result in
                done.resume(with: result.map { $0 as Any? })
            }
        }
    }

    /// Asked again on an error too: a page still loading drops what it was asked.
    private func waitFor(_ condition: () async throws -> Bool) async throws {
        for _ in 0..<150 {
            if (try? await condition()) == true { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
