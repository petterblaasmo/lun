import XCTest
@testable import Search

@MainActor
final class SiteSearchTests: XCTestCase {
    func testKeywordSiteShortcutCanBeOfferedByItsKeyword() throws {
        let keyword = Keyword(keyword: "grk", template: "https://grok.com/?q=%s")

        let site = try XCTUnwrap(SiteSearch.match("gr", learnedToo: false, keywords: [keyword]))

        XCTAssertEqual(site.name, "Grok")
        XCTAssertEqual(site.host, "grok.com")
        XCTAssertEqual(site.template, keyword.template)
        XCTAssertEqual(site.aliases, ["grk"])
    }

    private let inPath = SearchSite(name: "Music", host: "music.example", template: "https://music.example/search/%s")

    func testWordsAtTheEndOfThePathKeepASlashOfTheirOwn() throws {
        let url = try XCTUnwrap(URL(string: "https://music.example/search/AC%2FDC"))
        XCTAssertEqual(SiteSearch.words(in: url, searchedOn: inPath), "AC/DC")
    }

    func testWordsAtTheEndOfThePathAreReadDecoded() throws {
        let url = try XCTUnwrap(URL(string: "https://music.example/search/daft%20punk"))
        XCTAssertEqual(SiteSearch.words(in: url, searchedOn: inPath), "daft punk")
    }

    func testAPageUnderTheSearchPageIsNotASearch() throws {
        let url = try XCTUnwrap(URL(string: "https://music.example/search/a/b"))
        XCTAssertNil(SiteSearch.words(in: url, searchedOn: inPath))
    }

    // MARK: - ports (#586)

    private let three = SearchSite(name: "Three", host: "localhost:3000", template: "http://localhost:3000/search?q=%s")
    private let four = SearchSite(name: "Four", host: "localhost:4000", template: "http://localhost:4000/search?q=%s")

    private func trace(_ address: String) -> History.Trace {
        History.Trace(key: address, address: address, title: "", url: URL(string: address)!, last: Date(), count: 1)
    }

    func testEachPortHasItsOwnPastSearches() {
        let traces = [trace("http://localhost:3000/search?q=apples"), trace("http://localhost:4000/search?q=pears"),
                      trace("http://localhost/search?q=plums")]
        XCTAssertEqual(SiteSearch.pastSearches(on: three, in: traces), ["apples"])
        XCTAssertEqual(SiteSearch.pastSearches(on: four, in: traces), ["pears"])
    }

    func testTheSchemesOwnPortIsTheSameAsNone() throws {
        let plain = SearchSite(name: "Plain", host: "example.com", template: "http://example.com/search?q=%s")
        let url = try XCTUnwrap(URL(string: "http://example.com:80/search?q=figs"))
        XCTAssertEqual(SiteSearch.words(in: url, searchedOn: plain), "figs")
        let secure = SearchSite(name: "Secure", host: "example.com", template: "https://example.com:443/search?q=%s")
        XCTAssertEqual(SiteSearch.words(in: try XCTUnwrap(URL(string: "https://example.com/search?q=figs")), searchedOn: secure), "figs")
        XCTAssertNil(SiteSearch.words(in: try XCTUnwrap(URL(string: "https://example.com:8443/search?q=figs")), searchedOn: secure))
    }
}
