import XCTest
@testable import Search

/// New Bookmark… (#848): a bookmark for an address you aren't on, filed in
/// the folder picked, read as the address field reads what is typed.
@MainActor
final class NewBookmarkTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func fresh() -> Bookmarks {
        Bookmarks(file: "bookmarks-new-\(UUID().uuidString).json")
    }

    func testFiledInTheFolderPickedAndRemembered() {
        let bookmarks = fresh()
        defer { bookmarks.lastFolder = nil; bookmarks.retire() }
        let reading = bookmarks.insert(.folder("Reading", []), into: nil)
        guard case .added(let made) = bookmarks.addTyped(name: "Proxy", address: "example.com/login", into: reading.id) else {
            return XCTFail("a typed address is added")
        }
        XCTAssertEqual(made.title, "Proxy")
        XCTAssertEqual(made.url, "https://example.com/login")
        XCTAssertEqual(bookmarks.parent(of: made.id), reading.id)
        // The next one, from ⇧⌘B or the menus, starts there too.
        XCTAssertEqual(bookmarks.lastFolder, reading.id)
        guard case .added(let top) = bookmarks.addTyped(name: "", address: "https://example.org", into: nil) else {
            return XCTFail("the top level takes one too")
        }
        XCTAssertNil(bookmarks.parent(of: top.id))
        XCTAssertNil(bookmarks.lastFolder)
        // Without a name: called after its address.
        XCTAssertEqual(top.title, "example.org")
    }

    func testWhatIsNotAnAddressIsRefused() {
        let bookmarks = fresh()
        defer { bookmarks.retire() }
        for typed in ["javascript:void(location.href='https://proxy.example/login?url='+encodeURIComponent(location.href))",
                      "javascript:alert(1)", "hello world", "todo"] {
            XCTAssertEqual(bookmarks.addTyped(name: "x", address: typed, into: nil), .notAnAddress, typed)
        }
        XCTAssertTrue(bookmarks.isEmpty)
    }

    func testAnAddressKeptAlreadyIsNotKeptTwice() {
        let bookmarks = fresh()
        defer { bookmarks.retire() }
        guard case .added(let first) = bookmarks.addTyped(name: "One", address: "https://example.com", into: nil) else {
            return XCTFail("added")
        }
        XCTAssertEqual(bookmarks.addTyped(name: "Two", address: "https://example.com", into: nil), .kept(first))
        XCTAssertEqual(bookmarks.count, 1)
    }

    func testAFolderGoneFilesAtTheTopLevel() {
        let bookmarks = fresh()
        defer { bookmarks.lastFolder = nil; bookmarks.retire() }
        let gone = bookmarks.insert(.folder("Gone", []), into: nil)
        bookmarks.remove(gone.id)
        guard case .added(let made) = bookmarks.addTyped(name: "A", address: "https://example.com", into: gone.id) else {
            return XCTFail("added")
        }
        XCTAssertNil(bookmarks.parent(of: made.id))
    }

    func testFolderChoicesTopLevelFirstAndSetIn() {
        let inner = Bookmark.folder("Inner", [])
        let outer = Bookmark.folder("Outer", [inner, .site("A", URL(string: "https://a.example")!)])
        let choices = Bookmarks.folderChoices([outer, .site("B", URL(string: "https://b.example")!)])
        XCTAssertEqual(choices.map(\.id), [nil, outer.id, inner.id])
        XCTAssertEqual(choices.map(\.title), ["Top Level", "\u{2003}Outer", "\u{2003}\u{2003}Inner"])
    }
}
