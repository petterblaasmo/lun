import Foundation
import XCTest
@testable import Search

/// File › Export › History…, the Export… beside Clear…, and their way back:
/// the history file written as Safari's export holds one, read again by the
/// same reader Bring Things Over uses (see HistoryExport.swift). Made-up
/// pages only.
@MainActor
final class HistoryExportTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// A History on a file of its own, emptied and removed with the test.
    private func fresh(_ file: String = "history-export-\(UUID().uuidString).json") -> History {
        History(file: file)
    }

    private func site(_ path: String = "") -> URL {
        URL(string: "https://example.com/" + path)!
    }

    private func page(_ entries: [[String: Any]], _ url: String) -> [String: Any]? {
        entries.first { $0["url"] as? String == url }
    }

    func testTheFileIsSafarisShapeWithOneEntryPerPage() async throws {
        let history = fresh()
        defer { history.retire() }
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        history.record(site(), title: "Example", at: first)
        // A deep page credits its front door too, as the field's completion
        // wants: both are pages you have been to.
        history.record(site("docs"), title: "Docs", at: first.addingTimeInterval(60))
        history.record(site("docs"), title: "Docs again", at: first.addingTimeInterval(120))

        let data = try await HistoryExport.data([history])
        let top = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(top.keys), ["metadata", "history"], "Safari's two keys, nothing else")
        let metadata = try XCTUnwrap(top["metadata"] as? [String: Any])
        XCTAssertEqual(metadata["data_type"] as? String, "history")
        XCTAssertEqual((metadata["version"] as? NSNumber)?.intValue, 1)
        let entries = try XCTUnwrap(top["history"] as? [[String: Any]])
        XCTAssertEqual(entries.count, 2, "the page, and its site's front door")
        for entry in entries {
            XCTAssertEqual(Set(entry.keys), ["url", "title", "visits_count", "time_usec"], "each entry as Safari's has it")
        }

        let docs = try XCTUnwrap(page(entries, "https://example.com/docs"))
        XCTAssertEqual(docs["title"] as? String, "Docs again", "the title last seen")
        XCTAssertEqual((docs["visits_count"] as? NSNumber)?.intValue, 2)
        XCTAssertEqual((docs["time_usec"] as? NSNumber)?.doubleValue,
                       (first.addingTimeInterval(120).timeIntervalSince1970 * 1_000_000).rounded(),
                       "microseconds since 1970, as Safari's file counts")

        let home = try XCTUnwrap(page(entries, "https://example.com/"))
        XCTAssertEqual(home["title"] as? String, "Example")
        XCTAssertEqual((home["visits_count"] as? NSNumber)?.intValue, 3, "twice recorded, once credited")
        let stamps = entries.compactMap { ($0["time_usec"] as? NSNumber)?.int64Value }
        XCTAssertEqual(stamps, stamps.sorted(by: >), "newest first")
    }

    func testWhatGoesOutComesBackIn() async throws {
        let history = fresh()
        defer { history.retire() }
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        history.record(URL(string: "https://round.example/")!, title: "Round & \"Trip\" <ok>", at: when)

        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("history-export-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try await HistoryExport.write([history], to: file)
        XCTAssertEqual(written, 1)

        let found = try ImportFile.read(file)
        let place = try XCTUnwrap(found.places.first)
        XCTAssertEqual(place.url, URL(string: "https://round.example/")!)
        XCTAssertEqual(place.title, "Round & \"Trip\" <ok>", "the title, quotes and all")
        XCTAssertEqual(place.count, 1)
        XCTAssertEqual(place.last.timeIntervalSince1970, when.timeIntervalSince1970, accuracy: 1.0 / 1_000_000)
    }

    func testAPageSeenInTwoHistoriesIsKeptOnceAtItsLatestAndMostVisits() async throws {
        let shared = fresh(), apart = fresh()
        defer { shared.retire(); apart.retire() }
        let early = Date(timeIntervalSince1970: 1_700_000_000)
        let late = early.addingTimeInterval(3_600)
        shared.record(site(), title: "First", at: early)
        shared.record(site(), title: "Second", at: early.addingTimeInterval(60))
        apart.record(site(), title: "Later", at: late)

        let entries = await HistoryExport.entries([shared, apart])
        XCTAssertEqual(entries.count, 1, "one line for the one page")
        XCTAssertEqual(entries[0].title, "Later", "the latest visit names it")
        XCTAssertEqual(entries[0].visitsCount, 2, "the larger count, not their sum")
        XCTAssertEqual(entries[0].timeUsec, HistoryExport.microseconds(late))
    }

    func testNothingKeptIsStillAFileBringThingsOverReads() async throws {
        let history = fresh()
        defer { history.retire() }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("history-export-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try await HistoryExport.write([history], to: file)
        XCTAssertEqual(written, 0)
        XCTAssertTrue(try ImportFile.read(file).places.isEmpty)
    }

    /// A space's history is read from its file off the main thread; asked
    /// for at once, as the first export after launch asks, it goes out whole.
    func testAHistoryStillBeingReadGoesOutWhole() async throws {
        let name = "history-export-\(UUID().uuidString).json"
        let written = fresh(name)
        written.record(site("kept"), title: "Kept", at: Date(timeIntervalSince1970: 1_700_000_000))
        written.flush()

        let reading = fresh(name)
        defer { reading.retire() }
        XCTAssertFalse(reading.loaded, "still being read when the export asks")
        let entries = await HistoryExport.entries([reading])
        XCTAssertEqual(entries.map(\.url), ["https://example.com/kept"], "the file's page, not an empty export")
    }

    /// Everything the History page can reach goes out, not the 2,000 places
    /// the address field knows.
    func testTheWholeYearGoesOut() async throws {
        let history = fresh()
        defer { history.retire() }
        let start = Date().addingTimeInterval(-90 * 86_400)
        for i in 0..<2_600 { history.record(site("page/\(i)"), title: "Page \(i)", at: start.addingTimeInterval(Double(i) * 60)) }
        XCTAssertLessThan(history.everything().count, 2_600, "the address field's are cut, or this shows nothing")
        let entries = await HistoryExport.entries([history])
        XCTAssertEqual(entries.filter { $0.url.contains("/page/") }.count, 2_600)
    }

    func testADateOutOfReachIsHeldAtTheEdgeNotATrap() {
        XCTAssertEqual(HistoryExport.microseconds(Date(timeIntervalSince1970: 1e300)), Int64(9.2e18))
        XCTAssertEqual(HistoryExport.microseconds(Date(timeIntervalSince1970: -1e300)), Int64(-9.2e18))
        XCTAssertEqual(HistoryExport.microseconds(Date(timeIntervalSince1970: .nan)), 0)
        XCTAssertEqual(HistoryExport.microseconds(Date(timeIntervalSince1970: 1)), 1_000_000)
    }

    func testTheFileIsNamedForItsProfileOnlyWhenThereAreSeveral() {
        let work = Profile(id: UUID(), name: "Work", home: UUID())
        XCTAssertEqual(Browser.historyFileName(work, several: false), "Lun History.json")
        XCTAssertEqual(Browser.historyFileName(work, several: true), "Lun History (Work).json")
        let odd = Profile(id: UUID(), name: "a/b:c", home: UUID())
        XCTAssertEqual(Browser.historyFileName(odd, several: true), "Lun History (a-b-c).json",
                       "a slash or colon in the name never reads as a folder")
    }

    func testANameAndPasswordInAnAddressNeverGoOut() async throws {
        let history = fresh()
        defer { history.retire() }
        history.record(URL(string: "https://user:secret@example.com/in")!, title: "In", at: Date(timeIntervalSince1970: 1_700_000_000))
        let data = try await HistoryExport.data([history])
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(text.contains("secret"))
        XCTAssertFalse(text.contains("user@"))
        XCTAssertTrue(text.contains("https://example.com/in"))
    }
}
