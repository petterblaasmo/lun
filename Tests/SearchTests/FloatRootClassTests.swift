import AppKit
import WebKit
import XCTest
@testable import Search

/// A page that writes its root's class whole from its own state, as Discord's
/// does when its page loses the keys to the little window: the class the
/// isolation hangs on is put back, and the window shows the video and not
/// the whole page (#1469). Once the video is home, it is left alone.
@MainActor
final class FloatRootClassTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let html = """
    <!doctype html><html class="theme-dark app-focused"><body>
    <canvas width=64 height=36></canvas>
    <video muted playsinline style="width:400px;height:225px"></video>
    <script>
      var canvas = document.querySelector('canvas'), paint = canvas.getContext('2d'), n = 0;
      setInterval(function () {
        paint.fillStyle = 'hsl(' + (n++ * 7 % 360) + ', 80%, 50%)';
        paint.fillRect(0, 0, 64, 36);
      }, 33);
      var video = document.querySelector('video');
      video.srcObject = canvas.captureStream(30);
      video.play();
      // As Discord's root does on blur: its class written whole.
      window.blurred = function () { document.documentElement.setAttribute('class', 'theme-dark'); };
    </script>
    </body></html>
    """

    func testRootClassWrittenWholeWhileFloatingIsPutBack() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 360), configuration: config)
        // Off every screen a window counts as covered, and WebKit gives a
        // page nobody sees no frames.
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if web.responds(to: occlusion) {
            typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
            unsafeBitCast(web.method(for: occlusion), to: Setter.self)(web, occlusion, false)
        }
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 360),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://float-root.invalid/"))

        var playing = false
        for _ in 0..<200 {
            playing = (try? await web.evaluateJavaScript(
                "var v = document.querySelector('video'); !!v && !v.paused && v.readyState >= 2") as? Bool) == true
            if playing { break }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertTrue(playing, "the video plays")

        let found = try await web.evaluateJavaScript(Isolate.on, in: nil, contentWorld: Web.world) as? [String: Any]
        XCTAssertEqual(found?["floating"] as? Bool, true, "the video is isolated")

        // Written and read in one go: put back before anything is drawn.
        let kept = try await web.callAsyncJavaScript("""
            blurred();
            await Promise.resolve();
            return document.documentElement.classList.contains('office-floating');
            """, in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(kept, true, "the isolation's class is put back on the root")
        let theirs = try await web.evaluateJavaScript(
            "document.documentElement.classList.contains('theme-dark')") as? Bool
        XCTAssertEqual(theirs, true, "and the page's own class stays")

        // Home: the root is the page's again.
        _ = try await web.evaluateJavaScript(
            "window.__officeFloatUnwatch && window.__officeFloatUnwatch(); true;", in: nil, contentWorld: Web.world)
        let left = try await web.callAsyncJavaScript("""
            blurred();
            await Promise.resolve();
            return document.documentElement.classList.contains('office-floating');
            """, in: nil, contentWorld: .page) as? Bool
        XCTAssertEqual(left, false, "once the video is home the root's class is left alone")
    }
}
