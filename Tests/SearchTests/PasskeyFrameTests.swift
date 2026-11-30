import XCTest
@testable import Search

final class PasskeyFrameTests: XCTestCase {
    private let page = "https://business.facebook.com"
    private let meta = "https://accounts.meta.com"
    private let get = "publickey-credentials-get"

    private func link(_ parent: String, page parentIsPage: Bool = true, child: String, allow: String,
                      src: String? = nil, next: String? = nil) -> Passkeys.Container {
        Passkeys.Container(parent: parent, parentIsPage: parentIsPage, child: child, allow: allow,
                           src: src ?? child + "/login", srcdoc: false, next: next)
    }

    // MARK: - the page delegates

    func testAFrameThePageDelegatesToMayAsk() {
        let chain = [link(page, child: meta, allow: get)]
        XCTAssertTrue(Passkeys.delegated(get, to: meta, through: chain, page: page))
    }

    func testDelegationToEveryoneOrByNameAlsoCounts() {
        for allow in ["\(get) *", "\(get) \(meta)", "\(get) 'src'", "autoplay; \(get) https://other.example \(meta)"] {
            XCTAssertTrue(Passkeys.delegated(get, to: meta, through: [link(page, child: meta, allow: allow)], page: page), allow)
        }
    }

    // MARK: - it doesn't

    func testAFrameNotDelegatedToIsRefused() {
        for allow in ["", "camera; microphone", "\(get) 'none'", "\(get)-ish *"] {
            XCTAssertFalse(Passkeys.delegated(get, to: meta, through: [link(page, child: meta, allow: allow)], page: page), allow)
        }
    }

    func testDelegationToAnotherOriginIsRefused() {
        let named = [link(page, child: meta, allow: "\(get) https://other.example")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: named, page: page))
        // The bare feature means the element's src, and the frame went elsewhere.
        let moved = [link(page, child: meta, allow: get, src: "https://other.example/login")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: moved, page: page))
        let itself = [link(page, child: meta, allow: "\(get) 'self'")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: itself, page: page))
    }

    func testSigningInIsNotMakingOne() {
        let chain = [link(page, child: meta, allow: get)]
        XCTAssertFalse(Passkeys.delegated("publickey-credentials-create", to: meta, through: chain, page: page))
    }

    func testTheFirstDirectiveForTheFeatureIsTheOne() {
        let chain = [link(page, child: meta, allow: "\(get) 'none'; \(get) *")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: chain, page: page))
    }

    func testAWordAboutAnotherFrameIsRefused() {
        let chain = [link(page, child: "https://other.example", allow: "\(get) *")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: chain, page: page))
    }

    func testAChainThatEndsAnywhereButThePageIsRefused() {
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: [], page: page))
        let elsewhere = [link("https://other.example", child: meta, allow: "\(get) *")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: elsewhere, page: page))
        let unfinished = [link("https://middle.example", page: false, child: meta, allow: "\(get) *")]
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: unfinished, page: page))
    }

    // MARK: - frames in frames

    func testEveryFrameUpToThePageHasToDelegate() {
        let middle = "https://middle.example"
        let through = { (inner: String, outer: String) in
            [self.link(middle, page: false, child: self.meta, allow: inner),
             self.link(self.page, child: middle, allow: outer)]
        }
        XCTAssertTrue(Passkeys.delegated(get, to: meta, through: through("\(get) *", "\(get) *"), page: page))
        // The middle frame was let, but doesn't pass it on.
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: through("", "\(get) *"), page: page))
        // The middle frame passes on what it was never given.
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: through("\(get) *", ""), page: page))
        // Only the page's own link may be the page's.
        var skipped = through("\(get) *", "\(get) *")
        skipped[0] = link(middle, child: meta, allow: "\(get) *")
        XCTAssertFalse(Passkeys.delegated(get, to: meta, through: skipped, page: page))
    }

    func testAFrameOfTheDelegatedFramesOwnOriginNeedsNoWordOfItsOwn() {
        let chain = [link(meta, page: false, child: meta, allow: ""), link(page, child: meta, allow: get)]
        XCTAssertTrue(Passkeys.delegated(get, to: meta, through: chain, page: page))
    }

    // MARK: - a click in the frame

    func testOnlyARequestYouClickedForMayBeDelegated() {
        XCTAssertEqual(Passkeys.delegable(["kind": "get"], clicked: true), get)
        XCTAssertEqual(Passkeys.delegable(["kind": "create"], clicked: true), "publickey-credentials-create")
        XCTAssertNil(Passkeys.delegable(["kind": "get"], clicked: false))
        // What the page says of itself counts for nothing.
        XCTAssertNil(Passkeys.delegable(["kind": "get", "activated": true], clicked: false))
        XCTAssertNil(Passkeys.delegable(["kind": "get", "conditional": true], clicked: true))
        XCTAssertNil(Passkeys.delegable(["kind": "cancel"], clicked: true))
    }

    func testTheClickHasToBeInThatFrame() {
        var gesture = PopupGesture()
        XCTAssertFalse(gesture.recent(in: "https://accounts.meta.com:0", now: 100))
        gesture.record(origin: "https://business.facebook.com:0", kind: "input", mainFrame: true, now: 100)
        XCTAssertFalse(gesture.recent(in: "https://accounts.meta.com:0", now: 101))
        gesture.record(origin: "https://accounts.meta.com:0", kind: "input", now: 102)
        XCTAssertTrue(gesture.recent(in: "https://accounts.meta.com:0", now: 103))
        XCTAssertFalse(gesture.recent(in: nil, now: 103))
        // Not spent by asking, and gone after the activation window.
        XCTAssertTrue(gesture.recent(in: "https://accounts.meta.com:0", now: 106))
        XCTAssertFalse(gesture.recent(in: "https://accounts.meta.com:0", now: 108))
    }

    // MARK: - the relying party is the frame's

    @MainActor func testTheRelyingPartyIsTheFramesNotThePages() {
        XCTAssertFalse(Passkeys.fits("facebook.com", "accounts.meta.com"))
        XCTAssertFalse(Passkeys.fits("business.facebook.com", "accounts.meta.com"))
        XCTAssertTrue(Passkeys.fits("accounts.meta.com", "accounts.meta.com"))
    }

    // MARK: - origins and words

    func testOriginsAreWrittenOneWay() {
        XCTAssertEqual(Passkeys.origin(text: "https://Accounts.Meta.com:443/login?x"), meta)
        XCTAssertEqual(Passkeys.origin(text: "http://localhost:8080/"), "http://localhost:8080")
        XCTAssertEqual(Passkeys.origin(scheme: "HTTPS", host: "accounts.meta.com", port: 0), meta)
        XCTAssertEqual(Passkeys.origin(scheme: "http", host: "::1", port: 80), "http://[::1]")
        XCTAssertNil(Passkeys.origin(text: "data:text/html,hi"))
        XCTAssertNil(Passkeys.origin(text: "null"))
        XCTAssertNil(Passkeys.origin(text: "about:blank"))
    }

    func testOnlyAWordOfTheBridgesShapeIsHeard() {
        XCTAssertTrue(Passkeys.isWord(String(repeating: "0a", count: 16)))
        XCTAssertFalse(Passkeys.isWord(String(repeating: "0A", count: 16)))
        XCTAssertFalse(Passkeys.isWord("0a"))
        XCTAssertFalse(Passkeys.isWord(String(repeating: "g", count: 32)))
    }
}
