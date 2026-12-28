import Foundation
import XCTest
@testable import Search

/// Wi-Fi that wants a sign-in is told apart from a site whose certificate is
/// wrong (#508): captive.apple.com's page, read the way a café's gateway
/// answers it, and only for names a gateway could stand in for. The network
/// here is a URLProtocol of the test's own; nothing leaves the Mac.
@MainActor
final class CaptivePortalTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        CaptivePortal.forget()
        Gateway.reset()
        ProxyNetwork.testProtocols = [Gateway.self]
    }

    override func tearDown() async throws {
        ProxyNetwork.testProtocols = []
        Gateway.reset()
        CaptivePortal.forget()
        try await super.tearDown()
    }

    private static let success = Data("<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>".utf8)

    // MARK: Reading the answer

    func testAppleSuccessPageIsOnline() {
        XCTAssertEqual(CaptivePortal.verdict(status: 200, location: nil, body: Self.success), .online)
        XCTAssertEqual(CaptivePortal.verdict(status: 200, location: nil,
                                             body: Data("<html>\n<head>\n<title> Success </title>".utf8)), .online,
                       "as macOS reads it, whatever the spacing")
    }

    func testRedirectNamesTheSignInPage() {
        XCTAssertEqual(CaptivePortal.verdict(status: 302, location: "http://gateway.example/login?x=1", body: Data()),
                       .signIn(URL(string: "http://gateway.example/login?x=1")))
        XCTAssertEqual(CaptivePortal.verdict(status: 307, location: "https://wifi.example/portal", body: Data()),
                       .signIn(URL(string: "https://wifi.example/portal")))
        XCTAssertEqual(CaptivePortal.verdict(status: 302, location: "/login", body: Data()),
                       .signIn(URL(string: "http://captive.apple.com/login")), "a path is on the check page's host")
    }

    func testOnlyAWebPageIsOffered() {
        for location in ["javascript:alert(1)", "file:///etc/passwd", "data:text/html,hi", "", "http://"] {
            XCTAssertEqual(CaptivePortal.verdict(status: 302, location: location, body: Data()), .signIn(nil), location)
        }
        XCTAssertEqual(CaptivePortal.verdict(status: 302, location: nil, body: Data()), .signIn(nil))
    }

    func testAnotherPageInPlaceOfSuccessIsASignIn() {
        let login = Data("<!doctype html><title>Fjord Cafe Wi-Fi</title><form>…".utf8)
        XCTAssertEqual(CaptivePortal.verdict(status: 200, location: nil, body: login), .signIn(nil))
        XCTAssertEqual(CaptivePortal.verdict(status: 511, location: nil, body: Data()), .signIn(nil),
                       "Network Authentication Required")
    }

    func testRefusalsSayNothing() {
        for status in [403, 404, 500, 502, 503] {
            XCTAssertEqual(CaptivePortal.verdict(status: status, location: nil, body: Data()), .unknown, "\(status)")
        }
    }

    func testSignInPageFallsBackToTheCheckPage() {
        XCTAssertEqual(CaptivePortal.signInPage(nil), CaptivePortal.check)
        let named = URL(string: "http://gateway.example/login")!
        XCTAssertEqual(CaptivePortal.signInPage(named), named)
        XCTAssertEqual(CaptivePortal.check.scheme, "http", "plain http: a gateway can only answer it there")
    }

    // MARK: Which names

    func testOnlyPublicNamesMayBeHeld() {
        for host in ["google.com", "www.gemini.com", "news.example.co.uk", "GOOGLE.COM."] {
            XCTAssertTrue(CaptivePortal.mayBeHeld(host), host)
        }
        for host in ["localhost", "127.0.0.1", "192.168.1.1", "10.0.0.1", "::1", "fe80::1", "router.local",
                     "nas.lan", "printer", "box.home.arpa", "app.localhost", "intranet.internal"] {
            XCTAssertFalse(CaptivePortal.mayBeHeld(host), host)
        }
    }

    func testFailuresAGatewayMakes() {
        for code in [NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
                     NSURLErrorSecureConnectionFailed, NSURLErrorTimedOut, NSURLErrorCannotConnectToHost] {
            XCTAssertTrue(CaptivePortal.heldCodes.contains(code), "\(code)")
        }
        for code in [NSURLErrorCannotFindHost, NSURLErrorNotConnectedToInternet, NSURLErrorBadURL, NSURLErrorCancelled] {
            XCTAssertFalse(CaptivePortal.heldCodes.contains(code), "\(code)")
        }
    }

    // MARK: Looking

    func testLooksOnceAtCaptiveAppleComWithoutCookiesOrFollowing() async {
        Gateway.answer = .redirect("http://gateway.example/login")
        let verdict = await CaptivePortal.look()
        XCTAssertEqual(verdict, .signIn(URL(string: "http://gateway.example/login")))
        let asked = Gateway.asked
        XCTAssertEqual(asked.map(\.url?.absoluteString), ["http://captive.apple.com/hotspot-detect.html"],
                       "the redirect is read, never followed")
        XCTAssertEqual(asked.first?.httpMethod, "GET")
        XCTAssertNil(asked.first?.value(forHTTPHeaderField: "Cookie"))
    }

    func testOpenNetworkIsOnline() async {
        Gateway.answer = .page(200, Self.success)
        let verdict = await CaptivePortal.look()
        XCTAssertEqual(verdict, .online)
    }

    func testNoAnswerSaysNothing() async {
        Gateway.answer = .fail(NSURLErrorTimedOut)
        let verdict = await CaptivePortal.look()
        XCTAssertEqual(verdict, .unknown)
    }

    func testTabsFailingTogetherShareOneLookAndSigningInIsSeenAfresh() async {
        Gateway.answer = .redirect("http://gateway.example/login")
        async let a = CaptivePortal.look()
        async let b = CaptivePortal.look()
        let both = await [a, b]
        XCTAssertEqual(both, [.signIn(URL(string: "http://gateway.example/login")),
                              .signIn(URL(string: "http://gateway.example/login"))])
        XCTAssertEqual(Gateway.asked.count, 1, "one look for both")

        // Signed in, a moment later: asked again, not remembered.
        CaptivePortal.forget()
        Gateway.answer = .page(200, Self.success)
        let after = await CaptivePortal.look()
        XCTAssertEqual(after, .online)
        XCTAssertEqual(Gateway.asked.count, 2)
    }

    /// A space with a proxy of its own sees the network its own way: its
    /// pages' look isn't answered by one that went another.
    func testASpaceWithItsOwnProxyLooksForItself() async throws {
        let suite = "SearchCaptiveTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {},
                                 keepRoute: { _, _ in }, forgetRoute: { _ in }, readRoute: { _ in "" })
        let work = SpaceProxy.key(space: UUID()), plain = SpaceProxy.key(space: UUID())
        try proxy.setRoute(.custom(ProxySettingsValue(mode: .socks5, host: "127.0.0.1", port: "1080")), for: work)
        defer { try? proxy.setRoute(nil, for: work) }
        Gateway.answer = .page(200, Self.success)
        _ = await CaptivePortal.look()
        _ = await CaptivePortal.look(route: plain)
        XCTAssertEqual(Gateway.asked.count, 1, "a space going the browser's way shares its look")
        _ = await CaptivePortal.look(route: work)
        XCTAssertEqual(Gateway.asked.count, 2)
    }

    func testATestWorldWithNoStandInNeverReachesTheNetwork() async {
        ProxyNetwork.testProtocols = []
        let verdict = await CaptivePortal.look()
        XCTAssertEqual(verdict, .unknown)
        XCTAssertTrue(Gateway.asked.isEmpty)
    }
}

/// The café's gateway, as a URLProtocol: what it answers captive.apple.com.
private final class Gateway: URLProtocol {
    enum Answer {
        case page(Int, Data)
        case redirect(String)
        case fail(Int)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _answer: Answer = .fail(NSURLErrorTimedOut)
    nonisolated(unsafe) private static var _asked: [URLRequest] = []

    static var answer: Answer {
        get { lock.withLock { _answer } }
        set { lock.withLock { _answer = newValue } }
    }
    static var asked: [URLRequest] { lock.withLock { _asked } }
    static func reset() { lock.withLock { _asked = []; _answer = .fail(NSURLErrorTimedOut) } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.withLock { Self._asked.append(request) }
        let url = request.url!
        switch Self.answer {
        case .page(let status, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "text/html"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let location):
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": location])!
            var next = URLRequest(url: URL(string: location, relativeTo: url)!.absoluteURL)
            next.httpMethod = "GET"
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            // Refused by the session (CaptivePortal's Stay): the redirect
            // itself is the answer.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .fail(let code):
            client?.urlProtocol(self, didFailWithError: NSError(domain: NSURLErrorDomain, code: code))
        }
    }

    override func stopLoading() {}
}
