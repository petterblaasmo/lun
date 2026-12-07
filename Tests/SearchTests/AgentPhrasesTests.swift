import XCTest
@testable import Search

/// What an agent does, said for people (AgentPhrases): every tool the
/// MCP server offers has a phrase of its own, and no tool's name is ever
/// what is shown.
@MainActor
final class AgentPhrasesTests: XCTestCase {
    /// The tools `lun mcp` offers, read from its source.
    private func tools() throws -> [String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Sources/LunAgent/Server.swift"), encoding: .utf8)
        let names = source.matches(of: #/Tool\(name: "([a-z_]+)"/#).map { String($0.output.1) }
        XCTAssertGreaterThan(names.count, 40, "the server's tools were found")
        return names
    }

    private func step(_ verb: String, target: String = "", name: String? = nil, done: Bool = true) -> LabStep {
        var step = LabStep(id: 1, verb: LabSteps.tool(verb), target: target, tab: nil, started: 0)
        step.name = name
        if done { step.took = 0.2 }
        return step
    }

    func testEveryToolHasAPhrase() throws {
        for tool in try tools() {
            let now = AgentPhrases.doing(step(tool, done: false)), then = AgentPhrases.did(step(tool))
            XCTAssertNotEqual(now, "Working", "\(tool) has a phrase")
            XCTAssertNotEqual(then, "Took a step", "\(tool) has a phrase once done")
            for said in [now, then] {
                XCTAssertFalse(said.contains("_"), "\(tool): \(said)")
                XCTAssertFalse(said.lowercased().contains(tool) && tool.contains("_"), "\(tool) is never named: \(said)")
                XCTAssertEqual(said.first.map { $0.isUppercase }, true, "\(tool): sentence case")
            }
        }
    }

    /// The verbs Lun is sent, as the steps keep them, are said too.
    func testEveryVerbIsSaid() {
        for verb in ["tabs", "open", "profiles", "show", "hide", "close", "go", "read", "outline", "console", "network",
                     "request", "mock", "unmock", "trace", "select", "dialog", "shot", "selection", "export", "bye",
                     "click", "type", "press", "scroll", "hover", "drag", "wait_for", "attach", "files", "context",
                     "back", "forward", "evaluate", "storage", "throttle", "emulate", "coverage", "lighthouse", "check", "pdf"] {
            XCTAssertNotEqual(AgentPhrases.doing(step(verb, done: false)), "Working", verb)
        }
    }

    func testWhatIsSaid() {
        XCTAssertEqual(AgentPhrases.doing(step("click", name: "Sign in", done: false)), "Clicking \u{201C}Sign in\u{201D}")
        XCTAssertEqual(AgentPhrases.did(step("click", name: "Sign in")), "Clicked \u{201C}Sign in\u{201D}")
        XCTAssertEqual(AgentPhrases.doing(step("click", done: false)), "Clicking")
        XCTAssertEqual(AgentPhrases.doing(step("open", target: "fjord.example/sign-in", done: false)), "Opening fjord.example")
        XCTAssertEqual(AgentPhrases.did(step("go", target: "localhost:3000/checkout")), "Went to localhost:3000")
        XCTAssertEqual(AgentPhrases.doing(step("read", done: false)), "Reading the page")
        XCTAssertEqual(AgentPhrases.doing(step("type", name: "Email", done: false)), "Typing in \u{201C}Email\u{201D}")
        XCTAssertEqual(AgentPhrases.did(step("press", target: "\u{23CE}")), "Pressed \u{23CE}")
        XCTAssertEqual(AgentPhrases.did(step("scroll", target: "to bottom")), "Scrolled to the bottom")
        var chose = step("select", name: "Guests")
        chose.after = "\u{201C}2\u{201D}"
        XCTAssertEqual(AgentPhrases.did(chose), "Chose \u{201C}2\u{201D} in \u{201C}Guests\u{201D}")
        XCTAssertEqual(AgentPhrases.doing(step("frobnicate", done: false)), "Working", "a tool Lun doesn't know yet: never its name")
    }

    func testMarksAndFailures() {
        XCTAssertEqual(AgentPhrases.mark("click"), "Click")
        XCTAssertEqual(AgentPhrases.mark("type"), "Type")
        XCTAssertEqual(AgentPhrases.mark("select"), "Choose")
        XCTAssertEqual(AgentPhrases.mark("hover"), "Point")
        XCTAssertEqual(AgentPhrases.failure("timeout"), "Took too long")
        XCTAssertEqual(AgentPhrases.failure("stale_element"), "The page had changed")
        XCTAssertFalse(AgentPhrases.failure("something_new").contains("_"))
    }

    /// The list says a typed secret only as bullets, and the whole address
    /// only where the phrase names just the site.
    func testTheDetailUnderAStep() {
        var steps = LabSteps()
        let open = steps.begin("open", target: LabSteps.target("open", ["url": "https://fjord.example/sign-in"]), tab: nil, at: 0)
        let site = steps.begin("go", target: LabSteps.target("go", ["url": "https://fjord.example/"]), tab: nil, at: 0)
        let email = steps.begin("type", target: "", tab: nil, at: 0)
        steps.located(email, role: "textbox", name: "Email", secret: false, typed: "ada@example.com")
        let password = steps.begin("type", target: "", tab: nil, at: 0)
        steps.located(password, role: "textbox", name: "Password", secret: true, typed: "hunter2")
        XCTAssertEqual(steps.step(open).flatMap(LabSteps.detail), "fjord.example/sign-in")
        XCTAssertNil(steps.step(site).flatMap(LabSteps.detail))
        XCTAssertEqual(steps.step(email).flatMap(LabSteps.detail), "\u{201C}ada@example.com\u{201D}")
        XCTAssertEqual(steps.step(password).flatMap(LabSteps.detail), LabSteps.bullets)
        XCTAssertFalse(steps.text.contains("hunter2"))
        XCTAssertFalse(steps.text.contains("_"))
    }

    /// A page's steps: its own and the ones on no page, not another's.
    func testThisPagesSteps() {
        var steps = LabSteps()
        let one = UUID(), two = UUID()
        steps.begin("open", target: "a.example", tab: nil, at: 0)
        steps.begin("read", target: "", tab: one, at: 0)
        steps.begin("read", target: "", tab: two, at: 0)
        XCTAssertEqual(steps.on(one).count, 2)
        XCTAssertEqual(steps.on(nil).count, 3)
    }
}
