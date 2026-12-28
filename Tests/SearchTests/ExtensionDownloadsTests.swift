import WebKit
import XCTest
@testable import Search

/// chrome.downloads on the browser's side (ExtensionDownloads.swift): one
/// number for a download from its first moment to its place in the list, and
/// its start, changes and end said to an extension that listens.
@MainActor
final class ExtensionDownloadsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func keep(_ name: String, number: Int? = nil, address: String? = nil) -> Keep {
        Keep(name: name, from: "example.test", path: "/tmp/lun-\(name)", date: Date(timeIntervalSince1970: 0), address: address, number: number)
    }

    // MARK: numbers

    func testANewFileDoesNotTakeTheNumberOfOneAlreadyListed() throws {
        let loot = Loot()
        loot.forgetAll()
        defer { loot.forgetAll() }
        loot.add(keep("first.zip"))
        let first = try XCTUnwrap(loot.kept.first?.number)
        // New files go first in the list, which the numbers don't follow.
        for index in 0..<60 { loot.add(keep("\(index).zip")) }
        XCTAssertEqual(loot.kept.count, 50)
        let numbers = loot.kept.compactMap(\.number)
        XCTAssertEqual(numbers, numbers.sorted(by: >))
        XCTAssertEqual(Set(numbers).count, 50)
        XCTAssertFalse(numbers.contains(first), "off the list, its number names nothing")
        let last = try XCTUnwrap(numbers.first)
        loot.forgetAll()
        loot.add(keep("later.zip"))
        XCTAssertGreaterThan(try XCTUnwrap(loot.kept.first?.number), last, "nor is it given out again")
    }

    func testAListAnOlderLunWroteIsNumberedOldestFirst() throws {
        let written = #"[{"name":"b.zip","from":"","path":"/tmp/b.zip","date":1},{"name":"a.zip","from":"","path":"/tmp/a.zip","date":0}]"#
        let list = Loot.numbered(try JSONDecoder().decode([Keep].self, from: Data(written.utf8)))
        let b = try XCTUnwrap(list[0].number), a = try XCTUnwrap(list[1].number)
        XCTAssertEqual(b, a + 1)
        XCTAssertEqual(Loot.numbered(list), list, "numbered once")
        XCTAssertGreaterThan(Loot.nextNumber(), b)
        // Settings reset under a list that stayed.
        XCTAssertEqual(Loot.numbered([keep("far.zip", number: b + 1000)]).first?.number, b + 1000)
        XCTAssertGreaterThan(Loot.nextNumber(), b + 1000)
    }

    /// The version before this one reads a list with numbers in it.
    func testAnOlderLunStillReadsTheList() throws {
        struct Before: Decodable { var name, from, path: String; var date: Date; var address: String? }
        let written = try JSONEncoder().encode([keep("a.zip", number: 7, address: "https://example.test/a.zip")])
        XCTAssertEqual(try JSONDecoder().decode([Before].self, from: written).first?.address, "https://example.test/a.zip")
    }

    // MARK: what an extension is shown

    func testAFileIsDescribedByItsWebAddressAndItsPath() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("lun-\(UUID().uuidString).txt")
        try Data("march\n".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let kept = Keep(name: file.lastPathComponent, from: "example.test", path: file.path, date: Date(timeIntervalSince1970: 0),
                        address: "https://example.test/march.txt", number: 7)
        let item = try XCTUnwrap(ExtensionDownload(kept)).described
        XCTAssertEqual(item["id"] as? Int, 7)
        XCTAssertEqual(item["url"] as? String, "https://example.test/march.txt")
        XCTAssertEqual(item["filename"] as? String, file.path)
        XCTAssertEqual(item["state"] as? String, "complete")
        XCTAssertEqual(item["exists"] as? Bool, true)
        XCTAssertEqual(item["fileSize"] as? Int64, 6)
        XCTAssertEqual(item["startTime"] as? String, "1970-01-01T00:00:00.000Z")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(item))
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(try XCTUnwrap(ExtensionDownload(kept)).described["exists"] as? Bool, false)
        XCTAssertNil(ExtensionDownload(keep("unnumbered.zip")))
    }

    func testARowThatIsAskedForAgainByItselfGoesOn() throws {
        let entry = FetchEntry(name: "a.zip", request: URLRequest(url: URL(string: "https://example.test/a.zip")!), webView: nil)
        XCTAssertNil(ExtensionDownload(entry), "a private tab's has no number, and is shown to nobody")
        entry.number = 7
        XCTAssertEqual(ExtensionDownload(entry)?.state, .going)
        XCTAssertEqual(ExtensionDownload(entry)?.url, "https://example.test/a.zip")
        entry.goesOn = true
        entry.failed(URLError(.networkConnectionLost), resumeData: nil)
        XCTAssertEqual(ExtensionDownload(entry)?.state, .going)
        entry.goesOn = false
        XCTAssertEqual(ExtensionDownload(entry)?.state, .interrupted)
        XCTAssertEqual(ExtensionDownload(entry)?.error, "NETWORK_DISCONNECTED")
        entry.addressForgotten = true
        XCTAssertEqual(ExtensionDownload(entry)?.url, "", "gone with the history")
    }

    func testAQueryFindsByNumberStateAddressPlaceAndWords() {
        var failed = ExtensionDownload(id: 9, state: .interrupted, url: "https://b.example/film.mov")
        failed.error = "NETWORK_FAILED"
        let list = [failed,
                    ExtensionDownload(id: 8, state: .complete, url: "https://a.example/report.pdf", file: "/d/March report.pdf"),
                    ExtensionDownload(id: 3, state: .complete, url: "https://a.example/film.mov", file: "/d/film.mov")]
        func ids(_ query: [String: Any]) -> [Int] { ExtensionDownload.matching(query, in: list).map(\.id) }
        XCTAssertEqual(ids([:]), [9, 8, 3])
        XCTAssertEqual(ids(["id": 3]), [3])
        XCTAssertEqual(ids(["id": 1]), [], "a place in the list is no number")
        XCTAssertEqual(ids(["state": "complete"]), [8, 3])
        XCTAssertEqual(ids(["url": "https://a.example/film.mov"]), [3])
        XCTAssertEqual(ids(["filename": "/d/film.mov"]), [3])
        XCTAssertEqual(ids(["query": ["FILM"]]), [9, 3])
        XCTAssertEqual(ids(["query": ["film", "-b.example"]]), [3])
        XCTAssertEqual(ids(["limit": 1]), [9])
        XCTAssertEqual(ids(["limit": 0, "state": "complete"]), [8, 3])
    }

    // MARK: the events

    @MainActor private final class Context {
        var told: [[String: Any]] = []
        var alive = true
        lazy var ear = ExtensionEar(extensionID: "test", say: { [unowned self] in told.append($0) }, hears: { [unowned self] in alive })

        /// "created 7", "changed 7 state=complete", in short.
        var words: [String] {
            told.map { news in
                if let item = news["created"] as? [String: Any] { return "created \(item["id"] ?? "")" }
                let delta = news["changed"] as? [String: Any] ?? [:]
                let keys = ["state", "filename", "paused", "error"].compactMap { key in
                    ((delta[key] as? [String: Any])?["current"]).map { "\(key)=\($0)" }
                }
                return (["changed \(delta["id"] ?? "")"] + keys + (news["again"] as? Bool == true ? ["again"] : [])).joined(separator: " ")
            }
        }
    }

    @MainActor private final class Downloads {
        var going: [ExtensionDownload] = []
        var kept: [Int: ExtensionDownload] = [:]
        var deferred: [() -> Void] = []
        var watched = 0
        var signal: (() -> Void)?
        lazy var watch = DownloadWatch(
            read: { [unowned self] in going }, kept: { [unowned self] in kept[$0] },
            soon: { [unowned self] in deferred.append($0) },
            signals: { [unowned self] work in
                watched += 1
                signal = work
                return { [unowned self] in watched -= 1; signal = nil }
            })

        func look() {
            signal?()
            let work = deferred
            deferred = []
            work.forEach { $0() }
        }

        func finish(_ id: Int) {
            guard let index = going.firstIndex(where: { $0.id == id }) else { return }
            let was = going.remove(at: index)
            kept[id] = ExtensionDownload(id: id, state: .complete, url: was.url, file: was.file, started: was.started, ended: Date())
        }
    }

    func testStartsChangesAndEndsAreSaidAsTheyHappen() {
        let downloads = Downloads(), context = Context()
        downloads.going = [ExtensionDownload(id: 1)]
        downloads.watch.add(context.ear, waitingFor: [])
        XCTAssertTrue(context.told.isEmpty, "what was there already isn't news")
        downloads.going += [ExtensionDownload(id: 2), ExtensionDownload(id: 3), ExtensionDownload(id: 4)]
        downloads.look()
        XCTAssertEqual(context.words, ["created 2", "created 3", "created 4"])

        context.told = []
        downloads.going[1].file = "/d/two.zip"
        downloads.going[3].paused = true
        downloads.look()
        XCTAssertEqual(context.words, ["changed 2 filename=/d/two.zip", "changed 4 paused=true"])

        // The later one first; one fails, and one is called off.
        context.told = []
        downloads.finish(3)
        downloads.look()
        downloads.going[1].state = .interrupted
        downloads.going[1].error = "NETWORK_FAILED"
        downloads.look()
        downloads.going.removeAll { $0.id == 4 }
        downloads.look()
        XCTAssertEqual(context.words, ["changed 3 state=complete", "changed 2 state=interrupted error=NETWORK_FAILED",
                                       "changed 4 state=interrupted paused=false error=USER_CANCELED"])
        // Tried again from its row, and done. The failed one removed instead
        // would have nothing more to tell.
        context.told = []
        downloads.going[1].state = .going
        downloads.going[1].error = nil
        downloads.look()
        downloads.finish(2)
        downloads.look()
        XCTAssertEqual(context.words, ["changed 2 state=in_progress", "changed 2 state=complete"])
        downloads.look()
        XCTAssertEqual(context.told.count, 2, "nothing new, nothing said")
    }

    func testAnEndBeforeAnyoneListenedIsSaidAgainToTheOneWaiting() {
        let downloads = Downloads(), context = Context(), other = Context()
        downloads.kept[5] = ExtensionDownload(id: 5, state: .complete, file: "/d/five.zip")
        downloads.going = [ExtensionDownload(id: 6)]
        downloads.watch.add(other.ear, waitingFor: [])
        downloads.watch.add(context.ear, waitingFor: [5, 6, 7])
        XCTAssertEqual(context.words, ["changed 5 state=complete again", "changed 7 state=interrupted error=USER_CANCELED again"],
                       "six is still under way, and seven is nowhere")
        XCTAssertTrue(other.told.isEmpty)

        // An end the others are about to be told of is said once to this one.
        let late = Context()
        downloads.finish(6)
        downloads.signal?()
        downloads.watch.add(late.ear, waitingFor: [6])
        downloads.look()
        XCTAssertEqual(late.words, ["changed 6 state=complete again"])
        XCTAssertEqual(other.words, ["changed 6 state=complete"])
    }

    func testNothingIsWatchedWhileNobodyListens() {
        let downloads = Downloads(), context = Context(), gone = Context()
        downloads.watch.changed()
        XCTAssertTrue(downloads.deferred.isEmpty)
        XCTAssertEqual(downloads.watched, 0)
        downloads.watch.add(context.ear, waitingFor: [])
        downloads.watch.add(gone.ear, waitingFor: [])
        XCTAssertEqual(downloads.watched, 1)
        gone.alive = false
        downloads.watch.remove(context.ear)
        XCTAssertEqual(downloads.watched, 1, "one still listens, as far as anyone has said")
        downloads.look()
        XCTAssertEqual(downloads.watched, 0)
        XCTAssertFalse(downloads.watch.isListened)
    }
}
