import AppKit
import WebKit
import XCTest
@testable import Search

/// A video's picture goes on as its speed changes (#1803): no page is made
/// with WebKit's long sound buffer. What it does to the picture, and what it
/// costs, is measured in Tests/video_speed_gaps.py.
@MainActor
final class SoundBufferTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        try XCTSkipIf(SoundBuffer.isLong(WKPreferences()) == nil, "this WebKit has no such setting")
    }

    func testATabsPageIsMadeWithoutIt() {
        XCTAssertEqual(SoundBuffer.isLong(WKPreferences()), true, "WebKit's own way")
        for tab in [Tab(), Tab(shy: true)] {
            XCTAssertEqual(SoundBuffer.isLong(tab.web.configuration.preferences), false)
            tab.close()
        }
    }

    func testAWebsiteInTheSidePanelIsMadeWithoutIt() throws {
        let browser = Browser(record: WindowRecord())
        let pages = SidePanelPages.shared
        defer {
            pages.drop(in: browser)
            browser.closeAll()
        }
        pages.loadSite(try XCTUnwrap(URL(string: "about:blank")), space: browser.spaceID, in: browser)
        let web = try XCTUnwrap(pages.site(in: browser))
        XCTAssertEqual(SoundBuffer.isLong(web.configuration.preferences), false)
    }

    @available(macOS 15.4, *)
    func testAnExtensionsPagesAreMadeWithoutIt() throws {
        let views = try XCTUnwrap(Extensions.of(Profile.personalID).controller.configuration.webViewConfiguration)
        XCTAssertEqual(SoundBuffer.isLong(views.preferences), false)
    }

    func testAWebKitWithoutTheSettingIsLeftAlone() {
        let old = OldPreferences()
        SoundBuffer.keepShort(old)
        XCTAssertNil(SoundBuffer.isLong(old))
        old.knowsTheSetting = true
        XCTAssertEqual(SoundBuffer.isLong(old), true, "never set")
    }
}

/// The preferences of a WebKit that has no such setting.
private final class OldPreferences: WKPreferences {
    nonisolated(unsafe) var knowsTheSetting = false

    override func responds(to selector: Selector!) -> Bool {
        if !knowsTheSetting, NSStringFromSelector(selector).lowercased().contains("lowpowervideo") { return false }
        return super.responds(to: selector)
    }
}
