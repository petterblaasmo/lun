import XCTest
@testable import Search

/// "can't prove who it is" is asked once for all the connections a page
/// opens at once to its site, not once more after each answer.
@MainActor
final class TrustAnswersTests: XCTestCase {
    private let answers = TrustAnswers()
    private let tab = UUID()
    private var got: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        got = []
    }

    private func join(_ excuse: String, _ site: String = "a.example", tab other: UUID? = nil, after: TimeInterval = 0) -> Bool {
        answers.join(excuse, site: site, tab: other ?? tab, now: Date(timeIntervalSinceReferenceDate: after)) {
            self.got.append("\(excuse) \($0)")
        }
    }

    private func answer(_ excuse: String, _ answer: TrustAnswers.Answer, tab other: UUID? = nil) {
        answers.answer(excuse, site: "a.example", tab: other ?? tab, answer, now: Date(timeIntervalSinceReferenceDate: 0))
    }

    func testConnectionsWaitingTakeTheOneAnswerOnceEach() {
        XCTAssertTrue(join("1"))
        XCTAssertFalse(join("1"))
        XCTAssertFalse(join("1"))
        XCTAssertEqual(got, [])
        answer("1", .goBack)
        answer("1", .goOn)
        XCTAssertEqual(got, ["1 goBack", "1 goBack", "1 goBack"])
    }

    func testGoBackStandsAMomentForTheWholeSite() {
        XCTAssertTrue(join("1"))
        XCTAssertTrue(join("2"), "another certificate is asked about for itself")
        answer("1", .goBack)
        XCTAssertEqual(got, ["1 goBack", "2 goBack"])
        XCTAssertFalse(join("3", after: 1), "one coming just after takes the no")
        XCTAssertEqual(got.last, "3 goBack")
        XCTAssertTrue(join("1", "b.example", after: 1), "another site still asks")
        XCTAssertTrue(join("1", tab: UUID(), after: 1), "and another tab")
        XCTAssertTrue(join("1", after: TrustAnswers.lingers + 1), "and this one, later")
    }

    func testGoingSomewhereAsksAgainAtOnce() {
        XCTAssertTrue(join("1"))
        answer("1", .goBack)
        answers.forget(tab: UUID())
        XCTAssertFalse(join("1", after: 1), "another tab's load changes nothing here")
        answers.forget(tab: tab)
        XCTAssertTrue(join("1", after: 1))
    }

    /// WebKit opens a connection before the load it is for begins, and that
    /// beginning takes down what is still waiting to be asked: the load's
    /// own connection must be asked about all the same.
    func testAQuestionTakenDownWithItsPageDoesNotStand() {
        XCTAssertTrue(join("1"))
        answer("1", .dropped)
        XCTAssertEqual(got, ["1 dropped"])
        XCTAssertTrue(join("1", after: 1))
    }

    func testContinueAnywayIsForTheCertificateShownOnly() {
        XCTAssertTrue(join("1"))
        XCTAssertTrue(join("2"))
        answer("1", .goOn)
        XCTAssertEqual(got, ["1 goOn"])
        answer("2", .goBack)
        XCTAssertEqual(got, ["1 goOn", "2 goBack"])
    }

    func testAPageNeverWaitsOnAQuestionHeldForAnotherTab() {
        let other = UUID()
        XCTAssertTrue(join("1"))
        XCTAssertTrue(join("1", tab: other))
        answer("1", .goOn, tab: other)
        XCTAssertEqual(got, ["1 goOn"])
        answer("1", .goBack)
        XCTAssertEqual(got, ["1 goOn", "1 goBack"])
    }
}
