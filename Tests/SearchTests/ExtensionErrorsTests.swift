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

    /// The same for one it can't read: on an Intel Mac with macOS 26.7 its
    /// error ended the app too.
    @MainActor
    func testAManifestThatCantBeReadSaysSo() async throws {
        func why(_ manifest: String?) async throws -> String {
            let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let manifest { try Data(manifest.utf8).write(to: folder.appendingPathComponent("manifest.json")) }
            do { return "read: \(try await WKWebExtension.read(folder).displayName ?? "no name")" }
            catch { return Extensions.reason(error) }
        }
        let whole = try await why(#"{"manifest_version": 3, "name": "Whole", "version": "1"}"#)
        XCTAssertEqual(whole, "read: Whole")
        let none = try await why(nil)
        XCTAssertEqual(none, "It has no manifest.json that can be read.")
        let half = try await why(#"{"manifest_version": 3,"#)
        XCTAssertTrue(half.hasPrefix("Its manifest.json isn't valid JSON. "), half)
        XCTAssertTrue(half.contains("line 1"), half)
        let list = try await why("[1, 2]")
        XCTAssertEqual(list, "Its manifest.json isn't a JSON object.")
    }

    func testAnyOtherErrorSaysWhatItSaid() {
        XCTAssertEqual(Extensions.text(of: Crx.Refused.notAnID), Crx.Refused.notAnID.localizedDescription)
        let under = NSError(domain: "b", code: 2, userInfo: [NSLocalizedDescriptionKey: "No comma."])
        let error = NSError(domain: "a", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unreadable.", NSUnderlyingErrorKey: under])
        XCTAssertEqual(Extensions.text(of: error), "Unreadable.")
        XCTAssertEqual(Extensions.reason(error), "Unreadable. No comma.")
    }

    /// An extension in a loop has WebKit note errors by the hundred
    /// thousand (#1785): only the latest are looked at.
    func testAFailedStartIsLookedForAmongTheLatestOnly() {
        func error(_ code: Int, _ domain: String = WKWebExtensionContext.errorDomain) -> NSError { NSError(domain: domain, code: code) }
        let failed = error(WKWebExtensionContext.Error.backgroundContentFailedToLoad.rawValue)
        XCTAssertFalse(Extensions.startFailed(in: nil))
        XCTAssertFalse(Extensions.startFailed(in: NSArray()))
        XCTAssertFalse(Extensions.startFailed(in: [error(7), "not an error", error(failed.code, "elsewhere")] as NSArray))
        XCTAssertTrue(Extensions.startFailed(in: [failed, error(7), NSNull()] as NSArray))
        let flood = NSMutableArray(array: [failed])
        for _ in 0..<200_000 { flood.add(error(7)) }
        XCTAssertFalse(Extensions.startFailed(in: flood), "Too far back to be looked at")
        flood.add(failed)
        flood.add(error(7))
        XCTAssertTrue(Extensions.startFailed(in: flood))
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
