import AppKit
import SwiftUI
import XCTest
@testable import Search

@MainActor
final class SidebarPressTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restorePreferences: (() -> Void)?
    private var activationPolicy: NSApplication.ActivationPolicy?

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        // Pins are kept for the space in every window (Pins.swift): put down,
        // or the next test's column starts with them, its rows lower than
        // rowPoint has them, and a drag from there carries a pin, not the row.
        for browser in browsers {
            browser.cancelTabEdit()
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        restorePreferences?()
        if let activationPolicy { NSApp.setActivationPolicy(activationPolicy) }
        windows.removeAll()
        browsers.removeAll()
        try await settle()
        try await super.tearDown()
    }

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testSelectsOnPressWithoutEditingOnRelease() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        let window = makeWindow(browser)
        try await settle()
        let point = rowPoint(0, in: window)
        try await send(.leftMouseDown, at: point, in: window)
        XCTAssertEqual(browser.activeID, first.id, "The page must change while the button is held")
        XCTAssertNil(browser.editingTab)
        try await send(.leftMouseUp, at: point, in: window)
        XCTAssertNil(browser.editingTab, "Releasing the selecting press must not edit the address")
        try await send(.leftMouseDown, at: point, in: window)
        try await send(.leftMouseUp, at: point, in: window)
        XCTAssertEqual(browser.editingTab, first.id, "A fresh click on the active row still edits")
    }

    func testEditedRowTakesTheKeys() async throws {
        let browser = makeBrowser()
        let window = makeWindow(browser)
        try await settle()
        let point = rowPoint(0, in: window)
        for _ in 0..<2 {
            try await send(.leftMouseDown, at: point, in: window)
            try await send(.leftMouseUp, at: point, in: window)
        }
        try await settle()
        XCTAssertEqual(browser.editingTab, browser.tabs[0].id)
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "The row's field must have the keys")
        XCTAssertEqual(editor.selectedRange().length, (editor.string as NSString).length)
        XCTAssertFalse(editor.string.isEmpty)
    }

    func testRowLeftPickedAloneSelectsOnPressAgain() async throws {
        let browser = makeBrowser()
        let active = try XCTUnwrap(browser.active)
        let index = try XCTUnwrap(browser.shownTabs.firstIndex { $0.id != active.id })
        let other = browser.shownTabs[index]
        let window = makeWindow(browser)
        try await settle()
        // ⌘ picks it along with the tab you're on.
        browser.extendTabSelection(to: other, modifiers: .command)
        try await settle()
        XCTAssertTrue(browser.isPickedAmongOthers(other))
        // Still picked, but alone now: its row's press is a plain press again.
        browser.extendTabSelection(to: active, modifiers: .command)
        try await settle()
        XCTAssertEqual(browser.selectedTabIDs, [other.id])
        XCTAssertFalse(browser.isPickedAmongOthers(other))
        let point = rowPoint(index, in: window)
        try await send(.leftMouseDown, at: point, in: window)
        XCTAssertEqual(browser.activeID, other.id, "The page must change while the button is held")
        try await send(.leftMouseUp, at: point, in: window)
    }

    func testPressThenDragStillReordersWithoutEditing() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        let window = makeWindow(browser)
        try await settle()
        let start = rowPoint(0, in: window)
        try await send(.leftMouseDown, at: start, in: window)
        XCTAssertEqual(browser.activeID, first.id)
        for distance in [8.0, 20, 40, 60] {
            try await send(.leftMouseDragged, at: NSPoint(x: start.x, y: start.y - distance), in: window)
        }
        try await send(.leftMouseUp, at: NSPoint(x: start.x, y: start.y - 60), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs.last?.id, first.id)
        XCTAssertNil(browser.editingTab)
    }

    func testSiblingControlsDoNotSelectTheRow() async throws {
        _ = NSApplication.shared
        var selected = 0
        var muted = 0
        var closed = 0
        let window = makeWindow(root: ControlsFixture(select: { selected += 1 }, mute: { muted += 1 }, close: { closed += 1 }))
        try await settle()
        for x in [200.0, 235] {
            let point = NSPoint(x: x, y: 20)
            try await send(.leftMouseDown, at: point, in: window)
            XCTAssertEqual(selected, 0)
            try await send(.leftMouseUp, at: point, in: window)
        }
        XCTAssertEqual(muted, 1)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(selected, 0)
    }

    func testPinSelectsOnPressAndStillDoubleClicks() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        browser.pin(first)
        let window = makeWindow(browser)
        try await settle()
        let point = NSPoint(x: 40, y: window.frame.height - Shared.prefs.defaultLayout.strip - 17)
        try await send(.leftMouseDown, at: point, in: window)
        XCTAssertEqual(browser.activeID, first.id)
        try await send(.leftMouseUp, at: point, in: window)
        XCTAssertNil(browser.editingPin)
        try await send(.leftMouseDown, at: point, in: window)
        try await send(.leftMouseUp, at: point, in: window)
        try await send(.leftMouseDown, at: point, in: window, clicks: 2)
        try await send(.leftMouseUp, at: point, in: window, clicks: 2)
        XCTAssertEqual(browser.editingPin, first.id, "A pin already home still edits its letter on double-click")
    }

    func testEachSplitHalfFocusesOnPressWithoutEditingOnRelease() async throws {
        let browser = makeBrowser()
        let tabs = browser.tabs
        browser.prefs.splitView = true
        browser.pair(tabs[1], with: tabs[0], onLeft: false)
        browser.select(tabs[2])
        let window = makeWindow(browser)
        try await settle()
        for index in [0, 1] {
            let point = NSPoint(x: 70, y: window.frame.height - Shared.prefs.defaultLayout.strip - 14 - CGFloat(index) * 28)
            try await send(.leftMouseDown, at: point, in: window)
            XCTAssertEqual(browser.activeID, tabs[index].id)
            try await send(.leftMouseUp, at: point, in: window)
            XCTAssertNil(browser.editingTab)
        }
    }

    func testSplitPaddingClickAfterEarlierSelectionIsNotSuppressed() async throws {
        let browser = makeBrowser()
        let tabs = browser.tabs
        browser.prefs.splitView = true
        browser.pair(tabs[1], with: tabs[0], onLeft: false)
        browser.select(tabs[2])
        let window = makeWindow(browser)
        try await settle()
        let title = rowPoint(0, in: window)
        try await send(.leftMouseDown, at: title, in: window)
        try await send(.leftMouseUp, at: title, in: window)
        browser.select(tabs[2])
        try await settle()
        let padding = NSPoint(x: 14, y: title.y)
        try await send(.leftMouseDown, at: padding, in: window)
        XCTAssertEqual(browser.activeID, tabs[0].id, "The leading padding must also select on press")
        try await send(.leftMouseUp, at: padding, in: window)
        XCTAssertEqual(browser.activeID, tabs[0].id)
    }

    func testSmallPointerMovementDoesNotTurnSelectionIntoEditing() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        let window = makeWindow(browser)
        try await settle()
        let start = rowPoint(0, in: window)
        let end = NSPoint(x: start.x + 1, y: start.y)
        try await send(.leftMouseDown, at: start, in: window)
        try await send(.leftMouseDragged, at: end, in: window)
        try await send(.leftMouseUp, at: end, in: window)
        XCTAssertEqual(browser.activeID, first.id)
        XCTAssertNil(browser.editingTab)
    }

    // What else a press in the column does, checked when it landed (#625).

    func testPressOnTheCrossLeavesTheRowAlone() async throws {
        // The cross itself answers only under a real pointer (onHover), which
        // a hidden test can't give; that it closes is checked by hand. Here:
        // its place at the end of the row takes the press, so the row isn't
        // selected under a click meant for the cross.
        let browser = makeBrowser()
        let first = browser.tabs[0], before = browser.activeID
        XCTAssertNotEqual(before, first.id)
        let window = makeWindow(browser)
        try await settle()
        let cross = NSPoint(x: browser.prefs.sideWidth - 24, y: rowPoint(0, in: window).y)
        try await send(.leftMouseDown, at: cross, in: window)
        XCTAssertEqual(browser.activeID, before, "A press on the cross must not select its row")
        try await send(.leftMouseUp, at: cross, in: window)
        try await settle()
        XCTAssertEqual(browser.activeID, before)
        XCTAssertTrue(browser.tabs.contains { $0 === first })
        let title = rowPoint(0, in: window)
        try await send(.leftMouseDown, at: title, in: window)
        XCTAssertEqual(browser.activeID, first.id, "The rest of the row still selects on press")
        try await send(.leftMouseUp, at: title, in: window)
    }

    func testRenameFieldKeepsItsClicks() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        browser.select(first)
        let window = makeWindow(browser)
        try await settle()
        browser.beginTabRename(first)
        try await settle()
        // The field's own press waits in a loop for its release from the
        // queue: the release is queued first, in this process only.
        let point = rowPoint(0, in: window)
        NSApp.postEvent(try event(.leftMouseUp, at: point, in: window), atStart: false)
        window.sendEvent(try event(.leftMouseDown, at: point, in: window))
        try await settle()
        XCTAssertEqual(browser.editingTab, first.id, "A click in the name field keeps the rename open")
        XCTAssertTrue(browser.renamingTab)
        XCTAssertEqual(browser.activeID, first.id)
        browser.tabDraft = "Renamed"
        browser.commitTabEdit()
        XCTAssertEqual(first.name, "Renamed")
    }

    func testOtherButtonsDoNotSelectOnPress() async throws {
        _ = NSApplication.shared
        var selected = 0
        let window = makeWindow(root: ControlsFixture(select: { selected += 1 }, mute: {}, close: {}))
        try await settle()
        let point = NSPoint(x: 60, y: 20)
        // Through the app's own queue, as a real click comes: which button
        // went down is the event's, and only an event the app took off its
        // queue says so.
        for (down, up) in [(NSEvent.EventType.rightMouseDown, NSEvent.EventType.rightMouseUp),
                           (.otherMouseDown, .otherMouseUp)] {
            try await post(down, at: point, in: window)
            try await post(up, at: point, in: window)
        }
        XCTAssertEqual(selected, 0, "Only the left button selects on press; right-click stays the menu's")
    }

    func testPinDragStillReorders() async throws {
        let browser = makeBrowser()
        let (first, second) = (browser.tabs[0], browser.tabs[1])
        browser.pin(first)
        browser.pin(second)
        let window = makeWindow(browser)
        try await settle()
        let start = NSPoint(x: 40, y: window.frame.height - Shared.prefs.defaultLayout.strip - 17)
        try await send(.leftMouseDown, at: start, in: window)
        XCTAssertEqual(browser.activeID, first.id)
        for distance in [8.0, 20, 40, 60, 80] {
            try await send(.leftMouseDragged, at: NSPoint(x: start.x + distance, y: start.y), in: window)
        }
        try await send(.leftMouseUp, at: NSPoint(x: start.x + 80, y: start.y), in: window)
        try await settle()
        XCTAssertEqual(browser.tabs.prefix(2).map(\.id), [second.id, first.id], "A pin carried past the next swaps with it")
        XCTAssertNil(browser.editingPin)
    }

    /// The press that selects (TabPress) held the drag back until the
    /// release: nothing moved under the hand, the row jumped on letting go,
    /// and a pin held still a moment before letting go wasn't moved at all.
    /// While the button is down a pin is drawn where it would land and a row
    /// makes room there (Carried); the tabs move once, when it is let go
    /// (#1128, #1973).
    func testRowsAndPinsMoveWhileTheButtonIsDown() async throws {
        for kind in ["row", "pin"] {
            let browser = makeBrowser()
            let tabs = browser.tabs
            if kind == "pin" { browser.pin(tabs[0]); browser.pin(tabs[1]) }
            let window = makeWindow(browser)
            try await settle()
            let before = browser.tabs.map(\.id)
            let swapped = [tabs[1].id, tabs[0].id]
            if kind == "pin" { XCTAssertEqual(SideBar.drawnSquares[ObjectIdentifier(browser)], [tabs[0].id, tabs[1].id]) }
            let start = kind == "pin" ? NSPoint(x: 40, y: window.frame.height - Shared.prefs.defaultLayout.strip - 17) : rowPoint(0, in: window)
            try await send(.leftMouseDown, at: start, in: window)
            var last = start
            for distance in [8.0, 20, 40, 60, 80] {
                last = kind == "pin" ? NSPoint(x: start.x + distance, y: start.y) : NSPoint(x: start.x, y: start.y - distance * 0.8)
                try await send(.leftMouseDragged, at: last, in: window)
            }
            try await Task.sleep(for: .milliseconds(100))
            if kind == "pin" { XCTAssertEqual(SideBar.drawnSquares[ObjectIdentifier(browser)], swapped, "pin: drawn where it would land, the button still down") }
            XCTAssertEqual(browser.tabs.map(\.id), before, "\(kind): shown under the hand, the tabs not moved yet")
            // Held still a little, then let go (not long: a window off the
            // screen gets no real button, and a pin's tooltip ends the drag).
            try await Task.sleep(for: .milliseconds(150))
            if kind == "pin" {
                XCTAssertEqual(CarryGuard.count, 1, "pin: held still, still in the hand")
                XCTAssertEqual(SideBar.drawnSquares[ObjectIdentifier(browser)], swapped, "pin: held still, still drawn there")
            }
            XCTAssertEqual(browser.tabs.map(\.id), before, "\(kind): held still, not moved yet")
            try await send(.leftMouseUp, at: last, in: window)
            try await settle()
            XCTAssertNotEqual(browser.tabs.map(\.id), before, "\(kind): moved once let go")
            if kind == "pin" {
                XCTAssertEqual(browser.tabs.prefix(2).map(\.id), swapped, "pin: where it was drawn")
                XCTAssertEqual(SideBar.drawnSquares[ObjectIdentifier(browser)], swapped, "pin: drawn where it is")
            }
            XCTAssertNil(browser.editingTab)
            XCTAssertNil(browser.editingPin)
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
        }
    }

    func testStripPillSelectsOnPressWithoutEditingOnRelease() async throws {
        let browser = makeBrowser()
        browser.prefs.defaultSidebar = false
        let second = browser.tabs[1]
        let window = makeStripWindow(browser)
        try await settle()
        XCTAssertNotEqual(browser.activeID, second.id)
        try await send(.leftMouseDown, at: pillPoint(1), in: window)
        XCTAssertEqual(browser.activeID, second.id, "The tab must come forward while the button is held, not on the release")
        XCTAssertNil(browser.editingTab)
        try await send(.leftMouseUp, at: pillPoint(1), in: window)
        XCTAssertNil(browser.editingTab, "Releasing the press that picked the tab must not open its address")
        // A fresh click on the tab you are on still opens its address.
        try await send(.leftMouseDown, at: pillPoint(1), in: window)
        try await send(.leftMouseUp, at: pillPoint(1), in: window)
        XCTAssertEqual(browser.editingTab, second.id)
    }

    func testStripPillPressThenDragStillReorders() async throws {
        let browser = makeBrowser()
        browser.prefs.defaultSidebar = false
        let first = browser.tabs[0]
        let window = makeStripWindow(browser)
        try await settle()
        let start = pillPoint(0)
        try await send(.leftMouseDown, at: start, in: window)
        for distance in [8.0, 40, 120, 200] {
            try await send(.leftMouseDragged, at: NSPoint(x: start.x + distance, y: start.y), in: window)
        }
        try await send(.leftMouseUp, at: NSPoint(x: start.x + 200, y: start.y), in: window)
        try await settle()
        XCTAssertNotEqual(browser.tabs.first?.id, first.id, "A pill carried past the next one still moves")
    }

    // Watching an agent's page in the window (AgentLab): no row of yours is
    // the tab in front meanwhile, and a press on the one you were on goes
    // back to it at once, rather than being taken for a press on the tab on
    // screen, which opened its address and left the agent's page up.

    func testPressOnTheRowYouWereOnLeavesAnAgentsPage() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        browser.select(first)
        let window = makeWindow(root: SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth,
                                height: 500, unseen: true)
        try await leavesAgentsPage(browser, first, at: rowPoint(0, in: window), in: window)
    }

    func testPressOnThePinYouWereOnLeavesAnAgentsPage() async throws {
        let browser = makeBrowser()
        let first = browser.tabs[0]
        browser.pin(first)
        browser.select(first)
        let window = makeWindow(root: SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth,
                                height: 500, unseen: true)
        let point = NSPoint(x: 40, y: window.frame.height - Shared.prefs.defaultLayout.strip - 17)
        try await leavesAgentsPage(browser, first, at: point, in: window)
        XCTAssertNil(browser.editingPin)
    }

    func testPressOnThePillYouWereOnLeavesAnAgentsPage() async throws {
        let browser = makeBrowser()
        browser.prefs.defaultSidebar = false
        let second = browser.tabs[1]
        browser.select(second)
        let window = makeWindow(root: TabBar(browser: browser), width: 900, height: Shared.prefs.defaultLayout.strip,
                                unseen: true)
        try await leavesAgentsPage(browser, second, at: pillPoint(1), in: window)
    }

    private func leavesAgentsPage(_ browser: Browser, _ tab: Search.Tab, at point: NSPoint, in window: NSWindow) async throws {
        let lab = AgentLab.shared
        lab.openForTest(in: browser)
        defer { lab.leave() }
        try await settle()
        XCTAssertEqual(browser.activeID, tab.id)
        XCTAssertNil(browser.markedID, "No tab of yours is the one in front while an agent's page is watched")
        try await send(.leftMouseDown, at: point, in: window)
        XCTAssertFalse(lab.isOpen, "The press must leave the agent's page while the button is held")
        XCTAssertEqual(browser.activeID, tab.id)
        XCTAssertEqual(browser.markedID, tab.id)
        try await send(.leftMouseUp, at: point, in: window)
        try await settle()
        XCTAssertNil(browser.editingTab, "The press that went back to the tab must not open its address")
        XCTAssertFalse(lab.isOpen)
    }

    /// One view of AppKit's own on each row, for its middle button and for
    /// where a carried tab is let go (MiddleClick.drop): with Split View off
    /// it is no place to let one go, and still closes the tab.
    func testRowKeepsItsMiddleButtonWithSplitViewOff() async throws {
        let browser = makeBrowser()
        browser.prefs.splitView = true
        let window = makeWindow(browser)
        try await settle()
        func rows(in view: NSView) -> [MiddleClick.Catch] {
            (view as? MiddleClick.Catch).map { [$0] } ?? view.subviews.flatMap(rows)
        }
        let content = try XCTUnwrap(window.contentView)
        let tab = browser.tabs[1]
        let row = try XCTUnwrap(rows(in: content).first { $0.tab === tab })
        XCTAssertTrue(row.browser === browser)
        XCTAssertEqual(row.kind, .strip)
        browser.prefs.splitView = false
        try await settle()
        XCTAssertTrue(row.window === window)
        XCTAssertNil(row.browser)
        XCTAssertNil(row.tab)

        let middle = row.convert(NSPoint(x: row.bounds.midX, y: row.bounds.midY), to: nil)
        // Let go elsewhere, the press is taken back.
        row.otherMouseDown(with: try event(.otherMouseDown, at: middle, in: window))
        row.otherMouseUp(with: try event(.otherMouseUp, at: .zero, in: window))
        XCTAssertEqual(browser.tabs.count, 3)
        row.otherMouseDown(with: try event(.otherMouseDown, at: middle, in: window))
        row.otherMouseUp(with: try event(.otherMouseUp, at: middle, in: window))
        try await settle()
        XCTAssertEqual(browser.tabs.count, 2)
        XCTAssertFalse(browser.tabs.contains { $0 === tab })
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        activationPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let previous = (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.addressLine)
        restorePreferences = {
            (prefs.defaultSidebar, prefs.usesTabGroups, prefs.splitView, prefs.listsPins, prefs.roomyTabs, prefs.addressLine) = previous
        }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.prefs.defaultSidebar = true
        browser.prefs.usesTabGroups = false
        browser.prefs.splitView = false
        browser.prefs.listsPins = false
        browser.prefs.roomyTabs = false
        // The address bar on top of the column would take rowPoint(0)'s press.
        browser.prefs.addressLine = false
        for word in ["one", "two", "three"] {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "about:blank#\(word)")!, title: word)
        }
        return browser
    }

    private func makeWindow(_ browser: Browser) -> NSWindow {
        makeWindow(root: SideBar(browser: browser, prefs: browser.prefs), width: browser.prefs.sideWidth, height: 500)
    }

    /// `unseen`: clear and passed over by the pointer before it is ordered
    /// in, in case macOS pulls it back onto a screen.
    private func makeWindow<V: View>(root: V, width: CGFloat = 250, height: CGFloat = 40, unseen: Bool = false) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        if unseen {
            window.alphaValue = 0
            window.ignoresMouseEvents = true
        }
        window.contentView = NSHostingView(rootView: root)
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    private func makeStripWindow(_ browser: Browser) -> NSWindow {
        makeWindow(root: TabBar(browser: browser), width: 900, height: Shared.prefs.defaultLayout.strip)
    }

    /// The middle of a pill in the 900-point strip of three tabs: each is
    /// about 180 points wide, the first starting after the window's lights.
    private func pillPoint(_ index: Int) -> NSPoint {
        NSPoint(x: 195 + CGFloat(index) * 185, y: Shared.prefs.defaultLayout.strip / 2)
    }

    private func rowPoint(_ index: Int, in window: NSWindow) -> NSPoint {
        NSPoint(x: 70, y: window.frame.height - Shared.prefs.defaultLayout.strip - 14 - CGFloat(index) * 30)
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }

    /// As PinStuckTests posts: to this app alone, taken off the queue here.
    private func post(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow) async throws {
        NSApp.postEvent(try event(type, at: point, in: window), atStart: false)
        // Until this one is through, however many are queued before it:
        // what earlier tests left on the queue (their windows' AppKit events,
        // forty and more by this point of a full run) ran past a count of
        // twenty, and the press was never sent.
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline {
            guard let queued = NSApp.nextEvent(matching: .any, until: Date(timeIntervalSinceNow: 0.2),
                                               inMode: .default, dequeue: true) else { break }
            NSApp.sendEvent(queued)
            if queued.type == type, queued.window === window { break }
        }
        try await Task.sleep(for: .milliseconds(30))
    }

    private func send(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, clicks: Int = 1) async throws {
        // Through the app, as a real click comes: its local event monitors
        // see it, TabClick's among them, which reads a double-click's count
        // from the press (idea 1216). Straight to the window, they never did.
        NSApp.sendEvent(try event(type, at: point, in: window, clicks: clicks))
        try await Task.sleep(for: .milliseconds(30))
    }

    private func event(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, clicks: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
    }
}

private struct ControlsFixture: View {
    let select: () -> Void
    let mute: () -> Void
    let close: () -> Void
    @State private var selected = false

    var body: some View {
        HStack(spacing: 0) {
            Text("Tab").frame(width: 185, height: 40)
                .contentShape(Rectangle())
                .modifier(TabPress(enabled: true, active: false, selected: $selected, act: select))
            Button(action: mute) { Text("Mute").frame(width: 35, height: 40) }
                .buttonStyle(.plain)
            Color.clear.frame(width: 30, height: 40)
        }
        .overlay(alignment: .trailing) {
            Color.clear.frame(width: 30, height: 40).contentShape(Rectangle()).onTapGesture(perform: close)
        }
    }
}
