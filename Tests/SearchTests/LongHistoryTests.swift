import Foundation
import XCTest
@testable import Search

/// A year of the pages visited, kept beside the 2,000 places of history.json:
/// nothing lost past the two thousandth, nothing lost when Lun dies half way
/// or an older Lun runs in between, and nothing left behind by a clear.
///
/// Also run on their own, without the app, by Tests/HistoryRegression/year.sh.
@MainActor
final class LongHistoryTests: XCTestCase {
    private let files = FileManager.default
    /// A history of its own for each test, by its files' names.
    private var stem = ""
    private var small: URL { Store.file(stem + ".json") }

    override class func setUp() {
        super.setUp()
        TestWorld.enter()
    }

    override func setUp() async throws {
        try await super.setUp()
        stem = "history-long-\(UUID().uuidString)"
        try files.createDirectory(at: Store.folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        Disk.drain()
        for file in left(stem) { try? files.removeItem(at: file) }
        try await super.tearDown()
    }

    // MARK: - what the tests are made with

    private func history() -> History { History(file: stem + ".json") }
    private func page(_ i: Int) -> URL { URL(string: "https://site\(i % 700).example/reading/\(i)")! }
    private func address(_ text: String) -> URL { URL(string: text)! }
    private func ago(_ days: Double) -> Date { Date().addingTimeInterval(-days * 86_400) }

    /// history.json as 0.6.14 writes it.
    private struct Written: Codable {
        var url: String, key: String, title: String, count: Int, last: Date
        init(_ url: String, _ title: String, count: Int = 1, last: Date) {
            (self.url, key, self.title, self.count, self.last) = (url, url, title, count, last)
        }
    }

    private func write(_ pages: [Written]) throws {
        try JSONEncoder().encode(pages).write(to: small)
    }

    /// Every file there is of a history, its copies among them.
    private func left(_ stem: String) -> [URL] {
        let all = files.enumerator(at: Store.folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter { $0.lastPathComponent.contains(stem) }
    }

    private func holding(_ word: String) throws -> [String] {
        try left(stem).filter { try Data(contentsOf: $0).range(of: Data(word.utf8)) != nil }.map(\.lastPathComponent)
    }

    /// Everything a history lists, a stretch at a time as the page asks.
    private func every(_ history: History, _ query: HistoryQuery = HistoryQuery()) async -> [History.Trace] {
        var all: [History.Trace] = []
        while true {
            let next = await history.page(query, after: all.last, limit: 700)
            all += next.traces
            if !next.more { return all }
        }
    }

    // MARK: - nothing lost

    func testPagesPastTheTwoThousandthAreStillThere() async throws {
        let first = history()
        for i in 0..<5_000 { first.record(page(i), title: "Reading \(i)", at: ago(200).addingTimeInterval(Double(i) * 60)) }
        first.flush()

        let again = history()
        let all = await every(again)
        XCTAssertEqual(all.count, 5_000, "every page, not the best 2,000")
        XCTAssertEqual(Set(all.map(\.key)).count, all.count, "each once")
        XCTAssertEqual(all.first?.title, "Reading 4999", "newest first")
        XCTAssertEqual(all.last?.title, "Reading 0")
        let found = await again.page(HistoryQuery("reading/17 site17"))
        XCTAssertTrue(found.traces.contains { $0.url == page(17) }, "found by its words")
        again.retire()
    }

    func testAnImportPastTheThreeThousandthIsStillThere() async throws {
        let history = history()
        for i in 0..<3_500 { history.take(page(i), title: "Brought \(i)", count: 2, last: ago(1 + Double(i) * 0.05)) }
        history.settle()
        let all = await every(history)
        XCTAssertEqual(all.count, 3_500)
        history.retire()
    }

    /// What 0.6.14 left is there whole at the first launch, and its file is
    /// left for it to go back to.
    func testTheFileOf0614ComesAlong() async throws {
        let pages = (0..<2_000).map { Written(page($0).absoluteString, "Old \($0)", count: 3, last: ago(Double($0) / 20)) }
        try write(pages)
        let before = try Data(contentsOf: small)

        let history = history()
        let all = await every(history)
        XCTAssertEqual(all.count, 2_000)
        XCTAssertEqual(all.first { $0.url == page(5) }?.count, 3)
        history.flush()
        XCTAssertEqual(try Data(contentsOf: small), before, "nothing visited: the file is as it was")

        // Past the 2,000 now, and the first ones are still there.
        for i in 2_000..<4_500 { history.record(page(i), title: "New \(i)") }
        history.flush()
        let again = self.history()
        let later = await every(again)
        XCTAssertEqual(later.count, 4_500)
        again.retire()
    }

    /// Gone back to 0.6.14 for a while, which knows only its own file.
    func testWhatWasVisitedIn0614InBetweenIsTakenIn() async throws {
        let first = history()
        for i in 0..<3_000 { first.record(page(i), title: "Reading \(i)", at: ago(100).addingTimeInterval(Double(i))) }
        first.flush()

        var kept = try JSONDecoder().decode([Written].self, from: Data(contentsOf: small))
        let one = try XCTUnwrap(kept.firstIndex { $0.url == page(2_990).absoluteString })
        kept[one].count = 9
        kept[one].last = ago(1)
        kept.append(Written("https://while.example/away", "While away", count: 2, last: ago(0.5)))
        try write(kept)

        let again = history()
        let all = await every(again)
        XCTAssertEqual(all.count, 3_001, "what was there, and the one page more")
        XCTAssertEqual(all.first?.title, "While away")
        let seen = try XCTUnwrap(all.first { $0.url == page(2_990) })
        XCTAssertEqual(seen.count, 9)
        XCTAssertEqual(seen.last.timeIntervalSince1970, ago(1).timeIntervalSince1970, accuracy: 5)
        again.retire()
    }

    func testTwoHistoriesKeepApart() async throws {
        let one = history(), other = History(file: stem + "-other.json")
        for i in 0..<2_600 { one.record(page(i), title: "Mine \(i)", at: ago(10).addingTimeInterval(Double(i))) }
        other.record(address("https://work.example/plan"), title: "Theirs")
        let mine = await every(one), theirs = await every(other)
        XCTAssertEqual(mine.count, 2_600)
        XCTAssertEqual(theirs.map(\.title), ["Theirs"])
        other.forget()
        let after = await every(one)
        XCTAssertEqual(after.count, 2_600, "clearing one leaves the other")
        one.retire()
        other.retire()
    }

    // MARK: - nothing left behind

    func testAClearReachesEveryFile() async throws {
        try write([Written("https://secret.example/oldsecret", "Oldsecret", last: ago(3))])
        let history = history()
        for i in 0..<2_600 { history.record(page(i), title: "Secretword \(i)", at: ago(2).addingTimeInterval(Double(i))) }
        history.flush()
        history.forget()
        let after = await every(history)
        XCTAssertEqual(after.count, 0)
        history.flush()
        for word in ["Secretword", "Oldsecret", "oldsecret", "site17.example", "reading/"] {
            XCTAssertEqual(try holding(word), [], "\(word) is still in a file")
        }
        history.record(address("https://after.example/"), title: "After")
        history.flush()
        let again = self.history()
        let left = await every(again)
        XCTAssertEqual(left.map(\.title), ["After"])
        again.retire()
    }
}
