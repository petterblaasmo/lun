import Foundation
import XCTest
@testable import Search

/// The page's title beside the site in the address field at rest (#1635,
/// AtRest.beside): the site's own name left off either end, and nothing
/// when the title says no more than the site does.
final class AddressTitleTests: XCTestCase {
    private func beside(_ title: String, at address: String) throws -> String? {
        try XCTUnwrap(AtRest.make(URL(string: address)!, isSuffix: nil)).beside(title)
    }

    func testATitleIsSaidAsItIs() throws {
        XCTAssertEqual(try beside("Pull requests", at: "https://github.com/pulls"), "Pull requests")
        XCTAssertEqual(try beside("  Two\n  lines  ", at: "https://example.com/"), "Two lines")
    }

    func testTheSitesOwnNameIsLeftOffEitherEnd() throws {
        XCTAssertEqual(try beside("Pull requests · lun · GitHub", at: "https://github.com/pulls"), "Pull requests · lun")
        XCTAssertEqual(try beside("YouTube - Some video", at: "https://www.youtube.com/watch"), "Some video")
        XCTAssertEqual(try beside("Release notes — Lun", at: "http://lun.localhost:8000/"), "Release notes")
        XCTAssertEqual(try beside("Getting started | docs.github.com", at: "https://docs.github.com/en"), "Getting started")
        XCTAssertEqual(try beside("Spring sale - Store - Apple", at: "https://www.apple.com/store"), "Spring sale - Store")
    }

    func testNothingWhenTheTitleIsTheSite() throws {
        XCTAssertNil(try beside("", at: "https://github.com/"))
        XCTAssertNil(try beside("GitHub", at: "https://github.com/"))
        XCTAssertNil(try beside("GitHub", at: "https://gist.github.com/"))
        XCTAssertNil(try beside("localhost", at: "http://localhost:3000/"))
        XCTAssertNil(try beside("github.com", at: "https://github.com/"))
        XCTAssertNil(try beside("GitHub · GitHub", at: "https://github.com/"))
        XCTAssertNil(try beside("Docs", at: "https://docs.github.com/en"))
        XCTAssertEqual(try beside("Go", at: "https://google.com/"), "Go", "a word inside a label is not the label")
        XCTAssertNil(try beside("127.0.0.1", at: "http://127.0.0.1:8000/"))
        XCTAssertNil(try beside("report.pdf", at: "file:///Users/someone/report.pdf"))
    }

    func testDirectionMarksCantTurnTheLineAround() throws {
        let said = try XCTUnwrap(try beside("Docs\u{202E}moc.elgoog", at: "https://example.com/"))
        XCTAssertFalse(said.unicodeScalars.contains { (0x202A...0x202E).contains($0.value) })
        XCTAssertEqual(try beside("ملاحظات الإصدار", at: "https://example.com/"), "ملاحظات الإصدار")
    }
}
