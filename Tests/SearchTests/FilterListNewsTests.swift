import WebKit
import XCTest
@testable import Search

/// Newer lists than the ones that came with Lun (FilterListNews.swift): asked
/// for once a week, kept only when they are what they should be, and at work
/// once they are compiled. easylist.to is a URLProtocol of the test's own;
/// nothing leaves the Mac.
@MainActor
final class FilterListNewsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private var folder: URL!
    private var fetched: URL { folder.appendingPathComponent("Fetched") }
    private var compiled: URL { folder.appendingPathComponent("compiled") }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("filter-news-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("app"), withIntermediateDirectories: true)
        Publisher.reset()
        ProxyNetwork.testProtocols = [Publisher.self]
        Store.settings.set("https://lists.invalid/easylist/", forKey: "test.filterLists")
    }

    override func tearDown() async throws {
        Store.settings.removeObject(forKey: "test.filterLists")
        ProxyNetwork.testProtocols = []
        Publisher.reset()
        FilterListNews.first = 60
        try? FileManager.default.removeItem(at: folder)
    }

    private nonisolated static let old = "202612271202", new = "202701031202", newer = "202701101202"
    private static let titles = ["easylist.txt": "EasyList", "easyprivacy.txt": "EasyPrivacy"]

    private func text(_ name: String, _ version: String, _ rules: String = "||ads.example^") -> String {
        "[Adblock Plus 2.0]\n! Version: \(version)\n! Title: \(Self.titles[name] ?? name)\n! Licence: https://easylist.to/pages/licence.html\n\(rules)\n"
    }

    /// The two that came with Lun.
    private func bundled(_ version: String = old, _ rules: String = "||ads.example^") throws -> [URL] {
        try ["easylist.txt", "easyprivacy.txt"].map { name in
            let url = folder.appendingPathComponent("app").appendingPathComponent(name)
            try text(name, version, rules).write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    private func publish(_ version: String, _ rules: String = "||ads.example^", tag: String? = nil) {
        for name in Self.titles.keys { Publisher.answers[name] = .init(200, text(name, version, rules), tag: tag ?? "W/\"\(version)\"") }
    }

    private func versions(_ news: FilterListNews) -> [String?] { news.files.map(FilterLists.version) }

    // MARK: - When

    func testAWeekAfterItWasLastAskedOrTheListsWereMade() throws {
        let made = try XCTUnwrap(FilterListNews.made(Self.old))
        XCTAssertEqual(made, ISO8601DateFormatter().date(from: "2026-12-27T12:02:00Z"))
        XCTAssertNil(FilterListNews.made("today"))
        let day: TimeInterval = 24 * 3600
        func due(_ next: Date?, _ now: Date) -> Bool { FilterListNews.isDue(next: next, oldest: Self.old, now: now) }
        XCTAssertFalse(due(nil, made.addingTimeInterval(6 * day)), "a new Lun has fresh lists")
        XCTAssertTrue(due(nil, made.addingTimeInterval(7 * day)))
        let next = made.addingTimeInterval(20 * day)
        XCTAssertFalse(due(next, next.addingTimeInterval(-1)))
        XCTAssertTrue(due(next, next))
        XCTAssertTrue(due(next, made), "asked for on a clock that was years ahead: not years from now")
        XCTAssertTrue(FilterListNews.isDue(next: nil, oldest: nil, now: made))
    }

    func testATestRunAsksNobody() async throws {
        Store.settings.removeObject(forKey: "test.filterLists")
        XCTAssertNil(FilterListNews.place)
        let news = FilterListNews(bundled: try bundled(), folder: fetched)
        publish(Self.new)
        await news.ask()
        XCTAssertTrue(Publisher.asked.isEmpty)
        XCTAssertNil(news.kept.next)
    }

    /// A Mac a week behind, from Shield down: with it on the lists are asked
    /// for by themselves, once; with it off, or turned off before that, never.
    func testAskedForByItselfWhileShieldIsOn() async throws {
        FilterListNews.first = 0.2
        let own = try bundled()
        let store = try XCTUnwrap(WKContentRuleListStore(url: folder))
        func shield(_ name: String, on: Bool) throws -> (Shield, FilterLists) {
            let place = folder.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: place.appendingPathComponent("Fetched"), withIntermediateDirectories: true)
            try Data(#"{"next": 0, "tags": {}}"#.utf8).write(to: place.appendingPathComponent("Fetched/news.json"))
            let filters = FilterLists(files: own, folder: place, news: true)
            let shield = Shield(store: store, filters: filters)
            shield.enabled = on
            shield.compile()
            return (shield, filters)
        }
        for name in Self.titles.keys { Publisher.answers[name] = .init(304, "") }

        let (off, quiet) = try shield("off", on: false)
        let (changed, stopped) = try shield("changed", on: true)
        for _ in 0..<300 where off.lists.isEmpty || changed.lists.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(quiet.news?.looks)
        XCTAssertNotNil(stopped.news?.looks)
        changed.enabled = false
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(Publisher.asked.isEmpty)
        XCTAssertNil(stopped.news?.looks)

        let (on, filters) = try shield("on", on: true)
        for _ in 0..<300 where filters.news?.kept.next.map({ $0 < Date() }) ?? true { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(Publisher.asked.count, 2, "each list, once")
        XCTAssertEqual(try XCTUnwrap(filters.news?.kept.next).timeIntervalSinceNow, FilterListNews.week, accuracy: 60)
        XCTAssertGreaterThan(try XCTUnwrap(filters.news?.looks).timeIntervalSinceNow, 3000, "and an hour to the next look")
        XCTAssertTrue(on.enabled)
    }

    // MARK: - Asking

    func testANewerListIsKeptAsItCameAndAskedForByItsTagAfterThat() async throws {
        let own = try bundled()
        let news = FilterListNews(bundled: own, folder: fetched)
        XCTAssertEqual(news.files, own)
        var told: [[URL]] = []
        news.fresh = { told.append($0) }
        publish(Self.new, "||more.example^\n! å")
        await news.ask()
        XCTAssertEqual(told, [own.map { fetched.appendingPathComponent($0.lastPathComponent) }])
        XCTAssertEqual(versions(news), [Self.new, Self.new])
        XCTAssertEqual(try String(contentsOf: news.files[0], encoding: .utf8), text("easylist.txt", Self.new, "||more.example^\n! å"))
        let wait = try XCTUnwrap(news.kept.next).timeIntervalSinceNow
        XCTAssertEqual(wait, FilterListNews.week, accuracy: 60)

        // What went out: the two addresses, and nothing about the person.
        XCTAssertEqual(Publisher.asked.map { $0.url?.absoluteString }, own.map { "https://lists.invalid/easylist/\($0.lastPathComponent)" })
        for request in Publisher.asked {
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Lun")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept-Language"), "en")
            for name in ["Cookie", "Authorization", "Referer", "If-None-Match"] { XCTAssertNil(request.value(forHTTPHeaderField: name), name) }
        }

        // The next launch, a week later: nothing newer.
        Publisher.forgetAsked()
        for name in Self.titles.keys { Publisher.answers[name] = .init(304, "") }
        let later = FilterListNews(bundled: own, folder: fetched)
        XCTAssertEqual(later.kept, news.kept)
        later.fresh = { _ in XCTFail("nothing is new") }
        await later.ask()
        XCTAssertEqual(Publisher.asked.map { $0.value(forHTTPHeaderField: "If-None-Match") }, ["W/\"\(Self.new)\"", "W/\"\(Self.new)\""])
        XCTAssertEqual(versions(later), [Self.new, Self.new])

        // And one that is newer, over the one that is there.
        publish(Self.newer)
        let last = FilterListNews(bundled: own, folder: fetched)
        await last.ask()
        XCTAssertEqual(versions(last), [Self.newer, Self.newer])
    }

    func testWhatIsntANewerListIsThrownAway() async throws {
        let long = (0..<400).map { "||site\($0).example^" }.joined(separator: "\n")
        let own = try bundled(Self.old, long)
        let good = text("easylist.txt", Self.new, long)
        let wrong: [(String, Publisher.Answer, Bool)] = [
            ("a server in trouble", .init(503, good), true),
            ("a page about it", .init(200, "<!doctype html><title>Sorry</title>" + long), true),
            ("sent elsewhere", .init(302, "", to: "https://elsewhere.invalid/easylist.txt"), true),
            ("the other list", .init(200, text("easyprivacy.txt", Self.new, long)), true),
            ("half of it", .init(200, String(good.prefix(good.count / 3))), true),
            ("a version that says nothing", .init(200, text("easylist.txt", "latest", long)), true),
            ("not text", .init(200, Data(good.utf8) + Data([0xff, 0xfe])), true),
            ("an older one", .init(200, text("easylist.txt", "202611010000", long)), false),
            ("the same one", .init(200, text("easylist.txt", Self.old, long)), false),
        ]
        for (what, answer, isWrong) in wrong {
            try? FileManager.default.removeItem(at: fetched)
            Publisher.answers = ["easylist.txt": answer, "easyprivacy.txt": .init(304, "")]
            let news = FilterListNews(bundled: own, folder: fetched)
            news.fresh = { _ in XCTFail(what) }
            await news.ask()
            XCTAssertEqual(news.files, own, what)
            XCTAssertFalse(FileManager.default.fileExists(atPath: fetched.appendingPathComponent("easylist.txt").path), what)
            let wait = try XCTUnwrap(news.kept.next).timeIntervalSinceNow
            XCTAssertEqual(wait, isWrong ? FilterListNews.again : FilterListNews.week, accuracy: 60, what)
        }
        XCTAssertFalse(Publisher.asked.contains { $0.url?.host() == "elsewhere.invalid" })
    }

    func testOneListThatCantBeHadTakesNothingFromTheOther() async throws {
        let own = try bundled()
        publish(Self.new)
        Publisher.answers["easylist.txt"] = nil
        let news = FilterListNews(bundled: own, folder: fetched)
        await news.ask()
        XCTAssertEqual(versions(news), [Self.old, Self.new])
        XCTAssertEqual(try XCTUnwrap(news.kept.next).timeIntervalSinceNow, FilterListNews.again, accuracy: 60)
    }

    func testANewLunWithNewerListsGoesBeforeWhatWasFetched() async throws {
        let news = FilterListNews(bundled: try bundled(), folder: fetched)
        publish(Self.new)
        await news.ask()
        let own = try bundled(Self.newer)
        XCTAssertEqual(FilterListNews(bundled: own, folder: fetched).files, own)
        // It is asked again without the older one's tag.
        Publisher.forgetAsked()
        await FilterListNews(bundled: own, folder: fetched).ask()
        XCTAssertEqual(Publisher.asked.map { $0.value(forHTTPHeaderField: "If-None-Match") }, [nil, nil])
    }

    // MARK: - At work

    private func found(_ lists: FilterLists) async -> [WKContentRuleList] {
        await withCheckedContinuation { done in lists.find(own: .init()) { done.resume(returning: $0) } }
    }

    func testFetchedListsAreCompiledAndTheOldOnesStayUntilThen() async throws {
        let own = try bundled()
        let lists = FilterLists(files: own, folder: compiled, news: true)
        _ = await found(lists)
        await lists.compile()
        let before = lists.state.names
        XCTAssertFalse(lists.isWanted)
        publish(Self.new, "||ads.example^\n||more.example^\n##.ad-box")
        await lists.news?.ask()
        XCTAssertTrue(lists.isWanted)
        XCTAssertEqual(lists.state.names, before)
        var handed: [String] = []
        lists.ready = { handed = $0.map(\.identifier) }
        await lists.compile()
        XCTAssertFalse(handed.isEmpty)
        XCTAssertNotEqual(handed, before)

        let next = FilterLists(files: own, folder: compiled, news: true)
        let atLaunch = await found(next)
        XCTAssertEqual(atLaunch.map(\.identifier), handed)
        XCTAssertFalse(next.isWanted, "the ones that came with Lun aren't gone back to")
    }

    /// Nothing at work, and what was fetched can't be: Lun's own are, rather
    /// than the short list for good.
    func testFetchedListsWebKitWontHaveGiveWayToLunsOwn() async throws {
        let own = try bundled()
        let news = FilterListNews(bundled: own, folder: compiled.appendingPathComponent("Fetched"))
        publish(Self.new)
        await news.ask()
        let refused = try XCTUnwrap(FilterLists.key(files: news.files, own: .init()))
        try JSONEncoder().encode(FilterLists.State(next: refused, begun: 3, since: Date(), system: ProcessInfo.processInfo.operatingSystemVersionString))
            .write(to: compiled.appendingPathComponent("state.json"))
        let lists = FilterLists(files: own, folder: compiled, news: true)
        XCTAssertEqual(lists.news?.files, news.files)
        _ = await found(lists)
        XCTAssertEqual(lists.news?.files, own)
        XCTAssertEqual(lists.key, FilterLists.key(files: own, own: .init()))
        XCTAssertTrue(lists.isWanted)
        await lists.compile()
        XCTAssertFalse(lists.state.names.isEmpty)
    }
}

/// easylist.to, as a URLProtocol: what it answers for each file, a server
/// that isn't there for one it has no answer for.
private final class Publisher: URLProtocol {
    struct Answer {
        var status: Int, body: Data, tag: String?, to: String?
        init(_ status: Int, _ body: Data, tag: String? = nil, to: String? = nil) {
            self.status = status; self.body = body; self.tag = tag; self.to = to
        }
        init(_ status: Int, _ body: String, tag: String? = nil, to: String? = nil) {
            self.init(status, Data(body.utf8), tag: tag, to: to)
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _answers: [String: Answer] = [:]
    nonisolated(unsafe) private static var _asked: [URLRequest] = []
    static var answers: [String: Answer] {
        get { lock.withLock { _answers } }
        set { lock.withLock { _answers = newValue } }
    }
    static var asked: [URLRequest] { lock.withLock { _asked } }
    static func forgetAsked() { lock.withLock { _asked = [] } }
    static func reset() { lock.withLock { _asked = []; _answers = [:] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.withLock { Self._asked.append(request) }
        let url = request.url!
        guard let answer = Self.answers[url.lastPathComponent] else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        var headers = ["Content-Type": "text/plain"]
        headers["ETag"] = answer.tag
        headers["Location"] = answer.to
        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        if let to = answer.to {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: to)!), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }
}
