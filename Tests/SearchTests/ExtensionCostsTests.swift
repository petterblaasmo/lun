import AppKit
import WebKit
import XCTest
@testable import Search

/// How often an extension asks Lun for something, and when that is a loop.
final class ExtensionLedgerTests: XCTestCase {
    /// Asks evenly spread over whole seconds, and every answer that wasn't
    /// "nothing", a line for the log or a look at it, with when it came.
    private func ask(_ ledger: inout ExtensionLedger, _ each: Int, a second: Range<Int>) -> [(at: Int, step: ExtensionLedger.Step)] {
        var steps: [(at: Int, step: ExtensionLedger.Step)] = []
        for now in second {
            for one in 0..<each {
                switch ledger.asked(at: Double(now) + Double(one) / Double(each)) {
                case .nothing, .note, .look: break
                case let step: steps.append((now, step))
                }
            }
        }
        return steps
    }

    func testTheReportedLoopIsRestartedThenPaused() {
        // React Developer Tools, #1785: 461,527 in 100 seconds.
        var ledger = ExtensionLedger()
        let steps = ask(&ledger, 4_615, a: 0..<100)
        XCTAssertEqual(steps.first?.step, .restart)
        XCTAssertEqual(steps.first?.at, 14, "in its fifteenth second")
        XCTAssertEqual(steps.dropFirst().first?.step, .pause)
        XCTAssertEqual(steps.dropFirst().first?.at, 29, "half a minute in all, where it ran for a hundred seconds")
        XCTAssertEqual(ledger.pace, 4_615)
        XCTAssertGreaterThanOrEqual(ledger.passed, 2)
        XCTAssertGreaterThan(ledger.slowings, 0)
    }

    func testABurstIsNoLoopHoweverHigh() {
        // A window of 200 tabs brought back, twelve frames each, two ports a
        // frame: 4,800 asks in three seconds. Then an ask a second all day.
        var ledger = ExtensionLedger()
        XCTAssertTrue(ask(&ledger, 1_600, a: 0..<3).isEmpty)
        XCTAssertFalse(ledger.slowed(at: 3), "nor is it answered a moment later than it was")
        XCTAssertTrue(ask(&ledger, 1, a: 3..<86_400).isEmpty)
        // The same again every quarter of a minute, for an hour.
        for turn in 0..<240 {
            XCTAssertTrue(ask(&ledger, 1_600, a: (100_000 + turn * 15)..<(100_003 + turn * 15)).isEmpty, "burst \(turn)")
        }
    }

    /// A password manager with a port in every frame, and somebody who opens
    /// a heavy page every two seconds without a break: a tenth of the pace.
    func testAPasswordManagerOnAWildDayOfBrowsingStaysFarBelow() {
        var ledger = ExtensionLedger()
        // Thirty frames, two ports each, and four calls to Lun's own APIs.
        for page in 0..<1_800 {
            for one in 0..<64 {
                switch ledger.asked(at: Double(page * 2) + Double(one) / 100) {
                case .restart, .pause: return XCTFail("page \(page)")
                default: break
                }
            }
        }
        XCTAssertEqual(ledger.busiest, 320, "in ten seconds: a loop reaches that in a fifteenth of one")
        XCTAssertLessThan(ledger.busiest, ExtensionLedger.noted, "not even worth a line in the log")
    }

    func testJustUnderTheLimitIsLeftAlone() {
        var ledger = ExtensionLedger()
        XCTAssertTrue(ask(&ledger, ExtensionLedger.wild - 1, a: 0..<600).isEmpty)
        XCTAssertFalse(ledger.slowed(at: 600))
    }

    func testALoopThatDrawsBreathIsStillOne() {
        var ledger = ExtensionLedger()
        var steps: [ExtensionLedger.Step] = []
        // Three seconds of it, one without.
        for turn in 0..<20 { steps += ask(&ledger, 900, a: (turn * 4)..<(turn * 4 + 3)).map(\.step) }
        XCTAssertEqual(Array(steps.prefix(2)), [.restart, .pause])
        // Half of the time isn't.
        var other = ExtensionLedger()
        for turn in 0..<200 { XCTAssertTrue(ask(&other, 900, a: (turn * 4)..<(turn * 4 + 2)).isEmpty) }
    }

    func testAnswersAreHeldBackOnlyWhileItLasts() {
        var ledger = ExtensionLedger()
        _ = ask(&ledger, 800, a: 0..<4)
        XCTAssertFalse(ledger.slowed(at: 4))
        _ = ask(&ledger, 800, a: 4..<6)
        XCTAssertTrue(ledger.slowed(at: 6))
        XCTAssertFalse(ledger.slowed(at: 16), "quiet since")
    }

    /// It asks again as each answer comes: 900 times a second, and once a
    /// second while its answers are held back. That is the whole cure.
    func testALoopThatWaitsForItsAnswersIsCalmedByWaiting() {
        var ledger = ExtensionLedger()
        for now in 0..<3_600 {
            let each = ledger.slowed(at: Double(now)) ? 1 : 900
            XCTAssertTrue(ask(&ledger, each, a: now..<(now + 1)).isEmpty, "\(now)")
        }
        XCTAssertLessThan(ledger.asks, 3_600 * 25, "of 3,240,000 in that hour")
    }

    func testLongAfterARestartItBeginsAgain() {
        var ledger = ExtensionLedger()
        XCTAssertEqual(ask(&ledger, 2_000, a: 0..<15).map(\.step), [.restart])
        let later = Int(ExtensionLedger.again) + 60
        XCTAssertEqual(ask(&ledger, 2_000, a: later..<(later + 15)).map(\.step), [.restart], "ten good minutes: another matter")
        XCTAssertEqual(ask(&ledger, 2_000, a: (later + 60)..<(later + 75)).map(\.step), [.pause])
    }

    /// A worker that waits for nothing: tens of thousands of asks within a
    /// second or two, and then Lun hears nothing of it for good.
    func testOneThatWentSilentAfterAFloodIsRestartedThenPaused() {
        var ledger = ExtensionLedger()
        var looks: [Int] = []
        for now in 0..<2 {
            for one in 0..<15_000 where ledger.asked(at: Double(now) + Double(one) / 15_000) == .look { looks.append(now) }
        }
        XCTAssertEqual(looks, [0, 1], "one for each wild second")
        XCTAssertEqual(ledger.burst, 15_000)
        XCTAssertEqual(ledger.cutOff(at: 22), .restart)
        // An ask from a page meanwhile hides nothing of how fast it was.
        XCTAssertEqual(ledger.asked(at: 23), .nothing)
        XCTAssertEqual(ledger.burst, 15_000)
        XCTAssertEqual(ask(&ledger, 15_000, a: 25..<26).count, 0)
        XCTAssertEqual(ledger.cutOff(at: 46), .pause)
        // Nothing honest is looked at but in the second it is that busy.
        var other = ExtensionLedger()
        for now in 0..<100 {
            for _ in 0..<(ExtensionLedger.wild - 1) where other.asked(at: Double(now)) == .look { XCTFail("\(now)") }
        }
    }

    func testTheLogHearsOfItsBusiestTenSecondsOnceForEachDoubling() {
        var ledger = ExtensionLedger()
        var notes: [Int] = []
        for now in 0..<300 {
            for _ in 0..<(now < 100 ? 40 : 110) {
                if case .note(let lately) = ledger.asked(at: Double(now)) { notes.append(lately) }
            }
        }
        XCTAssertEqual(notes, [500, 1_000], "forty a second is no news; a hundred and ten is, twice")
        XCTAssertEqual(ledger.busiest, 1_100)
        XCTAssertEqual(ledger.asks, 100 * 40 + 200 * 110)
        ledger.started()
        ledger.started()
        XCTAssertEqual(ledger.starts, 2)
    }
}

/// What an extension wrote, from the head of its storage's journal.
final class ExtensionJournalTests: XCTestCase {
    private func rounds(_ rounds: UInt32, _ size: Int) throws -> UInt32 {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("journal-\(UUID())")
        defer { try? FileManager.default.removeItem(at: file) }
        var head = Data([0x37, 0x7f, 0x06, 0x82, 0, 0x2d, 0xe2, 0x18, 0, 0, 0x10, 0])
        head.append(contentsOf: withUnsafeBytes(of: rounds.bigEndian) { Array($0) })
        try (head + Data(count: size - head.count)).write(to: file)
        return ExtensionLedger.rounds(of: file)
    }

    func testItsRoundsAreRead() throws {
        XCTAssertEqual(try rounds(0x0102, 4_000), 0x0102)
        XCTAssertEqual(try rounds(9, 20), 0, "cut short: nothing said")
        XCTAssertEqual(ExtensionLedger.rounds(of: URL(fileURLWithPath: "/nowhere/at/all")), 0)
    }

    func testOnlyWhatWasWrittenSinceItWasLoadedCounts() {
        var ledger = ExtensionLedger()
        ledger.begins(at: 40)
        ledger.wrote(upTo: 40)
        XCTAssertEqual(ledger.written, 0)
        ledger.wrote(upTo: 43)
        XCTAssertEqual(ledger.written, 3 * ExtensionLedger.round)
        // Closed and opened again meanwhile: counted from nothing.
        ledger.wrote(upTo: 2)
        XCTAssertEqual(ledger.written, 5 * ExtensionLedger.round)
        ledger.wrote(upTo: 0)
        XCTAssertEqual(ledger.written, 5 * ExtensionLedger.round)
    }
}

/// What it says an extension holds: rounded, and only when it is a lot.
final class ExtensionWeightTests: XCTestCase {
    private let megabyte = ExtensionWeight.megabyte

    func testItSaysNothingOfAnOrdinaryOne() {
        XCTAssertNil(ExtensionWeight().line)
        XCTAssertNil(ExtensionWeight(scripts: 90 * megabyte, pages: 40, own: 180 * megabyte).line)
    }

    func testItSaysAHeavyOneInRoundNumbers() {
        XCTAssertEqual(ExtensionWeight(scripts: 600 * megabyte, pages: 30, own: 271 * megabyte).line, "holds about 900 MB of memory")
        XCTAssertEqual(ExtensionWeight(own: 300 * megabyte).line, "holds about 300 MB of memory")
        XCTAssertEqual(ExtensionWeight(scripts: 11 << 30, pages: 200).line, "holds about 11 GB of memory")
    }

    func testRounding() {
        XCTAssertEqual(ExtensionWeight.about(3 * megabyte), "less than 100 MB")
        XCTAssertEqual(ExtensionWeight.about(120 * megabyte), "about 100 MB")
        XCTAssertEqual(ExtensionWeight.about(949 * megabyte), "about 900 MB")
        XCTAssertEqual(ExtensionWeight.about(951 * megabyte), "about 1 GB")
        XCTAssertEqual(ExtensionWeight.about(1024 * megabyte), "about 1 GB")
        XCTAssertEqual(ExtensionWeight.about(1300 * megabyte), "about 1.3 GB")
    }

    func testWhereItGoes() {
        let weight = ExtensionWeight(scripts: 600 * megabyte, pages: 30, own: 210 * megabyte, helpers: 20 * megabyte, helping: 1)
        XCTAssertEqual(weight.parts, "Memory: about 600 MB for its scripts in 30 open pages, about 200 MB for its own pages and background, less than 100 MB in an app it runs on this Mac.")
        XCTAssertEqual(ExtensionWeight().parts, "")
    }

    func testEveryCopyAnExtensionPutsIntoAPageCounts() {
        let page = ExtensionCopies(in: 1)
        // Thirteen frames, loaded and then loaded again.
        for _ in 0..<26 { page.add(["overlay.js"], from: "a") }
        page.add(["menu.js", "menu.css"], from: "a")
        page.add(["overlay.js"], from: "b")
        XCTAssertEqual(page.counts["a"], [["overlay.js"]: 26, ["menu.js", "menu.css"]: 1])
        XCTAssertEqual(page.counts["b"], [["overlay.js"]: 1])
    }

    func testAFileIsHeldInWholePages() {
        XCTAssertEqual(ExtensionWeight.held(Data()), 0)
        XCTAssertEqual(ExtensionWeight.held(Data("let a = 1".utf8)), 16_384)
        XCTAssertEqual(ExtensionWeight.held(Data(repeating: 0x20, count: 16_385)), 32_768)
        XCTAssertEqual(ExtensionWeight.held(Data(String(repeating: "é", count: 16_000).utf8)), 16_384, "32,000 bytes in the file, a byte each in memory")
        // One character beyond those and every one of them takes two bytes.
        XCTAssertEqual(ExtensionWeight.held(Data((String(repeating: " ", count: 16_000) + "→").utf8)), 32_768)
        XCTAssertEqual(ExtensionWeight.held(Data(String(repeating: "🙂", count: 4_097).utf8)), 32_768, "two halves each")
    }
}

/// The brake on a real one: off, and nothing of the person's lost.
@available(macOS 15.4, *)
@MainActor
final class ExtensionPauseTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func install() async throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pause-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        try Data(#"{"manifest_version": 3, "name": "Looper", "version": "1", "permissions": ["storage"]}"#.utf8)
            .write(to: folder.appendingPathComponent("manifest.json"))
        let id = Crx.unpackedID(for: URL(fileURLWithPath: Crx.realPath(of: folder), isDirectory: true))
        Extensions.shared.installFolder(at: folder, confirm: false)
        for _ in 0..<750 where Extensions.shared.contexts[id] == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNotNil(Extensions.shared.contexts[id], "it loads")
        return id
    }

    func testPausedIsSwitchedOffAndTheSwitchBringsItBack() async throws {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        let id = try await install()
        defer { extensions.remove(id) }
        func item() -> Installed? { extensions.installed.first { $0.id == id } }
        extensions.setPrivate(id, true)
        extensions.setSettings(["kept": true], for: id)

        extensions.pause(id, asking: 3_000)
        XCTAssertEqual(item()?.enabled, false)
        XCTAssertEqual(item()?.paused, 3_000, "its row says why it is off")
        XCTAssertNil(extensions.contexts[id])
        XCTAssertEqual(extensions.settings(for: id)["kept"] as? Bool, true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: extensions.package(id).path))

        extensions.setEnabled(id, true)
        XCTAssertNil(item()?.paused, "tried again: nothing held against it")
        for _ in 0..<750 where extensions.contexts[id] == nil { try await Task.sleep(for: .milliseconds(20)) }
        let context = try XCTUnwrap(extensions.contexts[id], "it runs again")
        XCTAssertTrue(context.hasAccessToPrivateData, "still allowed in private tabs, as you chose")
        XCTAssertEqual(extensions.costs.ledgers[id]?.asks ?? 0, 0, "counted from nothing")
    }

    func testAListFromBeforeReadsAsNotPaused() throws {
        let before = Data(#"{"id":"a","name":"A","version":"1","enabled":false,"fromStore":true,"permissions":[]}"#.utf8)
        XCTAssertNil(try JSONDecoder().decode(Installed.self, from: before).paused)
        var item = try JSONDecoder().decode(Installed.self, from: before)
        item.paused = 1_500
        XCTAssertEqual(try JSONDecoder().decode(Installed.self, from: JSONEncoder().encode(item)).paused, 1_500, "the row says why after a relaunch, too")
    }

    /// The first release only counts and logs (ExtensionLedger.acts): goes
    /// with the constant once it is turned on.
    func testOneInALoopIsOnlyCountedForNow() async throws {
        XCTAssertFalse(ExtensionLedger.acts)
        _ = NSApplication.shared
        let extensions = Extensions.shared
        let id = try await install()
        defer { extensions.remove(id) }
        let context = extensions.contexts[id]
        // As the loop reported, up to now: restarted and then paused by it,
        // and answered slowly, were the brake on.
        let now = ProcessInfo.processInfo.systemUptime.rounded(.down)
        for second in 0..<32 {
            for one in 0..<1_500 { extensions.costs.asked(id, at: now - 31 + Double(second) + Double(one) / 1_500) }
        }
        let ledger = try XCTUnwrap(extensions.costs.ledgers[id])
        XCTAssertGreaterThanOrEqual(ledger.passed, 2, "the limit is seen")
        XCTAssertTrue(ledger.slowed(at: now), "and that it would be answered slowly")
        let start = ProcessInfo.processInfo.systemUptime
        await extensions.costs.holdBack(id)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.5, "no answer waits")
        // What would act does so in the next turn.
        try await Task.sleep(for: .milliseconds(200))
        let item = try XCTUnwrap(extensions.installed.first { $0.id == id })
        XCTAssertTrue(item.enabled)
        XCTAssertNil(item.paused)
        XCTAssertTrue(extensions.contexts[id] === context, "nor restarted")
    }

    /// Its process is looked at, as WebKit may have given it up. Enough asks
    /// for one of two seconds, should they fall on both.
    func testAPageWithTheLoopInItIsKnown() {
        let costs = ExtensionCosts(), page = WKWebView(), honest = WKWebView()
        for _ in 0..<3 * ExtensionLedger.wild { costs.asked("a", from: page) }
        for _ in 0..<39 { costs.asked("a", from: honest) }
        XCTAssertEqual(costs.loops["a"]?.allObjects, [page])
        XCTAssertNil(costs.loops["b"])
    }

    func testThePaceIsSaidInRoundNumbers() {
        XCTAssertEqual(ExtensionCosts.about(4_615), "about 5,000")
        XCTAssertEqual(ExtensionCosts.about(1_520), "about 1,500")
        XCTAssertEqual(ExtensionCosts.about(560), "about 600")
        XCTAssertEqual(ExtensionCosts.about(12_300), "about 12,000")
    }
}

/// An app that isn't there is looked for once a second, however often an
/// extension asks (ExtensionNative.Misses).
@available(macOS 15.4, *)
final class ExtensionMissesTests: XCTestCase {
    func testAMissIsRememberedForASecond() {
        let misses = ExtensionNative.Misses()
        XCTAssertNil(misses.why("a/host", at: 10))
        misses.add("a/host", "not found", at: 10)
        XCTAssertEqual(misses.why("a/host", at: 10.9), "not found")
        XCTAssertNil(misses.why("b/host", at: 10.9), "Another extension may be let in")
        XCTAssertNil(misses.why("a/host", at: 11), "Set up meanwhile, it is found")
    }

    func testNamesWithoutEndAreNotKeptWithoutEnd() {
        let misses = ExtensionNative.Misses()
        for n in 0..<ExtensionNative.Misses.most { misses.add("a/\(n)", "no", at: 1) }
        XCTAssertNotNil(misses.why("a/0", at: 1))
        misses.add("a/one more", "no", at: 1)
        XCTAssertNil(misses.why("a/0", at: 1))
        XCTAssertNotNil(misses.why("a/one more", at: 1))
    }
}
