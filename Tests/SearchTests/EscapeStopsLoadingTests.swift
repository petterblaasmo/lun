import AppKit
import XCTest
@testable import Search

/// Escape stops a page that is still loading, as in Safari and Chrome, once
/// nothing else wanted it (#748): the page has it first, and only an Escape
/// it hands back unused stops it. No window is shown.
@MainActor
final class EscapeStopsLoadingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .keyDown,
                     at time: TimeInterval = ProcessInfo.processInfo.systemUptime) -> NSEvent {
        NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: time, windowNumber: 0,
                         context: nil, characters: code == 53 ? "\u{1b}" : "a",
                         charactersIgnoringModifiers: code == 53 ? "\u{1b}" : "a", isARepeat: false, keyCode: code)!
    }

    func testOnlyEscapeAloneStops() {
        XCTAssertTrue(PageView.stopsLoading(key(53)))
        XCTAssertFalse(PageView.stopsLoading(key(53, .command)), "⌘Escape is another key's")
        XCTAssertFalse(PageView.stopsLoading(key(53, .option)))
        XCTAssertFalse(PageView.stopsLoading(key(53, .shift)))
        XCTAssertFalse(PageView.stopsLoading(key(53, type: .keyUp)))
        XCTAssertFalse(PageView.stopsLoading(key(0)), "a letter the page didn't use stops nothing")
    }

    func testEscapeThePageHandsBackStopsItsLoad() throws {
        // A server that takes the connection and never answers: the page
        // stays loading until it is stopped.
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        address.sin_port = 0
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, size) }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(server, 8), 0)
        _ = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &size) }
        }
        let port = UInt16(bigEndian: address.sin_port)

        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        defer { browser.closeAll() }
        let tab = browser.open(URL(string: "http://127.0.0.1:\(port)/hangs")!, foreground: true)
        var until = Date().addingTimeInterval(10)
        while !tab.loading, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        try XCTSkipUnless(tab.loading, "the page never started loading here")
        // Loading is said from the moment the page is asked for. Until its
        // process is up and has begun, which takes a busy Mac half a second,
        // WebKit stops nothing it is told to and goes on saying it loads.
        while tab.extensionReturn.navigation == nil, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertNotNil(tab.extensionReturn.navigation, "the page's process never began the load")

        // On its way to the page: the page may want it, to close a pop-up
        // of its own, and the load goes on.
        let escape = key(53)
        tab.web.keyDown(with: escape)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(tab.loading, "Escape on its way to the page stops nothing")

        // A letter handed back unused stops nothing either.
        let letter = key(0)
        tab.web.keyDown(with: letter)
        tab.web.keyDown(with: letter)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(tab.loading, "only Escape stops the page")

        // Handed back unused, as WebKit sends a key back up: the page stops,
        // as a click on the ✕ in place of reload does.
        tab.web.keyDown(with: escape)
        until = Date().addingTimeInterval(5)
        while tab.loading, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertFalse(tab.loading, "Escape the page didn't use stops it")
    }

    /// Stopped the moment it is asked for, before the page's process has
    /// begun it: WebKit goes on saying that it loads, and the tab doesn't.
    /// The next page there loads as any other.
    func testAStopWebKitMissesEndsTheLoadToo() throws {
        let server = try LocalPageServer([
            "/late": .init(type: "text/html", body: "late", breaksOff: 0, holds: 20),
            "/next": .init(type: "text/html", body: "<title>Next</title>next"),
        ])
        defer { server.stop() }
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browser.welcoming = false
        defer { browser.closeAll() }
        func wait(_ done: () -> Bool) {
            let until = Date().addingTimeInterval(10)
            while !done(), Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        }
        let tab = browser.open(server.url("/late"), foreground: true)
        wait { tab.web.isLoading }
        XCTAssertTrue(tab.loading)
        tab.stop()
        wait { !tab.loading }
        XCTAssertFalse(tab.loading, "stopped, it no longer says it loads")

        var said: [Bool] = []
        let watch = tab.nav.$loading.dropFirst().sink { said.append($0) }
        tab.go(to: server.url("/next"))
        wait { tab.title == "Next" && !tab.loading }
        XCTAssertEqual(tab.title, "Next")
        // WebKit may be done with the load it lost in between, on a slow Mac.
        XCTAssertEqual(said.first, true, "the next page says that it loads")
        XCTAssertEqual(said.last, false, "and that it is in")
        watch.cancel()
    }
}
