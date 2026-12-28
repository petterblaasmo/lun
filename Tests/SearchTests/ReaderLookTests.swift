import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// What an article wears in reading mode (Reader.worn): its text's size, its
/// letters and its ground, put on an article already up without losing the
/// place in it, read easily on each ground, and black on white from a
/// printer. In real web views in no window or one far off every screen;
/// LUN_PICTURES keeps the pictures.
@MainActor
final class ReaderLookTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var holding: [Loaded] = []
    private var browsers: [Browser] = []
    private var kept: [String: Any?] = [:]
    private static let keys = [Reader.lookKey, Reader.faceKey, Reader.sizeKey, "reader.follows"]

    private static let words = "The fjord was still that morning, and the ferry came in late with its lamps lit. "
    private static let article = "<h1>Seven fjords by ferry</h1>"
        + "<p id=\"first\">\(words)<a href=\"/timetable\">The timetable</a> says so, and so does <code>let boat = 7</code>.</p>"
        + "<h2>The first crossing</h2><blockquote><p>Bring a jumper, even in July.</p></blockquote>"
        + "<pre><code>func board(_ ferry: Ferry) { }</code></pre>"
        + "<figure><svg width=\"400\" height=\"200\"><rect width=\"400\" height=\"200\" fill=\"#7fa3b5\"/></svg><figcaption>The ferry, leaving.</figcaption></figure>"
        + "<table><tr><th>Ferry</th><th>Leaves</th></tr><tr><td>Fram</td><td><code>08:15</code></td></tr></table>"
        + (0..<40).map { "<p id=\"p\($0)\">Paragraph \($0). \(String(repeating: words, count: 5))</p>" }.joined()

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        for key in Self.keys {
            kept[key] = Store.settings.object(forKey: key)
            Store.settings.removeObject(forKey: key)
        }
    }

    override func tearDown() async throws {
        for (key, value) in kept {
            if let value { Store.settings.set(value, forKey: key) } else { Store.settings.removeObject(forKey: key) }
        }
        kept.removeAll()
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        holding.removeAll()
        try await super.tearDown()
    }

    // MARK: - what is kept

    func testItStartsAsItWas() {
        XCTAssertEqual(Reader.look, .system)
        XCTAssertEqual(Reader.face, .serif)
        XCTAssertEqual(Reader.size, 18)
        XCTAssertTrue(Reader.sizes.contains(Reader.usualSize))
    }

    func testWhatIsChosenIsKept() {
        Store.settings.set("paper", forKey: Reader.lookKey)
        Store.settings.set("sans", forKey: Reader.faceKey)
        Store.settings.set(25, forKey: Reader.sizeKey)
        XCTAssertEqual(Reader.worn["readerLook"] as? String, "paper")
        XCTAssertEqual(Reader.worn["readerFace"] as? String, "sans")
        XCTAssertEqual(Reader.worn["readerSize"] as? Int, 25)
        // A choice this Lun doesn't know is none, not a broken page.
        Store.settings.set("mauve", forKey: Reader.lookKey)
        Store.settings.set("runes", forKey: Reader.faceKey)
        Store.settings.set(400, forKey: Reader.sizeKey)
        XCTAssertEqual(Reader.look, .system)
        XCTAssertEqual(Reader.face, .serif)
        XCTAssertEqual(Reader.size, 32)
    }

    func testTheSizeStopsAtBothEnds() {
        XCTAssertEqual(Reader.sizes, Reader.sizes.sorted())
        XCTAssertEqual(Reader.size(18, steps: 1), 20)
        XCTAssertEqual(Reader.size(18, steps: -1), 16)
        XCTAssertEqual(Reader.size(32, steps: 1), 32)
        XCTAssertEqual(Reader.size(14, steps: -1), 14)
        XCTAssertEqual(Reader.size(21, steps: 0), 20, "A size with no step of its own is taken for the nearest")
        var size = Reader.sizes[0]
        for _ in 0..<20 { size = Reader.size(size, steps: 1) }
        XCTAssertEqual(size, Reader.sizes.last)
    }

    // MARK: - on the page

    func testEachChoiceReachesTheArticle() async throws {
        let web = try await read(wearing("paper", "sans", 25))
        let opened = try await look(web)
        XCTAssertEqual(opened["ground"] as? String, "rgb(248, 241, 227)")
        XCTAssertEqual(opened["size"] as? String, "25px")
        XCTAssertTrue((opened["face"] as? String ?? "").contains("apple-system"), "\(opened)")

        try await change(web, wearing("dark", "serif", 14))
        let changed = try await look(web)
        XCTAssertEqual(changed["ground"] as? String, "rgb(28, 28, 28)")
        XCTAssertEqual(changed["size"] as? String, "14px")
        XCTAssertTrue((changed["face"] as? String ?? "").contains("ui-serif"), "\(changed)")
        XCTAssertGreaterThanOrEqual(changed["least"] as? Double ?? 0, 12, "Nothing under 12, however small the text")
    }

    /// Larger text gets longer lines of the same words, not fewer in each.
    func testTheLinesGrowWithTheText() async throws {
        let web = try await read(wearing("light", "serif", 18), width: 1600)
        let usual = try await width(web)
        XCTAssertEqual(usual, 38 * 18, accuracy: 1)
        try await change(web, wearing("light", "serif", 28))
        let large = try await width(web)
        XCTAssertEqual(large, 38 * 28, accuracy: 1)
    }

    /// The line at the top of the window is there still, at every size, and
    /// back at the usual one the page is where it began: a few presses in a
    /// row don't walk along it. The page isn't loaded again.
    func testTheSizeChangesWithoutLosingThePlace() async throws {
        let web = try await read(wearing("light", "serif", 18))
        _ = try await call(web, "window.stillHere = true; document.getElementById('p20').scrollIntoView(); window.scrollBy(0, 77);")
        let place = """
        var at = document.caretRangeFromPoint(document.getElementById('p20').getBoundingClientRect().left + 3, 6);
        return { y: window.scrollY, top: document.getElementById('p20').getBoundingClientRect().top,
                 tall: document.getElementById('p20').getBoundingClientRect().height, still: window.stillHere === true,
                 paragraph: at.startContainer.parentElement.id };
        """
        let began = try await answer(web, place)
        let y = try XCTUnwrap(began["y"] as? Double)
        for size in [20, 25, 32, 22, 14, 18] {
            try await change(web, wearing(size == 25 ? "paper" : "light", size == 32 ? "sans" : "serif", size))
            let now = try await answer(web, place)
            XCTAssertEqual(now["paragraph"] as? String, "p20", "at \(size)")
            XCTAssertEqual(now["still"] as? Bool, true, "at \(size): the page is the same one")
        }
        let ended = try await answer(web, place)
        XCTAssertEqual(ended["y"] as? Double ?? -1, y, accuracy: 1)
        XCTAssertEqual(ended["top"] as? Double ?? 0, try XCTUnwrap(began["top"] as? Double), accuracy: 1)
    }

    /// At the head of an article nothing is held: the title stays in sight.
    func testAtTheHeadItStaysAtTheHead() async throws {
        let web = try await read(wearing("light", "serif", 18))
        try await change(web, wearing("light", "serif", 32))
        let y = try await call(web, "return window.scrollY;") as? Double
        XCTAssertEqual(y, 0)
    }

    /// The button in the corner never lies over the text: not in a narrow
    /// window, not in one half of a split, and not at any size.
    func testTheTextKeepsClearOfTheButton() async throws {
        let taken = Double(ReaderLook.margin + ReaderLook.width)
        XCTAssertLessThan(taken, Double(Reader.room))
        let web = try await read(wearing("light", "serif", 18))
        for width in [320, 420, 640, 800, 1300] {
            web.setFrameSize(NSSize(width: width, height: 700))
            try await until { try await self.call(web, "return window.innerWidth;") as? Double == Double(width) }
            for size in [14, 18, 32] {
                try await change(web, wearing("light", "serif", size))
                let found = try await answer(web, """
                var reader = document.getElementById('office-reader');
                var right = 0;
                reader.querySelectorAll('p,pre,h1,h2,td,figcaption').forEach(function (el) {
                  right = Math.max(right, el.getBoundingClientRect().right);
                });
                return { free: window.innerWidth - right, wide: document.documentElement.scrollWidth - document.documentElement.clientWidth };
                """)
                XCTAssertGreaterThanOrEqual(found["free"] as? Double ?? 0, taken, "\(size) in \(width)")
                XCTAssertEqual(found["wide"] as? Double, 0, "\(size) in \(width): nothing to scroll sideways to")
            }
        }
    }

    // MARK: - easy to read

    /// Text, links, code and tables at 4.5 to 1 or more on warm paper, the
    /// small print too; on dark and on white, what is read.
    func testTheContrastOnEachGround() async throws {
        let web = try await read(wearing("paper", "serif", 18))
        let text = ["p:not(.office-from)", "a", "h1", "h2", "blockquote p", "pre code", "p code", "th", "td", "td code"]
        for (ground, parts) in [("paper", text + ["figcaption", ".office-from"]), ("dark", text), ("light", text)] {
            try await change(web, wearing(ground, "serif", 18))
            for part in parts {
                let ratio = try await call(web, """
                function rgb(value) { return value.match(/[\\d.]+/g).map(Number); }
                function light(value) {
                  var c = rgb(value).slice(0, 3).map(function (v) {
                    v /= 255;
                    return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4);
                  });
                  return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
                }
                var el = document.querySelector('#office-reader ' + part);
                if (!el) return 0;
                var under = el;
                while (under && rgb(getComputedStyle(under).backgroundColor)[3] === 0) under = under.parentElement;
                var a = light(getComputedStyle(el).color), b = light(getComputedStyle(under || document.body).backgroundColor);
                return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
                """, ["part": part]) as? Double
                XCTAssertGreaterThanOrEqual(ratio ?? 0, 4.5, "\(part) on \(ground)")
            }
        }
    }

    /// Whatever is worn on screen, a printer gets black on white.
    func testPrintIsBlackOnWhite() async throws {
        let web = try await read(wearing("dark", "serif", 18))
        web.mediaType = "print"
        for ground in ["dark", "paper", "system", "light"] {
            try await change(web, wearing(ground, "serif", 18))
            let found = try await look(web)
            XCTAssertEqual(found["ground"] as? String, "rgb(255, 255, 255)", ground)
            XCTAssertEqual(found["ink"] as? String, "rgb(0, 0, 0)", ground)
        }
    }

    // MARK: - the row in the site card

    func testTheSiteCardHasARowForAWebPage() throws {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        let tab = try XCTUnwrap(browser.tabs.last)
        XCTAssertFalse(SiteCard.reads(tab), "An empty tab has nothing to read")
        tab.restore(url: try XCTUnwrap(URL(string: "https://ferries.example/")), title: "Ferries")
        XCTAssertTrue(SiteCard.reads(tab))
        XCTAssertEqual(SiteCard.reading(tab), "Reading Mode")
    }

    // MARK: - drawn

    func testTheChoicesDrawn() async throws {
        for (dark, size) in [(false, 18), (true, 18), (false, 32), (false, 14)] {
            Store.settings.set(size, forKey: Reader.sizeKey)
            Store.settings.set(dark ? "dark" : "paper", forKey: Reader.lookKey)
            let rep = try await draw(ReaderChoices(), dark: dark, name: "reader-choices-\(size)")
            XCTAssertEqual(rep.size.width, 212, accuracy: 1)
            XCTAssertLessThan(rep.size.height, 160)
        }
    }

    func testPictures() async throws {
        guard ProcessInfo.processInfo.environment["LUN_PICTURES"] != nil else { throw XCTSkip("LUN_PICTURES not set") }
        let web = try await read(wearing("light", "serif", 18))
        for ground in ["light", "paper", "dark"] {
            for face in ["serif", "sans"] {
                for size in [14, 18, 28] {
                    try await change(web, wearing(ground, face, size))
                    try await Task.sleep(for: .milliseconds(300))
                    let image: NSImage = try await withCheckedThrowingContinuation { done in
                        web.takeSnapshot(with: nil) { image, error in
                            if let image { done.resume(returning: image) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                        }
                    }
                    try keep(try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))), "reader-\(ground)-\(face)-\(size)")
                }
            }
        }
    }

    // MARK: - plumbing

    private func wearing(_ look: String, _ face: String, _ size: Int) -> [String: Any] {
        ["readerLook": look, "readerFace": face, "readerSize": size]
    }

    /// The article in reading mode, as Tab.guess puts it there.
    private func read(_ worn: [String: Any], width: CGFloat = 900) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: width, height: 700), configuration: configuration)
        let loaded = Loaded()
        holding.append(loaded)
        web.navigationDelegate = loaded
        web.loadHTMLString("<!doctype html><title>Ferries</title><nav>menu</nav><article>\(Self.article)</article>",
                           baseURL: URL(string: "http://ferries.example/"))
        try await loaded.wait()
        let answer = try await call(web, Reader.script, worn.merging(["sheet": Reader.sheet]) { _, own in own }, world: .page)
        XCTAssertEqual(answer as? String, "read")
        return web
    }

    private func change(_ web: WKWebView, _ worn: [String: Any]) async throws {
        _ = try await call(web, Reader.change, worn)
    }

    /// The article's ground, ink, letters and size, and its smallest text.
    private func look(_ web: WKWebView) async throws -> [String: Any] {
        try await answer(web, """
        var text = getComputedStyle(document.querySelector('#office-reader #first'));
        var least = 1000;
        document.querySelectorAll('#office-reader *').forEach(function (el) {
          if (el.textContent.trim()) least = Math.min(least, parseFloat(getComputedStyle(el).fontSize));
        });
        return { ground: getComputedStyle(document.body).backgroundColor, ink: text.color,
                 face: text.fontFamily, size: text.fontSize, least: least };
        """)
    }

    private func width(_ web: WKWebView) async throws -> Double {
        try await call(web, "return document.getElementById('first').getBoundingClientRect().width;") as? Double ?? 0
    }

    private func answer(_ web: WKWebView, _ body: String) async throws -> [String: Any] {
        let found = try await call(web, body)
        return try XCTUnwrap(found as? [String: Any])
    }

    private func until(_ done: () async throws -> Bool) async throws {
        for _ in 0..<100 {
            if try await done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func call(_ web: WKWebView, _ body: String, _ arguments: [String: Any] = [:],
                      world: WKContentWorld? = nil) async throws -> Any? {
        let world = world ?? Web.world
        return try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: world) { (result: Result<Any, Error>) in
                continuation.resume(with: result.map { $0 is NSNull ? nil : $0 })
            }
        }
    }

    private func draw<V: View>(_ view: V, dark: Bool, name: String) async throws -> NSBitmapImageRep {
        let root = NSHostingView(rootView: view)
        let size = root.fittingSize
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = root
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(400))
        root.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
        root.cacheDisplay(in: root.bounds, to: rep)
        try keep(rep, "\(name)-\(dark ? "dark" : "light")")
        return rep
    }

    private func keep(_ rep: NSBitmapImageRep, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        private var done = false

        func wait() async throws {
            if done { return }
            try await withCheckedThrowingContinuation { self.continuation = $0 }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            done = true
            continuation?.resume()
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            done = true
            continuation?.resume(throwing: error)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            done = true
            continuation?.resume(throwing: error)
            continuation = nil
        }
    }
}
