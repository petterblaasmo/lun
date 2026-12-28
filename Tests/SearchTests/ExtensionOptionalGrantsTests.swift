import AppKit
import WebKit
import XCTest
@testable import Search

/// What an extension was given through permissions.request comes back at
/// the next load, as in Chrome (idea 1601: Trellus lost "scripting" and
/// every website at each relaunch), and nothing else does.
@available(macOS 15.4, *)
@MainActor
final class ExtensionOptionalGrantsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func folder(optional: [String] = ["scripting", "cookies"], hosts: [String] = ["*://app.example.com/*"],
                        optionalHosts: [String] = ["https://*/*", "http://*/*"]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("optional-grants-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let manifest: [String: Any] = [
            "manifest_version": 3, "name": "Optional grants", "version": "1",
            "permissions": ["storage"], "optional_permissions": optional,
            "host_permissions": hosts, "optional_host_permissions": optionalHosts,
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        return folder
    }

    private func defaults() -> UserDefaults {
        let name = "optional-grants-\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    private func context(_ ext: WKWebExtension, id: String = "optionalgrantsfixture") -> WKWebExtensionContext {
        let context = WKWebExtensionContext(for: ext)
        context.uniqueIdentifier = id
        return context
    }

    private func patterns(_ texts: String...) throws -> [WKWebExtension.MatchPattern] {
        try texts.map { try WKWebExtension.MatchPattern(string: $0) }
    }

    private func held(_ context: WKWebExtensionContext) -> Set<String> {
        Set(context.grantedPermissionMatchPatterns.keys.map(\.string))
    }

    private let all = SiteAccess()

    func testOnlyOptionalGrantsAreKeptAndComeBack() async throws {
        let ext = try await WKWebExtension(resourceBaseURL: folder())
        let store = defaults()
        let running = context(ext)
        ExtensionOptionalGrants.given(permissions: ["scripting", "storage", "tabs"],
                                      sites: try patterns("https://*/*", "*://app.example.com/*", "file:///*", "chrome-extension://*/*"),
                                      to: running, in: store)
        let kept = ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: store)
        XCTAssertEqual(kept.permissions, ["scripting"], "required and unnamed permissions aren't kept")
        XCTAssertEqual(kept.origins, ["https://*/*"], "required sites, files and extension pages aren't kept")

        let next = context(ext)
        ExtensionOptionalGrants.restore(next, access: all, in: store)
        XCTAssertEqual(next.permissionStatus(for: .scripting), .grantedExplicitly)
        XCTAssertNotEqual(next.permissionStatus(for: .cookies), .grantedExplicitly)
        // Beside the site it requires, which stays when this is given back.
        XCTAssertEqual(held(next), ["https://*/*", "*://app.example.com/*"])
        XCTAssertEqual(ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: store), kept, "loading writes nothing new")
    }

    func testWithNothingKeptItLoadsAsItAlwaysDid() async throws {
        let ext = try await WKWebExtension(resourceBaseURL: folder())
        let store = defaults()
        let now = context(ext), before = context(ext)
        ExtensionOptionalGrants.restore(now, access: all, in: store)
        Extensions.grantSites(before)
        XCTAssertEqual(held(now), held(before))
        XCTAssertNil(store.object(forKey: ExtensionOptionalGrants.key(now.uniqueIdentifier)))
    }

    func testANarrowerRunsOnKeepsSitesOut() async throws {
        let ext = try await WKWebExtension(resourceBaseURL: folder())
        let store = defaults()
        ExtensionOptionalGrants.given(permissions: ["scripting"], sites: try patterns("https://*/*"), to: context(ext), in: store)
        for access in [SiteAccess(mode: .some, hosts: ["example.org"]), SiteAccess(mode: .click)] {
            let next = context(ext)
            ExtensionOptionalGrants.restore(next, access: access, in: store)
            XCTAssertEqual(next.permissionStatus(for: .scripting), .grantedExplicitly)
            XCTAssertTrue(held(next).isEmpty, "\(access.mode): \(held(next))")
        }
    }

    /// What a click on the button gives a tab comes while "Runs on" is
    /// narrower than every site, where no site is written down.
    func testNoSiteIsWrittenDownWhileRunsOnIsNarrower() async throws {
        let ext = try await WKWebExtension(resourceBaseURL: folder())
        let store = defaults()
        let running = context(ext)
        SiteAccess(mode: .click).save(running.uniqueIdentifier, in: store)
        ExtensionOptionalGrants.given(permissions: ["cookies"], sites: try patterns("https://clicked.test/*"), to: running, in: store)
        XCTAssertEqual(ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: store), .init(permissions: ["cookies"], origins: []))
    }

    func testGivenBackIsStruckOff() async throws {
        let ext = try await WKWebExtension(resourceBaseURL: folder())
        let store = defaults()
        let running = context(ext)
        ExtensionOptionalGrants.given(permissions: ["scripting", "cookies"], sites: try patterns("https://*/*", "http://*/*"), to: running, in: store)
        ExtensionOptionalGrants.restore(running, access: all, in: store)
        ExtensionOptionalGrants.strike(running, in: store)
        XCTAssertEqual(ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: store),
                       .init(permissions: ["cookies", "scripting"], origins: ["http://*/*", "https://*/*"]), "all of it is still held")

        running.grantedPermissions = running.grantedPermissions.filter { $0.key != .cookies }
        running.grantedPermissionMatchPatterns = running.grantedPermissionMatchPatterns.filter { $0.key.string != "http://*/*" }
        ExtensionOptionalGrants.strike(running, in: store)
        XCTAssertEqual(ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: store), .init(permissions: ["scripting"], origins: ["https://*/*"]))

        running.grantedPermissions = [:]
        running.grantedPermissionMatchPatterns = [:]
        ExtensionOptionalGrants.strike(running, in: store)
        XCTAssertNil(store.object(forKey: ExtensionOptionalGrants.key(running.uniqueIdentifier)))
    }

    func testAPermissionTheManifestNoLongerNamesIsNotGranted() async throws {
        let store = defaults()
        let old = try await WKWebExtension(resourceBaseURL: folder())
        ExtensionOptionalGrants.given(permissions: ["scripting"], sites: try patterns("https://shop.test/*"), to: context(old), in: store)
        let updated = try await WKWebExtension(resourceBaseURL: folder(optional: ["cookies"], optionalHosts: ["https://other.test/*"]))
        let next = context(updated)
        ExtensionOptionalGrants.restore(next, access: all, in: store)
        XCTAssertNotEqual(next.permissionStatus(for: .scripting), .grantedExplicitly)
        XCTAssertEqual(held(next), ["*://app.example.com/*"])
        XCTAssertNil(store.object(forKey: ExtensionOptionalGrants.key(next.uniqueIdentifier)),
                     "struck off, so a later version naming it again asks again")
    }

    func testNarrowingRunsOnForgetsSitesEvenWhenNotLoaded() async throws {
        let ext = try await WKWebExtension(resourceBaseURL: folder())
        let store = defaults()
        let running = context(ext)
        ExtensionOptionalGrants.given(permissions: ["scripting"], sites: try patterns("https://*/*"), to: running, in: store)
        ExtensionOptionalGrants.forgetSites(running.uniqueIdentifier, in: store)
        XCTAssertEqual(ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: store), .init(permissions: ["scripting"], origins: []))
    }

    /// Two that overlap are two copies of its content scripts in every page
    /// they share (#1465), so only the wider is granted; the other is still
    /// among its sites (chrome.permissions.getAll).
    func testAWiderSiteGivenLaterIsGrantedInPlaceOfTheOneItCovers() async throws {
        let owner = Extensions.shared
        let ext = try await WKWebExtension(resourceBaseURL: folder(hosts: ["https://app.example.com/*"]))
        let running = context(ext, id: "optionalgrantsoverlap")
        defer { ExtensionOptionalGrants.forget(running.uniqueIdentifier, in: owner.defaults) }
        ExtensionOptionalGrants.given(permissions: [], sites: try patterns("https://*.example.com/*", "https://news.example.com/*"),
                                      to: running, in: owner.defaults)
        ExtensionOptionalGrants.restore(running, access: all, in: owner.defaults)
        XCTAssertEqual(held(running), ["https://*.example.com/*"])
        XCTAssertEqual(Set(owner.leftOut(running)), ["https://app.example.com/*", "https://news.example.com/*"])
        ExtensionOptionalGrants.strike(running, in: owner.defaults)
        XCTAssertEqual(ExtensionOptionalGrants.kept(running.uniqueIdentifier, in: owner.defaults).origins,
                       ["https://*.example.com/*", "https://news.example.com/*"], "reached through the wider one, not given back")
    }

    /// <all_urls> is held as *://*/* once it is fenced (Extensions.fence):
    /// still given then, and struck off once it is given back.
    func testEveryWebsiteIsKeptHoweverItIsHeldAndStruckOffWhenGivenBack() async throws {
        let owner = Extensions.shared
        let ext = try await WKWebExtension(resourceBaseURL: folder(optionalHosts: ["<all_urls>"]))
        let id = "optionalgrantsallurls"
        defer { ExtensionOptionalGrants.forget(id, in: owner.defaults) }
        ExtensionOptionalGrants.given(permissions: [], sites: try patterns("<all_urls>"), to: context(ext, id: id), in: owner.defaults)
        let running = context(ext, id: id)
        ExtensionOptionalGrants.restore(running, access: all, in: owner.defaults)
        Extensions.fence(running)
        XCTAssertTrue(running.hasAccess(to: URL(string: "https://anything.test/")!))
        XCTAssertFalse(running.hasAccess(to: URL(string: "file:///tmp/x")!))
        ExtensionOptionalGrants.strike(running, in: owner.defaults)
        XCTAssertEqual(ExtensionOptionalGrants.kept(id, in: owner.defaults).origins, ["<all_urls>"])

        // The shim answers only with a browser window to answer for.
        let browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        defer { browser.closeAll() }
        _ = try await ExtensionShims.answer(["api": "permissions.removeWebsites", "args": []], from: running, owner: owner)
        XCTAssertEqual(ExtensionOptionalGrants.kept(id, in: owner.defaults), .init())
        XCTAssertEqual(held(running), ["*://app.example.com/*"], "the site it requires stays")
    }

    // MARK: in Lun itself

    private func until(_ what: String, within limit: TimeInterval = 15, _ met: () -> Bool) async throws {
        let end = Date().addingTimeInterval(limit)
        while !met(), Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(met(), what)
    }

    /// The whole way: a yes to permissions.request, and the extension loaded
    /// again as a launch loads it, a context of its own each time.
    func testAYesOutlastsLoadingAgainUntilRunsOnIsNarrowed() async throws {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        let source = try folder()
        let id = Crx.unpackedID(for: URL(fileURLWithPath: Crx.realPath(of: source), isDirectory: true))
        defer { extensions.remove(id) }
        let browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        defer { browser.closeAll() }
        let answered = extensions.answerForTests
        extensions.answerForTests = true
        defer { extensions.answerForTests = answered }
        extensions.installFolder(at: source, confirm: false)
        try await until("it loads") { extensions.contexts[id] != nil }
        func again() async throws -> WKWebExtensionContext {
            let before = extensions.contexts[id]
            extensions.setEnabled(id, false)
            extensions.setEnabled(id, true)
            try await until("it loads again") { extensions.contexts[id] != nil && extensions.contexts[id] !== before }
            // WebKit tells of what loading it granted a turn later.
            try await Task.sleep(for: .milliseconds(200))
            return try XCTUnwrap(extensions.contexts[id])
        }
        let site = URL(string: "https://shop.test/")!

        let first = try XCTUnwrap(extensions.contexts[id])
        XCTAssertFalse(first.hasAccess(to: site))
        Extensions.clicked[id] = Date()
        let reply = try await ExtensionShims.answer(["api": "permissions.afterClick", "args": [["scripting"], ["https://shop.test/*"]]],
                                                    from: first, owner: extensions) as? [String: Any]
        XCTAssertEqual(reply?["value"] as? Bool, true, String(describing: reply))
        let given = ExtensionOptionalGrants.Kept(permissions: ["scripting"], origins: ["https://shop.test/*"])
        try await until("the yes is written down") { ExtensionOptionalGrants.kept(id, in: extensions.defaults) == given }

        let second = try await again()
        XCTAssertEqual(second.permissionStatus(for: .scripting), .grantedExplicitly)
        XCTAssertTrue(second.hasAccess(to: site), "\(held(second))")
        XCTAssertFalse(second.hasAccess(to: URL(string: "https://other.test/")!))
        XCTAssertEqual(ExtensionOptionalGrants.kept(id, in: extensions.defaults), given, "nothing lost, nothing added")
        // "Runs on" set to what it is takes nothing.
        extensions.setSiteAccess(id, SiteAccess())
        XCTAssertTrue(second.hasAccess(to: site), "\(held(second))")

        extensions.setSiteAccess(id, SiteAccess(mode: .click))
        XCTAssertFalse(second.hasAccess(to: site), "\(held(second))")
        // What a click gives, for as long as its tab is there.
        Extensions.grant(try WKWebExtension.MatchPattern(string: "https://clicked.test/*"), in: second)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(ExtensionOptionalGrants.kept(id, in: extensions.defaults), .init(permissions: ["scripting"], origins: []))
        extensions.setSiteAccess(id, SiteAccess())
        let third = try await again()
        XCTAssertEqual(third.permissionStatus(for: .scripting), .grantedExplicitly)
        XCTAssertEqual(held(third), ["*://app.example.com/*"], "an older yes doesn't come back with All sites")

        // Given back, as permissions.remove has WebKit do it.
        third.setPermissionStatus(.unknown, for: .scripting)
        try await until("given back, it is struck off") { extensions.defaults.object(forKey: ExtensionOptionalGrants.key(id)) == nil }
        extensions.remove(id)
        XCTAssertNil(extensions.defaults.object(forKey: ExtensionOptionalGrants.key(id)))
    }
}
