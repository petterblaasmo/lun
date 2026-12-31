import WebKit
import XCTest
@testable import Search

/// The worlds Lun's own scripts run in (OwnWorlds.swift): one object each
/// for the app's life, and from macOS 27 let into the page's own closed
/// shadow roots, and into nothing else WebKit opens with them.
///
/// Before macOS 27 the tests of what a world sees go through the private
/// form the setting had in macOS 26's WebKit, and are skipped where there is
/// none; each says so in its name for the run's log.
@MainActor
final class OwnWorldsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testEachWorldIsOneAndItsOwn() {
        var worlds: [(String, () -> WKContentWorld)] = [
            ("Lun's", { Web.world }), ("cookie banners", { Autoconsent.world }), ("audits", { AgentAudits.world }),
            ("diagrams", { Diagrams.world }), ("your scripts", { UserScripts.world }),
            ("the page's", { .page }), ("the client's", { .defaultClient }),
        ]
        if #available(macOS 15.4, *) { worlds.append(("popups", { ExtensionPopup.world })) }
        for (name, world) in worlds { XCTAssertTrue(world() === world(), "\(name): the same object each time") }
        XCTAssertEqual(Set(worlds.map { ObjectIdentifier($0.1()) }).count, worlds.count, "none is another")
        XCTAssertEqual(UserScripts.world.name, "Lun User Scripts", "yours to debug: named, and in the inspector")
        if #unavailable(macOS 27), !OwnWorlds.closedRoots {
            XCTAssertEqual(Web.world.name, "Search", "before macOS 27, as they were")
            XCTAssertEqual(OwnWorlds.guarded, "")
        }
    }

    /// On macOS 27 itself, the app's own world and nothing private.
    func testOnMacOS27LunSeesAClosedRootAndThePageDoesNot() async throws {
        guard #available(macOS 27, *) else { throw XCTSkip("needs macOS 27") }
        XCTAssertTrue(OwnWorlds.closedRoots)
        XCTAssertNil(Web.world.name, "made with a configuration")
        let web = try await page(Self.shapes, in: Web.world)
        let ours = try await say(web, Self.roots, in: Web.world), theirs = try await say(web, Self.roots, in: .page)
        XCTAssertEqual(ours, "own,div")
        XCTAssertEqual(theirs, "")
    }

    // MARK: - what a world that sees closed roots is left with

    /// Every shape of closed root, by its host's id, and WebKit's own
    /// insides of a control.
    private static let shapes = """
        <!doctype html><title>shapes</title>
        <own-login id=own></own-login><div id=div></div><never-defined id=undefined></never-defined>
        <div id=sheet></div><div id=styled></div><div id=menu></div><div id=captcha></div><span id=out></span>
        <input id=pw type=password value=hunter2><textarea id=area>typed-here</textarea>
        <details id=details open><summary>More</summary>inside</details><video id=video controls></video>
        <meter id=meter value=.5></meter><input id=file type=file><input id=date type=date value=2026-01-02>
        <script>
        customElements.define('own-login', class extends HTMLElement { constructor() { super();
          this.attachShadow({ mode: 'closed' }).innerHTML = '<label>Code word <input type=password value=closed-secret></label>' +
            '<label>Account <input value=ada></label><button>Sign in</button>'; } });
        const put = (id, html, on) => { (on || document.getElementById(id)).attachShadow({ mode: 'closed' }).innerHTML = html; };
        put('div', '<button>Agree</button><iframe srcdoc=here></iframe>');
        put('undefined', '<button>Extension button</button>');
        put('sheet', '<link rel=stylesheet href="chrome-extension://abc/menu.css"><button>Extension row</button>');
        put('styled', '<style>i{background:url(webkit-extension://abc/i.png)}</style><button>Extension icon</button>');
        put('menu', '<iframe src="chrome-extension://abc/menu.html"></iframe>');
        put('captcha', '<iframe src="https://challenge.invalid/"></iframe><button>I am human</button>');
        const out = document.getElementById('out'); document.documentElement.append(out); put('out', '<button>Outside</button>', out);
        window.pressed = [];
        document.addEventListener('click', (e) => pressed.push(e.target.id));
        </script>
        """

    /// The ids of the elements whose root a script gets.
    private static let roots = """
        Array.from(document.querySelectorAll('[id]')).filter(function (e) { return !!e.shadowRoot; }).map(function (e) { return e.id; }).join()
        """

    func testOnlyThePagesOwnClosedRootsAreLeftOpen() async throws {
        let world = try seeing()
        let web = try await page(Self.shapes, in: world)
        let ours = try await say(web, Self.roots, in: world), theirs = try await say(web, Self.roots, in: .page)
        XCTAssertEqual(ours, "own,div", "not an extension's, a captcha's, one outside the body, nor a control's inside")
        XCTAssertEqual(theirs, "", "the page sees none, as before")
        let again = try await say(web, OwnWorlds.guarding + OwnWorlds.guarding + Self.roots, in: world)
        XCTAssertEqual(again, "own,div", "however often it is run")
    }

    /// Without the guard WebKit gives a password box's inside, the password
    /// in it: what the guard is for, and that this test would notice.
    func testWebKitWouldOpenItsOwnControlsToo() async throws {
        let world = try seeing()
        let web = try await page("<!doctype html><input id=pw type=password value=hunter2>", in: world, guarded: false)
        let bare = try await say(web, "(function () { var r = document.getElementById('pw').shadowRoot; return r ? r.mode + ' ' + r.textContent : 'none'; })()", in: world)
        XCTAssertEqual(bare, "user-agent hunter2")
    }

    /// A click's path: into the page's own closed root, and as far as the
    /// host of one that isn't.
    func testAnEventsPathStopsWhereTheRootsDo() async throws {
        let world = try seeing()
        let web = try await page(Self.shapes, in: world, extra: """
            window.steps = [];
            document.addEventListener('click', function (e) {
              var on = e.composedPath()[0]; steps.push(on.localName + ' ' + (on.textContent || on.id));
            }, true);
            """)
        _ = try? await web.evaluateJavaScript("0")
        // Pressed with the page's roots reached past the guard.
        let steps = try await say(web, """
            (function () {
              document.getElementById('own').shadowRoot.querySelector('button').click();
              document.getElementById('sheet').click();
              return steps.join();
            })()
            """, in: world)
        XCTAssertEqual(steps, "button Sign in,div sheet")
        let other = try await page(Self.shapes, in: world, extra: """
            window.steps = [];
            document.addEventListener('mouseover', function (e) { steps.push(e.composedPath()[0].id); }, true);
            """, page: """
            <script>const a = Element.prototype.attachShadow; Element.prototype.attachShadow = function (o) {
              return (this.kept = a.call(this, o)); };</script>
            """)
        _ = try? await other.evaluateJavaScript("""
            document.getElementById('sheet').kept.querySelector('button').dispatchEvent(new MouseEvent('mouseover', { bubbles: true, composed: true })); 0
            """)
        let stopped = try await say(other, "steps.join()", in: world)
        XCTAssertEqual(stopped, "sheet", "an extension's button is its host, from here")
    }

    // MARK: - an agent's read

    func testAnAgentReadsAClosedSignInAndKeepsItsPasswordBack() async throws {
        let world = try seeing()
        let web = try await page(Self.shapes, in: world)
        let read = try await answer(web, PageScripts.read(key: "__t", snap: 1, most: 100, longest: 5000, text: true), in: world)
        let nodes = read["nodes"] as? [[String: Any]] ?? []
        func node(_ name: String) -> [String: Any]? { nodes.first { $0["name"] as? String == name } }
        XCTAssertEqual(node("Sign in")?["shadow"] as? String, "closed")
        XCTAssertEqual(node("Account")?["value"] as? String, "ada")
        XCTAssertEqual(node("Code word")?["redacted"] as? Bool, true)
        XCTAssertEqual(node("Code word")?["filled"] as? Bool, true)
        XCTAssertNotNil(node("Agree"))
        for theirs in ["Extension button", "Extension row", "Extension icon", "I am human", "Outside"] { XCTAssertNil(node(theirs), theirs) }
        // Pressed as any other: found at its middle, through the root.
        let index = try XCTUnwrap(nodes.firstIndex { $0["name"] as? String == "Sign in" })
        let touched = try await answer(web, PageScripts.touch(key: "__t", snap: 1, index: index, how: "click", text: nil, replace: true, strict: true), in: world)
        XCTAssertEqual(touched["ok"] as? Bool, true, "\(touched)")
        // How a test would find it: Playwright can't, and isn't told it can.
        let at = try await answer(web, PageScripts.locate(key: "__t", snap: 1, index: index), in: world)
        XCTAssertEqual(at["closed"] as? Bool, true)
        XCTAssertNil(AgentRecorder.locator(at))
        for mode in ["see", "read", "seek"] {
            let out = try await answer(web, PageScripts.outline(key: "__o", snap: 1, options: ["mode": mode, "want": mode == "seek" ? "sign" : "", "most": 200]), in: world)
            let text = out["text"] as? String ?? ""
            for secret in ["hunter2", "closed-secret"] { XCTAssertFalse(text.contains(secret), "\(mode): \(secret) left the page") }
            for theirs in ["Extension", "human", "Outside"] { XCTAssertFalse(text.contains(theirs), "\(mode): \(theirs)") }
            XCTAssertEqual(text.contains("closed shadow root"), mode != "read", "\(mode): said where there are handles: \(text)")
        }
        XCTAssertFalse(String(describing: read).contains("hunter2") || String(describing: read).contains("closed-secret"))
    }

    /// A page with no closed root of its own reads the same, word for word,
    /// in a world that sees them and in one that doesn't.
    func testAPageWithoutClosedRootsReadsAsItDid() async throws {
        let world = try seeing()
        let plain = WKContentWorld.world(name: "a-named-world")
        let web = try await page("""
            <!doctype html><title>plain</title><h1>Plain</h1><input id=pw type=password value=hunter2 aria-label=Pass>
            <textarea aria-label=Area>typed-here</textarea><details open><summary>More</summary>inside words</details>
            <video controls style="width:200px;height:100px"></video><meter value=.5></meter><progress value=.5></progress>
            <input type=date value=2026-01-02 aria-label=Day><input type=range aria-label=Range><select><option>One</select>
            <div id=open></div><script>document.getElementById('open').attachShadow({ mode: 'open' }).innerHTML = '<button>In the open</button>';</script>
            """, in: world)
        for script in [PageScripts.read(key: "__t", snap: 1, most: 100, longest: 5000, text: true),
                       PageScripts.outline(key: "__o", snap: 1, options: ["mode": "see", "most": 200]),
                       PageScripts.outline(key: "__o", snap: 2, options: ["mode": "read"]), PageScripts.secrets] {
            let seen = try await say(web, script, in: world), was = try await say(web, script, in: plain)
            XCTAssertEqual(seen, was)
            XCTAssertFalse(seen.contains("hunter2"))
        }
    }

    // MARK: - helpers

    /// A world that sees closed roots: the app's own on macOS 27, and before
    /// it one made through WebKit's earlier form of the same setting.
    private func seeing() throws -> WKContentWorld {
        if OwnWorlds.closedRoots { return Web.world }
        guard let world = OwnWorlds.earlier("own-worlds-test", closedRoots: true) else { throw XCTSkip("this WebKit has no such worlds") }
        return world
    }

    private func page(_ html: String, in world: WKContentWorld, guarded: Bool = true, extra: String = "", page: String = "") async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(
            WKUserScript(source: (guarded ? OwnWorlds.guarding : "") + extra, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 900), configuration: configuration)
        PageRoom.shared.made().contentView?.addSubview(web)
        addTeardownBlock { @MainActor in web.removeFromSuperview() }
        web.loadHTMLString(page + html + "<script>window.fixtureReady = true</script>", baseURL: URL(string: "https://own-worlds.invalid/"))
        for _ in 0..<200 {
            if (try? await web.evaluateJavaScript("window.fixtureReady")) as? Bool == true { return web }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("the page never came")
        return web
    }

    private func say(_ web: WKWebView, _ script: String, in world: WKContentWorld) async throws -> String {
        let said = try await web.evaluateJavaScript(script, contentWorld: world)
        return try XCTUnwrap(said as? String, "\(String(describing: said))")
    }

    private func answer(_ web: WKWebView, _ script: String, in world: WKContentWorld) async throws -> [String: Any] {
        let text = try await say(web, script, in: world)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }
}
