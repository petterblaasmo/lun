import AppKit
import XCTest
@testable import Search

final class FuzzyTests: XCTestCase {
    private func nearly(_ typed: String, _ text: String) -> Bool {
        Fuzzy.nearly(Fuzzy.Word(typed), in: text.lowercased())
    }

    func testASlipFindsTheWordItMeant() {
        XCTAssertTrue(nearly("githb", "GitHub"), "a letter left out")
        XCTAssertTrue(nearly("gihtub", "github.com"), "two letters swapped")
        XCTAssertTrue(nearly("youtbe", "YouTube"))
        XCTAssertTrue(nearly("wikipeida", "wikipedia.org"))
        XCTAssertTrue(nearly("igthub", "github"), "the first two swapped")
        XCTAssertTrue(nearly("documantation", "Swift Documentation"), "two slips in a long word")
    }

    func testTooFarOrTooShortFindsNothing() {
        XCTAssertFalse(nearly("gti", "git"), "under four letters, no slips")
        XCTAssertFalse(nearly("xithub", "github"), "the first letter has to be right")
        XCTAssertFalse(nearly("gthbb", "github"))
        XCTAssertFalse(nearly("hello", "world wide web"))
    }

    func testALetterOutsideASCIICountsAsOne() {
        XCTAssertTrue(nearly("psåke", "Påske"), "two swapped")
        XCTAssertTrue(nearly("paske", "Påske"), "typed without its ring")
        XCTAssertTrue(nearly("kobenhavn", "København"))
        XCTAssertFalse(nearly("blå", "bly"), "three letters, no slips")
        XCTAssertFalse(nearly("서울", "서운"), "two letters, though six bytes")
        XCTAssertFalse(nearly("한글날", "한글달"))
        XCTAssertTrue(nearly("smøbrrød", "Smørbrød til lunsj"), "two swapped")
        XCTAssertTrue(nearly("kjæreste", "kjåreste"))
        XCTAssertTrue(nearly("ålseund", "Ålesund kommune"))
        XCTAssertTrue(nearly("låesund", "Ålesund kommune"), "the first two swapped")
        XCTAssertTrue(nearly("cafés", "cafes"), "and the other way round")
        XCTAssertTrue(nearly("대한국민", "대한민국 여행"))
        XCTAssertTrue(nearly("녕안하세요", "안녕하세요"))
        XCTAssertFalse(nearly("대한민국", "대한사회"))
        XCTAssertFalse(nearly("værmelding", "vinmonopolet"))
        XCTAssertFalse(nearly("østfold", "vestfold"), "the first letter has to be right")
    }

    func testTwoTyposFromTenLettersWhateverTheAlphabet() {
        XCTAssertFalse(nearly("kjøkkenet", "kjøkkanat"), "nine letters, though ten bytes")
        XCTAssertTrue(nearly("kjøkkenene", "kjøkkanane"), "ten letters, two wrong")
        XCTAssertTrue(nearly("arbeidspåss", "arbeidsplass"))
    }

    func testAnAccentIsTheSameLetterEitherWayItIsWritten() {
        let apart = "École café".decomposedStringWithCanonicalMapping
        XCTAssertTrue(nearly("écoel", apart))
        XCTAssertTrue(nearly("écoel".decomposedStringWithCanonicalMapping, "École"))
        XCTAssertFalse(nearly("café", apart.replacingOccurrences(of: "caf", with: "kaf")))
    }

    func testADashOrAQuotationMarkPartsTwoWords() {
        XCTAssertTrue(nearly("gihtub", "“GitHub”"))
        XCTAssertTrue(nearly("gihtub", "home–github"))
        XCTAssertTrue(nearly("기차간시", "예매・기차시간"))
        XCTAssertFalse(nearly("대한국민", "x대한민국"), "inside a word is no start")
    }

    func testTyposAtTheEdgeOfWhatCanStillMatch() {
        XCTAssertTrue(nearly("abcdefghij", "abefghij"), "two left out")
        XCTAssertTrue(nearly("abcdefghij", "a12bcdefghij"), "two too many")
        XCTAssertTrue(nearly("abcdefghij", "axxxx a1bcedfghij"), "one too many and a swap")
        XCTAssertFalse(nearly("abcdefghij", "abcxxx abcxxxzzz abcdxxxxzz"), "nothing left from the word before")
        let long = String(repeating: "x", count: 1024)
        XCTAssertTrue(nearly(long + "ab", long + "ba"))
        XCTAssertFalse(nearly(long + "abc", long + "xyz"))
    }

    func testEveryWordHasToBeThereOrNearly() {
        let page = "대한민국 기사 – smørbrød example.org/notes/1234"
        XCTAssertEqual(Fuzzy.match(["대한민국", "notes"].map { Fuzzy.Word($0) }, in: page), 1, "as typed")
        XCTAssertEqual(Fuzzy.match(["대한국민", "ntoes"].map { Fuzzy.Word($0) }, in: page), 0, "with typos")
        XCTAssertNil(Fuzzy.match(["smørbrød", "weather"].map { Fuzzy.Word($0) }, in: page))
        XCTAssertNil(Fuzzy.match(["notes", "blå"].map { Fuzzy.Word($0) }, in: page), "too short to guess at")
    }

    func testLettersInOrderAbbreviate() {
        XCTAssertTrue(Fuzzy.abbreviates("dwn", "downloads"))
        XCTAssertFalse(Fuzzy.abbreviates("wnd", "downloads"))
        XCTAssertFalse(Fuzzy.abbreviates("dnw", "downloads"))
    }
}

@MainActor
final class AddressCommandTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testPartOfANameIsOfferedButNeverTakesReturn() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let saved = browser.prefs.commandBar
        defer { browser.prefs.commandBar = saved }
        browser.prefs.commandBar = true

        XCTAssertEqual(AddressCommand.matching("downloads", in: browser), .downloads)
        XCTAssertNil(AddressCommand.near("downloads", in: browser), "a whole name is the command itself")
        for typed in ["down", "dwn", "Downl", "downlaods", "dowloads"] {
            XCTAssertEqual(AddressCommand.near(typed, in: browser), .downloads, typed)
        }
        XCTAssertEqual(AddressCommand.near("priv", in: browser), .newPrivateTab)
        XCTAssertEqual(AddressCommand.near("setings", in: browser), .settings)
        XCTAssertEqual(AddressCommand.near("side", in: browser), .toggleSidebar)
        XCTAssertNil(AddressCommand.near("do", in: browser), "two letters are any search")
        XCTAssertNil(AddressCommand.near("weather", in: browser))

        let exact = browser.placeOffers(for: "downloads").offers
        XCTAssertEqual(exact.first?.kind, .command(.downloads), "a whole name still runs on Return")

        let part = browser.placeOffers(for: "dwn").offers
        XCTAssertEqual(part.last?.kind, .command(.downloads), "part of a name is offered, last")
        XCTAssertFalse(part.first?.kind.isCommand ?? true, "and Return still searches")

        browser.prefs.commandBar = false
        XCTAssertFalse(browser.placeOffers(for: "dwn").offers.contains { $0.kind.isCommand }, "off means off")
    }

    func testMenuCommandsAndSettingsPagesAreOfferedUnderTheRest() {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let prefs = browser.prefs
        let saved = (prefs.commandBar, prefs.splitView, prefs.bookmarksBar)
        defer { (prefs.commandBar, prefs.splitView, prefs.bookmarksBar) = saved }
        prefs.commandBar = true

        // By the words of the name, in any order, from their start.
        XCTAssertEqual(AddressCommand.listed("hide el", in: browser).first, .menu("view.hide"))
        XCTAssertEqual(AddressCommand.listed("bar bookm", in: browser).first, .menu("bookmarks.bar"))
        XCTAssertEqual(AddressCommand.listed("priv tab", in: browser).first, .menu("file.newPrivateTab"))
        XCTAssertEqual(AddressCommand.listed("appear", in: browser).first, .page(.appearance))
        XCTAssertEqual(AddressCommand.listed("privacy", in: browser).first, .page(.privacy))
        XCTAssertTrue(AddressCommand.listed("zoom", in: browser).starts(with: [.menu("view.zoomIn"), .menu("view.zoomOut")]))
        // And by the name it had before.
        XCTAssertEqual(AddressCommand.listed("import from", in: browser).first, .menu("file.import"))
        XCTAssertEqual(AddressCommand.listed("bring things", in: browser), [.menu("file.import")])
        browser.folded = true
        XCTAssertEqual(AddressCommand.listed("peek at", in: browser), [.menu("view.peekColumn")])
        browser.folded = false
        XCTAssertEqual(AddressCommand.menu("view.hide").title, "Hide Elements…")
        XCTAssertEqual(AddressCommand.menu("view.hide").key, ShortcutStore.shared.key(for: "view.hide")?.display)
        XCTAssertEqual(AddressCommand.page(.privacy).title, "Privacy & Passwords Settings")

        // Never an address, nor two letters, nor what a word above already is.
        XCTAssertTrue(AddressCommand.listed("reload.com", in: browser).isEmpty)
        XCTAssertTrue(AddressCommand.listed("zo", in: browser).isEmpty)
        XCTAssertFalse(AddressCommand.listed("downloads", in: browser).contains(.menu("history.downloads")))
        XCTAssertFalse(AddressCommand.listed("address", in: browser).contains(.menu("file.openAddress")), "the field is open")

        // Hidden where the menu hides it: a feature off, no page, no pair.
        prefs.splitView = false
        XCTAssertFalse(AddressCommand.listed("split", in: browser).contains(.menu("tabs.split")))
        prefs.splitView = true
        XCTAssertTrue(AddressCommand.listed("split", in: browser).contains(.menu("tabs.split")))
        XCTAssertFalse(AddressCommand.listed("swap pages", in: browser).contains(.menu("tabs.swapSplit")), "no pair on screen")
        XCTAssertTrue(AddressCommand.listed("summarize", in: browser).isEmpty, "Lun has no AI add-on")
        let captures = prefs.capturesPages
        prefs.capturesPages = false
        XCTAssertFalse(AddressCommand.listed("capture", in: browser).contains(.menu("view.capture")), "Capture pages off")
        prefs.capturesPages = true
        XCTAssertTrue(AddressCommand.listed("capture", in: browser).contains(.menu("view.capture")))
        prefs.capturesPages = captures
        XCTAssertNotEqual(browser.active?.isWeb, true)
        XCTAssertTrue(AddressCommand.listed("reader", in: browser).isEmpty, "no page to read")

        // Under the search, so Return still searches; the menu's action runs.
        let offers = browser.placeOffers(for: "bookmarks bar").offers
        XCTAssertFalse(offers.first?.kind.isCommand ?? true)
        XCTAssertEqual(offers.last?.kind, .command(.menu("bookmarks.bar")))
        let before = prefs.bookmarksBar
        AddressCommand.menu("bookmarks.bar").run(on: browser)
        XCTAssertNotEqual(prefs.bookmarksBar, before, "the menu's own action")

        prefs.commandBar = false
        XCTAssertFalse(browser.placeOffers(for: "bookmarks bar").offers.contains { $0.kind.isCommand }, "off means off")
    }

    func testABookmarkFoundOnlyThroughATypoGoesUnderHistory() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let slip = try XCTUnwrap(URL(string: "https://dashboards.example/d/nodes"))
        let mark = try XCTUnwrap(browser.bookmarks.add(slip, title: "Nodes dashboard"))
        defer { browser.bookmarks.remove(mark.id) }

        // "noda": one letter from "nodes", exact only in history.
        let alone = browser.placeOffers(for: "noda").offers.filter { $0.kind == .bookmark }
        XCTAssertEqual(alone.first?.url, slip, "with nothing else, the slip is offered")
        let page = try XCTUnwrap(URL(string: "https://wiki.example/noda"))
        browser.history.record(page, title: "Noda")
        defer { browser.history.forget(History.identity(for: page)) }
        let offers = browser.placeOffers(for: "noda").offers.filter { $0.kind == .visited || $0.kind == .bookmark }
        XCTAssertEqual(offers.first?.url, page, "where you have been, as typed, before a bookmark one letter off")
        XCTAssertTrue(offers.contains { $0.url == slip }, "the bookmark is still offered, under it")

        let exact = browser.placeOffers(for: "nodes").offers.filter { $0.kind == .visited || $0.kind == .bookmark }
        XCTAssertEqual(exact.first?.url, slip, "a bookmark that fits as typed still leads")
    }
}
