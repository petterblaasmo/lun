import WebKit
import XCTest
@testable import Search

/// EasyList and EasyPrivacy in Shield (FilterLists.swift): compiled once for
/// each version, found by the next launch, tried a few times and no more, and
/// in every page Shield is on for as soon as they are ready. The lists here
/// are a few lines each; the two in the app are read in FilterRulesTests, and
/// nothing fetches anything.
@MainActor
final class FilterListsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("filter-lists-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func file(_ name: String, version: String, _ rules: String) throws -> URL {
        let url = folder.appendingPathComponent(name)
        try "[Adblock Plus 2.0]\n! Version: \(version)\n\(rules)\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private var compiled: URL { folder.appendingPathComponent("compiled") }

    private func found(_ lists: FilterLists, own: FilterRules.Own = .init()) async -> [WKContentRuleList] {
        await withCheckedContinuation { done in lists.find(own: own) { done.resume(returning: $0) } }
    }

    private func names() async -> [String] {
        await WKContentRuleListStore(url: compiled)?.availableIdentifiers()?.sorted() ?? []
    }

    // MARK: - Which version

    func testKeyChangesWithTheListsAndWithLunsOwnRules() throws {
        let one = try file("one.txt", version: "1", "||ads.example^")
        let own = FilterRules.Own(first: [["trigger": ["url-filter": "a"], "action": ["type": "block"]]])
        let key = try XCTUnwrap(FilterLists.key(files: [one], own: .init()))
        XCTAssertEqual(key, FilterLists.key(files: [one], own: .init()), "the same from launch to launch")
        XCTAssertNotEqual(key, FilterLists.key(files: [one], own: own))
        XCTAssertNotEqual(FilterLists.key(files: [one], own: .init(first: own.first)), FilterLists.key(files: [one], own: .init(last: own.first)))
        let two = try file("one.txt", version: "2", "||ads.example^")
        XCTAssertNotEqual(key, FilterLists.key(files: [two], own: .init()))
        let page = folder.appendingPathComponent("page.txt")
        try "<!doctype html><title>Sign in to this network</title>".write(to: page, atomically: true, encoding: .utf8)
        XCTAssertNil(FilterLists.key(files: [page], own: .init()), "not a filter list")
        XCTAssertNil(FilterLists.key(files: [folder.appendingPathComponent("none.txt")], own: .init()))
    }

    func testShieldsOwnRulesAreTheSameEveryTime() throws {
        let one = try file("one.txt", version: "1", "||ads.example^")
        XCTAssertEqual(FilterLists.key(files: [one], own: Shield.own), FilterLists.key(files: [one], own: Shield.own))
    }

    // MARK: - Compiled once

    func testCompiledOnceAndFoundByTheNextLaunch() async throws {
        let one = try file("one.txt", version: "1", "||ads.example^\n##.ad-box")
        let first = FilterLists(files: [one], folder: compiled)
        let none = await found(first)
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(first.isWanted)
        var handed: [[String]] = []
        first.ready = { handed.append($0.map(\.identifier)) }
        // Two callers at once are one compile.
        async let a: Void = first.compile()
        async let b: Void = first.compile()
        _ = await (a, b)
        XCTAssertEqual(handed.count, 1)
        XCTAssertEqual(handed.first?.count, 2, "what is blocked, and what is hidden")
        XCTAssertFalse(first.isWanted)
        await first.compile()
        XCTAssertEqual(handed.count, 1, "never the same version twice")

        let second = FilterLists(files: [one], folder: compiled)
        let again = await found(second)
        XCTAssertEqual(again.map(\.identifier), handed.first)
        XCTAssertFalse(second.isWanted)
    }

    func testAnOlderVersionStaysAtWorkUntilTheNewOneIsReady() async throws {
        let old = FilterLists(files: [try file("one.txt", version: "1", "||ads.example^\n##.ad-box")], folder: compiled)
        _ = await found(old)
        await old.compile()
        let before = old.state.names
        let store = try XCTUnwrap(WKContentRuleListStore(url: compiled))
        let marker = ##"[{"trigger":{"url-filter":"x"},"action":{"type":"block"}}]"##
        _ = try await store.compileContentRuleList(forIdentifier: "unrelated", encodedContentRuleList: marker)
        _ = try await store.compileContentRuleList(forIdentifier: "office-shield-lists-left-1", encodedContentRuleList: marker)

        let new = FilterLists(files: [try file("one.txt", version: "2", "||ads.example^\n||more.example^\n##.ad-box")], folder: compiled)
        let atLaunch = await found(new)
        XCTAssertEqual(atLaunch.map(\.identifier), before)
        XCTAssertTrue(new.isWanted)
        await new.compile()
        XCTAssertNotEqual(new.state.names, before)
        let left = await names()
        XCTAssertEqual(left, (new.state.names + ["unrelated"]).sorted(), "the older version's go, others' stay")
    }

    func testAPartThatIsGoneMakesTheListsAnew() async throws {
        let one = try file("one.txt", version: "1", "||ads.example^\n##.ad-box")
        let first = FilterLists(files: [one], folder: compiled)
        _ = await found(first)
        await first.compile()
        let gone = try XCTUnwrap(first.state.names.last)
        try await WKContentRuleListStore(url: compiled)?.removeContentRuleList(forIdentifier: gone)

        let second = FilterLists(files: [one], folder: compiled)
        let half = await found(second)
        XCTAssertTrue(half.isEmpty)
        XCTAssertTrue(second.isWanted)
        await second.compile()
        XCTAssertEqual(second.state.names.count, 2)
    }

    /// WebKit's copy of the JSON takes no room, and the list still works, in
    /// this launch and the next.
    func testTheJSONIsGivenBackToTheDisk() async throws {
        guard try folder.resourceValues(forKeys: [.volumeSupportsSparseFilesKey]).volumeSupportsSparseFiles == true else {
            throw XCTSkip("This disk leaves no holes in files")
        }
        let many = (0..<3000).map { "||site\($0).example^" }.joined(separator: "\n")
        let one = try file("one.txt", version: "1", many + "\nexample.invalid##.from-the-lists")
        let first = FilterLists(files: [one], folder: compiled)
        _ = await found(first)
        await first.compile()
        let name = try XCTUnwrap(first.state.names.first)
        let sizes = try compiled.appendingPathComponent("ContentRuleList-\(name)")
            .resourceValues(forKeys: [.fileSizeKey, .fileAllocatedSizeKey])
        let json = FilterRules.convert([many], own: .init()).parts[0].json.utf8.count
        XCTAssertLessThan(try XCTUnwrap(sizes.fileAllocatedSize), try XCTUnwrap(sizes.fileSize) - json * 9 / 10)

        let lists = await found(FilterLists(files: [one], folder: compiled))
        XCTAssertEqual(lists.count, 2)
        let asked = Asked()
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(asked, forURLScheme: "probe")
        let web = WKWebView(frame: .zero, configuration: config)
        lists.forEach(config.userContentController.add)
        let seen = try await shown(web)
        XCTAssertEqual(seen, ["list": "none", "slot": "block"])
        _ = try await web.callAsyncJavaScript("""
            const ask = at => new Promise(done => { const i = new Image(); i.onload = i.onerror = done; i.src = at; });
            await ask('probe://site2999.example/a.png'); await ask('probe://site.example/a.png');
            """, contentWorld: .page)
        XCTAssertEqual(asked.sites, ["site.example"], "the last of the list is stopped, one beside it isn't")
    }

    /// After an update of macOS whose WebKit has another form for them.
    func testListsWebKitCantReadAnyMoreAreMadeAnew() async throws {
        let one = try file("one.txt", version: "1", (0..<3000).map { "||site\($0).example^" }.joined(separator: "\n"))
        let first = FilterLists(files: [one], folder: compiled)
        _ = await found(first)
        await first.compile()
        let old = compiled.appendingPathComponent("ContentRuleList-\(try XCTUnwrap(first.state.names.first))")
        let handle = try FileHandle(forUpdating: old)
        handle.write(Data([1, 0, 0, 0])) // The form's number, first in the file.
        try handle.close()

        let second = FilterLists(files: [one], folder: compiled)
        let none = await found(second)
        XCTAssertTrue(none.isEmpty)
        XCTAssertTrue(second.isWanted)
        await second.compile()
        let again = await found(FilterLists(files: [one], folder: compiled))
        XCTAssertEqual(again.count, 1)
    }

    // MARK: - Failing

    func testAVersionThatFailsIsLeftAloneAfterThreeGoes() async throws {
        let one = try file("one.txt", version: "1", "||ads.example^")
        // A rule of Lun's own that WebKit refuses stands for lists it can't compile.
        let bad = FilterRules.Own(last: [["trigger": ["url-filter": "(a|b)"], "action": ["type": "block"]]])
        for go in 1...3 {
            let lists = FilterLists(files: [one], folder: compiled)
            _ = await found(lists, own: bad)
            XCTAssertTrue(lists.isWanted, "go \(go)")
            lists.ready = { _ in XCTFail("nothing was compiled") }
            await lists.compile()
            XCTAssertEqual(lists.state.begun, go)
        }
        let fourth = FilterLists(files: [one], folder: compiled)
        _ = await found(fourth, own: bad)
        XCTAssertFalse(fourth.isWanted)
        await fourth.compile()
        XCTAssertEqual(fourth.state.begun, 3)
        let left = await names()
        XCTAssertEqual(left, [], "nothing half made is left")

        // The next version starts afresh.
        let next = FilterLists(files: [try file("one.txt", version: "2", "||ads.example^")], folder: compiled)
        _ = await found(next)
        XCTAssertTrue(next.isWanted)
        await next.compile()
        XCTAssertFalse(next.state.names.isEmpty)
    }

    func testALaunchThatEndedInTheMiddleCountsAsAGo() async throws {
        let one = try file("one.txt", version: "1", "||ads.example^")
        let key = try XCTUnwrap(FilterLists.key(files: [one], own: .init()))
        try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
        func leave(_ begun: Int) throws {
            try JSONEncoder().encode(FilterLists.State(next: key, begun: begun, since: Date())).write(to: compiled.appendingPathComponent("state.json"))
        }
        try leave(2)
        let third = FilterLists(files: [one], folder: compiled)
        _ = await found(third)
        XCTAssertTrue(third.isWanted)
        try leave(3)
        let fourth = FilterLists(files: [one], folder: compiled)
        _ = await found(fourth)
        XCTAssertFalse(fourth.isWanted)
    }

    func testWithoutTheFilesThereIsNothingToWaitFor() async throws {
        let lists = FilterLists(files: [folder.appendingPathComponent("none.txt")], folder: compiled)
        let none = await found(lists)
        XCTAssertTrue(none.isEmpty)
        XCTAssertFalse(lists.isWanted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: compiled.path))
    }

    // MARK: - When

    func testAQuietMoment() {
        typealias Moment = FilterLists.Moment
        let hour: TimeInterval = 3600
        XCTAssertFalse(Moment(quiet: 5, waited: 0).isGood, "somebody is typing")
        XCTAssertTrue(Moment(quiet: 30, waited: 0).isGood)
        XCTAssertTrue(Moment(quiet: 0, locked: true, waited: 0).isGood)
        XCTAssertFalse(Moment(quiet: 600, saving: true, waited: 2 * hour).isGood, "Low Power Mode")
        XCTAssertFalse(Moment(quiet: 600, hot: true, waited: 2 * hour).isGood)
        XCTAssertFalse(Moment(quiet: 1, waited: 2 * hour).isGood)
        XCTAssertTrue(Moment(quiet: 2, waited: 2 * hour).isGood, "never left alone: the next pause")
        XCTAssertFalse(Moment(quiet: 1, saving: true, waited: 25 * hour).isGood)
        XCTAssertTrue(Moment(quiet: 2, saving: true, hot: true, waited: 25 * hour).isGood, "always in Low Power Mode")
    }

    // MARK: - In Shield

    /// Pages that were open before the lists were ready get them, with the
    /// switch and the pauses as they are.
    func testListsThatComeLateReachThePagesShieldIsOnFor() async throws {
        let one = try file("one.txt", version: "1", "example.invalid##.from-the-lists")
        let store = try XCTUnwrap(WKContentRuleListStore(url: folder))
        let filters = FilterLists(files: [one], folder: compiled)
        let shield = Shield(store: store, filters: filters)
        let paused = "paused.invalid"
        shield.pause(paused, true)
        defer { shield.pause(paused, false) }
        let on = page(), off = page()
        shield.protect(on.configuration.userContentController)
        shield.protect(off.configuration.userContentController)
        shield.compile()
        try await until { !shield.lists.isEmpty }
        XCTAssertEqual(shield.lists.count, 1, "the short list first")
        shield.tune(on.configuration.userContentController, for: "example.invalid")
        shield.tune(off.configuration.userContentController, for: paused)
        var seen = try await shown(on)
        XCTAssertEqual(seen, ["list": "block", "slot": "none"])

        await filters.compile()
        XCTAssertEqual(shield.lists.map(\.identifier), filters.state.names)
        seen = try await shown(on)
        XCTAssertEqual(seen, ["list": "none", "slot": "none"])
        seen = try await shown(off)
        XCTAssertEqual(seen, ["list": "block", "slot": "block"], "paused on its site: none of it")

        // The site it is paused on, left for another.
        shield.tune(off.configuration.userContentController, for: "example.invalid")
        seen = try await shown(off)
        XCTAssertEqual(seen, ["list": "none", "slot": "none"])

        let controllers = [on, off].map(\.configuration.userContentController)
        shield.enabled = false
        shield.apply(to: controllers)
        seen = try await shown(on)
        XCTAssertEqual(seen, ["list": "block", "slot": "block"], "switched off: none of it")
        shield.enabled = true
        shield.apply(to: controllers)
        seen = try await shown(on)
        XCTAssertEqual(seen, ["list": "none", "slot": "none"])
    }

    func testListsThatComeWhileShieldIsOffWaitForTheSwitch() async throws {
        let one = try file("one.txt", version: "1", "example.invalid##.from-the-lists")
        let filters = FilterLists(files: [one], folder: compiled)
        let shield = Shield(store: try XCTUnwrap(WKContentRuleListStore(url: folder)), filters: filters)
        let web = page()
        shield.enabled = false
        shield.protect(web.configuration.userContentController)
        shield.compile()
        try await until { !shield.lists.isEmpty }
        await filters.compile()
        var seen = try await shown(web)
        XCTAssertEqual(seen, ["list": "block", "slot": "block"])
        shield.enabled = true
        shield.apply(to: [web.configuration.userContentController])
        seen = try await shown(web)
        XCTAssertEqual(seen, ["list": "none", "slot": "none"])
    }

    func testTheNextLaunchHasTheListsFromTheStart() async throws {
        let one = try file("one.txt", version: "1", "example.invalid##.from-the-lists")
        let store = try XCTUnwrap(WKContentRuleListStore(url: folder))
        let first = FilterLists(files: [one], folder: compiled)
        _ = await found(first, own: Shield.own)
        await first.compile()

        let filters = FilterLists(files: [one], folder: compiled)
        let shield = Shield(store: store, filters: filters)
        let web = page()
        shield.protect(web.configuration.userContentController)
        shield.compile()
        try await until { !shield.lists.isEmpty }
        XCTAssertEqual(shield.lists.map(\.identifier), first.state.names)
        let seen = try await shown(web)
        XCTAssertEqual(seen, ["list": "none", "slot": "none"])
        let short = await store.availableIdentifiers() ?? []
        XCTAssertFalse(short.contains { $0.hasPrefix("office-shield-") }, "the short list wasn't needed")
    }

    // MARK: - In the app

    func testTheListsAreInTheAppWithTheirLicence() throws {
        let build = try String(contentsOf: Self.root.appendingPathComponent("build.sh"), encoding: .utf8)
        let notices = try String(contentsOf: Self.root.appendingPathComponent("THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        let versions = try String(contentsOf: Self.root.appendingPathComponent("FilterLists/VERSION"), encoding: .utf8)
        for name in ["easylist.txt", "easyprivacy.txt", "LICENSE", "VERSION"] {
            XCTAssertTrue(build.contains(name), "build.sh copies \(name)")
        }
        XCTAssertTrue(notices.contains("The EasyList authors (https://easylist.to/)"))
        for (line, name) in zip(versions.split(separator: "\n"), ["easylist.txt", "easyprivacy.txt"]) {
            let version = try XCTUnwrap(line.split(separator: " ").last)
            let text = try String(contentsOf: Self.root.appendingPathComponent("FilterLists/\(name)"), encoding: .utf8)
            XCTAssertTrue(text.prefix(1024).contains("! Version: \(version)"), name)
            XCTAssertTrue(notices.contains(version), "the notices name the version of \(name)")
        }
    }

    // MARK: - Pages

    /// Which sites a page got through to.
    private final class Asked: NSObject, WKURLSchemeHandler {
        var sites: [String] = []
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            sites.append(task.request.url?.host() ?? "")
            task.didFailWithError(URLError(.fileDoesNotExist))
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }

    private func page() -> WKWebView {
        WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<3_000 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done())
    }

    /// Whether what only the lists hide, and what Lun's own rules hide too, is there.
    private func shown(_ web: WKWebView) async throws -> [String: String]? {
        let token = UUID().uuidString
        web.loadHTMLString("<body data-token='\(token)'><div id='list' class='from-the-lists'>a</div><div id='slot' class='adsbygoogle'>b</div></body>",
                           baseURL: URL(string: "https://example.invalid/"))
        let ask = """
            document.body?.dataset.token === '\(token)' && document.readyState === 'complete'
              ? Object.fromEntries(['list', 'slot'].map(id => [id, getComputedStyle(document.getElementById(id)).display])) : null
            """
        for _ in 0..<500 {
            if let seen = try? await web.evaluateJavaScript(ask) as? [String: String] { return seen }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return nil
    }
}
