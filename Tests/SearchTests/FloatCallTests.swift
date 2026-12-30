import AppKit
import WebKit
import XCTest
@testable import Search

/// Somebody on a call in the floating window (Float.devices): which buttons
/// it has, and whose picture a video shows. The call itself, camera and
/// connection, is Tests/float_call.py's.
@MainActor
final class FloatCallTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func buttons(_ controls: Float.Controls) -> [String] {
        controls.subviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }.compactMap { $0.accessibilityLabel() }.filter { !$0.isEmpty }
    }

    func testACallHasItsDevicesAndAVideoItsOwnButtons() throws {
        let controls = Float.Controls(frame: NSRect(x: 0, y: 0, width: 440, height: 247))
        let video = controls.subviews.filter { !$0.isHidden }.count
        // Its own have names or not as the Mac's symbols do.
        XCTAssertEqual(buttons(controls).filter { $0.contains("Microphone") || $0.contains("Camera") }, [], "an ordinary video has neither device")

        controls.devices = Tab.Capture(camera: .active, microphone: .muted)
        XCTAssertEqual(Set(buttons(controls)), ["Close (You Stay on the Call)", "Back to Tab", "Resume Microphone", "Pause Camera"])
        controls.devices = Tab.Capture(camera: .none, microphone: .active)
        XCTAssertEqual(Set(buttons(controls)), ["Close (You Stay on the Call)", "Back to Tab", "Pause Microphone"],
                       "no button for a device the page doesn't use")

        controls.devices = nil
        XCTAssertEqual(controls.subviews.filter { !$0.isHidden }.count, video, "and a video's come back")
    }

    func testAPressAsksAndShowsNothingBeforeWebKitDoes() throws {
        let controls = Float.Controls(frame: NSRect(x: 0, y: 0, width: 440, height: 247))
        controls.devices = Tab.Capture(camera: .active, microphone: .active)
        var asked: [Float.Device] = []
        controls.onDevice = { asked.append($0) }
        let microphone = try XCTUnwrap(controls.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == "Pause Microphone" })
        microphone.performClick(nil)
        XCTAssertEqual(asked, [.microphone])
        XCTAssertEqual(microphone.accessibilityLabel(), "Pause Microphone", "still live, as far as anybody knows")
        controls.devices = Tab.Capture(camera: .active, microphone: .muted)
        XCTAssertEqual(microphone.accessibilityLabel(), "Resume Microphone")
    }

    /// A picture made in the page is as good as your own camera's, blurred:
    /// not somebody else's. A film is nobody's.
    func testAPictureMadeHereIsNotSomebodyElses() async throws {
        _ = NSApplication.shared
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        let loaded = expectation(description: "loaded")
        let waiter = Loaded { loaded.fulfill() }
        web.navigationDelegate = waiter
        web.loadHTMLString("""
        <canvas id=c></canvas><video id=drawn></video><video id=film></video>
        <script>c.getContext('2d'); drawn.srcObject = c.captureStream(5);</script>
        """, baseURL: URL(string: "https://call.example"))
        await fulfillment(of: [loaded], timeout: 20)
        _ = try await web.evaluateJavaScript(Isolate.asking(.other) + "; 0", in: nil, contentWorld: Web.world)
        let said = try await web.evaluateJavaScript(
            "['drawn', 'film'].map(function (id) { return String(window.__officeFloatTheirs(document.getElementById(id))); })",
            in: nil, contentWorld: Web.world) as? [String]
        XCTAssertEqual(said, ["false", "null"])
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        let done: () -> Void
        init(_ done: @escaping () -> Void) { self.done = done }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done() }
    }
}
