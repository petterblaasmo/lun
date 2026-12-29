import AppKit
import JavaScriptCore
import PDFKit
import XCTest
@testable import Search

/// Copy Page as Markdown: what Lun writes around a page's text, what it says,
/// what it makes plain, and what comes of tabs with no page to read. The
/// page's own script is tried on made-up pages in Tests/copy_page_markdown.py.
@MainActor
final class PageMarkdownTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func page(_ title: String, _ address: String?, _ text: String = "", _ kind: PageMarkdown.Page.Kind? = .page,
                      cut: Bool = false) -> PageMarkdown.Page {
        PageMarkdown.Page(title: title, address: address.flatMap(URL.init(string:)), text: text, kind: kind, cut: cut)
    }

    func testTheTitleTheAddressThenTheText() {
        XCTAssertEqual(PageMarkdown.written(page("Tides", "https://quay.example/tides", "The sea.")),
                       "# Tides\nhttps://quay.example/tides\n\nThe sea.")
        // As Copy Clean Link has the address.
        XCTAssertEqual(PageMarkdown.written(page("Tides", "https://quay.example/tides?id=4&utm_source=mail#low", "The sea.")),
                       "# Tides\nhttps://quay.example/tides?id=4#low\n\nThe sea.")
        XCTAssertEqual(PageMarkdown.written(page("Tides", "https://quay.example/tides", "The sea.", cut: true)),
                       "# Tides\nhttps://quay.example/tides\n\nThe sea.\n\n…")
    }

    func testATitleIsOneLineOfPlainText() {
        XCTAssertEqual(PageMarkdown.written(page("  Notes on\n *tides* [draft] ", "https://quay.example/", "", nil)),
                       "# Notes on \\*tides\\* \\[draft\\]\nhttps://quay.example/")
        XCTAssertEqual(PageMarkdown.written(page("", "https://quay.example/", "", nil)), "# quay.example\nhttps://quay.example/")
        // An address that holds the page itself isn't written out.
        XCTAssertEqual(PageMarkdown.written(page("Drawn", "data:text/html,<p>words", "words")), "# Drawn\n\nwords")
    }

    func testSeveralPagesHaveARuleBetween() {
        XCTAssertEqual(PageMarkdown.written([page("A", "https://a.example/", "One."), page("B", "https://b.example/", "", nil)]),
                       "# A\nhttps://a.example/\n\nOne.\n\n---\n\n# B\nhttps://b.example/\n")
    }

    func testWhatIsSaid() {
        let read = page("A", "https://a.example/", "One."), bare = page("B", "https://b.example/", "", nil)
        XCTAssertEqual(PageMarkdown.said([read]), "Page copied as Markdown")
        XCTAssertEqual(PageMarkdown.said([page("A", nil, "One.", .picked)]), "Selection copied as Markdown")
        XCTAssertEqual(PageMarkdown.said([page("A", nil, "One.", cut: true)]), "Start of the page copied as Markdown")
        XCTAssertEqual(PageMarkdown.said([bare]), "Title and link copied: no text to read here")
        var asleep = bare
        asleep.asleep = true
        XCTAssertEqual(PageMarkdown.said([asleep]), "Title and link copied: the tab is asleep")
        XCTAssertEqual(PageMarkdown.said([read, read]), "2 pages copied as Markdown")
        XCTAssertEqual(PageMarkdown.said([read, bare, read]), "2 pages copied, 1 as a link only")
        XCTAssertEqual(PageMarkdown.said([read, bare, bare]), "1 page copied, 2 as a link only")
        XCTAssertEqual(PageMarkdown.said([bare, bare]), "2 titles and links copied")
    }

    /// A PDF's text is made plain here and a page's by its own script: the
    /// same words have to come out the same.
    func testLunAndThePagesScriptEscapeAlike() throws {
        let js = try XCTUnwrap(JSContext())
        js.evaluateScript(PageMarkdown.escaping)
        XCTAssertNil(js.exception?.toString())
        let escape = try XCTUnwrap(js.objectForKeyedSubscript("escaped")), start = try XCTUnwrap(js.objectForKeyedSubscript("started"))
        for (text, plain) in [
            ("plain words, and more.", "plain words, and more."),
            ("snake_case and _this_ __init__", "snake_case and \\_this\\_ \\_\\_init\\_\\_"),
            ("2 * 3 * 4, *that* and * ", "2 * 3 * 4, \\*that\\* and * "),
            ("*", "\\*"), ("a*", "a\\*"),
            ("`code` [1] C:\\dir \\* end\\", "\\`code\\` \\[1\\] C:\\dir \\\\\\* end\\\\"),
            ("a < b, <b> </b> <!-- x", "a < b, \\<b> \\</b> \\<!-- x"),
            ("R&D &copy; &#38; &x", "R&D \\&copy; \\&#38; &x"),
            ("~5 ~~gone~~", "~5 \\~\\~gone\\~\\~"),
            ("Blåbær på fjellet – «ja» 東京_x", "Blåbær på fjellet – «ja» 東京_x"),
        ] {
            XCTAssertEqual(PageMarkdown.escaped(text), plain, text)
            XCTAssertEqual(escape.call(withArguments: [text]).toString(), plain, text)
        }
        for (line, plain) in [
            ("# not a heading", "\\# not a heading"), ("#tag", "#tag"), ("- a", "\\- a"), ("-5 degrees", "-5 degrees"), ("+ b", "\\+ b"),
            ("1. one", "1\\. one"), ("1920) two", "1920\\) two"), ("1.5 m", "1.5 m"), ("> said", "\\> said"), (">said", "\\>said"),
            ("---", "\\---"), ("===", "\\==="), ("- - -", "\\- - -"), ("a - b", "a - b"),
        ] {
            XCTAssertEqual(PageMarkdown.started(line), plain, line)
            XCTAssertEqual(start.call(withArguments: [line]).toString(), plain, line)
        }
    }

    /// A private tab's words are marked for the clipboard's keepers to pass
    /// over, as a capture from one is.
    func testAPrivatePagesWordsArePassing() {
        let board = NSPasteboard(name: NSPasteboard.Name("PageMarkdownTests-\(getpid())"))
        defer { board.releaseGlobally() }
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        PageMarkdown.put("words", passing: true, on: board)
        XCTAssertEqual(board.string(forType: .string), "words")
        XCTAssertTrue(board.types?.contains(transient) == true)
        PageMarkdown.put("others", passing: false, on: board)
        XCTAssertEqual(board.string(forType: .string), "others")
        XCTAssertFalse(board.types?.contains(transient) == true)
    }

    /// Asleep, in the column's order, and none of them woken for it.
    func testSleepingTabsGiveTheirTitleAndLink() async throws {
        let browser = makeBrowser(), tabs = browser.shownTabs
        browser.select(tabs[0])
        for at in [2, 1, 0] { browser.extendTabSelection(to: tabs[at], modifiers: .command) }
        XCTAssertEqual(browser.pickedTabs.map(\.title), ["two", "three"])
        let board = NSPasteboard(name: NSPasteboard.Name("PageMarkdownTests-picked-\(getpid())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        // The menu bar's and its key take the picked ones too, as ⇧⌘C does.
        browser.copyPageMarkdown(to: board)
        for _ in 0..<250 where board.string(forType: .string) == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(board.string(forType: .string), "# two\nhttps://two.example/\n\n---\n\n# three\nhttps://three.example/\n")
        XCTAssertEqual(browser.announcement, "2 titles and links copied")
        XCTAssertTrue(tabs[1].asleep && tabs[2].asleep)
    }

    func testAPDFGivesItsWords() throws {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.string = "High water\n# at noon"
        let (text, cut) = try XCTUnwrap(PageMarkdown.text(ofPDF: view.dataWithPDF(inside: view.bounds), most: 1000))
        XCTAssertEqual(text, "High water\n\\# at noon")
        XCTAssertFalse(cut)
        XCTAssertNil(PageMarkdown.text(ofPDF: Data("not a pdf".utf8), most: 1000))
    }

    func testTheAddressFieldOffersItWithAPageInFront() {
        let browser = makeBrowser()
        browser.select(browser.shownTabs[0])
        XCTAssertTrue(AddressCommand.listed("copy page", in: browser).contains(.menu("tabs.copyPage")))
        browser.newTab()
        XCTAssertFalse(AddressCommand.listed("copy page", in: browser).contains(.menu("tabs.copyPage")))
        XCTAssertNil(Command.named("tabs.copyPage")?.defaultKey)
    }

    private func makeBrowser() -> Browser {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        // One session serves every suite in the process (see TabSelectionTests).
        browser.closeAll()
        let prefs = browser.prefs
        let saved = (prefs.usesTabGroups, prefs.splitView)
        addTeardownBlock { @MainActor in
            browser.closeAll()
            prefs.usesTabGroups = saved.0
            prefs.splitView = saved.1
        }
        prefs.usesTabGroups = false
        prefs.splitView = false
        for word in ["one", "two", "three"] {
            if browser.tabs.last?.isBlank != true { browser.newTab() }
            browser.tabs.last?.restore(url: URL(string: "https://\(word).example/")!, title: word)
        }
        return browser
    }
}
