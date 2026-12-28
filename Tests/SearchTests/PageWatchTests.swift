import Foundation
import XCTest
@testable import Search

/// What a look makes of a watched part (PageWatch.swift): news once, never
/// from a page that didn't open or came half built, and left alone for
/// longer when the site turns Lun away.
final class PageWatchTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func watch(_ said: String = "1 290 kr", signedIn: Bool = false) -> PageWatch {
        PageWatch(address: URL(string: "https://shop.example/kettle")!, title: "Kettle", path: ["#price"], width: 1200, space: UUID(),
                  signedIn: signedIn, since: start, said: said, digest: PageWatch.digest(said), looked: start)
    }

    func testTheSameWordsAreNoNews() {
        var one = watch()
        XCTAssertNil(one.take(.said("1 290 kr"), at: start + 900))
        XCTAssertEqual(one.looked, start + 900)
        XCTAssertNil(one.changed)
    }

    func testNewWordsAreNewsOnce() {
        var one = watch()
        XCTAssertEqual(one.take(.said("990 kr"), at: start + 900), .changed(was: "1 290 kr", now: "990 kr"))
        XCTAssertNil(one.take(.said("990 kr"), at: start + 1800))
        XCTAssertEqual(one.changed, start + 900)
        XCTAssertEqual(one.take(.said("1 290 kr"), at: start + 2700), .changed(was: "990 kr", now: "1 290 kr"))
    }

    func testGoneOnlyTheSecondTimeAndSaidOnce() {
        var one = watch()
        XCTAssertNil(one.take(.missing(door: false), at: start + 900), "one page that came half built")
        XCTAssertEqual(one.take(.missing(door: false), at: start + 1800), .gone)
        XCTAssertNil(one.take(.missing(door: false), at: start + 2700))
        XCTAssertEqual(one.take(.said("1 290 kr"), at: start + 3600), .back)
        XCTAssertNil(one.take(.said("1 290 kr"), at: start + 4500))
    }

    func testMissedOnceIsForgottenWhenItIsThereAgain() {
        var one = watch()
        XCTAssertNil(one.take(.missing(door: false), at: start + 900))
        XCTAssertNil(one.take(.said("1 290 kr"), at: start + 1800))
        XCTAssertNil(one.take(.missing(door: false), at: start + 2700))
        XCTAssertEqual(one.misses, 1)
    }

    func testBackWithOtherWordsIsAChange() {
        var one = watch("Sold out")
        _ = one.take(.missing(door: false), at: start + 900)
        _ = one.take(.missing(door: false), at: start + 1800)
        XCTAssertEqual(one.take(.said("Buy tickets"), at: start + 2700), .changed(was: "Sold out", now: "Buy tickets"))
    }

    func testASignInRunOutIsSaidAsThat() {
        var mine = watch(signedIn: true)
        _ = mine.take(.missing(door: true), at: start + 900)
        XCTAssertEqual(mine.take(.missing(door: true), at: start + 1800), .signedOut)
        // Looked at signed out, there is no sign-in of yours to run out.
        var out = watch()
        _ = out.take(.missing(door: true), at: start + 900)
        XCTAssertEqual(out.take(.missing(door: true), at: start + 1800), .gone)
    }

    func testAPageThatDoesntOpenIsLeftAloneForLonger() {
        var one = watch()
        XCTAssertEqual(one.due, start + 15 * 60)
        for minutes in [30.0, 60, 120, 240, 240] {
            XCTAssertNil(one.take(.failed, at: start))
            XCTAssertEqual(one.due, start + minutes * 60)
        }
        XCTAssertNil(one.take(.said("1 290 kr"), at: start))
        XCTAssertEqual(one.due, start + 15 * 60)
    }

    func testItSaysWhenThePageLastOpened() {
        var one = watch()
        _ = one.take(.said("1 290 kr"), at: start + 900)
        for look in 2...5 { _ = one.take(.failed, at: start + Double(look) * 86_400) }
        XCTAssertEqual(one.opened, start + 900, "not when it was last tried")
        XCTAssertEqual(one.state, "The page hasn’t opened since \((start + 900).formatted(.dateTime.day().month(.wide)))")
        // Opened again, and closed again later: from the new time.
        _ = one.take(.said("1 290 kr"), at: start + 6 * 86_400)
        _ = one.take(.failed, at: start + 7 * 86_400)
        XCTAssertEqual(one.opened, start + 6 * 86_400)
    }

    func testTheEndOfALongPartCountsToo() {
        let long = String(repeating: "word ", count: 600)
        var one = watch(long + "old")
        guard case .changed = one.take(.said(long + "new"), at: start + 900) else { return XCTFail("the end changed") }
        XCTAssertLessThanOrEqual(one.said.count, PageWatch.keeps)
    }

    func testALineSaysOnlyWhatDiffers() {
        XCTAssertEqual(PageWatch.line(was: "Kettle 1290 kr in stock", now: "Kettle 990 kr in stock"), "Was “1290”, now “990”")
        XCTAssertEqual(PageWatch.line(was: "Build running", now: "Build running again"), "New: “again”")
        XCTAssertEqual(PageWatch.line(was: "Nearly sold out", now: "sold out"), "Gone: “Nearly”")
        XCTAssertEqual(PageWatch.line(was: "a a", now: "a a a"), "New: “a”")
        XCTAssertEqual(PageWatch.line(was: "same", now: "same"), "Further down than the words Lun keeps.")
    }

    func testAMonthAndNoLonger() {
        XCTAssertEqual(watch().ends, start + 30 * 86_400)
    }

    func testKeptAndReadBack() throws {
        var one = watch(signedIn: true)
        _ = one.take(.said("990 kr"), at: start + 900)
        XCTAssertEqual(try JSONDecoder().decode(PageWatch.self, from: JSONEncoder().encode(one)), one)
    }
}
