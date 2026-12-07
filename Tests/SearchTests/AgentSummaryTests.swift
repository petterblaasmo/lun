import XCTest
@testable import Search

/// What an agent did, summed up from its steps once it is done: written
/// for people, a sentence a site, the sites it only looked at, what didn't
/// work and what it left; and the detail under it, pages, fields changed
/// before → after (a secret only as bullets), what it pressed. Never a
/// secret, never a tool's name.
@MainActor
final class AgentSummaryTests: XCTestCase {
    private let q = LabSteps.quoted
    private var steps = LabSteps()
    private var now: TimeInterval = 0

    @discardableResult
    private func step(_ verb: String, target: String = "", error: String? = nil,
                      located: ((inout LabSteps, Int) -> Void)? = nil) -> Int {
        now += 1
        let id = steps.begin(verb, target: target, tab: nil, at: now)
        located?(&steps, id)
        steps.end(id, error: error, at: now + 0.1)
        return id
    }

    func testPagesFieldsAndPresses() {
        step("open", target: "fjord.example/sign-in")
        step("type") { $0.located($1, role: "textbox", name: "Name", secret: false, typed: "Ada", before: "") }
        step("type") { $0.located($1, role: "textbox", name: "Name", secret: false, typed: "Ada Lovelace", before: "Ada") }
        step("type") { $0.located($1, role: "password", name: "Password", secret: true, typed: "hunter2", before: nil) }
        step("select") { $0.located($1, role: "combobox", name: "Plan", secret: false, typed: nil, before: "Free", chose: "Pro") }
        step("click") { $0.located($1, role: "button", name: "Save", secret: false, typed: nil) }
        step("click") { $0.located($1, role: "button", name: "Save", secret: false, typed: nil) }
        step("go", target: "fjord.example/done")
        step("go", target: "fjord.example/sign-in")

        let summary = AgentSummary(steps)
        XCTAssertEqual(summary.pages, ["fjord.example/sign-in", "fjord.example/done"])
        XCTAssertEqual(summary.fields, [
            .init(element: "textbox “Name”", before: "empty", after: "“Ada Lovelace”"),
            .init(element: "password “Password”", before: LabSteps.bullets, after: LabSteps.bullets),
            .init(element: "combobox “Plan”", before: "“Free”", after: "“Pro”"),
        ])
        XCTAssertEqual(summary.pressed, ["button “Save”"])
        let text = summary.text(client: "Claude Code")
        XCTAssertFalse(text.contains("hunter2"))
        XCTAssertTrue(text.hasPrefix("Claude Code: Filled in 3 fields on fjord.example and pressed \(q("Save")).\nPages (2):"), text)
        XCTAssertTrue(text.contains("- textbox “Name”: empty → “Ada Lovelace”"))
    }

    func testFailedStepsAndUnchangedFieldsLeftOut() {
        step("click", error: "stale") { $0.located($1, role: "button", name: "Delete", secret: false, typed: nil) }
        step("open", target: "nowhere.example", error: "blocked")
        step("type") { $0.located($1, role: "textbox", name: "City", secret: false, typed: "Oslo", before: "Oslo") }
        let summary = AgentSummary(steps)
        XCTAssertTrue(summary.isEmpty)
        XCTAssertEqual(summary.text(client: "Agent"), "Agent: It didn't open or change anything. 2 steps didn't work.")
    }

    func testAppendedTextIsWhatTheFieldHolds() {
        step("type") {
            $0.located($1, role: "textbox", name: "Note", secret: false, typed: " more", before: "Some", appended: true)
        }
        XCTAssertEqual(AgentSummary(steps).fields.first?.after, "“Some more”")
    }

    /// Steps as an agent takes them, each done a moment later.
    private struct Record {
        var steps = LabSteps()
        var at: TimeInterval = 0

        mutating func step(_ verb: String, _ request: [String: Any] = [:], tab: UUID? = nil, error: String? = nil,
                           role: String = "", name: String = "", secret: Bool = false, typed: String? = nil,
                           before: String? = nil, chose: String? = nil) {
            let id = steps.begin(verb, target: LabSteps.target(verb, request), tab: tab, at: at)
            if !role.isEmpty || !name.isEmpty {
                steps.located(id, role: role, name: name, secret: secret, typed: typed, before: before, chose: chose)
            }
            at += 0.3
            steps.end(id, error: error, at: at)
        }
    }

    func testABookingWithASignIn() {
        let summary = AgentSummary(AgentChromeLookTests.record())
        XCTAssertEqual(summary.sentence(left: 1),
                       "Signed in on fjord.example, filled in 2 fields and pressed \(q("Book")). It left 1 page open.")
        XCTAssertEqual(summary.sites.first?.filled, ["Guests", "Name"], "not the fields it signed in with")
        XCTAssertEqual(summary.failed, 0, "a click that failed and then worked isn't said")
        let all = summary.sentence(left: 1) + summary.text(client: "Claude Code", left: 1)
        XCTAssertFalse(all.contains("hunter2"), "a password never")
        XCTAssertTrue(summary.text(client: "Claude Code").contains("textbox \(q("Password")): \(LabSteps.bullets) → \(LabSteps.bullets)"))
        XCTAssertFalse(all.contains("_"), "no tool's name")
    }

    func testNothingDone() {
        let summary = AgentSummary(LabSteps())
        XCTAssertTrue(summary.isEmpty)
        XCTAssertEqual(summary.sentence(), "It didn't open or change anything.")
        var looked = Record()
        looked.step("tabs")
        XCTAssertTrue(AgentSummary(looked.steps).isEmpty, "listing your tabs changes nothing")
    }

    func testOnlyLooking() {
        var record = Record()
        let docs = UUID(), hub = UUID()
        record.step("open", ["url": "https://docs.example/guide"])
        record.step("read", tab: docs)
        record.step("open", ["url": "https://github.com/lun/issues"])
        record.step("outline", tab: hub)
        XCTAssertEqual(AgentSummary(record.steps).sentence(), "Looked at docs.example and github.com.")
    }

    /// A tab of yours it worked in without going anywhere: named by where
    /// it is now.
    func testYourDevTab() {
        var record = Record()
        let yours = UUID()
        record.step("read", tab: yours)
        record.step("type", tab: yours, role: "textbox", name: "Title", typed: "Spring sale", before: "")
        record.step("click", tab: yours, role: "button", name: "Save")
        let summary = AgentSummary(record.steps) { $0 == yours ? "localhost:3000" : nil }
        XCTAssertEqual(summary.sentence(), "Filled in \(q("Title")) on localhost:3000 and pressed \(q("Save")).")
    }

    func testWhatDidntWork() {
        var record = Record()
        let page = UUID()
        record.step("open", ["url": "https://fjord.example/"])
        record.step("click", tab: page, error: "timeout", role: "button", name: "Pay")
        record.step("click", tab: page, error: "stopped", role: "button", name: "Pay")
        XCTAssertEqual(AgentSummary(record.steps).sentence(), "Looked at fjord.example. 1 step didn't work.",
                       "Stop isn't a failure")
    }

    func testManySites() {
        var record = Record()
        for (index, site) in ["a.example", "b.example", "c.example", "d.example"].enumerated() {
            let tab = UUID()
            record.step("open", ["url": "https://\(site)/"])
            if index < 3 { record.step("click", tab: tab, role: "button", name: "Go") } else { record.step("read", tab: tab) }
        }
        let summary = AgentSummary(record.steps)
        XCTAssertEqual(summary.sentence(left: 2),
                       "Pressed \(q("Go")) on a.example, then pressed \(q("Go")) on b.example, then worked on 1 more site. "
                       + "It left 2 pages open.")
        XCTAssertEqual(summary.sentence(left: 2).filter { $0 == "." }.count, 4, "two sentences, the sites' dots aside")
    }

    /// Worked on one site, failed a step, left pages: still two sentences.
    func testAtMostTwoSentences() {
        var record = Record()
        let docs = UUID(), shop = UUID()
        record.step("open", ["url": "https://docs.example/guide"])
        record.step("read", tab: docs)
        record.step("open", ["url": "https://shop.example/cart"])
        record.step("click", tab: shop, error: "timeout", role: "button", name: "Pay")
        record.step("type", tab: shop, role: "textbox", name: "Coupon", typed: "SPRING", before: "")
        record.step("click", tab: shop, role: "button", name: "Apply")
        XCTAssertEqual(AgentSummary(record.steps).sentence(left: 1),
                       "Filled in \(q("Coupon")) on shop.example and pressed \(q("Apply")). 1 step didn't work, and it left 1 page open.")
    }

    func testLists() {
        XCTAssertEqual(AgentSummary.list(["a"], most: 2), "a")
        XCTAssertEqual(AgentSummary.list(["a", "b"], most: 2), "a and b")
        XCTAssertEqual(AgentSummary.list(["a", "b", "c"], most: 3), "a, b and c")
        XCTAssertEqual(AgentSummary.list(["a", "b", "c", "d"], most: 2), "a, b and 2 more")
    }
}
