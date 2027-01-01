import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A coding agent's question (AgentBanner) on the house's controls: its two
/// boxes are the house tick, its two answers are pills, and its card is an
/// elevation. Each is still only pressed by a click that landed on it
/// (AgentRules.isClick), so the spot a click is checked against has to be
/// as large as what gives under the pointer. Drawn in a borderless window
/// far off every screen, never activated. LUN_PICTURES keeps the pictures.
@MainActor
final class AgentQuestionTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        AgentControl.shared.showForTest(nil)
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.window = nil; browser.closeAll() }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// The air left around the question, for its shadow.
    private static let air: CGFloat = 40

    /// The question up in a window of `browser`'s, asked by "Claude Code".
    private func ask(dark: Bool, waitingToo: [String] = [], refusedBefore: Bool = false,
                     on: Bool = true, launcher: AgentLauncher? = nil) async throws -> (browser: Browser, host: NSView) {
        _ = NSApplication.shared
        // With the setting on, unless asked about while it is off: then the
        // question says Allow turns it on (AgentControl.dormant).
        let was = Shared.prefs.agents
        Shared.prefs.agents = on
        addTeardownBlock { @MainActor in Shared.prefs.agents = was }
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        AgentControl.shared.showForTest("Claude Code", in: browser, asking: true, waitingToo: waitingToo,
                                        refusedBefore: refusedBefore, launcher: launcher)
        let host = NSHostingView(rootView: AgentBar(browser: browser).frame(width: 484).padding(Self.air).background(Palette.ground))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: host.fittingSize),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        browser.window = window
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        return (browser, host)
    }

    private func picture(_ host: NSView, dark: Bool, name: String? = nil) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let name, let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    /// Whether any pixel is a colour and not a grey: the Mac's checkbox,
    /// ticked, is the accent's blue.
    private func coloured(_ rep: NSBitmapImageRep) -> Bool {
        for y in stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                if max(c.redComponent, c.greenComponent, c.blueComponent) - min(c.redComponent, c.greenComponent, c.blueComponent) > 0.12 {
                    return true
                }
            }
        }
        return false
    }

    private func grey(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        return rep.colorAt(x: Int(x * scale), y: Int(y * scale))?.usingColorSpace(.sRGB)?.redComponent ?? -1
    }

    func testTheQuestionIsDrawnWithTheHousesControls() async throws {
        let agents = AgentControl.shared
        for dark in [false, true] {
            let (_, host) = try await ask(dark: dark)
            let session = try XCTUnwrap(agents.session)
            let look = dark ? "dark" : "light"
            let slim = try await picture(host, dark: dark, name: "agent-question")

            // At first only the words and the answers: the ticks wait
            // under More…, and Don't Allow All for a second agent waiting.
            XCTAssertNil(agents.tabsBox?.window, "\(look): the ticks are under More…")
            XCTAssertNil(agents.folderBox?.window, look)
            XCTAssertNil(agents.refuseAllButton?.window, "\(look): one agent asking: no Don't Allow All")
            XCTAssertNil(agents.turnOffLink?.window, "\(look): never told no: no Turn Off Coding Agents…")
            // Nothing to tick to be remembered: Allow is. Your dev servers
            // only when ticked.
            XCTAssertFalse(session.wantsDevServers, look)
            session.showsMore = true
            try await Task.sleep(for: .milliseconds(300))
            host.window?.setContentSize(host.fittingSize)
            let more = try await picture(host, dark: dark, name: "agent-question-more")
            XCTAssertGreaterThan(more.size.height, slim.size.height + 60, "\(look): More… shows the three ticks")

            // Each control has its spot in the window.
            let tabs = try XCTUnwrap(agents.tabsBox), allow = try XCTUnwrap(agents.allowButton),
                refuse = try XCTUnwrap(agents.refuseButton)
            XCTAssertNotNil(tabs.window, look)
            XCTAssertNotNil(allow.window, look)
            XCTAssertNotNil(refuse.window, look)
            // The two answers are the same pill, one filled: as tall as
            // each other, where the refusal was bare words.
            XCTAssertEqual(allow.bounds.height, 28, look)
            XCTAssertEqual(refuse.bounds.height, 28, look)
            XCTAssertGreaterThan(refuse.bounds.width, 60, "\(look): Don't Allow has a ground of its own to press")
            // The box's spot is what gives under the pointer: the tick's
            // 16 points and the four over and under that Ticked takes.
            XCTAssertEqual(tabs.bounds.height, 24, accuracy: 1.5, look)

            // Ticked by a click on it, and drawn in ink: the Mac's box was
            // the accent's blue.
            let on = try XCTUnwrap(agents.madeClick(on: "tabs", inside: true, stale: false))
            agents.toggleTabs(event: on)
            XCTAssertTrue(session.wantsTabs, "\(look): a click on the box ticks it")
            let ticked = try await picture(host, dark: dark, name: "agent-question-ticked")
            XCTAssertFalse(coloured(ticked), "\(look): a tick is ink, not the accent's blue")
            // The tick itself: ink at the box's corner, inside its edge.
            let scale = host.bounds.height
            let box = tabs.convert(tabs.bounds, to: host)
            let top = host.isFlipped ? box.minY : scale - box.maxY
            XCTAssertEqual(grey(ticked, box.minX + 3, top + 4 + 3), dark ? 0.93 : 0.09, accuracy: 0.05, look)

            // A click beside the box, or one from before the question was
            // up, ticks nothing.
            agents.toggleTabs(event: agents.madeClick(on: "tabs", inside: false, stale: false))
            XCTAssertTrue(session.wantsTabs, "\(look): beside the box")
            agents.toggleTabs(event: nil)
            XCTAssertTrue(session.wantsTabs, "\(look): a press with no click behind it")

            // The card is the floating elevation: on the raised ground,
            // a step off the window's in the dark. Read in the air over
            // its words, clear of its corner.
            let inside = grey(ticked, Self.air + 16 + 100, Self.air + 8), around = grey(ticked, 4, 4)
            if dark {
                XCTAssertGreaterThan(inside, around + 0.015, "A floating card is a step lighter than the dark ground")
            } else {
                XCTAssertEqual(inside, around, accuracy: 0.01, "White on the white ground")
            }

            // The folder's box (AgentFiles): there, its folder named once
            // picked, and taken back only by a click on it.
            let folderBox = try XCTUnwrap(agents.folderBox)
            XCTAssertNotNil(folderBox.window, look)
            let home = URL(fileURLWithPath: "/Users/someone")
            agents.folderForTest(home.appendingPathComponent("Invoices"), home: home)
            XCTAssertEqual(session.wantsFolder?.lastPathComponent, "Invoices", look)
            _ = try await picture(host, dark: dark, name: "agent-question-folder")
            agents.toggleFolder(event: agents.madeClick(on: "folder", inside: false, stale: false))
            XCTAssertNotNil(session.wantsFolder, "\(look): beside the box")
            agents.toggleFolder(event: nil)
            XCTAssertNotNil(session.wantsFolder, "\(look): a press with no click behind it")
            agents.toggleFolder(event: agents.madeClick(on: "folder", inside: true, stale: false))
            XCTAssertNil(session.wantsFolder, "\(look): a click on the box takes it back")

            agents.showForTest(nil)
            windows.last?.contentView = nil
        }
    }

    /// Started by a program Lun can know again: Always Allow beside Allow
    /// Once, all three answers on one line, and for one known only by where
    /// it is, a line that says so.
    func testAlwaysAllowIsThereForWhatCanBeRemembered() async throws {
        let agents = AgentControl.shared
        let t3 = AgentLauncher(path: "/Applications/T3 Code.app/Contents/MacOS/T3 Code", identifier: "com.t3tools.t3code",
                               team: "ARK85ZXQ4Z", requirement: "r", signed: true)
        let codex = AgentLauncher(path: "/opt/homebrew/bin/codex", identifier: "codex", adhoc: true, signed: true)
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            let (_, host) = try await ask(dark: dark, waitingToo: ["Codex"], refusedBefore: true, launcher: t3)
            let signed = try await picture(host, dark: dark, name: "agent-question-always")
            let once = try XCTUnwrap(agents.allowButton), always = try XCTUnwrap(agents.alwaysButton), no = try XCTUnwrap(agents.refuseButton)
            XCTAssertNotNil(always.window, look)
            XCTAssertNotNil(agents.refuseAllButton?.window, look)
            let middles = [once, always, no].map { $0.convert($0.bounds, to: host).midY }
            XCTAssertEqual(middles.min() ?? 0, middles.max() ?? 1, accuracy: 0.5, "\(look): one line of answers")
            for each in [once, always, no] {
                XCTAssertEqual(each.bounds.height, 28, look)
                XCTAssertGreaterThan(each.convert(each.bounds, to: host).minX, Self.air, look)
            }
            let click = agents.madeClick(on: "always", inside: true, stale: false)
            XCTAssertTrue(AgentRules.isClick(click, on: always, in: host.window, after: 0), "\(look): its own click")
            XCTAssertFalse(AgentRules.isClick(click, on: once, in: host.window, after: 0), "\(look): and not the one beside it")
            agents.showForTest(nil)
            windows.last?.contentView = nil
            let (_, other) = try await ask(dark: dark, launcher: codex)
            _ = try await picture(other, dark: dark, name: "agent-question-place")
            XCTAssertTrue(try XCTUnwrap(agents.session).knownByPlace, look)
            XCTAssertGreaterThan(signed.size.height, 0)
            agents.showForTest(nil)
            windows.last?.contentView = nil
        }
        XCTAssertEqual(AgentQuestion.byPlace("codex"),
                       "Lun can't check codex’s signature, so Always Allow knows it only by where it is on this Mac.")
    }

    /// Nobody can be remembered here (a test build has nowhere safe to keep
    /// it): the question says so in one plain line. Told Don't Allow before,
    /// it offers to turn coding agents off.
    func testAskedAgainSaysSoAndOffersToTurnAgentsOff() async throws {
        let agents = AgentControl.shared
        for dark in [false, true] {
            let (browser, host) = try await ask(dark: dark, refusedBefore: true)
            _ = try await picture(host, dark: dark, name: "agent-question-again")
            let session = try XCTUnwrap(agents.session)
            XCTAssertNotNil(session.notRemembered)
            XCTAssertNotNil(agents.turnOffLink?.window, "told no before: Turn Off Coding Agents… is drawn")
            browser.showSetting("agents")
            XCTAssertEqual(browser.settingsRow, "agents")
            XCTAssertEqual(browser.pageTab(.settings)?.page?.kind, .settings, "Settings opened")
            agents.showForTest(nil)
            windows.last?.contentView = nil
        }
        XCTAssertEqual(AgentQuestion.askedAgain, "Lun can't remember this agent, so it will ask again next time.")
    }

    /// Asked while the setting is off: the question says that Allow turns
    /// it on, and after a Don't Allow offers Stop Asking where Turn Off
    /// Coding Agents… would be, since the setting is off already.
    func testAskedWhileOffSaysAllowTurnsItOn() async throws {
        let agents = AgentControl.shared
        for dark in [false, true] {
            let (_, onHost) = try await ask(dark: dark)
            let on = try await picture(onHost, dark: dark)
            agents.showForTest(nil)
            windows.last?.contentView = nil
            let (_, host) = try await ask(dark: dark, on: false)
            XCTAssertTrue(agents.dormant)
            let off = try await picture(host, dark: dark, name: "agent-question-off")
            XCTAssertGreaterThan(off.pixelsHigh, on.pixelsHigh, "off: a line more, saying Allow turns it on")
            XCTAssertNil(agents.turnOffLink?.window, "never told no: no Stop Asking")
            agents.showForTest(nil)
            windows.last?.contentView = nil
            let (_, again) = try await ask(dark: dark, refusedBefore: true, on: false)
            _ = try await picture(again, dark: dark, name: "agent-question-off-again")
            XCTAssertNotNil(agents.turnOffLink?.window, "told no before, while off: Stop Asking is drawn")
            agents.showForTest(nil)
            windows.last?.contentView = nil
        }
        XCTAssertEqual(AgentQuestion.turnsOn, "Allowing it turns on Let coding agents use Lun, in Settings › General.")
    }

    /// The folder's box answers its click at once: ticked from the click
    /// on, the sheet begun a turn later, from a panel made when More…
    /// opened. A first NSOpenPanel took most of a second to make inside the
    /// click, and its sheet a third more (a test run shows no panel, so
    /// this reads the source).
    func testTheFolderPanelIsMadeBeforeItsClick() throws {
        let source = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentQuestionTests.swift",
                                                                                 with: "Sources/Search/AgentControl.swift"), encoding: .utf8)
        let toggle = try XCTUnwrap(source.range(of: "func toggleFolder(event: NSEvent?) {"))
        let body = String(source[toggle.upperBound...].prefix(1600))
        let ticked = try XCTUnwrap(body.range(of: "session.choosingFolder = true"))
        let later = try XCTUnwrap(body.range(of: "DispatchQueue.main.async"))
        XCTAssertLessThan(ticked.lowerBound, later.lowerBound, "ticked before the sheet's turn")
        XCTAssertTrue(body.contains("let panel = self.folderPanel ?? Self.makeFolderPanel()"))
        XCTAssertFalse(body.contains("NSOpenPanel()"), "never made inside the click when it was made ahead")
        XCTAssertTrue(source.contains("didSet { if showsMore { AgentControl.shared.readyFolderPanel() } }"))
        let banner = try String(contentsOfFile: #filePath.replacingOccurrences(of: "Tests/SearchTests/AgentQuestionTests.swift",
                                                                                 with: "Sources/Search/AgentBanner.swift"), encoding: .utf8)
        XCTAssertTrue(banner.contains("get: { session.wantsFolder != nil || session.choosingFolder },"))
    }

    /// Don't Allow answers, by a click on it and by nothing else; Don't
    /// Allow All is there with a second agent waiting.
    func testTheAnswersTakeOnlyAClickOnThem() async throws {
        let agents = AgentControl.shared
        let (_, host) = try await ask(dark: false, waitingToo: ["Codex"])
        _ = try await picture(host, dark: false, name: "agent-question-two")
        let session = try XCTUnwrap(agents.session)
        agents.answer(allow: true, event: agents.madeClick(on: "allow", inside: false, stale: false))
        XCTAssertEqual(session.consent.state, .asking, "A click beside Allow allows nothing")
        agents.answer(allow: true, event: agents.madeClick(on: "refuse", inside: true, stale: false))
        XCTAssertEqual(session.consent.state, .asking, "A click on Don't Allow is not one on Allow")
        agents.answer(allow: true, event: nil)
        XCTAssertEqual(session.consent.state, .asking, "A press with no click behind it")
        XCTAssertEqual(agents.waiting, 2)
        XCTAssertNotNil(agents.refuseAllButton?.window, "Two waiting: Don't Allow All is drawn")
        agents.answer(allow: false, all: true, event: agents.madeClick(on: "refuse", inside: true, stale: false))
        XCTAssertEqual(session.consent.state, .asking, "A click on Don't Allow is not one on Don't Allow All")
        agents.answer(allow: false, all: true, event: agents.madeClick(on: "denyAll", inside: false, stale: false))
        XCTAssertEqual(session.consent.state, .asking, "A click beside Don't Allow All refuses nothing")
    }
}
