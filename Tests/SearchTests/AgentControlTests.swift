import AppKit
import WebKit
import XCTest
@testable import Search

/// Coding agents (AgentControl): the question's rules, what may be read and
/// where an agent may go, what a page's secret fields give back, and the
/// socket's permissions. Pages are laid out in the bench's room, off every
/// screen; nothing is shown.
@MainActor
final class AgentControlTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The room the pages were laid out in goes back off the window list:
    /// later tests count every window ordered in as one shown.
    override func tearDown() {
        PageRoom.shared.window?.orderOut(nil)
        super.tearDown()
    }

    // MARK: - consent

    func testNothingBeforeHelloAndNothingWhileAsking() {
        var consent = AgentConsent()
        XCTAssertEqual(consent.verdict(for: "hello"), .go)
        XCTAssertEqual(consent.verdict(for: "open"), .refuse("hello_first"))
        XCTAssertTrue(consent.hello())
        XCTAssertFalse(consent.hello(), "the question goes up once")
        XCTAssertEqual(consent.state, .asking)
        for verb in ["open", "tabs", "read", "click", "shot"] {
            XCTAssertEqual(consent.verdict(for: verb), .wait, verb)
        }
        XCTAssertFalse(consent.may(.read, own: true))
    }

    func testAllowedWithoutTabs() {
        var consent = AgentConsent()
        consent.hello()
        consent.answer(allow: true, seesTabs: false)
        XCTAssertEqual(consent.state, .allowed)
        XCTAssertEqual(consent.verdict(for: "open"), .go)
        XCTAssertEqual(consent.verdict(for: "hello"), .refuse("said_hello"))
        XCTAssertTrue(consent.may(.read, own: true))
        XCTAssertTrue(consent.may(.drive, own: true))
        XCTAssertFalse(consent.may(.read, own: false), "your tabs only if you said so")
        XCTAssertFalse(consent.may(.drive, own: false))
    }

    func testSeeingYourTabsIsNeverUsingThem() {
        var consent = AgentConsent()
        consent.hello()
        consent.answer(allow: true, seesTabs: true)
        XCTAssertTrue(consent.may(.read, own: false))
        XCTAssertFalse(consent.may(.drive, own: false))
    }

    func testDevServersAreUsedOnlyWhenAllowed() {
        var without = AgentConsent()
        without.hello()
        without.answer(allow: true, seesTabs: true)
        XCTAssertFalse(without.may(.drive, own: false, dev: true), "not without the box ticked")
        XCTAssertTrue(without.may(.read, own: false, dev: true), "read as any tab of yours it may see")

        var with = AgentConsent()
        with.hello()
        with.answer(allow: true, seesTabs: false, devServers: true)
        XCTAssertTrue(with.usesDevServers)
        XCTAssertTrue(with.may(.read, own: false, dev: true))
        XCTAssertTrue(with.may(.drive, own: false, dev: true))
        XCTAssertFalse(with.may(.read, own: false, dev: false), "any other tab of yours stays out of reach")
        XCTAssertFalse(with.may(.drive, own: false, dev: false))

        var refused = AgentConsent()
        refused.hello()
        refused.answer(allow: false, seesTabs: false, devServers: true)
        XCTAssertFalse(refused.usesDevServers)
        with.end()
        XCTAssertFalse(with.usesDevServers)
        XCTAssertFalse(with.may(.drive, own: false, dev: true))
    }

    func testOnlyYourTabsOnThisMacAreDevTabs() {
        var consent = AgentConsent()
        consent.hello()
        consent.answer(allow: true, seesTabs: false, devServers: true)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        func tab(_ address: String, shy: Bool = false, bench: Bool = false) -> Tab {
            let tab = Tab(shy: shy, bench: bench, configuration: configuration)
            tab.setAddressOptimistically(URL(string: address)!)
            return tab
        }
        let dev = tab("http://localhost:5173/")
        XCTAssertTrue(AgentRules.isDevTab(dev))
        XCTAssertNil(AgentRules.refusal(for: dev, own: false, consent: consent, use: .drive))
        XCTAssertEqual(AgentRules.refusal(for: tab("https://example.com/"), own: false, consent: consent, use: .drive), "not_yours")
        XCTAssertEqual(AgentRules.refusal(for: tab("https://example.com/"), own: false, consent: consent, use: .read), "not_yours")
        XCTAssertEqual(AgentRules.refusal(for: tab("http://localhost:5173/", shy: true), own: false, consent: consent, use: .read),
                       "stale_page", "a private tab is never there")
        let another = tab("http://localhost:5173/", bench: true)
        XCTAssertFalse(AgentRules.isDevTab(another), "another agent's tab is never yours to give")
        XCTAssertEqual(AgentRules.refusal(for: another, own: false, consent: consent, use: .drive), "not_yours")
    }

    func testYourSignInsAreHiddenInADevTabsRequests() throws {
        let headers = try XCTUnwrap(AgentRules.hidingSignIns(["Cookie": "sid=1", "authorization": "Bearer x", "Accept": "*/*",
                                                                "Set-Cookie": "a=b", "X-CSRF-Token": "t"]) as? [String: Any])
        XCTAssertEqual(headers["Cookie"] as? String, "(hidden)")
        XCTAssertEqual(headers["authorization"] as? String, "(hidden)")
        XCTAssertEqual(headers["Set-Cookie"] as? String, "(hidden)")
        XCTAssertEqual(headers["X-CSRF-Token"] as? String, "(hidden)")
        XCTAssertEqual(headers["Accept"] as? String, "*/*")
        XCTAssertEqual(AgentControl.readsYourDevTab, ["console_messages", "network_requests", "network_request", "check"],
                       "a dev tab of yours is read, never mocked, slowed or emulated")
    }

    func testRefusedAndEndedAreFinal() {
        var refused = AgentConsent()
        refused.hello()
        refused.answer(allow: false, seesTabs: true)
        XCTAssertEqual(refused.state, .refused)
        XCTAssertFalse(refused.seesTabs)
        XCTAssertEqual(refused.verdict(for: "open"), .refuse("not_allowed"))
        refused.answer(allow: true, seesTabs: true)
        XCTAssertEqual(refused.state, .refused, "no second answer")

        var ended = AgentConsent()
        ended.hello()
        ended.answer(allow: true, seesTabs: true)
        ended.end()
        XCTAssertEqual(ended.state, .ended)
        XCTAssertEqual(ended.verdict(for: "tabs"), .refuse("stopped"))
        XCTAssertFalse(ended.may(.read, own: true))
        ended.answer(allow: true, seesTabs: true)
        XCTAssertEqual(ended.state, .ended)

        var early = AgentConsent()
        early.answer(allow: true, seesTabs: false)
        XCTAssertEqual(early.state, .connected, "no answer to a question that isn't up")
    }

    // MARK: - addresses

    func testOnlyTheWeb() {
        XCTAssertEqual(AgentRules.address("https://example.com/a?b=1")?.absoluteString, "https://example.com/a?b=1")
        XCTAssertEqual(AgentRules.address("http://127.0.0.1:8080/")?.host, "127.0.0.1")
        XCTAssertEqual(AgentRules.address("example.com")?.absoluteString, "https://example.com")
        for refused in ["file:///etc/passwd", "search://settings", "search://passwords", "javascript:alert(1)",
                        "data:text/html,hi", "about:blank", "webkit-extension://abc/popup.html",
                        "chrome-extension://abc/x", "mailto:a@b.c", "tel:123", "ftp://example.com/",
                        "https://user:pass@example.com/", "https://", "", "two words", "FILE:///tmp"] {
            XCTAssertNil(AgentRules.address(refused), refused)
        }
        XCTAssertNil(AgentRules.address(InternalPage.scheme + "://settings"))
    }

    /// open_tab on a dev server you have a tab on uses yours: the same
    /// server is the same scheme, host and port, this Mac's names one.
    func testTheSameDevServer() {
        func same(_ a: String, _ b: String) -> Bool { AgentRules.sameServer(URL(string: a), URL(string: b)) }
        XCTAssertTrue(same("http://localhost:3000/projects/lun", "http://localhost:3000/"))
        XCTAssertTrue(same("http://localhost:3000/a", "http://127.0.0.1:3000/b"))
        XCTAssertTrue(same("http://[::1]:3000/", "http://LOCALHOST:3000"))
        XCTAssertTrue(same("http://myapp.test/", "http://myapp.test:80/x"))
        XCTAssertFalse(same("http://localhost:3000/", "http://localhost:3001/"))
        XCTAssertFalse(same("http://localhost:3000/", "https://localhost:3000/"))
        XCTAssertFalse(same("http://a.test/", "http://b.test/"))
        XCTAssertFalse(same("http://localhost/", "http://localhost:8080/"))

        func page(_ a: String, _ b: String) -> Bool { AgentRules.samePage(URL(string: a), URL(string: b)) }
        XCTAssertTrue(page("http://localhost:3000/app#top", "http://localhost:3000/app"))
        XCTAssertTrue(page("http://localhost:3000", "http://localhost:3000/"))
        XCTAssertFalse(page("http://localhost:3000/app", "http://localhost:3000/app?b=1"))
        XCTAssertFalse(page("http://localhost:3000/app", "http://localhost:3000/other"))
    }

    func testWhereItsPagesMayGoByThemselves() {
        for allowed in ["https://a.com", "http://a.com", "about:blank", "blob:https://a.com/x", "data:text/plain,x"] {
            XCTAssertTrue(AgentRules.mayLoad(URL(string: allowed)!), allowed)
        }
        for refused in ["file:///tmp/x", "search://settings", "mailto:a@b.c", "tel:1", "zoommtg://x", "x-apple.systempreferences:x"] {
            XCTAssertFalse(AgentRules.mayLoad(URL(string: refused)!), refused)
        }
    }

    func testExtensionFramesOnlyInAPageYouTookOver() {
        let menu = URL(string: "webkit-extension://abc/inline-menu.html")!
        let chrome = URL(string: "chrome-extension://abc/inline-menu.html")!
        for url in [menu, chrome] {
            XCTAssertTrue(AgentRules.mayLoad(url, subframe: true, yours: true), url.absoluteString)
            // While the agent drives, a password manager's menu never opens.
            XCTAssertFalse(AgentRules.mayLoad(url, subframe: true, yours: false), url.absoluteString)
            // Never the page itself.
            XCTAssertFalse(AgentRules.mayLoad(url, subframe: false, yours: true), url.absoluteString)
        }
        // Nothing else opens up for being yours.
        for refused in ["file:///tmp/x", "search://settings", "mailto:a@b.c"] {
            XCTAssertFalse(AgentRules.mayLoad(URL(string: refused)!, subframe: true, yours: true), refused)
        }
        XCTAssertTrue(AgentRules.mayLoad(URL(string: "https://a.com")!, subframe: false, yours: false))
    }

    func testLoginsOnlyInAPageYouTookOver() {
        XCTAssertTrue(AgentRules.offersLogins(agent: false, asYou: false, heldByYou: false))
        XCTAssertTrue(AgentRules.offersLogins(agent: true, asYou: true, heldByYou: true))
        XCTAssertFalse(AgentRules.offersLogins(agent: true, asYou: true, heldByYou: false))
        // A headless page has none of your sign-ins, taken over or not.
        XCTAssertFalse(AgentRules.offersLogins(agent: true, asYou: false, heldByYou: true))
        XCTAssertFalse(AgentRules.offersLogins(agent: true, asYou: false, heldByYou: false))
    }

    // MARK: - tabs

    func testPrivateTabsAreNeverThere() {
        var consent = AgentConsent()
        consent.hello()
        consent.answer(allow: true, seesTabs: true)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let shy = Tab(shy: true, configuration: configuration)
        let yours = Tab(configuration: configuration)
        XCTAssertEqual(AgentRules.refusal(for: shy, own: false, consent: consent, use: .read), "stale_page")
        XCTAssertEqual(AgentRules.refusal(for: shy, own: true, consent: consent, use: .read), "stale_page")
        XCTAssertNil(AgentRules.refusal(for: yours, own: false, consent: consent, use: .read))
        XCTAssertEqual(AgentRules.refusal(for: yours, own: false, consent: consent, use: .drive), "not_yours")
    }

    // MARK: - keys, conditions, names, pace

    func testKeysNeverCommands() {
        XCTAssertEqual(AgentRules.key("Enter")?.code, 36)
        XCTAssertEqual(AgentRules.key("shift+Tab")?.flags.contains(.shift), true)
        XCTAssertEqual(AgentRules.key("a")?.characters, "a")
        XCTAssertEqual(AgentRules.key("shift++")?.characters, "+")
        XCTAssertEqual(AgentRules.key("ctrl+ArrowLeft")?.flags.contains(.control), true)
        // H2: Cocoa's Emacs keys cut and yank: ctrl and a character, never.
        for refused in ["cmd+v", "cmd+a", "command+w", "meta+c", "shift+cmd+n", "", "ab", "hyper+x",
                        "ctrl+k", "ctrl+y", "control+k", "ctrl+shift+y", "ctrl+a", "ctrl+t", "ctrl+1", "ctrl++"] {
            XCTAssertNil(AgentRules.key(refused), refused)
        }
    }

    // H1: no CSS of the agent's, escaped or not; on your tabs, only the
    // address and title, matched against the address with its secrets out.
    func testNoSelectorsAtAll() {
        for selector in ["input[value^='a']", #"[va\lue^="a"]"#, #"[v\61lue^="a"]"#, "input:placeholder-shown",
                         "input:invalid", "input:autofill", "#done"] {
            guard case .failure(let refusal) = AgentRules.condition(["selector": selector], own: true) else {
                return XCTFail("took \(selector)")
            }
            XCTAssertEqual(refusal.code, "bad_condition")
        }
        guard case .success(let own) = AgentRules.condition(["text": "Hello", "role": "button", "name": "Send"], own: true)
        else { return XCTFail("text, role and name, on its own tab") }
        XCTAssertEqual(own.page.count, 3)
        for key in ["text", "role", "name"] {
            guard case .failure = AgentRules.condition([key: "x"], own: false) else { return XCTFail("\(key) on your tab") }
        }
        guard case .success(let yours) = AgentRules.condition(["url": "/done", "title": "done"], own: false)
        else { return XCTFail("url and title on your tab") }
        XCTAssertTrue(yours.page.isEmpty)
        XCTAssertTrue(yours.met(page: true, url: "https://a.test/done?pw=hunter2", title: "done"))
        // The address's secret is never something to wait on.
        guard case .success(let probing) = AgentRules.condition(["url": "pw=h"], own: false) else { return XCTFail() }
        XCTAssertFalse(probing.met(page: true, url: "https://a.test/done?pw=hunter2", title: ""))
        guard case .success(let gone) = AgentRules.condition(["title": "Loading", "gone": true], own: false) else { return XCTFail() }
        XCTAssertTrue(gone.met(page: true, url: "", title: "Done"))
    }

    // L3
    func testSecretsTakenOutOfAddresses() {
        XCTAssertEqual(AgentRules.url("https://a.test/done?name=Ada&pw=hunter2"), "https://a.test/done?name=Ada&pw=redacted")
        XCTAssertEqual(AgentRules.url("https://a.test/?password=x&otp=123456&code=9&token=t&q=cats"),
                       "https://a.test/?password=redacted&otp=redacted&code=redacted&token=redacted&q=cats")
        XCTAssertEqual(AgentRules.url("https://a.test/cb#access_token=abc&state=1"), "https://a.test/cb#access_token=redacted&state=1")
        XCTAssertEqual(AgentRules.url("https://a.test/?q=pass"), "https://a.test/?q=pass", "a value is only hidden by its name")
        XCTAssertEqual(AgentRules.url("https://a.test/#top"), "https://a.test/#top")
        XCTAssertEqual(AgentRules.url(""), "")
        for name in ["mdp", "kennwort", "pw1", "pwd2", "contrasena", "senha", "haslo", "passwd"] {
            XCTAssertEqual(AgentRules.url("https://a.test/?\(name)=s3cret"), "https://a.test/?\(name)=redacted", name)
        }
        XCTAssertEqual(AgentRules.scrubbed("Couldn't open https://a.test/x?token=abc: refused. Also http://b.test/?q=1"),
                       "Couldn't open https://a.test/x?token=redacted: refused. Also http://b.test/?q=1")
    }

    // M4: a fresh mouse click, on the control pressed, in its window.
    func testOnlyAFreshClickOnTheControlAnswers() throws {
        _ = NSApplication.shared
        func window() -> NSWindow {
            NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 300, height: 200), styleMask: [.titled],
                     backing: .buffered, defer: false)
        }
        let here = window(), other = window()
        let button = NSView(frame: NSRect(x: 100, y: 50, width: 80, height: 30))
        here.contentView?.addSubview(button)
        let asked: TimeInterval = 1000
        func mouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, at time: TimeInterval) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: time, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        let middle = button.convert(NSPoint(x: 40, y: 15), to: nil)
        func click(_ event: NSEvent?) -> Bool { AgentRules.isClick(event, on: button, in: here, after: asked + 0.5) }
        XCTAssertFalse(click(nil), "Accessibility's press has no event")
        XCTAssertTrue(click(mouse(.leftMouseUp, at: middle, in: here, at: asked + 1)))
        XCTAssertTrue(click(mouse(.leftMouseDown, at: middle, in: here, at: asked + 1)))
        XCTAssertFalse(click(mouse(.leftMouseUp, at: middle, in: here, at: asked - 3)), "an earlier click still current")
        XCTAssertFalse(click(mouse(.leftMouseUp, at: middle, in: here, at: asked + 0.3)), "in the question's first half second")
        XCTAssertFalse(click(mouse(.leftMouseUp, at: NSPoint(x: 10, y: 10), in: here, at: asked + 1)), "beside the button")
        XCTAssertFalse(click(mouse(.leftMouseUp, at: middle, in: other, at: asked + 1)), "in another window")
        XCTAssertFalse(click(mouse(.rightMouseUp, at: middle, in: here, at: asked + 1)))
        let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: asked + 1, windowNumber: here.windowNumber,
                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)
        XCTAssertFalse(click(key), "Return never allows")
        XCTAssertFalse(AgentRules.isClick(mouse(.leftMouseUp, at: middle, in: here, at: asked + 1), on: nil, in: here, after: asked))
    }

    // Low 3: no control characters but tab and newline.
    func testNoControlCharacters() {
        XCTAssertTrue(AgentRules.typeable("Ada\tLovelace\nline two"))
        XCTAssertFalse(AgentRules.typeable("\u{0b}"))
        XCTAssertFalse(AgentRules.typeable("x\u{19}"))
        XCTAssertFalse(AgentRules.typeable("\u{1b}"))
        XCTAssertNil(AgentRules.key("\u{0b}"))
        XCTAssertNil(AgentRules.key("shift+\u{19}"))
    }

    func testClientNames() {
        XCTAssertEqual(AgentRules.clientName("Claude Code"), "Claude Code")
        XCTAssertEqual(AgentRules.clientName("“Search” wants\nto"), "Search wantsto")
        XCTAssertEqual(AgentRules.clientName(""), "A coding agent", "as the helper names one")
        XCTAssertEqual(AgentRules.clientName(nil), "A coding agent")
        XCTAssertEqual(AgentRules.clientName(String(repeating: "x", count: 200)).count, 40)
    }

    func testPace() {
        var pace = AgentPace()
        for n in 0..<8 { XCTAssertEqual(pace.delay(at: 100), 0, "burst \(n)") }
        XCTAssertEqual(pace.delay(at: 100), 0.2, accuracy: 0.001)
        // Run as told: a second later, five more are free.
        var later = AgentPace()
        for _ in 0..<9 { _ = later.delay(at: 0) }
        XCTAssertEqual(later.delay(at: 1.2), 0, accuracy: 0.001)
    }

    // MARK: - what a page gives back

    private func page(_ html: String) async throws -> WKWebView {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            return c
        }())
        PageRoom.shared.made().contentView?.addSubview(web)
        web.loadHTMLString(html, baseURL: URL(string: "https://agent-test.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        return web
    }

    private func run(_ web: WKWebView, _ script: String) async throws -> [String: Any] {
        let value = try await web.evaluateJavaScript(script, contentWorld: Web.world)
        let text = try XCTUnwrap(value as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func testSecretValuesNeverLeaveThePage() async throws {
        let web = try await page("""
            <!doctype html><title>secrets</title>
            <label>Name <input id=name value="Ada"></label>
            <label>Password <input type=password id=pw value="hunter2"></label>
            <label>Card <input id=cc autocomplete="cc-number" value="4242424242424242"></label>
            <label>Security code <input id=cvc value="123"></label>
            <label>Code <input id=otp autocomplete="one-time-code" value="987654"></label>
            <label>Shown <input type=password id=shown value="opensesame"></label>
            <button id=show onclick="document.getElementById('shown').type='text'">Show</button>
            """)
        defer { web.removeFromSuperview() }
        let first = try await run(web, PageScripts.read(key: "__test", snap: 1, most: 50, longest: 5000, text: true))
        // The field shown as text after it was read as a password.
        _ = try await web.evaluateJavaScript("document.getElementById('shown').type = 'text'; true")
        let second = try await run(web, PageScripts.read(key: "__test", snap: 2, most: 50, longest: 5000, text: true))
        for out in [first, second] {
            let all = String(data: try JSONSerialization.data(withJSONObject: out), encoding: .utf8) ?? ""
            for secret in ["hunter2", "4242424242424242", "987654", "opensesame"] {
                XCTAssertFalse(all.contains(secret), "\(secret) left the page")
            }
            XCTAssertFalse(all.contains("\"value\":\"123\""), "the card's code left the page")
            XCTAssertTrue(all.contains("Ada"), "an ordinary field's value is read")
            let nodes = out["nodes"] as? [[String: Any]] ?? []
            XCTAssertEqual(nodes.filter { $0["redacted"] as? Bool == true }.count, 5)
        }
        // Typing into a secret field says whether it took, never what it held.
        let index = (second["nodes"] as? [[String: Any]] ?? []).firstIndex { $0["name"] as? String == "Password" } ?? -1
        let focused = try await run(web, PageScripts.touch(key: "__test", snap: 2, index: index, how: "focus", text: "x", replace: false))
        XCTAssertTrue(focused["want"] is NSNull || focused["want"] == nil, "what it held stays in the page")
        let wrong = try await run(web, PageScripts.touch(key: "__test", snap: 2, index: index, how: "verify", text: "guess", replace: true))
        XCTAssertEqual(wrong["verified"] as? Bool, false)
        XCTAssertNil(wrong["holds"])
        // And where a picture must be blacked out: the five fields.
        let boxes = try await run(web, PageScripts.secrets)
        XCTAssertEqual((boxes["boxes"] as? [[Double]])?.count, 5)
    }

    func testFileFieldsAreLeftToYou() async throws {
        let web = try await page("<!doctype html><input type=file id=f><button>Go</button>")
        defer { web.removeFromSuperview() }
        let read = try await run(web, PageScripts.read(key: "__test", snap: 1, most: 50, longest: 100, text: false))
        let index = (read["nodes"] as? [[String: Any]] ?? []).firstIndex { $0["role"] as? String == "button" && $0["name"] as? String != "Go" } ?? 0
        let touched = try await run(web, PageScripts.touch(key: "__test", snap: 1, index: index, how: "click", text: nil, replace: true, strict: true))
        XCTAssertEqual(touched["error"] as? String, "file_input")
    }

    // MARK: - the socket

    func testSocketIsThisUsersOnly() throws {
        let control = AgentControl.shared
        let path = AgentControl.socket.path, dir = AgentControl.folder.path
        try FileManager.default.createDirectory(at: AgentControl.folder, withIntermediateDirectories: true)
        // A folder left open to everyone, and a file there before, are not kept as they were.
        chmod(dir, 0o777)
        FileManager.default.createFile(atPath: path, contents: Data(), attributes: [.posixPermissions: 0o666])
        let mask = umask(0o022)
        umask(mask)
        control.start()
        defer {
            control.stop()
            try? FileManager.default.removeItem(at: AgentControl.folder)
        }
        XCTAssertTrue(control.running)
        var info = stat()
        XCTAssertEqual(lstat(path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(info.st_uid, getuid())
        XCTAssertEqual(lstat(dir, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFDIR)
        XCTAssertEqual(info.st_mode & 0o777, 0o700, "the folder only this user can open")
        XCTAssertTrue(path.hasPrefix(Store.folder.path), "in Search's own folder")
        let now = umask(0o022)
        umask(now)
        XCTAssertEqual(now, mask, "the process's umask is left alone")
        control.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path), "gone when turned off")
    }

    // L4: a folder that is a link to somewhere else is not listened in.
    func testALinkedFolderIsRefused() throws {
        let elsewhere = FileManager.default.temporaryDirectory.appendingPathComponent("agent-elsewhere-\(getpid())")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: AgentControl.folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: AgentControl.folder)
        try FileManager.default.createSymbolicLink(at: AgentControl.folder, withDestinationURL: elsewhere)
        defer {
            AgentControl.shared.stop()
            try? FileManager.default.removeItem(at: AgentControl.folder)
            try? FileManager.default.removeItem(at: elsewhere)
        }
        XCTAssertNil(AgentControl.listen())
        AgentControl.shared.start()
        XCTAssertFalse(AgentControl.shared.running)
        XCTAssertFalse(FileManager.default.fileExists(atPath: elsewhere.appendingPathComponent("agent.sock").path))
    }

    // M3: what Search fills, and any box once a password, stay secret.
    func testWhatSearchFillsStaysSecret() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        PageRoom.shared.made().contentView?.addSubview(web)
        defer { web.removeFromSuperview() }
        web.loadHTMLString("""
            <!doctype html><title>fill</title>
            <form><label>Email <input id=user type=email></label>
            <label>Secret <input id=pass type=password></label></form>
            <div id=cells><input id=c0 maxlength=1 autocomplete=one-time-code inputmode=numeric><input id=c1 maxlength=1 inputmode=numeric>
            <input id=c2 maxlength=1 inputmode=numeric><input id=c3 maxlength=1 inputmode=numeric></div>
            <label>Later <input id=later type=password></label>
            """, baseURL: URL(string: "https://agent-fill.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        let filled = try await web.evaluateJavaScript("""
            var ok = window.__officeForms.fill('ada@example.test', 'filled-pw-1');
            document.getElementById('c0').focus();
            var coded = window.__officeForms.code('4831');
            // A password box focused and typed in, never read before it is shown as text.
            var later = document.getElementById('later'); later.focus(); later.value = 'typed-pw-2';
            later.dispatchEvent(new Event('input', { bubbles: true }));
            // Every box shown as plain text, as "show password" would.
            ['pass', 'later'].forEach(function (id) { document.getElementById(id).type = 'text'; });
            ['c0', 'c1', 'c2', 'c3'].forEach(function (id) { document.getElementById(id).removeAttribute('autocomplete'); });
            JSON.stringify([ok, coded, document.getElementById('c1').value]);
            """, contentWorld: Web.world) as? String
        XCTAssertEqual(filled, #"[true,true,"8"]"#, "Search filled the password and the code")
        let read = try await run(web, PageScripts.read(key: "__test", snap: 1, most: 50, longest: 5000, text: true))
        let all = String(data: try JSONSerialization.data(withJSONObject: read), encoding: .utf8) ?? ""
        for secret in ["filled-pw-1", "typed-pw-2", "\"value\":\"4\"", "\"value\":\"8\"", "\"value\":\"3\"", "\"value\":\"1\""] {
            XCTAssertFalse(all.contains(secret), "\(secret) left the page")
        }
        XCTAssertTrue(all.contains("ada@example.test"), "the name Search filled is not a secret")
        let boxes = try await run(web, PageScripts.secrets)
        XCTAssertEqual((boxes["boxes"] as? [[Double]])?.count, 6, "the password, the four cells and the later one")
    }

    // M2: whatever can't be read is blacked out of a picture.
    func testPicturesBlackOutWhatCantBeRead() async throws {
        let web = try await page("""
            <!doctype html><title>frames</title>
            <iframe srcdoc="<p>same origin</p>" style="width:200px;height:100px"></iframe>
            <iframe src="https://elsewhere.invalid/" style="width:200px;height:100px"></iframe>
            <embed type="text/plain" style="width:100px;height:50px">
            <closed-thing style="display:block;width:120px;height:40px"></closed-thing>
            <script>customElements.define('closed-thing', class extends HTMLElement {
              constructor() { super(); this.attachShadow({ mode: 'closed' }).innerHTML = '<input value="4242">'; } });</script>
            <open-thing style="display:block;width:120px;height:40px"></open-thing>
            <script>customElements.define('open-thing', class extends HTMLElement {
              constructor() { super(); this.attachShadow({ mode: 'open' }).innerHTML = '<input type=password value="x">'; } });</script>
            <p>Plain <input value="shown"></p>
            """)
        defer { web.removeFromSuperview() }
        let boxes = try await run(web, PageScripts.secrets)
        // Two frames, the embed, the closed root's host, the open root's
        // password. From macOS 27 that closed root is read (OwnWorlds), and
        // its plain box is nothing to keep back.
        XCTAssertEqual((boxes["boxes"] as? [[Double]])?.count, OwnWorlds.closedRoots ? 4 : 5, "\(boxes)")
    }

    // Low 9: a closed root on a standard element, up to a widget's size.
    func testClosedRootsOnStandardElements() async throws {
        let web = try await page("""
            <!doctype html><div id=small style="width:200px;height:40px"></div>
            <div id=wide style="width:1200px;height:600px"></div>
            <script>document.getElementById('small').attachShadow({ mode: 'closed' }).innerHTML = '<b>4242</b>';</script>
            """)
        defer { web.removeFromSuperview() }
        let boxes = try await run(web, PageScripts.secrets)
        XCTAssertEqual((boxes["boxes"] as? [[Double]])?.count, OwnWorlds.closedRoots ? 0 : 1, "the small one, not a page-sized background")
    }

    // M2a: hidden in the page for the picture, then put back as it was.
    func testHiddenForThePictureAndPutBack() async throws {
        let web = try await page("""
            <!doctype html><input id=pw type=password value=x>
            <iframe id=f srcdoc="hi" style="opacity:0.5"></iframe><input id=plain value=y>
            """)
        defer { web.removeFromSuperview() }
        func opacity(_ id: String) async throws -> String {
            try await web.evaluateJavaScript("getComputedStyle(document.getElementById('\(id)')).opacity") as? String ?? ""
        }
        let hidden = try await run(web, PageScripts.hidden(key: "__testHidden"))
        XCTAssertEqual((hidden["boxes"] as? [[Double]])?.count, 2)
        let duringPw = try await opacity("pw"), duringFrame = try await opacity("f"), duringPlain = try await opacity("plain")
        XCTAssertEqual(duringPw, "0")
        XCTAssertEqual(duringFrame, "0")
        XCTAssertEqual(duringPlain, "1")
        let shown = try await run(web, PageScripts.shown(key: "__testHidden"))
        XCTAssertEqual(shown["shown"] as? Int, 2)
        let afterPw = try await opacity("pw"), afterFrame = try await opacity("f")
        XCTAssertEqual(afterPw, "1")
        XCTAssertEqual(afterFrame, "0.5", "its own opacity put back")
    }

    // Low 4: in a shadow root, swapped for a text box, or typed into a code row.
    func testSecretsSearchSeesOnItsOwn() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        PageRoom.shared.made().contentView?.addSubview(web)
        defer { web.removeFromSuperview() }
        web.loadHTMLString("""
            <!doctype html><title>own</title>
            <login-box id=host></login-box>
            <script>document.getElementById('host').attachShadow({ mode: 'open' }).innerHTML =
              '<label>Key <input id=inner type=password></label>';</script>
            <span id=swap><input id=pw type=password></span>
            <div id=row><input maxlength=1><input maxlength=1><input maxlength=1><input maxlength=1></div>
            """, baseURL: URL(string: "https://agent-own.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = try await web.evaluateJavaScript("""
            var inner = document.getElementById('host').shadowRoot.getElementById('inner');
            inner.focus(); inner.value = 'shadow-pw-3'; inner.type = 'text';
            var pw = document.getElementById('pw'); pw.focus(); pw.value = 'swapped-pw-4';
            var shown = document.createElement('input'); shown.value = pw.value;
            pw.replaceWith(shown);
            document.querySelectorAll('#row input').forEach(function (b, i) {
              b.value = String(7 - i); b.dispatchEvent(new Event('input', { bubbles: true }));
            });
            true
            """)
        try await Task.sleep(nanoseconds: 200_000_000)
        let read = try await run(web, PageScripts.read(key: "__test", snap: 1, most: 50, longest: 5000, text: true))
        let all = String(data: try JSONSerialization.data(withJSONObject: read), encoding: .utf8) ?? ""
        for secret in ["shadow-pw-3", "swapped-pw-4", "\"value\":\"7\"", "\"value\":\"6\"", "\"value\":\"5\"", "\"value\":\"4\""] {
            XCTAssertFalse(all.contains(secret), "\(secret) left the page")
        }
    }

    /// The observer that follows a swapped box looks at nothing until a
    /// secret is kept on the page. A password box that came after the page
    /// did, on a page that had none, is kept as it is typed in, and its
    /// "show password" twin is followed all the same.
    func testASecretThatCameLaterIsStillFollowedWhenSwapped() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        PageRoom.shared.made().contentView?.addSubview(web)
        defer { web.removeFromSuperview() }
        web.loadHTMLString("<!doctype html><title>later</title><input id=name value=plain><div id=rows></div><span id=swap></span>",
                           baseURL: URL(string: "https://agent-later.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        // The page's own comings and goings, with nothing secret on it yet.
        _ = try await web.evaluateJavaScript("""
            var rows = document.getElementById('rows');
            for (var i = 0; i < 20; i++) { var row = document.createElement('div'); row.innerHTML = '<input value=row' + i + '>'; rows.appendChild(row); }
            while (rows.children.length > 5) rows.firstChild.remove();
            true
            """)
        try await Task.sleep(nanoseconds: 200_000_000)
        _ = try await web.evaluateJavaScript("""
            var pw = document.createElement('input'); pw.type = 'password'; pw.id = 'pw';
            document.getElementById('swap').appendChild(pw);
            pw.value = 'late-pw-5'; pw.dispatchEvent(new Event('input', { bubbles: true }));
            true
            """)
        try await Task.sleep(nanoseconds: 200_000_000)
        _ = try await web.evaluateJavaScript("""
            var shown = document.createElement('input'); shown.value = pw.value;
            pw.replaceWith(shown);
            true
            """)
        try await Task.sleep(nanoseconds: 200_000_000)
        let read = try await run(web, PageScripts.read(key: "__test", snap: 1, most: 50, longest: 5000, text: true))
        let all = String(data: try JSONSerialization.data(withJSONObject: read), encoding: .utf8) ?? ""
        XCTAssertFalse(all.contains("late-pw-5"), "the password left the page")
        XCTAssertTrue(all.contains("row19"), "what was never secret is read as before")
    }

    // A box only an agent's read (PageHands) saw as secret is followed when
    // swapped too: the forms script starts its swap watch from the first
    // secret, its own or PageHands'.
    func testSwapOfABoxOnlyAnAgentSawAsSecretIsFollowed() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        PageRoom.shared.made().contentView?.addSubview(web)
        defer { web.removeFromSuperview() }
        web.loadHTMLString("""
            <!doctype html><title>swap</title>
            <p><label>Code <input id=otp name=otp value="551177"></label></p>
            """, baseURL: URL(string: "https://agent-swap.invalid/"))
        for _ in 0..<100 where web.isLoading || web.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        try await Task.sleep(nanoseconds: 300_000_000)
        let first = try await run(web, PageScripts.read(key: "__swap", snap: 1, most: 50, longest: 5000, text: true))
        XCTAssertFalse(String(describing: first).contains("551177"))
        _ = try await web.evaluateJavaScript("""
            var old = document.getElementById('otp'), box = document.createElement('input');
            box.id = 'shown'; box.value = '551177'; old.replaceWith(box);
            true
            """)
        try await Task.sleep(nanoseconds: 100_000_000)
        let read = try await run(web, PageScripts.read(key: "__swap", snap: 2, most: 50, longest: 5000, text: true))
        let all = String(data: try JSONSerialization.data(withJSONObject: read), encoding: .utf8) ?? ""
        XCTAssertFalse(all.contains("551177"), "the code left the page after its box was swapped")
    }

    // H2, tried for real: ctrl+k in a password box, ctrl+y in a text box.
    // Refused in `press` either way; this records what WebKit itself does.
    func testWhatEmacsKeysDoToAPassword() async throws {
        let web = try await page("<!doctype html><input id=pw type=password value=hunter2><input id=out>")
        defer { web.removeFromSuperview() }
        _ = try await web.evaluateJavaScript("var p = document.getElementById('pw'); p.focus(); p.setSelectionRange(0, 0); true")
        PageRoom.shared.made().makeFirstResponder(web)
        PageHands.key(web, code: 40, characters: "\u{0b}", flags: .control)
        try await Task.sleep(nanoseconds: 300_000_000)
        _ = try await web.evaluateJavaScript("document.getElementById('out').focus(); true")
        PageHands.key(web, code: 16, characters: "\u{19}", flags: .control)
        try await Task.sleep(nanoseconds: 300_000_000)
        let out = try await web.evaluateJavaScript("document.getElementById('out').value") as? String ?? ""
        let pw = try await web.evaluateJavaScript("document.getElementById('pw').value") as? String ?? ""
        print("AgentControlTests: ctrl+k in a password box left it \(pw.isEmpty ? "empty" : "as it was"); ctrl+y yanked “\(out.isEmpty ? "" : out == "hunter2" ? "the password" : "something else")”")
        XCTAssertNil(AgentRules.key("ctrl+k"))
        XCTAssertNil(AgentRules.key("ctrl+y"))
    }

    /// A headless page's size: a laptop's unless asked, and never smaller
    /// than a phone's or larger than a large screen's.
    func testAHeadlessPageIsLaidOutAtASensibleSize() {
        XCTAssertEqual(AgentRules.viewport(width: nil, height: nil), NSSize(width: 1280, height: 800))
        XCTAssertEqual(AgentRules.viewport(width: 390, height: 844), NSSize(width: 390, height: 844))
        XCTAssertEqual(AgentRules.viewport(width: "768", height: 1024.4), NSSize(width: 768, height: 1024))
        XCTAssertEqual(AgentRules.viewport(width: 10, height: 1), NSSize(width: 320, height: 240))
        XCTAssertEqual(AgentRules.viewport(width: 99_999, height: 99_999), NSSize(width: 3840, height: 2160))
        XCTAssertEqual(AgentRules.viewport(width: "wide", height: true), NSSize(width: 1280, height: 800))
    }

    /// Numbers as agents give them: whole, within range, written as text
    /// too, and never true or false.
    func testCountsAsAgentsGiveThem() {
        XCTAssertEqual(AgentRules.count(nil, 100, 1...1000), 100)
        XCTAssertEqual(AgentRules.count(5, 100, 1...1000), 5)
        XCTAssertEqual(AgentRules.count("12", 100, 1...1000), 12)
        XCTAssertEqual(AgentRules.count(7.9, 100, 1...1000), 7)
        XCTAssertEqual(AgentRules.count(0, 100, 1...1000), 1)
        XCTAssertEqual(AgentRules.count(1e12, 100, 1...1000), 1000)
        XCTAssertEqual(AgentRules.count(true, 100, 1...1000), 100)
        XCTAssertEqual(AgentRules.count("many", 100, 1...1000), 100)
        XCTAssertEqual(AgentRules.count(Double.nan, 100, 1...1000), 100)
    }

    /// A mock as the inspector's script takes it, and the ones refused
    /// before anything reaches the page.
    func testMocksAreCheckedBeforeTheyReachThePage() throws {
        let json = try AgentRules.mock(["url": "/api", "json": ["ok": true], "status": 201, "method": "post"])
        XCTAssertEqual(json["body"] as? String, #"{"ok":true}"#)
        XCTAssertEqual(json["mimeType"] as? String, "application/json")
        XCTAssertEqual(json["status"] as? Int, 201)
        XCTAssertEqual(json["method"] as? String, "POST")
        let typed = try AgentRules.mock(["url": "/x", "body": "<p>", "headers": ["Content-Type": "text/html; charset=utf-8"]])
        XCTAssertEqual(typed["mimeType"] as? String, "text/html")
        XCTAssertEqual((typed["headers"] as? [String: String])?["Content-Type"], "text/html; charset=utf-8")
        XCTAssertEqual(try AgentRules.mock(["url": "/x", "fail": true])["fail"] as? String, "General")
        XCTAssertEqual(try AgentRules.mock(["url": "/x", "fail": "timeout"])["fail"] as? String, "Timeout")
        XCTAssertEqual(try AgentRules.mock(["url": "/x", "status": 9999])["status"] as? Int, 599)
        XCTAssertEqual(try AgentRules.mock(["url": "/^\\/api\\/v[0-9]+$/i"])["url"] as? String, "/^\\/api\\/v[0-9]+$/i")
        let refused: [[String: Any]] = [
            [:], ["url": ""], ["url": "/(/"], ["url": "/x", "fail": "sometimes"], ["url": "/x", "method": "GET /"],
            ["url": "/x", "headers": ["Bad Name": "v"]], ["url": "/x", "headers": ["X": "a\r\nSet-Cookie: b"]],
            ["url": "/x", "body": 5], ["url": "/x", "headers": "Content-Type: text/plain"],
        ]
        for bad in refused { XCTAssertThrowsError(try AgentRules.mock(bad), "\(bad)") }
        // "\r\n" is one character in Swift: looked for as scalars.
        XCTAssertTrue(AgentRules.controlled("a\r\nb"))
        XCTAssertTrue(AgentRules.controlled("a\u{0}"))
        XCTAssertFalse(AgentRules.controlled("Mozilla/5.0 (Macintosh) Lun/1.0"))
    }

    /// A cookie an agent sets: on the page's site unless it names a domain,
    /// and only one that can be made.
    func testCookiesAnAgentSets() throws {
        let page = URL(string: "https://example.com/a")
        let cookie = try AgentControl.cookie(["name": "s", "value": "1", "httpOnly": true, "sameSite": "Lax"], on: page)
        XCTAssertEqual(cookie.domain, "example.com")
        XCTAssertEqual(cookie.path, "/")
        XCTAssertTrue(cookie.isHTTPOnly)
        XCTAssertEqual(cookie.sameSitePolicy, .sameSiteLax)
        XCTAssertEqual(AgentControl.described(cookie)["sameSite"] as? String, "lax")
        XCTAssertEqual(try AgentControl.cookie(["name": "s", "value": "1", "domain": ".other.org"], on: page).domain, ".other.org")
        XCTAssertThrowsError(try AgentControl.cookie(["name": "s"], on: page))
        XCTAssertThrowsError(try AgentControl.cookie(["name": "s", "value": "1"], on: nil))
        XCTAssertThrowsError(try AgentControl.cookie(["name": "s", "value": "1", "sameSite": "loose"], on: page))
        XCTAssertEqual(Set(AgentControl.storedKinds.keys), ["cookies", "local", "session", "indexeddb", "cache", "all"])
    }

    /// Coverage's rows, the most unused first, with totals for each kind;
    /// a stylesheet that can't be read is listed, not counted.
    func testCoverageMostUnusedFirst() {
        let out = AgentControl.covered([
            ["url": "a.js", "type": "js", "total": 100, "unused": 10],
            ["url": "b.css", "type": "css", "total": 50, "unused": 40],
            ["url": "c.css", "type": "css", "unreadable": true],
        ])
        let files = out["files"] as? [[String: Any]] ?? []
        XCTAssertEqual(files.map { $0["url"] as? String }, ["b.css", "a.js", "c.css"])
        XCTAssertEqual(files.first?["unusedPercent"] as? Int, 80)
        XCTAssertEqual((out["totals"] as? [String: [String: Int]])?["css"], ["total": 50, "unused": 40])
        XCTAssertNil(out["more"])
    }

    func testACheckCountsWhatItFound() {
        let found = AgentControl.checked(
            console: ["messages": [["text": "ReferenceError: Can't find variable: x", "level": "error"],
                                   ["text": "Failed to load resource: 500", "source": "network", "url": "/api"]], "omitted": 2],
            network: ["requests": [["url": "/api", "status": 500]], "omitted": 0],
            page: ["brokenImages": [["src": "/a.png"]], "overflow": ["pageWidth": 900, "viewportWidth": 800, "hidden": false]],
            accessibility: ["scores": ["accessibility": 74],
                            "failing": [["id": "image-alt", "category": "accessibility"], ["id": "html-has-lang", "category": "accessibility"]]])
        XCTAssertEqual(found["problems"] as? Int, 3 + 1 + 1 + 1 + 2)
        XCTAssertEqual(found["ok"] as? Bool, false)
        XCTAssertEqual(found["consoleErrorsOmitted"] as? Int, 2)
        XCTAssertEqual((found["consoleErrors"] as? [[String: Any]])?.count, 1, "a failed request is said once, as the request")
        XCTAssertNil(found["failedRequestsOmitted"])
        let accessibility = found["accessibility"] as? [String: Any]
        XCTAssertEqual(accessibility?["score"] as? Int, 74)
        XCTAssertEqual((accessibility?["failing"] as? [[String: Any]])?.first?.keys.sorted(), ["id"])

        let clean = AgentControl.checked(console: ["messages": []], network: ["requests": []],
                                         page: ["brokenImages": [], "overflow": ["hidden": true]], accessibility: nil)
        XCTAssertEqual(clean["problems"] as? Int, 0, "overflow the page clips is cut off, not scrolled to")
        XCTAssertEqual(clean["ok"] as? Bool, true)

        let blind = AgentControl.checked(console: nil, network: ["requests": []], page: nil, accessibility: nil)
        XCTAssertEqual(blind["unread"] as? [String], ["console", "page"])
        XCTAssertEqual(blind["ok"] as? Bool, false, "what couldn't be read isn't ok")
    }

}
