import AppKit
import SwiftUI
import XCTest
@testable import Search

/// The address dragged out of its line (#1529): what it carries, that a
/// click on it still opens the field, and that one let go of on its own
/// line opens nothing. The system's drag needs a pointer and the Finder a
/// screen, so neither is made here.
@MainActor
final class AddressDragOutTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await super.tearDown()
    }

    private let page = "https://example.test/course?v=1#part"

    func testItCarriesTheLinkAndAWeblocNamedAfterThePage() async throws {
        let provider = try XCTUnwrap(AddressDragOut.provider(for: URL(string: page), named: "A course: part 1/2"))
        XCTAssertEqual(provider.registeredTypeIdentifiers, ["public.url", AddressDragOut.webloc])
        let link = try await link(of: provider)
        XCTAssertEqual(link?.absoluteString, page)
        let saved = try await webloc(of: provider)
        // A slash in a name is a colon on disk, and a slash in the Finder.
        XCTAssertEqual(saved.name, "A course- part 1:2.webloc")
        XCTAssertEqual(saved.url, page)
    }

    func testALongTitleIsCutToANameTheDiskTakes() {
        XCTAssertEqual(AddressDragOut.fileName(String(repeating: "a", count: 300)).count, 193)
        XCTAssertEqual(AddressDragOut.fileName(String(repeating: "長", count: 100)).utf8.count, 246)
        XCTAssertEqual(AddressDragOut.fileName("Two\nlines"), "Two lines")
    }

    func testOnlyAWebAddressAndNeverItsPassword() async throws {
        let signedIn = try XCTUnwrap(AddressDragOut.provider(for: URL(string: "https://me:made-up@example.test/a"), named: "A"))
        let link = try await link(of: signedIn)
        XCTAssertEqual(link?.absoluteString, "https://example.test/a")
        let saved = try await webloc(of: signedIn)
        XCTAssertEqual(saved.url, "https://example.test/a")
        for other in ["search://settings", "file:///tmp/a.html", "about:blank", "data:text/html,a"] {
            XCTAssertNil(AddressDragOut.provider(for: URL(string: other), named: "A"), other)
        }
        XCTAssertNil(AddressDragOut.provider(for: nil, named: "New Tab"))
    }

    func testItIsNamedAfterThePageNotTheTabsOwnName() throws {
        let tab = try XCTUnwrap(browser().active)
        tab.name = "Mine"
        XCTAssertEqual(AddressDragOut.provider(for: tab)?.suggestedName, "A course")
    }

    /// A press and a release on the address itself, where the drag starts.
    func testAClickOnTheAddressStillOpensTheField() async throws {
        let browser = try browser()
        let size = CGSize(width: 240, height: 32)
        let host = NSHostingView(rootView: AddressLine(browser: browser, height: 32, inColumn: true)
            .frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        windows.append(window)
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertFalse(browser.editingInline)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: 40, y: 16), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(50))
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(browser.editingInline, "the click is ⌘L's editing, in place")
    }

    func testLetGoOfOnItsOwnLineItOpensNothing() async throws {
        let browser = try browser()
        let own = try XCTUnwrap(browser.active?.address)
        let count = browser.tabs.count
        XCTAssertTrue(browser.take([NSItemProvider(object: own as NSURL)], unless: own.absoluteString))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(browser.tabs.count, count)
        XCTAssertTrue(browser.take([NSItemProvider(object: URL(string: "about:blank")! as NSURL)], unless: own.absoluteString))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(browser.tabs.count, count + 1, "another link is a tab, as before")
    }

    // MARK: - plumbing

    private func browser() throws -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browsers.append(browser)
        browser.welcoming = false
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: try XCTUnwrap(URL(string: page)), title: "A course")
        browser.select(tab)
        return browser
    }

    private func link(of provider: NSItemProvider) async throws -> URL? {
        try await withCheckedThrowingContinuation { done in
            _ = provider.loadObject(ofClass: URL.self) { url, error in
                if let error { done.resume(throwing: error) } else { done.resume(returning: url) }
            }
        }
    }

    /// The promised file's name and its URL key, read while its copy is there.
    private func webloc(of provider: NSItemProvider) async throws -> (name: String?, url: String?) {
        try await withCheckedThrowingContinuation { done in
            _ = provider.loadFileRepresentation(forTypeIdentifier: AddressDragOut.webloc) { file, error in
                if let error { return done.resume(throwing: error) }
                let plist = file.flatMap { try? Data(contentsOf: $0) }
                    .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
                done.resume(returning: (file?.lastPathComponent, plist?["URL"] as? String))
            }
        }
    }
}
