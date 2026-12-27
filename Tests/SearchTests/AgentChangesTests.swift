import WebKit
import XCTest
@testable import Search

/// What a step changed on the page (PageScripts.changes), and how long an
/// element's handle works (keptRead, turned).
@MainActor
final class AgentChangesTests: XCTestCase {
    private var web: WKWebView?
    private let key = "changesTest"

    override func tearDown() async throws {
        web?.removeFromSuperview()
        web = nil
        try await super.tearDown()
    }

    private func page(_ html: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        self.web = web
        PageRoom.shared.made().contentView?.addSubview(web)
        web.loadHTMLString(html, baseURL: URL(string: "https://agent-test.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        return web
    }

    private func run(_ web: WKWebView, _ script: String) async throws -> [String: Any] {
        let said = try await web.evaluateJavaScript(script, in: nil, contentWorld: Web.world) as? String
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(XCTUnwrap(said).utf8)) as? [String: Any])
    }

    /// What `js` in the page changed there, its handles as [m:0].
    private func changed(_ web: WKWebView, _ js: String, snap: Int = 1) async throws -> [String: Any] {
        _ = try await run(web, PageScripts.watch(key: key, notes: true))
        _ = try await web.evaluateJavaScript(js + "; 1")
        return try await run(web, PageScripts.changes(key: key, snap: snap, mark: "m:"))
    }

    private func text(_ said: [String: Any]) -> String {
        (said["text"] as? String ?? "").replacingOccurrences(of: "\u{1}", with: "").replacingOccurrences(of: "\u{2}", with: "")
    }

    func testWhatCameWentAndIsDifferent() async throws {
        let web = try await page("<button id=a aria-expanded=false>Menu</button><button id=b>Old</button><p id=p>Three left</p>")
        let said = text(try await changed(web, """
            document.getElementById('a').setAttribute('aria-expanded', 'true');
            document.getElementById('b').remove();
            document.getElementById('p').textContent = 'Two left';
            document.body.insertAdjacentHTML('beforeend', '<a href="/x">Settings</a><div role=dialog aria-label="Sure?"><button>Yes</button></div>')
            """))
        let lines = said.split(separator: "\n").map(String.init)
        XCTAssertEqual(lines.first, "! [m:0] dialog \"Sure?\"", "what is in the way comes first: \(said)")
        XCTAssertTrue(lines.contains { $0.hasPrefix("+ ") && $0.contains("link \"Settings\"") }, said)
        XCTAssertTrue(lines.contains { $0.hasPrefix("~ ") && $0.contains("\"Menu\" expanded (was button \"Menu\" collapsed)") }, said)
        XCTAssertTrue(lines.contains("- button \"Old\""), said)
        XCTAssertTrue(lines.contains("+ \"Two left\"") && lines.contains("- \"Three left\""), said)
    }

    func testDrawnAgainTheSameIsNoChange() async throws {
        let web = try await page("<div id=list><button>One</button><button>Two</button></div>")
        let said = try await changed(web, "var l = document.getElementById('list'); l.innerHTML = l.innerHTML")
        XCTAssertEqual(text(said), "")
        XCTAssertNil(said["much"])
    }

    func testAPageMadeAnewIsOutlinedInstead() async throws {
        let web = try await page("<p>a</p>")
        let much = try await changed(web, "document.body.innerHTML = Array.from({length: 90}, (_, i) => '<button>' + i + '</button>').join('')")
        XCTAssertEqual(much["much"] as? Bool, true)
        web.loadHTMLString("<p>next</p>", baseURL: URL(string: "https://agent-test.invalid/next"))
        for _ in 0..<100 where web.isLoading || web.url?.path != "/next" { try await Task.sleep(nanoseconds: 50_000_000) }
        let gone = try await run(web, PageScripts.changes(key: key, snap: 2, mark: "m:"))
        XCTAssertEqual(gone["gone"] as? Bool, true)
    }

    func testASecretIsNeverInIt() async throws {
        let web = try await page("<input id=p type=password aria-label=Password><input id=t aria-label=Name>")
        let said = text(try await changed(web, "document.getElementById('p').value = 'hunter2'; document.getElementById('t').value = 'Ada'"))
        XCTAssertFalse(said.contains("hunter2"), said)
        XCTAssertTrue(said.contains("(secret, filled)") && said.contains("=\"Ada\""), said)
    }

    func testAHandleOutlivesTheNextRead() async throws {
        let web = try await page("<button id=a onclick=\"this.dataset.hit = 1\">Save</button><button id=b>Other</button>")
        func read(_ snap: Int) async throws -> [String: Any] {
            try await run(web, PageScripts.read(key: key, snap: snap, most: 50, longest: 0, text: false, keeps: PageScripts.reads))
        }
        func press(_ snap: Int, _ index: Int) async throws -> String? {
            try await run(web, PageScripts.touch(key: key, snap: snap, index: index, how: "press", text: "", replace: true, strict: true))["error"] as? String
        }
        for snap in 1...3 { _ = try await read(snap) }
        var said = try await press(1, 0)
        XCTAssertNil(said, "two reads later it is the same button")
        _ = try await web.evaluateJavaScript("document.getElementById('a').textContent = 'Delete'; document.getElementById('b').remove(); 1")
        said = try await press(1, 0)
        XCTAssertEqual(said, "changed_element", "Save became Delete")
        said = try await press(1, 1)
        XCTAssertEqual(said, "detached")
        for snap in 4...(PageScripts.reads + 1) { _ = try await read(snap) }
        said = try await press(1, 0)
        XCTAssertEqual(said, "stale_element", "kept for \(PageScripts.reads) reads")
    }

    func testWhatKindOfFieldAnElementIs() async throws {
        let web = try await page("""
            <input aria-label=Name><select aria-label=Country><option>Norway</select><input type=checkbox aria-label=Agree>
            <button role=switch aria-checked=false onclick="this.setAttribute('aria-checked', this.getAttribute('aria-checked') !== 'true')">Dark</button><button>Go</button>
            """)
        _ = try await run(web, PageScripts.read(key: key, snap: 1, most: 50, longest: 0, text: false, keeps: PageScripts.reads))
        var kinds: [String] = []
        for index in 0..<5 { kinds.append(try await run(web, PageScripts.fieldKind(key: key, snap: 1, index: index))["kind"] as? String ?? "") }
        XCTAssertEqual(kinds, ["text", "select", "check", "check", "none"])
        for index in [2, 3] {
            for on in [true, true, false] {
                let said = try await run(web, PageScripts.touch(key: key, snap: 1, index: index, how: "check", text: on ? "true" : "false", replace: true, strict: true))
                XCTAssertEqual(said["checked"] as? Bool, on)
            }
        }
    }
}
