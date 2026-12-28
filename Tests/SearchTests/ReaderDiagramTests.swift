import AppKit
import Foundation
import WebKit
import XCTest
@testable import Search

/// A markdown file's mermaid blocks in reading mode (Diagrams.swift), in a
/// real web view on a local http address: drawn, in both looks, with a
/// block Mermaid can't read left as code. In a borderless window far off
/// every screen; LUN_PICTURES keeps the pictures, before and after.
@MainActor
final class ReaderDiagramTests: XCTestCase {
    private var server: LocalPageServer!
    private var windows: [NSWindow] = []

    private static let readme = """
    # Release flow

    How a change gets to people.

    ```mermaid
    flowchart LR
      A[Branch] --> B{Tests pass?}
      B -- yes --> C[Pull request]
      B -- no --> A
      C --> D[Release]
    ```

    A block Mermaid can't read:

    ```mermaid
    this is not a diagram {{{
    ```

    ```swift
    let answer = 42
    ```
    """

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        server = try LocalPageServer([
            "/README.md": .init(type: "text/markdown; charset=utf-8", body: Self.readme),
        ])
    }

    override func tearDown() async throws {
        server.stop()
        server = nil
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    func testTheLibraryComesWithLun() {
        XCTAssertNotNil(Diagrams.library(), "Mermaid/mermaid.js is missing")
    }

    /// The app carries the library packed (build.sh); the tests run without a
    /// bundle and read the checkout's plain one, so the packed form is read
    /// here from a folder of its own. A damaged one is no library, not a crash.
    func testThePackedLibraryIsRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertNil(Diagrams.library(in: folder))

        let script = String(repeating: "var mermaid = { é: 1 };\n", count: 500)
        let packed = folder.appendingPathComponent(Diagrams.packedName)
        try (Data(script.utf8) as NSData).compressed(using: .lzma).write(to: packed)
        XCTAssertEqual(Diagrams.library(in: folder), script)

        try Data("not packed".utf8).write(to: packed)
        XCTAssertNil(Diagrams.library(in: folder))
    }

    func testOnlyAMermaidBlockWantsDrawing() {
        XCTAssertTrue(Diagrams.wanted(Markdown.page(Self.readme, base: nil).html))
        XCTAssertFalse(Diagrams.wanted(Markdown.page("# Hi\n\n```swift\nlet a = 1\n```", base: nil).html))
        XCTAssertFalse(Diagrams.wanted(Markdown.page("Say `language-mermaid` in a sentence.", base: nil).html))
    }

    func testMermaidBlocksAreDrawnInBothLooks() async throws {
        let web = try await reading("light")
        let drawn = await draw(web)
        XCTAssertEqual(drawn, 1)

        let left = try await call(web, """
        var reader = document.getElementById('office-reader');
        var figure = reader.querySelector('figure.office-diagram');
        function shown(look) {
          var one = figure.querySelector('.office-diagram-' + look);
          return getComputedStyle(one).display !== 'none';
        }
        var light = shown('light'), dark = shown('dark');
        document.documentElement.setAttribute('data-office-look', 'dark');
        var lightInDark = shown('light'), darkInDark = shown('dark');
        return {
          figures: reader.querySelectorAll('figure.office-diagram').length,
          svgs: figure.querySelectorAll('svg').length,
          labels: figure.querySelector('.office-diagram-light').textContent,
          light: light, dark: dark, lightInDark: lightInDark, darkInDark: darkInDark,
          leftAsCode: reader.querySelectorAll('pre > code.language-mermaid').length,
          swift: reader.querySelectorAll('pre > code.language-swift').length,
          strays: document.body.children.length,
          scripts: document.querySelectorAll('script').length
        };
        """) as? [String: Any]
        XCTAssertEqual(left?["figures"] as? Int, 1)
        XCTAssertEqual(left?["svgs"] as? Int, 2, "one drawing for each look")
        XCTAssertTrue((left?["labels"] as? String ?? "").contains("Pull request"))
        XCTAssertEqual(left?["light"] as? Bool, true)
        XCTAssertEqual(left?["dark"] as? Bool, false)
        XCTAssertEqual(left?["lightInDark"] as? Bool, false)
        XCTAssertEqual(left?["darkInDark"] as? Bool, true)
        XCTAssertEqual(left?["leftAsCode"] as? Int, 1, "the block Mermaid can't read stays as code")
        XCTAssertEqual(left?["swift"] as? Int, 1)
        XCTAssertEqual(left?["strays"] as? Int, 1, "Mermaid leaves nothing of its own behind in the page")
        XCTAssertEqual(left?["scripts"] as? Int, 0, "Mermaid runs in its own world, not as a page script")

        // The page's own scripts never see Mermaid.
        let seen = try await call(web, "return typeof mermaid;", world: .page) as? String
        XCTAssertEqual(seen, "undefined")
    }

    /// Drawn in the reading page's greys, in both looks, not in Mermaid's
    /// lavender: a box filled with the wash, and nothing in either drawing
    /// in a colour that isn't a grey.
    func testDiagramsWearTheReadingPagesGreys() async throws {
        let web = try await reading("light")
        _ = await draw(web)
        let found = try await call(web, """
        function grey(value) {
          var m = /rgba?\\(([^)]*)\\)/.exec(value);
          if (!m) return true;
          var p = m[1].split(',').map(parseFloat);
          return Math.abs(p[0] - p[1]) <= 2 && Math.abs(p[1] - p[2]) <= 2;
        }
        var answer = {coloured: []};
        ['light', 'dark'].forEach(function (look) {
          var svg = document.querySelector('figure.office-diagram .office-diagram-' + look + ' svg');
          var box = svg.querySelector('.node rect, .node polygon, .node path');
          answer[look] = box ? getComputedStyle(box).fill : null;
          svg.querySelectorAll('*').forEach(function (el) {
            var s = getComputedStyle(el);
            [s.fill, s.stroke, s.color, s.backgroundColor].forEach(function (v) {
              if (!grey(v)) answer.coloured.push(look + ' ' + el.tagName + ' ' + v);
            });
          });
        });
        return answer;
        """) as? [String: Any]
        XCTAssertEqual(found?["light"] as? String, rgb(Diagrams.looks["light"]?["wash"]))
        XCTAssertEqual(found?["dark"] as? String, rgb(Diagrams.looks["dark"]?["wash"]))
        XCTAssertEqual((found?["coloured"] as? [String])?.prefix(5), [], "only greys")
    }

    /// Diagrams.looks says the reading page's colours over again, for
    /// Mermaid: they're the sheet's own, in both looks.
    func testDiagramColoursAreTheReadingPagesOwn() async throws {
        let web = try await reading("light")
        let sheet = try await call(web, """
        var probe = document.createElement('div');
        document.getElementById('office-reader').appendChild(probe);
        var answer = {};
        ['light', 'dark'].forEach(function (look) {
          document.documentElement.setAttribute('data-office-look', look);
          var one = {};
          [['ground', '--r-ground'], ['ink', '--r-ink'], ['muted', '--r-aside'], ['rule', '--r-rule']].forEach(function (pair) {
            probe.style.color = 'var(' + pair[1] + ')';
            one[pair[0]] = getComputedStyle(probe).color;
          });
          answer[look] = one;
        });
        probe.remove();
        return answer;
        """) as? [String: [String: String]]
        for look in ["light", "dark"] {
            for name in ["ground", "ink", "muted", "rule"] {
                XCTAssertEqual(sheet?[look]?[name], rgb(Diagrams.looks[look]?[name]), "\(look) \(name)")
            }
        }
    }

    /// On warm paper it is the light drawing, the paper let through its
    /// whites, rather than a third one.
    func testOnPaperTheLightDrawingLetsThePaperThrough() async throws {
        let web = try await reading("paper")
        _ = await draw(web)
        let found = try await call(web, """
        var figure = document.querySelector('figure.office-diagram');
        return [getComputedStyle(figure.querySelector('.office-diagram-light')).display,
                getComputedStyle(figure.querySelector('.office-diagram-dark')).display,
                getComputedStyle(figure).mixBlendMode];
        """) as? [String]
        XCTAssertEqual(found, ["block", "none", "multiply"])
    }

    /// Drawing a second time finds nothing left to draw: the library is run
    /// once a page, and a drawn block is a figure, not code.
    func testDrawingAgainDrawsNothingMore() async throws {
        let web = try await reading("light")
        let first = await draw(web)
        let second = await draw(web)
        XCTAssertEqual(first, 1)
        XCTAssertEqual(second, 0)
    }

    func testPictures() async throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else {
            throw XCTSkip("LUN_PICTURES not set")
        }
        for look in ["light", "paper", "dark"] {
            let web = try await reading(look, shown: true)
            try await picture(web, to: URL(fileURLWithPath: folder).appendingPathComponent("mermaid-before-\(look).png"))
            _ = await draw(web)
            try await picture(web, to: URL(fileURLWithPath: folder).appendingPathComponent("mermaid-after-\(look).png"))
        }
    }

    // MARK: - plumbing

    /// The README in reading mode, as Tab.toggleReader puts it there.
    private func reading(_ look: String, shown: Bool = false) async throws -> WKWebView {
        let web = try await open("/README.md", shown: shown, dark: look == "dark")
        let lookup = try await call(web, Reader.twin)
        let found = try XCTUnwrap(lookup as? [String: Any])
        let twin = Markdown.page(try XCTUnwrap(found["text"] as? String), base: server.url("/README.md"))
        let answer = try await call(web, Reader.show, [
            "html": twin.html, "title": twin.title ?? "", "from": "127.0.0.1 · markdown",
            "sheet": Reader.sheet, "readerLook": look,
        ])
        XCTAssertEqual(answer as? String, "read")
        return web
    }

    /// A "#rrggbb" as getComputedStyle says it.
    private func rgb(_ hex: String?) -> String? {
        guard let hex, hex.count == 7, let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        return "rgb(\(value >> 16), \(value >> 8 & 0xff), \(value & 0xff))"
    }

    private func draw(_ web: WKWebView) async -> Int {
        await withCheckedContinuation { done in Diagrams.draw(in: web) { done.resume(returning: $0) } }
    }

    private func picture(_ web: WKWebView, to file: URL) async throws {
        try await Task.sleep(for: .milliseconds(300))
        let image: NSImage = try await withCheckedThrowingContinuation { done in
            web.takeSnapshot(with: nil) { image, error in
                if let image { done.resume(returning: image) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: file)
    }

    private var holding: [Loaded] = []

    private func open(_ path: String, shown: Bool, dark: Bool) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 820, height: 760), configuration: configuration)
        if shown {
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 820, height: 760),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = web
            window.orderFrontRegardless()
            windows.append(window)
        }
        let loaded = Loaded()
        holding.append(loaded)
        web.navigationDelegate = loaded
        web.load(URLRequest(url: server.url(path)))
        try await loaded.wait()
        return web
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
