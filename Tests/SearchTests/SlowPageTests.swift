import AppKit
import WebKit
import XCTest
@testable import Search

/// Help › Report a Slow Page… (SlowPage.swift, SlowReport.swift): what the
/// report says, what it never says, and the pages it is offered on. Every
/// site, name and number here is made up.
@MainActor
final class SlowPageTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    private func measured() -> SlowReport {
        var report = SlowReport(version: "0.6.14", build: 312, system: "26.6 (25G70)", chip: "Apple M4 Pro", site: "news.example")
        report.extensions = ["Tidy Tabs", "Ink Blocker"]
        report.sharing = 2
        report.page = .init(cpu: 0.964, memory: 1_240_000_000, grown: 31_000_000)
        report.lun = .init(cpu: 0.04, memory: 412_000_000, grown: -4_000_000)
        report.graphics = .init(cpu: 0.12, memory: 300_000_000)
        report.network = .init(cpu: 0, memory: 58_000_000)
        report.frames = .counted(230, time: 10, longest: 0.41, stops: 31, slowest: 0.48)
        report.screen = 120
        report.load = .init(first: 0.12, ready: 0.9, done: 2.314)
        report.plain = .loaded(.init(first: 0.21, ready: 1.1, done: nil), elsewhere: false, cpu: 0.93, memory: 240_000_000)
        report.pageSample = Sampled(looks: 1000, busy: 830,
                                    path: [.init(name: "WebCore::DOMTimer::fired", count: 830), .init(name: "JavaScript", count: 610)],
                                    most: [.init(name: "JavaScript", count: 600), .init(name: "WebCore::Document::updateLayout", count: 120)],
                                    others: [.init(name: "WebCore: Worker", count: 990), .init(name: "JIT Worklist Helper Thread", count: 12)])
        report.lunSample = Sampled(looks: 1000, busy: 30, path: [.init(name: "Lun + 148640", count: 30)])
        return report
    }

    func testTheWholeText() {
        let report = measured().report()
        XCTAssertEqual(report.subject, "Slow in Lun 0.6.14: news.example")
        XCTAssertEqual(report.text, """
            What was slow, what were you doing, and is it as slow in Safari?


            Lun 0.6.14, build 312
            macOS 26.6 (25G70)
            Apple M4 Pro

            Site: news.example
            Ad blocker: on
            Extensions let onto it: Tidy Tabs, Ink Blocker
            Other tabs in its process: 2

            In 10 seconds (100% is one processor core kept busy)
            The page: 96% CPU, 1.2 GB memory, up 31 MB
            Lun: 4% CPU, 412 MB memory
            Graphics, all tabs: 12% CPU, 300 MB memory
            Network, all tabs: 0% CPU, 58 MB memory
            Frames: 23 a second of the 60 a page gets (the screen can do 120)
            Longest wait between two: 410 ms, and 31 over 50 ms
            Slowest answer to a click or a key: 480 ms

            Loading, in seconds
            This tab: first answer 0.12, ready 0.90, all of it 2.31 (perhaps from the cache, perhaps signed in)
            A plain page: first answer 0.21, ready 1.10, all of it not yet (no cache, signed out, no blocker, no extensions)
            The plain page once loaded: 93% CPU, 240 MB memory

            The page's main thread: busy 83% of the time (looked at 1000 times)
            Where that went, in %, each called by the one above
            83 WebCore::DOMTimer::fired
            61 JavaScript
            Took the most time themselves, in %
            60 JavaScript
            12 WebCore::Document::updateLayout
            Other busy threads, in %: WebCore: Worker 99

            Lun's main thread: busy 3% of the time (looked at 1000 times)
            """)
        XCTAssertTrue(report.fits)
    }

    func testWhatCouldNotBeMeasuredIsSaid() {
        var report = measured()
        report.pageSample = nil
        report.lunSample = nil
        report.load = nil
        report.extensions = []
        report.lowPower = true
        report.heat = .serious
        report.blocker = .offHere
        for (frames, words) in [(SlowReport.Frames.outOfSight, "Frames: not counted, as the page was out of sight"),
                                (.silent, "Frames: the page didn't answer in all that time"),
                                (.left, "Frames: not counted, as the page was loaded again")] {
            report.frames = frames
            XCTAssertTrue(report.facts().contains(words))
        }
        for (plain, words) in [(SlowReport.Plain.late, "A plain page: not loaded after 15 seconds"),
                               (.failed, "A plain page: it couldn't be opened"),
                               (.form, "A plain page: not opened, as this page may be the answer to a form"),
                               (.loaded(.init(), elsewhere: true, cpu: nil, memory: nil), "sent on to another page")] {
            report.plain = plain
            XCTAssertTrue(report.facts().contains(words))
        }
        let facts = report.facts()
        XCTAssertTrue(facts.contains("Low Power Mode is on\nThe Mac was hot, and slowed down for it\n"))
        XCTAssertTrue(facts.contains("Ad blocker: off for this site\nExtensions let onto it: none\n"))
        XCTAssertTrue(facts.contains("macOS gave no sample of the page"))
        XCTAssertFalse(facts.contains("Lun's main thread"))
    }

    // MARK: - what it can't hold

    func testOnlyTheSiteIsSaidOfAnAddress() throws {
        func site(_ address: String, private hidden: Bool = false) -> String {
            SlowReport.site(URL(string: address), private: hidden, names: ["ingrid", "Ingrid Solbakken", "Ingrids-Mac"])
        }
        XCTAssertEqual(site("https://ola:secret@News.example:8443/ingrid/inbox?token=1#x"), "news.example")
        XCTAssertEqual(site("https://bank.example/ingrid", private: true), "a private tab")
        XCTAssertEqual(site("http://localhost:3000/a"), "a server on this Mac")
        for address in ["http://ingrids-mac.local/", "http://intranet/", "http://192.168.1.20/", "http://[fd00::1]/", "http://wiki.corp/"] {
            XCTAssertEqual(site(address), "a server on a local network", address)
        }
        XCTAssertEqual(site("https://ingrid.example.com/"), "<name>.example.com")
        XCTAssertEqual(site("file:///Users/ingrid/a.html"), "a page without a site")
        XCTAssertLessThanOrEqual(site("https://" + String(repeating: "a.", count: 120) + "example/").count, 100)
    }

    /// Nor what the sheet and the drafts say round it.
    func testAPrivateTabIsNamedNowhere() {
        var report = measured()
        report.site = SlowReport.site(URL(string: "https://bank.example/ingrid"), private: true)
        let made = report.report()
        for words in [made.title, made.line, made.subject, made.text, made.issue.absoluteString, made.email.mailto] {
            XCTAssertFalse(words.lowercased().contains("bank") || words.contains("example"), words)
        }
        XCTAssertEqual(made.subject, "A slow page in Lun 0.6.14")
        XCTAssertTrue(made.line.contains("nothing has been sent"))
    }

    // MARK: - its length

    /// A great many extensions with long names, a long site and full stacks:
    /// it still goes whole, both ways, and says what it left out.
    func testItAlwaysGoesWhole() {
        var report = measured()
        report.site = String(repeating: "å", count: 100)
        report.extensions = (1...60).map { "拡張機能 \($0) med et svært langt navn som ingen leser" }
        let deep = (0..<200).map { Sampled.Share(name: String(repeating: "WebCore::Style::", count: 4) + "\($0)", count: 900) }
        report.pageSample = Sampled(looks: 1000, busy: 900, path: deep, most: deep, others: deep)
        report.lunSample = report.pageSample
        let made = report.report()
        XCTAssertTrue(made.fits)
        XCTAssertTrue(made.text.contains(" more"), made.text)
        XCTAssertTrue(made.text.contains("The page: 96% CPU"), "what was measured is never left out")
    }

    func testWhatIsLeftOutFirst() {
        var room = SlowReport.Room(), steps: [SlowReport.Room] = [room]
        while room.less() { steps.append(room) }
        XCTAssertEqual(room, .init(names: 0, own: 0, most: 0, path: 0, threads: 0))
        func first(_ met: (SlowReport.Room) -> Bool) -> Int { steps.firstIndex(where: met) ?? .max }
        let order = [first { $0.names <= 12 }, first { $0.own == 3 }, first { $0.most == 3 }, first { $0.path == 6 },
                     first { $0.names == 0 }, first { $0.own == 0 }, first { $0.path == 0 }, first { $0.most == 0 }, first { $0.threads == 0 }]
        XCTAssertEqual(order, order.sorted())
        XCTAssertLessThan(steps.count, 80)

        var report = measured()
        report.extensions = (1...20).map { "Number \($0)" }
        XCTAssertTrue(report.facts(.init(names: 2)).contains("Extensions let onto it: Number 1, Number 2, and 18 more\n"))
        XCTAssertTrue(report.facts(.init(names: 0)).contains("Extensions let onto it: 20\n"))
    }

    func testTheEndsOfAStackAreKept() {
        let path = (1...10).map { Sampled.Share(name: "\($0)", count: 5) }
        XCTAssertEqual(SlowReport.shortened(path, to: 6).map(\.name), ["1", "2", "... 4 more", "7", "8", "9", "10"])
        XCTAssertEqual(SlowReport.shortened(path, to: 10).count, 10)
        XCTAssertEqual(SlowReport.shortened(path, to: 0), [])
    }

    // MARK: - the frames

    func testThePagesAnswerIsRead() {
        let said: [String: Any] = ["frames": 300, "time": 9800, "longest": 120.5, "stops": 4, "slowest": -1, "hidden": false]
        XCTAssertEqual(SlowPage.frames(said), .counted(300, time: 9.8, longest: 0.1205, stops: 4, slowest: nil))
        XCTAssertEqual(SlowPage.frames(said.merging(["hidden": true]) { $1 }), .outOfSight)
        XCTAssertEqual(SlowPage.frames(said.merging(["frames": 0]) { $1 }), .outOfSight, "nothing drawn is a page nobody sees")
        XCTAssertEqual(SlowPage.frames(NSNull()), .left)
    }

    // MARK: - where it is offered

    func testAPageThatIsNoneIsRefusedInWords() throws {
        XCTAssertEqual(SlowPage.refusal(nil)?.contains("no website"), true)
        XCTAssertEqual(SlowPage.refusal(Tab())?.contains("no website"), true, "a new tab")
        let settings = Tab()
        settings.show(InternalPage(.settings))
        XCTAssertEqual(SlowPage.refusal(settings)?.contains("no website"), true)

        func at(_ address: String) throws -> Tab {
            let tab = Tab()
            tab.restore(url: try XCTUnwrap(URL(string: address)), title: "", state: nil)
            return tab
        }
        XCTAssertEqual(SlowPage.refusal(try at("file:///tmp/a.html"))?.contains("from a website"), true)
        XCTAssertEqual(SlowPage.refusal(try at("https://news.example/"))?.contains("hasn't loaded"), true, "asleep")
        let failed = try at("https://news.example/")
        failed.failure = "No answer"
        XCTAssertEqual(SlowPage.refusal(failed)?.contains("didn't load"), true)
    }

    func testTheQuestionSaysWhatWillHappen() {
        let question = SlowPage.question(comparing: true)
        XCTAssertEqual(question.confirm, "Start")
        for words in ["ten seconds", "opens the same address once more", "signed out", "Nothing is sent"] {
            XCTAssertTrue(question.detail?.contains(words) == true, words)
        }
        XCTAssertFalse(SlowPage.question(comparing: false).detail?.contains("once more") == true)
    }

    // MARK: - the plain page

    func testOnlyAPageAskedForIsAskedForAgain() throws {
        let url = try XCTUnwrap(URL(string: "https://news.example/")), tab = Tab()
        XCTAssertFalse(tab.dnsRetry.asksByGET, "nothing known of how it came")
        for (method, may) in [("GET", true), (nil, true), ("head", true), ("POST", false), ("PUT", false)] as [(String?, Bool)] {
            tab.dnsRetry.going(to: url, method: method, form: false)
            XCTAssertEqual(tab.dnsRetry.asksByGET, may, method ?? "none")
        }
    }

    func testThePlainPageOnlyOpensPages() throws {
        func may(_ address: String, _ method: String = "GET", main: Bool = true, download: Bool = false) throws -> Bool {
            var request = URLRequest(url: try XCTUnwrap(URL(string: address)))
            request.httpMethod = method
            return PlainPage.may(request, main: main, download: download)
        }
        XCTAssertTrue(try may("https://news.example/"))
        XCTAssertFalse(try may("https://news.example/", "POST"), "a form that sends itself")
        XCTAssertTrue(try may("https://frame.example/", "POST", main: false))
        XCTAssertFalse(try may("https://news.example/a.zip", download: true))
        for address in ["mailto:ola@news.example", "zoommtg://join", "file:///etc/hosts"] { XCTAssertFalse(try may(address), address) }
    }

    /// Asked for once, with no cookie, though the site has given one before,
    /// and nothing is left when it has been timed. A file isn't taken.
    func testThePlainPageIsLoadedOnceAndSignedOut() async throws {
        let server = try LocalDownloadServer(size: 1024)
        defer { server.stop() }
        for _ in 0..<2 {
            let plain = await PlainPage().time(server.url("/page"), store: .nonPersistent(), size: NSSize(width: 800, height: 600))
            guard case let .loaded(load, elsewhere, cpu, _) = plain else { return XCTFail("\(plain)") }
            XCTAssertNotNil(load.done)
            XCTAssertFalse(elsewhere)
            XCTAssertNotNil(cpu)
        }
        XCTAssertEqual(server.cookies("/page"), [nil, nil])
        XCTAssertEqual(PageRoom.headless.window?.contentView?.subviews.isEmpty, true)
        let file = await PlainPage().time(server.url("/file.bin"), store: .nonPersistent(), size: NSSize(width: 800, height: 600))
        XCTAssertEqual(file, .failed)
    }

    /// macOS's own tool, on a process that is this one: read whole, and
    /// nothing of it left where it puts a sample by itself.
    func testSampleLeavesNoFile() async throws {
        func left() -> Set<String> {
            Set((try? FileManager.default.contentsOfDirectory(atPath: "/tmp"))?.filter { $0.hasPrefix(ProcessInfo.processInfo.processName + "_") } ?? [])
        }
        let before = left()
        let read = await SampleRun(getpid(), seconds: 1).result(own: ProcessInfo.processInfo.processName)
        XCTAssertGreaterThan(try XCTUnwrap(read, "this Mac let nothing be sampled").looks, 10)
        XCTAssertEqual(left(), before)
        let stopped = SampleRun(getpid(), seconds: 10)
        stopped.stop()
        let none = await stopped.result()
        XCTAssertNil(none, "stopped before it began")
    }
}
