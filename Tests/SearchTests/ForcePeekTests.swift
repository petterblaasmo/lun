import AppKit
import WebKit
import XCTest
@testable import Search

/// A force click on a link (PageView.forcePress, ForcePeek): the peek a
/// Shift-click opens, out of the link, and macOS's own where there is none.
/// What WebKit makes of it is Tests/force_click_peek.py's.
@MainActor
final class ForcePeekTests: XCTestCase {
    /// What WebKit says is under the finger, as far as it is asked.
    private final class Hit: NSObject {
        @objc let absoluteLinkURL: URL?
        init(_ link: String?) { absoluteLinkURL = link.flatMap(URL.init(string:)) }
    }

    private final class Finger: NSGestureRecognizer {
        override func location(in view: NSView?) -> NSPoint {
            view?.convert(NSPoint(x: 300, y: 500), from: nil) ?? .zero
        }
    }

    private var browser: Browser!
    private var window: NSWindow!
    private var page: PageView!
    private var peeks = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        peeks = browser.prefs.peeksLinks
        browser.prefs.peeksLinks = true
        browser.open(URL(string: "about:blank#one")!, foreground: true)
        window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 1000, height: 700),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 700))
        browser.window = window
        page = try XCTUnwrap(browser.active?.web as? PageView)
        page.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        window.contentView?.addSubview(page)
    }

    override func tearDown() async throws {
        browser.closePeek()
        browser.prefs.peeksLinks = peeks
        page = nil
        window.contentView = nil
        window.close()
        browser.closeAll()
        browser = nil
        window = nil
    }

    private func press(on link: String?) -> Any? { page.forcePress(on: Hit(link), type: 1, userData: nil) }

    /// The names it stands on: without them macOS's preview is back, with
    /// nothing broken, and this says so.
    func testThisWebKitHasTheNames() {
        for name in ["_immediateActionAnimationControllerForHitTestResult:withType:userData:", "_dismissContentRelativeChildWindows"] {
            XCTAssertTrue(WKWebView.instancesRespond(to: NSSelectorFromString(name)), name)
        }
        XCTAssertTrue(ForcePeek.known)
    }

    func testPressedAllTheWayItPeeksOutOfTheLink() async throws {
        let from = try XCTUnwrap(browser.active)
        let count = browser.tabs.count
        // An older press, elsewhere: the finger's own place counts.
        browser.lastPress = (CGPoint(x: 40, y: 50), CACurrentMediaTime())
        let played = try XCTUnwrap(press(on: "https://two.example/page") as? ForcePeek)
        XCTAssertNil(browser.peekTab, "nothing before it is all the way down")
        played.complete(Finger(target: nil, action: nil))
        for _ in 0..<50 where browser.peekTab == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(browser.peekTab?.address, URL(string: "https://two.example/page"))
        XCTAssertEqual(browser.peekFrom, from.id)
        XCTAssertEqual(browser.peekOrigin.press, CGPoint(x: 300, y: 200), "the link, from the top left")
        XCTAssertEqual(browser.tabs.count, count, "no tab for it")
    }

    func testWhatIsNoLinkToPeekAtIsLeftToMacOS() {
        for link in ["mailto:ada@post.example", "tel:+4712345678", "file:///tmp/a.html", "data:text/html,hello", nil] {
            XCTAssertNil(press(on: link), link ?? "no link")
        }
        XCTAssertNil(page.forcePress(on: NSObject(), type: 1, userData: nil), "a WebKit without the names")
    }

    /// Where a Shift-click opens no peek, neither does this.
    func testNotWhereAShiftClickWouldNotPeek() throws {
        browser.prefs.peeksLinks = false
        XCTAssertNil(press(on: "https://two.example/"))
        browser.prefs.peeksLinks = true
        XCTAssertNotNil(press(on: "https://two.example/"))
        browser.peek(URL(string: "about:blank#peeked")!, from: try XCTUnwrap(browser.active))
        XCTAssertNil(press(on: "https://two.example/"), "a peek is up")
    }
}
