import AppKit
import WebKit
import XCTest
@testable import Search

/// Google Sheets darkened with ⇧⌘D takes edits (#1219, upstream Search
/// #2196). Sheets reads back the computed colour of what is typed into its
/// cell editor, to keep as the cell's, and its parser knows hex, rgb() and
/// names but no oklch(): darkened, the next edit threw "An error occurred".
/// On Google's editors what is being typed computes to the colours Google
/// wrote and is turned over by the filter instead; the page around it, and
/// an editor on any other site (a mail's compose box), are darkened as
/// before.
///
/// The page is a stand-in for a sheet, made as Sheets makes its own (read
/// off a public sheet): the grid on a canvas, and over the cell being typed
/// into a box, `#waffle-rich-text-editor.cell-input[contenteditable=true]`,
/// whose writing comes from the body's rule and its ground from
/// `.cell-input`'s, both through Google's colour variables, and what is
/// typed in a span with its colour in its style attribute.
@MainActor
final class DuskGoogleEditorsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let html = """
    <!doctype html><style>
    body{color:var(--gm3-sys-color-on-surface,#1f1f1f);background:var(--gm3-sys-color-surface,#fff);margin:0;font:13px Arial}
    .bar{background:#f9fbfd;padding:6px}
    canvas{display:block}
    .input-box{position:absolute;left:100px;top:50px;width:120px;height:21px;box-shadow:0 0 0 2px #1a73e8}
    .cell-input{width:100%;height:100%;margin:0;outline:none;white-space:pre-wrap;background-color:var(--gm3-sys-color-surface,#fff)}
    </style>
    <div class=bar>File  Edit  View</div>
    <canvas id=grid width=400 height=200 style="width:400px;height:200px"></canvas>
    <div class=input-box><div id=waffle-rich-text-editor class=cell-input contenteditable=true role=textbox></div></div>
    <p id=outside style="color:#000000">Outside an editor</p>
    <script>
    setTimeout(function () {
      var g = document.getElementById('grid').getContext('2d');
      g.fillStyle = '#fff'; g.fillRect(0, 0, 400, 200);
      g.strokeStyle = '#e2e3e3'; for (var y = 0; y < 200; y += 21) g.strokeRect(0, y + .5, 400, 21);
      g.fillStyle = '#000'; g.font = '13px Arial';
      for (var r = 0; r < 9; r++) g.fillText('Cell ' + r, 6, r * 21 + 15);
      var typed = document.createElement('span');
      typed.id = 'typed'; typed.setAttribute('style', 'color:#000000'); typed.textContent = 'Typed';
      document.getElementById('waffle-rich-text-editor').appendChild(typed);
      document.body.dataset.drawn = '1';
    }, 150);
    </script>
    """

    func testOnlyGoogleEditorsKeepWhatIsTyped() {
        XCTAssertTrue(Dusk.keepsEditors("docs.google.com"))
        XCTAssertFalse(Dusk.keepsEditors("mail.google.com"))
        XCTAssertFalse(Dusk.keepsEditors("google.com"))
        XCTAssertFalse(Dusk.keepsEditors("example.org"))
    }

    func testADarkenedSheetTypesInColoursSheetsCanRead() async throws {
        let (web, window) = try await darkened(on: "docs.google.com")
        defer { window.orderOut(nil) }

        let typed = try await colour("#typed", "color", in: web)
        XCTAssertEqual(typed, "rgb(0, 0, 0)", "what is typed computes to the colour Google wrote")
        let writing = try await colour("#waffle-rich-text-editor", "color", in: web)
        XCTAssertEqual(writing, "rgb(31, 31, 31)", "the editor's own writing, inherited from the body, is Google's")
        let ground = try await colour("#waffle-rich-text-editor", "backgroundColor", in: web)
        XCTAssertEqual(ground, "rgb(255, 255, 255)", "and its ground")
        let filter = try await colour("#waffle-rich-text-editor", "filter", in: web)
        XCTAssertTrue(filter.contains("invert(1)"), "the editor is turned over instead: \(filter)")
        let marked = try await web.evaluateJavaScript("document.getElementById('typed').hasAttribute('data-office-dusk-style')") as? Bool
        XCTAssertEqual(marked, false, "nothing of ours goes on what is typed")

        // The page around it is darkened as before, the grid with it.
        let outside = try await colour("#outside", "color", in: web)
        XCTAssertTrue(outside.hasPrefix("oklch("), "writing outside the editor is darkened: \(outside)")
        let body = try await colour("body", "backgroundColor", in: web)
        XCTAssertTrue(body.hasPrefix("oklch("), "the page's ground is darkened: \(body)")
        let paper = try await web.evaluateJavaScript("document.getElementById('grid').hasAttribute('data-office-dusk-paper')") as? Bool
        XCTAssertEqual(paper, true, "the grid drawn on a canvas is turned over")

        // What shows: the editor dark on the darkened sheet, not a white box.
        let image: NSImage = try await withCheckedThrowingContinuation { done in
            web.takeSnapshot(with: nil) { image, error in
                if let image { done.resume(returning: image) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        let scale = Double(rep.pixelsWide) / Double(web.bounds.width)
        let box = try XCTUnwrap(rep.colorAt(x: Int(200 * scale), y: Int(60 * scale))?.usingColorSpace(.sRGB))
        XCTAssertLessThan(box.brightnessComponent, 0.3, "the editor is drawn dark: \(box)")
    }

    func testAnEditorOnAnotherSiteIsDarkenedAsBefore() async throws {
        let (web, window) = try await darkened(on: "mail.example")
        defer { window.orderOut(nil) }
        let typed = try await colour("#typed", "color", in: web)
        XCTAssertTrue(typed.hasPrefix("oklch("), "a compose box's colours are darkened: \(typed)")
        let filter = try await colour("#waffle-rich-text-editor", "filter", in: web)
        XCTAssertEqual(filter, "none", "and nothing is turned over")
    }

    /// The page on `host`, darkened as ⇧⌘D darkens a site, once it has drawn
    /// and what was typed has been looked at.
    private func darkened(on host: String) async throws -> (WKWebView, NSWindow) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            Armed.script(Dusk.shared.forced(for: host, true), .atDocumentStart, mainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 320), configuration: config)
        // Off every screen a window counts as covered, and WebKit gives a
        // page nobody sees no frames.
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occlusion) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(web.method(for: occlusion), to: Setter.self)(web, occlusion, false)
        }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 320),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = web
        window.orderFrontRegardless()
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://\(host)/"))

        var drawn = false
        for _ in 0..<120 {
            drawn = (try? await web.evaluateJavaScript(
                "document.body && document.body.dataset.drawn === '1' && document.getElementById('grid').hasAttribute('data-office-dusk-paper')") as? Bool) == true
            if drawn { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(drawn, "the page drew and was darkened")
        // A frame or two for what was typed to be marked, as it would be.
        try await Task.sleep(nanoseconds: 400_000_000)
        return (web, window)
    }

    private func colour(_ selector: String, _ property: String, in web: WKWebView) async throws -> String {
        let value = try await web.evaluateJavaScript("getComputedStyle(document.querySelector('\(selector)')).\(property)") as? String
        return try XCTUnwrap(value, "\(selector) \(property)")
    }
}
