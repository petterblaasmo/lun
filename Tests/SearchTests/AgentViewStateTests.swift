import AppKit
import WebKit
import XCTest
@testable import Search

/// view_state and what it never says, and the dev badge's hosts.
@MainActor
final class AgentViewStateTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var windows: [NSWindow] = []

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.orderOut(nil) }
        windows.removeAll()
        AgentLab.shared.close()
        try await super.tearDown()
    }

    // MARK: - view_state

    private static let page = """
        <!doctype html><style>body{margin:0;font:16px -apple-system;height:3000px}</style>
        <p id=words>Bergen to Flåm by the evening ferry</p>
        <label>Password <input id=pw type=password value="hunter22-secret"></label>
        <label>Email <input id=email value="petter@fjord.example"></label>
        <button id=sort style="position:absolute;left:40px;top:200px;width:160px;height:40px">Sort by date</button>
        """

    private func loaded() async throws -> WKWebView {
        let window = NSWindow(contentRect: NSRect(origin: PageRoom.far, size: NSSize(width: 393, height: 852)),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 393, height: 852))
        window.contentView = web
        window.orderFrontRegardless()
        web.loadHTMLString(Self.page, baseURL: URL(string: "http://localhost:5173/trips"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(200))
        return web
    }

    private func run(_ web: WKWebView, _ script: String) async throws -> [String: Any] {
        let text = try await web.evaluateJavaScript(script, in: nil, contentWorld: Web.world) as? String ?? ""
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testViewStateSaysWhereYouAreAndNeverAPassword() async throws {
        _ = NSApplication.shared
        let web = try await loaded()
        // Your click on the button, as the Lab keeps it.
        _ = try await run(web, PageScripts.youClicked(x: 120, y: 220))
        _ = try await web.evaluateJavaScript("scrollTo(0, 412); 1")
        // Some words selected.
        _ = try await web.evaluateJavaScript("var r=document.createRange();r.selectNodeContents(document.getElementById('words'));getSelection().removeAllRanges();getSelection().addRange(r);1")
        var seen = try await run(web, PageScripts.viewState())
        let you = try XCTUnwrap(seen["you"] as? [String: Any])
        let click = try XCTUnwrap(you["last_click"] as? [String: Any])
        XCTAssertEqual(click["role"] as? String, "button")
        XCTAssertEqual(click["name"] as? String, "Sort by date")
        XCTAssertEqual(click["ago"] as? Int, 0)
        XCTAssertEqual(you["selection"] as? String, "Bergen to Flåm by the evening ferry")
        let viewport = try XCTUnwrap(seen["viewport"] as? [String: Any])
        XCTAssertEqual(viewport["width"] as? Int, 393)
        let scroll = try XCTUnwrap(seen["scroll"] as? [String: Any])
        XCTAssertGreaterThan(scroll["height"] as? Int ?? 0, 2000)
        XCTAssertEqual(scroll["y"] as? Int, 412)

        // The password field focused, all of it selected: nothing of it said.
        _ = try await web.evaluateJavaScript("var p=document.getElementById('pw');p.focus();p.select();1")
        seen = try await run(web, PageScripts.viewState())
        let answer = AgentControl.viewState(seen, handle: "p1", url: web.url, title: "Your trips", profile: "work")
        let said = String(decoding: try JSONSerialization.data(withJSONObject: answer), as: UTF8.self)
        XCTAssertFalse(said.contains("hunter22"), said)
        let secret = try XCTUnwrap(answer["you"] as? [String: Any])
        XCTAssertTrue(secret["selection"] is NSNull || secret["selection"] == nil, "nothing selected in it is given")
        let focused = try XCTUnwrap(secret["focused"] as? [String: Any])
        XCTAssertEqual(focused["secret"] as? Bool, true)
        XCTAssertEqual(focused["name"] as? String, "Password", "its label, never its text")
        XCTAssertEqual(answer["pinned"] as? Bool, false, "Keep Open is gone: always false")
        XCTAssertEqual(answer["profile"] as? String, "work")
        XCTAssertEqual(answer["tab"] as? String, "p1")
        XCTAssertEqual((answer["viewport"] as? [String: Any])?["device"] as? String, "iPhone")

        // A field that isn't secret: what is selected in it is.
        _ = try await web.evaluateJavaScript("var e=document.getElementById('email');e.focus();e.setSelectionRange(0,6);1")
        seen = try await run(web, PageScripts.viewState())
        XCTAssertEqual((seen["you"] as? [String: Any])?["selection"] as? String, "petter")
    }

    func testViewStateNamesTheDevice() {
        let answer = AgentControl.viewState(["viewport": ["width": 393.0, "height": 852.0]], handle: "p2", url: nil, title: "",
                                            profile: nil)
        XCTAssertEqual((answer["viewport"] as? [String: Any])?["device"] as? String, "iPhone")
        XCTAssertTrue(answer["profile"] is NSNull)
        XCTAssertEqual(answer["pinned"] as? Bool, false)
    }

    // MARK: - dev hosts

    func testTheDevBadgesHosts() {
        for dev in ["http://localhost:5173/", "https://localhost", "http://app.localhost:3000", "http://127.0.0.1:8080/x",
                    "http://127.4.5.6/", "http://[::1]:3000/", "http://printer.local/", "https://my-mac.local:8443/"] {
            XCTAssertTrue(LabDevHost.matches(URL(string: dev)), dev)
        }
        for site in ["https://fjord.example/", "https://local/", "https://.local/", "https://localhost.example.com/",
                     "https://127.0.0.1.example.com/", "http://128.0.0.1/", "http://192.168.1.10/", "file:///tmp/a.html",
                     "https://notlocal/"] {
            XCTAssertFalse(LabDevHost.matches(URL(string: site)), site)
        }
        XCTAssertFalse(LabDevHost.matches(nil))
    }
}
