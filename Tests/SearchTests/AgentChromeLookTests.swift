import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Pictures of a coding agent's chrome, each surface on its own, in light
/// and dark: the card, its pill and its icon; the steps list; Done in each
/// style and its summary. Drawn in borderless windows far off every
/// screen, never activated. SEARCH_RENDER_DIR, when set, keeps every
/// picture there as a PNG.
@MainActor
final class AgentChromeLookTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers { browser.closeAll() }
        AgentControl.shared.showForTest(nil)
        AgentNeeds.shared.resetForTest()
        for each in AgentDone.shared.all { AgentDone.shared.close(each) }
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// A record of a booking on a site: signed in, a form filled, one
    /// click that failed.
    static func record() -> LabSteps {
        var steps = LabSteps()
        let page = UUID()
        var at: TimeInterval = 0
        func step(_ verb: String, _ request: [String: Any] = [:], tab: UUID? = page, error: String? = nil,
                  located: (role: String, name: String, secret: Bool, typed: String?, before: String?, chose: String?)? = nil) {
            let id = steps.begin(verb, target: LabSteps.target(verb, request), tab: tab, at: at)
            if let located {
                steps.located(id, role: located.role, name: located.name, secret: located.secret, typed: located.typed,
                              before: located.before, chose: located.chose)
            }
            at += 0.4
            steps.end(id, error: error, at: at)
        }
        step("open", ["url": "https://fjord.example/sign-in"], tab: nil)
        step("read")
        step("type", located: ("textbox", "Email", false, "ada@example.com", "", nil))
        step("type", located: ("textbox", "Password", true, "hunter2", "", nil))
        step("click", located: ("button", "Sign in", false, nil, nil, nil))
        step("go", ["url": "https://fjord.example/booking"])
        step("select", located: ("combobox", "Guests", false, nil, "1", "2"))
        step("type", located: ("textbox", "Name", false, "Ada Lovelace", "", nil))
        step("click", error: "not_visible", located: ("button", "Book", false, nil, nil, nil))
        step("scroll", ["to": "bottom"])
        step("click", located: ("button", "Book", false, nil, nil, nil))
        step("shot")
        return steps
    }

    func testDrawn() async throws {
        _ = NSApplication.shared
        let agents = AgentControl.shared
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        browser.welcoming = false
        browser.folded = false
        for dark in [false, true] {
            let look = dark ? "dark" : "light"

            // The card, alone in a column's width.
            agents.showForTest("Claude Code", in: browser)
            try await picture(card(browser, .row), "card-working-\(look)", width: 240, height: 120)
            agents.showForTest("Claude Code", in: browser, busy: false)
            try await picture(card(browser, .row), "card-idle-\(look)", width: 240, height: 120)
            agents.showForTest("Claude Code", in: browser, auto: true, files: [
                AgentFile(name: "invoice-2026-11.pdf", bytes: 48_213, done: true)])
            try await picture(card(browser, .row), "card-allowed-file-\(look)", width: 240, height: 120)
            agents.showForTest("Claude Code", in: browser, also: ["Codex"], pages: ["localhost:3000 — Checkout", "GitHub — Sign in"])
            let session = try XCTUnwrap(agents.sessions.first)
            AgentNeeds.shared.raise(session.id, client: session.client, tab: session.ownPages[1].id, .page,
                                    text: "Sign in for me, please")
            try await picture(card(browser, .row), "card-pages-needs-\(look)", width: 240, height: 200)
            AgentNeeds.shared.resetForTest()

            // What the pill and the mark open: the row with Stop.
            agents.showForTest("Claude Code", in: browser, pages: ["localhost:3000 — Checkout", "GitHub — Sign in"])
            let popped = try XCTUnwrap(agents.sessions.first)
            try await picture(AgentCard(session: popped, row: 30, title: 13, popover: true).frame(width: 280).padding(6)
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(Palette.ground), "card-popover-\(look)", width: 300, height: 130)

            // The pill, in the strip's height.
            agents.showForTest("Claude Code", in: browser, pages: ["localhost:3000", "GitHub — Sign in"])
            try await picture(card(browser, .door), "pill-\(look)", width: 420, height: 40)
            agents.showForTest("Claude Code", in: browser, busy: false)
            try await picture(card(browser, .door), "pill-idle-\(look)", width: 420, height: 40)

            // The icon, in a column of icons.
            agents.showForTest("Claude Code", in: browser, pages: ["localhost:3000", "GitHub — Sign in"])
            try await picture(card(browser, .icon), "icon-\(look)", width: 44, height: 120)
            agents.showForTest(nil)

            // The steps list.
            let model = LabModel()
            model.steps = Self.record()
            try await picture(LabStepsList(model: model).frame(width: 320, height: 360), "steps-\(look)", width: 320, height: 360)

            // Done, in each style, with a page signed in as you left.
            let page = browser.openAgentPage(try XCTUnwrap(URL(string: "about:blank")), store: .nonPersistent(), load: false)
            page.restore(url: URL(string: "https://fjord.example/booking")!, title: "Booking — Fjord")
            page.asYou = true
            AgentDone.shared.finished(client: "Claude Code", pages: [page], in: browser, summary: AgentSummary(Self.record()))
            try await picture(done(browser, .row), "done-card-\(look)", width: 240, height: 120)
            try await picture(done(browser, .door), "done-pill-\(look)", width: 420, height: 40)
            try await picture(done(browser, .icon), "done-icon-\(look)", width: 44, height: 60)
            let each = try XCTUnwrap(AgentDone.shared.done(in: browser))
            try await picture(AgentSummaryPanel(done: each, pages: true).frame(width: 340).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(Palette.ground),
                              "summary-\(look)", width: 340, height: 230)
            // Two agents done here: one each.
            AgentDone.shared.finished(client: "Codex", pages: [], in: browser, summary: AgentSummary(Self.record()))
            XCTAssertEqual(AgentDone.shared.dones(in: browser).count, 2, "one for each agent")
            try await picture(done(browser, .row), "done-cards-two-\(look)", width: 240, height: 140)
            try await picture(done(browser, .icon), "done-icons-two-\(look)", width: 44, height: 80)
            for other in AgentDone.shared.dones(in: browser) where other !== each { AgentDone.shared.close(other) }
            AgentDone.shared.close(each)

            // Developer Mode's line, under a page on this Mac.
            let tab = try XCTUnwrap(browser.tabs.last)
            tab.restore(url: URL(string: "http://localhost:3000/checkout")!, title: "Checkout")
            try await picture(DevStatusLine(browser: browser, tab: tab, viewport: CGSize(width: 1280, height: 760), corner: 10)
                .frame(width: 900, height: DevStatusLine.height), "dev-line-\(look)", width: 900, height: DevStatusLine.height)

            try await picture(DevStatusLine(browser: browser, tab: tab, viewport: CGSize(width: 1280, height: 760), corner: 10,
                                            shown: LabTally(errors: 0, failed: 0, total: 37))
                .frame(width: 900, height: DevStatusLine.height), "dev-line-clean-\(look)", width: 900, height: DevStatusLine.height)
            try await picture(DevStatusLine(browser: browser, tab: tab, viewport: CGSize(width: 1280, height: 760), corner: 10,
                                            shown: LabTally(errors: 2, failed: 1, total: 37))
                .frame(width: 900, height: DevStatusLine.height), "dev-line-problems-\(look)", width: 900, height: DevStatusLine.height)

            // An agent clicking in that tab of yours: its line over the
            // Developer Mode line.
            var steps = LabSteps()
            let click = steps.begin("click", target: "", tab: tab.id, at: 0)
            steps.located(click, role: "button", name: "Sign in", secret: false, typed: nil)
            agents.showForTest("Claude Code", in: browser, yours: [tab], steps: steps)
            let worker = try XCTUnwrap(agents.lineSession(for: tab), "your tab has the line")
            try await picture(VStack(spacing: 0) {
                AgentYourLine(tab: tab, session: worker).frame(height: AgentYourLine.height)
                DevStatusLine(browser: browser, tab: tab, viewport: CGSize(width: 1280, height: 760), corner: 10,
                              shown: LabTally(errors: 2, failed: 1, total: 37))
                    .frame(height: DevStatusLine.height)
            }.frame(width: 900), "lines-\(look)", width: 900, height: AgentYourLine.height + DevStatusLine.height)
            steps.end(click, error: nil, at: 0.3)
            agents.showForTest("Claude Code", in: browser, busy: false, yours: [tab], steps: steps)
            try await picture(AgentYourLine(tab: tab, session: try XCTUnwrap(agents.lineSession(for: tab))).frame(width: 900, height: AgentYourLine.height),
                              "line-idle-\(look)", width: 900, height: AgentYourLine.height)
            agents.showForTest(nil)
        }
    }

    // MARK: - drawing

    private func card(_ browser: Browser, _ style: AgentStatus.Style) -> some View {
        AgentStatus(browser: browser, style: style)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ground)
    }

    private func done(_ browser: Browser, _ style: AgentStatus.Style) -> some View {
        AgentDoneStatus(browser: browser, style: style)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.ground)
    }

    private func picture<V: View>(_ view: V, _ name: String, width: CGFloat, height: CGFloat) async throws {
        let dark = name.hasSuffix("-dark")
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(400))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["SEARCH_RENDER_DIR"] {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        window.contentView = nil
        window.close()
        windows.removeAll { $0 === window }
    }
}
