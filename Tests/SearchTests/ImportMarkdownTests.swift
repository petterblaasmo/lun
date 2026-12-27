import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import Search

/// A Markdown list of links brought in (ImportMarkdown.swift): Arc's own
/// "Arc Data Export.md" as spaces or bookmarks, any other as bookmarks. The
/// files are made up, laid out as Arc lays its own out.
@MainActor
final class ImportMarkdownTests: XCTestCase {
    private var restores: [() -> Void] = []
    private var folders: [URL] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for restore in restores { restore() }
        restores.removeAll()
        Disk.drain()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders.removeAll()
        try await super.tearDown()
    }

    /// Byte for byte the layout Arc writes: a blank line before every heading
    /// but the first, bare addresses, a folder's own pages before its folders,
    /// an empty folder's heading, a newline at the end.
    private let arcs = """
    # Work

    ## Favorites
    - https://mail.example.com/
    - https://calendar.example.com/
    - https://docs.example.com/start
    - https://news.example.org/story

    ## Projects
    - https://example.com/board
    - https://example.com/left

    ### Specs
    - https://example.com/spec

    #### Drafts
    - https://example.com/draft

    ## Empty

    # Home

    ## Favorites
    - https://mail.example.com/
    - https://calendar.example.com/
    - https://shop.example.org/

    ## Recipes
    - https://example.org/soup

    """

    // MARK: - Arc's layout

    func testArcsOwnExportReadsAsItsSpaces() throws {
        let spaces = MarkdownFile.spaces(try MarkdownFile.parse(arcs))
        XCTAssertEqual(spaces.map(\.name), ["Work", "Home"])
        XCTAssertEqual(spaces.map(\.profile), ["Default", "Default"])
        // What both start with are the favourites; the rest is pinned.
        let shared = ["https://mail.example.com/", "https://calendar.example.com/"]
        XCTAssertEqual(spaces.map { $0.favorites?.map(\.url.absoluteString) }, [shared, shared])
        XCTAssertEqual(lines(spaces[0].pinned), [
            "docs.example.com", "news.example.org",
            "Projects/", "  example.com", "  example.com", "  Specs/", "    example.com", "    Drafts/", "      example.com",
        ], "no title in the file: the host, as the other imports name one")
        XCTAssertEqual(lines(spaces[1].pinned), ["shop.example.org", "Recipes/", "  example.org"])
        XCTAssertTrue(spaces.allSatisfy(\.open.isEmpty))
    }

    func testTheSameFileReadsAsBookmarksToo() throws {
        let marks = MarkdownFile.bookmarks(try MarkdownFile.parse(arcs))
        XCTAssertEqual(lines(marks), [
            "Work/",
            "  Favorites/", "    mail.example.com", "    calendar.example.com", "    docs.example.com/start", "    news.example.org/story",
            "  Projects/", "    example.com/board", "    example.com/left",
            "    Specs/", "      example.com/spec", "      Drafts/", "        example.com/draft",
            "Home/",
            "  Favorites/", "    mail.example.com", "    calendar.example.com", "    shop.example.org",
            "  Recipes/", "    example.org/soup",
        ], "a folder with nothing in it isn't made")
    }

    /// Two profiles in Arc, each with favourites of its own: known by the
    /// spaces that start alike, wherever they are in the file, and not a row
    /// in each of them.
    func testEachProfilesFavouritesAreItsOwn() throws {
        func space(_ name: String, _ pages: String...) -> String {
            "# \(name)\n\n## Favorites\n" + pages.map { "- https://\($0).example/\n" }.joined() + "\n"
        }
        let file = space("Work", "mail", "board", "plan") + space("Home", "music", "photos", "recipes")
            + space("Studio", "mail", "board", "prints") + space("Garden", "music", "photos") + space("Alone", "diary", "board")
        let spaces = MarkdownFile.spaces(try MarkdownFile.parse(file))
        XCTAssertEqual(spaces.map { $0.favorites?.compactMap { $0.url.host() } }, [
            ["mail.example", "board.example"], ["music.example", "photos.example"],
            ["mail.example", "board.example"], ["music.example", "photos.example"], [],
        ])
        XCTAssertEqual(spaces.map { lines($0.pinned) },
                       [["plan.example"], ["recipes.example"], ["prints.example"], [], ["diary.example", "board.example"]])
    }

    /// Without a second space, or with lists that start differently, nothing
    /// says which are favourites: they are pinned pages, and none is lost.
    func testFavouritesAreOnlyWhatSpacesStartWithTogether() throws {
        let differ = "# A\n\n## Favorites\n- https://a.example/\n- https://both.example/\n\n# B\n\n## Favorites\n- https://b.example/\n- https://both.example/\n"
        let two = MarkdownFile.spaces(try MarkdownFile.parse(differ))
        XCTAssertEqual(two.map { $0.favorites?.count }, [0, 0])
        XCTAssertEqual(two.map { lines($0.pinned) }, [["a.example", "both.example"], ["b.example", "both.example"]])

        let one = MarkdownFile.spaces(try MarkdownFile.parse("# Only\n\n## Favorites\n- https://a.example/\n"))
        XCTAssertEqual(one.map { $0.favorites?.count }, [0])
        XCTAssertEqual(one.map { lines($0.pinned) }, [["a.example"]])

        // A space with none: nothing is in every space.
        let bare = MarkdownFile.spaces(try MarkdownFile.parse("# A\n\n## Favorites\n- https://a.example/\n\n# B\n\n## Favorites\n"))
        XCTAssertEqual(bare.map(\.name), ["A", "B"])
        XCTAssertEqual(lines(bare[0].pinned), ["a.example"])
    }

    func testPagesPastFiftyAreOpenTabsNotPins() throws {
        let shared = ["https://mail.example.com/", "https://calendar.example.com/"]
        let many = (0..<70).map { "https://page\($0).example/" }
        func space(_ name: String, _ pages: [String]) -> String { "# \(name)\n\n## Favorites\n" + pages.map { "- \($0)\n" }.joined() + "\n" }
        let spaces = MarkdownFile.spaces(try MarkdownFile.parse(space("Many", shared + many) + space("Few", shared + ["https://few.example/"])))
        XCTAssertEqual(spaces[0].favorites?.count, 2)
        XCTAssertEqual(Arc.count(spaces[0].pinned), 50)
        XCTAssertEqual(spaces[0].open.map(\.item.url.absoluteString), Array(many.dropFirst(50)))
        XCTAssertTrue(spaces[0].open.allSatisfy { $0.group == nil })
        XCTAssertEqual(lines(spaces[1].pinned), ["few.example"])
    }

    /// Arc writes a # for every folder down, past the six Markdown knows.
    func testFoldersPastSixDeepAreStillFolders() throws {
        let deep = (2...9).map { "\(String(repeating: "#", count: $0)) Down \($0)\n- https://example.com/\($0)\n" }.joined(separator: "\n")
        let spaces = MarkdownFile.spaces(try MarkdownFile.parse("# Deep\n\n## Favorites\n\n" + deep))
        XCTAssertEqual(lines(spaces[0].pinned).last, String(repeating: "  ", count: 8) + "example.com")
        XCTAssertEqual(lines(spaces[0].pinned).filter { $0.hasSuffix("/") }.count, 8)
    }

    func testAnythingElseIsNoSpaces() throws {
        for text in [
            "- https://example.com/\n\n# Work\n\n## Favorites\n- https://a.example/\n",
            "# Work\n- https://example.com/\n\n## Favorites\n- https://a.example/\n",
            "# Work\n\n## Favorites\n- https://a.example/\n\n# Home\n\n## Reading\n- https://b.example/\n",
            "## Favorites\n- https://a.example/\n",
            "# Work\n\n## Favorites\n",
        ] {
            XCTAssertEqual(MarkdownFile.spaces(try MarkdownFile.parse(text)), [], text)
        }
        let unnamed = MarkdownFile.spaces(try MarkdownFile.parse("#\n\n## Favorites\n- https://a.example/\n"))
        XCTAssertEqual(unnamed.map(\.name), ["Space 1"])
    }

    // MARK: - any list

    func testHeadingsAreFoldersByTheirLevel() throws {
        let marks = MarkdownFile.bookmarks(try MarkdownFile.parse("""
        - [Loose](https://loose.example/)

        # Reading
        [First](https://first.example/)
        #### Far down
        - [Deep](https://deep.example/)
        ## Papers ##
        - [Paper](https://paper.example/)
        # Nothing here
        Only words.
        # Tools
        1. [Tool](https://tool.example/)
        """))
        XCTAssertEqual(lines(marks), [
            "Loose",
            "Reading/", "  First", "  Far down/", "    Deep", "  Papers/", "    Paper",
            "Tools/", "  Tool",
        ])
    }

    func testALinkIsReadHoweverItIsWritten() {
        let cases: [(String, String?, String)] = [
            ("https://example.com/a", nil, "https://example.com/a"),
            ("<https://example.com/a>", nil, "https://example.com/a"),
            ("[Title](https://example.com/a)", "Title", "https://example.com/a"),
            ("[Title](<https://example.com/a> \"tip\") - and why", "Title", "https://example.com/a"),
            ("[**Bold** `code`](https://example.com/a)", "Bold code", "https://example.com/a"),
            ("[Swift](https://example.com/Swift_(language))", "Swift", "https://example.com/Swift_(language)"),
            ("[https://example.com/a](https://example.com/a)", nil, "https://example.com/a"),
            ("[](https://example.com/a)", nil, "https://example.com/a"),
            ("[![Badge](https://pictures.example/b.svg)](https://example.com/a)", "Badge", "https://example.com/a"),
            ("Title: https://example.com/a", "Title", "https://example.com/a"),
            ("https://example.com/a - Title", "Title", "https://example.com/a"),
            ("https://example.com/a | Title", "Title", "https://example.com/a"),
            ("[Title] (https://example.com/a)", "Title", "https://example.com/a"),
            ("https://example.com/a (Title)", "Title", "https://example.com/a"),
            ("[Title]: https://example.com/a", "Title", "https://example.com/a"),
            ("[1]: https://example.com/a", nil, "https://example.com/a"),
            // Alone on its line, an address is all of it.
            ("https://example.com/et_al.", nil, "https://example.com/et_al."),
            ("https://example.com/_a_?b=*c*", nil, "https://example.com/_a_?b=*c*"),
            // The %40 stays one, whatever else had to be escaped.
            ("[Title](https://example.com/a%40b|c)", "Title", "https://example.com/a%40b%7Cc"),
            ("https://example.com/a%40b|c", nil, "https://example.com/a%40b%7Cc"),
            ("[Title](https://ada:secret@example.com/a)", "Title", "https://example.com/a"),
            ("https://ada:secret@example.com/a", nil, "https://example.com/a"),
        ]
        for (line, title, address) in cases {
            let links = MarkdownFile.links(on: line).links
            XCTAssertEqual(links.map(\.url.absoluteString), [address], line)
            XCTAssertEqual(links.first?.title, title, line)
        }
        for line in ["[Title](#part)", "[Title](/page)", "[Title](javascript:alert(1))", "ada@post.example", "ftp://example.com/",
                     "https://", "![Picture](https://pictures.example/a.png)", "Only words"] {
            XCTAssertEqual(MarkdownFile.links(on: line).links, [], line)
        }
        let two = MarkdownFile.links(on: "[One](https://one.example/), https://two.example/").links
        XCTAssertEqual(two.map(\.title), ["One", nil])
    }

    func testAListIsReadHoweverItIsLaidOut() throws {
        let marks = ["Work/", "  mail.example.com", "  News/", "    news.example.org"]
        for (name, text) in [
            ("dashes", "# Work\n\n- https://mail.example.com/\n\n## News\n\n- https://news.example.org/\n"),
            ("no blank lines, stars and pluses", "# Work\n* https://mail.example.com/\n## News\n+ https://news.example.org/"),
            ("numbers", "# Work\n1. https://mail.example.com/\n## News\n12) https://news.example.org/"),
            ("boxes", "# Work\n- [ ] https://mail.example.com/\n## News\n- [x] https://news.example.org/"),
            ("no marks", "# Work\nhttps://mail.example.com/\n## News\nhttps://news.example.org/"),
            ("nested", "# Work\n- Post\n    - https://mail.example.com/\n## News\n\t- https://news.example.org/"),
            ("Windows", "# Work\r\n\r\n- https://mail.example.com/\r\n\r\n## News\r\n- https://news.example.org/\r\n"),
            ("underlined", "Work\n====\n- https://mail.example.com/\n\nNews\n----\n- https://news.example.org/\n"),
            ("a rule", "---\n# Work\nhttps://mail.example.com/\n---\n## News\n- https://news.example.org/\n\n---\n"),
            ("facts first", "---\ntitle: Links\nsource: https://not.example/\n---\n# Work\n- https://mail.example.com/\n## News\n- https://news.example.org/"),
            ("facts in pluses", "+++\ntitle = \"Links\"\n+++\n# Work\n- https://mail.example.com/\n## News\n- https://news.example.org/"),
            ("code", "# Work\n- https://mail.example.com/\n```sh\n# Not a heading\ncurl https://not.example/\n```\n## News\n- https://news.example.org/\n~~~~\nhttps://not.example/\n~~~\n~~~~\n"),
            ("quoted", "> # Work\n> - https://mail.example.com/\n>\n> ## News\n> - https://news.example.org/"),
            ("a tag", "# Work\n#later\n- https://mail.example.com/\n## News\n- https://news.example.org/"),
        ] {
            XCTAssertEqual(lines(MarkdownFile.bookmarks(try MarkdownFile.parse(text))), marks, name)
        }
    }

    func testTheTextIsReadInWhateverItWasSavedAs() throws {
        let text = "# Lesestoff på nett\n- https://example.com/\n"
        for data in [Data(text.utf8), Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), try XCTUnwrap(text.data(using: .utf16)),
                     try XCTUnwrap(text.data(using: .isoLatin1))] {
            let read = try MarkdownFile.parse(try XCTUnwrap(MarkdownFile.text(data)))
            XCTAssertEqual(read.sections.map(\.title), ["Lesestoff på nett"])
        }
        XCTAssertNil(MarkdownFile.text(Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13])))
    }

    // MARK: - files, folders and limits

    /// A folder is as likely to hold READMEs: only a browser's export is
    /// taken from one, by its layout or its name.
    func testAFolderGivesOnlyABrowsersExport() throws {
        let folder = try folder()
        let readme = "# Atlas\n\nBuilt with [Swift](https://swift.example/).\n\n## Favorites of ours\n- https://ours.example/\n"
        try readme.write(to: folder.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        XCTAssertTrue(try ImportFile.read(folder).isEmpty)

        try arcs.write(to: folder.appendingPathComponent("moved here.md"), atomically: true, encoding: .utf8)
        let found = try ImportFile.read(folder)
        XCTAssertEqual(found.spaces.map(\.name), ["Work", "Home"])
        XCTAssertEqual(found.spacesAsBookmarks.map(\.title), ["Work", "Home"])
        XCTAssertTrue(found.bookmarks.isEmpty)

        // Dia's, whatever it is laid out as, by the name Dia gives it.
        try "- [Dia's](https://dia.example/)\n".write(to: folder.appendingPathComponent("Dia Data Export.markdown"), atomically: true, encoding: .utf8)
        XCTAssertEqual(try ImportFile.read(folder).bookmarks.map(\.title), ["Dia's"])

        // Picked by itself, the README is a list of links like any other.
        XCTAssertEqual(lines(try ImportFile.read(folder.appendingPathComponent("README.md")).bookmarks),
                       ["Atlas/", "  Swift", "  Favorites of ours/", "    ours.example"])

        let archive = folder.appendingPathComponent("export.zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", folder.appendingPathComponent("moved here.md").path, archive.path]
        try ditto.run()
        ditto.waitUntilExit()
        XCTAssertEqual(try ImportFile.read(archive).spaces.map(\.name), ["Work", "Home"])
    }

    func testNoMoreIsReadThanAnyListHolds() throws {
        let long = (0..<(MarkdownFile.mostLinks + 25)).map { "- https://example.com/\($0)" }.joined(separator: "\n")
        XCTAssertEqual(try MarkdownFile.parse(long).count, MarkdownFile.mostLinks)
        let spaces = MarkdownFile.spaces(try MarkdownFile.parse("# Work\n\n## Favorites\n" + long))
        XCTAssertEqual(Arc.count(spaces[0].pinned) + spaces[0].open.count, MarkdownFile.mostPages)

        let deep = (1...200).map { String(repeating: "#", count: $0) + " \($0)\n- https://example.com/\($0)" }.joined(separator: "\n")
        var depth = 0
        var level = try MarkdownFile.parse(deep).sections
        XCTAssertEqual(try MarkdownFile.parse(deep).count, 200, "a folder too deep is a neighbour of the deepest, its page kept")
        while !level.isEmpty { depth += 1; level = level.flatMap(\.sections) }
        XCTAssertEqual(depth, MarkdownFile.deepest)

        let endless = String(repeating: ">", count: 2_000_000) + "\n" + String(repeating: "https://a.example/ ", count: 200_000) + "\n- https://example.com/"
        XCTAssertEqual(try MarkdownFile.parse(endless).links.map(\.url.absoluteString), ["https://example.com/"])

        let big = try folder().appendingPathComponent("big.md")
        XCTAssertTrue(FileManager.default.createFile(atPath: big.path, contents: nil))
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(MarkdownFile.limit + 1))
        try handle.close()
        XCTAssertThrowsError(try ImportFile.read(big))
    }

    func testItIsCancelledWhileItReads() throws {
        let control = ImportFile.Control()
        let long = (0..<5000).map { "- [\($0)](https://example.com/\($0))" }.joined(separator: "\n")
        var seen = 0
        XCTAssertThrowsError(try MarkdownFile.parse(long, control: control) { _, completed, _ in
            seen = completed
            if completed > 1000 { control.cancel() }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertLessThan(seen, 1200)
    }

    // MARK: - into the window

    func testItComesInAsSpacesOnceAndOnlyOnce() async throws {
        let browser = window()
        browser.prefs.usesSpaces = false
        browser.prefs.listsPins = true
        browser.prefs.pinFolders = true
        let file = try file("Arc Data Export.md", arcs)

        let took = await browser.takeFile(file, as: .spaces)
        XCTAssertTrue(took.said.hasPrefix("2 new spaces, "), took.said)
        XCTAssertEqual(took.bookmarks, 0)
        XCTAssertTrue(browser.prefs.usesSpaces)
        XCTAssertNil(browser.fileImport)
        let work = try XCTUnwrap(browser.spaces.first { $0.name == "Work" })
        let home = try XCTUnwrap(browser.spaces.first { $0.name == "Home" })
        let rows = Pins.defs(work.id).filter { $0.listed == true }
        XCTAssertEqual(Set(rows.map(\.home)), [
            "https://docs.example.com/start", "https://news.example.org/story", "https://example.com/board", "https://example.com/left",
            "https://example.com/spec", "https://example.com/draft",
        ])
        let folders = PinFolders.folders(work.id)
        XCTAssertEqual(Set(folders.map(\.name)), ["Projects", "Specs", "Drafts"])
        let specs = try XCTUnwrap(folders.first { $0.name == "Specs" })
        XCTAssertEqual(folders.first { $0.id == specs.parent }?.name, "Projects")
        XCTAssertEqual(rows.first { $0.home == "https://example.com/spec" }?.folder, specs.id)
        // The favourites: each space's squares, or shared by both.
        let squares = Pins.defs(home.id).filter { $0.listed != true } + Pins.shared(browser.profileID)
        XCTAssertEqual(Set(squares.map(\.home)), ["https://mail.example.com/", "https://calendar.example.com/"])

        let pins = [work.id, home.id].map { Pins.defs($0).count }
        let again = await browser.takeFile(file, as: .spaces)
        XCTAssertEqual(again.said, "Those spaces were all here already")
        XCTAssertEqual([work.id, home.id].map { Pins.defs($0).count }, pins)
        XCTAssertEqual(browser.spaces.filter { ["Work", "Home"].contains($0.name) }.count, 2)
    }

    /// Fifty pins, fifty open tabs, and the rest where nothing is lost.
    func testTheOldestOfVeryManyGoToTheArchive() async throws {
        let browser = window()
        browser.prefs.usesSpaces = true
        browser.prefs.listsPins = true
        browser.prefs.keepsHistory = true
        browser.archive.clear()
        defer { browser.archive.clear() }
        let pages = (0..<120).map { "- https://page\($0).example/\n" }.joined()
        let took = await browser.takeFile(try file("Arc Data Export.md", "# Reading\n\n## Favorites\n" + pages), as: .spaces)
        XCTAssertEqual(took.said, "1 new space, 50 pins, 50 tabs, 20 older in Archived Tabs")
        XCTAssertEqual(browser.archive.tabs.count, 20)
    }

    func testItComesInAsBookmarksOrNotAtAll() async throws {
        let browser = window()
        let spaces = browser.spaces.map(\.name)
        let before = browser.bookmarks.count
        let file = try file("Arc Data Export.md", arcs)

        let none = await browser.takeFile(file, as: .nothing)
        XCTAssertTrue(none.cancelled)
        XCTAssertEqual(none.said, "Import cancelled; nothing was changed")
        XCTAssertEqual(browser.bookmarks.count, before)
        XCTAssertNil(browser.fileImport)

        let took = await browser.takeFile(file, as: .bookmarks)
        XCTAssertEqual(took.said, "12 bookmarks")
        XCTAssertEqual(browser.bookmarks.count, before + 12)
        XCTAssertEqual(browser.spaces.map(\.name), spaces, "no space is made")
        let again = await browser.takeFile(file, as: .bookmarks)
        XCTAssertEqual(again.bookmarks, 0)
        XCTAssertEqual(again.already, 12)
    }

    func testAFileWithNothingInItSaysSo() async throws {
        let browser = window()
        let words = await browser.takeFile(try file("Notes.md", "# Notes\n\nNo links, only words.\n"))
        XCTAssertEqual(words.said, "No links in that file")
        let empty = await browser.takeFile(try file("Empty.md", ""))
        XCTAssertEqual(empty.said, "No links in that file")
        let picture = try folder().appendingPathComponent("Picture.md")
        try Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 13]).write(to: picture)
        let unreadable = await browser.takeFile(picture)
        XCTAssertEqual(unreadable.said, "That file couldn't be read")
    }

    /// The panel lets both endings through.
    func testThePanelTakesBothEndings() throws {
        for ending in MarkdownFile.endings {
            let type = try XCTUnwrap(UTType(filenameExtension: ending))
            XCTAssertTrue(MarkdownFile.types.contains(type), ending)
        }
    }

    func testTheQuestionSaysWhatIsThere() throws {
        let question = MarkdownFile.question(MarkdownFile.spaces(try MarkdownFile.parse(arcs)))
        XCTAssertEqual(question.title, "Bring in 2 spaces?")
        XCTAssertEqual(question.detail, "Work and Home: 10 pages, in their folders.")
        XCTAssertEqual(question.choice?.options.count, 2)
        XCTAssertEqual(question.choice?.picked, 0, "Return brings them in as spaces")

        let one = MarkdownFile.question(MarkdownFile.spaces(try MarkdownFile.parse("# Work\n\n## Favorites\n- https://a.example/\n")))
        XCTAssertEqual(one.title, "Bring in 1 space?")
        XCTAssertEqual(one.detail, "Work: 1 page.")

        let many = (1...6).map { "# Space \($0)\n\n## Favorites\n- https://a\($0).example/\n" }.joined(separator: "\n")
        XCTAssertEqual(MarkdownFile.question(MarkdownFile.spaces(try MarkdownFile.parse(many))).detail,
                       "Space 1, Space 2, Space 3 and 3 more: 6 pages.")
    }

    // MARK: - helpers

    private func window() -> Browser {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let home = browser.homeSpaceID, spaces = browser.spaces, marks = Set(browser.bookmarks.roots.flatMap(ids))
        restores.append { [self] in
            _ = browser.bookmarks.withdraw(browser.bookmarks.roots.flatMap(ids).filter { !marks.contains($0) })
            // The spaces that came took the untouched home's place: put
            // back, or every later test finds the profile's home moved.
            Profiles.shared.rehome(browser.profileID, to: home)
            for space in Spaces.read(profile: browser.profileID) where !spaces.contains(where: { $0.id == space.id }) {
                PinFolders.forget(space.id)
                Pins.forget(space.id)
                Session.erase(space: space.id)
            }
            browser.spaces = spaces
            Spaces.write(spaces, profile: browser.profileID)
            browser.closeAll()
        }
        return browser
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lun-markdown-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let file = try folder().appendingPathComponent(name)
        try text.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private func ids(_ node: Bookmark) -> [Bookmark.ID] { [node.id] + (node.children ?? []).flatMap(ids) }

    /// A tree as it would be drawn, a folder's name ending in a slash.
    private func lines(_ nodes: [Bookmark], depth: Int = 0) -> [String] {
        nodes.flatMap { node in
            [String(repeating: "  ", count: depth) + node.title + (node.isFolder ? "/" : "")] + lines(node.children ?? [], depth: depth + 1)
        }
    }

    private func lines(_ nodes: [ArcSidebar.Node], depth: Int = 0) -> [String] {
        let indent = String(repeating: "  ", count: depth)
        return nodes.flatMap { node -> [String] in
            switch node {
            case .item(let item): [indent + item.title]
            case .folder(let folder): [indent + folder.title + "/"] + lines(folder.items, depth: depth + 1)
            }
        }
    }
}
