import XCTest
@testable import Search

/// The line at the foot of the page, when more than one thing is said at
/// once (dia-18): the first is read before the next takes its place, and
/// none is said once it is no longer true. The clock is the test's own.
@MainActor
final class SaidLinesTests: XCTestCase {
    private var lines = SaidLines()

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        lines = SaidLines()
    }

    private func say(_ text: String, about: String? = nil, stay: TimeInterval = 1.7, at now: TimeInterval) {
        lines.say(SaidLines.Line(text: text, about: about, stay: stay), at: now)
    }

    private var waiting: [String] { lines.waiting.map(\.line.text) }

    func testOneLineIsUpAtOnceAndGoesAfterItsTime() {
        XCTAssertNil(lines.next)
        say("Address copied", at: 100)
        XCTAssertEqual(lines.up?.text, "Address copied")
        XCTAssertEqual(try XCTUnwrap(lines.next), 101.7, accuracy: 0.001)
        lines.turn(at: 101.6)
        XCTAssertEqual(lines.up?.text, "Address copied", "not before its time")
        lines.turn(at: 101.7)
        XCTAssertNil(lines.up)
        XCTAssertNil(lines.next)
    }

    func testTheNextWaitsUntilTheFirstHasBeenRead() {
        say("Address copied", at: 100)
        say("Bookmarked", at: 100.2)
        XCTAssertEqual(lines.up?.text, "Address copied")
        XCTAssertEqual(waiting, ["Bookmarked"])
        XCTAssertEqual(try XCTUnwrap(lines.next), 100.8, accuracy: 0.001)
        lines.turn(at: 100.7)
        XCTAssertEqual(lines.up?.text, "Address copied", "0.8 s of its own")
        lines.turn(at: 100.8)
        XCTAssertEqual(lines.up?.text, "Bookmarked")
        // And then its whole time, from when it came up.
        XCTAssertEqual(try XCTUnwrap(lines.next), 102.5, accuracy: 0.001)
    }

    func testOneReadAlreadyGivesWayAtOnce() {
        say("Saved report.pdf", stay: 4, at: 100)
        say("Address copied", at: 100.8)
        XCTAssertEqual(lines.up?.text, "Address copied")
        XCTAssertTrue(waiting.isEmpty)
    }

    func testTheyComeInTheOrderTheyWereSaid() {
        for (n, text) in ["one", "two", "three"].enumerated() { say(text, at: 100 + Double(n) / 10) }
        XCTAssertEqual(waiting, ["two", "three"])
        lines.turn(at: 100.8)
        XCTAssertEqual(lines.up?.text, "two")
        // Said while one is still waiting: behind it, though the one up has
        // been read.
        say("four", at: 101.6)
        XCTAssertEqual(lines.up?.text, "two")
        XCTAssertEqual(waiting, ["three", "four"])
        lines.turn(at: 101.6)
        XCTAssertEqual(lines.up?.text, "three")
        lines.turn(at: 102.4)
        XCTAssertEqual(lines.up?.text, "four")
    }

    func testTwoWaitAtMost() {
        for text in ["one", "two", "three", "four"] { say(text, at: 100) }
        XCTAssertEqual(lines.up?.text, "one")
        XCTAssertEqual(waiting, ["three", "four"], "a third pushes out the oldest")
    }

    func testTheSameWordsCountOnce() {
        say("Address copied", at: 100)
        say("Address copied", at: 101)
        XCTAssertTrue(waiting.isEmpty)
        XCTAssertEqual(try XCTUnwrap(lines.next), 102.7, accuracy: 0.001, "its time starts over")

        say("Bookmarked", at: 101)
        say("Link copied", at: 101)
        say("Link copied", at: 101.1)
        XCTAssertEqual(lines.up?.text, "Bookmarked")
        XCTAssertEqual(waiting, ["Link copied"])
        // Said again while another waits: that one waits no longer for it.
        say("Bookmarked", at: 101.5)
        XCTAssertEqual(try XCTUnwrap(lines.next), 101.8, accuracy: 0.001)
    }

    func testTheSameWordsGoToTheNewestTab() {
        let (first, second) = (UUID(), UUID())
        lines.say(SaidLines.Line(text: "Opened in a new tab", tab: first), at: 100)
        lines.say(SaidLines.Line(text: "Opened in a new tab", tab: second), at: 100.1)
        XCTAssertEqual(lines.up?.tab, second)
    }

    func testWhatALineBelongsToWaitsWithIt() {
        let tab = UUID(), file = URL(fileURLWithPath: "/tmp/report.pdf")
        say("Address copied", at: 100)
        lines.say(SaidLines.Line(text: "Saved report.pdf", file: file, stay: 4), at: 100)
        lines.say(SaidLines.Line(text: "Opened in a new tab", tab: tab, stay: 3), at: 100)
        XCTAssertNil(lines.up?.file)
        lines.turn(at: 100.8)
        XCTAssertEqual(lines.up?.file, file)
        XCTAssertNil(lines.up?.tab)
        lines.turn(at: 101.6)
        XCTAssertEqual(lines.up?.tab, tab)
        XCTAssertEqual(try XCTUnwrap(lines.next), 104.6, accuracy: 0.001)
    }

    // MARK: - what is no longer true

    /// Autocorrect turned on and off again: "on" for another 0.8 s would
    /// be a lie.
    func testANewerWordOnTheSameThingGoesUpAtOnce() {
        say("Autocorrect on", about: "autocorrect", at: 100)
        say("Autocorrect off", about: "autocorrect", at: 100.1)
        XCTAssertEqual(lines.up?.text, "Autocorrect off")
        XCTAssertTrue(waiting.isEmpty)
        XCTAssertEqual(try XCTUnwrap(lines.next), 101.8, accuracy: 0.001, "a line of its own, with its own time")
        // About nothing in particular, two lines are not about the same.
        say("Bookmarked", at: 101)
        say("Image copied", at: 101)
        XCTAssertEqual(lines.up?.text, "Bookmarked")
        XCTAssertEqual(waiting, ["Image copied"])
    }

    func testANewerWordTakesThePlaceOfTheOneWaiting() {
        say("Address copied", at: 100)
        say("110%", about: "zoom", at: 100)
        say("Bookmarked", at: 100)
        say("121%", about: "zoom", at: 100.1)
        XCTAssertEqual(lines.up?.text, "Address copied")
        XCTAssertEqual(waiting, ["121%", "Bookmarked"])
    }

    func testOneThatWaitedTooLongIsNeverSaid() {
        say("110%", about: "zoom", at: 100)
        say("Bookmarked", at: 100)
        // Zoomed on and on, each step up at once: the one waiting waits.
        for step in 1...6 { say("\(110 + step)%", about: "zoom", at: 100 + Double(step) / 2) }
        XCTAssertEqual(waiting, ["Bookmarked"])
        lines.turn(at: 103.8)
        XCTAssertTrue(waiting.isEmpty, "3.8 s old: about something long past")
        XCTAssertEqual(lines.up?.text, "116%", "and the one up isn't cut short for it")
        XCTAssertEqual(try XCTUnwrap(lines.next), 104.7, accuracy: 0.001)
    }

    func testTakenBackUpOrWaiting() {
        say("one", at: 100)
        say("two", at: 100)
        say("three", at: 100)
        lines.takeBack(at: 100.1) { $0.text == "two" }
        XCTAssertEqual(lines.up?.text, "one")
        XCTAssertEqual(waiting, ["three"])
        // The one up: what waits for it needn't wait any longer.
        lines.takeBack(at: 100.2) { $0.text == "one" }
        XCTAssertEqual(lines.up?.text, "three")
        lines.takeBack(at: 100.3) { $0.text == "nothing said" }
        XCTAssertEqual(lines.up?.text, "three")
        lines.takeBack(at: 100.3) { $0.text == "three" }
        XCTAssertNil(lines.up)
        XCTAssertNil(lines.next)
    }

    // MARK: - the key

    func testTheKeyIsSaidAsItIsNowOrNotAtAll() {
        XCTAssertEqual(SaidLines.naming(Browser.undoKey, after: "12 tabs cleared"), "12 tabs cleared · ⌘Z")
        XCTAssertEqual(SaidLines.naming(KeyCombo("t", shift: true), after: "Closed"), "Closed · ⇧⌘T")
        XCTAssertEqual(SaidLines.naming(nil, after: "12 tabs cleared"), "12 tabs cleared")
        XCTAssertTrue(KeyCombo.isReserved(Browser.undoKey), "moved in Settings › Shortcuts, it would be looked up")
    }

    // MARK: - in a window

    func testTheWindowSaysTheSecondOnceTheFirstHasBeenRead() async throws {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        browser.announce("Address copied")
        browser.announce("Bookmarked")
        XCTAssertEqual(browser.announcement, "Address copied")
        // Taken back while it waits, it never comes.
        browser.announce("Image copied")
        browser.takeBack("Image copied")
        let end = Date().addingTimeInterval(10)
        while browser.announcement == "Address copied", Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(browser.announcement, "Bookmarked")
        while browser.announcement == "Bookmarked", Date() < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(browser.announcement)
    }
}
