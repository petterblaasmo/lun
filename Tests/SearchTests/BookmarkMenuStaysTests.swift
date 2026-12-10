import AppKit
import ObjectiveC
import XCTest
@testable import Search

/// A ⌘-click on a bookmark in a folder's menu opens it behind and leaves the
/// menu open for the next; a plain click opens it and closes the menu (#1438).
///
/// Gone through with the real menu, tracked by AppKit as a click would: its
/// windows are kept from being ordered in, so nothing is on screen, the
/// clicks are posted to this process alone, and NSEvent.mouseLocation
/// answers where they are. The person's own pointer plays no part.
@MainActor
final class BookmarkMenuStaysTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var browser: Browser!

    override func setUp() async throws {
        _ = NSApplication.shared
        browser = Browser(record: WindowRecord())
        Front.shared.set(browser)
        browser.active?.restore(url: URL(string: "about:blank#here")!, title: "Here")
    }

    override func tearDown() async throws {
        browser.closeAll()
        browser = nil
    }

    private func site(_ name: String) -> Bookmark {
        .site(name, URL(string: "https://\(name.lowercased()).example/")!)
    }

    private var hosts: [String] { browser.tabs.compactMap { $0.address?.host() } }

    func testCommandClicksOpenBehindAndTheMenuStays() throws {
        let here = browser.active?.id
        let script = MenuScript([
            .click(row: 0, command: true), .click(row: 2, command: true), .click(row: 2, command: true),
            .click(row: 1, command: false),
        ])
        script.run { BookmarkMenu.shared.popUp([self.site("One"), self.site("Two"), self.site("Three")], title: "More") }
        try XCTSkipIf(script.windows.isEmpty, "no menu can be tracked here")
        XCTAssertEqual(script.onScreen, 0, "never on the person's screen")
        XCTAssertEqual(script.openAfter, [true, true, true, false], "open after each ⌘-click, closed by the plain one")
        XCTAssertEqual(hosts.sorted(), ["one.example", "three.example", "three.example", "two.example"])
        XCTAssertEqual(browser.active?.address?.host(), "two.example", "only the plain click comes in front")
        XCTAssertNotEqual(browser.active?.id, here)
    }

    /// In a folder inside the menu too, and both menus stay.
    func testInAFolderInTheMenu() throws {
        let here = browser.active?.id
        let folder = Bookmark.folder("Reading", [site("Inside")])
        let script = MenuScript([.hover(row: 1), .click(depth: 1, row: 0, command: true), .click(depth: 1, row: 0, command: true)])
        script.run { BookmarkMenu.shared.popUp([self.site("One"), folder], title: "More") }
        try XCTSkipIf(script.windows.isEmpty, "no menu can be tracked here")
        XCTAssertEqual(script.openAfter, [true, true, true])
        XCTAssertEqual(hosts, ["inside.example", "inside.example"])
        XCTAssertEqual(browser.active?.id, here, "the page in front stays")
    }

    /// A ⌘-click on the folder itself is AppKit's, as any click on it.
    func testACommandClickOnAFolderOpensNothing() throws {
        let script = MenuScript([.hover(row: 1), .click(row: 1, command: true)])
        script.run { BookmarkMenu.shared.popUp([self.site("One"), .folder("Reading", [self.site("Inside")])], title: "More") }
        try XCTSkipIf(script.windows.isEmpty, "no menu can be tracked here")
        XCTAssertEqual(hosts, [])
    }

    /// With the pointer off the menu a ⌘-click closes it, as any click.
    func testACommandClickOutsideOpensNothing() throws {
        let script = MenuScript([.hover(row: 0), .hover(row: 40), .click(row: 40, command: true)])
        script.run { BookmarkMenu.shared.popUp([self.site("One"), self.site("Two")], title: "More") }
        try XCTSkipIf(script.windows.isEmpty, "no menu can be tracked here")
        XCTAssertEqual(script.openAfter, [true, true, false])
        XCTAssertEqual(hosts, [])
    }

    /// The arrow keys have moved off the bookmark the pointer is on: a
    /// ⌘-click then never opens the one they moved to.
    func testAfterTheArrowKeysTheClickIsTheMenus() throws {
        let script = MenuScript([.hover(row: 0), .down, .clickInPlace(row: 0, command: true)])
        script.run { BookmarkMenu.shared.popUp([self.site("One"), self.site("Two")], title: "More") }
        try XCTSkipIf(script.windows.isEmpty, "no menu can be tracked here")
        XCTAssertFalse(hosts.contains("two.example"))
    }

    func testOnlyACommandClickStays() {
        func mouse(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                             context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        XCTAssertTrue(try MenuStays.stays(mouse(.leftMouseUp, .command)))
        XCTAssertFalse(try MenuStays.stays(mouse(.leftMouseUp)))
        XCTAssertTrue(try MenuStays.stays(mouse(.leftMouseDown, .command)))
        XCTAssertFalse(try MenuStays.stays(mouse(.leftMouseDown)))
        XCTAssertFalse(try MenuStays.stays(mouse(.leftMouseUp, [.command, .control])), "asks for the bookmark's own menu")
        XCTAssertFalse(try MenuStays.stays(mouse(.rightMouseUp, .command)))
    }
}

/// Clicks in a menu while it is open, a step at a time. A row is counted
/// from the top of its menu, which must hold rows alone, no lines between.
@MainActor
private final class MenuScript {
    enum Step {
        case hover(depth: Int = 0, row: Int)
        case click(depth: Int = 0, row: Int, command: Bool)
        /// A click with no move first: the pointer was there already.
        case clickInPlace(row: Int, command: Bool)
        /// The down arrow.
        case down
    }

    /// Whether the menu was open a moment after each step.
    private(set) var openAfter: [Bool] = []
    /// The menus' windows seen, the first menu's first.
    private(set) var windows: [NSWindow] = []
    /// How many of this process's windows were on screen and to be seen.
    private(set) var onScreen = 0

    nonisolated(unsafe) private static var pointer = NSPoint(x: 300, y: 500)
    private let steps: [Step]
    private var open = false

    init(_ steps: [Step]) { self.steps = steps }

    func run(_ popUp: () -> Void) {
        Self.unseen()
        let method = class_getClassMethod(NSEvent.self, #selector(getter: NSEvent.mouseLocation))!
        let pointing: @convention(block) (AnyObject) -> NSPoint = { _ in Self.pointer }
        let real = method_setImplementation(method, imp_implementationWithBlock(pointing))
        defer { method_setImplementation(method, real) }

        // Per step: to the row, the button down, the button up, and then a
        // look. A hover is the first alone, and time for a folder to open.
        var beats: [() -> Void] = [{ self.look() }]
        for step in steps {
            switch step {
            case let .hover(depth, row):
                beats += [{ self.post(.mouseMoved, depth, row) }, { self.post(.mouseMoved, depth, row) }, {}]
            case let .click(depth, row, command):
                let flags: NSEvent.ModifierFlags = command ? .command : []
                beats += [
                    { self.post(.mouseMoved, depth, row) },
                    { self.post(.leftMouseDown, depth, row, flags) },
                    { self.post(.leftMouseUp, depth, row, flags) },
                ]
                // A plain click blinks its row and then closes the menu, which
                // takes a slow Mac longer than a step.
                if !command { beats += [{}, {}, {}, {}] }
            case let .clickInPlace(row, command):
                let flags: NSEvent.ModifierFlags = command ? .command : []
                beats += [{ self.post(.leftMouseDown, 0, row, flags) }, { self.post(.leftMouseUp, 0, row, flags) }]
            case .down:
                beats.append { self.down() }
            }
            beats.append { self.look(); self.openAfter.append(self.open) }
        }
        var next = 0
        let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard next < beats.count else {
                    self.menu?.cancelTracking()
                    return
                }
                beats[next]()
                next += 1
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        let begun = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated { self.menu = note.object as? NSMenu }
        }
        defer { NotificationCenter.default.removeObserver(begun) }
        open = true
        popUp()
        open = false
        timer.invalidate()
        // The steps after the menu closed found it closed.
        while openAfter.count < steps.count { openAfter.append(false) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        // A click the closed menu never took isn't the next menu's.
        NSApp.discardEvents(matching: .any, before: nil)
    }

    private var menu: NSMenu?

    private func look() {
        for window in NSApp.windows where Self.isMenu(window) && !windows.contains(window) { windows.append(window) }
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, 0) as? [[CFString: Any]] ?? []
        onScreen = max(onScreen, list.filter {
            $0[kCGWindowOwnerPID] as? Int == Int(getpid()) && ($0[kCGWindowAlpha] as? Double ?? 1) > 0
        }.count)
    }

    private static func isMenu(_ window: NSWindow) -> Bool {
        NSStringFromClass(type(of: window)) == "NSPopupMenuWindow" && window.frame.width > 20
    }

    private func post(_ type: NSEvent.EventType, _ depth: Int, _ row: Int, _ flags: NSEvent.ModifierFlags = []) {
        look()
        guard depth < windows.count, let menu else { return }
        let window = windows[depth]
        let held = depth == 0 ? menu : menu.items.compactMap(\.submenu).first ?? menu
        let edge: CGFloat = 5
        let height = (window.frame.height - 2 * edge) / CGFloat(held.items.count)
        let at = NSPoint(x: 30, y: window.frame.height - edge - height * (CGFloat(row) + 0.5))
        Self.pointer = NSPoint(x: window.frame.minX + at.x, y: window.frame.minY + at.y)
        guard let event = NSEvent.mouseEvent(
            with: type, location: at, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: Self.mark, clickCount: 1, pressure: 0)
        else { return }
        NSApp.postEvent(event, atStart: false)
    }

    private func down() {
        let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0,
            context: nil, characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125)
        else { return }
        NSApp.postEvent(event, atStart: false)
    }

    /// A menu's window, never ordered in: NoWindows makes the test process's
    /// windows transparent, and these aren't shown at all.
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

        // An open menu hears the pointer wherever it is, and a click in
        // another app closes it: the person's own, at work while the tests
        // run, are passed over. Under MenuStays' own hook, so put in first.
        let app: AnyClass = type(of: NSApp)
        let selector = #selector(NSApplication.nextEvent(matching:until:inMode:dequeue:))
        guard let method = class_getInstanceMethod(app, selector) else { return }
        typealias Next = @convention(c) (NSApplication, Selector, UInt64, NSDate?, NSString, Bool) -> NSEvent?
        let original = unsafeBitCast(method_getImplementation(method), to: Next.self)
        let ours: @convention(block) (NSApplication, UInt64, NSDate?, NSString, Bool) -> NSEvent? = { app, mask, until, mode, dequeue in
            while true {
                let event = original(app, selector, mask, until, mode, dequeue)
                let mouse: [NSEvent.EventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp]
                guard dequeue, let event, mouse.contains(event.type), event.eventNumber != Self.mark,
                      mode as String == RunLoop.Mode.eventTracking.rawValue
                else { return event }
            }
        }
        class_replaceMethod(app, selector, imp_implementationWithBlock(ours), method_getTypeEncoding(method))
    }

    /// The event number of the events posted here.
    private nonisolated static let mark = 1438

    nonisolated(unsafe) private static var hidden = false
}
