import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A week to try Lun as the default browser (DefaultForAWeek.swift), from
/// the welcome's button to the card and what is answered on it, over a
/// made-up Mac with a clock of its own (DefaultBrowserStandIn). Each case in
/// a settings suite of its own. This Mac's default browser is never asked
/// for.
@MainActor
final class DefaultForAWeekTests: XCTestCase {
    private typealias Handler = DefaultForAWeek.Handler

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let safari = Handler(id: "com.example.safari", path: "/Applications/Safari.app", name: "Safari")
    private let day: TimeInterval = 86_400
    private var suite = ""
    private var store: UserDefaults!
    private var mac: DefaultBrowserStandIn!
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var front: Browser?
    private var restore: (() -> Void)?

    override func setUp() async throws {
        try await super.setUp()
        suite = "com.lunbrowser.lun.test.default-week-\(getpid())-\(UUID().uuidString)"
        store = UserDefaults(suiteName: suite)
        mac = DefaultBrowserStandIn(clock: Date(timeIntervalSinceReferenceDate: 800_000_000))
        mac.had(safari)
        mac.agrees = true
        front = Front.shared.browser
        Updater.shared.setStageForTest(.none)
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        Front.shared.set(front)
        front = nil
        for browser in browsers { browser.closeAll() }
        browsers.removeAll()
        Updater.shared.setStageForTest(.none)
        restore?()
        restore = nil
        store.removePersistentDomain(forName: suite)
        store = nil
        mac = nil
        try await super.tearDown()
    }

    /// Lun opened, an hour ago unless told otherwise.
    private func launch(_ past: TimeInterval = 3600) -> DefaultForAWeek {
        let week = DefaultForAWeek(mac: mac, store: store)
        week.start()
        mac.pass(past)
        return week
    }

    /// Lun opened, and made the default from the welcome.
    private func tried() -> DefaultForAWeek {
        let week = launch()
        week.tryLun { _ in }
        return week
    }

    private func window(privately: Bool = false, popup: Bool = false, sidebar: Bool = true) -> Browser {
        var record = WindowRecord()
        record.sidebar = sidebar
        let browser = Browser(record: record, websitePopup: popup, privately: privately)
        browsers.append(browser)
        return browser
    }

    // MARK: - noted

    func testTheBrowserThereWasIsNotedBeforeMacOSIsAsked() throws {
        mac.agrees = nil
        let week = launch()
        XCTAssertEqual(week.previous, safari, "there is one to go back to")
        var heard: [Bool] = []
        week.tryLun { heard.append($0) }
        XCTAssertEqual(mac.asked, [Bundle.main.bundleURL])
        XCTAssertNil(week.note, "nothing starts while macOS's dialog is up")
        // The dialog is up for a day: the week is counted from its answer.
        mac.pass(day)
        mac.answer(true)
        XCTAssertEqual(heard, [true])
        XCTAssertEqual(week.note, DefaultForAWeek.Note(had: safari, since: mac.now))
        XCTAssertNil(week.card)
        XCTAssertNil(week.previous, "Lun is the default: nothing to offer a week from")
    }

    func testRefusedByMacOSStartsNothing() {
        mac.agrees = false
        let week = launch()
        var heard: [Bool] = []
        week.tryLun { heard.append($0) }
        XCTAssertEqual(heard, [false])
        XCTAssertNil(week.note)
        XCTAssertNil(store.object(forKey: DefaultForAWeek.key))
        XCTAssertEqual(week.previous, safari, "and it can be tried again")
        // Made the default later, from Settings: that starts no week.
        mac.opens = DefaultBrowserStandIn.lun
        mac.pass(30 * day)
        XCTAssertNil(week.card)
    }

    func testNoBrowserToGoBackToIsNoWeek() {
        let openers: [Handler?] = [nil, DefaultBrowserStandIn.lun, Handler(id: Store.devIdentifier, path: "/tmp/Lun.app", name: "Lun")]
        for opener in openers {
            mac.opens = opener
            let week = launch()
            XCTAssertNil(week.previous, opener?.id ?? "unknown")
            week.tryLun { _ in }
            XCTAssertNil(week.note, opener?.id ?? "unknown")
        }
    }

    /// Nobody coming from Arc is asked, a week later, whether they want a
    /// closed browser back. Lun is made the default all the same.
    func testArcHasClosedAndIsNoBrowserToGoBackTo() {
        mac.opens = Handler(id: "company.thebrowser.Browser", path: "/Applications/Arc.app", name: "Arc")
        let week = launch()
        XCTAssertNil(week.previous)
        var ours: Bool?
        week.tryLun { ours = $0 }
        XCTAssertEqual(ours, true)
        XCTAssertNil(week.note)
        mac.pass(8 * day)
        XCTAssertNil(week.card)
        XCTAssertFalse(week.over)

        mac.opens = Handler(id: "company.thebrowser.dia", path: "/Applications/Dia.app", name: "Dia")
        XCTAssertEqual(week.previous?.name, "Dia")
    }

    // MARK: - seven days

    func testTheCardComesAfterSevenDaysAndNotBefore() {
        let week = tried()
        mac.pass(7 * day - 1)
        XCTAssertNil(week.card, "not yet seven")
        mac.pass(1)
        XCTAssertEqual(week.card, safari)
        mac.pass(30 * day)
        XCTAssertEqual(week.card, safari, "up until it is answered")
    }

    func testNotInTheFirstMomentsOfALaunch() {
        _ = tried()
        // Lun closed over day seven, and opened again on day ten.
        mac.pass(10 * day)
        let week = launch(0)
        XCTAssertEqual(week.note?.had, safari, "the note is kept between launches")
        XCTAssertNil(week.card)
        week.look()
        mac.pass(DefaultForAWeek.settling - 1)
        XCTAssertNil(week.card, "you opened Lun for something else")
        mac.pass(1)
        XCTAssertEqual(week.card, safari)
    }

    func testChangedByHandMeanwhile() {
        let week = tried()
        mac.pass(3 * day)
        mac.opens = safari
        // Back in Lun, as its activation has it look.
        week.look()
        XCTAssertNil(week.note)
        XCTAssertNil(store.object(forKey: DefaultForAWeek.key))
        // Lun again, from Settings: no week.
        mac.opens = DefaultBrowserStandIn.lun
        mac.pass(30 * day)
        XCTAssertNil(week.card)
    }

    func testChangedByHandWhileTheCardIsUp() {
        let week = tried()
        mac.pass(8 * day)
        XCTAssertNotNil(week.card)
        mac.opens = safari
        week.look()
        XCTAssertNil(week.card)
        XCTAssertNil(week.note)
    }

    func testMacOSNotSayingIsNoNews() {
        let week = tried()
        mac.pass(8 * day)
        mac.opens = nil
        week.look()
        XCTAssertEqual(week.card, safari)
        XCTAssertNotNil(week.note)
    }

    func testTheOldBrowserDeleted() {
        let week = tried()
        mac.installed = []
        mac.pass(8 * day)
        XCTAssertNil(week.card, "nothing to go back to")
        XCTAssertNil(week.note)
        XCTAssertNil(store.object(forKey: DefaultForAWeek.key))
    }

    // MARK: - answered

    func testKept() {
        let week = tried()
        mac.pass(7 * day)
        week.keep()
        XCTAssertNil(week.card)
        XCTAssertNil(week.note)
        XCTAssertEqual(mac.asked.count, 1, "macOS is asked nothing to keep Lun")
        mac.pass(30 * day)
        XCTAssertNil(week.card)
        XCTAssertNil(launch().card, "nor at the next launch")
    }

    func testGoneBack() {
        let week = tried()
        mac.pass(7 * day)
        var said: [String] = []
        week.goBack { said.append($0) }
        XCTAssertEqual(mac.asked.last?.path, safari.path)
        XCTAssertEqual(mac.opens, safari)
        XCTAssertEqual(said, ["Links open in Safari again. Change it in Settings › General."])
        XCTAssertNil(week.card)
        XCTAssertNil(week.note)
    }

    func testGoingBackRefusedThereEndsItAsWell() {
        let week = tried()
        mac.pass(7 * day)
        mac.agrees = nil
        var said: [String] = []
        week.goBack { said.append($0) }
        XCTAssertNil(week.card, "gone while macOS asks")
        week.goBack { said.append($0) }
        XCTAssertEqual(mac.asked.count, 2, "and asked once")
        mac.answer(false)
        XCTAssertEqual(said, [DefaultForAWeek.stayed])
        XCTAssertEqual(mac.opens, DefaultBrowserStandIn.lun)
        mac.pass(30 * day)
        XCTAssertNil(week.card)
    }

    func testGoingBackToABrowserDeletedUnderTheCard() {
        let week = tried()
        mac.pass(7 * day)
        mac.installed = []
        var said: [String] = []
        week.goBack { said.append($0) }
        XCTAssertEqual(mac.asked.count, 1)
        XCTAssertEqual(said, [DefaultForAWeek.stayed])
    }

    func testNeverTwice() {
        let week = tried()
        mac.pass(7 * day)
        week.goBack { _ in }
        // The welcome opened again from the menu: it promises nothing now,
        // and its button starts nothing.
        XCTAssertNil(week.previous)
        week.tryLun { _ in }
        XCTAssertEqual(mac.opens, DefaultBrowserStandIn.lun)
        XCTAssertNil(week.note)
        mac.pass(30 * day)
        XCTAssertNil(week.card)
    }

    // MARK: - where it is

    func testInTheWindowInFrontAndNeverAPrivateOneOrAPopup() {
        let one = window(), two = window(), shy = window(privately: true), popup = window(popup: true)
        Front.shared.set(shy)
        let week = tried()
        mac.pass(7 * day)
        XCTAssertNotNil(week.card)
        XCTAssertTrue(browsers.allSatisfy { week.shown(in: $0) == nil }, "a private window alone in front has none")
        Front.shared.set(one)
        XCTAssertEqual(browsers.map { week.shown(in: $0) != nil }, [true, false, false, false])
        Front.shared.set(two)
        XCTAssertEqual(browsers.map { week.shown(in: $0) != nil }, [false, true, false, false])
        // Neither takes it from the window it is in.
        for other in [shy, popup] {
            Front.shared.set(other)
            XCTAssertEqual(browsers.map { week.shown(in: $0) != nil }, [false, true, false, false])
        }
    }

    func testTheUpdateCardFirst() {
        let prefs = Shared.prefs
        let before = (prefs.showsUpdateReady, prefs.updateHiddenBuild)
        restore = { (prefs.showsUpdateReady, prefs.updateHiddenBuild) = before }
        prefs.showsUpdateReady = true
        prefs.updateHiddenBuild = 0
        let one = window()
        Front.shared.set(one)
        let week = tried()
        mac.pass(7 * day)
        XCTAssertEqual(week.shown(in: one), safari)
        Updater.shared.setStageForTest(.ready(Updater.Release(
            version: "9.9", build: 900, archive: URL(fileURLWithPath: "/dev/null"), dmg: URL(fileURLWithPath: "/dev/null"),
            sha256: nil, notes: nil, minimumSystemVersion: nil)))
        XCTAssertNil(week.shown(in: one))
        prefs.updateHiddenBuild = 900
        XCTAssertEqual(week.shown(in: one), safari, "back once the update is put away")
    }

    // MARK: - what stays on this Mac

    /// Neither in the settings file nor in what Sync with iCloud sends: both
    /// name what they take, and the note is in neither.
    func testTheNoteStaysOnThisMac() throws {
        for key in [DefaultForAWeek.key, DefaultForAWeek.overKey] {
            XCTAssertFalse(SettingsFile.keys.contains(key), key)
        }
        let week = DefaultForAWeek(mac: mac, store: Store.settings)
        defer { week.note = nil }
        week.start()
        week.tryLun { _ in }
        XCTAssertNotNil(Store.settings.data(forKey: DefaultForAWeek.key))
        let file = try SettingsFile.data(Preferences(), shortcuts: ShortcutStore())
        XCTAssertFalse(String(decoding: file, as: UTF8.self).contains("default.week"))
        let shared = Mirror(reflecting: SharedSettings(engine: "", custom: "", suggest: "", look: "")).children.compactMap(\.label)
        XCTAssertFalse(shared.contains { $0.lowercased().contains("default") }, "\(shared)")
    }

    /// Whoever presses the button in a test world, the real Mac isn't asked.
    func testATestWorldNeverReachesTheRealMac() {
        XCTAssertTrue(DefaultForAWeek.shared.mac is DefaultBrowserStandIn)
        var answers: [Bool] = []
        Links.becomeDefault { answers.append($0) }
        Links.makeDefault(URL(fileURLWithPath: "/nowhere/Safari.app")) { answers.append($0) }
        XCTAssertEqual(answers, [false, false], "refused at once, with no dialog to wait for")
        XCTAssertNil(DefaultForAWeek.shared.note, "Settings' button starts no week")
    }

    // MARK: - its words, and drawn

    func testABrowserAsPeopleSayIt() {
        let said = ["Safari": "Safari", "Google Chrome": "Chrome", "Google Chrome Canary": "Chrome Canary",
                    "Microsoft Edge": "Edge", "Brave Browser": "Brave", "Firefox": "Firefox", "Browser": "Browser",
                    "DuckDuckGo": "DuckDuckGo"]
        for (name, short) in said { XCTAssertEqual(DefaultForAWeek.called(name), short, name) }
        XCTAssertEqual(DefaultForAWeek.backTitle(safari), "Go Back to Safari")
    }

    /// Its two answers pressed where they are drawn, in a column as wide as
    /// it starts out.
    func testItsAnswersArePressed() async throws {
        var kept = 0, back = 0
        let card = DefaultWeekCard(had: safari, size: 13, keep: { kept += 1 }, goBack: { back += 1 })
        let window = show(card.frame(width: Metrics.side - 2 * Metrics.sideInset), size: nil)
        try await Task.sleep(for: .milliseconds(250))
        try await click(NSPoint(x: 40, y: 18), in: window)
        XCTAssertEqual([kept, back], [1, 0])
        try await click(NSPoint(x: 140, y: 18), in: window)
        XCTAssertEqual([kept, back], [1, 1])
    }

    /// A browser with a long name leaves it out of the button rather than
    /// make the card taller; as narrow as the column goes, one answer is
    /// under the other.
    func testItFitsItsColumn() {
        let long = Handler(id: "com.example.fox", path: "/Applications/Fox.app", name: "Firefox Developer Edition")
        func height(_ had: Handler, _ column: CGFloat) -> CGFloat {
            NSHostingView(rootView: DefaultWeekCard(had: had, size: 13, keep: {}, goBack: {})
                .frame(width: column - 2 * Metrics.sideInset)).fittingSize.height
        }
        XCTAssertEqual(height(long, Metrics.side), height(safari, Metrics.side), accuracy: 0.5)
        XCTAssertGreaterThan(height(long, Metrics.sideMin), height(long, Metrics.side) + 15)
    }

    /// The column and the strip: something new in both once the week is
    /// over, and the column as it was once it is answered.
    func testDrawnInTheColumnAndTheStrip() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.sideHides, prefs.sidePosition)
        restore = { (prefs.defaultSidebar, prefs.sideHides, prefs.sidePosition) = before }
        prefs.sideHides = false
        prefs.sidePosition = .left
        let week = DefaultForAWeek.shared
        let stand = try XCTUnwrap(week.mac as? DefaultBrowserStandIn)
        let was = (stand.opens, stand.installed, week.launched)
        defer {
            week.note = nil
            week.look()
            (stand.opens, stand.installed, week.launched) = was
        }

        for sidebar in [true, false] {
            prefs.defaultSidebar = sidebar
            let browser = window(sidebar: sidebar)
            browser.welcoming = false
            browser.folded = false
            if week.launched == nil { week.start() }
            week.launched = .distantPast
            Front.shared.set(browser)
            let view = sidebar ? AnyView(SideBar(browser: browser, prefs: prefs, onDrag: { _ in }))
                : AnyView(TabBar(browser: browser))
            let shown = show(view.background(Palette.ground),
                             size: sidebar ? NSSize(width: Metrics.side, height: 400) : NSSize(width: 900, height: prefs.defaultLayout.strip))
            let none = try await picture(shown)
            stand.had(safari)
            stand.opens = DefaultBrowserStandIn.lun
            week.note = DefaultForAWeek.Note(had: safari, since: Date().addingTimeInterval(-8 * day))
            week.look()
            let card = try await picture(shown)
            XCTAssertGreaterThan(differs(none, card), 40, sidebar ? "the card" : "the pill")
            week.note = nil
            week.look()
            let gone = try await picture(shown)
            XCTAssertEqual(differs(none, gone), 0, sidebar ? "the column as it was" : "the strip as it was")
        }
    }

    /// Off every screen, never activated.
    private func show<V: View>(_ view: V, size: NSSize?) -> NSWindow {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        let size = size ?? host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    private func click(_ point: NSPoint, in window: NSWindow) async throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(40))
        }
        try await Task.sleep(for: .milliseconds(60))
    }

    private func picture(_ window: NSWindow) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(600))
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    private func differs(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Int {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return .max }
        var count = 0
        for y in 0..<a.pixelsHigh {
            for x in 0..<a.pixelsWide {
                guard let p = a.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = b.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent)
                    + abs(p.blueComponent - q.blueComponent) > 0.06 { count += 1 }
            }
        }
        return count
    }
}
