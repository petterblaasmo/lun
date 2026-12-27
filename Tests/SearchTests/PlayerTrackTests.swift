import AppKit
import WebKit
import XCTest
@testable import Search

/// What the player's row says of what plays (PlayerTrack.swift): the track
/// and cover picked from what a page tells the system, the page script that
/// keeps its handlers, in real pages off screen, and the covers' loading.
/// Nothing here makes a sound: no page plays anything.
@MainActor
final class PlayerTrackTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    override func tearDown() async throws { ProxyNetwork.testProtocols = [] }

    // MARK: - what the row shows

    func testTheTrackAsThePageSaysIt() {
        let both = Playing(["title": " Nattog\n ", "artist": "Ada  Vik", "art": [[String]](), "can": "previoustrack nexttrack"] as [String: Any])
        XCTAssertEqual(both.title, "Nattog", "on one line")
        XCTAssertEqual(both.artist, "Ada Vik")
        XCTAssertEqual(both.takes, [.previoustrack, .nexttrack])
        XCTAssertNil(both.cover)
        let untitled = Playing(["title": "  ", "artist": "Ada Vik", "can": "nexttrack play "] as [String: Any])
        XCTAssertEqual(untitled.title, "")
        XCTAssertEqual(untitled.artist, "", "an artist alone would stand after the tab's title as if it had said it")
        XCTAssertEqual(untitled.takes, [.nexttrack], "only what the row has a button for")
        for nothing in [nil, "words", ["title": 3, "art": "x", "can": NSNull()] as [String: Any]] as [Any?] {
            XCTAssertEqual(Playing(nothing), Playing(nil))
        }
    }

    func testTheCoverIsTheSmallestThatFills() {
        func pick(_ art: [[String]]) -> String? { Playing.cover(of: art)?.absoluteString }
        let small = ["https://a.example/16", "16x16", "image/png"], fits = ["https://a.example/96", "96x96", "image/png"]
        let large = ["https://a.example/512", "512x512", "image/png"], unsaid = ["https://a.example/any", "", ""]
        let blob = ["blob:https://a.example/1", "96x96", "image/png"]
        XCTAssertEqual(pick([large, small, fits]), fits[0], "the smallest as large as it is drawn")
        XCTAssertEqual(pick([small, unsaid]), unsaid[0], "one with no size before one too small")
        XCTAssertEqual(pick([unsaid, large]), large[0], "but not before one that is known to do")
        XCTAssertEqual(pick([["https://a.example/8", "8x8", ""], small]), small[0], "all too small: the largest")
        XCTAssertEqual(pick([["https://a.example/wide", "320x20", ""], fits]), fits[0], "by the short side")
        XCTAssertEqual(pick([["https://a.example/set", "16x16 48x48", ""], fits]), "https://a.example/set")
        XCTAssertEqual(pick([blob, large]), large[0], "a blob is the page's own: the next")
        XCTAssertNil(pick([blob]), "only a blob: the site's icon stays")
        XCTAssertNil(pick([]))
        XCTAssertNil(pick([["https://a.example/v", "any", "image/svg+xml"]]), "never an SVG in this process")
        XCTAssertNil(pick([["file:///etc/hosts", "96x96", ""], ["javascript:1", "96x96", ""], ["", "", ""], ["https://a.example"]]))
        XCTAssertEqual(pick([["data:image/png;base64,AA==", "96x96", ""]]), "data:image/png;base64,AA==")
    }

    func testTheButtonsGiveWayToTheTitle() {
        let both: Set<Playing.Step> = [.nexttrack, .previoustrack]
        let usual = Metrics.side - 2 * Metrics.sideInset, least = Metrics.sideMin - 2 * Metrics.sideInset
        XCTAssertEqual(PlayerRow.steps(both, paused: false, in: usual), [.previoustrack, .nexttrack])
        XCTAssertEqual(PlayerRow.steps(both, paused: true, in: usual), [.previoustrack, .nexttrack], "beside the cross")
        XCTAssertEqual(PlayerRow.steps(both, paused: false, in: 140), [.nexttrack], "narrow: Next stays the longest")
        XCTAssertEqual(PlayerRow.steps([.previoustrack], paused: false, in: 140), [.previoustrack])
        XCTAssertEqual(PlayerRow.steps(both, paused: false, in: least), [])
        XCTAssertEqual(PlayerRow.steps(both, paused: true, in: 20), [])
        XCTAssertEqual(PlayerRow.steps([], paused: false, in: usual), [])
    }

    // MARK: - the page's own handlers

    /// A page with `scripts` in its own world before it.
    private func page(_ scripts: [String]) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        for script in scripts {
            configuration.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page))
        }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 200, height: 100), configuration: configuration)
        web.loadHTMLString("<!doctype html><title>page</title>", baseURL: URL(string: "https://track.invalid/"))
        for _ in 0..<250 {
            if !web.isLoading, try await run(web, "document.title", in: .page) as? String == "page" { return web }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw URLError(.timedOut)
    }

    @discardableResult
    private func run(_ web: WKWebView, _ script: String, in world: WKContentWorld) async throws -> Any? {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Any?, Error>) in
            web.evaluateJavaScript(script, in: nil, in: world) { result in
                done.resume(with: result.map { $0 as Any? })
            }
        }
    }

    private func looked(_ web: WKWebView) async throws -> Playing { Playing(try await run(web, PlayerTrack.look, in: Web.world)) }

    private static let sets = """
    window.calls = [];
    navigator.mediaSession.setActionHandler('nexttrack', function (d) { calls.push('next ' + d.action + ' ' + (this === undefined || this === window)); });
    navigator.mediaSession.setActionHandler('previoustrack', function (d) { calls.push('previous ' + d.action); });
    1
    """

    func testHandlersAreKeptCalledAndForgotten() async throws {
        let web = try await page([PlayerTrack.page])
        var now = try await looked(web)
        XCTAssertEqual(now, Playing(nil), "a page that says nothing")
        try await run(web, Self.sets, in: .page)
        now = try await looked(web)
        XCTAssertEqual(now.takes, [.nexttrack, .previoustrack])
        try await run(web, PlayerTrack.go(.nexttrack), in: Web.world)
        try await run(web, PlayerTrack.go(.previoustrack), in: Web.world)
        let calls = try await run(web, "calls.join()", in: .page) as? String
        XCTAssertEqual(calls, "next nexttrack true,previous previoustrack")
        try await run(web, "navigator.mediaSession.setActionHandler('nexttrack', null); 1", in: .page)
        now = try await looked(web)
        XCTAssertEqual(now.takes, [.previoustrack], "null forgets it")
        try await run(web, PlayerTrack.go(.nexttrack), in: Web.world)
        let after = try await run(web, "calls.length", in: .page) as? Int
        XCTAssertEqual(after, 2, "and it is not called again")
    }

    func testTheTitleArtistAndCoversAreRead() async throws {
        let web = try await page([PlayerTrack.page])
        try await run(web, """
            navigator.mediaSession.metadata = new MediaMetadata({ title: 'Nattog', artist: 'Ada Vik', artwork: [
              { src: '/large.png', sizes: '512x512', type: 'image/png' }, { src: 'cover.png', sizes: '96x96', type: 'image/png' }] }); 1
            """, in: .page)
        var now = try await looked(web)
        XCTAssertEqual(now.title, "Nattog")
        XCTAssertEqual(now.artist, "Ada Vik")
        XCTAssertEqual(now.cover?.absoluteString, "https://track.invalid/cover.png", "its whole address")
        let kept = try await run(web, "navigator.mediaSession.metadata.title", in: .page) as? String
        XCTAssertEqual(kept, "Nattog", "the page reads back what it set")
        try await run(web, "navigator.mediaSession.metadata = null; 1", in: .page)
        now = try await looked(web)
        XCTAssertEqual(now, Playing(nil))
    }

    /// What the page sees is what WebKit's own does: the answer, the errors,
    /// and nothing said while it is asked for nothing.
    func testThePageSeesWebKitsOwn() async throws {
        let probe = """
        (function () {
          var out = [], media = navigator.mediaSession;
          function tried(f) { try { out.push(String(f())); } catch (e) { out.push(e.name); } }
          tried(function () { return media.setActionHandler('nexttrack', function () {}); });
          tried(function () { return media.setActionHandler('nexttrack', null); });
          tried(function () { return media.setActionHandler('nexttrack', 3); });
          tried(function () { return media.setActionHandler('nothing', function () {}); });
          tried(function () { return media.setActionHandler('nexttrack'); });
          tried(function () { return MediaSession.prototype.setActionHandler.call({}, 'nexttrack', null); });
          tried(function () { media.metadata = {}; });
          tried(function () { media.metadata = null; return media.metadata; });
          tried(function () { return MediaSession.prototype.setActionHandler.name + MediaSession.prototype.setActionHandler.length; });
          var names = ['setActionHandler', 'metadata'].map(function (n) {
            var d = Object.getOwnPropertyDescriptor(MediaSession.prototype, n);
            return [d.enumerable, d.configurable, d.writable, typeof d.get, typeof d.set].join();
          });
          return out.concat(names, Object.keys(window).length).join('|');
        })()
        """
        let own = try await run(page([]), probe, in: .page) as? String
        let ours = try await run(page([PlayerTrack.page]), probe, in: .page) as? String
        XCTAssertEqual(ours, own)
        XCTAssertTrue(own?.contains("TypeError") == true, own ?? "")
    }

    /// A handler refused by WebKit is none to call.
    func testARefusedHandlerIsNotKept() async throws {
        let web = try await page([PlayerTrack.page])
        try await run(web, "try { navigator.mediaSession.setActionHandler('nexttrack', 3); } catch (e) {} 1", in: .page)
        let now = try await looked(web)
        XCTAssertEqual(now.takes, [])
    }

    /// Meet's own script wraps the same call, for a name of its own. Either
    /// may come first.
    func testBesideMeetsOwnScript() async throws {
        for scripts in [[MeetPiP.page, PlayerTrack.page], [PlayerTrack.page, MeetPiP.page]] {
            let web = try await page(scripts)
            try await run(web, """
                window.heard = [];
                window.addEventListener('__searchDocPiP:say', function (e) { heard.push(JSON.parse(e.detail).kind); });
                navigator.mediaSession.setActionHandler('enterpictureinpicture', function () { heard.push('entered'); });
                \(Self.sets)
                """, in: .page)
            let now = try await looked(web)
            XCTAssertEqual(now.takes, [.nexttrack, .previoustrack])
            try await run(web, PlayerTrack.go(.nexttrack), in: Web.world)
            try await run(web, MeetPiP.enter, in: Web.world)
            let calls = try await run(web, "calls.concat(heard).join()", in: .page) as? String
            XCTAssertEqual(calls, "next nexttrack true,armed,entered")
        }
    }

    /// Every page carries it, so it is short, and at one byte a letter.
    func testThePageScriptIsSmall() {
        XCTAssertTrue(PlayerTrack.page.unicodeScalars.allSatisfy(\.isASCII))
        XCTAssertLessThanOrEqual(PlayerTrack.page.utf8.count, 2_000)
        XCTAssertFalse(PlayerTrack.page.contains("//"), "its comments are in the source, not in the page")
    }

    // MARK: - in a tab

    /// Read as its row comes and on the page's own word from then on, and
    /// its buttons reach the page with a gesture. Nothing with no row.
    func testATabsTrackFollowsItsPage() async throws {
        let browser = Browser(record: WindowRecord())
        let shows = browser.prefs.showsPlayer
        browser.prefs.showsPlayer = true
        defer {
            browser.closeAll()
            browser.prefs.showsPlayer = shows
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Search.Tab(shy: false, configuration: configuration)
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        tab.web.loadHTMLString("<!doctype html><title>Radio</title>", baseURL: URL(string: "https://track.invalid/"))
        func until(_ done: () -> Bool) async throws {
            for _ in 0..<250 where !done() { try await Task.sleep(for: .milliseconds(20)) }
        }
        try await until { tab.title == "Radio" && !tab.web.isLoading }
        let says = """
        function play(title) { navigator.mediaSession.metadata = new MediaMetadata({ title: title, artist: 'Ada Vik' }); }
        navigator.mediaSession.setActionHandler('nexttrack', function () {
          play(navigator.userActivation && navigator.userActivation.isActive ? 'By hand' : 'By itself'); });
        play('Nattog'); 1
        """
        try await run(tab.web, says, in: .page)
        tab.track.read()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(tab.track.now, Playing(nil), "no row: nothing read")

        tab.track.shown()
        try await until { tab.track.now.title == "Nattog" }
        XCTAssertEqual(tab.track.now.title, "Nattog")
        XCTAssertEqual(tab.track.now.takes, [.nexttrack])
        try await run(tab.web, "play('Morild'); 1", in: .page)
        try await until { tab.track.now.title == "Morild" }
        XCTAssertEqual(tab.track.now.title, "Morild", "its tab's title is the same: the page's word")

        tab.track.press(.previoustrack)
        XCTAssertFalse(tab.track.skipping, "not one the page takes")
        tab.track.press(.nexttrack)
        XCTAssertTrue(tab.track.skipping)
        try await until { tab.track.now.title.hasPrefix("By") }
        XCTAssertEqual(tab.track.now.title, "By hand")

        tab.track.left()
        XCTAssertEqual(tab.track.now, Playing(nil), "another page: nothing of the last one's")
        XCTAssertTrue(tab.track.skipping)
        tab.track.forget()
        XCTAssertFalse(tab.track.skipping)
    }

    /// Quiet between two tracks, a tab whose Next was pressed keeps its row.
    func testTheRowStaysAcrossTheGap() async throws {
        let browser = Browser(record: WindowRecord())
        let before = (browser.prefs.showsPlayer, browser.prefs.defaultSidebar)
        (browser.prefs.showsPlayer, browser.prefs.defaultSidebar) = (true, true)
        defer {
            browser.closeAll()
            (browser.prefs.showsPlayer, browser.prefs.defaultSidebar) = before
        }
        func tab() -> Search.Tab {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let tab = Search.Tab(shy: false, configuration: configuration)
            browser.prepare(tab)
            browser.insert(tab, at: browser.tabs.count)
            return tab
        }
        let music = tab(), here = tab()
        browser.activeID = here.id
        _ = music.web
        music.track.take(Playing(["title": "Nattog", "can": "nexttrack"]))
        music.noisy = true
        music.track.press(.nexttrack)
        music.noisy = false
        XCTAssertTrue(browser.player === music, "between the tracks")
        music.track.putAway()
        music.noisy = true
        music.noisy = false
        XCTAssertNil(browser.player, "gone quiet by itself")
        music.noisy = true
        music.track.press(.nexttrack)
        music.noisy = false
        for _ in 0..<160 where browser.player != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(browser.player, "no next track came: gone after all")
        music.noisy = true
        music.track.press(.nexttrack)
        music.close()
        XCTAssertNil(browser.player, "nor one put down on the way to it")
    }

    // MARK: - the covers

    private func picture(_ width: Int, _ height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        return try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }

    func testACoverIsCutSquareAtTheSizeDrawn() async throws {
        for (width, height) in [(1280, 720), (300, 300), (90, 160)] {
            let made = await Covers.small(try picture(width, height))
            let small = try XCTUnwrap(made)
            XCTAssertEqual(small.width, small.height)
            XCTAssertEqual(small.width, Covers.side, "from \(width)×\(height)")
        }
        let strip = await Covers.small(try picture(4000, 4))
        XCTAssertLessThanOrEqual(strip?.width ?? 0, Covers.side)
        let huge = await Covers.small(try picture(4100, 10))
        XCTAssertNil(huge, "over 4096 pixels: not decoded")
        let words = await Covers.small(Data("<svg xmlns='http://www.w3.org/2000/svg'/>".utf8))
        XCTAssertNil(words)
    }

    func testACoverWrittenInThePage() async throws {
        let base64 = try picture(64, 64).base64EncodedString()
        let written = try XCTUnwrap(URL(string: "data:image/png;base64," + base64))
        let image = await Covers.image(at: written, route: nil, shy: false)
        XCTAssertEqual(image?.size, NSSize(width: 17, height: 17))
        let plain = await Covers.image(at: try XCTUnwrap(URL(string: "data:text/plain,hello")), route: nil, shy: false)
        XCTAssertNil(plain)
    }

    /// Asked for once, without a cookie; a private tab's is not kept; one
    /// that is no picture, or an error, is none.
    func testACoverFromItsSite() async throws {
        Still.reset(try picture(320, 180))
        ProxyNetwork.testProtocols = [Still.self]
        let address = try XCTUnwrap(URL(string: "https://covers-\(UUID().uuidString.lowercased()).example/a.png"))
        for name in [address, address.appending(path: "private")] {
            HTTPCookieStorage.shared.setCookies(HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": "who=me"], for: name), for: name, mainDocumentURL: nil)
        }
        defer { HTTPCookieStorage.shared.cookies(for: address)?.forEach(HTTPCookieStorage.shared.deleteCookie) }
        let first = await Covers.image(at: address, route: nil, shy: false)
        XCTAssertNotNil(first)
        let second = await Covers.image(at: address, route: nil, shy: false)
        XCTAssertTrue(first === second)
        XCTAssertEqual(Still.asked.count, 1, "kept in memory")
        let hidden = address.appending(path: "private")
        for _ in 0..<2 {
            let shy = await Covers.image(at: hidden, route: nil, shy: true)
            XCTAssertNotNil(shy)
        }
        XCTAssertEqual(Still.asked.count, 3, "a private tab's is asked for each time")
        for request in Still.asked { XCTAssertNil(request.value(forHTTPHeaderField: "Cookie")) }

        Still.reset(Data("<html>".utf8))
        let page = await Covers.image(at: address.appending(path: "page"), route: nil, shy: false)
        XCTAssertNil(page)
        Still.reset(try picture(64, 64), status: 404)
        let missing = await Covers.image(at: address.appending(path: "missing"), route: nil, shy: false)
        XCTAssertNil(missing)
    }
}

/// The network, standing still: one answer to every request.
private final class Still: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var body = Data()
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var requests: [URLRequest] = []

    static var asked: [URLRequest] { lock.withLock { requests } }
    static func reset(_ data: Data, status code: Int = 200) {
        lock.withLock { (body, status, requests) = (data, code, []) }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (data, code) = Self.lock.withLock { () -> (Data, Int) in
            Self.requests.append(request)
            return (Self.body, Self.status)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: code, httpVersion: "HTTP/1.1", headerFields: ["Set-Cookie": "seen=1"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
