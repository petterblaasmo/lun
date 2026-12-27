import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A coding agent's card at the column's foot and its pill in the strip
/// (AgentBanner), drawn as "Update ready" is: its name never cut at the
/// narrowest column, the two cards stacked, and no Stop on the tab's row.
/// Drawn in borderless windows far off every screen, never activated.
/// SEARCH_RENDER_DIR, when set, keeps every picture there as a PNG.
@MainActor
final class AgentCardTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        restore?()
        AgentControl.shared.showForTest(nil)
        Updater.shared.setStageForTest(.none)
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// "Claude Code" fits whole at rest down to 176, the column's least
    /// before it went down to Metrics.sideMin, roomy rows or not: column
    /// inset, card insets, the dot's room and its gap; and beside Stop, under
    /// the pointer, in a column of the usual width.
    func testTheNameIsNeverCut() {
        let stop = ("Stop" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]).width + 14
        for size in [CGFloat(12.5), 14] {
            let name = ("Claude Code" as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size)]).width
            let rest: CGFloat = 176 - 20 - 10 - 6 - 14 - 8
            XCTAssertLessThan(name, rest, "\(size) pt: \(name) wide in \(rest)")
            let hovered = Metrics.side - 20 - 10 - 6 - 14 - 8 - 8 - stop
            XCTAssertLessThan(name, hovered, "\(size) pt beside Stop: \(name) wide in \(hovered)")
        }
    }

    /// Quiet, the card stays, with its Stop, for as long as the agent is
    /// connected: it no longer folds away while the agent can still act.
    func testTheCardStaysWhileQuiet() {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let agents = AgentControl.shared
        agents.showForTest("Claude Code", in: browser, busy: false)
        XCTAssertEqual(agents.shown(in: browser).count, 1, "idle, still shown")
        XCTAssertEqual(agents.shownIn, ObjectIdentifier(browser))
    }

    /// Two agents of one name are told apart by a number, wherever the window
    /// names them; one alone, or two of different names, have none.
    func testTwoOfOneNameAreNumbered() throws {
        XCTAssertEqual(AgentRules.number(for: "Codex", among: ["Claude Code"]), 1)
        XCTAssertEqual(AgentRules.number(for: "Claude Code", among: ["Claude Code"]), 2)
        XCTAssertEqual(AgentRules.number(for: "Claude Code", among: ["Claude Code 2"]), 1, "the first gone: its place is free")
        XCTAssertEqual(AgentRules.number(for: "claude code", among: ["Claude Code"]), 2, "by any case")
        XCTAssertEqual(AgentRules.number(for: "Claude Code", among: ["Claude Code", "Claude Code 2"]), 3,
                       "one that calls itself by a numbered name can't share it")

        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let agents = AgentControl.shared
        let shared = try XCTUnwrap(browser.tabs.first)
        agents.showForTest("Claude Code", in: browser, also: ["Codex", "Claude Code"], yours: [shared])
        XCTAssertEqual(agents.sessions.map(\.name), ["Claude Code", "Codex", "Claude Code 2"])
        XCTAssertEqual(agents.sessions.map(\.client), ["Claude Code", "Codex", "Claude Code"], "what it is remembered by")
        XCTAssertEqual(AgentWords.status(agents.sessions[2]), "Claude Code 2 is working")
        XCTAssertEqual(agents.lineSession(for: shared)?.name, "Claude Code")

        // The first gone, the second keeps its name.
        agents.stop(agents.sessions[0])
        XCTAssertEqual(agents.sessions.map(\.name), ["Codex", "Claude Code 2"])
    }

    /// File › Stop Agent says what it stops: the one agent let in by name,
    /// or all of them. A question still up is left for Don't Allow, and
    /// with nobody let in its key does nothing.
    func testStopAgentSaysWhatItStops() {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let agents = AgentControl.shared
        agents.showForTest(nil)
        XCTAssertEqual(AgentWords.stop, "Stop Agent", "nobody: as Settings › Shortcuts lists it")

        agents.showForTest("Claude Code", in: browser)
        XCTAssertEqual(AgentWords.stop, "Stop Claude Code")
        agents.showForTest("Claude Code", in: browser, also: ["Codex"])
        XCTAssertEqual(AgentWords.stop, "Stop All Agents")
        agents.showForTest("Claude Code", in: browser, waitingToo: ["Codex"])
        XCTAssertEqual(AgentWords.stop, "Stop Claude Code", "one asking isn't counted")

        agents.stopSession()
        XCTAssertEqual(agents.sessions.map(\.client), ["Codex"], "stopped the one let in, left the question")
        XCTAssertEqual(agents.asking?.client, "Codex")
        XCTAssertNil(agents.shownIn, "greyed out now")

        agents.showForTest("Codex", in: browser, asking: true)
        agents.stopSession()
        XCTAssertEqual(agents.sessions.map(\.client), ["Codex"], "a question alone: the key does nothing")
    }

    func testDrawn() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.glass, prefs.showsUpdateReady, prefs.updateHiddenBuild, prefs.sideHides,
                      prefs.sidePosition, prefs.sideWidth)
        restore = {
            (prefs.defaultSidebar, prefs.glass, prefs.showsUpdateReady, prefs.updateHiddenBuild, prefs.sideHides,
             prefs.sidePosition, prefs.sideWidth) = before
        }
        prefs.sideHides = false
        prefs.sidePosition = .left
        prefs.showsUpdateReady = true
        prefs.updateHiddenBuild = 0
        let updater = Updater.shared, agents = AgentControl.shared

        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        let tab = try XCTUnwrap(browser.tabs.last)
        tab.restore(url: URL(string: "about:blank#one")!, title: "I Found the Perfect Morning Stretch")
        tab.agent = true
        tab.agentWorking = true

        for glass in [false, true] {
            prefs.glass = glass
            for dark in [false, true] {
                let look = "\(glass ? "glass" : "solid")-\(dark ? "dark" : "light")"
                for width in [Metrics.sideMin, Metrics.side] {
                    prefs.defaultSidebar = true
                    prefs.sideWidth = width
                    let name = "column-\(Int(width))-\(look)"
                    let column = try show(Column(browser: browser, prefs: prefs), width: width, height: 360, dark: dark)
                    updater.setStageForTest(.none)
                    agents.showForTest(nil)
                    let none = try await picture(column, nil)
                    agents.showForTest("Claude Code", in: browser)
                    let card = try await picture(column, "\(name)-agent")
                    XCTAssertGreaterThan(differs(none, card, rows: 360 - 36 - 40..<(360 - 36)), 40, "\(name): the card")
                    XCTAssertNotNil(agents.sessions.first?.stopButton?.window, "\(name): Stop is drawn")
                    // Two agents: a card each, each with its own Stop.
                    agents.showForTest("Claude Code", in: browser, also: ["Codex"])
                    let two = try await picture(column, "\(name)-agents-two")
                    XCTAssertGreaterThan(differs(card, two, rows: 360 - 36 - 80..<(360 - 36)), 40, "\(name): the second card")
                    XCTAssertEqual(agents.sessions.compactMap { $0.stopButton?.window }.count, 2, "\(name): a Stop for each")
                    XCTAssertTrue(agents.sessions[0].stopButton !== agents.sessions[1].stopButton, "\(name): not one Stop for both")
                    // Idle: still there, quiet, with its Stop.
                    agents.showForTest("Claude Code", in: browser, busy: false)
                    let idle = try await picture(column, "\(name)-agent-idle")
                    XCTAssertGreaterThan(differs(none, idle, rows: 360 - 36 - 40..<(360 - 36)), 40, "\(name): idle, still shown")
                    XCTAssertGreaterThan(differs(card, idle, rows: 360 - 36 - 40..<(360 - 36)), 4, "\(name): its dot goes hollow")
                    XCTAssertNotNil(agents.sessions.first?.stopButton?.window, "\(name): idle, Stop is there")
                    agents.showForTest("Claude Code", in: browser, auto: true)
                    _ = try await picture(column, "\(name)-agent-always")
                    // A file saved in its folder (AgentFiles): a small mark on its row.
                    agents.showForTest("Claude Code", in: browser, files: [
                        AgentFile(name: "invoice-2026-11.pdf", bytes: 48_213, done: true)])
                    let saved = try await picture(column, "\(name)-agent-file")
                    XCTAssertGreaterThan(differs(card, saved, rows: 360 - 36 - 52..<(360 - 36)), 40, "\(name): the file's mark")
                    agents.showForTest("Claude Code", in: browser)
                    updater.setStageForTest(.ready(release(700)))
                    let both = try await picture(column, "\(name)-both")
                    XCTAssertGreaterThan(differs(card, both, rows: 360 - 36 - 80..<(360 - 36)), 40, "\(name): both")
                    close(column)
                }

                prefs.defaultSidebar = false
                let strip = try show(Strip(browser: browser, prefs: prefs), width: 900, height: Shared.prefs.defaultLayout.strip, dark: dark)
                updater.setStageForTest(.none)
                agents.showForTest(nil)
                let top = try await picture(strip, nil)
                agents.showForTest("Claude Code", in: browser)
                let pill = try await picture(strip, "strip-agent-\(look)")
                XCTAssertGreaterThan(differs(top, pill), 40, "\(look): the pill")
                XCTAssertNotNil(agents.sessions.first?.stopButton?.window, "\(look): Stop in the strip")
                agents.showForTest("Claude Code", in: browser, also: ["Codex"])
                _ = try await picture(strip, "strip-agents-two-\(look)")
                XCTAssertEqual(agents.sessions.compactMap { $0.stopButton?.window }.count, 2, "\(look): a pill and Stop for each")
                agents.showForTest("Claude Code", in: browser, busy: false)
                let idle = try await picture(strip, "strip-agent-idle-\(look)")
                XCTAssertGreaterThan(differs(top, idle), 40, "\(look): idle, the pill stays")
                updater.setStageForTest(.ready(release(700)))
                _ = try await picture(strip, "strip-both-\(look)")
                agents.showForTest("Claude Code", in: browser, auto: true)
                _ = try await picture(strip, "strip-both-always-\(look)")
                close(strip)
            }
        }
    }

    /// Five rows, then "Show all": the card is as tall as what it lists.
    func testHowManyPagesTheCardLists() {
        XCTAssertTrue(AgentStatus.listed(0, all: false) == (0, false))
        XCTAssertTrue(AgentStatus.listed(5, all: false) == (5, false))
        XCTAssertTrue(AgentStatus.listed(7, all: false) == (5, true))
        XCTAssertTrue(AgentStatus.listed(7, all: true) == (7, true))
        XCTAssertEqual(AgentStatus.cardHeight(row: 32), 32)
        XCTAssertEqual(AgentStatus.cardHeight(row: 32, pages: 2), 32 + 2 * AgentStatus.tabRow + AgentStatus.foot)
        XCTAssertEqual(AgentStatus.cardHeight(row: 32, pages: 7), 32 + 6 * AgentStatus.tabRow + AgentStatus.foot)
    }

    /// Done keeps the pages it left signed in as you, under it; the next
    /// agent leaves it while one is open; × closes them and puts it away;
    /// an agent that did nothing and left nothing leaves no Done.
    func testDoneKeepsItsPagesUntilClosed() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        let done = AgentDone.shared
        let page = browser.openAgentPage(try XCTUnwrap(URL(string: "about:blank")), store: .nonPersistent(), load: false)
        page.asYou = true
        done.finished(client: "Claude Code", pages: [page], in: browser, summary: AgentSummary(LabSteps()))
        XCTAssertEqual(done.done(in: browser)?.left.map(\.id), [page.id])
        XCTAssertEqual(AgentDoneStatus.height(in: browser, row: 32), AgentDoneStatus.cardHeight(row: 32) + AgentStatus.tabRow + AgentStatus.foot)
        done.arrived(in: browser)
        let kept = try XCTUnwrap(done.done(in: browser), "a page left: it stays")
        done.close(kept)
        XCTAssertNil(done.done(in: browser))
        XCTAssertTrue(browser.agentPages.isEmpty, "× closes its pages")
        done.finished(client: "Codex", pages: [], in: browser, summary: AgentSummary(LabSteps()))
        XCTAssertNil(done.done(in: browser), "nothing done, nothing left: no Done")
    }

    /// Its pages under its card, one needing you marked and the card saying
    /// so; past five, "Show all". In the strip, behind its pill.
    func testItsPagesUnderTheCard() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let before = (prefs.defaultSidebar, prefs.glass, prefs.sideHides, prefs.sidePosition, prefs.sideWidth)
        restore = {
            (prefs.defaultSidebar, prefs.glass, prefs.sideHides, prefs.sidePosition, prefs.sideWidth) = before
            AgentNeeds.shared.resetForTest()
        }
        prefs.sideHides = false
        prefs.sidePosition = .left
        prefs.glass = false
        let agents = AgentControl.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        for dark in [false, true] {
            let look = dark ? "dark" : "light"
            prefs.defaultSidebar = true
            prefs.sideWidth = Metrics.side
            let column = try show(Column(browser: browser, prefs: prefs), width: Metrics.side, height: 420, dark: dark)
            agents.showForTest("Claude Code", in: browser)
            let bare = try await picture(column, nil)
            agents.showForTest("Claude Code", in: browser, also: ["Codex"],
                               pages: ["localhost:3000 — Checkout", "GitHub — Sign in"])
            let session = try XCTUnwrap(agents.sessions.first)
            XCTAssertEqual(session.ownPages.count, 2)
            let listed = try await picture(column, "column-agent-pages-\(look)")
            XCTAssertGreaterThan(differs(bare, listed, rows: 420 - 36 - 140..<(420 - 36)), 40, "\(look): its pages")
            AgentNeeds.shared.raise(session.id, client: session.client, tab: session.ownPages[1].id, .page,
                                    text: "Sign in for me, please")
            let needs = try await picture(column, "column-agent-needs-\(look)")
            XCTAssertGreaterThan(differs(listed, needs, rows: 420 - 36 - 140..<(420 - 36)), 40, "\(look): needs you")
            agents.showForTest("Claude Code", in: browser, pages: (1...7).map { "Page \($0)" })
            _ = try await picture(column, "column-agent-many-\(look)")
            close(column)

            prefs.defaultSidebar = false
            let strip = try show(Strip(browser: browser, prefs: prefs), width: 900, height: Shared.prefs.defaultLayout.strip, dark: dark)
            agents.showForTest("Claude Code", in: browser)
            let pill = try await picture(strip, nil)
            agents.showForTest("Claude Code", in: browser, pages: ["localhost:3000", "GitHub — Sign in"])
            let counted = try await picture(strip, "strip-agent-pages-\(look)")
            XCTAssertLessThan(differs(pill, counted), 40, "\(look): its pages are behind the pill, not on it")
            close(strip)
        }
    }

    // MARK: - drawing

    private func release(_ build: Int) -> Updater.Release {
        Updater.Release(version: "9.\(build)", build: build, archive: URL(fileURLWithPath: "/dev/null"),
                        dmg: URL(fileURLWithPath: "/dev/null"), sha256: nil, notes: nil, minimumSystemVersion: nil)
    }

    private struct Column: View {
        let browser: Browser
        @ObservedObject var prefs: Preferences
        var body: some View {
            ZStack {
                if prefs.glass { GlassGround(prefs: prefs, look: nil) }
                SideBar(browser: browser, prefs: prefs, onDrag: { _ in })
            }
        }
    }

    private struct Strip: View {
        let browser: Browser
        @ObservedObject var prefs: Preferences
        var body: some View {
            ZStack {
                if prefs.glass { GlassGround(prefs: prefs, look: nil) } else { Palette.ground }
                TabBar(browser: browser)
            }
        }
    }

    private struct Picture { let rep: NSBitmapImageRep }

    private func show<V: View>(_ view: V, width: CGFloat, height: CGFloat, dark: Bool) throws -> NSHostingView<V> {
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

    private func picture(_ host: NSView, _ name: String?) async throws -> Picture {
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let name, let folder = ProcessInfo.processInfo.environment["SEARCH_RENDER_DIR"] {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return Picture(rep: rep)
    }

    private func differs(_ a: Picture, _ b: Picture, rows: Range<Int>? = nil) -> Int {
        guard a.rep.pixelsWide == b.rep.pixelsWide, a.rep.pixelsHigh == b.rep.pixelsHigh else { return Int.max }
        let scale = Int(a.rep.pixelsWide) / max(1, Int(a.rep.size.width))
        let ys = rows.map { max(0, $0.lowerBound * scale)..<min(a.rep.pixelsHigh, $0.upperBound * scale) } ?? 0..<a.rep.pixelsHigh
        var count = 0
        for y in stride(from: ys.lowerBound, to: ys.upperBound, by: 1) {
            for x in 0..<a.rep.pixelsWide {
                guard let p = a.rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      let q = b.rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - q.redComponent) + abs(p.greenComponent - q.greenComponent)
                    + abs(p.blueComponent - q.blueComponent) > 0.06 { count += 1 }
            }
        }
        return count
    }
}
