import AppKit
import XCTest
@testable import Search

/// Send Feedback (Report.swift): an email for whoever has no GitHub
/// account, an issue for whoever has, each a draft with this build in it.
/// Every name here is made up.
@MainActor
final class FeedbackTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func email(_ extensions: [String]?) -> MailDraft {
        Feedback.email(version: "0.6.14", build: 312, system: "26.6 (25G70)", chip: "Apple M4 Pro", extensions: extensions)
    }

    private func fields(_ url: URL) -> [String: String] {
        Dictionary((URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
                   uniquingKeysWith: { first, _ in first })
    }

    func testTheEmailKnowsWhatIsAlwaysAskedForAndLeavesRoomToWrite() {
        let draft = email(["Tidy Tabs", "Ink Blocker"])
        XCTAssertEqual(draft.to, ["hello@lunbrowser.com"])
        XCTAssertEqual(draft.subject, "Feedback on Lun 0.6.14")
        XCTAssertEqual(draft.body, """



            —
            Lun 0.6.14, build 312
            macOS 26.6 (25G70)
            Apple M4 Pro
            Extensions: Tidy Tabs, Ink Blocker
            """)
        XCTAssertTrue(email([]).body.hasSuffix("\nExtensions: none"))
        XCTAssertTrue(email(nil).body.hasSuffix("\nApple M4 Pro"), "macOS before 15.4 has no extensions to name")
        XCTAssertEqual(MailDraft(string: draft.mailto), draft, "read back as it was written")
    }

    /// Hundreds of extensions, or one whose name is a page long, still make
    /// an address every webmail takes, and nothing is cut without saying so.
    func testManyExtensionsAreCountedRatherThanCutOff() {
        let many = (1...300).map { "拡張機能 \($0) med et langt navn" }
        let draft = email(many)
        XCTAssertTrue(Feedback.fits(draft))
        let named = draft.body.components(separatedBy: "拡張機能").count - 1
        XCTAssertGreaterThan(named, 3)
        XCTAssertTrue(draft.body.hasSuffix(", and \(300 - named) more"), String(draft.body.suffix(60)))
        for mail in Webmail.allCases where mail != .none {
            XCTAssertEqual(mail.compose(draft), mail.compose(exactly: draft), "\(mail) would have cut it")
        }
        XCTAssertFalse(email([String(repeating: "x", count: 5000) + "\nBcc: someone"]).body.contains("Bcc"), "a name is one short line")
    }

    func testTheIssueIsADraftWithTheBuildInIt() {
        let url = Feedback.issue(about: "26.6 (25G70)")
        XCTAssertTrue(url.absoluteString.hasPrefix("https://github.com/petterblaasmo/lun/issues/new?body="))
        XCTAssertTrue(fields(url)["body"]?.hasSuffix("macOS 26.6 (25G70)") == true)
        XCTAssertEqual(fields(Feedback.issue(title: "a & b", body: "1 + 1 = 2 #3")), ["title": "a & b", "body": "1 + 1 = 2 #3"])
        XCTAssertFalse(Feedback.issue(body: "1 + 1").absoluteString.contains("+"), "a + is read as a space")
    }

    /// What is on the sheet is what goes, in the email and in the issue.
    func testAReportIsSentAsItIsShown() {
        let report = Report(title: "A Report", line: "What it leaves out.", subject: "Something", ask: "What happened?",
                            facts: "0 Lun 0x1047f0000 + 12\n1 AppKit -[NSView draw] <a-b>")
        let question = report.question()
        XCTAssertEqual(question.reading?.text, report.text)
        XCTAssertEqual(report.email.body, report.text)
        XCTAssertEqual(MailDraft(string: report.email.mailto)?.body, report.text)
        XCTAssertEqual(fields(report.issue)["title"], "Something")
        XCTAssertEqual(fields(report.issue)["body"]?.replacingOccurrences(of: "```\n", with: "").trimmingCharacters(in: .newlines), report.text,
                       "the same words, between the marks of code")
        XCTAssertTrue(report.fits)
        let long = Report(title: "", line: "", subject: "", ask: "", facts: String(repeating: "å\n", count: 2000))
        XCTAssertFalse(long.fits)
    }

    /// Nothing leaves by itself: closing the sheet, or copying from it,
    /// opens nothing, and only the two buttons do.
    func testNothingIsOpenedUnlessASendButtonIsPressed() {
        Mail.seen = []
        defer { Mail.seen = [] }
        var sent = 0
        let report = Report(title: "A Report", line: "", subject: "S", ask: "What?", facts: "Facts")
        let closed = report.question { sent += 1 }
        closed.pressEscape()
        closed.answerOther()
        XCTAssertEqual(Mail.seen, [], "answered once: closed")
        XCTAssertEqual(sent, 0)
        let copied = report.question { sent += 1 }
        copied.copyReading()
        XCTAssertNil(copied.answered, "still up after Copy")
        XCTAssertEqual(Question.board.string(forType: .string), report.text)
        XCTAssertEqual(sent, 1)
        XCTAssertEqual(Mail.seen, [])
    }

    func testTheOtherWayIsNotTheOneWaitedFor() {
        var done: Bool?, other = 0
        let question = Question("Send Feedback", confirm: "Write an Email", other: .init(title: "Open an Issue on GitHub") { other += 1 })
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 640, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        question.ask(over: window) { done = $0 }
        question.answerOther()
        question.answerOther()
        XCTAssertEqual(done, false)
        XCTAssertEqual(other, 1)
    }

    func testMachineIsNamedWithoutAnythingOfItsOwn() {
        XCTAssertEqual(Machine.tidy("Version 26.6 (Build 25G70)"), "26.6 (25G70)")
        XCTAssertFalse(Machine.chip.isEmpty)
        XCTAssertFalse(Machine.chip.contains(NSUserName()))
    }
}
