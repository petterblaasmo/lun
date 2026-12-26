import AppKit
import XCTest
@testable import Search

/// A step an agent holds before it submits, in a tab of yours (AgentAsk):
/// asked at the foot of the window while that tab is in front, as nowhere
/// else over a tab of yours asks it; not asked there while the tab is
/// behind; and once the agent has been told to call again, said to be no
/// longer waited on, the answer kept for its next try.
@MainActor
final class AgentSubmitTests: XCTestCase {
    private var browsers: [Browser] = []
    private let site = "fjord.example"

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        AgentNeeds.shared.resetForTest()
        AgentAsk.shared.set(true, for: site)
    }

    override func tearDown() async throws {
        AgentAsk.shared.set(false, for: site)
        AgentAsk.shared.patienceForTest = nil
        for browser in browsers {
            AgentAsk.shared.forget(Set(browser.tabs.map(\.id)))
            browser.closeAll()
        }
        browsers.removeAll()
        AgentNeeds.shared.resetForTest()
        try await super.tearDown()
    }

    private func window(_ addresses: [String]) -> Browser {
        let browser = Browser(record: WindowRecord())
        browsers.append(browser)
        for (index, address) in addresses.enumerated() {
            if index > 0 || browser.tabs.isEmpty { browser.newTab() }
            browser.tabs.last?.hold(URL(string: address)!)
        }
        return browser
    }

    /// One agent throughout: an answer kept is for the one that asked.
    private static let agent = UUID()

    private func hold(_ tab: Tab, refused: @escaping (AgentRefusal) -> Void = { _ in }) -> Bool {
        AgentAsk.shared.clear(tab, client: "Claude Code", session: Self.agent, what: "button “Send”", submits: true,
                              resume: {}, refuse: refused)
    }

    func testAskedAtTheFootWhileTheTabIsInFront() throws {
        let browser = window(["https://\(site)/form", "https://other.example/"])
        let form = try XCTUnwrap(browser.tabs.first { $0.address?.host() == site })
        let other = try XCTUnwrap(browser.tabs.first { $0 !== form })
        browser.select(other)
        XCTAssertFalse(hold(form), "held until you answer")
        XCTAssertNil(AgentAsk.shared.pending(in: browser), "behind: asked on its row and in its notification")

        browser.select(form)
        let (tab, question) = try XCTUnwrap(AgentAsk.shared.pending(in: browser))
        XCTAssertTrue(tab === form)
        XCTAssertEqual(question.said, "It would press button “Send” on \(site).")

        AgentAsk.shared.allow(form)
        XCTAssertNil(AgentAsk.shared.pending(in: browser), "answered: gone")
        XCTAssertTrue(AgentNeeds.shared.all.isEmpty, "and no longer a need")
    }

    /// Two agents in one dev tab of yours: each answer is for the agent that
    /// asked, and the other's same step is asked about on its own.
    func testAnAnswerIsForTheAgentThatAsked() throws {
        let browser = window(["https://\(site)/form"])
        let form = try XCTUnwrap(browser.tabs.first)
        browser.select(form)
        let first = UUID(), second = UUID()
        func ask(_ who: UUID, _ name: String) -> Bool {
            AgentAsk.shared.clear(form, client: name, session: who, what: "button “Send”", submits: true, resume: {}, refuse: { _ in })
        }
        XCTAssertFalse(ask(first, "Claude Code"))
        AgentAsk.shared.allow(form)
        XCTAssertFalse(ask(second, "Claude Code 2"), "the first one's yes isn't the second's")
        XCTAssertEqual(AgentAsk.shared.question(for: form)?.client, "Claude Code 2")
        XCTAssertNotNil(AgentNeeds.shared.open(for: form.id, of: second))
        XCTAssertNil(AgentNeeds.shared.open(for: form.id, of: first), "marked under the one card, not both")
        XCTAssertTrue(ask(first, "Claude Code"), "the first one's is kept for it")

        // The first asks again over the second's question: one need, its own.
        XCTAssertFalse(ask(first, "Claude Code"))
        XCTAssertEqual(AgentNeeds.shared.all.map(\.client), ["Claude Code"], "the one no longer up waits on nothing")

        // Gone: its question and any answer kept go with it.
        AgentAsk.shared.forget(session: first)
        XCTAssertNil(AgentAsk.shared.question(for: form))
        XCTAssertTrue(AgentNeeds.shared.all.isEmpty)
    }

    func testToldToWaitSaysSo() async throws {
        let browser = window(["https://\(site)/form"])
        let form = try XCTUnwrap(browser.tabs.first)
        browser.select(form)
        AgentAsk.shared.patienceForTest = 0.1
        var told: String?
        XCTAssertFalse(hold(form) { told = $0.code })
        XCTAssertEqual(AgentAsk.shared.pending(in: browser)?.1.waiting, true)

        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(told, "waiting_for_person")
        let question = try XCTUnwrap(AgentAsk.shared.pending(in: browser)?.1, "the question stays up")
        XCTAssertFalse(question.waiting)
        XCTAssertTrue(question.said.hasSuffix(AgentAsk.Question.stopped), question.said)
        XCTAssertEqual(AgentNeeds.shared.all.map(\.kind), [.submit], "still yours to answer")

        // Submit now: its next try goes through without asking again.
        AgentAsk.shared.allow(form)
        XCTAssertTrue(hold(form), "the answer kept for its next try")
    }

    /// What a form would send, as its card says it: an empty field said to
    /// be, a secret one never shown, and what the agent types first in its
    /// own field's place.
    func testTheCardSaysWhatWouldBeSent() throws {
        let page: [String: Any] = ["own": 0, "count": 9, "fields": [
            ["label": "Name", "value": "Bo"],
            ["label": "Email", "value": ""],
            ["label": "Password", "secret": true, "filled": true],
            ["label": "Code", "secret": true, "filled": false],
            ["label": "", "value": "two\nlines\u{202E}"],
        ]]
        let form = try XCTUnwrap(AgentAskForm(page))
        XCTAssertEqual(form.fields.map(\.value), [.text("Bo"), .empty, .secret, .empty, .text("two lines")])
        XCTAssertEqual(form.fields.last?.label, "No label")
        XCTAssertEqual(form.more, 4)
        XCTAssertEqual(AgentAskForm(page, typing: ("Ada", true))?.fields.first?.value, .text("Ada"))
        XCTAssertEqual(AgentAskForm(page, typing: (" Berg", false))?.fields.first?.value, .text("Bo Berg"))
        XCTAssertFalse(AgentAskForm.Value.secret.said.isEmpty)
        XCTAssertNil(AgentAskForm(["box": [0, 0, 1, 1]]), "no form there")

        let secret: [String: Any] = ["own": 0, "fields": [["label": "Password", "secret": true, "filled": false]]]
        XCTAssertEqual(AgentAskForm(secret, typing: ("hunter22", true))?.fields.map(\.value), [.secret], "typed, and not shown")
    }

    /// The question's words: a form's, and one with no form named by its button.
    func testTheQuestionNamesTheButtonOnlyWithNoForm() {
        let save = AgentAsk.Question(what: "button “Save”", host: site, client: "Claude Code", session: Self.agent, press: "“Save”")
        XCTAssertEqual(save.title, "Let Claude Code press “Save”?")
        let form = AgentAsk.Question(what: "button “Send”", host: site, client: "", session: Self.agent, press: "“Send”", form: AgentAskForm(fields: []))
        XCTAssertEqual(form.title, "Let the agent submit this form?")
        XCTAssertEqual(form.place, "With “Send” on \(site)")
    }

    /// Asked beside the button, it isn't asked at the foot as well; with the
    /// button out of sight, it is.
    func testAskedAtTheFootOnlyWithTheButtonOutOfSight() throws {
        let browser = window(["https://\(site)/form"])
        let form = try XCTUnwrap(browser.tabs.first)
        browser.select(form)
        form.web.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertFalse(hold(form))
        AgentMarks.shared.hold(form, verb: AgentMarks.asking, box: [10, 10, 80, 30]) { _ in }
        XCTAssertNil(AgentAsk.shared.pending(in: browser), "beside its button")
        AgentMarks.shared.moved(form.id)
        XCTAssertNil(AgentMarks.shared.marks[form.id], "put away as the page moves")
        XCTAssertNil(AgentAsk.shared.pending(in: browser), "and not sent to the foot for that")
        AgentAsk.shared.allow(form)
        XCTAssertFalse(AgentMarks.shared.holds(form.id), "answered: nothing held")

        XCTAssertFalse(AgentAsk.shared.clear(form, client: "Claude Code", session: Self.agent, what: "button “Post”", submits: true,
                                             resume: {}, refuse: { _ in }))
        AgentMarks.shared.hold(form, verb: AgentMarks.asking, box: [10, 900, 80, 30]) { _ in }
        XCTAssertNotNil(AgentAsk.shared.pending(in: browser), "below the page: at the foot")
        AgentAsk.shared.deny(form)
    }

    /// The card never covers its button where there is any other room, nor
    /// leaves the page.
    func testTheCardStandsClearOfItsButton() {
        let page = CGSize(width: 1000, height: 700), card = CGSize(width: 320, height: 160)
        for box in [CGRect(x: 40, y: 40, width: 120, height: 40), CGRect(x: 860, y: 40, width: 120, height: 40),
                    CGRect(x: 40, y: 640, width: 120, height: 40), CGRect(x: 860, y: 640, width: 120, height: 40),
                    CGRect(x: 10, y: 640, width: 980, height: 40)] {
            let placed = CGRect(origin: Beside.place(card, by: box, in: page), size: card)
            XCTAssertFalse(placed.intersects(box), "\(box)")
            XCTAssertTrue(CGRect(origin: .zero, size: page).contains(placed), "\(box)")
        }
    }
}
