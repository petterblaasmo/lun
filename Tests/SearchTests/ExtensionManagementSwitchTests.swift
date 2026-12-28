import AppKit
import WebKit
import XCTest
@testable import Search

/// chrome.management.setEnabled from an extension manager's popup (#1218):
/// what it may turn on or off, and what Chrome refuses.
@available(macOS 15.4, *)
@MainActor
final class ExtensionManagementSwitchTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let installed = ["aaaa", "bbbb"]

    func testWithManagementItTurnsAnotherOnOrOff() throws {
        let off = try ExtensionShims.managementSwitch(["bbbb", false], granted: ["management"], installed: installed)
        XCTAssertEqual(off.id, "bbbb")
        XCTAssertFalse(off.on)
        let on = try ExtensionShims.managementSwitch(["bbbb", NSNumber(value: true)], granted: ["management"], installed: installed)
        XCTAssertTrue(on.on)
    }

    func testWithoutManagementItIsRefused() {
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["bbbb", false], granted: ["storage"], installed: installed))
    }

    func testOneNotInstalledIsNotFound() {
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["cccc", false], granted: ["management"], installed: installed)) {
            XCTAssertEqual($0.localizedDescription, "Failed to find extension with id cccc.")
        }
    }

    func testWithoutAStateItIsRefused() {
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["bbbb"], granted: ["management"], installed: installed))
        XCTAssertThrowsError(try ExtensionShims.managementSwitch(["bbbb", "no"], granted: ["management"], installed: installed))
    }

    func testItTakesAPressOfYours() {
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        XCTAssertFalse(ExtensionShims.maySwitch(popupOpen: false, used: nil, last: nil, now: now), "never on its own")
        XCTAssertTrue(ExtensionShims.maySwitch(popupOpen: false, used: ago(3), last: nil, now: now))
        XCTAssertFalse(ExtensionShims.maySwitch(popupOpen: false, used: ago(12), last: nil, now: now), "a press long gone")
        XCTAssertTrue(ExtensionShims.maySwitch(popupOpen: true, used: ago(300), last: nil, now: now), "its popup up all along")
        // A long list from one press, each right after the one before.
        XCTAssertTrue(ExtensionShims.maySwitch(popupOpen: false, used: ago(25), last: ago(0.5), now: now))
        XCTAssertFalse(ExtensionShims.maySwitch(popupOpen: false, used: ago(25), last: ago(4), now: now))
        XCTAssertFalse(ExtensionShims.maySwitch(popupOpen: false, used: ago(61), last: ago(0.5), now: now), "not for ever")
        XCTAssertFalse(ExtensionShims.maySwitch(popupOpen: false, used: nil, last: ago(0.5), now: now))
    }

    func testWhatItSwitchedIsSaidInOneLine() {
        let start = Date()
        var said = ExtensionShims.Switched(at: start).and("a", false, at: start)
        XCTAssertEqual(said.said("Manager", "Blocker"), "Manager turned off Blocker")
        said = said.and("a", true, at: start.addingTimeInterval(1))
        XCTAssertEqual(said.said("Manager", "Blocker"), "Manager turned on Blocker", "back on: one, not two")
        said = said.and("b", true, at: start.addingTimeInterval(1.1))
        XCTAssertEqual(said.said("Manager", "Notes"), "Manager turned on 2 extensions")
        said = said.and("c", false, at: start.addingTimeInterval(1.2))
        XCTAssertEqual(said.said("Manager", "Clock"), "Manager turned 2 on and 1 off")
        said = said.and("d", false, at: start.addingTimeInterval(10))
        XCTAssertEqual(said.said("Manager", "Later"), "Manager turned off Later", "a press of its own")
    }

    private func install(_ name: String, _ permissions: [String]) async throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("switch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let manifest: [String: Any] = ["manifest_version": 3, "name": name, "version": "1", "permissions": permissions]
        try JSONSerialization.data(withJSONObject: manifest).write(to: folder.appendingPathComponent("manifest.json"))
        try Data("<!doctype html><p>page</p>".utf8).write(to: folder.appendingPathComponent("page.html"))
        let id = Crx.unpackedID(for: URL(fileURLWithPath: Crx.realPath(of: folder), isDirectory: true))
        Extensions.shared.installFolder(at: folder, confirm: false)
        for _ in 0..<750 where Extensions.shared.contexts[id] == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(Extensions.shared.contexts[id], "\(name) loads")
        return id
    }

    /// In Lun itself: refused with no press, in Chrome's words; done after a
    /// real click in one of the manager's own pages, whoever of it then
    /// calls, and said in the window.
    func testAClickInOneOfItsPagesLetsItSwitchAnother() async throws {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        let manager = try await install("Manager", ["management"])
        defer { extensions.remove(manager) }
        let other = try await install("Blocker", ["storage"])
        defer { extensions.remove(other) }
        let browser = Browser(record: WindowRecord())
        Browsers.register(browser)
        defer { browser.closeAll() }
        let context = try XCTUnwrap(extensions.contexts[manager])
        func on() -> Bool? { extensions.installed.first { $0.id == other }?.enabled }
        func switching(_ on: Bool) async throws -> [String: Any]? {
            try await ExtensionShims.answer(["api": "management.setEnabled", "args": [other, on]], from: context, owner: extensions) as? [String: Any]
        }

        var reply = try await switching(false)
        XCTAssertEqual(reply?["error"] as? String, "chrome.management.setEnabled requires a user gesture.", String(describing: reply))
        XCTAssertEqual(on(), true)
        reply = try await switching(true)
        XCTAssertNil(reply?["error"], "on already: nothing to ask of anyone")

        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: try XCTUnwrap(context.webViewConfiguration))
        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 400, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(web)
        window.orderBack(nil)
        defer { window.close() }
        web.load(URLRequest(url: context.baseURL.appendingPathComponent("page.html")))
        for _ in 0..<250 where web.isLoading || web.url == nil { try await Task.sleep(for: .milliseconds(20)) }
        NSApp.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown, location: NSPoint(x: 200, y: 150), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        XCTAssertNotNil(Extensions.touched[manager], "a click in its page is a press of it")

        reply = try await switching(false)
        XCTAssertNil(reply?["error"], String(describing: reply))
        XCTAssertEqual(on(), false)
        XCTAssertEqual(extensions.browser?.announcement, "Manager turned off Blocker")

        Extensions.touched[manager] = Date().addingTimeInterval(-61)
        reply = try await switching(true)
        XCTAssertNotNil(reply?["error"], "that click is long gone")
        XCTAssertEqual(on(), false)
    }
}
