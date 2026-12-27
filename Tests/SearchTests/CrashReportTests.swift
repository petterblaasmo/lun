import AppKit
import XCTest
@testable import Search

/// The report of a crash (CrashReport.swift), read from what macOS wrote and
/// made fit to send. Every report here is written by hand, about a person
/// and a Mac that don't exist: Ingrid Solbakken, account "isolbakken", on
/// "Fjellheim". None of that may come through.
@MainActor
final class CrashReportTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static let names = ["isolbakken", "Ingrid Solbakken", "Ingrid", "Solbakken", "Fjellheim.local", "Fjellheim"]
    nonisolated private static let bundle = "com.lunbrowser.lun"

    /// What macOS writes: a line about the file, and the report, as Swift
    /// hits a check that fails.
    nonisolated static func ips(
        bundle: String = bundle, process: String = "Lun", type: String = "309", platform: Int? = 1,
        captured: String = "2026-12-27 13:45:03.1234 +0100", asi: String = "", more: String = "", frames: String? = nil
    ) -> String {
        """
        {"app_name":"\(process)","timestamp":"2026-12-27 13:45:04.00 +0100","app_version":"0.6.14","slice_uuid":"0f0f0f0f-1111-2222-3333-444455556666","build_version":"312",\(platform.map { "\"platform\":\($0)," } ?? "")"bundleID":"\(bundle)","share_with_app_devs":0,"is_first_party":0,"bug_type":"\(type)","os_version":"macOS 26.6.1 (25G76)","roots_installed":0,"name":"\(process)","incident_id":"AAAAAAAA-0000-4000-8000-00000000AAAA"}
        {
          "uptime" : 86000, "procRole" : "Foreground", "version" : 2, "userID" : 502,
          "modelCode" : "Mac99,1",
          "crashReporterKey" : "99999999-8888-7777-6666-555555555555",
          "sleepWakeUUID" : "12121212-3434-5656-7878-909090909090",
          "bootSessionUUID" : "BBBBBBBB-0000-4000-8000-00000000BBBB",
          "captureTime" : "\(captured)",
          "procLaunch" : "2026-12-27 10:44:03.0000 +0100",
          "procName" : "\(process)",
          "procPath" : "/Users/isolbakken/Applications/Lun.app/Contents/MacOS/Lun",
          "parentProc" : "launchd", "coalitionName" : "\(bundle)", "deviceIdentifierForVendor" : "CCCCCCCC-0000-4000-8000-00000000CCCC",
          "exception" : {"codes":"0x0000000000000001, 0x00000001047f3a10","rawCodes":[1,4370414096],"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},
          "termination" : {"flags":0,"code":5,"namespace":"SIGNAL","indicator":"Trace/BPT trap: 5","byProc":"exc handler","byPid":4242},
          \(asi)\(more)
          "faultingThread" : 1,
          "threads" : [
            {"id":11,"name":"Ingrid's thread","frames":[{"imageOffset":100,"symbol":"mach_msg2_trap","symbolLocation":8,"imageIndex":1}]},
            {"triggered":true,"id":12,"queue":"com.apple.main-thread",
             "threadState":{"x":[{"value":1,"sourceLine":0,"sourceFile":"/Users/isolbakken/secret.swift","symbol":"secret"}]},
             "frames":[\(frames ?? """
             {"imageOffset":14864,"imageIndex":0,"symbol":"main","symbolLocation":4},
             {"imageOffset":99000,"imageIndex":0,"sourceFile":"/Users/isolbakken/Code/Tab.swift","sourceLine":12},
             {"imageOffset":200,"symbol":"-[NSApplication run]","symbolLocation":368,"imageIndex":1},
             {"imageOffset":300,"imageIndex":2}
             """)]}
          ],
          "usedImages" : [
            {"source":"P","arch":"arm64","base":4370399232,"size":999,"uuid":"0f0f0f0f-1111-2222-3333-444455556666","path":"/Users/isolbakken/Applications/Lun.app/Contents/MacOS/Lun","name":"\(process)","CFBundleIdentifier":"\(bundle)"},
            {"source":"P","arch":"arm64e","base":6442450944,"size":999,"uuid":"dddddddd-1111-2222-3333-444455556666","path":"/System/Library/Frameworks/AppKit.framework/AppKit","name":"AppKit"},
            {"source":"P","arch":"arm64","base":7442450944,"size":999,"uuid":"eeeeeeee-1111-2222-3333-444455556666","path":"/Users/isolbakken/Library/isolbakken.dylib","name":"isolbakken.dylib"}
          ],
          "vmSummary" : "ReadOnly portion of Libraries: Total=1.7G /Users/isolbakken",
          "trialInfo" : {"rollouts":[],"experiments":[]}
        }
        """
    }

    private func read(_ file: String, thrown: String? = nil) throws -> CrashReport {
        try XCTUnwrap(CrashReport(file, process: "Lun", bundle: Self.bundle, names: Self.names, thrown: { _ in thrown }))
    }

    /// Nothing of the person or their Mac, wherever it stood in the file.
    private func assertClean(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        for private_ in ["isolbakken", "ingrid", "solbakken", "fjellheim", "/users", "secret", "://", ".example", "example.",
                         "99999999-8888", "12121212", "bbbbbbbb", "cccccccc-", "aaaaaaaa", "mac99", "vendor"] {
            XCTAssertFalse(text.lowercased().contains(private_), "“\(private_)” came through:\n\(text)", file: file, line: line)
        }
    }

    // MARK: - the text

    func testTheTextHoldsWhatIsNeededAndNothingElse() throws {
        let report = try read(Self.ips()).report(chip: "Apple M4 Pro")
        XCTAssertEqual(report.text, """
            What were you doing?


            Lun 0.6.14, build 312
            macOS 26.6.1 (25G76)
            Apple M4 Pro
            Closed 2026-12-27 13:45, 3 hours after it opened

            EXC_BREAKPOINT, SIGTRAP
            Trace/BPT trap: 5

            Thread 1, com.apple.main-thread
            0 Lun 0x1047f3a10 0x1047f0000 + 14864
            1 Lun 0x1048082b8 0x1047f0000 + 99000
            2 AppKit -[NSApplication run] + 368
            3 <name>.dylib + 300

            Lun arm64 0f0f0f0f-1111-2222-3333-444455556666 at 0x1047f0000
            """)
        XCTAssertEqual(report.subject, "Lun 0.6.14 closed unexpectedly (EXC_BREAKPOINT)")
        XCTAssertTrue(report.fits)
        assertClean(report.text + report.subject)
        assertClean(report.email.mailto.removingPercentEncoding ?? "")
    }

    /// The reason is written by whatever failed, and can have a page's
    /// address, a file, a name or what was typed in it.
    func testAReasonWithAPageInItSaysNothingOfThePage() throws {
        let reasons = [
            "*** -[NSURL initFileURLWithPath:]: nil for https://bank.example/konto?id=8812&name=ingrid (host bank.example)",
            "Couldn't open /Users/isolbakken/Documents/My Secret Plan.pdf",
            "Fatal error: 'try!' expression raised: Error Domain=NSCocoaErrorDomain Code=260 UserInfo={NSFilePath=/Users/isolbakken/secret.txt, NSURL=https://secret.example}",
            "Not a page: \"Ingrid's secret letter\" on fjellheim",
            "Bad value ingrid@post.example for www.secret.example, file:///Users/isolbakken/x, data:text/html,secret",
            "Search/Tab.swift:120: Fatal error: Index out of range at secret.example.",
            "sent to 192.168.10.22 and fe80::1:2:3:4 for <secret.example/path>",
        ]
        for reason in reasons {
            let quoted = String(decoding: try JSONEncoder().encode(reason), as: UTF8.self)
            let report = try read(Self.ips(asi: #""asi" : {"CoreFoundation":[\#(quoted),"abort() called"],"libsystem_c.dylib":["abort() called"]},"#))
            XCTAssertFalse(report.reasons.isEmpty)
            assertClean(report.report(chip: "Apple M4 Pro").text)
            // The same, as Lun wrote it down itself.
            assertClean(try read(Self.ips(), thrown: "NSInvalidArgumentException: " + reason).report(chip: "Apple M4 Pro").text)
        }
    }

    /// What says where to look stays.
    func testAReasonIsStillWorthReading() {
        let kept = [
            "Fatal error: Unexpectedly found nil while unwrapping an Optional value",
            "Search/Tab.swift:120: Fatal error: Index out of range",
            "NSInvalidArgumentException: -[__NSCFString count]: unrecognized selector sent to instance 0x600001",
            "NSRangeException: *** -[__NSArrayM objectAtIndex:]: index 4 beyond bounds [0 .. 3]",
            "Trace/BPT trap: 5", "KERN_INVALID_ADDRESS at 0x0000000000000010",
            "Must be called on com.apple.main-thread by Search.Browser", "Range {0, 12} out of bounds; string length 4",
        ]
        for reason in kept { XCTAssertEqual(Scrub.words(reason, names: Self.names), reason) }
        XCTAssertEqual(Scrub.words("Couldn't load https://a.example/b now"), "Couldn't load <address> now")
        XCTAssertLessThanOrEqual(Scrub.words(String(repeating: "word ", count: 500)).count, Scrub.longest + 1)
        XCTAssertEqual(Scrub.words("one\n  two\tthree"), "one two three")
    }

    /// An exception nobody caught: where it was thrown rather than where
    /// Lun gave up on it, and its reason once, from Lun's own log.
    func testAnExceptionIsShownWhereItWasThrown() throws {
        let asi = #""asi" : {"libc++abi.dylib":["terminating due to uncaught exception of type NSException"],"libsystem_c.dylib":["abort() called"]},"#
        let back = #""lastExceptionBacktrace" : [{"imageOffset":10,"symbol":"__exceptionPreprocess","symbolLocation":164,"imageIndex":1},{"imageOffset":500,"imageIndex":0}],"#
        let log = """
            2026-12-20 09:00:00 +0000 — NSRangeException: another one
            0   CoreFoundation   0x0000000180000000 old + 1

            2026-12-27 12:45:02 +0000 — NSInvalidArgumentException: *** setObjectForKey: object cannot be nil (key: ingrid)
            0   CoreFoundation   0x0000000180000000 __exceptionPreprocess + 164
            1   Lun              0x00000001047f0000 Lun + 500

            """
        let report = try XCTUnwrap(CrashReport(Self.ips(asi: asi, more: back), process: "Lun", bundle: Self.bundle, names: Self.names,
                                               thrown: { Crashes.thrown(inText: log, at: $0) }))
        XCTAssertEqual(report.reasons, ["NSInvalidArgumentException: *** setObjectForKey: object cannot be nil (key: …)", "Trace/BPT trap: 5"])
        XCTAssertEqual(report.place, "Where the exception was thrown")
        XCTAssertEqual(report.frames.map(\.offset), [164, 500])
        assertClean(report.report(chip: "Apple M4 Pro").text)
        XCTAssertNil(Crashes.thrown(inText: log, at: Date(timeIntervalSince1970: 0)))
        // Without the log, macOS's own words for it.
        XCTAssertEqual(try read(Self.ips(asi: asi, more: back)).reasons.first, "terminating due to uncaught exception of type NSException")
    }

    /// A stack hundreds of calls deep, of names as long as Swift makes them:
    /// as many as go whole every way, and never cut in the middle.
    func testALongStackIsShortenedUntilItGoesWhole() throws {
        let deep = (0..<500).map { n in
            #"{"imageOffset":\#(n),"symbol":"$s\#(String(repeating: "LongSwiftName<æ>", count: 30))\#(n)","symbolLocation":\#(n),"imageIndex":1}"#
        }.joined(separator: ",")
        let report = try read(Self.ips(frames: deep)).report(chip: "Apple M4 Pro")
        XCTAssertTrue(report.fits)
        let shown = report.text.components(separatedBy: "\n").filter { $0.contains(" AppKit ") }
        XCTAssertGreaterThanOrEqual(shown.count, 4)
        XCTAssertLessThan(shown.count, 33)
        XCTAssertTrue(report.text.hasSuffix("at 0x1047f0000"), "the end of it is there too")
        for mail in Webmail.allCases where mail != .none { XCTAssertEqual(mail.compose(report.email), mail.compose(exactly: report.email)) }
        XCTAssertEqual(MailDraft(string: report.email.mailto)?.body, report.text)
    }

    func testTimesAreSaidShortly() {
        XCTAssertEqual([1, 40, 125, 7300, 180_000].map(CrashReport.said), ["1 second", "40 seconds", "2 minutes", "2 hours", "2 days"])
    }

    // MARK: - whose it is

    func testOnlyLunsOwnCrashesOnThisMacAreRead() {
        func reads(_ file: String) -> Bool { CrashReport(file, process: "Lun", bundle: Self.bundle) != nil }
        XCTAssertTrue(reads(Self.ips()))
        XCTAssertTrue(reads(Self.ips(platform: nil)), "written without a platform")
        XCTAssertFalse(reads(Self.ips(bundle: "com.lunbrowser.lun.dev")), "a build of one's own")
        XCTAssertFalse(reads(Self.ips(bundle: "com.apple.WebKit.WebContent", process: "com.apple.WebKit.WebContent")), "a page")
        XCTAssertFalse(reads(Self.ips(platform: 7)), "Lun for iPhone in the simulator")
        XCTAssertFalse(reads(Self.ips(type: "298")), "a hang")
        for broken in ["", "{}", "\n", "not json\nat all", String(Self.ips().prefix(900)), "{}\n{}"] { XCTAssertFalse(reads(broken)) }
    }

    private func folder(_ files: [String: String]) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("reports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("Retired"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        for (name, text) in files { try text.write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return folder
    }

    private func at(_ text: String) throws -> Date { try XCTUnwrap(CrashReport.date(text)) }

    func testTheNewestIsFoundAndOlderOnesAreNot() throws {
        let found = try folder([
            "Lun-2026-12-25-080000.ips": Self.ips(captured: "2026-12-25 08:00:00.0000 +0100"),
            "Retired/Lun-2026-12-27-134503.ips": Self.ips(),
            // Newer, and none of Lun's.
            "Lun-2026-12-27-150000.000.ips": Self.ips(platform: 7, captured: "2026-12-27 15:00:00.0000 +0100"),
            "com.apple.WebKit.WebContent-2026-12-27-160000.ips": Self.ips(bundle: "com.apple.WebKit.WebContent"),
            "Lunar-2026-12-27-170000.ips": Self.ips(bundle: "com.example.lunar"),
            "Lun-notes.ips": "x", "Lun-2026-12-27-180000.ips": "cut o",
        ])
        func newest(_ since: String) throws -> Date? {
            Crashes.newest(in: found, since: try at(since), process: "Lun", bundle: Self.bundle)?.when
        }
        let when = try at("2026-12-27 13:45:03.1234 +0100")
        XCTAssertEqual(try newest("2026-12-26 09:00:00 +0100"), when)
        XCTAssertNil(try newest("2026-12-27 14:00:00 +0100"), "from before the launch before this one")
        XCTAssertNil(Crashes.newest(in: found, since: when, process: "Lun", bundle: Self.bundle), "offered already")
        XCTAssertNil(Crashes.newest(in: found.appendingPathComponent("nowhere"), since: .distantPast, process: "Lun", bundle: Self.bundle))
        XCTAssertTrue(Crashes.named("Lun-2026-12-27-134503.ips", "Lun"))
        XCTAssertFalse(Crashes.named("Lun-2026-12-27-134503.ips.synced", "Lun"))
        XCTAssertFalse(Crashes.named("ExcUserFault_Lun-2026-12-27-134503.ips", "Lun"))
    }

    /// A test run is never shown what this Mac's own reports say.
    func testATestRunNeverLooksInTheRealFolder() {
        XCTAssertTrue(Store.testing)
        XCTAssertNil(Crashes.folder)
    }
}
