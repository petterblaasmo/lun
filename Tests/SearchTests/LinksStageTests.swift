import AppKit
import XCTest
@testable import Search

/// A link from another app followed through Links — take, goToOpen, land and
/// check — with windows in the states the Mac puts them in, on a stage of the
/// test's own (Links.Stage): nothing is brought forward, and what would have
/// been is written down.
@MainActor
final class LinksStageTests: XCTestCase {
    /// The windows as the test says they are, and what Links did to them.
    private final class Screen {
        var windows: [ObjectIdentifier: LinkWindow] = [:]
        var active = false
        var hidden = false
        var presented: [Browser] = []
        var forwarded: [Browser] = []
        var broughtHere: [Browser] = []
        var opened: [Browser] = []
        /// A new window, for a link with nowhere here to land.
        var makeWindow: (() -> Browser)?
        var healed: [LinkTarget.Step] = []
        var waiting: [() -> Void] = []
        var outcomes: [(Tab.ID, LinkTarget.Outcome)] = []
        /// What a step does to the window it is tried on, for a test that
        /// has the try work.
        var heals: ((LinkTarget.Step, Browser) -> Void)?

        subscript(browser: Browser) -> LinkWindow {
            get { windows[ObjectIdentifier(browser)] ?? LinkWindow(open: false, visible: false) }
            set { windows[ObjectIdentifier(browser)] = newValue }
        }

        var stage: Links.Stage {
            Links.Stage(
                look: { [unowned self] in self[$0] },
                app: { [unowned self] in (active, hidden) },
                present: { [unowned self] in presented.append($0) },
                forward: { [unowned self] in forwarded.append($0) },
                bringHere: { [unowned self] in broughtHere.append($0) },
                newWindow: { [unowned self] in
                    guard let made = makeWindow?() else { fatalError("no new window expected") }
                    opened.append(made)
                    return made
                },
                heal: { [unowned self] step, browser in
                    healed.append(step)
                    heals?(step, browser)
                },
                later: { [unowned self] _, then in waiting.append(then) },
                report: { [unowned self] in outcomes.append(($0, $1)) }
            )
        }

        /// The next wait over, and only that one.
        func step() {
            let now = waiting
            waiting = []
            now.forEach { $0() }
        }

        /// Half a second on, and the re-check after.
        func pass() {
            while !waiting.isEmpty {
                let now = waiting
                waiting = []
                now.forEach { $0() }
            }
        }
    }

    private var screen = Screen()
    private var made: [Browser] = []
    private var previousFront: Browser?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        screen = Screen()
        Links.stage = screen.stage
        previousFront = Front.shared.browser
        let prefs = Shared.prefs
        prefs.littleLinks = false
        prefs.asksSpaceForLinks = false
        prefs.linksFindTabs = true
    }

    override func tearDown() async throws {
        Links.stage = .appKit
        Front.shared.set(previousFront)
        for browser in made {
            let window = browser.window
            if Browsers.all.contains(where: { $0 === browser }) { Browsers.discard(browser) }
            browser.closeAll()
            browser.window = nil
            window?.contentView = nil
            window?.close()
        }
        made.removeAll()
        try await super.tearDown()
    }

    /// A browser with a window far off every screen, known to Browsers, in
    /// the state `state` as the stage tells it.
    private func window(_ state: LinkWindow) -> Browser {
        let browser = Browser(record: WindowRecord())
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 500),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
        Browsers.register(browser)
        made.append(browser)
        screen[browser] = state
        // Links' delivery starts with the first browser ready (Links.hand).
        Links.hand(to: browser)
        return browser
    }

    /// A tab of `browser` with `url`, behind the one in front, loading nothing.
    @discardableResult
    private func tab(_ url: URL, in browser: Browser) -> Tab {
        let tab = browser.open(url, foreground: false, mayWait: true)
        tab.restore(url: url, title: "Page")
        return tab
    }

    private let page = URL(string: "https://links.example/page")!

    // MARK: - already open in a tab

    /// Open in a window in full screen on another desktop: that tab, in
    /// front, its window brought on screen and the app with it, which is
    /// what takes the Mac there.
    func testATabInAFullScreenWindowElsewhereIsBroughtForward() {
        let shown = window(LinkWindow(key: true))
        let full = window(LinkWindow(fullScreen: true, onThisDesktop: false))
        let open = tab(page, in: full)
        Front.shared.set(full)

        Links.arrived(page)

        XCTAssertEqual(full.activeID, open.id)
        XCTAssertTrue(screen.presented.last === full)
        XCTAssertTrue(screen.forwarded.last === full)
        XCTAssertEqual(shown.tabs.count, 1, "nothing opened in the window shown")
    }

    /// Open in two windows: the one on this desktop, not the one in front
    /// on another.
    func testTheTabOnThisDesktopWinsOverTheFrontWindowsElsewhere() {
        let shown = window(LinkWindow(key: true))
        let full = window(LinkWindow(fullScreen: true, onThisDesktop: false))
        let mine = tab(page, in: shown)
        tab(page, in: full)
        Front.shared.set(full)

        Links.arrived(page)

        XCTAssertEqual(shown.activeID, mine.id)
        XCTAssertTrue(screen.forwarded.last === shown)
    }

    /// Open only in a window nothing can bring back on screen: a new tab in
    /// the window shown, rather than a jump to one never seen.
    func testATabInAWindowThatCantBeShownOpensAnewInTheOneShown() {
        let shown = window(LinkWindow(key: true))
        let lost = window(LinkWindow(visible: false, onThisDesktop: false))
        let stuck = tab(page, in: lost)
        Front.shared.set(shown)

        Links.arrived(page)

        XCTAssertNotEqual(lost.activeID, stuck.id)
        XCTAssertEqual(shown.active?.address, page)
        XCTAssertTrue(screen.presented.last === shown)
        XCTAssertTrue(screen.forwarded.last === shown)
    }

    // MARK: - landing

    /// The window in front on another desktop, one on this desktop too: it
    /// lands here, and the Mac stays where it is.
    func testItLandsOnThisDesktopRatherThanTheFrontWindowElsewhere() {
        let shown = window(LinkWindow())
        let elsewhere = window(LinkWindow(onThisDesktop: false))
        Front.shared.set(elsewhere)

        Links.arrived(page)

        XCTAssertEqual(shown.active?.address, page)
        XCTAssertNotEqual(elsewhere.active?.address, page)
        XCTAssertTrue(screen.presented.last === shown)
        XCTAssertTrue(screen.forwarded.last === shown)
        XCTAssertEqual(screen.broughtHere.count, 0)
    }

    /// No window here: the one in front is brought to this desktop.
    func testTheFrontWindowElsewhereIsBroughtHere() {
        _ = window(LinkWindow(onThisDesktop: false))
        let front = window(LinkWindow(onThisDesktop: false))
        Front.shared.set(front)

        Links.arrived(page)

        XCTAssertEqual(front.active?.address, page)
        XCTAssertEqual(screen.broughtHere.count, 1)
        XCTAssertTrue(screen.broughtHere.last === front)
        XCTAssertTrue(screen.presented.last === front)
        XCTAssertTrue(screen.forwarded.last === front)
    }

    /// Only a window in full screen on its own desktop: a new window here.
    func testOnlyAFullScreenWindowElsewhereMeansANewWindowHere() {
        let full = window(LinkWindow(fullScreen: true, onThisDesktop: false))
        Front.shared.set(full)
        screen.makeWindow = { [unowned self] in window(LinkWindow()) }

        Links.arrived(page)

        XCTAssertEqual(screen.opened.count, 1)
        let made = screen.opened[0]
        XCTAssertEqual(made.active?.address, page)
        XCTAssertNotEqual(full.active?.address, page)
        XCTAssertTrue(screen.presented.last === made)
        XCTAssertTrue(screen.forwarded.last === made)
    }

    /// The window in front ordered out by something else: the link goes to
    /// the one that can be seen.
    func testAFrontWindowThatCantBeShownGivesWay() {
        let shown = window(LinkWindow(key: true))
        let lost = window(LinkWindow(visible: false, onThisDesktop: false))
        Front.shared.set(lost)

        Links.arrived(page)

        XCTAssertEqual(shown.active?.address, page)
        XCTAssertNotEqual(lost.active?.address, page)
    }

    // MARK: - the check

    func testShownIsSaidSoAndNothingTried() {
        let shown = window(LinkWindow(key: true))
        Front.shared.set(shown)
        screen.active = true

        Links.arrived(page)
        screen.pass()

        XCTAssertEqual(screen.outcomes.map(\.1), [.shown])
        XCTAssertEqual(screen.healed, [])
    }

    /// Brought here while the app was still behind, the window stayed on
    /// its desktop: the try orders it front with the app in front.
    func testAWindowLeftOnAnotherDesktopIsRecovered() {
        let elsewhere = window(LinkWindow(onThisDesktop: false))
        Front.shared.set(elsewhere)
        screen.active = true
        screen.heals = { [unowned screen] step, browser in
            if step == .orderFront { screen[browser].onThisDesktop = true; screen[browser].key = true }
        }

        Links.arrived(page)
        XCTAssertEqual(screen.broughtHere.count, 1)
        screen.pass()

        XCTAssertEqual(screen.healed, [.orderFront, .activate])
        XCTAssertEqual(screen.outcomes.map(\.1), [.recovered(from: [.elsewhere, .notKey])])
    }

    /// The page open in a full screen elsewhere, the app in front and the
    /// window key on a desktop the Mac is still switching to: looked at
    /// again before anything is tried.
    func testADesktopSwitchUnderWayIsWaitedFor() {
        let full = window(LinkWindow(key: true, fullScreen: true, onThisDesktop: false))
        tab(page, in: full)
        Front.shared.set(full)
        screen.active = true

        Links.arrived(page)
        screen.step()
        XCTAssertEqual(screen.outcomes.count, 0, "not judged yet")
        screen[full].onThisDesktop = true
        screen.pass()

        XCTAssertEqual(screen.healed, [])
        XCTAssertEqual(screen.outcomes.map(\.1), [.shown])
    }

    /// Still on the other desktop after the wait: then the try.
    func testADesktopSwitchThatNeverComesIsTriedOnce() {
        let full = window(LinkWindow(key: true, fullScreen: true, onThisDesktop: false))
        tab(page, in: full)
        Front.shared.set(full)
        screen.active = true
        screen.heals = { [unowned screen] step, browser in
            if step == .orderFront { screen[browser].onThisDesktop = true }
        }

        Links.arrived(page)
        screen.pass()

        XCTAssertEqual(screen.healed, [.orderFront, .activate])
        XCTAssertEqual(screen.outcomes.map(\.1), [.recovered(from: [.elsewhere])])
    }

    /// Hidden, kept away, in the Dock, and another tab put in front by then:
    /// each undone, in order, and the tab selected again.
    func testEveryStepTriedAndTheTabSelectedAgain() {
        let browser = window(LinkWindow(visible: false, minimised: true, away: true))
        Front.shared.set(browser)
        screen.hidden = true
        screen.heals = { [unowned screen] step, browser in
            switch step {
            case .unhide: screen.hidden = false
            case .bringBack: screen[browser].away = false
            case .deminiaturize: screen[browser].minimised = false
            case .orderFront: screen[browser].visible = true; screen[browser].key = true
            case .activate: screen.active = true
            case .selectTab: XCTFail("selected by Links itself")
            }
        }

        Links.arrived(page)
        let linked = browser.activeID
        tab(URL(string: "https://links.example/other")!, in: browser)
        if let other = browser.tabs.last { browser.showTab(other.id) }
        XCTAssertNotEqual(browser.activeID, linked)
        screen.pass()

        XCTAssertEqual(screen.healed, [.unhide, .bringBack, .deminiaturize, .orderFront, .activate])
        XCTAssertEqual(browser.activeID, linked, "the link's tab in front again")
        XCTAssertEqual(screen.outcomes.map(\.1),
                       [.recovered(from: [.behind, .hidden, .inactive, .away, .minimised, .notKey])])
    }

    /// One try only, and what is still in the way said.
    func testStillNotShownSaysWhy() {
        let elsewhere = window(LinkWindow(fullScreen: true, onThisDesktop: false))
        tab(page, in: elsewhere)
        Front.shared.set(elsewhere)

        Links.arrived(page)
        screen.pass()

        XCTAssertEqual(screen.healed, [.orderFront, .activate])
        XCTAssertEqual(screen.outcomes.map(\.1), [.stillNotShown(was: [.inactive, .elsewhere, .notKey],
                                                                 now: [.inactive, .elsewhere, .notKey])])
    }
}
