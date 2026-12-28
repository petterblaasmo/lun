import AppKit
import XCTest
@testable import Search

/// A small window opened over another app is a panel that takes the keys and
/// leaves that app in front; any other is a window of Lun's. On a stage of
/// the test's own (StayBehind.Stage): nothing is brought forward, and what
/// would have been is written down.
@MainActor
final class StayBehindTests: XCTestCase {
    /// Mail, by its process: 41 here, and never a process that is asked for.
    private nonisolated static let mail: pid_t = 41

    /// The screen as the test says it is, and what was done to it.
    private final class Screen {
        /// Lun with Mail in front of it, and a link on its way.
        var look = StayBehind.Look(launched: true, active: false, brought: true, before: StayBehindTests.mail)
        var gives = true
        var pressed = false
        /// The windows with the keys, on the desktop in view.
        var keyed: Set<ObjectIdentifier> = []
        var now: TimeInterval = 100
        var waiting: [() -> Void] = []
        var log: [String] = []
        var raised: [NSWindow] = []

        var stage: StayBehind.Stage {
            StayBehind.Stage(
                look: { [unowned self] in look },
                raise: { [unowned self] in log.append("raise"); raised.append($0) },
                forward: { [unowned self] _ in log.append("forward") },
                take: { [unowned self] _ in log.append("take") },
                giveBack: { [unowned self] in log.append("give back \($0)"); return gives },
                under: { [unowned self] in log.append("under \($0)") },
                pressed: { [unowned self] _ in pressed },
                hasKeys: { [unowned self] in keyed.contains(ObjectIdentifier($0)) },
                settled: { [unowned self] in keyed.contains(ObjectIdentifier($0)) },
                now: { [unowned self] in now },
                later: { [unowned self] _, then in waiting.append(then) }
            )
        }

        /// The quarter of a second over.
        func pass() {
            let now = waiting
            waiting = []
            now.forEach { $0() }
        }
    }

    private var screen = Screen()
    private var browser: Browser!
    private var previousFront: Browser?
    private let page = URL(string: "about:blank")!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        screen = Screen()
        StayBehind.stage = screen.stage
        browser = Browser(record: WindowRecord())
        browser.closeAll()
        previousFront = Front.shared.browser
        Front.shared.set(browser)
    }

    override func tearDown() async throws {
        Front.shared.set(previousFront)
        for little in LittleWindow.all { little.close() }
        // Whatever was still coming in has no window left.
        StayBehind.cameForward(Self.mail)
        StayBehind.stage = .appKit
        browser.closeAll()
        browser = nil
        try await super.tearDown()
    }

    /// The newest small window, and the window it is in.
    private func newest() throws -> (LittleWindow, NSWindow) {
        let little = try XCTUnwrap(LittleWindow.all.last)
        return (little, try XCTUnwrap(NSApp.window(withWindowNumber: little.windowNumber)))
    }

    /// As a link clicked in Mail opens one (Links.openLittle), and an address
    /// typed in the field from any app.
    private func link(front: Bool = true) throws -> (LittleWindow, NSWindow) {
        LittleWindow.show(page, for: browser, front: front, from: Self.mail, over: StayBehind.over)
        return try newest()
    }

    private func tab(_ name: String) -> Tab {
        let tab = Tab(configuration: Web.configuration(space: browser.spaceID))
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    // MARK: - over which app

    func testOverTheAppYouWereInAndNoneWhileInLun() {
        func over(_ launched: Bool, _ active: Bool, _ brought: Bool, _ before: pid_t?) -> StayBehind.Over? {
            StayBehind.over(StayBehind.Look(launched: launched, active: active, brought: brought, before: before))
        }
        XCTAssertEqual(over(true, false, true, 41), StayBehind.Over(app: 41), "behind Mail")
        XCTAssertEqual(over(true, true, true, 41), StayBehind.Over(app: 41), "brought in front of it for the link")
        XCTAssertNil(over(true, true, false, 41), "in Lun since before the link")
        XCTAssertEqual(over(true, false, true, nil), StayBehind.Over(app: nil), "behind, no app known: nothing taken")
        XCTAssertNil(over(true, true, true, nil), "nothing to give the front back to")
        XCTAssertNil(over(false, true, true, 41), "the link launched it")
        XCTAssertNil(over(false, false, true, 41))
    }

    // MARK: - what kind of window

    /// Takes the keys and leaves the app in front, and is otherwise the
    /// window it was: its level, the Window menu, Mission Control, the Dock.
    func testALinkFromAnotherAppOpensInAPanelThatLeavesThatAppInFront() throws {
        let (little, window) = try link()
        XCTAssertTrue(little.staysBehind)
        let panel = try XCTUnwrap(window as? NSPanel)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.styleMask.isSuperset(of: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView]))
        XCTAssertFalse(panel.styleMask.contains(.utilityWindow), "the title bar of a window")
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary), "over an app in full screen")
        XCTAssertTrue(panel.collectionBehavior.contains(.moveToActiveSpace), "never you to its desktop")
        XCTAssertFalse(panel.collectionBehavior.contains(.canJoinAllSpaces))
        XCTAssertFalse(panel.collectionBehavior.contains(.transient), "in Mission Control")
        XCTAssertFalse(panel.collectionBehavior.contains(.ignoresCycle))
        XCTAssertEqual(panel.level, .normal)
        XCTAssertFalse(panel.isFloatingPanel)
        XCTAssertFalse(panel.hidesOnDeactivate, "there when Mail is clicked")
        XCTAssertFalse(panel.becomesKeyOnlyIfNeeded, "a page asks for no keys")
        XCTAssertFalse(panel.isExcludedFromWindowsMenu)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertTrue(panel.canBecomeMain)
        XCTAssertEqual(panel.accessibilitySubrole(), .standardWindow)
        XCTAssertEqual(screen.log, ["raise"], "Lun was never asked in front")
        XCTAssertTrue(screen.raised.last === window)
    }

    /// Escape is the page's, and closes no panel.
    func testEscapeDoesNotCloseThePanel() throws {
        let (little, window) = try link()
        window.cancelOperation(nil)
        XCTAssertTrue(LittleWindow.all.contains { $0 === little })
    }

    private func assertAWindowOfLuns(_ why: String, line: UInt = #line) throws {
        let (little, window) = try newest()
        XCTAssertFalse(little.staysBehind, why, line: line)
        XCTAssertFalse(window is NSPanel, why, line: line)
        XCTAssertFalse(window.styleMask.contains(.nonactivatingPanel), why, line: line)
        XCTAssertTrue(window.collectionBehavior.contains(.fullScreenAuxiliary), why, line: line)
        XCTAssertFalse(window.collectionBehavior.contains(.moveToActiveSpace), why, line: line)
        XCTAssertEqual(screen.log.last, "forward", why, line: line)
    }

    func testInLunAndAtLaunchItIsAWindowOfLuns() throws {
        screen.look = StayBehind.Look(launched: true, active: true, brought: false, before: Self.mail)
        _ = try link()
        try assertAWindowOfLuns("opened while you are in Lun")
        screen.look = StayBehind.Look(launched: false, active: true, brought: true, before: Self.mail)
        _ = try link()
        try assertAWindowOfLuns("the link that launched Lun")
        XCTAssertEqual(screen.log, ["forward", "forward"], "nothing given back, nothing put under")
    }

    /// Even with Mail in front: a tab is lifted out in Lun, by hand or by an
    /// agent, and is Lun's.
    func testATabLiftedOutOfTheRowIsAWindowOfLuns() throws {
        LittleWindow.show(tab("Lifted"), for: browser, lifted: true)
        try assertAWindowOfLuns("lifted out of the row")
    }

    /// Which app the link was clicked in is asked as it comes, not once a
    /// space is chosen for it: the panel that asks has had the keys since.
    func testALinkASpaceIsChosenForIsOverTheAppItWasClickedIn() throws {
        screen.look = StayBehind.Look(launched: true, active: false, brought: false, before: 77)
        let space = browser.spaceID
        XCTAssertNotNil(Spaces.known[space])
        XCTAssertTrue(Links.open(page, in: space, little: true, over: StayBehind.Over(app: Self.mail)))
        XCTAssertTrue(try newest().0.staysBehind)
        XCTAssertEqual(screen.log, ["raise"])
        XCTAssertTrue(Links.open(page, in: space, little: true))
        try assertAWindowOfLuns("asked for in Lun")
    }

    /// A page's own new window goes over the app its opener is over, for as
    /// long as that is so.
    func testWhatIsOpenedFromOneIsOverTheSameApp() throws {
        let (little, _) = try link()
        XCTAssertEqual(little.over, StayBehind.Over(app: Self.mail))
        LittleWindow.show(tab("Asked for"), for: browser, over: little.over)
        XCTAssertTrue(try newest().0.staysBehind)

        screen.look.active = true
        screen.look.brought = false
        XCTAssertNil(little.over, "Lun is in front by now")
        screen.look.active = false
        screen.look.brought = true
        LittleWindow.show(tab("Lun's"), for: browser)
        try assertAWindowOfLuns("a page of Lun's asked for it")
        XCTAssertNil(try newest().0.over, "one of Lun's is over no app, whichever is in front")
    }

    /// The bench makes the window it would show, and shows none.
    func testMadeWithoutShowingIsTheSameKindOfWindow() throws {
        let (little, window) = try link(front: false)
        XCTAssertTrue(little.staysBehind)
        XCTAssertTrue(window is NSPanel)
        XCTAssertEqual(screen.log, [])
        XCTAssertFalse(window.isVisible)
    }

    // MARK: - Lun brought in front for the link

    private func broughtInFront() {
        screen.look = StayBehind.Look(launched: true, active: true, brought: true, before: Self.mail)
    }

    /// macOS brings Lun in front before the link: its windows go back under
    /// Mail's, Mail has the front again, and then the panel comes in.
    func testTheFrontGoesBackBeforeThePanelComesIn() throws {
        broughtInFront()
        let (_, window) = try link()
        XCTAssertTrue(window is NSPanel)
        XCTAssertEqual(screen.log, ["under 41", "give back 41"])
        XCTAssertTrue(StayBehind.waits(window))

        screen.look.active = false
        StayBehind.cameForward(77)
        XCTAssertEqual(screen.log.count, 2, "another app in front, not the one it is over")
        StayBehind.cameForward(Self.mail)
        XCTAssertEqual(screen.log, ["under 41", "give back 41", "raise"])
        XCTAssertFalse(StayBehind.waits(window))

        screen.keyed = [ObjectIdentifier(window)]
        screen.pass()
        StayBehind.desktopChanged()
        XCTAssertEqual(screen.log.count, 3, "where it should be: left alone")
        XCTAssertFalse(screen.log.contains("forward"))
    }

    /// Mail put its own window over the panel, or its desktop came into view
    /// after it: in again, unless something was pressed, which says where
    /// the keys are wanted.
    func testCoveredAsMailComesBackItComesInAgainUnlessYouPressed() throws {
        broughtInFront()
        _ = try link()
        screen.look.active = false
        StayBehind.cameForward(Self.mail)
        StayBehind.desktopChanged()
        XCTAssertEqual(screen.log.filter { $0 == "raise" }.count, 2)
        screen.pressed = true
        screen.pass()
        StayBehind.desktopChanged()
        XCTAssertEqual(screen.log.filter { $0 == "raise" }.count, 2)
        screen.pressed = false
        screen.now += StayBehind.settling + 0.1
        StayBehind.cameForward(Self.mail)
        XCTAssertEqual(screen.log.filter { $0 == "raise" }.count, 2, "a while ago: Mail is in front because you went there")
    }

    /// The front not taken back in a quarter of a second, or not at all: the
    /// window you asked for is there all the same.
    func testItIsNotKeptWaitingForAnAppThatDoesNotComeBack() throws {
        broughtInFront()
        let (_, slow) = try link()
        XCTAssertFalse(screen.log.contains("raise"))
        screen.pass()
        XCTAssertEqual(screen.log, ["under 41", "give back 41", "raise"])
        XCTAssertTrue(screen.raised.last === slow)

        screen.gives = false
        let (_, quit) = try link()
        XCTAssertTrue(screen.raised.last === quit, "at once, that app being gone")
        XCTAssertFalse(StayBehind.waits(quit))
    }

    /// Five links from Mail before it has the front again are five windows,
    /// each a step down from the last, and all of them come in.
    func testSeveralAtOnceStepDownAndAllComeIn() throws {
        // Small, and up in a corner: room to step down five times on any screen.
        let saved = Store.settings.object(forKey: "little.frame")
        defer { Store.settings.set(saved, forKey: "little.frame") }
        let room = try XCTUnwrap(NSScreen.main).visibleFrame
        Store.settings.set(NSStringFromRect(NSRect(x: room.minX + 20, y: room.maxY - 360, width: 420, height: 320)),
                           forKey: "little.frame")
        broughtInFront()
        let windows = try (0..<5).map { _ in try link().1 }
        XCTAssertEqual(Set(windows.map(\.frame.origin.x)).count, 5)
        XCTAssertTrue(windows.allSatisfy { StayBehind.waits($0) })
        screen.look.active = false
        StayBehind.cameForward(Self.mail)
        XCTAssertEqual(screen.raised.map(ObjectIdentifier.init), windows.map(ObjectIdentifier.init))
    }

    /// Lun brought in front a moment after the link: given back once, and
    /// not when it was you.
    func testLunComingInFrontAfterTheLinkGivesTheFrontBackOnce() throws {
        _ = try link()
        screen.look.active = true
        StayBehind.tookFront()
        XCTAssertEqual(screen.log, ["raise", "under 41", "give back 41"])
        StayBehind.tookFront()
        XCTAssertEqual(screen.log.count, 3, "asked in front again: something means it")
    }

    func testLunBroughtInFrontByYouStaysThere() throws {
        _ = try link()
        screen.look.active = true
        screen.pressed = true
        StayBehind.tookFront()
        XCTAssertEqual(screen.log, ["raise"], "a click, or ⌘Tab")
        screen.pressed = false
        screen.now += 1.1
        StayBehind.tookFront()
        XCTAssertEqual(screen.log, ["raise"], "long after the link")
    }

    func testLunAskingForTheFrontItselfKeepsIt() throws {
        _ = try link()
        StayBehind.forget()
        screen.look.active = true
        StayBehind.tookFront()
        XCTAssertEqual(screen.log, ["raise"])
    }

    /// A page that hands itself on to another app closes its window, which
    /// must not come in after that.
    func testOneClosedBeforeItCameInStaysClosed() throws {
        broughtInFront()
        let (little, _) = try link()
        little.close()
        StayBehind.cameForward(Self.mail)
        screen.pass()
        XCTAssertFalse(screen.log.contains("raise"))
    }

    // MARK: - what Lun has to be in front for

    /// A file chooser's or a sign-in's sheet, and a page filling the screen:
    /// for the one with the keys, and only over another app.
    func testASheetAndAFullScreenPageBringLunForward() throws {
        let (little, window) = try link()
        let sheet = Notification(name: NSWindow.willBeginSheetNotification, object: window)
        little.windowWillBeginSheet(sheet)
        little.tab.immersed = true
        little.tab.immersed = false
        XCTAssertEqual(screen.log, ["raise"], "you are in Mail: no screen is taken for a page's question")

        screen.keyed = [ObjectIdentifier(window)]
        little.windowWillBeginSheet(sheet)
        XCTAssertEqual(screen.log, ["raise", "take"])
        little.tab.immersed = true
        XCTAssertEqual(screen.log, ["raise", "take", "take"])
        little.tab.immersed = false
        XCTAssertEqual(screen.log, ["raise", "take", "take"], "leaving it asks for nothing")

        screen.look.active = true
        little.windowWillBeginSheet(sheet)
        XCTAssertEqual(screen.log, ["raise", "take", "take"], "in front already")

        LittleWindow.show(tab("Lun's"), for: browser)
        let (plain, own) = try newest()
        screen.keyed = [ObjectIdentifier(own)]
        screen.look.active = false
        plain.windowWillBeginSheet(Notification(name: NSWindow.willBeginSheetNotification, object: own))
        XCTAssertEqual(screen.log, ["raise", "take", "take", "forward"])
    }

    // MARK: - keys

    private func key(_ chars: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = .command,
                     _ type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                       context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: code))
    }

    /// New Tab, Settings and Quit are about Lun, which comes forward for
    /// them. What is about the page, the text or the window doesn't take you
    /// out of the app you are in.
    func testOnlyKeysAboutLunItselfBringItForward() throws {
        for (chars, code) in [("t", 17), ("n", 45), (",", 43), ("q", 12), ("k", 40), ("y", 16)] as [(String, UInt16)] {
            XCTAssertTrue(LittleWindow.isLuns(try key(chars, code)), "⌘\(chars)")
        }
        for (chars, code) in [("c", 8), ("v", 9), ("a", 0), ("x", 7), ("z", 6), ("m", 46), ("h", 4),
                              ("w", 13), ("p", 35), ("f", 3), ("g", 5), ("r", 15), ("d", 2)] as [(String, UInt16)] {
            XCTAssertFalse(LittleWindow.isLuns(try key(chars, code)), "⌘\(chars)")
        }
        XCTAssertFalse(LittleWindow.isLuns(try key("t", 17, [])), "a letter typed in the page")
        XCTAssertFalse(LittleWindow.isLuns(try key("t", 17, .command, .keyUp)))
        XCTAssertFalse(LittleWindow.isLuns(nil), "picked with the pointer: Lun is in front then")
    }

    /// The keys a small window takes itself are found by the window an event
    /// is for, whichever app is in front.
    func testThePanelTakesItsOwnKeys() throws {
        let empty = Tab(configuration: Web.configuration(space: browser.spaceID))
        LittleWindow.show(empty, for: browser, over: StayBehind.Over(app: Self.mail))
        let (_, window) = try newest()
        let print = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: "p", charactersIgnoringModifiers: "p", isARepeat: false, keyCode: 35))
        XCTAssertNil(LittleWindow.handle(print), "nothing to print, and not left to File › Print…")
    }

    // MARK: - kept

    /// Open in brings the browser's window forward, over the app in front.
    func testKeepingThePageBringsTheBrowserForward() throws {
        let home = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        home.isReleasedWhenClosed = false
        browser.window = home
        Browsers.register(browser)
        var forwarded: [Browser] = []
        let stage = Links.stage
        Links.stage.forward = { forwarded.append($0) }
        defer {
            Links.stage = stage
            Browsers.discard(browser)
            browser.window = nil
            home.close()
        }

        let (little, _) = try link()
        let kept = little.tab
        little.keep()
        XCTAssertTrue(browser.tabs.contains { $0 === kept })
        XCTAssertEqual(forwarded.count, 1)
        XCTAssertTrue(forwarded.last === browser)

        let (second, _) = try link()
        screen.look.active = true
        second.keep()
        XCTAssertEqual(forwarded.count, 1, "in front already")
    }

    // MARK: - whose window is in front

    func testTheFrontWindowOfAnAppIsItsFirstPlainOne() {
        func window(_ pid: Int, _ layer: Int, _ number: Int) -> [String: Any] {
            [kCGWindowOwnerPID as String: pid, kCGWindowLayer as String: layer, kCGWindowNumber as String: number]
        }
        let list = [window(41, 25, 1), window(9, 0, 2), window(41, 3, 3), window(41, 0, 4), window(41, 0, 5)]
        XCTAssertEqual(StayBehind.frontWindow(of: 41, in: list), 4, "not its menu bar item, nor a panel above")
        XCTAssertEqual(StayBehind.frontWindow(of: 9, in: list), 2)
        XCTAssertNil(StayBehind.frontWindow(of: 5, in: list))
        XCTAssertNil(StayBehind.frontWindow(of: 41, in: [[:]]))
    }
}
