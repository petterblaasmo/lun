import AppKit
import WebKit
import XCTest
@testable import Search

/// What a sleeping tab keeps of its page beside its history, its
/// sessionStorage (KeptSession) and its place in a part that scrolls by
/// itself (KeptPlace), is the tab's own: another window's tabs going to
/// sleep leave it alone, and it goes where the history goes. No window is
/// shown.
@MainActor
final class SleepingWindowTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testATabAsleepInEachWindowComesBackWithStorageAndPlace() async throws {
        _ = NSApplication.shared
        let page = LocalPageServer.Page(type: "text/html", body: """
            <!doctype html><title>Ready</title><style>body{margin:0}</style>
            <script>window.first = sessionStorage.getItem('step')</script>
            <div id="panel" style="width:740px;height:530px;overflow:auto"><div style="height:1800px"></div></div>
            """)
        let server = try LocalPageServer(["/one": page, "/two": page, "/empty": page])
        defer { server.stop() }
        let first = Browser(record: WindowRecord())
        let second = Browser(record: WindowRecord())
        defer { first.closeAll(); second.closeAll() }

        func asleep(in browser: Browser, at path: String, empty: Bool = false) async throws -> Tab {
            let tab = SleepFixture.tab(in: browser)
            try await SleepFixture.open(server.url(path), in: tab)
            if !empty {
                _ = try await tab.web.evaluateJavaScript("""
                    sessionStorage.setItem('step', location.pathname);
                    document.querySelector('#panel').scrollTop = 410;
                    """)
            }
            let outcome = await SleepFixture.sleep(tab, in: browser)
            XCTAssertEqual(outcome, "asleep")
            return tab
        }

        let one = try await asleep(in: first, at: "/one")
        let two = try await asleep(in: second, at: "/two")
        // The last to sleep, with nothing to keep: once, only the tabs of
        // this one's window still had what they kept after it.
        let empty = try await asleep(in: first, at: "/empty", empty: true)
        XCTAssertFalse(empty.sleepingSession?.holds("step") ?? false)
        XCTAssertNil(KeptPlace.script(for: empty))

        for (tab, path) in [(one, "/one"), (two, "/two")] {
            try await SleepFixture.wake(tab)
            let step = try await tab.web.evaluateJavaScript("window.first") as? String
            XCTAssertEqual(step, path, "there before the page's own first script")
            let top = try await SleepFixture.value("document.querySelector('#panel').scrollTop", in: tab, until: 410)
            XCTAssertEqual(top, 410, path)
            XCTAssertNil(tab.sleepingSession, "held only until the woken page has it")
            XCTAssertNil(tab.sleepingPlace)
        }
    }

    func testWhatIsKeptGoesWithTheHistoryItWasKeptWith() throws {
        _ = NSApplication.shared
        let there = try XCTUnwrap(URL(string: "https://sleep.invalid/there"))
        let elsewhere = try XCTUnwrap(URL(string: "https://sleep.invalid/elsewhere"))
        func asleep() -> Tab {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            let tab = Tab(configuration: configuration)
            tab.restore(url: there, title: "Asleep", session: .page("[]"), place: "[]")
            XCTAssertTrue(tab.asleep)
            XCTAssertNotNil(tab.sleepingSession)
            XCTAssertNotNil(tab.sleepingPlace)
            return tab
        }
        let ways: [(String, (Tab) -> Void)] = [
            ("sent to another page", { $0.go(to: elsewhere) }),
            ("one of Lun's own pages", { $0.show(InternalPage(.history)) }),
            ("a pin put down where it was", { $0.rest() }),
            ("a pin put down at its home", { $0.rest(at: elsewhere) }),
            ("put at another window's page", { $0.restore(url: elsewhere, title: "Elsewhere") }),
            ("closed", { $0.close() }),
        ]
        for (way, take) in ways {
            let tab = asleep()
            take(tab)
            XCTAssertNil(tab.sleepingSession, way)
            XCTAssertNil(tab.sleepingPlace, way)
            tab.close()
        }
        // Moved to a space with sign-ins of its own: asleep still, at its
        // place, but without what the old space's sites had kept.
        let moved = asleep()
        moved.rehome(in: UUID())
        XCTAssertTrue(moved.asleep)
        XCTAssertNil(moved.sleepingSession, "a sign-in kept there would follow it into another space")
        XCTAssertNotNil(moved.sleepingPlace)
        moved.close()
    }
}
