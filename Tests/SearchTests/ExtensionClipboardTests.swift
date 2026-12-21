import AppKit
import WebKit
import XCTest
@testable import Search

/// What an extension's page may copy when WebKit turns its writeText down
/// (#1358): Vimium's yy, from the frame it puts in the website.
@available(macOS 15.4, *)
@MainActor
final class ExtensionClipboardTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        Extensions.shared.pageTouched = nil
        ExtensionClipboard.board.clearContents()
    }

    override func tearDown() async throws {
        Extensions.shared.pageTouched = nil
        ExtensionClipboard.board.clearContents()
    }

    private func context(permissions: [String]) async throws -> (URL, WKWebExtensionContext) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var manifest: [String: Any] = ["manifest_version": 3, "name": "Clipboard probe", "version": "1"]
        if !permissions.isEmpty { manifest["permissions"] = permissions }
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
        context.uniqueIdentifier = "clipboard-\(UUID().uuidString)"
        for permission in context.webExtension.requestedPermissions {
            context.setPermissionStatus(.grantedExplicitly, for: permission)
        }
        return (folder, context)
    }

    private var copied: String? { ExtensionClipboard.board.string(forType: .string) }

    func testOnlyWithinSecondsOfRealInputWithoutThePermission() {
        let now = Date()
        XCTAssertFalse(ExtensionClipboard.allowed(permitted: false, lastInput: nil, now: now))
        XCTAssertTrue(ExtensionClipboard.allowed(permitted: false, lastInput: now.addingTimeInterval(-0.2), now: now))
        XCTAssertTrue(ExtensionClipboard.allowed(permitted: false, lastInput: now.addingTimeInterval(-4.9), now: now))
        XCTAssertFalse(ExtensionClipboard.allowed(permitted: false, lastInput: now.addingTimeInterval(-5), now: now))
        XCTAssertFalse(ExtensionClipboard.allowed(permitted: false, lastInput: now.addingTimeInterval(1), now: now))
        XCTAssertTrue(ExtensionClipboard.allowed(permitted: true, lastInput: nil, now: now))
    }

    /// No clipboardWrite and nothing pressed: nothing is written.
    func testNoPermissionAndNoInputWritesNothing() async throws {
        let (folder, context) = try await context(permissions: ["storage"])
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertThrowsError(try ExtensionClipboard.write("https://example.com/", for: context))
        XCTAssertNil(copied)
    }

    /// Vimium's case: no clipboardWrite, a key pressed in the page a moment ago.
    func testNoPermissionRightAfterAKeyWrites() async throws {
        let (folder, context) = try await context(permissions: ["storage"])
        defer { try? FileManager.default.removeItem(at: folder) }
        Extensions.shared.pageTouched = Date()

        try ExtensionClipboard.write("https://example.com/", for: context, owner: .shared)
        XCTAssertEqual(copied, "https://example.com/")
    }

    /// A key pressed long ago doesn't count.
    func testNoPermissionLongAfterAKeyWritesNothing() async throws {
        let (folder, context) = try await context(permissions: ["storage"])
        defer { try? FileManager.default.removeItem(at: folder) }
        Extensions.shared.pageTouched = Date().addingTimeInterval(-30)

        XCTAssertThrowsError(try ExtensionClipboard.write("https://example.com/", for: context, owner: .shared))
        XCTAssertNil(copied)
    }

    /// clipboardWrite: written with nothing pressed, as Chrome lets it.
    func testClipboardWriteWritesWithoutInput() async throws {
        let (folder, context) = try await context(permissions: ["clipboardWrite"])
        defer { try? FileManager.default.removeItem(at: folder) }

        try ExtensionClipboard.write("copied", for: context)
        XCTAssertEqual(copied, "copied")
    }

    /// Only text, and not without end.
    func testOnlyTextWithinTheLimit() async throws {
        let (folder, context) = try await context(permissions: ["clipboardWrite"])
        defer { try? FileManager.default.removeItem(at: folder) }

        XCTAssertThrowsError(try ExtensionClipboard.write(["text": "x"], for: context))
        XCTAssertThrowsError(try ExtensionClipboard.write(String(repeating: "x", count: ExtensionClipboard.limit + 1), for: context))
        XCTAssertNil(copied)
    }

    /// A website has no line to it: the fallback is only in the shim an
    /// extension's own pages carry, never in what content scripts carry
    /// into a website, and only outside content scripts' runs of it.
    func testOnlyExtensionPagesCarryTheFallback() {
        XCTAssertTrue(ExtensionShims.script.contains("\"clipboard.writeText\""))
        XCTAssertFalse(ExtensionShims.contentShim(ExtensionShims.script).contains("clipboard.writeText"))
    }
}
