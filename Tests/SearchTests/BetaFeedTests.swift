import XCTest
@testable import Search

/// The beta feed: a second signed feed, read only by a Lun that was told to
/// take betas (Updater.betaKey), beside the one everybody reads.
///
/// The feeds here are real files with real signatures in real ZIPs, made as
/// build.sh makes them but signed by nobody, since a test has no Developer
/// ID. So they are held to their identifier alone (`named`), and one test
/// says that Lun itself, which asks for Developer ID too, takes none of them.
@MainActor
final class BetaFeedTests: XCTestCase {
    private let feed = Updater.address(for: Updater.chip)!
    private let betaAddress = "https://github.com/petterblaasmo/lun/releases/download/v0.6.15-beta.2/\(Updater.feedName(for: Updater.chip, beta: true)).zip"
    private var store: UserDefaults!
    private var folder: URL!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        store = UserDefaults(suiteName: "com.lunbrowser.lun.test.beta")
        store.removePersistentDomain(forName: "com.lunbrowser.lun.test.beta")
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("beta-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        GitHub.reset()
        ProxyNetwork.testProtocols = [GitHub.self]
    }

    override func tearDown() async throws {
        ProxyNetwork.testProtocols = []
        store.removePersistentDomain(forName: "com.lunbrowser.lun.test.beta")
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: - who is asked

    func testALunThatWasNeverToldAsksForNothingMore() async throws {
        XCTAssertNil(Updater.betas(store, feed: feed))
        store.set(false, forKey: Updater.betaKey)
        XCTAssertNil(Updater.betas(store, feed: feed), "or was told no")
        store.removeObject(forKey: Updater.betaKey)

        // A newer beta is out; nothing is asked that would find it.
        try release(build: 10)
        try beta(build: 20)
        let found = await look()
        XCTAssertEqual(found?.build, 10)
        XCTAssertEqual(GitHub.asked, [feed.absoluteString + ".zip"])
    }

    func testTakingBetasAsksGitHubForTheNewestReleases() {
        store.set(true, forKey: Updater.betaKey)
        XCTAssertEqual(Updater.betas(store, feed: feed)?.absoluteString,
                       "https://api.github.com/repos/petterblaasmo/lun/releases?per_page=10")
        XCTAssertNil(Updater.betas(store, feed: nil), "a test run with no feed asks nobody")
    }

    func testTheSwitchHasNoRow() {
        XCTAssertFalse(SettingsIndex.items.contains { $0.keys.contains(Updater.betaKey) })
        XCTAssertFalse(SettingsFile.keys.contains(Updater.betaKey))
    }

    // MARK: - which build is taken

    func testTheNewerOfTheTwoIsTaken() async throws {
        store.set(true, forKey: Updater.betaKey)
        try release("0.6.14", build: 10)
        try beta("0.6.15-beta.2", build: 20)
        var found = await look()
        XCTAssertEqual(found?.version, "0.6.15-beta.2")

        // The release comes: it is the newer one, and the beta is left.
        try release("0.6.15", build: 30)
        found = await look()
        XCTAssertEqual(found?.version, "0.6.15")
    }

    /// Whatever is wrong with the beta, the release is found as before.
    func testABetaThatCannotBeReadLeavesTheRelease() async throws {
        store.set(true, forKey: Updater.betaKey)
        try release(build: 10)
        let list = try XCTUnwrap(Updater.betas(store, feed: feed)?.absoluteString)
        func still(_ why: String) async {
            let found = await look()
            XCTAssertEqual(found?.build, 10, why)
        }

        await still("no list: \(GitHub.asked)")
        GitHub.answers[list] = (403, Data(#"{"message":"API rate limit exceeded"}"#.utf8))
        await still("GitHub asked too often")
        GitHub.answers[list] = (200, Data("[]".utf8))
        await still("no beta")
        try beta(build: 20)
        GitHub.answers[betaAddress] = nil
        await still("its feed is gone")
        GitHub.answers[betaAddress] = (200, Data("not a zip".utf8))
        await still("its feed is broken")
        GitHub.answers[betaAddress] = (200, try packed(json(build: 20), beta: true, as: nil))
        await still("its feed isn't signed")
        GitHub.answers[betaAddress] = (200, try packed(json(build: 20), beta: true, as: Updater.feedIdentifier(for: Updater.chip)))
        await still("its feed is signed as a release's")
        GitHub.answers[betaAddress] = (200, try packed(json(build: 20, host: "example.com"), beta: true,
                                                       as: Updater.feedIdentifier(for: Updater.chip, beta: true)))
        await still("its files are somewhere else")
        GitHub.answers[list] = (200, try listed("https://example.com/\(Updater.feedName(for: Updater.chip, beta: true)).zip"))
        await still("the list points somewhere else")
        XCTAssertFalse(GitHub.asked.contains { $0.contains("example.com") })
        // The same beta with nothing wrong is taken: each of the above was
        // the reason, not something they had in common.
        try beta(build: 20)
        let found = await look()
        XCTAssertEqual(found?.build, 20)
    }

    func testABetaIsFoundWithoutTheReleasesFeed() async throws {
        store.set(true, forKey: Updater.betaKey)
        try beta(build: 20)
        let found = await look()
        XCTAssertEqual(found?.build, 20)
    }

    func testABetaForANewerMacDoesNotHideTheRelease() throws {
        func answer(_ build: Int, needs: String) throws -> Updater.Answer {
            try XCTUnwrap(Updater.answer(json(build: build, needs: needs), beside: feed))
        }
        let release = try answer(10, needs: "14.0"), beta = try answer(20, needs: "99")
        XCTAssertEqual(Updater.newer(release, beta)?.release.build, 10)
        XCTAssertEqual(Updater.newer(beta, release)?.release.build, 10)
        XCTAssertEqual(Updater.newer(release, try answer(20, needs: "14.0"))?.release.build, 20)
        XCTAssertNil(Updater.newer(nil, nil))
    }

    // MARK: - GitHub's list

    func testTheLastPublishedPreReleaseWithAFeedForThisChipIsPicked() throws {
        func entry(_ tag: String, pre: Bool = true, draft: Bool = false, published: String?, files: [String]) -> [String: Any] {
            ["tag_name": tag, "prerelease": pre, "draft": draft, "published_at": published ?? NSNull(),
             "assets": files.map { ["name": $0, "browser_download_url": "https://github.com/\(tag)/\($0)"] }]
        }
        let both = ["appcast-beta.json", "appcast-beta.json.zip", "appcast-beta-intel.json.zip"]
        let list = try JSONSerialization.data(withJSONObject: [
            entry("draft", draft: true, published: nil, files: both),
            entry("release", pre: false, published: "2027-01-09T10:00:00Z", files: both),
            entry("bare", published: "2027-01-08T10:00:00Z", files: ["Lun-Beta.dmg", "appcast.json.zip"]),
            entry("silicon", published: "2027-01-07T10:00:00Z", files: ["appcast-beta.json.zip"]),
            // GitHub sorts by the commit's date, not by when it came out.
            entry("older", published: "2027-01-05T10:00:00Z", files: both),
            entry("both", published: "2027-01-06T10:00:00Z", files: both),
        ])
        XCTAssertEqual(Updater.betaFeed(in: list, for: "arm64"), "https://github.com/silicon/appcast-beta.json.zip")
        XCTAssertEqual(Updater.betaFeed(in: list, for: "x86_64"), "https://github.com/both/appcast-beta-intel.json.zip")
        XCTAssertNil(Updater.betaFeed(in: Data("<html>".utf8)))
        XCTAssertNil(Updater.betaFeed(in: Data(#"{"message":"Not Found"}"#.utf8)))
    }

    // MARK: - whose feed it is

    /// A feed passes for itself alone: not a beta's for the release's, nor
    /// the other way round, nor one chip's for the other's.
    func testEachFeedIsTakenOnlyAsItself() throws {
        let kinds = [("arm64", false), ("arm64", true), ("x86_64", false), ("x86_64", true)]
        XCTAssertEqual(Set(kinds.map { Updater.feedName(for: $0.0, beta: $0.1) }).count, 4)
        XCTAssertEqual(Set(kinds.map { Updater.feedIdentifier(for: $0.0, beta: $0.1) }).count, 4)
        let chip = Updater.chip
        for beta in [false, true] {
            for (other, otherBeta) in kinds {
                // Under the name looked for, so that only the signature tells.
                let zip = try packed(json(build: 20), beta: beta, as: Updater.feedIdentifier(for: other, beta: otherBeta))
                let taken = Updater.opened(zip, beta: beta, signed: Self.named)
                XCTAssertEqual(taken != nil, chip == other && beta == otherBeta, "\(other) \(otherBeta) as \(chip) \(beta)")
            }
        }
    }

    func testAFeedSignedByNobodyIsNoFeed() throws {
        for beta in [false, true] {
            let zip = try packed(json(build: 20), beta: beta, as: Updater.feedIdentifier(for: Updater.chip, beta: beta))
            XCTAssertNotNil(Updater.opened(zip, beta: beta, signed: Self.named))
            XCTAssertNil(Updater.opened(zip, beta: beta))
        }
    }

    // MARK: - what's new

    /// A beta has no entry of its own, so it opens nothing and notes nothing:
    /// the release it leads to opens the changelog as after any other update.
    func testABetaDoesNotUseUpWhatsNew() throws {
        let release = try XCTUnwrap(WhatsNew.releases.first { $0.says }).version
        for welcoming in [true, false] {
            XCTAssertFalse(WhatsNew.due(welcoming: welcoming, version: release + "-beta.2", store: store, testing: false))
            XCTAssertNil(store.string(forKey: WhatsNew.seenKey))
        }
        XCTAssertTrue(WhatsNew.due(welcoming: false, version: release, store: store, testing: false))
    }

    // MARK: - making them

    /// What the feeds name, as the updater looks, held to their identifier.
    private func look() async -> Updater.Release? {
        await Updater.look(at: feed, betas: Updater.betas(store, feed: feed)) { packed, beta in
            Updater.opened(packed, beta: beta, signed: Self.named)
        }?.release
    }

    /// Signed under this identifier, by anyone.
    nonisolated private static func named(_ identifier: String) -> SecRequirement? {
        var requirement: SecRequirement?
        SecRequirementCreateWithString("identifier \"\(identifier)\"" as CFString, [], &requirement)
        return requirement
    }

    private func release(_ version: String = "0.6.14", build: Int) throws {
        GitHub.answers[feed.absoluteString + ".zip"] = (200, try packed(
            json(version, build: build), beta: false, as: Updater.feedIdentifier(for: Updater.chip)))
    }

    private func beta(_ version: String = "0.6.15-beta.2", build: Int) throws {
        GitHub.answers["https://api.github.com/repos/petterblaasmo/lun/releases?per_page=10"] = (200, try listed(betaAddress))
        GitHub.answers[betaAddress] = (200, try packed(
            json(version, build: build), beta: true, as: Updater.feedIdentifier(for: Updater.chip, beta: true)))
    }

    private func listed(_ address: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: [[
            "tag_name": "v0.6.15-beta.2", "prerelease": true, "draft": false, "published_at": "2027-01-06T10:00:00Z",
            "assets": [["name": (address as NSString).lastPathComponent, "browser_download_url": address]],
        ]])
    }

    private func json(_ version: String = "0.6.15-beta.2", build: Int, host: String = "github.com", needs: String = "14.0") -> Data {
        Data("""
        {"version": "\(version)", "build": \(build), "arch": "\(Updater.chip)", "minimumSystemVersion": "\(needs)",
         "url": "https://\(host)/Lun.zip", "dmg": "https://\(host)/Lun.dmg", "sha256": "00", "dmgSha256": "00"}
        """.utf8)
    }

    /// As build.sh packs one: the file, signed under IDENTIFIER (or not at
    /// all), in a ZIP that carries the signature along.
    private func packed(_ json: Data, beta: Bool, as identifier: String?) throws -> Data {
        let place = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appendingPathComponent(Updater.feedName(for: Updater.chip, beta: beta)), zip = place.appendingPathComponent("feed.zip")
        try json.write(to: file)
        if let identifier { try run("/usr/bin/codesign", "--force", "--sign", "-", "--identifier", identifier, file.path) }
        try run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", file.path, zip.path)
        return try Data(contentsOf: zip)
    }

    private func run(_ tool: String, _ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, tool)
    }
}

/// GitHub, as far as the updater sees it: an answer for each address, 404 for
/// the rest, and every address asked for.
private final class GitHub: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _answers: [String: (Int, Data)] = [:]
    nonisolated(unsafe) private static var _asked: [String] = []

    static var answers: [String: (Int, Data)] {
        get { lock.withLock { _answers } }
        set { lock.withLock { _answers = newValue } }
    }
    static var asked: [String] { lock.withLock { _asked } }
    static func reset() { lock.withLock { _answers = [:]; _asked = [] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let address = request.url!.absoluteString
        Self.lock.withLock { Self._asked.append(address) }
        let (status, body) = Self.answers[address] ?? (404, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
