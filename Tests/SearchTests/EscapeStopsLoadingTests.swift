import AppKit
import WebKit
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
        browser.newsShowing = false
        defer { browser.closeAll() }
        let tab = browser.open(URL(string: "http://127.0.0.1:\(port)/hangs")!, foreground: true)
        var until = Date().addingTimeInterval(10)
        while !tab.loading, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        try XCTSkipUnless(tab.loading, "the page never started loading here")

        // On its way to the page: the page may want it, to close a pop-up
        // of its own, and the load goes on.
        let escape = key(53)
        func look(_ at: String) {
            print("LOOK \(at): tab.loading \(tab.loading) web.isLoading \(tab.web.isLoading) url \(String(describing: tab.web.url)) progress \(tab.web.estimatedProgress) quieted \(PageView.quieted) popup \(browser.popupTab(for: tab.web) === tab) delegate \(tab.web.navigationDelegate === browser) up \(ProcessInfo.processInfo.systemUptime)")
        }
        look("before")
        tab.web.keyDown(with: escape)
        look("escape given")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        look("escape given, 0.2 s later")
        XCTAssertTrue(tab.loading, "Escape on its way to the page stops nothing")

        // A letter handed back unused stops nothing either.
        let letter = key(0)
        tab.web.keyDown(with: letter)
        tab.web.keyDown(with: letter)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertTrue(tab.loading, "only Escape stops the page")

        // Handed back unused, as WebKit sends a key back up: the page stops,
        // as a click on the ✕ in place of reload does.
        look("before handing back")
        tab.web.keyDown(with: escape)
        look("handed back")
        until = Date().addingTimeInterval(5)
        while tab.loading, Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        look("after the wait")
        XCTAssertFalse(tab.loading, "Escape the page didn't use stops it")
        tab.stop()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        look("tab.stop() by hand")
        tab.web.stopLoading()
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        look("web.stopLoading() by hand")
    }

    /// WebKit alone: a plain view on a server that never answers, stopped.
    func testPlainViewStops() throws {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, size) } }
        _ = Darwin.listen(server, 8)
        _ = withUnsafeMutablePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &size) } }
        let port = UInt16(bigEndian: address.sin_port)
        for wait in [0.05, 0.5, 2.0] {
            let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
            web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(port)/hangs")!))
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            let before = web.isLoading
            web.stopLoading()
            let at = web.isLoading
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            print("LOOK plain \(wait): before \(before), at once \(at), 1 s later \(web.isLoading)")
        }
    }
}
