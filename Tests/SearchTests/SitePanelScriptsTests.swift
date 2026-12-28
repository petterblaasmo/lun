import AppKit
import WebKit
import XCTest
@testable import Search

/// Your own page scripts run on the website in the side panel as in a tab,
/// by the address it ends on (upstream Search #2614).
@MainActor
final class SitePanelScriptsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            Shield.shared.whenReady { ready.resume() }
        }
    }

    func testPanelMatchesTheFinalPageAndDropsScriptsOnTheNextLoad() async throws {
        let browser = Browser(record: WindowRecord())
        let panels = SidePanelPages.shared
        let scripts = UserScripts.shared
        let wasOn = scripts.on
        let file = scripts.directory.appendingPathComponent("panel-\(UUID()).js")
        defer {
            panels.drop(in: browser)
            browser.closeAll()
            try? FileManager.default.removeItem(at: file)
            scripts.on = wasOn
            if wasOn { scripts.reload() }
        }
        try FileManager.default.createDirectory(at: scripts.directory, withIntermediateDirectories: true)
        try """
        // ==UserScript==
        // @match http://127.0.0.1/read/*
        // @exclude http://127.0.0.1/read/skip
        // @run-at document-start
        // ==/UserScript==
        document.documentElement.dataset.panel = 'yes';
        """.write(to: file, atomically: true, encoding: .utf8)
        scripts.on = true
        await scripts.reload().value

        let page = LocalPageServer.Page(type: "text/html", body: """
        <html><head><script>window.seen = document.documentElement.dataset.panel || 'no'</script></head></html>
        """)
        let server = try LocalPageServer([
            "/start": .init(status: "302 Found", type: "text/html", body: "", headers: ["Location": "/read/one"]),
            "/away": .init(status: "302 Found", type: "text/html", body: "", headers: ["Location": "/read/skip"]),
            "/read/one": page, "/read/skip": page, "/read/two": page
        ])
        defer { server.stop() }
        panels.loadSite(server.url("/start"), space: browser.spaceID, in: browser)
        let web = try XCTUnwrap(panels.site(in: browser))

        func check(_ path: String, _ expected: String) async throws {
            for _ in 0..<400 {
                if web.url == server.url(path), !web.isLoading {
                    let result = try await web.evaluateJavaScript("window.seen")
                    XCTAssertEqual(result as? String, expected, path)
                    return
                }
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTFail("Panel did not finish loading \(path)")
        }
        try await check("/read/one", "yes")
        web.load(URLRequest(url: server.url("/away")))
        try await check("/read/skip", "no")
        web.load(URLRequest(url: server.url("/read/two")))
        try await check("/read/two", "yes")
        scripts.on = false
        web.load(URLRequest(url: server.url("/read/one")))
        try await check("/read/one", "no")
    }
}
