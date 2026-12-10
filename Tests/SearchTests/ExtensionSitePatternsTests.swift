import AppKit
import WebKit
import XCTest
@testable import Search

/// "Some sites" grants as few patterns as reach the same addresses (#922, from upstream Search #2066):
/// WebKit builds a copy of an extension's content scripts for every granted
/// pattern, so Augmented Steam's hundreds of Steam paths, each granted on
/// its own, made gigabytes. Fewer patterns, never more sites.
@available(macOS 15.4, *)
@MainActor
final class ExtensionSitePatternsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: addresses

    private static let hosts = [
        "example.com", "www.example.com", "news.example.com", "deep.news.example.com", "mail.example.com",
        "notexample.com", "example.com.evil.test", "other.test", "sub.other.test", "127.0.0.1", "localhost",
        "steampowered.com", "store.steampowered.com", "help.steampowered.com", "steamcommunity.com",
        "x.steamcommunity.com", "isthereanydeal.com", "api.isthereanydeal.com",
    ]
    private static let paths = ["/", "/a", "/a/", "/a/b", "/app/123", "/app/?x", "/news/x", "/inbox/1", "/?q=1", "/sub/9/"]

    /// Every address tried: both web schemes, with and without a port.
    private static let urls: [URL] = {
        var out: [URL] = []
        for scheme in ["http", "https"] {
            for host in hosts {
                for port in ["", ":8080"] {
                    for path in paths { out.append(URL(string: "\(scheme)://\(host)\(port)\(path)")!) }
                }
            }
        }
        out.append(URL(string: "file:///tmp/example")!)
        out.append(URL(string: "ftp://example.com/a")!)
        return out
    }()

    private func reach(_ patterns: [WKWebExtension.MatchPattern]) -> [Bool] {
        Self.urls.map { url in patterns.contains { $0.matches(url) } }
    }

    private func assertSameReach(_ before: [WKWebExtension.MatchPattern], _ after: [WKWebExtension.MatchPattern],
                                 _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let was = reach(before), now = reach(after)
        for (index, url) in Self.urls.enumerated() where was[index] != now[index] {
            XCTFail("\(label): \(url) was \(was[index]) now \(now[index]) — before \(before.map(\.string)), after \(after.map(\.string))",
                    file: file, line: line)
        }
        XCTAssertLessThanOrEqual(after.count, Set(before.map(\.string)).count, label, file: file, line: line)
    }

    private func set(_ strings: [String]) -> Set<WKWebExtension.MatchPattern> {
        Set(strings.compactMap { try? WKWebExtension.MatchPattern(string: $0) })
    }

    /// What "Some sites" grants now, against what it granted before: every
    /// asked pattern narrowed to every named site, overlaps and all.
    private func someSites(_ asked: [String], _ hosts: [String]) -> (before: [WKWebExtension.MatchPattern], after: [WKWebExtension.MatchPattern]) {
        let asked = set(asked)
        let before = hosts.flatMap { SiteAccess.narrowed(asked, on: $0, subdomains: true) }
        return (before, Extensions.fewest(before))
    }

    // MARK: (a) the same addresses

    private static let cases: [(String, [String], [String])] = [
        ("every site, a site and its subdomain named", ["<all_urls>"], ["example.com", "news.example.com"]),
        ("*.example.com and www.example.com", ["https://*.example.com/*", "https://www.example.com/*", "http://example.com/*"], ["example.com"]),
        ("www named on its own", ["https://*.example.com/*", "https://www.example.com/*"], ["www.example.com", "example.com"]),
        ("paths under a site", ["*://example.com/a/*", "*://example.com/*", "*://*.example.com/news/*"], ["example.com"]),
        ("a bare host doesn't cover a wildcard's paths", ["https://example.com/*", "https://*.example.com/news/*"], ["example.com"]),
        ("addresses and one-word hosts, ports aside", ["*://*/*"], ["127.0.0.1", "localhost", "example.com"]),
        ("narrower than the site", ["https://mail.example.com/inbox/*", "https://*.news.example.com/*", "https://other.test/a/*"], ["example.com", "other.test"]),
        ("http and https kept apart", ["http://*/*", "https://example.com/*", "https://*/*"], ["example.com", "other.test"]),
        ("scheme wildcard beside a scheme", ["*://*.example.com/*", "https://www.example.com/a/*"], ["example.com"]),
        ("unrelated site named", ["https://*.example.com/*"], ["other.test", "example.com"]),
        ("overlapping hosts named twice", ["*://*/*", "*://*.news.example.com/a/*"], ["news.example.com", "deep.news.example.com", "example.com"]),
        ("steam", ["*://*.steampowered.com/*", "*://steamcommunity.com/*", "*://*.isthereanydeal.com/",
                   "*://store.steampowered.com/app/*", "*://store.steampowered.com/app/?*", "*://store.steampowered.com/sub/*",
                   "*://steamcommunity.com/id/*", "*://steamcommunity.com/profiles/*", "https://store.steampowered.com/*"],
         ["steampowered.com", "steamcommunity.com", "isthereanydeal.com"]),
    ]

    func testSomeSitesReachesExactlyWhatItDidBefore() {
        for (label, asked, hosts) in Self.cases {
            let (before, after) = someSites(asked, hosts)
            assertSameReach(before, after, label)
            // And one site at a time, without subdomains (a click).
            for host in hosts {
                let one = SiteAccess.narrowed(set(asked), on: host, subdomains: false)
                assertSameReach(one, SiteAccess.patterns(set(asked), on: host, subdomains: false), "\(label), click on \(host)")
            }
        }
    }

    /// Random sets from a vocabulary that mixes schemes, wildcards, nested
    /// hosts and paths: never one address gained or lost.
    func testFewestNeverChangesWhatIsReached() {
        let vocabulary = [
            "<all_urls>", "*://*/*", "https://*/*", "http://*/*", "*://*.example.com/*", "https://*.example.com/*",
            "https://example.com/*", "http://example.com/*", "https://www.example.com/*", "https://example.com/a/*",
            "https://*.example.com/a/*", "https://*.news.example.com/*", "https://news.example.com/*", "https://news.example.com/news/*",
            "*://*.example.com/news/*", "https://example.com/a/b", "https://example.com/", "https://*.example.com/",
            "*://127.0.0.1/*", "*://localhost/*", "https://other.test/*", "*://*.other.test/a/*", "https://example.com/app/?*",
            "https://example.com/app/*", "https://*.com/*",
        ]
        var generator = SystemRandomNumberGenerator()
        for round in 0..<400 {
            let picked = vocabulary.filter { _ in Int.random(in: 0..<4, using: &generator) == 0 }
            let patterns = picked.compactMap { try? WKWebExtension.MatchPattern(string: $0) }
            assertSameReach(patterns, Extensions.fewest(patterns), "round \(round): \(picked)")
            let hosts = ["example.com", "news.example.com", "other.test", "127.0.0.1"].filter { _ in Bool.random(using: &generator) }
            let (before, after) = someSites(picked, hosts)
            assertSameReach(before, after, "round \(round) on \(hosts): \(picked)")
        }
    }

    func testCoversComparesHostsWithTheirWildcard() throws {
        func pattern(_ text: String) throws -> WKWebExtension.MatchPattern { try WKWebExtension.MatchPattern(string: text) }
        XCTAssertTrue(Extensions.covers(try pattern("https://*.example.com/*"), try pattern("https://news.example.com/a/*")))
        XCTAssertTrue(Extensions.covers(try pattern("https://*.example.com/*"), try pattern("https://*.news.example.com/*")))
        XCTAssertTrue(Extensions.covers(try pattern("https://example.com/*"), try pattern("https://example.com/a/*")))
        XCTAssertFalse(Extensions.covers(try pattern("https://example.com/*"), try pattern("https://*.example.com/news/*")),
                       "WebKit's own matches says yes, but it reaches news.example.com")
        XCTAssertFalse(Extensions.covers(try pattern("https://*.example.com/*"), try pattern("https://notexample.com/*")))
        XCTAssertTrue(Extensions.covers(try pattern("*://*.example.com/*"), try pattern("https://example.com/*")), "*:// is http and https")
        XCTAssertTrue(Extensions.covers(try pattern("*://*.example.com/*"), try pattern("http://news.example.com/a/*")))
        XCTAssertFalse(Extensions.covers(try pattern("https://example.com/*"), try pattern("*://example.com/*")))
        XCTAssertFalse(Extensions.covers(try pattern("*://*/*"), try pattern("file:///*")))
        XCTAssertFalse(Extensions.covers(try pattern("*://*/*"), try pattern("<all_urls>")))
        XCTAssertTrue(Extensions.covers(try pattern("<all_urls>"), try pattern("https://example.com/a/*")))
        XCTAssertTrue(Extensions.covers(try pattern("<all_urls>"), try pattern("*://*/*")))
        XCTAssertFalse(Extensions.covers(try pattern("<all_urls>"), try pattern("file:///*")))
        XCTAssertFalse(Extensions.covers(try pattern("https://example.com/a/*"), try pattern("https://example.com/*")))
        XCTAssertFalse(Extensions.covers(try pattern("https://*/*"), try pattern("<all_urls>")))
    }

    /// Every pair from an adversarial vocabulary (scheme wildcards, nested
    /// and look-alike hosts, case, addresses, globs with * in the middle,
    /// query-looking paths, files): where `covers` says yes, no address the
    /// inner pattern reaches is out of the outer one's reach.
    func testCoversNeverClaimsAnAddressItDoesntReach() {
        let hosts = ["*", "*.a.com", "a.com", "b.a.com", "*.b.a.com", "*.com", "ab.com", "a.com.b.com", "127.0.0.1", "localhost", "A.com"]
        let paths = ["/*", "/", "/a", "/a*", "/*a", "/a/*", "/a?*", "/*a*", "/a*b", "/a?b"]
        var patterns = ["<all_urls>", "file:///*", "file:///a/*"].compactMap { try? WKWebExtension.MatchPattern(string: $0) }
        for scheme in ["*", "http", "https"] {
            for host in hosts {
                for path in paths {
                    if let pattern = try? WKWebExtension.MatchPattern(string: "\(scheme)://\(host)\(path)") { patterns.append(pattern) }
                }
            }
        }
        var urls: [URL] = []
        for scheme in ["http", "https", "ftp"] {
            for host in ["a.com", "b.a.com", "c.b.a.com", "ab.com", "a.com.b.com", "com", "127.0.0.1", "localhost", "evil.test"] {
                for path in ["/", "/a", "/ab", "/a/b", "/ba", "/aab", "/a?b", "/xab", "/acb"] {
                    urls.append(URL(string: "\(scheme)://\(host)\(path)")!)
                }
            }
        }
        urls.append(URL(string: "file:///a/b")!)
        for outer in patterns {
            for inner in patterns where Extensions.covers(outer, inner) {
                for url in urls where inner.matches(url) && !outer.matches(url) {
                    XCTFail("\(outer.string) said to cover \(inner.string), but \(url) is only in the second")
                }
            }
        }
    }

    /// Every scheme WebKit has a pattern for, beside *:// and <all_urls>:
    /// never an address that only the covered pattern reaches, and nothing
    /// that <all_urls> is covered by.
    func testCoversIsSoundAcrossOtherSchemes() throws {
        var patterns = ["<all_urls>", "file:///*", "file://*/*", "ftp://*/*", "ftp://a.com/*", "ws://*/*", "wss://*/*",
                        "chrome-extension://*/*", "webkit-extension://*/*"].compactMap { try? WKWebExtension.MatchPattern(string: $0) }
        for scheme in ["*", "http", "https"] {
            for host in ["*", "a.com", "*.a.com"] {
                for path in ["/*", "/a/*"] { patterns.append(try WKWebExtension.MatchPattern(string: "\(scheme)://\(host)\(path)")) }
            }
        }
        var urls = ["file:///a/b", "file://a.com/a/b", "chrome-extension://a.com/a/b", "webkit-extension://a.com/a/b"]
        for scheme in ["http", "https", "ws", "wss", "ftp"] {
            for host in ["a.com", "b.a.com", "evil.test"] { urls += ["\(scheme)://\(host)/", "\(scheme)://\(host)/a/b"] }
        }
        var said = 0
        for outer in patterns {
            for inner in patterns where Extensions.covers(outer, inner) {
                said += 1
                for url in urls.map({ URL(string: $0)! }) where inner.matches(url) && !outer.matches(url) {
                    XCTFail("\(outer.string) said to cover \(inner.string), but \(url) is only in the second")
                }
                XCTAssertEqual(Extensions.withheld(outer), Extensions.withheld(inner), "\(outer.string) over \(inner.string)")
            }
            if !outer.matchesAllURLs { XCTAssertFalse(Extensions.covers(outer, try .init(string: "<all_urls>")), outer.string) }
        }
        XCTAssertGreaterThan(said, patterns.count, "some cover another")
    }

    /// What comes out went in, word for word: no pattern is written anew, so
    /// none is wider than what was asked for, and <all_urls> comes out only
    /// when it was asked for.
    func testFewestOnlyLeavesOut() {
        let vocabulary = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "*://a.com/*", "http://a.com/*", "https://a.com/*",
                          "https://a.com/x/*", "http://a.com/x/*", "*://a.com/x/*", "*://*.a.com/*", "file:///*"]
        for round in 0..<600 {
            let picked = vocabulary.filter { _ in Int.random(in: 0..<3) == 0 }
            let patterns = picked.compactMap { try? WKWebExtension.MatchPattern(string: $0) }
            let out = Extensions.fewest(patterns)
            XCTAssertTrue(Set(out.map(\.string)).isSubset(of: picked), "round \(round): \(picked) → \(out.map(\.string))")
            XCTAssertEqual(out.contains { $0.string == "file:///*" }, picked.contains("file:///*"), "round \(round): \(picked)")
            assertSameReach(patterns, out, "round \(round): \(picked)")
        }
    }

    func testAWildcardSchemeAndEveryWebsiteTakeInTheRest() {
        for (asked, left) in [
            (["<all_urls>", "https://*/*", "http://localhost/*"], ["<all_urls>"]),
            (["<all_urls>", "*://*/*"], ["<all_urls>"]),
            (["*://*/*", "http://*/*", "https://*/*"], ["*://*/*"]),
            (["*://a.com/*", "https://a.com/x/*", "http://b.com/*"], ["*://a.com/*", "http://b.com/*"]),
            (["http://*/*", "https://*/*", "*://a.com/*"], ["http://*/*", "https://*/*"]),
            (["http://*/*", "https://a.com/x/*", "*://a.com/*"], ["http://*/*", "*://a.com/*"]),
        ] {
            XCTAssertEqual(Set(Extensions.fewest(Array(set(asked))).map(\.string)), Set(left), "\(asked)")
        }
    }

    // MARK: in WebKit

    private func fixture(hosts: [String], content: [[String]], script: String = "content.js") async throws -> (URL, WKWebExtension) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("site-patterns-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "manifest_version": 3, "name": "Site patterns", "version": "1",
            "host_permissions": hosts,
            "content_scripts": content.map { ["matches": $0, "js": [script]] },
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        try Data("document.documentElement.dataset.injected = String(Number(document.documentElement.dataset.injected || 0) + 1);".utf8)
            .write(to: folder.appendingPathComponent(script))
        return (folder, try await WKWebExtension(resourceBaseURL: folder))
    }

    /// Augmented Steam's shape: three host permissions, and one content
    /// script per Steam page, each listing its paths in their variants.
    private static let steamHosts = ["*://*.steampowered.com/*", "*://steamcommunity.com/*", "*://*.isthereanydeal.com/"]
    private static let steamContent: [[String]] = {
        let store = ["app", "sub", "bundle", "agecheck", "wishlist", "cart", "search", "account", "points", "charts",
                     "explore", "tag", "genre", "category", "publisher", "developer", "franchise", "curator", "sale", "news"]
        let community = ["id", "profiles", "groups", "market", "app", "sharedfiles", "workshop", "tradeoffer", "stats", "games"]
        func variants(_ base: String) -> [String] { ["\(base)/*", "\(base)?*", "\(base)/", "\(base)/?*"] }
        return store.map { variants("*://store.steampowered.com/\($0)") }
            + community.map { variants("*://steamcommunity.com/\($0)") }
            + [["*://store.steampowered.com/*", "*://steamcommunity.com/*"]]
    }()

    private func granted(_ context: WKWebExtensionContext) -> [WKWebExtension.MatchPattern] {
        Array(context.grantedPermissionMatchPatterns.keys)
    }

    /// (b) The reporter's case: far fewer patterns, the same addresses.
    func testSteamLikeExtensionOnSomeSitesGrantsAFewPatterns() async throws {
        let (folder, ext) = try await fixture(hosts: Self.steamHosts, content: Self.steamContent)
        defer { try? FileManager.default.removeItem(at: folder) }
        let access = SiteAccess(mode: .some, hosts: ["steampowered.com", "steamcommunity.com", "isthereanydeal.com"])

        let old = WKWebExtensionContext(for: ext)
        for host in access.hosts {
            for pattern in SiteAccess.narrowed(ext.allRequestedMatchPatterns, on: host, subdomains: true) {
                Extensions.grant(pattern, in: old)
            }
        }
        Extensions.fence(old)
        let new = WKWebExtensionContext(for: ext)
        Extensions.grantSites(new, as: access)
        Extensions.fence(new)

        let before = granted(old), after = granted(new)
        XCTAssertGreaterThan(before.count, 100, "\(before.count)")
        XCTAssertEqual(Set(after.map(\.string)), ["*://*.steampowered.com/*", "*://steamcommunity.com/*", "*://*.isthereanydeal.com/"])
        assertSameReach(before, after, "steam-like")
        for url in Self.urls {
            XCTAssertEqual(new.hasAccess(to: url), old.hasAccess(to: url), url.absoluteString)
        }
        // As few as on "All sites".
        let all = WKWebExtensionContext(for: ext)
        Extensions.grantSites(all, as: SiteAccess())
        Extensions.fence(all)
        XCTAssertLessThanOrEqual(after.count, granted(all).count)
    }

    /// The table, through real contexts: WebKit's own access answers agree.
    func testSomeSitesContextsAnswerTheSame() async throws {
        for (label, asked, hosts) in Self.cases {
            let (folder, ext) = try await fixture(hosts: asked, content: [asked.filter { $0 != "<all_urls>" }.isEmpty ? ["<all_urls>"] : asked])
            defer { try? FileManager.default.removeItem(at: folder) }
            let old = WKWebExtensionContext(for: ext)
            for host in hosts {
                for pattern in SiteAccess.narrowed(ext.allRequestedMatchPatterns, on: host, subdomains: true) {
                    Extensions.grant(pattern, in: old)
                }
            }
            Extensions.fence(old)
            let new = WKWebExtensionContext(for: ext)
            Extensions.grantSites(new, as: SiteAccess(mode: .some, hosts: hosts))
            Extensions.fence(new)
            XCTAssertLessThanOrEqual(new.grantedPermissionMatchPatterns.count, old.grantedPermissionMatchPatterns.count, label)
            for url in Self.urls {
                XCTAssertEqual(new.hasAccess(to: url), old.hasAccess(to: url), "\(label): \(url)")
            }
        }
    }

    /// "All sites" had the same shortcut with WebKit's host comparison: a
    /// bare host's /* counted as covering a wildcard's narrower path, and
    /// the wildcard's subdomains lost it.
    func testAllSitesKeepsAWildcardsNarrowerPath() async throws {
        let asked = ["https://example.com/*", "https://*.example.com/news/*"]
        let (folder, ext) = try await fixture(hosts: asked, content: [asked])
        defer { try? FileManager.default.removeItem(at: folder) }
        let context = WKWebExtensionContext(for: ext)
        Extensions.grantSites(context)
        Extensions.fence(context)
        XCTAssertEqual(Set(granted(context).map(\.string)), Set(asked))
        XCTAssertTrue(context.hasAccess(to: URL(string: "https://news.example.com/news/1")!))
    }

    // MARK: copies

    private func load(_ web: WKWebView, _ url: URL) async throws {
        web.loadHTMLString("<html><body>fixture</body></html>", baseURL: url)
        for _ in 0..<100 {
            if !web.isLoading, (try? await web.evaluateJavaScript("document.readyState")) as? String == "complete" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(300))
    }

    /// Why it matters: WebKit runs one copy of the scripts per granted
    /// pattern that meets the page's host. Granted the old way, a Steam
    /// page ran the same content script once per overlapping pattern.
    func testFewerPatternsMeanFewerScriptCopies() async throws {
        _ = NSApplication.shared
        let content = [Self.steamContent[0] + ["*://store.steampowered.com/*"]]
        let (folder, ext) = try await fixture(hosts: Self.steamHosts, content: content)
        defer { try? FileManager.default.removeItem(at: folder) }
        let access = SiteAccess(mode: .some, hosts: ["steampowered.com", "steamcommunity.com"])

        func runs(_ grant: (WKWebExtensionContext) -> Void, _ id: String) async throws -> (Int, Int) {
            let controller = WKWebExtensionController(configuration: .nonPersistent())
            let context = WKWebExtensionContext(for: ext)
            context.uniqueIdentifier = id
            grant(context)
            Extensions.fence(context)
            context.hasAccessToPrivateData = true
            try controller.load(context)
            defer { try? controller.unload(context) }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.webExtensionController = controller
            let web = WKWebView(frame: .zero, configuration: config)
            try await load(web, URL(string: "https://store.steampowered.com/app/10/")!)
            let found = try await web.evaluateJavaScript("document.documentElement.dataset.injected || '0'") as? String ?? "0"
            return (Int(found) ?? 0, context.grantedPermissionMatchPatterns.count)
        }
        let (oldRuns, oldCount) = try await runs({ context in
            for host in access.hosts {
                for pattern in SiteAccess.narrowed(ext.allRequestedMatchPatterns, on: host, subdomains: true) {
                    Extensions.grant(pattern, in: context)
                }
            }
        }, "sitepatternsold")
        let (newRuns, newCount) = try await runs({ Extensions.grantSites($0, as: access) }, "sitepatternsnew")
        print("site patterns (#922): before \(oldCount) patterns, script ran \(oldRuns)x; after \(newCount) patterns, ran \(newRuns)x")
        XCTAssertEqual(newRuns, 1, "one copy, run once")
        XCTAssertGreaterThan(oldRuns, newRuns, "granted the old way it ran \(oldRuns) times")
    }

    // MARK: every website and *:// (#1393)

    /// The shapes real extensions ask in: hosts, then each content script's matches.
    private static let mixed: [(String, [String], [[String]])] = [
        ("1Password", ["<all_urls>"], [["<all_urls>"], ["https://*/*", "http://shop.test/*"]]),
        ("Immersive Translate", ["<all_urls>"], [["<all_urls>", "*://*/*"]]),
        ("Dark Reader", ["*://*/*"], [["<all_urls>"]]),
        ("Bitwarden", ["https://*/*", "http://*/*"], [["*://*/*", "file:///*"]]),
        ("*:// beside http://", ["*://shop.test/*"], [["http://shop.test/*"]]),
    ]

    /// All sites: the same addresses, and still no file and no extension's page.
    func testAllSitesReachesExactlyWhatWasAskedForAndStaysFenced() async throws {
        for (label, hosts, content) in Self.mixed {
            let (folder, ext) = try await fixture(hosts: hosts + ["file:///*"], content: content)
            defer { try? FileManager.default.removeItem(at: folder) }
            let apart = WKWebExtensionContext(for: ext)
            for pattern in ext.allRequestedMatchPatterns where !Extensions.withheld(pattern) {
                apart.setPermissionStatus(.grantedExplicitly, for: pattern)
            }
            Extensions.fence(apart)
            let context = WKWebExtensionContext(for: ext)
            Extensions.grantSites(context)
            Extensions.fence(context)
            XCTAssertEqual(granted(context).count, 1, "\(label): \(granted(context).map(\.string))")
            for url in Self.urls + ["http://shop.test/a", "https://shop.test/a", "\(Extensions.scheme)://\(String(repeating: "a", count: 32))/a.html"].map({ URL(string: $0)! }) {
                XCTAssertEqual(context.hasAccess(to: url), apart.hasAccess(to: url), "\(label): \(url)")
                if !["http", "https"].contains(url.scheme) { XCTAssertFalse(context.hasAccess(to: url), "\(label): \(url)") }
            }
        }
    }

    func testSomeSitesNeverHoldsEveryWebsite() {
        let asked = set(["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "*://*.a.com/*", "https://b.test/*"])
        for host in ["a.com", "news.a.com", "b.test", "localhost"] {
            for subdomains in [true, false] {
                let given = SiteAccess.patterns(asked, on: host, subdomains: subdomains)
                XCTAssertEqual(given.count, 1, "\(host): \(given.map(\.string))")
                XCTAssertFalse(given.contains { $0.matches(URL(string: "https://evil.test/")!) || Extensions.reachesEveryWebsite($0) },
                               "\(host): \(given.map(\.string))")
            }
        }
    }

    /// One run of each script per page, on All sites and on Some sites, and
    /// once more at most in a page left open when All sites is picked again,
    /// after which every script still runs where its matches say. Before,
    /// Bitwarden's ran three times on a named site, and 1Password's second
    /// was gone from http://shop.test until the next launch.
    func testEachScriptRunsOnceWhereverItMay() async throws {
        _ = NSApplication.shared
        for (index, (label, hosts, content)) in Self.mixed.enumerated() {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("site-patterns-\(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let scripts = content.enumerated().map { ["matches": $1, "js": ["s\($0).js"]] as [String: Any] }
            try JSONSerialization.data(withJSONObject: ["manifest_version": 3, "name": label, "version": "1",
                                                        "host_permissions": hosts, "content_scripts": scripts] as [String: Any])
                .write(to: folder.appendingPathComponent("manifest.json"))
            for number in content.indices {
                try Data("(() => { const d = document.documentElement.dataset; d.ran\(number) = String(+(d.ran\(number) || 0) + 1); })();".utf8)
                    .write(to: folder.appendingPathComponent("s\(number).js"))
            }
            let controller = WKWebExtensionController(configuration: .nonPersistent())
            let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
            context.uniqueIdentifier = "runsonce\(index)"
            Extensions.grantSites(context, as: SiteAccess())
            Extensions.fence(context)
            context.hasAccessToPrivateData = true
            try controller.load(context)
            defer { try? controller.unload(context) }
            let config = WKWebViewConfiguration()
            config.websiteDataStore = .nonPersistent()
            config.webExtensionController = controller
            func ran(_ web: WKWebView) async throws -> [Int] {
                var out: [Int] = []
                for number in content.indices {
                    out.append(Int(try await web.evaluateJavaScript("document.documentElement.dataset.ran\(number) || '0'") as? String ?? "0") ?? -1)
                }
                return out
            }
            func open() async throws -> WKWebView {
                let web = WKWebView(frame: .zero, configuration: config)
                try await load(web, URL(string: "http://shop.test/")!)
                return web
            }
            let once = content.map { _ in 1 }
            let all = try await ran(try await open())
            XCTAssertEqual(all, once, "\(label), all sites")
            Extensions.apply(SiteAccess(mode: .some, hosts: ["shop.test"]), to: context)
            let left = try await open()
            let some = try await ran(left)
            XCTAssertEqual(some, once, "\(label), some sites")
            Extensions.apply(SiteAccess(), to: context)
            try await Task.sleep(for: .milliseconds(300))
            let again = try await ran(left)
            for (was, now) in zip(some, again) { XCTAssertLessThanOrEqual(now - was, 1, "\(label), a page left open: \(some) → \(again)") }
            let back = try await ran(try await open())
            XCTAssertEqual(back, once, "\(label), all sites again")
        }
    }

    /// Held to a site, then given every https site by its own request, then
    /// back on All sites: every site it asked for, http ones too. Half of
    /// every website isn't every website held another way.
    func testAllSitesAgainReachesHttpWhenOnlyHttpsWasHeld() async throws {
        for hosts in [["http://*/*", "https://*/*", "*://*/*"], ["http://*/*", "https://*/*"], ["<all_urls>", "https://*/*"]] {
            let (folder, ext) = try await fixture(hosts: hosts, content: [hosts])
            defer { try? FileManager.default.removeItem(at: folder) }
            let context = WKWebExtensionContext(for: ext)
            Extensions.grantSites(context, as: SiteAccess(mode: .some, hosts: ["shop.test"]))
            Extensions.fence(context)
            Extensions.grant(try .init(string: "https://*/*"), in: context)
            Extensions.apply(SiteAccess(), to: context)
            for url in ["http://other.test/", "https://other.test/"] {
                XCTAssertTrue(context.hasAccess(to: URL(string: url)!), "\(hosts): \(url), holds \(granted(context).map(\.string))")
            }
            XCTAssertFalse(context.hasAccess(to: URL(string: "file:///tmp/x")!))
        }
    }

    /// chrome.permissions.getAll names what it named when each was granted
    /// on its own (#1393): what is held, and what `leftOut` adds.
    func testGetAllStillNamesTheSitesLeftOut() async throws {
        // As they were granted before: only patterns of the same scheme,
        // and never <all_urls>, took another in.
        func apart(_ patterns: [WKWebExtension.MatchPattern]) -> [WKWebExtension.MatchPattern] {
            func covers(_ outer: WKWebExtension.MatchPattern, _ inner: WKWebExtension.MatchPattern) -> Bool {
                !outer.matchesAllURLs && !inner.matchesAllURLs && outer.scheme == inner.scheme && Extensions.covers(outer, inner)
            }
            return patterns.filter { pattern in !patterns.contains { $0.string != pattern.string && covers($0, pattern) } }
        }
        let owner = Extensions.shared
        let vocabulary = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "*://shop.test/*", "http://shop.test/*", "https://shop.test/x/*",
                          "*://*.shop.test/*", "https://news.shop.test/*", "http://other.test/*", "*://other.test/a/*"]
        for round in 0..<60 {
            let picked = vocabulary.filter { _ in Int.random(in: 0..<3) == 0 }
            guard !picked.isEmpty else { continue }
            let (folder, ext) = try await fixture(hosts: picked, content: [picked])
            defer { try? FileManager.default.removeItem(at: folder) }
            for access in [SiteAccess(), SiteAccess(mode: .some, hosts: ["shop.test"]), SiteAccess(mode: .click)] {
                let context = WKWebExtensionContext(for: ext)
                context.uniqueIdentifier = "leftout"
                access.save("leftout")
                defer { SiteAccess().save("leftout"); owner.clickGrants["leftout"] = nil }
                Extensions.grantSites(context, as: access)
                let asked = ext.allRequestedMatchPatterns
                var before: [WKWebExtension.MatchPattern]
                switch access.mode {
                case .all: before = apart(Array(asked))
                case .some: before = apart(SiteAccess.narrowed(asked, on: "shop.test", subdomains: true))
                case .click:
                    before = apart(SiteAccess.narrowed(asked, on: "other.test", subdomains: false))
                    let given = SiteAccess.patterns(asked, on: "other.test", subdomains: false)
                    for pattern in given { Extensions.grant(pattern, in: context) }
                    owner.clickGrants["leftout"] = [UUID(): .init(host: "other.test", patterns: given.map(\.string))]
                }
                Extensions.fence(context)
                before.removeAll(where: Extensions.reachesEveryWebsite)
                let held = granted(context).filter { !Extensions.reachesEveryWebsite($0) }.map(\.string)
                let extra = owner.leftOut(context)
                XCTAssertEqual(Set(held + extra), Set(before.map(\.string)), "round \(round), \(access.mode): \(picked)")
                XCTAssertTrue(Set(held).isDisjoint(with: extra), "named once")
            }
        }
    }

    /// permissions.request after a click: yes without asking only where what
    /// it holds reaches every address already. Refused, or another scheme,
    /// host or wider path: asked, and nothing is given without a yes.
    func testRequestUnderAWildcardSchemeAsksOnlyForWhatIsntReached() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("site-request-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONSerialization.data(withJSONObject: ["manifest_version": 3, "name": "Site request", "version": "1",
                                                    "optional_host_permissions": ["*://*/*"]] as [String: Any])
            .write(to: folder.appendingPathComponent("manifest.json"))
        let ext = try await WKWebExtension(resourceBaseURL: folder)
        let browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        defer { browser.closeAll() }
        let owner = Extensions.shared
        let was = owner.answerForTests
        owner.answerForTests = false
        defer { owner.answerForTests = was }
        for (held, denied, origin, reached) in [
            ("*://a.com/*", nil, "https://a.com/*", true),
            ("*://*.a.com/*", nil, "http://b.a.com/*", true),
            ("*://a.com/*", nil, "https://a.com/x/*", true),
            ("*://a.com/*", "https://a.com/*", "https://a.com/*", false),
            ("http://a.com/*", nil, "https://a.com/*", false),
            ("*://a.com/*", nil, "https://b.a.com/*", false),
            ("*://a.com/x/*", nil, "https://a.com/*", false),
        ] as [(String, String?, String, Bool)] {
            let context = WKWebExtensionContext(for: ext)
            context.uniqueIdentifier = "siterequest"
            context.setPermissionStatus(.grantedExplicitly, for: try .init(string: held))
            if let denied { context.setPermissionStatus(.deniedExplicitly, for: try .init(string: denied)) }
            let before = owner.asked.count
            Extensions.clicked["siterequest"] = Date()
            defer { Extensions.clicked["siterequest"] = nil }
            let reply = try await ExtensionShims.answer(["api": "permissions.afterClick", "args": [[String](), [origin]]],
                                                        from: context, owner: owner) as? [String: Any]
            XCTAssertEqual(reply?["value"] as? Bool, reached, "\(held), refused \(denied ?? "nothing"), asks \(origin)")
            XCTAssertEqual(owner.asked.count > before, !reached, "\(held), refused \(denied ?? "nothing"), asks \(origin)")
            XCTAssertEqual(granted(context).map(\.string), denied == held ? [] : [held], "nothing given without a yes")
        }
    }
}
