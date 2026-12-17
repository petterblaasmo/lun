import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// The two pages a swipe between spaces has in sight, the window's colour
/// going from the one's to the other's as the rows do, and where the mark
/// on the space buttons stands on the way. A step of the swipe draws the
/// colour and the mark again, and no row of tabs.
///
/// SEARCH_RENDER_DIR, when set, keeps the pictures there as PNGs.
@MainActor
final class SwipeBlendTests: XCTestCase {
    private var browser: Browser!
    private var ids: [UUID] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        // Whatever the Mac running this has on, or is short of.
        let light = Store.settings.object(forKey: Motion.lightKey)
        Motion.testReduceMotion = false
        Motion.testLowPower = false
        Store.settings.set(false, forKey: Motion.lightKey)
        browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let was = (prefs.usesSpaces, prefs.defaultSidebar, prefs.glass, prefs.spaceButtons, prefs.usesTabGroups, browser.spaces)
        restore = { [browser] in
            prefs.usesSpaces = was.0
            prefs.defaultSidebar = was.1
            prefs.glass = was.2
            prefs.spaceButtons = was.3
            prefs.usesTabGroups = was.4
            browser?.spaces = was.5
            Store.settings.set(light, forKey: Motion.lightKey)
        }
        prefs.usesSpaces = true
        prefs.defaultSidebar = true
        prefs.glass = false
        prefs.spaceButtons = true
        prefs.usesTabGroups = false
        ids = [browser.spaceID, UUID(), UUID(), UUID()]
        browser.spaces = [Space(id: ids[0], name: "One", colour: 1),
                          Space(id: ids[1], name: "Two", colour: 3),
                          Space(id: ids[2], name: "Three", colour: 0),
                          Space(id: ids[3], name: "Four", colour: 4)]
        browser.closeAll()
        browser.showRow([], active: nil, blank: true)
    }

    override func tearDown() {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        browser.spaceComing = nil
        browser.comingSlot = 0
        browser.spaceStep = 1
        browser.makingSpace = false
        browser.spaceSwipe = 0
        browser.closeAll()
        restore?()
        Motion.testReduceMotion = nil
        Motion.testLowPower = nil
        browser = nil
        super.tearDown()
    }

    private var page: CGFloat { SpaceSwipe.page(browser) }
    private var ends: SwipeEnds? { browser.swipeBlend.ends }
    private var toward: CGFloat { browser.swipeToward.value }
    private var lit: UUID? { browser.swipeBlend.lit }
    private var place: CGFloat? { ends?.place(toward, count: browser.spaces.count) }

    // MARK: - the pages in sight

    /// A quarter of the way to the next space, a quarter of its colour;
    /// brought back, this space's alone, and nothing under way.
    func testTheColourGoesWithTheRowsAndBack() {
        browser.spaceSwipe = -0.25 * page
        XCTAssertEqual(ends?.near, ids[0])
        XCTAssertEqual(ends?.far, ids[1])
        XCTAssertEqual(toward, 0.25, accuracy: 0.001)
        browser.spaceSwipe = -0.75 * page
        XCTAssertEqual(toward, 0.75, accuracy: 0.001)
        XCTAssertEqual(place ?? -1, 0.75, accuracy: 0.001)
        browser.spaceSwipe = 0
        XCTAssertNil(ends)
        XCTAssertEqual(toward, 0)
    }

    /// The button lit is the one more than half in sight; at half, still
    /// this one's. Turned round halfway, it is this one's again.
    func testTheSpaceMoreThanHalfInSight() {
        browser.spaceSwipe = -0.5 * page
        XCTAssertEqual(lit, ids[0])
        browser.spaceSwipe = -0.6 * page
        XCTAssertEqual(lit, ids[1])
        browser.spaceSwipe = -0.3 * page
        XCTAssertEqual(lit, ids[0])
        browser.spaceSwipe = 0
        XCTAssertNil(lit)
    }

    /// Going back, the space before fades in; turned round through where
    /// they started and on past a whole page, the pair is the next two.
    func testBackTurnedRoundAndOnPastAPage() {
        browser.switchSpace(to: ids[1])
        browser.spaceSwipe = 0.25 * page
        XCTAssertEqual(ends?.near, ids[0])
        XCTAssertEqual(ends?.far, ids[1])
        XCTAssertEqual(toward, 0.75, accuracy: 0.001)
        browser.spaceSwipe = -0.25 * page
        XCTAssertEqual(ends?.near, ids[1])
        XCTAssertEqual(ends?.far, ids[2])
        XCTAssertEqual(toward, 0.25, accuracy: 0.001)
        browser.spaceSwipe = -1.375 * page
        XCTAssertEqual(ends?.near, ids[2])
        XCTAssertEqual(ends?.far, ids[3])
        XCTAssertEqual(place ?? -1, 2.375, accuracy: 0.001)
    }

    /// Before the first space nothing is drawn: its colour stays, and the
    /// mark stops at its button.
    func testNothingBeforeTheFirst() {
        browser.spaceSwipe = 0.3 * page
        XCTAssertEqual(ends?.near, ids[0])
        XCTAssertEqual(ends?.far, ids[0])
        XCTAssertEqual(place ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(lit, ids[0])
    }

    /// Past the last space the card for a new one comes, which has no
    /// colour: the last space's goes as the card comes, its button still
    /// the one marked. Back from the card, the colour comes back with the
    /// rows.
    func testTheCardForANewSpaceHasNoColour() {
        browser.switchSpace(to: ids[3])
        browser.spaceSwipe = -0.375 * page
        XCTAssertEqual(ends?.near, ids[3])
        XCTAssertNotNil(ends)
        XCTAssertNil(ends?.far)
        XCTAssertEqual(toward, 0.375, accuracy: 0.001)
        browser.spaceSwipe = -0.9 * page
        XCTAssertEqual(lit, ids[3])
        XCTAssertEqual(place ?? -1, 3, accuracy: 0.001)
        // All the way: the card alone, as it is once it is up.
        browser.spaceSwipe = -page
        XCTAssertNotNil(ends)
        XCTAssertNil(ends?.near)
        XCTAssertNil(ends?.far)
        browser.makingSpace = true
        browser.spaceSwipe = 0
        XCTAssertNil(ends)
        XCTAssertNil(browser.wash)
        // Two fingers back from it.
        browser.spaceSwipe = 0.25 * page
        XCTAssertEqual(ends?.near, ids[3])
        XCTAssertNotNil(ends)
        XCTAssertNil(ends?.far)
        XCTAssertEqual(toward, 0.75, accuracy: 0.001)
        XCTAssertEqual(lit, ids[3])
    }

    /// The card is drawn beside the last space only: two along from the
    /// one before it there is nothing, and the last space's colour stays.
    func testNoCardTwoAlong() {
        browser.switchSpace(to: ids[2])
        browser.spaceSwipe = -1.5 * page
        XCTAssertEqual(ends?.near, ids[3])
        XCTAssertEqual(ends?.far, ids[3])
    }

    /// A space from further along slides in beside this one (⌃4): that is
    /// the one faded to, and the mark crosses the buttons between as the
    /// rows cover one page. Carried on past it, the space that lies there
    /// in order comes next, the mark turning back to its button.
    func testSpaceFromFurtherAlong() {
        browser.spaceComing = ids[3]
        browser.comingSlot = 1
        // Told once both are, as the slide sets off (SpaceSwipe.glide).
        browser.swipeShown()
        XCTAssertEqual(ends?.near, ids[0])
        XCTAssertEqual(ends?.far, ids[3])
        XCTAssertEqual(toward, 0)
        browser.spaceSwipe = -0.25 * page
        XCTAssertEqual(ends?.far, ids[3])
        XCTAssertEqual(place ?? -1, 0.75, accuracy: 0.001)
        // In place, and not taken yet: its colour whole.
        browser.spaceSwipe = -page
        XCTAssertEqual(ends?.near, ids[3])
        XCTAssertEqual(toward, 0)
        browser.spaceSwipe = -1.625 * page
        XCTAssertEqual(ends?.near, ids[3])
        XCTAssertEqual(ends?.far, ids[2])
        XCTAssertEqual(lit, ids[2])
        XCTAssertEqual(place ?? -1, 2.375, accuracy: 0.001)
    }

    /// The space taken while its rows are still on their way (a click
    /// mid-slide): the same two colours, as much of each.
    func testTakenMidSlideTheColourStays() {
        browser.spaceComing = ids[1]
        browser.comingSlot = 1
        browser.spaceSwipe = -0.625 * page
        XCTAssertEqual(SwipeWeight.weight(.far, toward: toward, under: 0), 0.625, accuracy: 0.001)
        SpaceSwipe.shared.land(browser)
        XCTAssertEqual(browser.spaceID, ids[1])
        XCTAssertEqual(ends?.near, ids[0])
        XCTAssertEqual(ends?.far, ids[1])
        XCTAssertEqual(toward, 0.625, accuracy: 0.001)
    }

    /// However slowly the fingers go, the colour is told no more than 64
    /// times from one page to the next: each time is the washes drawn
    /// again, and there are no more shades than that between two of them.
    func testASlowSwipeTellsTheColourInSteps() {
        var told = 0
        let watch = browser.swipeToward.objectWillChange.sink { told += 1 }
        defer { watch.cancel() }
        for step in 1..<1000 { browser.spaceSwipe = -page * CGFloat(step) / 1000 }
        XCTAssertEqual(told, Int(SwipeToward.steps))
        XCTAssertEqual(toward, 1, "all but there: the next space's colour whole")
        XCTAssertEqual(ends?.far, ids[1])
    }

    /// A hair off its place (SpaceSwipe.land) is standing still: nothing
    /// told, where the washes would be made over for one frame.
    func testAHairOffIsStandingStill() {
        var told = 0
        let watch = browser.swipeBlend.objectWillChange.sink { told += 1 }
        defer { watch.cancel() }
        browser.spaceSwipe = SpaceSwipe.hair
        browser.spaceSwipe = 0
        XCTAssertEqual(told, 0)
        XCTAssertNil(ends)
    }

    /// In the bar across the top only the space above or below is drawn,
    /// one sliding in from further along on the side it comes from.
    func testInTheBarOnlyTheSpaceAboveOrBelow() {
        browser.prefs.defaultSidebar = false
        browser.spaceSwipe = -0.625 * page
        XCTAssertEqual(ends?.near, ids[0])
        XCTAssertEqual(ends?.far, ids[1])
        XCTAssertEqual(toward, 0.625, accuracy: 0.001)
        browser.spaceSwipe = -1.6 * page
        XCTAssertEqual(ends?.near, ids[1])
        XCTAssertEqual(ends?.far, ids[1])
        browser.spaceComing = ids[3]
        browser.spaceStep = 1
        browser.spaceSwipe = -0.5 * page
        XCTAssertEqual(ends?.far, ids[3])
        XCTAssertEqual(place ?? -1, 1.5, accuracy: 0.001)
    }

    /// Spaces off: nothing faded whatever the rows do.
    func testNothingWithSpacesOff() {
        browser.prefs.usesSpaces = false
        browser.spaceSwipe = -0.6 * page
        XCTAssertNil(ends)
    }

    /// With Reduce Motion, or a Mac short of power, the colour waits for
    /// the fingers to let go, as it always did: nothing is told a step.
    func testNothingWithReduceMotionOrLowPower() {
        var told = 0
        let watch = browser.swipeToward.objectWillChange.sink { told += 1 }
        defer { watch.cancel() }
        Motion.testReduceMotion = true
        browser.spaceSwipe = -0.6 * page
        XCTAssertNil(ends)
        // Asked as the rows set off: this swipe stays as it began.
        Motion.testReduceMotion = false
        browser.spaceSwipe = -0.65 * page
        XCTAssertNil(ends)
        browser.spaceSwipe = 0
        Store.settings.set(true, forKey: Motion.lightKey)
        Motion.testLowPower = true
        browser.spaceSwipe = -0.7 * page
        XCTAssertNil(ends)
        XCTAssertEqual(told, 0)
        browser.spaceSwipe = 0
        // Neither: whatever heat the Mac running this is in.
        Store.settings.set(false, forKey: Motion.lightKey)
        Motion.testLowPower = false
        browser.spaceSwipe = -0.8 * page
        XCTAssertEqual(ends?.far, ids[1])
    }

    /// What a page washes with: its space's look, as strongly as it asks,
    /// and nothing, at Subtle, for a space with none and for the card.
    func testWhatAPageWears() {
        browser.spaces[1].strength = .vivid
        browser.spaces[2].strength = .vivid
        XCTAssertEqual(SwipeEnds.worn(ids[1], in: browser.spaces).look, .colour(3))
        XCTAssertEqual(SwipeEnds.worn(ids[1], in: browser.spaces).strength, .vivid)
        XCTAssertNil(SwipeEnds.worn(ids[2], in: browser.spaces).look)
        XCTAssertEqual(SwipeEnds.worn(ids[2], in: browser.spaces).strength, .subtle)
        XCTAssertNil(SwipeEnds.worn(nil, in: browser.spaces).look)
        // A space taken away under the fingers: nothing, not a crash.
        XCTAssertNil(SwipeEnds.worn(UUID(), in: browser.spaces).look)
    }

    /// The two together cover what is under them as much as one would, all
    /// the way: halfway between two spaces as strong as each is, the colour
    /// is no thinner. From a space with a colour to one without, it thins
    /// evenly.
    func testTheTwoTogetherCoverAsOne() {
        for cover in [0.07, 0.3, 0.4] {
            for step in 0...10 {
                let t = CGFloat(step) / 10
                let near = cover * SwipeWeight.weight(.near, toward: t, under: cover)
                let far = cover * SwipeWeight.weight(.far, toward: t, under: cover)
                // What shows of the ground under both.
                XCTAssertEqual((1 - near) * (1 - far), 1 - cover, accuracy: 0.0001, "\(cover) at \(t)")
                // And of the near one, under the far.
                XCTAssertEqual(near * (1 - far), cover * Double(1 - t), accuracy: 0.0001)
            }
        }
        XCTAssertEqual(SwipeWeight.weight(.near, toward: 0.25, under: 0), 0.75, accuracy: 0.0001)
        XCTAssertEqual(SwipeWeight.weight(nil, toward: 0.25, under: 0.3), 1)
        XCTAssertEqual(SwipeWeight.weight(.near, toward: 1, under: 1), 0)
    }

    // MARK: - what a step draws

    /// A whole window, tabs in every space: carried from the first space
    /// to the second and halfway to the third, a step a frame, the washes
    /// and the mark follow, and no row of tabs, no map of the spaces, no
    /// column, bar or window is made again.
    func testAStepOfTheSwipeRedrawsNoTabRow() async throws {
        Bench.bodies = [:]
        let window = try await whole()
        // Counted at all: the column, its rows and the map were made.
        for name in ["row", "map", "sidebar", "content"] { XCTAssertGreaterThan(Bench.bodies[name, default: 0], 0, name) }
        Bench.bodies = [:]
        var sends = 0, told = 0
        let watch = browser.objectWillChange.sink { _ in sends += 1 }
        let fades = browser.swipeToward.objectWillChange.sink { _ in told += 1 }
        defer { watch.cancel(); fades.cancel() }
        let steps = 90
        for step in 1...steps {
            browser.spaceSwipe = -1.5 * page * CGFloat(step) / CGFloat(steps)
            drain(window)
        }
        XCTAssertEqual(ends?.near, ids[1])
        XCTAssertEqual(toward, 0.5, accuracy: 0.001)
        XCTAssertEqual(sends, 0, "the window is told nothing")
        XCTAssertGreaterThan(told, steps / 2, "the washes and the mark are")
        XCTAssertLessThanOrEqual(told, steps)
        for name in ["row", "map", "sidebar", "window", "content", "app", "bar", "tabbar"] {
            XCTAssertEqual(Bench.bodies[name, default: 0], 0, "\(name) made again in \(steps) steps: \(Bench.bodies)")
        }
        // And back to rest: still none.
        for step in (0..<steps).reversed() {
            browser.spaceSwipe = -1.5 * page * CGFloat(step) / CGFloat(steps)
            drain(window)
        }
        XCTAssertNil(ends)
        XCTAssertEqual(Bench.bodies["row", default: 0], 0, "\(Bench.bodies)")
    }

    // MARK: - what is drawn

    /// The wash over the ground, a step at a time between a blue space and
    /// an orange one: at each end the space's own wash exactly, and between
    /// them each step a little less blue and a little more orange.
    func testTheWashGoesFromOneColourToTheOther() throws {
        for dark in [false, true] {
            let host = show(Watching(browser: browser) { browser in ZStack { Palette.frame; SpaceWash(browser) } },
                            width: 120, height: 60, dark: dark)
            let one = try colour(host)
            var seen: [(r: Double, b: Double)] = []
            for step in 1..<8 {
                browser.spaceSwipe = -page * CGFloat(step) / 8
                seen.append(try colour(host))
            }
            // In place, not taken yet, and then taken.
            browser.spaceComing = ids[1]
            browser.comingSlot = 1
            browser.spaceSwipe = -page
            let arrived = try colour(host)
            SpaceSwipe.shared.land(browser)
            browser.spaceSwipe = 0
            let two = try colour(host)
            XCTAssertEqual(arrived.r, two.r, accuracy: 0.004, "dark \(dark)")
            XCTAssertEqual(arrived.b, two.b, accuracy: 0.004, "dark \(dark)")
            XCTAssertGreaterThan(one.b - one.r, two.b - two.r + 0.03, "blue, then orange (dark \(dark))")
            let all = [one] + seen + [two]
            for (before, after) in zip(all, all.dropFirst()) {
                XCTAssertLessThan(after.b - after.r, before.b - before.r + 0.002, "dark \(dark): \(all)")
            }
            browser.switchSpace(to: ids[0])
            close(host)
        }
    }

    /// Two spaces of one colour: the wash stays exactly as it is all the
    /// way, with nothing faded out and in again halfway.
    func testTheSameColourOnBothSidesStaysAsItIs() throws {
        browser.spaces[1].colour = 1
        let host = show(Watching(browser: browser) { browser in ZStack { Palette.frame; SpaceWash(browser) } },
                        width: 120, height: 60, dark: true)
        defer { close(host) }
        let one = try colour(host)
        for step in 1..<8 {
            browser.spaceSwipe = -page * CGFloat(step) / 8
            let now = try colour(host)
            XCTAssertEqual(now.r, one.r, accuracy: 0.002, "step \(step)")
            XCTAssertEqual(now.b, one.b, accuracy: 0.002, "step \(step)")
        }
    }

    /// The wash is on the icon of the space on screen, and passes from icon
    /// to icon with the rows, squeezed or not: each as strong as its space
    /// is in sight.
    func testTheMarkGoesWithTheRows() async throws {
        // Four spaces and the +, 22 wide, 2 between: a button every 24 points.
        let width: CGFloat = 118
        let host = show(SpaceButtons(browser: browser, squeezes: true).frame(width: width, height: 26).background(Color.white),
                        width: width, height: 26, dark: false)
        try await Task.sleep(for: .milliseconds(200))
        defer { close(host) }
        var seen: [(first: CGFloat, second: CGFloat, drawn: (first: CGFloat, second: CGFloat), what: String, line: UInt)] = []
        func check(_ first: CGFloat, _ second: CGFloat, _ what: String, line: UInt = #line) throws {
            seen.append((first, second, (try wash(host, at: 11), try wash(host, at: 35)), what, line))
        }
        try check(1, 0, "at rest")
        browser.spaceSwipe = -0.25 * page
        try check(0.75, 0.25, "a quarter of the way")
        browser.spaceSwipe = -0.75 * page
        try check(0.25, 0.75, "three quarters of the way")
        browser.spaceComing = ids[1]
        browser.comingSlot = 1
        browser.spaceSwipe = -page
        try check(0, 1, "there, before it is taken")
        SpaceSwipe.shared.land(browser)
        browser.spaceSwipe = 0
        try await Task.sleep(for: .milliseconds(400))
        try check(0, 1, "and after")
        // Each against its own at full strength: the first's at rest, the
        // second's once it is taken.
        let whole = (first: try XCTUnwrap(seen.first).drawn.first, second: try XCTUnwrap(seen.last).drawn.second)
        XCTAssertGreaterThan(whole.first, 0.05, "the first's wash is drawn")
        XCTAssertGreaterThan(whole.second, 0.05, "the second's wash is drawn")
        for step in seen {
            XCTAssertEqual(step.drawn.first / whole.first, step.first, accuracy: 0.08, "\(step.what): the first", line: step.line)
            XCTAssertEqual(step.drawn.second / whole.second, step.second, accuracy: 0.08, "\(step.what): the second", line: step.line)
        }
    }

    /// For the eye: the column mid-swipe, as it was and as it is, light and
    /// dark, with and without glass, and the bar across the top. Kept in
    /// SEARCH_RENDER_DIR; nothing is asserted but that each was drawn.
    func testPicturesOfTheWay() async throws {
        guard let folder = ProcessInfo.processInfo.environment["SEARCH_RENDER_DIR"] else { throw XCTSkip("SEARCH_RENDER_DIR not set") }
        park()
        for (name, glass, sidebar) in [("column", false, true), ("glass", true, true), ("bar", false, false)] {
            browser.prefs.glass = glass
            browser.prefs.defaultSidebar = sidebar
            for dark in [false, true] {
                var strips: [(String, [NSBitmapImageRep])] = []
                for (label, blends) in [("before", false), ("after", true)] {
                    Motion.testReduceMotion = !blends
                    let ways = [("to orange", 0, 1.0), ("to none", 1, 1.0), ("back", 1, -1.0), ("to the card", 3, 1.0)]
                    for (way, from, to) in sidebar && !glass ? ways : [ways[0], ways[3]] {
                        var shots: [NSBitmapImageRep] = []
                        browser.spaceSwipe = 0
                        browser.switchSpace(to: ids[from])
                        let host = pictured(dark: dark)
                        try await Task.sleep(for: .milliseconds(350))
                        for step in 0...4 {
                            browser.spaceSwipe = -to * page * CGFloat(step) / 4 * (step == 4 ? 0.999 : 1)
                            try await Task.sleep(for: .milliseconds(120))
                            shots.append(try shot(host))
                        }
                        browser.spaceSwipe = 0
                        close(host)
                        strips.append(("\(label): \(way)", shots))
                    }
                }
                Motion.testReduceMotion = false
                let sheet = try XCTUnwrap(SwipeBlendTests.sheet(strips, dark: dark))
                try XCTUnwrap(sheet.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: folder).appendingPathComponent("swipe-\(name)-\(dark ? "dark" : "light").png"))
            }
        }
    }

    // MARK: - helpers

    /// Tabs in every space, so the map has rows to draw.
    private func park() {
        func tabs(_ space: Int) -> [Search.Tab] {
            (0..<5).map { n in
                let configuration = WKWebViewConfiguration()
                configuration.websiteDataStore = .nonPersistent()
                let tab = Tab(configuration: configuration)
                tab.restore(url: URL(string: "https://space\(space).example/\(n)")!, title: "\(browser.spaces[space].name) tab \(n)")
                return tab
            }
        }
        // A blank tab in front: no page to load while the steps are counted.
        browser.showRow(tabs(0), active: nil, blank: true)
        for space in 1..<ids.count { browser.parked[ids[space]] = Parked(tabs: tabs(space), active: nil) }
    }

    /// The whole window, as the app draws it, far off every screen.
    private func whole() async throws -> NSWindow {
        park()
        browser.folded = false
        browser.welcoming = false
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1100, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: ContentView(browser: browser))
        browser.window = window
        window.orderFrontRegardless()
        windows.append(window)
        for _ in 0..<3 {
            drain(window)
            try await Task.sleep(for: .milliseconds(250))
        }
        // The swipe set off and brought back once: what it builds the
        // first time (the map's pages) is built. Then until nothing is
        // being made any more.
        browser.spaceSwipe = -1
        drain(window)
        browser.spaceSwipe = 0
        var made = -1
        for _ in 0..<20 where made != Bench.bodies.values.reduce(0, +) {
            made = Bench.bodies.values.reduce(0, +)
            drain(window)
            try await Task.sleep(for: .milliseconds(250))
            drain(window)
        }
        return window
    }

    /// One turn of the run loop and a drawing of the window.
    private func drain(_ window: NSWindow) {
        RunLoop.current.run(mode: .default, before: Date())
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    private func show<V: View>(_ view: V, width: CGFloat, height: CGFloat, dark: Bool) -> NSView {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        return host
    }

    private func close(_ host: NSView) {
        guard let window = host.window else { return }
        window.contentView = nil
        window.close()
        windows.removeAll { $0 === window }
    }

    private func shot(_ host: NSView) throws -> NSBitmapImageRep {
        RunLoop.current.run(mode: .default, before: Date())
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// The colour in the middle of what is drawn.
    private func colour(_ host: NSView) throws -> (r: Double, b: Double) {
        let rep = try shot(host)
        let c = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        return (Double(c.redComponent), Double(c.blueComponent))
    }

    /// How deep the wash is on the button whose middle is at `x`: how far
    /// from the white the buttons are drawn on here, read above its icon in
    /// the channel it has least of.
    private func wash(_ host: NSView, at x: CGFloat) throws -> CGFloat {
        let rep = try shot(host)
        let scale = CGFloat(rep.pixelsWide) / host.bounds.width
        let c = try XCTUnwrap(rep.colorAt(x: Int(x * scale), y: Int(3 * scale))?.usingColorSpace(.sRGB))
        return 1 - min(c.redComponent, c.greenComponent, c.blueComponent)
    }

    /// The column, or the bar across the top, as the window has them, on
    /// the window's own ground.
    private func pictured(dark: Bool) -> NSView {
        let prefs = browser.prefs
        if prefs.defaultSidebar {
            return show(Watching(browser: browser) { browser in
                ZStack {
                    if prefs.glass { GlassGround(browser) } else { Palette.frame }
                    SideBar(browser: browser, prefs: prefs)
                }
            }, width: prefs.defaultLayout.columnWidth, height: 470, dark: dark)
        }
        return show(Watching(browser: browser) { browser in
            ZStack {
                if prefs.glass { GlassGround(browser) } else { Palette.frame }
                TabBar(browser: browser)
            }
        }, width: 560, height: Shared.prefs.defaultLayout.strip, dark: dark)
    }

    /// The strips one under the other, each a row of pictures under its name.
    private static func sheet(_ strips: [(String, [NSBitmapImageRep])], dark: Bool) -> NSBitmapImageRep? {
        guard let first = strips.first?.1.first else { return nil }
        let w = first.pixelsWide, h = first.pixelsHigh, gap = 16, label = 44
        let across = strips.map(\.1.count).max() ?? 1
        let width = across * (w + gap) + gap, height = strips.count * (h + label + gap) + gap
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        (dark ? NSColor(white: 0.08, alpha: 1) : NSColor(white: 0.96, alpha: 1)).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        for (row, strip) in strips.enumerated() {
            let top = height - gap - row * (h + label + gap)
            (strip.0 as NSString).draw(at: NSPoint(x: gap, y: top - label + 8), withAttributes: [
                .font: NSFont.systemFont(ofSize: 26, weight: .medium),
                .foregroundColor: dark ? NSColor.white : NSColor.black,
            ])
            for (column, shot) in strip.1.enumerated() {
                shot.draw(in: NSRect(x: gap + column * (w + gap), y: top - label - h, width: w, height: h))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}

/// Made again as the browser changes, as the window's own views are: the
/// wash is handed the look, not left to read it.
private struct Watching<Content: View>: View {
    @ObservedObject var browser: Browser
    @ViewBuilder var content: (Browser) -> Content

    var body: some View { content(browser) }
}
