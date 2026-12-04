import AppKit
import WebKit
import XCTest
@testable import Search

/// Darken This Site on a page that draws its document on a canvas, as
/// Google Docs and Sheets do (#498): the canvas is turned over with the page
/// rather than left white on it, and a picture drawn on a canvas is not.
/// Tests/DuskHarness.swift has more of these, a document's writing on
/// nothing among them.
@MainActor
final class DuskCanvasTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let html = """
    <!doctype html><style>body{background:#fff;color:#222;margin:0}canvas{display:block}</style>
    <canvas id=grid width=400 height=200 style="width:400px;height:200px"></canvas>
    <canvas id=photo width=150 height=100 style="width:150px;height:100px"></canvas>
    <script>
    setTimeout(function () {
      var g = document.getElementById('grid').getContext('2d');
      g.fillStyle = '#fff'; g.fillRect(0, 0, 400, 200);
      g.strokeStyle = '#e2e3e3'; for (var y = 0; y < 200; y += 21) g.strokeRect(0, y + .5, 400, 21);
      g.fillStyle = '#000'; g.font = '13px Arial';
      for (var r = 0; r < 9; r++) g.fillText('Cell ' + r, 6, r * 21 + 15);
      var p = document.getElementById('photo').getContext('2d'), sky = p.createLinearGradient(0, 0, 150, 100);
      sky.addColorStop(0, '#e53935'); sky.addColorStop(.5, '#fdd835'); sky.addColorStop(1, '#1e88e5');
      p.fillStyle = sky; p.fillRect(0, 0, 150, 100);
      document.body.dataset.drawn = '1';
    }, 150);
    </script>
    """

    func testADarkenedPageTurnsADocumentDrawnOnACanvasOverAndLeavesAPictureBe() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.addUserScript(
            Armed.script(Dusk.shared.forced(for: "sheet.example", true), .atDocumentStart, mainFrameOnly: false, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 320), configuration: config)
        // Off every screen a window counts as covered, and WebKit gives a
        // page nobody sees no frames.
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occlusion) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(web.method(for: occlusion), to: Setter.self)(web, occlusion, false)
        }
        // Dark, as the frame is while Search darkens pages.
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 480, height: 320),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = web
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://sheet.example/"))

        var marked = false
        for _ in 0..<120 {
            marked = (try? await web.evaluateJavaScript(
                "document.body && document.body.dataset.drawn === '1' && document.getElementById('grid').hasAttribute('data-office-dusk-paper')") as? Bool) == true
            if marked { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(marked, "the sheet drawn on a canvas is taken for paper")
        try await Task.sleep(nanoseconds: 400_000_000)
        let photo = try await web.evaluateJavaScript("document.getElementById('photo').hasAttribute('data-office-dusk-paper')") as? Bool
        XCTAssertEqual(photo, false, "a picture drawn on a canvas is left as it is")

        // What is drawn: the middle of the sheet, between its rows of text.
        let image: NSImage = try await withCheckedThrowingContinuation { done in
            web.takeSnapshot(with: nil) { image, error in
                if let image { done.resume(returning: image) } else { done.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
            }
        }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
        let scale = Double(rep.pixelsWide) / Double(web.bounds.width)
        let ground = try XCTUnwrap(rep.colorAt(x: Int(300 * scale), y: Int(100 * scale))?.usingColorSpace(.sRGB))
        XCTAssertLessThan(ground.brightnessComponent, 0.2, "the sheet is drawn dark: \(ground)")
    }
}
