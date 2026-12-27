import WebKit
import XCTest
@testable import Search

/// Before macOS 26, a woken tab's sessionStorage is put back by a script of
/// up to 512 KB, which has to go once the page has it (Tab.arm, KeptSession).
@MainActor
final class KeptSessionScriptTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTheScriptGoesWithTheStorageItPutBack() throws {
        _ = NSApplication.shared
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        defer { tab.close() }
        let controller = tab.web.configuration.userContentController

        weak var storage: WKUserScript?
        weak var place: WKUserScript?
        autoreleasepool {
            tab.sleepingSession = .page(#"["https://kept.example",[["step","kept-session-marker"]]]"#)
            tab.sleepingPlace = #"["https://kept.example/","kept-place-marker","",100,0]"#
            tab.rearm()
            storage = controller.userScripts.first { $0.source.contains("kept-session-marker") }
            place = controller.userScripts.first { $0.source.contains("kept-place-marker") }
            XCTAssertNotNil(storage, "the woken page's document gets its storage")
            XCTAssertNotNil(place, "and its place")
        }
        autoreleasepool {
            tab.sleepingSession = nil
            tab.sleepingPlace = nil
            tab.rearm()
            XCTAssertFalse(controller.userScripts.contains { $0.source.contains("kept-session-marker") || $0.source.contains("kept-place-marker") })
        }
        XCTAssertNil(storage, "the storage is still held once the page has it back")
        XCTAssertNil(place, "the place is still held once the page has it back")
    }
}
