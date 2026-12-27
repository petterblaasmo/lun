import WebKit
import XCTest
@testable import Search

/// WebKit's extension errors are WKNSError proxies, not NSError instances.
/// Search reads them without Swift's Error bridging, which crashed 1.0.7 on
/// macOS 15 when 1Password's button recorded an error on its context.
@available(macOS 15.4, *)
final class ExtensionErrorsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("extension-errors-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @MainActor
    func testWebKitsOwnErrorsAreReadWithoutBridging() async throws {
        // A permission WebKit doesn't know is recorded as a warning.
        let manifest: [String: Any] = [
            "manifest_version": 3, "name": "Errors", "version": "1",
            "permissions": ["notARealPermission"],
            "background": ["service_worker": "missing.js"],
        ]
        try JSONSerialization.data(withJSONObject: manifest).write(to: root.appendingPathComponent("manifest.json"))
        let found = try await WKWebExtension(resourceBaseURL: root)
        let raw = found.value(forKey: "errors") as? NSArray
        XCTAssertGreaterThan(raw?.count ?? 0, 0, "the manifest should give WebKit something to report")
        let read = Extensions.errors(in: raw)
        XCTAssertEqual(read.count, raw?.count)
        for error in read {
            XCTAssertFalse(error.domain.isEmpty)
            XCTAssertFalse(error.text.isEmpty)
        }

        let context = WKWebExtensionContext(for: found)
        XCTAssertEqual(Extensions.errors(of: context).count, (context.value(forKey: "errors") as? NSArray)?.count)
    }

    /// WebKit refuses a second extension at one address, and a second time
    /// the same one. The error it hands back then ended the app on macOS 26.7.
    @MainActor
    func testARefusalToLoadIsSaidWithoutWebKitsError() async throws {
        try Data(#"{"manifest_version": 3, "name": "Twice", "version": "1"}"#.utf8).write(to: root.appendingPathComponent("manifest.json"))
        let found = try await WKWebExtension(resourceBaseURL: root)
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let address = try XCTUnwrap(URL(string: "webkit-extension://twice/"))
        let first = WKWebExtensionContext(for: found), second = WKWebExtensionContext(for: found)
        for context in [first, second] { context.baseURL = address }
        XCTAssertFalse(controller.letGo(first), "not loaded yet")
        try controller.take(first)
        XCTAssertTrue(first.isLoaded)
        XCTAssertThrowsError(try controller.take(second)) {
            XCTAssertEqual(Extensions.reason($0), "Another extension is loaded at the same address.")
        }
        XCTAssertThrowsError(try controller.take(first)) { XCTAssertEqual(Extensions.reason($0), "It is loaded already.") }
        XCTAssertFalse(second.isLoaded)
        XCTAssertTrue(controller.letGo(first))
        XCTAssertFalse(first.isLoaded)
        XCTAssertFalse(controller.letGo(first))
        // The address is free again.
        try controller.take(second)
        XCTAssertTrue(controller.letGo(second))
    }

    @MainActor
    func testAManifestThatCantBeReadSaysSo() async throws {
        try Data(#"{"manifest_version": 3,"#.utf8).write(to: root.appendingPathComponent("manifest.json"))
        do {
            _ = try await WKWebExtension(resourceBaseURL: root)
            XCTFail("half a manifest")
        } catch {
            XCTAssertTrue(Extensions.text(of: error).contains("manifest"), Extensions.text(of: error))
            XCTAssertTrue(Extensions.reason(error).hasPrefix(Extensions.text(of: error)))
        }
    }

    func testAnyOtherErrorSaysWhatItSaid() {
        XCTAssertEqual(Extensions.text(of: Crx.Refused.notAnID), Crx.Refused.notAnID.localizedDescription)
        let under = NSError(domain: "b", code: 2, userInfo: [NSLocalizedDescriptionKey: "No comma."])
        let error = NSError(domain: "a", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unreadable.", NSUnderlyingErrorKey: under])
        XCTAssertEqual(Extensions.text(of: error), "Unreadable.")
        XCTAssertEqual(Extensions.reason(error), "Unreadable. No comma.")
    }

    func testAnythingButAnErrorIsSkipped() {
        let error = NSError(domain: WKWebExtensionContext.errorDomain, code: WKWebExtensionContext.Error.backgroundContentFailedToLoad.rawValue, userInfo: [NSLocalizedDescriptionKey: "worker"])
        let read = Extensions.errors(in: [error, "not an error", NSNull(), 3] as NSArray)
        XCTAssertEqual(read.count, 1)
        XCTAssertEqual(read.first?.domain, WKWebExtensionContext.errorDomain)
        XCTAssertEqual(read.first?.code, WKWebExtensionContext.Error.backgroundContentFailedToLoad.rawValue)
        XCTAssertEqual(read.first?.text, "worker")
        XCTAssertTrue(Extensions.errors(in: nil).isEmpty)
    }
}
