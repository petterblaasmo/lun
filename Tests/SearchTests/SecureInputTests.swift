import AppKit
import Carbon.HIToolbox
import WebKit
import XCTest
@testable import Search

/// A page that says whether it lost the keys while still in its window: the
/// only way WebKit hears of it and gives the password lock back.
private final class KeyedPage: WKWebView {
    var resignedInWindow = false
    override func resignFirstResponder() -> Bool {
        if window != nil { resignedInWindow = true }
        return super.resignFirstResponder()
    }
}

/// Secure Event Input let go of once no password field has the keys (#693).
@MainActor
final class SecureInputTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func window(_ content: NSView? = nil) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if let content { window.contentView = content }
        window.orderFrontRegardless()
        return window
    }

    private func page() -> KeyedPage {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return KeyedPage(frame: .zero, configuration: configuration)
    }

    /// A page with the keys, swapped for another: it loses them before it
    /// leaves the window, not after.
    func testAPageTakenOffStageLosesTheKeysFirst() {
        let stage = StageView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let host = window(stage)
        defer { host.close() }
        let first = page(), second = page()
        stage.show(first)
        XCTAssertTrue(host.makeFirstResponder(first))
        stage.show(second)
        XCTAssertNil(first.superview)
        XCTAssertTrue(first.resignedInWindow)
    }

    /// A page kept unseen while it parts: in the window still, and without
    /// the keys, or it would keep the lock and what you type.
    func testAPartingPageLosesTheKeys() {
        let stage = StageView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let host = window(stage)
        defer { host.close() }
        let first = page(), second = page()
        stage.show(first)
        XCTAssertTrue(host.makeFirstResponder(first))
        stage.keep(first)
        stage.show(second)
        XCTAssertTrue(first.superview === stage)
        XCTAssertEqual(first.alphaValue, 0)
        XCTAssertFalse(host.firstResponder === first)
        XCTAssertTrue(first.resignedInWindow)
    }

    /// Let go of once it has parted, still with the keys: they go first.
    func testAPageLetGoLosesTheKeysFirst() {
        let stage = StageView(frame: CGRect(x: 0, y: 0, width: 800, height: 500))
        let host = window(stage)
        defer { host.close() }
        let first = page(), second = page()
        stage.show(first)
        stage.keep(first)
        stage.show(second)
        // As a page in the window can still be clicked into.
        XCTAssertTrue(host.makeFirstResponder(first))
        first.resignedInWindow = false
        stage.letGo(first)
        XCTAssertNil(first.superview)
        XCTAssertTrue(first.resignedInWindow)
    }

    /// Only what has the keys in it loses them.
    func testResignTakesTheKeysOnlyFromWhatHasThem() {
        let container = NSView(frame: CGRect(x: 0, y: 0, width: 300, height: 200))
        let inside = NSTextField(frame: CGRect(x: 10, y: 10, width: 120, height: 24))
        let beside = NSTextField(frame: CGRect(x: 10, y: 50, width: 120, height: 24))
        container.addSubview(inside)
        let host = window()
        defer { host.close() }
        host.contentView?.addSubview(container)
        host.contentView?.addSubview(beside)

        XCTAssertTrue(host.makeFirstResponder(inside))
        SecureInput.resign(container)
        XCTAssertTrue(host.firstResponder === host)

        XCTAssertTrue(host.makeFirstResponder(beside))
        SecureInput.resign(container)
        XCTAssertFalse(host.firstResponder === host)
    }

    /// Needed only for a password field of ours or a page you can see, in
    /// the window with the keys.
    func testMayNeedOnlyForAFieldOrAPageSeen() {
        let host = window()
        defer { host.close() }
        let secure = NSSecureTextField(frame: CGRect(x: 10, y: 10, width: 150, height: 24))
        let plain = NSTextField(frame: CGRect(x: 10, y: 44, width: 150, height: 24))
        let web = page()
        web.frame = CGRect(x: 0, y: 80, width: 300, height: 200)
        host.contentView?.addSubview(secure)
        host.contentView?.addSubview(plain)
        host.contentView?.addSubview(web)

        XCTAssertTrue(host.makeFirstResponder(secure))
        XCTAssertTrue(SecureInput.mayNeed(keyWindow: host))
        XCTAssertFalse(SecureInput.mayNeed(keyWindow: nil))

        XCTAssertTrue(host.makeFirstResponder(plain))
        XCTAssertFalse(SecureInput.mayNeed(keyWindow: host))

        // Out first, or AppKit hands the keys to it as the page hides.
        secure.removeFromSuperview()
        XCTAssertTrue(host.makeFirstResponder(web))
        XCTAssertTrue(SecureInput.mayNeed(keyWindow: host))
        web.alphaValue = 0
        XCTAssertFalse(SecureInput.mayNeed(keyWindow: host))
        web.alphaValue = 1
        web.isHidden = true
        XCTAssertFalse(SecureInput.mayNeed(keyWindow: host))
    }

    /// A count left on by this process is taken back once nothing needs it,
    /// and kept while a password field has the keys.
    func testALeftOverCountIsGivenBack() {
        let host = window()
        let secure = NSSecureTextField(frame: CGRect(x: 10, y: 10, width: 150, height: 24))
        host.contentView?.addSubview(secure)
        XCTAssertTrue(host.makeFirstResponder(secure))
        defer {
            SecureInput.drain()
            host.close()
        }
        // Whatever AppKit's field took, plus one left over as WebKit's was.
        SecureInput.drain()
        XCTAssertEqual(EnableSecureEventInput(), noErr)
        XCTAssertTrue(IsSecureEventInputEnabled())

        XCTAssertEqual(SecureInput.releaseIfUnneeded(keyWindow: host), 0)
        XCTAssertTrue(IsSecureEventInputEnabled())

        XCTAssertGreaterThanOrEqual(SecureInput.releaseIfUnneeded(keyWindow: nil), 1)
        // None of this process's left: one more is refused.
        XCTAssertNotEqual(DisableSecureEventInput(), noErr)
    }
}
