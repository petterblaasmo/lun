import AppKit
import WebKit
import XCTest
@testable import Search

/// What the forms script says of the text in a sign-in's box: the name box's,
/// for the accounts under it to narrow to, and never a password's, whatever
/// its box looks like. Each page is a small sign-in, the script run in
/// Search's own world as a tab runs it. No keychain, no window, no network. A
/// real keystroke is for the probe (Tests/accounts_narrow_typing.py).
@MainActor
final class NameBoxTypedTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var holding: [NSObject] = []
    private var listening = Heard()

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
    }

    override func tearDown() async throws {
        holding = []
        try await super.tearDown()
    }

    private static let both = """
        <input id=box type=email autocomplete=username placeholder="Email">
        <input id=pass type=password autocomplete=current-password placeholder="Password">
        """

    private static let nameStep = "<input id=box type=text autocomplete=username placeholder=\"Email\">"

    func testANameBoxSaysWhatIsInIt() async throws {
        let web = try await load(Self.both)
        try await put("ana@example.com", in: "box", of: web)
        let last = try await focuses().last
        XCTAssertNotNil(last?["rect"] as? [String: Any], "\(String(describing: last))")
        XCTAssertEqual(last?["typed"] as? String, "ana@example.com")
    }

    /// Every box marked new-password to keep password managers away: the
    /// name's still is one.
    func testANameBoxABlanketMarksNewPasswordSaysItsName() async throws {
        let web = try await load("""
            <input id=box type=text placeholder="Crew ID" autocomplete=new-password>
            <input id=pass type=password placeholder="Password" autocomplete=new-password>
            """)
        try await put("ana", in: "box", of: web)
        let last = try await focuses().last
        XCTAssertEqual(last?["typed"] as? String, "ana", "\(String(describing: last))")
    }

    /// Only a real keystroke is heard, which a test can't make: the page's
    /// own input events change nothing.
    func testThePagesOwnInputEventIsNotHeard() async throws {
        let web = try await load(Self.both)
        try await page(web, """
            var box = document.getElementById('box');
            box.focus();
            box.value = 'ana@example.com';
            box.dispatchEvent(new InputEvent('input', { bubbles: true, data: 'a', inputType: 'insertText' }));
            """)
        try await assertNothingSaid("the page's own event")
    }

    func testAPasswordBoxIsNeverSaid() async throws {
        let web = try await load(Self.both)
        try await put("hunter22", in: "pass", of: web)
        try await assertNothingSaid("a password box")
        let last = try await focuses().last
        XCTAssertNotNil(last?["rect"] as? [String: Any], "the accounts still hang from it")
    }

    /// Its eye turned on: a text box, its words a login's.
    func testAPasswordShownIsNeverSaid() async throws {
        let web = try await load("<input id=box type=password name=login>")
        try await page(web, "var box = document.getElementById('box'); box.focus(); box.type = 'text'; box.blur();")
        try await put("hunter22", in: "box", of: web)
        try await assertNothingSaid("a password shown")
    }

    /// One box, the name step's and then the password step's, the caret in
    /// it all along.
    func testANameStepsBoxMadeThePasswordsIsNeverSaid() async throws {
        let web = try await load(Self.nameStep)
        try await put("ana", in: "box", of: web)
        let before = try await focuses()
        XCTAssertEqual(before.last?["typed"] as? String, "ana", "the name step's name: \(before)")
        try await page(web, """
            var box = document.getElementById('box');
            box.type = 'password';
            box.value = 'hunter22';
            document.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
            """)
        let heard = try await focuses()
        XCTAssertFalse(heard.contains { ($0["typed"] as? String ?? "").contains("hunter") }, "\(heard)")
        XCTAssertEqual(heard.last?["typed"] as? String, "")
        // Shown again: still the password's.
        try await page(web, """
            document.getElementById('box').type = 'text';
            document.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
            """)
        let shown = try await focuses()
        XCTAssertFalse(shown.contains { ($0["typed"] as? String ?? "").contains("hunter") }, "\(shown)")
    }

    /// A text box that draws its own dots, saying nothing of a password.
    func testADottedBoxIsNeverSaid() async throws {
        let web = try await load("<input id=box type=text name=login placeholder=Login style=\"-webkit-text-security: disc\">")
        try await put("hunter22", in: "box", of: web)
        try await assertNothingSaid("a dotted box")
    }

    /// A password step in clear from the start: its own words keep it back,
    /// whatever the language. The same box asking for a name says it, so it
    /// is the words that do.
    func testABoxThatSaysItTakesAPasswordIsNeverSaid() async throws {
        for label in ["Brukernavn", "Kullanıcı adı"] {
            let web = try await load("<input id=box type=text name=login_2 placeholder=\"\(label)\">")
            try await put("ana", in: "box", of: web)
            let last = try await focuses().last
            XCTAssertEqual(last?["typed"] as? String, "ana", "\(label): \(String(describing: last))")
        }
        for label in ["Password", "Passord", "PIN", "Kennwort", "Parola", "Contraseña", "Clave", "Mot de passe", "Hasło", "Lösenord",
                      "Adgangskode", "Şifre", "Kata sandi", "Mật khẩu", "Пароль", "كلمة المرور", "סיסמה", "パスワード", "密码"] {
            let web = try await load("<input id=box type=text name=login_2 placeholder=\"\(label)\">")
            try await put("hunter22", in: "box", of: web)
            try await assertNothingSaid(label)
        }
        // Said above the box, with nothing on it.
        let web = try await load("<div>Account password</div><div><input id=box type=text></div>")
        try await put("hunter22", in: "box", of: web)
        try await assertNothingSaid("a caption")
    }

    // MARK: - the pick

    /// "an" typed and anna picked from under the box: her name replaces it,
    /// not her password alone beside "an".
    func testAPickFinishesTheNameTypedSoFar() async throws {
        let web = try await load(Self.both)
        try await put("an", in: "box", of: web)
        let filled = try await fill("anna@example.com", in: web)
        XCTAssertEqual(filled, ["anna@example.com", "made-up"])
    }

    /// From under the password box, a name already there is the person's or
    /// the page's, and stays.
    func testAPickUnderThePasswordLeavesTheName() async throws {
        let web = try await load(Self.both)
        try await put("bob@example.com", in: "box", of: web)
        try await page(web, "document.getElementById('pass').focus();")
        let filled = try await fill("anna@example.com", in: web)
        XCTAssertEqual(filled, ["bob@example.com", "made-up"])
    }

    /// As a pick is handed over (Tab.fill), and what the two boxes then hold.
    private func fill(_ user: String, in web: WKWebView) async throws -> [String]? {
        try await web.callAsyncJavaScript(
            "window.__officeForms.fill(user, 'made-up'); return ['box', 'pass'].map(function (id) { return document.getElementById(id).value; });",
            arguments: ["user": user], in: nil, contentWorld: Web.world) as? [String]
    }

    // MARK: - the page

    /// `text` in the box as the caret comes to it, as a name the page
    /// remembers is.
    private func put(_ text: String, in id: String, of web: WKWebView) async throws {
        try await page(web, """
            var box = document.getElementById('\(id)');
            box.value = '\(text)';
            box.focus();
            document.dispatchEvent(new MouseEvent('mouseup', { bubbles: true }));
            """)
    }

    /// What was said of the box with the caret, once its messages are in.
    private func focuses() async throws -> [[String: Any]] {
        try await Task.sleep(nanoseconds: 200_000_000)
        return listening.heard.filter { $0["kind"] as? String == "focus" }
    }

    private func assertNothingSaid(_ what: String, line: UInt = #line) async throws {
        let heard = try await focuses()
        XCTAssertFalse(heard.isEmpty, "\(what): the script ran", line: line)
        XCTAssertEqual(heard.compactMap { $0["typed"] as? String }.filter { !$0.isEmpty }, [], what, line: line)
    }

    private func load(_ boxes: String) async throws -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        listening = Heard()
        configuration.userContentController.add(listening, contentWorld: Web.world, name: FormRelay.name)
        configuration.userContentController.addUserScript(
            WKUserScript(source: FormRelay.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Web.world))
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: configuration)
        let loaded = Loaded()
        holding += [loaded, web]
        web.navigationDelegate = loaded
        web.loadHTMLString("<!doctype html><meta charset=utf-8><title>sign in</title><form>\(boxes)<button type=button>Sign in</button></form>",
                           baseURL: URL(string: "https://auth.example.com/login/"))
        try await loaded.wait()
        return web
    }

    /// In the page's own world, as its scripts are.
    private func page(_ web: WKWebView, _ body: String) async throws {
        _ = try await web.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .page)
    }

    private final class Heard: NSObject, WKScriptMessageHandler {
        private(set) var heard: [[String: Any]] = []

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            if let body = message.body as? [String: Any] { heard.append(body) }
        }
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        private var continuation: CheckedContinuation<Void, Error>?
        private var done = false

        func wait() async throws {
            if done { return }
            try await withCheckedThrowingContinuation { self.continuation = $0 }
        }

        private func end(_ result: Result<Void, Error>) {
            done = true
            continuation?.resume(with: result)
            continuation = nil
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { end(.success(())) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { end(.failure(error)) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { end(.failure(error)) }
    }
}
