import XCTest
@testable import Search

/// The pure parts of the password vault and the updater: which host a login
/// belongs to, how an export is read, and that an unsigned feed is refused.
/// Nothing here touches the keychain: every CSV row below is one that is
/// skipped, so nothing is ever saved.
final class VaultAndUpdaterTests: XCTestCase {
    /// The run's world: run alone, without it, the updater took this for
    /// Lun itself and read its real feed (issue 98).
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testHostIsTheSiteWithoutWWW() {
        XCTAssertEqual(Vault.host(of: "https://www.example.com/login?next=/"), "example.com")
        XCTAssertEqual(Vault.host(of: "  Example.COM  "), "example.com")
        XCTAssertEqual(Vault.host(of: "http://accounts.example.com"), "accounts.example.com")
    }

    func testHostIsEmptyForAnythingButAWebsite() {
        XCTAssertEqual(Vault.host(of: "android://hash@com.vendor.app/"), "")
        XCTAssertEqual(Vault.host(of: "ftp://example.com"), "")
        XCTAssertEqual(Vault.host(of: ""), "")
    }

    private let suffixes: Set<String> = ["com", "uk", "co.uk", "github.io"]

    private func domain(_ host: String) -> String {
        Registrable.domain(of: host, isSuffix: { self.suffixes.contains($0) })
    }

    func testRegistrableDomainIsTheSiteAboveASuffix() {
        XCTAssertEqual(domain("accounts.example.com"), "example.com")
        XCTAssertEqual(domain("www.bbc.co.uk"), "bbc.co.uk")
        XCTAssertEqual(domain("bbc.co.uk"), "bbc.co.uk")
    }

    func testRegistrableDomainNeverSpansTenantsOfASuffix() {
        XCTAssertEqual(domain("alice.github.io"), "alice.github.io")
        XCTAssertNotEqual(domain("alice.github.io"), domain("bob.github.io"))
        XCTAssertEqual(domain("github.io"), "github.io")
    }

    func testRegistrableDomainLeavesAddressesWhole() {
        XCTAssertEqual(domain("192.168.1.10"), "192.168.1.10")
        XCTAssertEqual(domain("[::1]"), "[::1]")
    }

    func testRegistrableDomainWithoutASuffixListIsTheHost() {
        XCTAssertEqual(Registrable.domain(of: "accounts.example.com", isSuffix: nil), "accounts.example.com")
    }

    func testExportWithoutAPasswordColumnIsSkippedWhole() {
        let result = Vault.take(csv: "url,username\nhttps://example.com,me\nhttps://example.org,you\n")
        XCTAssertEqual(result.kept, 0)
        XCTAssertEqual(result.skipped, 2)
    }

    func testEmptyExportKeepsAndSkipsNothing() {
        let result = Vault.take(csv: "")
        XCTAssertEqual(result.kept, 0)
        XCTAssertEqual(result.skipped, 0)
    }

    func testRowsThatCannotBeKeptAreCountedAsSkipped() {
        let csv = """
        name,url,username,password,note
        no password,https://example.com,me,,
        no site,,me,secret,
        an app,android://hash@com.vendor.app/,me,secret,
        too short,https://example.com
        """
        let result = Vault.take(csv: csv)
        XCTAssertEqual(result.kept, 0)
        XCTAssertEqual(result.skipped, 4)
    }

    func testQuotedFieldsWithNewlinesAndQuotesStayOneRow() {
        // If the newline inside the quotes split the row, this would count
        // two skipped, not one.
        let csv = "url,username,password\nandroid://hash@com.vendor.app/,\"a \"\"quoted\"\"\nname\",secret\n"
        let result = Vault.take(csv: csv)
        XCTAssertEqual(result.kept, 0)
        XCTAssertEqual(result.skipped, 1)
    }

    func testWindowsLineEndingsAndBlankLinesDoNotAddRows() {
        let csv = "url,username,password\r\nandroid://x@com.app/,me,secret\r\n\r\n"
        XCTAssertEqual(Vault.take(csv: csv).skipped, 1)
    }

    private func release(minimum: String?) -> Updater.Release {
        Updater.Release(
            version: "9.9", build: 9999,
            archive: URL(string: "https://officecommun.com/search/Search.zip")!,
            dmg: URL(string: "https://officecommun.com/search/Search.dmg")!,
            sha256: nil, notes: nil, minimumSystemVersion: minimum
        )
    }

    func testACheckThatFindsNothingLeavesASwapUnderWay() {
        let next = release(minimum: nil)
        XCTAssertEqual(Updater.nothingNewer(after: .fetching(next)), .fetching(next))
        XCTAssertEqual(Updater.nothingNewer(after: .ready(next)), .ready(next))
        XCTAssertEqual(Updater.nothingNewer(after: .waiting(next)), .none)
        XCTAssertEqual(Updater.nothingNewer(after: .offered(next)), .none)
    }

    /// Looked at a moment ago, not again: past five minutes, or with the
    /// clock set back, again.
    func testALookHoldsForFiveMinutes() {
        let now = Date()
        XCTAssertTrue(Updater.due(last: nil, now: now))
        XCTAssertFalse(Updater.due(last: now, now: now))
        XCTAssertFalse(Updater.due(last: now.addingTimeInterval(-4 * 60), now: now))
        XCTAssertTrue(Updater.due(last: now.addingTimeInterval(-5 * 60), now: now))
        XCTAssertTrue(Updater.due(last: now.addingTimeInterval(-60 * 60), now: now))
        XCTAssertTrue(Updater.due(last: now.addingTimeInterval(60), now: now))
        XCTAssertLessThan(Updater.fresh, Updater.beat)
    }

    func testReleaseWithoutAMinimumRunsHere() {
        XCTAssertTrue(release(minimum: nil).runsHere)
    }

    func testReleaseNeedingANewerMacIsNotOffered() {
        XCTAssertFalse(release(minimum: "99").runsHere)
        XCTAssertFalse(release(minimum: "99.1.2").runsHere)
    }

    func testReleaseNeedingAnOlderMacRunsHere() {
        XCTAssertTrue(release(minimum: "10.15").runsHere)
        XCTAssertTrue(release(minimum: "14").runsHere)
    }

    func testAnUnreadableMinimumCountsAsZero() {
        XCTAssertTrue(release(minimum: "soon").runsHere)
    }

    /// Lun must never read Search's feed, or offer its lists.
    func testNothingIsFetchedFromSearch() {
        XCTAssertNil(Updater.feed)
        XCTAssertFalse(OptIn.offered(UserDefaults(suiteName: "com.lunbrowser.lun.test.optin-off")!))
        XCTAssertNil(SettingsIndex.item("news.updates"))
        XCTAssertNil(SettingsIndex.item("news.iphone"))
    }

    /// Each kind of Mac has a feed of its own in the release, and the Apple
    /// silicon one keeps the name and the identifier 0.1.3 and older read.
    func testEachChipReadsAFeedOfItsOwn() {
        let latest = "https://github.com/petterblaasmo/lun/releases/latest/download/"
        XCTAssertEqual(Updater.address(for: "arm64")?.absoluteString, latest + "appcast.json")
        XCTAssertEqual(Updater.address(for: "x86_64")?.absoluteString, latest + "appcast-intel.json")
        XCTAssertEqual(Updater.feedIdentifier(for: "arm64"), "com.lunbrowser.lun.appcast")
        XCTAssertEqual(Updater.feedIdentifier(for: "x86_64"), "com.lunbrowser.lun.appcast.intel")
        #if arch(x86_64)
        XCTAssertEqual(Updater.chip, "x86_64")
        #else
        XCTAssertEqual(Updater.chip, "arm64")
        #endif
    }

    /// build.sh names and signs what the updater looks for: out of step, a
    /// build would refuse its own feed and never update again.
    func testBuildScriptWritesTheFeedTheUpdaterReads() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        for chip in ["arm64", "x86_64"] {
            for beta in [false, true] {
                XCTAssertTrue(build.contains(#"FEED="\#(Updater.feedName(for: chip, beta: beta))"; FEEDID="\#(Updater.feedIdentifier(for: chip, beta: beta))""#), chip)
            }
        }
        XCTAssertTrue(build.contains(#""arch": "$ARCH""#))
    }

    func testAFeedForTheOtherChipIsRefused() {
        XCTAssertTrue(Updater.meant(["arch": "arm64"], for: "arm64"))
        XCTAssertTrue(Updater.meant(["arch": "x86_64"], for: "x86_64"))
        XCTAssertFalse(Updater.meant(["arch": "x86_64"], for: "arm64"))
        XCTAssertFalse(Updater.meant(["arch": "arm64"], for: "x86_64"))
        XCTAssertTrue(Updater.meant(["arch": Updater.chip]))
        // Feeds up to 0.1.3 don't say.
        XCTAssertTrue(Updater.meant(["version": "0.1.3"], for: "arm64"))
    }

    func testGarbageIsNotAFeed() {
        XCTAssertNil(Updater.opened(Data("not a zip".utf8)))
        XCTAssertNil(Updater.opened(Data()))
    }

    func testAnUnsignedFeedInAValidZipIsRefused() throws {
        // Zipped flat, so it unpacks to the feed's own name for this chip:
        // with a parent folder the feed would fail to be found, not to be signed.
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("feed-test-\(UUID().uuidString)", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let json = folder.appendingPathComponent(Updater.feedName(for: Updater.chip))
        try Data(#"{"version":"9.9","build":9999}"#.utf8).write(to: json)
        let zip = folder.appendingPathComponent("appcast.json.zip")

        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", json.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(ditto.terminationStatus, 0)

        XCTAssertNil(Updater.opened(try Data(contentsOf: zip)))
    }
}
