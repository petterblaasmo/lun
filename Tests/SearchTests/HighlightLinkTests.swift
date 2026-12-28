import AppKit
import JavaScriptCore
import XCTest
@testable import Search

/// Copy Link with Highlight: the link around the words, and which words. The
/// script's own choosing runs here on lines of text; that WebKit goes to what
/// it chose is tried in Tests/copy_page_markdown.py.
@MainActor
final class HighlightLinkTests: XCTestCase {
    func testTheAddressKeepsItsOwnSection() {
        func link(_ address: String) -> String { HighlightLink.link(to: URL(string: address)!, words: "sea,-rises") }
        XCTAssertEqual(link("https://quay.example/tides?a=1"), "https://quay.example/tides?a=1#:~:text=sea,-rises")
        XCTAssertEqual(link("https://quay.example/tides#low"), "https://quay.example/tides#low:~:text=sea,-rises")
        XCTAssertEqual(link("https://quay.example/#/board/4"), "https://quay.example/#/board/4:~:text=sea,-rises")
        // One that came with words of its own.
        XCTAssertEqual(link("https://quay.example/tides#low:~:text=old"), "https://quay.example/tides#low:~:text=sea,-rises")
        XCTAssertEqual(link("https://quay.example/tides#:~:text=old"), "https://quay.example/tides#:~:text=sea,-rises")
    }

    func testOnlyAWebPageHasOne() {
        XCTAssertTrue(HighlightLink.isWeb(URL(string: "https://quay.example/")))
        XCTAssertFalse(HighlightLink.isWeb(URL(string: "file:///tmp/a.html")))
        XCTAssertFalse(HighlightLink.isWeb(URL(string: "about:blank")))
        XCTAssertFalse(HighlightLink.isWeb(nil))
    }

    /// The link's words for `pick` in `lines`, the `nth` time it is there
    /// (from 0); `to`: the end of a pick over more than one line.
    private func words(_ lines: [String], _ pick: String, nth: Int = 0, to: String? = nil) throws -> String? {
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript(HighlightLink.words + """
        function chosen(lines, pick, nth, to) {
          for (var a = 0, i = -1; ; a++, i = -1) {
            while ((i = lines[a].indexOf(pick, i + 1)) >= 0 && nth) nth--;
            if (i >= 0) break;
          }
          var b = to ? lines.findIndex(function (line, n) { return n >= a && line.indexOf(to) >= 0; }) : a;
          return directive(lines, a, i, b, to ? lines[b].indexOf(to) + to.length : i + pick.length);
        }
        """)
        let made = js.objectForKeyedSubscript("chosen").call(withArguments: [lines, pick, nth, to as Any? ?? NSNull()])
        XCTAssertNil(js.exception?.toString())
        return made?.toString()
    }

    func testWordsThatAreThereOnceStandAlone() throws {
        XCTAssertEqual(try words(["The sea rises twice a day."], "sea rises"), "sea%20rises")
    }

    func testWordsThatAreThereTwiceGetTheOnesAround() throws {
        let line = ["The sea rises, and the sea falls."]
        XCTAssertEqual(try words(line, "sea"), "sea,-rises")
        XCTAssertEqual(try words(line, "sea", nth: 1), "sea,-falls")
        // The words around are in the blocks beside, when its own has none.
        XCTAssertEqual(try words(["Yes", "No", "Yes", "Maybe"], "Yes", nth: 1), "Yes,-Maybe")
        XCTAssertEqual(try words(["No", "Yes", "Perhaps", "Yes"], "Yes", nth: 1), "Perhaps-,Yes")
        // Accents, case and quotation marks tell nothing apart for a browser.
        XCTAssertEqual(try words(["Cafe one", "a CAFÉ two"], "CAFÉ"), "CAF%C3%89,-two")
    }

    /// A browser would go to the first of them, which isn't the one picked.
    func testWordsThatCantBeToldApartGiveNone() throws {
        XCTAssertEqual(try words(["same", "same", "same", "same"], "same", nth: 2), "")
    }

    func testHalfAWordIsMadeWhole() throws {
        XCTAssertEqual(try words(["An operative harbour"], "rative harb"), "operative%20harbour")
    }

    func testTheLinksOwnMarksAreWrittenOut() throws {
        XCTAssertEqual(try words(["co-op, open & busy (now)."], "co-op, open & busy (now)."), "co%2Dop%2C%20open%20%26%20busy%20%28now%29%2E")
    }

    func testALongPickIsItsTwoEnds() throws {
        let long = "One two three four " + String(repeating: "and so on ", count: 20) + "seven eight nine ten."
        XCTAssertEqual(try words([long], long), "One%20two%20three,eight%20nine%20ten%2E")
        XCTAssertEqual(try words(["First of all here", "Last of all there"], "of all here", to: "Last of"), "of%20all%20here,Last%20of")
    }

    func testWritingWithoutSpaces() throws {
        XCTAssertEqual(try words(["東京は日本の首都です。東京は大きい。"], "東京", nth: 1)?.removingPercentEncoding, "です。-,東京")
    }
}
