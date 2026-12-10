import Foundation
import WebKit
import XCTest
@testable import Search

/// Which addresses the browser sends an extension's request to, from its
/// panel framed in a website as from its own pages (ExtensionFetch.granted):
/// those the extension has been granted, and no other.
@available(macOS 15.4, *)
@MainActor
final class ExtensionFetchGrantTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func context(hosts: [String], optional: [String] = []) async throws -> WKWebExtensionContext {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("fetch-grants-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let manifest: [String: Any] = ["manifest_version": 3, "name": "Fetch grants", "version": "1",
                                       "host_permissions": hosts, "optional_host_permissions": optional]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        return WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
    }

    private func granted(_ address: String, _ context: WKWebExtensionContext) throws -> Bool {
        ExtensionFetch.granted(try XCTUnwrap(URL(string: address)), to: context)
    }

    func testAskingForAHostIsNotHavingIt() async throws {
        let context = try await context(hosts: ["https://api.example.com/*"])
        XCTAssertFalse(try granted("https://api.example.com/account", context))
    }

    func testOnlyTheHostsGranted() async throws {
        let context = try await context(hosts: ["https://api.example.com/*"], optional: ["https://other.example/*"])
        context.setPermissionStatus(.grantedExplicitly, for: try WKWebExtension.MatchPattern(string: "https://api.example.com/*"))
        XCTAssertTrue(try granted("https://api.example.com/account", context))
        for address in ["http://api.example.com/account", "https://example.com/", "https://api.example.com.evil.test/",
                        "https://other.example/", "file:///etc/hosts", "chrome-extension://abcdefghijklmnopabcdefghijklmnop/page.html"] {
            XCTAssertFalse(try granted(address, context), address)
        }
    }

    func testAHostTakenAwayIsRefused() async throws {
        let context = try await context(hosts: ["*://*.example.com/*"])
        context.setPermissionStatus(.grantedExplicitly, for: try WKWebExtension.MatchPattern(string: "*://*.example.com/*"))
        context.setPermissionStatus(.deniedExplicitly, for: try WKWebExtension.MatchPattern(string: "https://bank.example.com/*"))
        XCTAssertTrue(try granted("https://api.example.com/", context))
        XCTAssertFalse(try granted("https://bank.example.com/", context))
    }

    /// Without its cookies a request is sent whichever windows are open;
    /// with them, only once it is known whose they are.
    func testWhoseCookiesMattersOnlyToARequestWithSome() {
        let site = URL(string: "https://api.example.com/")!, local = URL(string: "http://localhost:41595/")!
        XCTAssertTrue(ExtensionFetch.maySend(site, credentials: "omit", storeKnown: false))
        XCTAssertFalse(ExtensionFetch.maySend(site, credentials: "include", storeKnown: false))
        XCTAssertFalse(ExtensionFetch.maySend(site, credentials: nil, storeKnown: false))
        XCTAssertTrue(ExtensionFetch.maySend(site, credentials: "include", storeKnown: true))
        XCTAssertTrue(ExtensionFetch.maySend(local, credentials: "include", storeKnown: false))
    }
}
