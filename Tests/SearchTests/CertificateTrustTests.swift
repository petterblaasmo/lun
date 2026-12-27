import AppKit
import Security
import WebKit
import XCTest
@testable import Search

/// A site's certificate is checked away from the main thread, and nothing
/// gets through before the answer: WebKit's handler isn't called at all
/// while the check runs, then exactly once, and never with the go-ahead for
/// a certificate that failed unless the person pressed Continue Anyway.
@MainActor
final class CertificateTrustTests: XCTestCase {
    private let title = "staging.example can't prove who it is"
    private var browser: Browser!
    private var kept: (excused: Set<String>, asked: [String], agrees: [String]) = ([], [], [])
    private var check = HeldCheck()

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        kept = (Dialogs.excused, Dialogs.askedInTest, Dialogs.agreesInTest)
        Dialogs.excused = []
        Dialogs.askedInTest = []
        Dialogs.agreesInTest = []
        browser = Browser(record: WindowRecord())
        check = HeldCheck()
        CertificateCheck.shared.look = check.look
        CaptivePortal.forget()
    }

    override func tearDown() async throws {
        // Nothing left held on a thread of its own, whatever failed.
        check.letGo(.untrusted(.other), times: 20)
        CertificateCheck.shared.look = CertificateCheck.system
        ProxyNetwork.testProtocols = []
        CaptivePortal.forget()
        browser?.closeAll()
        browser = nil
        (Dialogs.excused, Dialogs.askedInTest, Dialogs.agreesInTest) = kept
        try await super.tearDown()
    }

    /// A tab in front on its way to `url`, with nothing fetched.
    private func tab(at url: String = "https://staging.example/") -> Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration)
        browser.insert(tab, at: browser.tabs.count)
        browser.activeID = tab.id
        tab.web.navigationDelegate = browser
        tab.failed(at: URL(string: url))
        return tab
    }

    private func ask(_ web: WKWebView, _ trust: SecTrust, host: String = "staging.example") -> ToldWebKit {
        let told = ToldWebKit()
        browser.webView(web, didReceive: FakeSpace.certificate(trust, host: host).challenge(), completionHandler: told.handler)
        return told
    }

    /// The check is under way and WebKit hasn't been told a thing.
    private func assertHeld(_ told: ToldWebKit, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<500 where !check.begun { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(check.begun, "the check began", file: file, line: line)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(told.answers.isEmpty, "answered before the check was done", file: file, line: line)
        XCTAssertTrue(Dialogs.askedInTest.isEmpty, "asked before the check was done", file: file, line: line)
    }

    // MARK: nothing before the answer

    func testAGoodCertificateIsLeftToWebKitOnlyOnceTheCheckSaysSo() async throws {
        let told = ask(tab().web, FakeCertificate.staging.trust())
        XCTAssertTrue(told.answers.isEmpty, "never answered in place")
        try await assertHeld(told)
        check.letGo(.trusted)
        try await told.settled()
        XCTAssertEqual(told.answers, [.performDefaultHandling])
        XCTAssertNil(told.credentials[0])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
        XCTAssertFalse(check.wasOnMain, "checked on the main thread")
    }

    func testABadOneIsRefusedUnlessThePersonContinues() async throws {
        let told = ask(tab().web, FakeCertificate.staging.trust())
        try await assertHeld(told)
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertEqual(told.answers, [.cancelAuthenticationChallenge])
        XCTAssertNil(told.credentials[0])
        XCTAssertEqual(Dialogs.askedInTest, [title])
        XCTAssertTrue(Dialogs.excused.isEmpty)
    }

    func testTheQuestionSaysWhatIsWrongAndLetsYouLook() async throws {
        let told = ask(tab().web, FakeCertificate.staging.trust())
        check.letGo(.untrusted(.selfMade))
        try await told.settled()
        let question = try XCTUnwrap(Dialogs.lastInTest)
        XCTAssertEqual(question.detail?.hasPrefix(CertificateTrouble.selfMade.says + " Someone could be reading"), true)
        XCTAssertEqual(question.aside?.title, "Show Certificate")
        XCTAssertEqual([question.confirm, question.cancel], ["Continue Anyway", "Go Back"])
        XCTAssertTrue(question.returnCancels, "Return is Go Back's")
    }

    func testABadOneIsLetThroughByContinueAnywayAlone() async throws {
        Dialogs.agreesInTest = [title]
        let trust = FakeCertificate.staging.trust()
        let told = ask(tab().web, trust)
        try await assertHeld(told)
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertEqual(told.answers, [.useCredential])
        XCTAssertNotNil(told.credentials[0])
        XCTAssertEqual(Dialogs.askedInTest, [title])
        XCTAssertEqual(Dialogs.excused, [Dialogs.excuse("staging.example", trust)], "that certificate, on that site")
    }

    // MARK: who is asked, as before

    func testSomethingAPagePulledInIsNeverAskedAbout() async throws {
        Dialogs.agreesInTest = [title]
        let told = ask(tab(at: "https://news.example/").web, FakeCertificate.staging.trust())
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertEqual(told.answers, [.performDefaultHandling])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    func testThisMacItselfIsTakenOnTrustOnceChecked() async throws {
        let told = ask(tab(at: "https://localhost/").web, FakeCertificate.staging.trust(for: "localhost"), host: "localhost")
        try await assertHeld(told)
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertEqual(told.answers, [.useCredential])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    func testAnotherCertificateOnAnAcceptedSiteIsAskedAboutAgain() async throws {
        Dialogs.excused = [Dialogs.excuse("staging.example", FakeCertificate.staging.trust())]
        let web = tab().web
        let same = ask(web, FakeCertificate.staging.trust())
        check.letGo(.untrusted(.other))
        try await same.settled()
        XCTAssertEqual(same.answers, [.useCredential])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
        let changed = ask(web, FakeCertificate.selfMade.trust())
        check.letGo(.untrusted(.other))
        try await changed.settled()
        XCTAssertEqual(changed.answers, [.cancelAuthenticationChallenge])
        XCTAssertEqual(Dialogs.askedInTest, [title])
    }

    func testAPagesConnectionsShareOneQuestion() async throws {
        let web = tab().web
        let told = (0..<3).map { _ in ask(web, FakeCertificate.staging.trust()) }
        try await assertHeld(told[0])
        check.letGo(.untrusted(.other), times: 3)
        for one in told {
            try await one.settled()
            XCTAssertEqual(one.answers, [.cancelAuthenticationChallenge])
        }
        XCTAssertEqual(Dialogs.askedInTest, [title], "asked once for the three")
    }

    // MARK: what changed while it was checked

    func testTheTabClosedMeanwhile() async throws {
        Dialogs.agreesInTest = [title]
        let tab = tab()
        let told = ask(tab.web, FakeCertificate.staging.trust())
        try await assertHeld(told)
        browser.close(tab)
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertNotEqual(told.answers, [.useCredential])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty, "no page left to ask about")
    }

    func testTheTabWentElsewhereMeanwhile() async throws {
        Dialogs.agreesInTest = [title]
        let tab = tab()
        let told = ask(tab.web, FakeCertificate.staging.trust())
        try await assertHeld(told)
        tab.failed(at: URL(string: "https://news.example/"))
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertEqual(told.answers, [.performDefaultHandling], "judged by where the tab is now")
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    func testAcceptedInAnotherTabMeanwhile() async throws {
        let trust = FakeCertificate.staging.trust()
        let told = ask(tab().web, trust)
        try await assertHeld(told)
        Dialogs.excused.insert(Dialogs.excuse("staging.example", trust))
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertEqual(told.answers, [.useCredential], "the excuses are read once the check is done")
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    func testTheWindowClosedMeanwhile() async throws {
        Dialogs.agreesInTest = [title]
        let told = ask(tab().web, FakeCertificate.staging.trust())
        try await assertHeld(told)
        browser.closeAll()
        browser = nil
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertNotEqual(told.answers, [.useCredential])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    func testTheViewLetGoMeanwhile() async throws {
        Dialogs.agreesInTest = [title]
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        var web: WKWebView? = WKWebView(frame: .zero, configuration: configuration)
        let told = ask(web!, FakeCertificate.staging.trust())
        web = nil
        XCTAssertNil(web)
        try await assertHeld(told)
        check.letGo(.untrusted(.other))
        try await told.settled()
        XCTAssertNotEqual(told.answers, [.useCredential])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    // MARK: Wi-Fi that wants a sign-in

    func testHeldByWiFiThePageFailsAndSaysToSignIn() async throws {
        Dialogs.agreesInTest = [title]
        HeldGateway.reset()
        ProxyNetwork.testProtocols = [HeldGateway.self]
        let tab = tab()
        let told = ask(tab.web, FakeCertificate.staging.trust())
        check.letGo(.untrusted(.other))
        for _ in 0..<500 where !HeldGateway.asked { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(told.answers.isEmpty, "answered before the look was done")
        HeldGateway.answer(511)
        try await told.settled()
        XCTAssertEqual(told.answers, [.performDefaultHandling])
        XCTAssertEqual(tab.wifiSignIn, CaptivePortal.check)
        XCTAssertTrue(Dialogs.askedInTest.isEmpty)
    }

    func testTheTabClosedDuringTheLook() async throws {
        Dialogs.agreesInTest = [title]
        HeldGateway.reset()
        ProxyNetwork.testProtocols = [HeldGateway.self]
        let tab = tab()
        let told = ask(tab.web, FakeCertificate.staging.trust())
        check.letGo(.untrusted(.other))
        for _ in 0..<500 where !HeldGateway.asked { try await Task.sleep(for: .milliseconds(10)) }
        browser.close(tab)
        HeldGateway.answer(503)
        try await told.settled()
        XCTAssertNotEqual(told.answers, [.useCredential])
        XCTAssertTrue(Dialogs.askedInTest.isEmpty, "a closed tab's question would come up over another page")
    }

    // MARK: the pieces

    func testAReplyIsGivenOnceAndANoWhenLetGo() {
        let told = ToldWebKit()
        var reply: ChallengeReply? = ChallengeReply(told.handler)
        reply?.answer(.performDefaultHandling)
        reply?.answer(.useCredential)
        reply = nil
        XCTAssertEqual(told.answers, [.performDefaultHandling])
        let dropped = ToldWebKit()
        reply = ChallengeReply(dropped.handler)
        XCTAssertTrue(dropped.answers.isEmpty)
        reply = nil
        XCTAssertEqual(dropped.answers, [.cancelAuthenticationChallenge])
    }

    func testTheMacsOwnCheckIsMadeOffTheMainThreadAndAnsweredOnIt() async throws {
        let checks = CertificateCheck()
        let seen = HeldCheck()
        seen.letGo(.trusted)
        checks.look = { trust in
            _ = seen.look(trust)
            return CertificateCheck.system(trust)
        }
        var verdicts: [CertificateCheck.Verdict] = []
        checks.ask(FakeCertificate.selfMade.trust()) {
            XCTAssertTrue(Thread.isMainThread)
            verdicts.append($0)
        }
        XCTAssertTrue(verdicts.isEmpty, "never before ask returns")
        for _ in 0..<1000 where verdicts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(verdicts, [.untrusted(.selfMade)])
        XCTAssertFalse(seen.wasOnMain)
    }

    func testOneSlowCheckDoesNotHoldUpTheRest() async throws {
        let checks = CertificateCheck()
        let slow = HeldCheck()
        checks.look = { trust in
            Dialogs.excuse("", trust) == Dialogs.excuse("", FakeCertificate.other.trust()) ? slow.look(trust) : .trusted
        }
        var done: [String] = []
        checks.ask(FakeCertificate.other.trust()) { _ in done.append("slow") }
        checks.ask(FakeCertificate.staging.trust()) { _ in done.append("quick") }
        for _ in 0..<500 where done.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(done, ["quick"])
        slow.letGo(.untrusted(.other))
        for _ in 0..<500 where done.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(done, ["quick", "slow"])
    }
}

/// This Mac's check, held until the test lets it go.
private final class HeldCheck: @unchecked Sendable {
    private let lock = NSLock()
    private let gate = DispatchSemaphore(value: 0)
    private var verdict = CertificateCheck.Verdict.untrusted(.other)
    private var seen = 0, onMain = false

    var begun: Bool { lock.withLock { seen > 0 } }
    var wasOnMain: Bool { lock.withLock { onMain } }

    @Sendable func look(_ trust: SecTrust) -> CertificateCheck.Verdict {
        lock.withLock {
            seen += 1
            onMain = onMain || Thread.isMainThread
        }
        gate.wait()
        return lock.withLock { verdict }
    }

    func letGo(_ verdict: CertificateCheck.Verdict, times: Int = 1) {
        lock.withLock { self.verdict = verdict }
        for _ in 0..<times { gate.signal() }
    }
}

/// A café's gateway that takes its time over captive.apple.com.
private final class HeldGateway: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: HeldGateway?

    static var asked: Bool { lock.withLock { held != nil } }
    static func reset() { lock.withLock { held = nil } }

    /// 511 asks for a sign-in; 503 says nothing either way.
    static func answer(_ status: Int) {
        guard let held = lock.withLock({ held }), let url = held.request.url else { return }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: [:])!
        held.client?.urlProtocol(held, didReceive: response, cacheStoragePolicy: .notAllowed)
        held.client?.urlProtocolDidFinishLoading(held)
    }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "captive.apple.com" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.lock.withLock { Self.held = self } }
    override func stopLoading() {}
}
