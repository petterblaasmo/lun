import AppKit
import SwiftUI
import XCTest
@testable import Search

/// History's list and the search over it, as its page has them, in a window
/// far off every screen, with the clicks and the keys a test gives it.
/// For HistoryRowsTests and HistoryLinksTests.
@MainActor
final class HistoryStage {
    static let size = NSSize(width: 700, height: 480)

    private struct Page: View {
        @ObservedObject var listing: HistoryListing
        @ObservedObject var typed: Typed
        let source: any HistorySource
        @FocusState private var hunting: Bool

        var body: some View {
            let asked = listing.asked(typed.words, of: source)
            VStack(spacing: 0) {
                Hunt(text: $typed.words, prompt: "Search", focus: $hunting)
                    .onKeyPress(keys: [.downArrow]) { _ in listing.enter() ? .handled : .ignored }
                    .frame(height: 40)
                HistoryRows(listing: listing)
            }
            .onAppear { hunting = true }
            .task(id: asked) { await listing.show(asked, of: source) }
            .onChange(of: listing.toSearch) { _, _ in hunting = true }
        }
    }

    final class Typed: ObservableObject { @Published var words = "" }

    let listing = HistoryListing()
    let typed = Typed()
    let window: NSWindow
    private let dark: Bool

    var pick: HistoryPick { listing.picking.pick }
    var chosen: [String] { listing.chosen.map(\.key) }
    var hasKeys: Bool { window.firstResponder is HistoryKeys.Catch }

    init(_ source: any HistorySource, browser: Browser? = nil, dark: Bool = false) {
        _ = NSApplication.shared
        _ = TabClick.watching
        self.dark = dark
        listing.browser = browser
        window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: Self.size),
                          styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = NSHostingView(rootView: Page(listing: listing, typed: typed, source: source)
            .environment(\.asTab, true).environment(\.asksSitesForIcons, false)
            .frame(width: Self.size.width, height: Self.size.height, alignment: .top).background(Palette.ground))
        window.orderFrontRegardless()
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
    }

    func close() {
        TabClick.forget()
        window.contentView = nil
        window.close()
    }

    /// The first pages are in and drawn.
    func listed() async throws {
        try await wait("the list") { listing.settled || listing.order.count >= HistoryListing.stretch }
        try await Task.sleep(for: .milliseconds(200))
    }

    func wait(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<300 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("timed out: \(what)")
    }

    /// The middle of the `n`th row, `x` in from its left end, with the list
    /// at its top and all of it one day.
    func row(_ n: Int, _ x: CGFloat) -> NSPoint {
        let heading = NSHostingView(rootView: ListHeading("Today", detail: "Tuesday")).fittingSize.height + 4
        return NSPoint(x: x, y: Self.size.height - 40 - heading - Metrics.pageRow * (CGFloat(n) + 0.5))
    }

    /// The app on an event of no button: a middle button's from an earlier
    /// test is the one MiddleClick judges by until another is taken off the
    /// queue, and what is given straight to a window never is.
    private func forgetLastEvent() throws {
        NSApp.postEvent(try XCTUnwrap(NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0
        )), atStart: true)
        _ = NSApp.nextEvent(matching: .applicationDefined, until: .distantPast, inMode: .default, dequeue: true)
    }

    func click(_ point: NSPoint, _ held: NSEvent.ModifierFlags = []) async throws {
        try forgetLastEvent()
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: held, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            ))
            // Handed straight to the window, it passes no monitor.
            TabClick.note(event)
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(40))
        }
        try await Task.sleep(for: .milliseconds(60))
    }

    /// The middle button. Its number comes only from a CGEvent, which can't
    /// say where in a window off every screen it is: which view takes it is
    /// asked, and that view's own part done (as IconColumnTests').
    func middle(_ point: NSPoint) async throws {
        let made = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center))
        NSApp.postEvent(try XCTUnwrap(NSEvent(cgEvent: made)), atStart: true)
        _ = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true)
        let taker = try XCTUnwrap(window.contentView?.hitTest(point) as? MiddleClick.Catch, "the row takes the middle button")
        try forgetLastEvent()
        taker.act()
        try await Task.sleep(for: .milliseconds(60))
    }

    /// The titles in the `n`th row's right-click menu, as the window makes it,
    /// never shown.
    func menu(_ n: Int) throws -> [String] {
        let point = row(n, 300)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        var view = window.contentView?.hitTest(point)
        while let here = view {
            if let menu = here.menu(for: event) {
                menu.update()
                return menu.items.filter { !$0.isSeparatorItem }.map(\.title)
            }
            view = here.superview
        }
        return []
    }

    enum Key: UInt16 {
        case down = 125, up = 126, delete = 51, escape = 53, space = 49, enter = 36, end = 119, home = 115
        var characters: String {
            switch self {
            case .down: "\u{F701}"
            case .up: "\u{F700}"
            case .delete: "\u{7F}"
            case .escape: "\u{1B}"
            case .space: " "
            case .enter: "\r"
            case .end: "\u{F72B}"
            case .home: "\u{F729}"
            }
        }
    }

    func press(_ key: Key, _ held: NSEvent.ModifierFlags = []) async throws {
        let arrow: NSEvent.ModifierFlags = [.up, .down, .end, .home].contains(key) ? [.numericPad, .function] : []
        window.sendEvent(try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: held.union(arrow), timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: key.characters,
            charactersIgnoringModifiers: key.characters, isARepeat: false, keyCode: key.rawValue
        )))
        try await Task.sleep(for: .milliseconds(80))
    }

    /// The list's scroll view, not the field's own.
    var scroll: NSScrollView? {
        func all(_ view: NSView) -> [NSScrollView] { [view as? NSScrollView].compactMap { $0 } + view.subviews.flatMap(all) }
        return window.contentView.map(all)?.max { $0.frame.height < $1.frame.height }
    }

    func pixels() throws -> Data {
        let view = try XCTUnwrap(window.contentView)
        view.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    /// LUN_PICTURES keeps the picture.
    func keep(_ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"] else { return }
        try pixels().write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }
}
