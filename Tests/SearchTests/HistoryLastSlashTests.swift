import Foundation
import XCTest
@testable import Search

/// An address with a slash at its end and the same one without are one page:
/// one line in History, one row in the address field, its visits together.
/// What opens is the address as visited.
@MainActor
final class HistoryLastSlashTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private struct Saved: Codable {
        var url: String
        var key: String
        var title: String
        var count: Int
        var last: Date
    }

    /// A history whose file held `saved`, read.
    private func made(_ saved: [Saved] = []) throws -> History {
        // A file of its own: a history asks whether there is one first.
        let name = "last-slash-\(UUID().uuidString).json", file = Store.file(name)
        try FileManager.default.createDirectory(at: Store.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(saved).write(to: file)
        let history = History(file: name)
        history.settleLoad()
        addTeardownBlock { @MainActor in
            history.retire()
            try? FileManager.default.removeItem(at: file)
        }
        return history
    }

    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

    private func pages(_ history: History) -> [History.Trace] {
        history.everything().filter { $0.url.path() != "/" && !$0.url.path().isEmpty }
    }

    func testBothSpellingsAreOnePage() throws {
        let history = try made()
        for _ in 0..<3 { history.record(try url("https://git.example/team/api"), title: "api") }
        for _ in 0..<2 { history.record(try url("https://git.example/team/api/"), title: "api") }

        XCTAssertEqual(pages(history).map(\.count), [5], "one line, its visits together")
        XCTAssertEqual(pages(history).first?.url.absoluteString, "https://git.example/team/api/", "it opens the address last visited")
        let rows = history.suggestions(for: "api").filter { $0.title == "api" }
        XCTAssertEqual(rows.map(\.url.absoluteString), ["https://git.example/team/api/"], "one row in the field")

        history.record(try url("https://git.example/team/api"), title: "api")
        XCTAssertEqual(pages(history).map(\.url.absoluteString), ["https://git.example/team/api"], "and without the slash once that was the last")
        history.forget(History.identity(for: try url("https://git.example/team/api/")))
        XCTAssertEqual(pages(history), [], "removed by either")
    }

    func testOnlyTheLastSlashIsLetGoOf() throws {
        func same(_ a: String, _ b: String) throws -> Bool { History.identity(for: try url(a)) == History.identity(for: try url(b)) }
        XCTAssertTrue(try same("https://a.example/docs/?tab=1", "https://a.example/docs?tab=1"), "ahead of a query too")
        XCTAssertTrue(try same("https://a.example/docs/#top", "https://a.example/docs"))
        XCTAssertTrue(try same("https://a.example", "https://a.example/"))
        XCTAssertEqual(History.identity(for: try url("https://A.example")), "https://a.example/", "the home page's own name is what it was")
        XCTAssertFalse(try same("https://a.example/docs/", "https://a.example/docs/?tab=1"))
        XCTAssertFalse(try same("https://a.example/docs/", "https://a.example/Docs"))
        XCTAssertFalse(try same("https://a.example/docs?next=/", "https://a.example/docs?next="), "a slash of the query's is the query's")
        XCTAssertFalse(try same("https://a.example/docs", "http://a.example/docs/"))
    }

    /// A file from before holds both: they are met as it is read, no visit
    /// lost, and once however often that file is read.
    func testAnOlderFileIsMergedAsItIsRead() throws {
        let now = Date()
        let older = [
            Saved(url: "https://git.example/team/api", key: "https://git.example/team/api", title: "Repo", count: 7, last: now.addingTimeInterval(-60)),
            Saved(url: "https://git.example/team/api/", key: "https://git.example/team/api/", title: "", count: 6, last: now),
            Saved(url: "https://git.example/", key: "https://git.example/", title: "", count: 13, last: now),
        ]
        for _ in 0..<2 {
            let history = try made(older)
            XCTAssertEqual(pages(history).map(\.count), [13])
            XCTAssertEqual(pages(history).first?.title, "Repo", "the title either had")
            XCTAssertEqual(pages(history).first?.url.absoluteString, "https://git.example/team/api/")
            XCTAssertEqual(try XCTUnwrap(pages(history).first).last.timeIntervalSince(now), 0, accuracy: 0.001)
            XCTAssertEqual(history.visits(to: ["git.example"]), ["git.example": 26], "the front door's own stay its own")
        }
    }

    /// The row says the address it opens, whichever way the import spelled it.
    func testAnImportKeepsTheAddressItMet() throws {
        let history = try made()
        history.record(try url("https://git.example/team/api"), title: "api")
        history.take(try url("https://git.example/team/api/"), title: "api", count: 4, last: Date(timeIntervalSinceNow: -60))
        XCTAssertEqual(pages(history).map(\.count), [4])
        XCTAssertEqual(pages(history).map(\.address), ["git.example/team/api"])
        XCTAssertEqual(pages(history).map(\.url.absoluteString), ["https://git.example/team/api"])
    }
}
