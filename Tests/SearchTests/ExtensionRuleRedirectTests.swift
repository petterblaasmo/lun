import XCTest
@testable import Search

/// A declarativeNetRequest redirect to an extension's own page (Norma's
/// block page): the target WebKit hands over, and who may go there.
final class ExtensionRuleRedirectTests: XCTestCase {
    private let base = "chrome-extension://offmcbeojiklcpoccgcjapoofafkhjje"
    private let manifest: [String: Any] = [
        "manifest_version": 3,
        "web_accessible_resources": [["resources": ["blocked.html"], "matches": ["<all_urls>"]]],
    ]

    func testEscapedFragmentAndQueryComeBackAsChromeReadsThem() {
        func target(_ path: String) -> String { ExtensionRedirectPolicy.ruleTarget(URL(string: base + path)!).absoluteString }
        XCTAssertEqual(target("/blocked.html%23instagram.com"), base + "/blocked.html#instagram.com")
        XCTAssertEqual(target("/blocked.html%3Fsite=x%23top"), base + "/blocked.html?site=x#top")
        XCTAssertEqual(target("/blocked.html%23a%3Fb"), base + "/blocked.html#a%3Fb")
        XCTAssertEqual(target("/blocked.html"), base + "/blocked.html")
        // Already a query or fragment: left alone.
        XCTAssertEqual(target("/blocked.html?x=%23"), base + "/blocked.html?x=%23")
    }

    func testRuleRedirectReachesOnlyExposedFiles() {
        let blocked = ExtensionRedirectPolicy.ruleTarget(URL(string: base + "/blocked.html%23instagram.com")!)
        let https = URL(string: "https://www.instagram.com/")!
        let http = URL(string: "http://example.com/")!
        XCTAssertTrue(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: https, manifest: manifest, fromRule: true))
        XCTAssertTrue(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: http, manifest: manifest, fromRule: true))
        // A site's own return to an extension page stays HTTPS only.
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: http, manifest: manifest))
        // A file the extension doesn't expose, or a way out of its folder.
        for path in ["/options.html", "/blocked.html%2F..%2Fsecret.html", "/../blocked.html"] {
            let other = ExtensionRedirectPolicy.ruleTarget(URL(string: base + path)!)
            XCTAssertFalse(ExtensionRedirectPolicy.allows(target: other, sourceOrigin: https, manifest: manifest, fromRule: true), path)
        }
        // Exposed to https sites only: not to an http one, even by a rule.
        let httpsOnly: [String: Any] = [
            "manifest_version": 3,
            "web_accessible_resources": [["resources": ["blocked.html"], "matches": ["https://*/*"]]],
        ]
        XCTAssertTrue(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: https, manifest: httpsOnly, fromRule: true))
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: http, manifest: httpsOnly, fromRule: true))
    }

    /// The scheme of a web_accessible_resources origin is matched as
    /// written: an http pattern never lets an https site's own return in,
    /// and "*" covers both for a rule's redirect.
    func testOriginSchemesMatchAsWritten() {
        let blocked = URL(string: base + "/blocked.html")!
        let https = URL(string: "https://example.com/")!
        let http = URL(string: "http://example.com/")!
        func exposed(_ match: String) -> [String: Any] {
            ["manifest_version": 3, "web_accessible_resources": [["resources": ["blocked.html"], "matches": [match]]]]
        }
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: https, manifest: exposed("http://example.com/*")))
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: https, manifest: exposed("http://example.com/*"), fromRule: true))
        XCTAssertTrue(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: http, manifest: exposed("http://example.com/*"), fromRule: true))
        XCTAssertTrue(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: http, manifest: exposed("*://example.com/*"), fromRule: true))
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: http, manifest: exposed("*://example.com/*")))
        // Never a file: or other scheme as the site.
        for odd in ["file:///etc/", "data:text/html,x", "javascript:x"] {
            XCTAssertFalse(ExtensionRedirectPolicy.allows(target: blocked, sourceOrigin: URL(string: odd)!, manifest: exposed("<all_urls>"), fromRule: true), odd)
        }
        // Only an extension page is a target.
        for odd in ["javascript:alert(1)", "data:text/html,x", "file:///etc/hosts", "https://example.com/blocked.html"] {
            XCTAssertFalse(ExtensionRedirectPolicy.allows(target: URL(string: odd)!, sourceOrigin: https, manifest: exposed("<all_urls>"), fromRule: true), odd)
        }
    }

    /// A file exposed with a dynamic URL (uBlock Origin Lite's
    /// strictblock.html): a site's own return never reaches it, the
    /// extension's own rule does, as in Chrome (#709).
    func testDynamicURLFilesOnlyByARule() {
        let page = URL(string: base + "/strictblock.html")!
        let https = URL(string: "https://example.com/")!
        let dynamic: [String: Any] = [
            "manifest_version": 3,
            "web_accessible_resources": [["resources": ["/strictblock.html"], "matches": ["<all_urls>"], "use_dynamic_url": true]],
        ]
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: page, sourceOrigin: https, manifest: dynamic))
        XCTAssertTrue(ExtensionRedirectPolicy.allows(target: page, sourceOrigin: https, manifest: dynamic, fromRule: true))
        // Still only the file it names, and never an odd value.
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: URL(string: base + "/options.html")!, sourceOrigin: https, manifest: dynamic, fromRule: true))
        let odd: [String: Any] = [
            "manifest_version": 3,
            "web_accessible_resources": [["resources": ["/strictblock.html"], "matches": ["<all_urls>"], "use_dynamic_url": "yes"]],
        ]
        XCTAssertFalse(ExtensionRedirectPolicy.allows(target: page, sourceOrigin: https, manifest: odd, fromRule: true))
    }
}

/// Request rules WebKit would carry out beyond the sites they name
/// (ExtensionShims.misreadByWebKit, #709).
@available(macOS 15.4, *)
final class ExtensionMisreadRulesTests: XCTestCase {
    private func rule(_ type: String, _ condition: [String: Any]) -> [String: Any] {
        ["id": 1, "action": ["type": type], "condition": condition]
    }

    func testPatternBesideSitesIsMisreadOnlyForRedirectsAndHeaders() {
        let strict: [String: Any] = ["regexFilter": "^https?://.*", "requestDomains": ["bad.example"], "resourceTypes": ["main_frame"]]
        XCTAssertTrue(ExtensionShims.misreadByWebKit(rule("redirect", strict)))
        XCTAssertTrue(ExtensionShims.misreadByWebKit(rule("modifyHeaders", strict)))
        // Blocks and allows: left as WebKit reads them, as before.
        XCTAssertFalse(ExtensionShims.misreadByWebKit(rule("block", strict)))
        XCTAssertFalse(ExtensionShims.misreadByWebKit(rule("allow", strict)))
        // Norma's shape (sites, no pattern) and a precise pattern: kept.
        XCTAssertFalse(ExtensionShims.misreadByWebKit(rule("redirect", ["requestDomains": ["instagram.com"], "resourceTypes": ["main_frame"]])))
        XCTAssertFalse(ExtensionShims.misreadByWebKit(rule("redirect", ["regexFilter": "^https?://bad\\.example/", "resourceTypes": ["main_frame"]])))
        XCTAssertFalse(ExtensionShims.misreadByWebKit(rule("redirect", ["urlFilter": "||bad.example^", "requestDomains": ["bad.example"]])))
        XCTAssertFalse(ExtensionShims.misreadByWebKit(["id": 2]))
    }

    /// uBlock Origin Lite's block of a site's own bundles when it answers
    /// with an anti-adblock header: WebKit drops the header and took every
    /// `.bundle.js`, GitLab's included.
    func testRuleOnResponseHeadersIsMisreadWhateverItDoes() {
        let bundles: [String: Any] = [
            "urlFilter": ".bundle.js|", "domainType": "firstParty", "resourceTypes": ["script"],
            "responseHeaders": [["header": "x-aabc-fp-host", "values": ["*.*.*"]]],
        ]
        XCTAssertTrue(ExtensionShims.misreadByWebKit(rule("block", bundles)))
        XCTAssertTrue(ExtensionShims.misreadByWebKit(rule("allow", ["urlFilter": "||a.example^", "excludedResponseHeaders": [["header": "x-a"]]])))
        XCTAssertFalse(ExtensionShims.misreadByWebKit(rule("block", ["urlFilter": ".bundle.js|", "domainType": "firstParty"])))
    }

    func testRulesetsLoseOnlyMisreadRules() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("search-misread-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rules: [[String: Any]] = [
            ["id": 1, "action": ["type": "redirect", "redirect": ["extensionPath": "/strictblock.html"]],
             "condition": ["regexFilter": "^https?://.*", "requestDomains": ["bad.example"], "resourceTypes": ["main_frame"]]],
            ["id": 2, "action": ["type": "block"], "condition": ["urlFilter": "||ads.example^"]],
        ]
        let clean: [[String: Any]] = [["id": 3, "action": ["type": "block"], "condition": ["urlFilter": "/ad.js"]]]
        try JSONSerialization.data(withJSONObject: rules).write(to: folder.appendingPathComponent("a.json"))
        let untouched = try JSONSerialization.data(withJSONObject: clean)
        try untouched.write(to: folder.appendingPathComponent("b.json"))
        let manifest: [String: Any] = ["declarative_net_request": ["rule_resources": [
            ["id": "a", "enabled": true, "path": "a.json"], ["id": "b", "enabled": true, "path": "/b.json"],
            ["id": "c", "enabled": true, "path": "../outside.json"],
        ]]]
        ExtensionShims.dropMisreadRules(manifest, in: folder)
        let a = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("a.json"))) as? [[String: Any]])
        XCTAssertEqual(a.compactMap { $0["id"] as? Int }, [2])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("b.json")), untouched)
        // Again: nothing more to take out.
        ExtensionShims.dropMisreadRules(manifest, in: folder)
        let again = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("a.json"))) as? [[String: Any]])
        XCTAssertEqual(again.count, 1)
    }

    func testRulesetWithOnlyHeaderRulesIsRead() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("search-misread-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rules: [[String: Any]] = [
            ["id": 1, "action": ["type": "block"], "condition": [
                "urlFilter": ".bundle.js|", "responseHeaders": [["header": "x-aabc-fp-host", "values": ["*.*.*"]]],
            ]],
            ["id": 2, "action": ["type": "block"], "condition": ["urlFilter": "||ads.example^"]],
        ]
        try JSONSerialization.data(withJSONObject: rules).write(to: folder.appendingPathComponent("a.json"))
        let manifest: [String: Any] = ["declarative_net_request": ["rule_resources": [["id": "a", "enabled": true, "path": "a.json"]]]]
        ExtensionShims.dropMisreadRules(manifest, in: folder)
        let a = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("a.json"))) as? [[String: Any]])
        XCTAssertEqual(a.compactMap { $0["id"] as? Int }, [2])
    }
}

/// A rule whose filter ends in a separator gets a twin that ends the
/// address there (ExtensionShims.closingTwins): WebKit's `^` wants a
/// character, Chrome's is also the end of the address.
@available(macOS 15.4, *)
final class ExtensionClosingSeparatorTests: XCTestCase {
    /// uBlock Origin Lite 2026.1127.1828, ublock-filters, as it ships.
    private let apstag: [String: Any] = [
        "action": ["redirect": ["extensionPath": "/web_accessible_resources/amazon_apstag.js"], "type": "redirect"],
        "condition": ["excludedInitiatorDomains": ["republicbharat.com", "thelallantop.com"],
                      "urlFilter": "||amazon-adsystem.com/*apstag.js^"],
        "id": 4188, "priority": 16,
    ]

    private func filter(_ rule: [String: Any]) -> String? { (rule["condition"] as? [String: Any])?["urlFilter"] as? String }

    func testASeparatorEndsAnAddressOnlyAfterMoreThanAHost() {
        XCTAssertTrue(ExtensionShims.endsAtSeparator("||amazon-adsystem.com/*apstag.js^"))
        XCTAssertTrue(ExtensionShims.endsAtSeparator("https://example.com/ad^"))
        XCTAssertTrue(ExtensionShims.endsAtSeparator("/fbevents.js^"))
        // No host named: the word can be the last of an address.
        XCTAssertTrue(ExtensionShims.endsAtSeparator("adframe^"))
        XCTAssertFalse(ExtensionShims.endsAtSeparator("||example.com^"))
        XCTAssertFalse(ExtensionShims.endsAtSeparator("https://ads.example.co.uk^"))
        XCTAssertFalse(ExtensionShims.endsAtSeparator("||example.com/ad|"))
        XCTAssertFalse(ExtensionShims.endsAtSeparator("||example.com/ad"))
    }

    func testEachSuchRuleGetsOneTwinWhateverItDoes() throws {
        let rules: [[String: Any]] = [
            ["id": 1, "priority": 10, "action": ["type": "block"], "condition": ["requestDomains": ["amazon-adsystem.com"]]],
            apstag,
            ["id": 7, "priority": 30, "action": ["type": "allow"],
             "condition": ["urlFilter": "||amazon-adsystem.com/aax2/apstag.js^", "initiatorDomains": ["index.hr"], "resourceTypes": ["script"]]],
            ["id": 9, "action": ["type": "block"], "condition": ["urlFilter": "||ads.example^"]],
            ["id": 12, "action": ["type": "block"], "condition": ["regexFilter": "/ads/.*\\.js^"]],
        ]
        let twins = ExtensionShims.closingTwins(of: rules)
        XCTAssertEqual(twins.compactMap(filter), ["||amazon-adsystem.com/*apstag.js|", "||amazon-adsystem.com/aax2/apstag.js|"])
        XCTAssertEqual(twins.compactMap { $0["id"] as? Int }, [4189, 4190], "past the ruleset's last id")
        // The same rule in every other way.
        XCTAssertEqual(twins[0]["priority"] as? Int, 16)
        XCTAssertEqual((twins[0]["action"] as? [String: Any])?["type"] as? String, "redirect")
        XCTAssertEqual((twins[0]["condition"] as? [String: Any])?["excludedInitiatorDomains"] as? [String], ["republicbharat.com", "thelallantop.com"])
        XCTAssertEqual(twins[1]["priority"] as? Int, 30)
        XCTAssertEqual((twins[1]["condition"] as? [String: Any])?["initiatorDomains"] as? [String], ["index.hr"])
        // Prepared again: nothing more to add, and never a twin of a twin.
        XCTAssertTrue(ExtensionShims.closingTwins(of: rules + twins).isEmpty)
    }

    func testRulesetsGainTheirTwinsOnce() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("search-twins-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try JSONSerialization.data(withJSONObject: [apstag]).write(to: folder.appendingPathComponent("a.json"))
        let plain = try JSONSerialization.data(withJSONObject: [["id": 3, "action": ["type": "block"], "condition": ["urlFilter": "||ads.example^"]]])
        try plain.write(to: folder.appendingPathComponent("b.json"))
        let manifest: [String: Any] = ["declarative_net_request": ["rule_resources": [
            ["id": "a", "enabled": true, "path": "/a.json"], ["id": "b", "enabled": false, "path": "b.json"],
            ["id": "c", "enabled": true, "path": "../outside.json"],
        ]]]
        ExtensionShims.twinClosingSeparators(manifest, in: folder)
        let read = { try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("a.json"))) as? [[String: Any]]) }
        XCTAssertEqual(try read().compactMap(filter), ["||amazon-adsystem.com/*apstag.js^", "||amazon-adsystem.com/*apstag.js|"])
        XCTAssertEqual(try read().compactMap { $0["id"] as? Int }, [4188, 4189])
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("b.json")), plain, "a ruleset that needs none is left as it is")
        let once = try Data(contentsOf: folder.appendingPathComponent("a.json"))
        ExtensionShims.twinClosingSeparators(manifest, in: folder)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("a.json")), once)
    }
}
