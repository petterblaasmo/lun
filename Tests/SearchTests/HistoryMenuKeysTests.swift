import AppKit
import ObjectiveC
import SwiftUI
import XCTest
@testable import Search

/// Show Back History and Show Forward History (#1440): the menu a hold on
/// < or > opens, from a key of your own or the address field. Opened for
/// real and used with the arrow keys, its window never ordered in: nothing
/// is on screen, and the keys are posted to this process alone.
@MainActor
final class HistoryMenuKeysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let back = "tabs.backHistory", forward = "tabs.forwardHistory"

    func testTheyAreInTheListWithNoKeyUntilYouGiveOne() throws {
        for (id, title) in [(back, "Show Back History"), (forward, "Show Forward History")] {
            let command = try XCTUnwrap(Command.named(id))
            XCTAssertEqual(command.title, title)
            XCTAssertEqual(command.section, .tabs)
            XCTAssertNil(command.defaultKey)
            XCTAssertTrue(command.found(by: "history", key: nil), "Settings › Shortcuts' search")
        }
    }

    func testWithoutHistoryThereIsNothing() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        for (id, isBack) in [(back, true), (forward, false)] {
            XCTAssertFalse(AddressCommand.menu(id).available(in: browser))
            XCTAssertNil(Rewind.opening(back: isBack, in: browser))
        }
        XCTAssertEqual(opened { Command.named(back)?.run(browser); Command.named(forward)?.run(browser) }, 0, "no menu comes up")
    }

    func testTheyOpenAtTheirButtonsAndTheKeysPick() async throws {
        _ = NSApplication.shared
        let server = try LocalPageServer(Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d"].map {
            ("/\($0)", .init(type: "text/html", body: "<!doctype html><title>Page \($0)</title>\($0)"))
        }))
        defer { server.stop() }
        let browser = Browser(record: WindowRecord())
        let hidden = (browser.prefs.hidesBack, browser.prefs.hidesForward)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            (browser.prefs.hidesBack, browser.prefs.hidesForward) = hidden
            browser.closeAll()
            window.close()
        }
        let urls = ["a", "b", "c", "d"].map { server.url("/\($0)") }
        let tab = browser.open(urls[0], foreground: true, from: nil)
        let content = try XCTUnwrap(window.contentView)
        tab.web.frame = NSRect(x: 200, y: 0, width: 600, height: 560)
        content.addSubview(tab.web)
        var helm = NSView()
        func showButtons() {
            helm.removeFromSuperview()
            helm = NSHostingView(rootView: Helm(browser: browser))
            helm.frame = NSRect(x: 60, y: 565, width: 90, height: 30)
            content.addSubview(helm)
        }
        showButtons()
        browser.window = window
        try await waitFor(urls[0], in: tab)
        for url in urls.dropFirst() {
            tab.go(to: url)
            try await waitFor(url, in: tab)
        }
        tab.back()
        try await waitFor(urls[2], in: tab)
        try await Task.sleep(for: .milliseconds(200))

        // What a hold on the button lists, and offered in the address field.
        var opening = try XCTUnwrap(Rewind.opening(back: true, in: browser))
        XCTAssertEqual(opening.menu.items.map(\.title), ["Page b", "Page a"])
        XCTAssertTrue(AddressCommand.listed("back history", in: browser).contains(.menu(back)))
        XCTAssertTrue(AddressCommand.listed("forward history", in: browser).contains(.menu(forward)))

        // Under its own button, and, with that hidden, in the page's corner.
        let under = opening.at
        XCTAssertTrue(NSRect(x: 55, y: 555, width: 40, height: 20).contains(under), "\(under)")
        let ahead = try XCTUnwrap(Rewind.opening(back: false, in: browser))
        XCTAssertEqual(ahead.menu.items.map(\.title), ["Page d"])
        XCTAssertEqual(ahead.at.x - under.x, 30, accuracy: 1, "one button along")
        browser.prefs.hidesBack = true
        showButtons()
        try await Task.sleep(for: .milliseconds(300))
        opening = try XCTUnwrap(Rewind.opening(back: true, in: browser))
        XCTAssertEqual(opening.at, NSPoint(x: 212, y: 548))
        browser.prefs.hidesBack = false
        showButtons()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(Rewind.opening(back: true, in: browser)?.at, under)
        // The column folded away, its buttons off the window's side.
        helm.frame.origin.x = -200
        opening = try XCTUnwrap(Rewind.opening(back: true, in: browser))
        XCTAssertEqual(opening.at, NSPoint(x: 212, y: 548))
        helm.frame.origin.x = 60

        // Two down and Return: two pages back. Opened by a key with ⌘ held,
        // which isn't taken for a ⌘-click on the page picked.
        let down = (String(UnicodeScalar(NSDownArrowFunctionKey)!), UInt16(125))
        let tabs = browser.tabs.count
        XCTAssertEqual(opened(keys: [down, down, ("\r", 36)]) { Command.named(back)?.run(browser) }, 1)
        try await waitFor(urls[0], in: tab)
        XCTAssertEqual(browser.tabs.count, tabs)
        XCTAssertEqual(opened(keys: [down, ("\r", 36)]) { Command.named(forward)?.run(browser) }, 1)
        try await waitFor(urls[1], in: tab)

        // Esc leaves the page as it was.
        XCTAssertEqual(opened(keys: [down, ("\u{1b}", 53)]) { Command.named(back)?.run(browser) }, 1)
        XCTAssertEqual(tab.committed, urls[1])
    }

    private func waitFor(_ url: URL, in tab: Search.Tab, file: StaticString = #filePath, line: UInt = #line) async throws {
        for _ in 0..<200 {
            if tab.committed == url, !tab.web.isLoading { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertEqual(tab.committed, url, file: file, line: line)
    }

    /// `act` as a ⌘ key would run it, then `keys` pressed in the menu it
    /// opens, one every 0.15 s. How many menus opened.
    private func opened(keys: [(String, UInt16)] = [], by act: () -> Void) -> Int {
        Self.unseen()
        var count = 0
        var menu: NSMenu?
        let begun = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                count += 1
                menu = note.object as? NSMenu
            }
        }
        defer { NotificationCenter.default.removeObserver(begun) }
        var left = keys
        let timer = Timer(timeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let open = menu else { return }
                guard !left.isEmpty else { return open.cancelTracking() }
                let (characters, code) = left.removeFirst()
                Self.key(characters, code).map { NSApp.postEvent($0, atStart: false) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        // The key that asked, the app's current event as it runs the command.
        Self.key("[", 33, .command).map { NSApp.postEvent($0, atStart: false) }
        _ = NSApp.nextEvent(matching: .keyDown, until: Date().addingTimeInterval(1), inMode: .default, dequeue: true)
        act()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        timer.invalidate()
        NSApp.discardEvents(matching: .any, before: nil)
        return count
    }

    private static func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) -> NSEvent? {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: code)
    }

    /// A menu's window, never ordered in, and the person's own pointer, at
    /// work while the tests run, passed over: a click in another app closes
    /// an open menu.
    private static func unseen() {
        guard !hidden, let cls = NSClassFromString("NSPopupMenuWindow") else { return }
        hidden = true
        let one: @convention(block) (AnyObject, AnyObject?) -> Void = { _, _ in }
        for name in ["orderWindowWithOptions:", "_doOrderWindow:", "_reallyDoOrderWindow:", "_reallyDoOrderWindowAboveOrBelow:",
                     "orderFront:", "makeKeyAndOrderFront:"] {
            class_replaceMethod(cls, NSSelectorFromString(name), imp_implementationWithBlock(one), "v@:@")
        }
        let two: @convention(block) (AnyObject, Int, Int) -> Void = { _, _, _ in }
        class_replaceMethod(cls, NSSelectorFromString("orderWindow:relativeTo:"), imp_implementationWithBlock(two), "v@:qq")
        let none: @convention(block) (AnyObject) -> Void = { _ in }
        class_replaceMethod(cls, NSSelectorFromString("orderFrontRegardless"), imp_implementationWithBlock(none), "v@:")

        let app: AnyClass = type(of: NSApp)
        let selector = #selector(NSApplication.nextEvent(matching:until:inMode:dequeue:))
        guard let method = class_getInstanceMethod(app, selector) else { return }
        typealias Next = @convention(c) (NSApplication, Selector, UInt64, NSDate?, NSString, Bool) -> NSEvent?
        let original = unsafeBitCast(method_getImplementation(method), to: Next.self)
        let ours: @convention(block) (NSApplication, UInt64, NSDate?, NSString, Bool) -> NSEvent? = { app, mask, until, mode, dequeue in
            while true {
                let event = original(app, selector, mask, until, mode, dequeue)
                let mouse: [NSEvent.EventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp]
                guard dequeue, let event, mouse.contains(event.type), event.eventNumber != 1438,
                      mode as String == RunLoop.Mode.eventTracking.rawValue
                else { return event }
            }
        }
        class_replaceMethod(app, selector, imp_implementationWithBlock(ours), method_getTypeEncoding(method))
    }

    nonisolated(unsafe) private static var hidden = false
}
