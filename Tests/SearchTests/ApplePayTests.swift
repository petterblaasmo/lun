import WebKit
import XCTest
@testable import Search

/// Apple Pay is on in web pages only in a copy signed for it (#1603). No
/// payment is started here: a page is only asked what it can see.
@MainActor
final class ApplePayTests: XCTestCase {
    private let key = "com.apple.developer.web-payments"

    /// Web.configuration reads the settings, the spaces and the extensions.
    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    func testOnlyTheWebPaymentsEntitlementSetToTrueOpensIt() {
        func granted(_ signature: [String: Any]) -> Bool { ApplePay.granted { signature[$0] } }
        XCTAssertTrue(granted([key: true]))
        XCTAssertFalse(granted([:]))
        XCTAssertFalse(granted([key: false]))
        XCTAssertFalse(granted([key: "true"]))
        XCTAssertFalse(granted(["com.apple.developer.web-browser.public-key-credential": true]))
        XCTAssertFalse(granted(["com.apple.developer.in-app-payments": ["merchant.com.example.shop"]]),
                       "an app's own shop, not other people's websites")
    }

    /// The process running the tests isn't signed for it, as no copy of Lun is.
    func testThisCopyIsNotSignedForItAndItsPagesAreLeftAlone() {
        XCTAssertFalse(ApplePay.entitled)
        XCTAssertFalse(ApplePay.isOn(Web.configuration()))
        XCTAssertFalse(ApplePay.isOn(Web.configuration(shy: true)))
    }

    func testAHeadlessPageNeverHasIt() {
        let configuration = Web.configuration(applePay: true)
        XCTAssertTrue(ApplePay.isOn(configuration), "WebKit's switch is gone or renamed")
        ApplePay.withhold(from: configuration)
        XCTAssertFalse(ApplePay.isOn(configuration))
    }

    /// Without the entitlement a page sees exactly what a plain web view
    /// shows it; with a stand-in for it, Safari's ApplePaySession.
    func testAPageSeesApplePayOnlyWithTheEntitlement() async throws {
        let plain = try await seen(by: WKWebViewConfiguration())
        let without = try await seen(by: Web.configuration(shy: true, applePay: false))
        let with = try await seen(by: Web.configuration(shy: true, applePay: true))
        XCTAssertEqual(without, plain)
        XCTAssertEqual(without, "undefined undefined")
        XCTAssertEqual(with, "function function")
    }

    /// An https page's own ApplePaySession and PaymentRequest, read by the
    /// page itself, not by a script of the app's.
    private func seen(by configuration: WKWebViewConfiguration) async throws -> String {
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.loadHTMLString(
            "<script>document.title = typeof window.ApplePaySession + ' ' + typeof window.PaymentRequest</script>",
            baseURL: URL(string: "https://shop.example/")
        )
        for _ in 0..<200 where (web.title ?? "").isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        return try XCTUnwrap(web.title)
    }

    // MARK: Signing

    /// The entitlement isn't documented, so no file build.sh signs with has
    /// it: macOS won't open an app signed for more than its profile grants.
    func testNoBuildIsSignedForItByDefault() throws {
        for file in ["Search.entitlements", "Search.passkeys.entitlements", "Search.icloud.entitlements"] {
            XCTAssertNil(try plist(root.appendingPathComponent(file))[key], file)
        }
    }

    /// build.sh's own lines, run against stand-ins for the profile.
    func testABuildIsSignedForItOnlyWhenTheProfileCarriesIt() throws {
        XCTAssertEqual(try signed(profile: ["Entitlements": [key: true]])[key] as? Bool, true)
        XCTAssertNil(try signed(profile: ["Entitlements": [key: false]])[key])
        XCTAssertNil(try signed(profile: ["Entitlements": ["com.apple.developer.web-browser.public-key-credential": true]])[key])
        XCTAssertNil(try signed(profile: [:])[key])
    }

    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func plist(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    }

    /// What the app would be signed with, given that profile.
    private func signed(profile: [String: Any]) throws -> [String: Any] {
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        let start = try XCTUnwrap(build.range(of: "  # Apple Pay on websites"))
        let end = try XCTUnwrap(build.range(of: "\n  fi\n", range: start.lowerBound..<build.endIndex))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lun-applepay-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("build"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let signing = folder.appendingPathComponent("build/Search.signing.entitlements")
        try FileManager.default.copyItem(at: root.appendingPathComponent("Search.passkeys.entitlements"), to: signing)
        let stand = folder.appendingPathComponent("profile.plist")
        try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0).write(to: stand)

        let bash = Process()
        bash.executableURL = URL(fileURLWithPath: "/bin/bash")
        bash.arguments = ["-euo", "pipefail", "-c", String(build[start.lowerBound..<end.upperBound])]
        bash.currentDirectoryURL = folder
        bash.environment = ["PROFILE_PLIST": stand.path, "PATH": "/usr/bin:/bin"]
        bash.standardOutput = FileHandle.nullDevice
        try bash.run()
        bash.waitUntilExit()
        XCTAssertEqual(bash.terminationStatus, 0)
        return try plist(signing)
    }
}
