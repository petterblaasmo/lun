import AppKit
import Darwin
import Foundation
import SwiftUI
import WebKit
import XCTest
@testable import Search

private typealias BrowserTab = Search.Tab

@MainActor
final class DownloadLifecycleTests: XCTestCase {
    private var browser: Browser!
    private var fixture: LocalDownloadServer!
    private var downloadFolder: URL!
    private var window: NSWindow!
    private var page: BrowserTab?

    override class func setUp() {
        // Browser settings, history, WebKit data, and files live in this
        // process-specific test world, never in the user's Search profile.
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        fixture = try LocalDownloadServer()
        browser = Browser(record: WindowRecord())
        browser.history.forget()
        browser.loot.forgetAll()

        downloadFolder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Search-download-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: downloadFolder, withIntermediateDirectories: true)
        browser.prefs.downloads = downloadFolder
        browser.prefs.asksWhereToSave = false

        window = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 700, height: 680),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        browser.window = window
    }

    override func tearDown() async throws {
        try? nothingShown()
        if let browser {
            for entry in browser.fetches.entries { browser.cancelDownload(entry) }
            try? await waitUntil {
                browser.fetches.entries.isEmpty && browser.downloading.isEmpty
            }
            if let page { browser.close(page) }
            browser.loot.forgetAll()
            browser.history.forget()
        }
        fixture?.stop()
        try? nothingShown()
        window?.orderOut(nil)
        window?.close()
        if let downloadFolder { try? FileManager.default.removeItem(at: downloadFolder) }
        try await super.tearDown()
    }

    func testWebKitFailureWithResumeDataResumesSameEntryAndDestination() async throws {
        let tab = try await openFixturePage()
        let entry = try await startDownload("/failure.bin", in: tab)
        try await waitUntil { entry.state == .failed }

        let originalID = entry.id
        let reason = try XCTUnwrap(entry.errorDescription)
        let destination = try XCTUnwrap(entry.destination)
        XCTAssertFalse(reason.isEmpty)
        XCTAssertTrue(entry.canResume, "WebKit should return resume data for the ranged fixture")
        XCTAssertTrue(entry.canRetry)

        if let snapshotPath = ProcessInfo.processInfo.environment["SEARCH_DOWNLOAD_SNAPSHOT"], !snapshotPath.isEmpty {
            let paused = try await startDownload("/range.bin", in: tab)
            try await waitUntil { paused.completedBytes >= 64 * 1024 && paused.destination != nil }
            browser.pauseDownload(paused)
            try await waitUntil { paused.state == .paused }
            XCTAssertTrue(paused.canResume)
            XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(paused.destination).path))

            let active = try await startDownload("/range.bin", in: tab)
            try await waitUntil { active.completedBytes >= 32 * 1024 }
            try writePanelSnapshot(to: URL(fileURLWithPath: snapshotPath))
        }

        fixture.hold("/failure.bin")
        browser.resumeDownload(entry)
        // A repeated click while WebKit is creating the resumed download must
        // not start a second attempt or replace the row.
        browser.resumeDownload(entry)
        try await waitUntil { entry.state == .downloading }
        XCTAssertEqual(entry.id, originalID)
        XCTAssertEqual(entry.destination, destination)
        fixture.letGo("/failure.bin")

        try await waitUntil {
            browser.loot.kept.contains { $0.path == destination.path }
        }
        XCTAssertFalse(browser.fetches.entries.contains { $0.id == originalID })
        XCTAssertEqual(try Data(contentsOf: destination), fixture.expectedBytes())
        XCTAssertTrue(fixture.ranges("/failure.bin").contains { Self.rangeOffset($0) > 0 })
        XCTAssertTrue(fixture.cookies("/failure.bin").allSatisfy { $0?.contains("download-session=fixture-cookie") == true })
    }

    /// The number an extension is given for a download is the file's in the
    /// list, whichever of several is done first; a failed one keeps its own.
    /// One that listens is told each one's end under that number.
    @available(macOS 15.4, *)
    func testDownloadsAtOnceKeepTheirNumbersIntoTheList() async throws {
        var told: [[String: Any]] = []
        let ear = ExtensionEar(extensionID: "saver", say: { told.append($0) }, hears: { true })
        let watch = Extensions.of(browser.profileID).downloadWatch
        watch.add(ear, waitingFor: [])
        defer { watch.remove(ear) }
        func states(_ number: Int) -> [String] {
            told.compactMap { news in
                guard let delta = news["changed"] as? [String: Any], delta["id"] as? Int == number else { return nil }
                return (delta["state"] as? [String: Any])?["current"] as? String
            }
        }

        let tab = try await openFixturePage()
        let slow = try await startDownload("/cancel.bin", in: tab)
        let failing = try await startDownload("/failure.bin", in: tab)
        let quick = try await startDownload("/range.bin", in: tab)
        let numbers = try [slow, failing, quick].map { try XCTUnwrap($0.number) }
        XCTAssertEqual(numbers, numbers.sorted())
        XCTAssertEqual(Set(numbers).count, 3)
        XCTAssertEqual(quick.profile, browser.profileID)
        try await waitUntil { browser.loot.kept.contains { $0.number == numbers[2] } && failing.state == .failed }
        XCTAssertEqual(browser.loot.kept.map(\.number), [numbers[2]])
        XCTAssertEqual(browser.loot.kept.first?.address, fixture.url("/range.bin").absoluteString)

        XCTAssertEqual(ExtensionDownload(failing)?.id, numbers[1])
        XCTAssertEqual(ExtensionDownload(failing)?.state, .interrupted)
        XCTAssertEqual(ExtensionDownload(slow)?.state, .going)
        try await waitUntil { states(numbers[1]) == ["interrupted"] && states(numbers[2]) == ["complete"] }
        browser.resumeDownload(failing)
        try await waitUntil { browser.loot.kept.contains { $0.number == numbers[1] } }
        browser.cancelDownload(slow)
        try await waitUntil { states(numbers[0]) == ["interrupted"] && states(numbers[1]).last == "complete" }
        XCTAssertEqual(told.compactMap { ($0["created"] as? [String: Any])?["id"] as? Int }, numbers)
    }

    func testPauseResumeKeepsBytesAndDestination() async throws {
        let tab = try await openFixturePage()
        fixture.hold("/range.bin")
        let entry = try await startDownload("/range.bin", in: tab)
        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }

        let originalID = entry.id
        let destination = try XCTUnwrap(entry.destination)
        browser.pauseDownload(entry)
        // The second request arrives while the first cancellation is pending.
        // It must not ask WebKit to stop twice.
        browser.pauseDownload(entry)
        try await waitUntil { entry.state == .paused }
        let pausedBytes = entry.completedBytes
        XCTAssertTrue(entry.canResume)
        XCTAssertEqual(entry.id, originalID)
        XCTAssertEqual(entry.destination, destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))

        browser.resumeDownload(entry)
        browser.resumeDownload(entry)
        try await waitUntil { entry.state == .downloading }
        // The row, the ring and Finder's bar go on from what had come in,
        // not from nothing: the first measure after the resume already
        // counts the bytes on disk.
        var ring: Double?
        let watching = browser.fetches.$fraction.sink { if let value = $0, ring == nil { ring = value } }
        try await waitUntil { entry.completedBytes > 0 && ring != nil || browser.loot.kept.contains { $0.path == destination.path } }
        watching.cancel()
        XCTAssertGreaterThanOrEqual(entry.completedBytes, pausedBytes, "the row started over after the resume")
        if let ring, entry.totalBytes > 0 {
            XCTAssertGreaterThanOrEqual(ring, Double(pausedBytes) / Double(entry.totalBytes) - 0.02, "the ring started over after the resume")
        }
        XCTAssertEqual(entry.id, originalID)
        XCTAssertEqual(entry.destination, destination)
        fixture.letGo("/range.bin")
        try await waitUntil { browser.loot.kept.contains { $0.path == destination.path } }

        XCTAssertFalse(browser.fetches.entries.contains { $0.id == originalID })
        XCTAssertEqual(try Data(contentsOf: destination), fixture.expectedBytes())
        XCTAssertTrue(fixture.ranges("/range.bin").contains { Self.rangeOffset($0) > 0 })
        XCTAssertTrue(fixture.cookies("/range.bin").allSatisfy { $0?.contains("download-session=fixture-cookie") == true })
    }

    /// Restart, When It's Done (RestartQuestion.swift): once the file is in,
    /// and not a moment before.
    func testARestartThatWaitsComesOnceTheDownloadIsIn() async throws {
        let tab = try await openFixturePage()
        _ = try await startDownload("/range.bin", in: tab)
        var answers: [Bool] = []
        let waiting = RestartWhenDone(browser.fetches, told: RestartLoss(download: true)) { answers.append($0) }
        XCTAssertEqual(answers, [])
        try await waitUntil { !answers.isEmpty }
        XCTAssertEqual(answers, [true])
        XCTAssertFalse(browser.fetches.downloading)
        XCTAssertEqual(browser.loot.kept.count, 1, "the file is listed before Lun goes")
        withExtendedLifetime(waiting) {}
    }

    /// Paused, or failed: the half that is there, and Resume, live only as
    /// long as this Lun does, so it doesn't restart over them.
    func testARestartThatWaitsIsGivenUpWhenTheDownloadDoesNotArrive() async throws {
        let tab = try await openFixturePage()
        let entry = try await startDownload("/range.bin", in: tab)
        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }
        var answers: [Bool] = []
        let waiting = RestartWhenDone(browser.fetches, told: RestartLoss(download: true)) { answers.append($0) }
        browser.pauseDownload(entry)
        try await waitUntil { entry.state == .paused && !answers.isEmpty }
        XCTAssertEqual(answers, [false])

        let failing = try await startDownload("/failure.bin", in: tab)
        let second = RestartWhenDone(browser.fetches, told: RestartLoss(download: true)) { answers.append($0) }
        try await waitUntil { failing.state == .failed && answers.count == 2 }
        XCTAssertEqual(answers, [false, false])
        withExtendedLifetime((waiting, second)) {}
    }

    /// One paused before goes with a restart too: said first, or it isn't
    /// restarted over. And never over tabs that can't be saved.
    func testARestartThatWaitsAsksAgainForWhatWasNotSaid() async throws {
        let tab = try await openFixturePage()
        let paused = try await startDownload("/range.bin", in: tab)
        try await waitUntil { paused.completedBytes >= 64 * 1024 && paused.destination != nil }
        XCTAssertFalse(RestartLoss.now.halfway)
        browser.pauseDownload(paused)
        try await waitUntil { paused.state == .paused }
        XCTAssertEqual(RestartLoss.now, RestartLoss(halfway: true))
        defer { Links.unsaved = { Disk.unsaved() } }
        var answers: [Bool] = []
        let cases: [(RestartLoss, Disk.Trouble?, Bool)] = [
            (RestartLoss(download: true), nil, false), (RestartLoss(download: true, halfway: true), nil, true),
            (RestartLoss(download: true, halfway: true, unsaved: .full), .full, false),
        ]
        for (told, unsaved, restarts) in cases {
            _ = try await startDownload("/range.bin", in: tab)
            Links.unsaved = { unsaved }
            answers = []
            let waiting = RestartWhenDone(browser.fetches, told: told) { answers.append($0) }
            try await waitUntil { !answers.isEmpty }
            XCTAssertEqual(answers, [restarts])
            withExtendedLifetime(waiting) {}
        }
    }

    func testFailureWithoutResumeDataKeepsReasonAndCanRetryFromStart() async throws {
        let tab = try await openFixturePage()
        let entry = try await startDownload("/retry.bin", in: tab)
        try await waitUntil { entry.state == .failed }

        let originalID = entry.id
        let reason = try XCTUnwrap(entry.errorDescription)
        XCTAssertFalse(reason.isEmpty)
        XCTAssertFalse(entry.canResume)
        XCTAssertTrue(entry.canRetry)

        fixture.hold("/retry.bin")
        browser.retryDownload(entry)
        XCTAssertEqual(entry.id, originalID)
        try await waitUntil { entry.state == .downloading }
        XCTAssertNil(entry.errorDescription)
        fixture.letGo("/retry.bin")
        try await waitUntil { browser.loot.kept.contains { $0.name.hasPrefix("fixture") } }

        let keep = try XCTUnwrap(browser.loot.kept.first { $0.name.hasPrefix("fixture") })
        XCTAssertEqual(try Data(contentsOf: keep.url), fixture.expectedBytes())
        XCTAssertEqual(fixture.count("/retry.bin"), 2)
        XCTAssertTrue(fixture.ranges("/retry.bin").allSatisfy { $0 == nil })
        XCTAssertTrue(fixture.cookies("/retry.bin").allSatisfy { $0?.contains("download-session=fixture-cookie") == true })
    }

    /// Downloads refused by macOS (Don't Allow at its Downloads prompt):
    /// Search's own check passes, WebKit fails with "Cannot create file" at
    /// zero KB (idea 1324). The first one asks where, once; the folder picked
    /// becomes the downloads folder; the next one goes there without asking.
    func testARefusedDownloadsFolderAsksOnceAndKeepsThePick() async throws {
        let refused = downloadFolder!
        let picked = refused.appendingPathComponent("picked", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: refused.path)
        Browser.checksFolderForTest = { _ in true }
        var asked = 0
        // Both refused before the answer: the first question holds until the
        // second download has failed too. Left to chance, the second could
        // be given its name after the folder had moved and before the first
        // one's file was there, and got the same name.
        Browser.picksForTest = { [unowned self] name, _ in
            asked += 1
            Self.hold(until: Date().addingTimeInterval(10)) { browser.fetches.entries.filter { $0.state == .failed }.count == 2 }
            return picked.appendingPathComponent(name)
        }
        defer {
            Browser.checksFolderForTest = nil; Browser.picksForTest = nil
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: refused.path)
        }

        let tab = try await openFixturePage()
        let entry = try await startDownload("/pair.bin", in: tab)
        let alongside = try await startDownload("/pair.bin", in: tab)
        try await waitUntil { browser.loot.kept.filter { $0.path.hasPrefix(picked.path) }.count == 2 }
        XCTAssertEqual(asked, 1, "two refused at once: one question")
        XCTAssertEqual(browser.prefs.downloads.standardizedFileURL, picked.standardizedFileURL)
        XCTAssertFalse(browser.fetches.entries.contains { $0.id == entry.id || $0.id == alongside.id })

        let next = try await startDownload("/pair.bin", in: tab)
        try await waitUntil { browser.loot.kept.count == 3 }
        XCTAssertEqual(asked, 1, "the folder picked is kept: not asked again")
        XCTAssertFalse(browser.fetches.entries.contains { $0.id == next.id })
        XCTAssertTrue(browser.loot.kept.allSatisfy { $0.path.hasPrefix(picked.path) })
    }

    /// The server hung up while you were choosing where to save the file: it
    /// is asked for once more, and arrives under the name picked (#1749). An
    /// extension's is still the extension's.
    @available(macOS 15.4, *)
    func testAServerThatHungUpBehindTheSavePanelIsAskedAgain() async throws {
        let picked = answersTheSavePanel(held: holdUntilHungUp(on: "/impatient.bin"))
        defer { Browser.picksForTest = nil; browser.prefs.asksWhereToSave = false }
        let extensions = Extensions.of(browser.profileID)
        defer { extensions.askedDownloads = [:]; extensions.ownDownloads["saver"] = nil }
        extensions.askedDownloads[fixture.url("/impatient.bin")] = "saver"

        let tab = try await openFixturePage()
        _ = try await startDownload("/impatient.bin", in: tab)
        try await waitUntil { browser.loot.kept.contains { $0.path == picked.path } }
        XCTAssertEqual(fixture.count("/impatient.bin"), 2)
        XCTAssertEqual(try Data(contentsOf: picked), fixture.expectedBytes())
        XCTAssertEqual(try filesSaved(), ["picked.bin"], "nothing half-written beside it")
        XCTAssertTrue(browser.fetches.entries.isEmpty)
        XCTAssertNil(extensions.askedDownloads[fixture.url("/impatient.bin")])
        XCTAssertEqual(extensions.ownDownloads["saver"], [picked.path])
    }

    func testAServerThatHangsUpEachTimeIsAskedAgainOnce() async throws {
        let picked = answersTheSavePanel(held: holdUntilHungUp(on: "/gone.bin"))
        defer { Browser.picksForTest = nil; browser.prefs.asksWhereToSave = false }
        let tab = try await openFixturePage()
        let entry = try await startDownload("/gone.bin", in: tab)
        try await waitUntil { entry.state == .failed && fixture.count("/gone.bin") == 2 }
        // Asked again is asked on the next turn (download(_:didFailWithError:)).
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(fixture.count("/gone.bin"), 2)
        XCTAssertEqual(entry.state, .failed)
        XCTAssertEqual(entry.destination, picked)
        XCTAssertEqual(try filesSaved(), ["picked.bin"])
    }

    func testAPrivateDownloadIsNotAskedForAgain() async throws {
        _ = answersTheSavePanel(held: holdUntilHungUp(on: "/impatient.bin"))
        defer { Browser.picksForTest = nil; browser.prefs.asksWhereToSave = false }
        let tab = try privateTab()
        page = tab
        window.contentView = tab.web
        tab.go(to: fixture.url("/page"))
        try await waitUntil { tab.committed == fixture.url("/page") && !tab.loading }
        _ = try await requestDownload("/impatient.bin", from: tab.web)
        try await waitUntil { browser.downloading.isEmpty }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(fixture.count("/impatient.bin"), 1)
        XCTAssertTrue(browser.fetches.entries.isEmpty)
        XCTAssertEqual(try filesSaved(), [], "what it left half-written goes")
    }

    /// WebKit waits a minute for the answer, then fails the download with
    /// the panel still up. The place picked still gets the file.
    func testADownloadThatTimedOutBehindTheSavePanelGoesWhereYouPicked() async throws {
        let failed = { [unowned self] in browser.fetches.entries.first?.state == .failed }
        let picked = answersTheSavePanel { Self.hold(until: Date().addingTimeInterval(20)) { failed() } }
        defer { Browser.picksForTest = nil; browser.prefs.asksWhereToSave = false }
        let tab = try await openFixturePage()
        _ = try await requestDownload("/silent.bin", from: tab.web, timeout: 3)
        try await waitUntil { browser.loot.kept.contains { $0.path == picked.path } }
        XCTAssertEqual(fixture.count("/silent.bin"), 2)
        XCTAssertEqual(try Data(contentsOf: picked), fixture.expectedBytes())
        XCTAssertEqual(try filesSaved(), ["picked.bin"])
        XCTAssertTrue(browser.fetches.entries.isEmpty)
    }

    func testCallingOffTheSavePanelOfADownloadThatTimedOutLeavesNoRow() async throws {
        let failed = { [unowned self] in browser.fetches.entries.first?.state == .failed }
        _ = answersTheSavePanel(with: nil) { Self.hold(until: Date().addingTimeInterval(20)) { failed() } }
        defer { Browser.picksForTest = nil; browser.prefs.asksWhereToSave = false }
        let tab = try await openFixturePage()
        _ = try await requestDownload("/silent.bin", from: tab.web, timeout: 3)
        try await waitUntil { browser.fetches.entries.isEmpty && browser.downloading.isEmpty }
        XCTAssertEqual(fixture.count("/silent.bin"), 1)
        XCTAssertEqual(try filesSaved(), [])
    }

    /// With no question to wait on, or well under way, a lost line stays
    /// failed, for Resume or Retry; and a form is never sent twice.
    func testOnlyADownloadHeldForAnAnswerIsAskedAgain() {
        let lost = URLError(.networkConnectionLost), web = WKWebView()
        var request = URLRequest(url: URL(string: "https://a.example/a.bin")!)
        let entry = FetchEntry(name: "a.bin", request: request, webView: web)
        entry.failed(lost, resumeData: nil)
        XCTAssertFalse(Browser.asksAgain(entry, lost))
        entry.answered = Date()
        XCTAssertTrue(Browser.asksAgain(entry, lost))
        XCTAssertFalse(Browser.asksAgain(entry, URLError(.cannotWriteToFile)))
        entry.answered = Date(timeIntervalSinceNow: -60)
        XCTAssertFalse(Browser.asksAgain(entry, lost), "a minute after the answer it was not the question")
        entry.answered = Date()
        let progress = Progress(totalUnitCount: 100 << 20)
        progress.completedUnitCount = 20 << 20
        entry.record(progress)
        XCTAssertFalse(Browser.asksAgain(entry, lost), "20 MB in is worth resuming, not starting over")

        request.httpMethod = "POST"
        let form = FetchEntry(name: "a.bin", request: request, webView: web)
        form.failed(lost, resumeData: nil)
        form.answered = Date()
        XCTAssertFalse(Browser.asksAgain(form, lost))
    }

    /// The first bytes and the failure together, no bytes at all, or a file
    /// whose length was not said: no measurement claimed the file, Resume
    /// said it had changed, and Retry left it beside a "fixture 2.bin"
    /// (#1749).
    func testADownloadThatFailedAtOnceStillOwnsItsFile() async throws {
        let tab = try await openFixturePage()
        for (path, resumes) in [("/instant.bin", true), ("/instant.bin", false), ("/empty.bin", false), ("/unsaid.bin", false)] {
            fixture.forget(path)
            let entry = try await startDownload(path, in: tab)
            try await waitUntil { entry.state == .failed }
            XCTAssertTrue(entry.partialFileIsOurs, "\(path), resumes: \(resumes)")
            if resumes { browser.resumeDownload(entry) } else { browser.retryDownload(entry) }
            try await waitUntil { browser.fetches.entries.isEmpty && browser.downloading.isEmpty }
            XCTAssertEqual(try filesSaved(), ["fixture.bin"], "\(path), resumes: \(resumes)")
            let file = downloadFolder.appendingPathComponent("fixture.bin")
            XCTAssertEqual(try Data(contentsOf: file), fixture.expectedBytes(), "\(path), resumes: \(resumes)")
            try FileManager.default.removeItem(at: file)
        }
    }

    func testAFilePutInThePlaceOfOneThatFailedAtOnceIsLeftAlone() async throws {
        let tab = try await openFixturePage()
        let entry = try await startDownload("/instant.bin", in: tab)
        try await waitUntil { entry.state == .failed }
        let destination = try XCTUnwrap(entry.destination)
        let theirs = Data("a file placed here after the failure".utf8)
        try theirs.write(to: destination, options: .atomic)
        browser.resumeDownload(entry)
        XCTAssertEqual(entry.state, .failed)
        XCTAssertFalse(entry.canResume)
        browser.retryDownload(entry)
        try await waitUntil { browser.fetches.entries.isEmpty && browser.downloading.isEmpty }
        XCTAssertEqual(try Data(contentsOf: destination), theirs)
        XCTAssertEqual(try filesSaved(), ["fixture 2.bin", "fixture.bin"])
    }

    /// Ask each time, answered with "picked.bin" (or as given) once `held`
    /// returns.
    private func answersTheSavePanel(with name: String? = "picked.bin", held: @escaping () -> Void) -> URL {
        browser.prefs.asksWhereToSave = true
        let picked = downloadFolder.appendingPathComponent("picked.bin")
        Browser.picksForTest = { _, _ in
            held()
            return name == nil ? nil : picked
        }
        return picked
    }

    /// As the save panel holds a download: WebKit is still heard meanwhile.
    private static func hold(until end: Date, or done: () -> Bool = { false }) {
        while Date() < end, !done() { RunLoop.current.run(mode: .modalPanel, before: Date().addingTimeInterval(0.05)) }
    }

    /// The panel up until the server has hung up on it, and a moment more for
    /// WebKit to hear of it.
    private func holdUntilHungUp(on path: String) -> () -> Void {
        { [unowned self] in
            Self.hold(until: Date().addingTimeInterval(10)) { fixture.hungUp(path) > 0 }
            Self.hold(until: Date().addingTimeInterval(0.3))
        }
    }

    private func filesSaved() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: downloadFolder.path).sorted()
    }

    /// Ask each time: the panel opens where the last file was saved (#1604),
    /// and at the downloads folder when that one is gone.
    func testAskEachTimeOpensWhereTheLastFileWasSaved() async throws {
        let first = try folder("first"), second = try folder("second")
        browser.prefs.asksWhereToSave = true
        var opened: [String] = [], pick: URL? = first
        Browser.picksForTest = { name, folder in
            opened.append(folder.lastPathComponent)
            return pick?.appendingPathComponent(name)
        }
        defer { Browser.picksForTest = nil }
        let tab = try await openFixturePage()

        _ = try await startDownload("/address.bin", in: tab)
        try await waitUntil { browser.loot.kept.count == 1 }
        pick = nil
        _ = try await requestDownload("/address.bin", from: tab.web)
        try await waitUntil { browser.downloading.isEmpty }
        pick = second
        // The button over a PDF asks the same question.
        savePDF(from: tab)
        savePDF(from: tab)
        let downloads = downloadFolder.lastPathComponent
        XCTAssertEqual(opened, [downloads, "first", "first", "second"], "a panel called off leaves the folder as it was")

        // Another launch: nothing is held but what was written down.
        XCTAssertEqual(Preferences().panelFolder(for: downloadFolder).lastPathComponent, "second")
        try FileManager.default.removeItem(at: second)
        savePDF(from: tab)
        XCTAssertEqual(opened.last, downloads, "the folder is gone")
    }

    func testAFolderPickedFromAPrivateWindowIsNotRemembered() async throws {
        let open = try folder("open"), hidden = try folder("hidden")
        browser.prefs.asksWhereToSave = true
        var opened: [String] = [], pick = open
        Browser.picksForTest = { name, folder in
            opened.append(folder.lastPathComponent)
            return pick.appendingPathComponent(name)
        }
        defer { Browser.picksForTest = nil }
        let ordinary = try await openFixturePage()
        savePDF(from: ordinary)

        let shy = try privateTab()
        window.contentView = shy.web
        shy.go(to: fixture.url("/page"))
        try await waitUntil { shy.committed == fixture.url("/page") && !shy.loading }
        pick = hidden
        _ = try await requestDownload("/private.bin", from: shy.web)
        try await waitUntil { fixture.completed("/private.bin") == 1 && browser.downloading.isEmpty }
        savePDF(from: shy)
        savePDF(from: ordinary)
        XCTAssertEqual(opened, [downloadFolder.lastPathComponent, "open", "open", "open"])
        browser.close(shy)
    }

    /// A space with a downloads folder of its own keeps its own place, and a
    /// new folder in Settings starts there.
    func testEachDownloadsFolderHasItsOwnLastPlace() throws {
        let prefs = browser.prefs, work = try folder("work"), desk = try folder("desk")
        prefs.savedLast(in: desk, for: downloadFolder)
        XCTAssertEqual(prefs.panelFolder(for: downloadFolder).standardizedFileURL, desk.standardizedFileURL)
        XCTAssertEqual(prefs.panelFolder(for: work), work)
        prefs.savedLast(in: downloadFolder, for: downloadFolder)
        XCTAssertEqual(prefs.panelFolder(for: downloadFolder), downloadFolder)
    }

    private func folder(_ name: String) throws -> URL {
        let folder = downloadFolder.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func savePDF(from tab: BrowserTab) {
        browser.webView(tab.web, saveDataToFile: Data("%PDF".utf8), suggestedFilename: "paper.pdf",
                        mimeType: "application/pdf", originatingURL: URL(string: "https://example.test/paper.pdf"))
    }

    func testDeletedSpaceTakesItsRunningDownloadWithIt() async throws {
        let tab = try await openFixturePage()
        let entry = try await startDownload("/cancel.bin", in: tab)
        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }
        let destination = try XCTUnwrap(entry.destination)
        let store = try XCTUnwrap(entry.store)
        let id = entry.id

        browser.forgetDownloads(of: store)
        try await waitUntil {
            !browser.fetches.entries.contains { $0.id == id } && browser.downloading.isEmpty
        }

        XCTAssertNil(entry.store, "a forgotten store is still kept by its row")
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    func testCancelRemovesEntryAndPartialFile() async throws {
        let tab = try await openFixturePage()
        let entry = try await startDownload("/cancel.bin", in: tab)
        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }
        let destination = try XCTUnwrap(entry.destination)
        let id = entry.id

        browser.cancelDownload(entry)
        browser.cancelDownload(entry)
        try await waitUntil {
            !browser.fetches.entries.contains { $0.id == id } && browser.downloading.isEmpty
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertTrue(browser.loot.kept.isEmpty)
    }

    /// An extension's downloads.download({url, filename}) whose address
    /// redirects, as a signed link does.
    func testANameAskedForIsKeptAcrossARedirect() async throws {
        let tab = try await openFixturePage()
        browser.namedDownloads[fixture.url("/moved.bin")] = "Invoices/march.pdf"
        _ = try await startDownload("/moved.bin", in: tab)
        try await waitUntil { !browser.loot.kept.isEmpty }
        XCTAssertEqual(fixture.count("/landed.bin"), 1)
        XCTAssertEqual(browser.loot.kept.map(\.path), [downloadFolder.appendingPathComponent("Invoices/march.pdf").path])
        XCTAssertTrue(browser.namedDownloads.isEmpty)
    }

    @available(macOS 15.4, *)
    func testWhatAnExtensionAskedGoesWithTheDownload() async throws {
        let tab = try await openFixturePage()
        let extensions = Extensions.of(browser.profileID)
        defer { extensions.askedDownloads = [:] }

        // Cancelled: nothing of it is left.
        let cancelled = fixture.url("/cancel.bin")
        browser.namedDownloads[cancelled] = "march.pdf"
        extensions.askedDownloads[cancelled] = "saver"
        let entry = try await startDownload("/cancel.bin", in: tab)
        browser.cancelDownload(entry)
        try await waitUntil { browser.fetches.entries.isEmpty && browser.downloading.isEmpty }
        XCTAssertTrue(browser.namedDownloads.isEmpty)
        XCTAssertNil(extensions.askedDownloads[cancelled])

        // Failed: still the extension's while it can be tried again, and no
        // longer once its row is taken away.
        let dropped = fixture.url("/retry.bin")
        extensions.askedDownloads[dropped] = "saver"
        let failed = try await startDownload("/retry.bin", in: tab)
        try await waitUntil { failed.state == .failed }
        XCTAssertEqual(extensions.askedDownloads[dropped], "saver")
        browser.cancelDownload(failed)
        XCTAssertNil(extensions.askedDownloads[dropped])
    }

    func testANewDownloadIsCountedOnceAndItsResumeIsNot() async throws {
        let tab = try await openFixturePage()
        // Every window shares one Fetches, so earlier tests have counted too.
        let before = browser.fetches.started
        fixture.hold("/range.bin")
        let entry = try await startDownload("/range.bin", in: tab)
        XCTAssertEqual(browser.fetches.started, before + 1, "a new download should be counted once")

        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }
        browser.pauseDownload(entry)
        try await waitUntil { entry.state == .paused }
        browser.resumeDownload(entry)
        try await waitUntil { entry.state == .downloading }
        XCTAssertEqual(browser.fetches.started, before + 1, "a resume is the same download going on")
    }

    func testARetryIsNotCountedAsANewDownload() async throws {
        let tab = try await openFixturePage()
        let before = browser.fetches.started
        let entry = try await startDownload("/retry.bin", in: tab)
        try await waitUntil { entry.state == .failed }
        XCTAssertEqual(browser.fetches.started, before + 1)

        fixture.hold("/retry.bin")
        browser.retryDownload(entry)
        try await waitUntil { entry.state == .downloading && fixture.count("/retry.bin") == 2 }
        XCTAssertEqual(browser.fetches.started, before + 1, "a retry is the same download going on")
    }

    func testAPrivateDownloadIsCountedThoughItHasNoRow() async throws {
        let tab = try privateTab()
        page = tab
        window.contentView = tab.web
        tab.go(to: fixture.url("/page"))
        try await waitUntil { tab.committed == fixture.url("/page") && !tab.loading }
        try await waitUntil { fixture.completed("/page") == 1 }

        let before = browser.fetches.started
        let download = try await requestDownload("/private.bin", from: tab.web)
        XCTAssertEqual(browser.fetches.started, before + 1, "a private download puts up the ring, so it pulses too")
        XCTAssertNil(browser.fetches.entry(for: download)?.number, "no extension hears of it")
        XCTAssertTrue(browser.fetches.entries.isEmpty)
        try await waitUntil { fixture.completed("/private.bin") == 1 && browser.downloading.isEmpty }
    }

    func testThePulseHoldsStillUnderReduceMotionAndNeverHasNoLength() {
        for light in [false, true] {
            let still = Motion.pulse(reduced: true, light: light)
            let moving = Motion.pulse(reduced: false, light: light)
            XCTAssertEqual(still.peak, 1, "Reduce Motion should leave the icon at its size (light: \(light))")
            XCTAssertGreaterThan(moving.peak, 1, "without Reduce Motion the icon should swell (light: \(light))")
            // A keyframe of no length makes a scale that is not a number, and AppKit stops the app.
            for pulse in [still, moving] {
                XCTAssertGreaterThan(pulse.up, 0, "light: \(light)")
                XCTAssertGreaterThan(pulse.down, 0, "light: \(light)")
            }
        }
    }

    func testRemovingPausedDownloadPreservesAReplacementFile() async throws {
        let tab = try await openFixturePage()
        fixture.hold("/range.bin")
        let entry = try await startDownload("/range.bin", in: tab)
        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }
        let destination = try XCTUnwrap(entry.destination)

        browser.pauseDownload(entry)
        try await waitUntil { entry.state == .paused }
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))

        let replacement = Data("a file placed here after the pause".utf8)
        try replacement.write(to: destination, options: .atomic)
        browser.cancelDownload(entry)
        try await waitUntil { !browser.fetches.entries.contains { $0.id == entry.id } }

        XCTAssertEqual(try Data(contentsOf: destination), replacement)
    }

    func testPrivateDownloadNeverEntersSharedEntriesHistoryOrCompletedList() async throws {
        let tab = try privateTab()
        page = tab
        window.contentView = tab.web
        tab.go(to: fixture.url("/page"))
        try await waitUntil { tab.committed == fixture.url("/page") && !tab.loading }
        try await waitUntil { fixture.completed("/page") == 1 }

        _ = try await requestDownload("/private.bin", from: tab.web)
        XCTAssertTrue(browser.fetches.entries.isEmpty)

        try await waitUntil {
            fixture.completed("/private.bin") == 1 && browser.downloading.isEmpty
        }
        XCTAssertTrue(browser.fetches.entries.isEmpty)
        XCTAssertTrue(browser.loot.kept.isEmpty)
        XCTAssertFalse(browser.history.everything(matching: "127.0.0.1").contains { $0.url == fixture.url("/page") })
        XCTAssertTrue(fixture.cookies("/private.bin").contains { $0?.contains("download-session=fixture-cookie") == true })
    }

    func testPDFSavedFromPrivatePageIsAnnouncedButNeverListed() async throws {
        let address = URL(string: "https://example.test/paper.pdf")
        let pdf = Data("%PDF".utf8)

        // The list is what these two stay out of, so an ordinary tab must still reach it.
        let ordinary = try await openFixturePage()
        browser.webView(ordinary.web, saveDataToFile: pdf, suggestedFilename: "kept.pdf",
                        mimeType: "application/pdf", originatingURL: address)
        XCTAssertEqual(browser.loot.kept.map(\.name), ["kept.pdf"])
        browser.loot.forgetAll()

        let shy = try privateTab()
        browser.webView(shy.web, saveDataToFile: pdf, suggestedFilename: "shy.pdf",
                        mimeType: "application/pdf", originatingURL: address)
        // Another file's line, so it waits until "Saved kept.pdf" has been read.
        try await waitUntil { browser.announcement == "Saved shy.pdf" }
        XCTAssertNil(MarkDownloadedTests.whereFrom(downloadFolder.appendingPathComponent("shy.pdf")), "a private tab's PDF said where it was from")
        XCTAssertEqual(MarkDownloadedTests.whereFrom(downloadFolder.appendingPathComponent("kept.pdf")), address.map { [$0.absoluteString] })
        XCTAssertTrue(FileManager.default.fileExists(atPath: downloadFolder.appendingPathComponent("shy.pdf").path))
        XCTAssertTrue(browser.loot.kept.isEmpty, "a private tab's PDF left its name and host in downloads.json")
        browser.close(shy)
        browser.loot.forgetAll()

        // A page in a store that isn't kept, though no private tab holds it.
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        browser.webView(WKWebView(frame: .zero, configuration: configuration), saveDataToFile: pdf,
                        suggestedFilename: "unkept.pdf", mimeType: "application/pdf", originatingURL: address)
        try await waitUntil { browser.announcement == "Saved unkept.pdf" }
        XCTAssertTrue(browser.loot.kept.isEmpty, "a PDF from a store that isn't kept was listed")
    }

    func testRowAndFinishedFileHaveTheirAddressUntilHistoryIsCleared() async throws {
        let tab = try await openFixturePage()
        let source = fixture.url("/address.bin").absoluteString
        let entry = try await startDownload("/address.bin", in: tab)
        XCTAssertEqual(entry.address, source)

        try await waitUntil { browser.loot.kept.contains { $0.address == source } }

        browser.clearHistory()
        XCTAssertEqual(browser.loot.kept.count, 1, "the file stays listed")
        XCTAssertNil(browser.loot.kept.first?.address)

        // Gone from the file too, or the next launch would offer it again.
        Disk.drain()
        let written = try JSONDecoder().decode([Keep].self, from: Data(contentsOf: Store.file("downloads.json")))
        XCTAssertEqual(written.count, 1)
        XCTAssertNil(written.first?.address)
    }

    /// As Safari marks a download: without Lun's name on it macOS asked
    /// about a file "created by the app (null)", and Get Info had no
    /// Where from.
    func testAFinishedDownloadSaysLunDownloadedItAndFromWhere() async throws {
        let tab = try await openFixturePage()
        let source = fixture.url("/marked.bin")
        // Asked for as a page asks: by a link in it.
        _ = try await tab.web.evaluateJavaScript(
            "(() => { const a = document.createElement('a'); a.href = '/marked.bin'; document.body.append(a); a.click(); return true })()")
        try await waitUntil { browser.loot.kept.contains { $0.address == source.absoluteString } }
        let file = try XCTUnwrap(browser.loot.kept.first?.url)

        let properties = try XCTUnwrap(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertEqual(properties[kLSQuarantineAgentNameKey as String] as? String, "Lun")
        XCTAssertEqual(properties[kLSQuarantineTypeKey as String] as? String, kLSQuarantineTypeWebDownload as String)
        XCTAssertEqual(MarkDownloadedTests.mark(file)?.dropFirst(2).first, "Lun")
        XCTAssertEqual(MarkDownloadedTests.whereFrom(file), [source.absoluteString, fixture.url("/page").absoluteString])
        // WebKit's own mark is still there under Lun's: the file is checked
        // when it is first opened, as before.
        XCTAssertEqual(try XCTUnwrap(MarkDownloadedTests.flags(file)) & 1, 1)
    }

    func testAPrivateDownloadSaysLunDownloadedItButNotFromWhere() async throws {
        let tab = try privateTab()
        page = tab
        window.contentView = tab.web
        tab.go(to: fixture.url("/page"))
        try await waitUntil { tab.committed == fixture.url("/page") && !tab.loading }

        _ = try await requestDownload("/private.bin", from: tab.web)
        try await waitUntil { fixture.completed("/private.bin") == 1 && browser.downloading.isEmpty }
        let file = downloadFolder.appendingPathComponent("fixture.bin")

        let properties = try XCTUnwrap(try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        XCTAssertEqual(properties[kLSQuarantineAgentNameKey as String] as? String, "Lun")
        XCTAssertEqual(properties[kLSQuarantineTypeKey as String] as? String, kLSQuarantineTypeWebDownload as String)
        XCTAssertNil(MarkDownloadedTests.whereFrom(file), "a private tab's download said where it was from")
    }

    func testADownloadPausedAcrossClearHistoryKeepsNoAddress() async throws {
        let tab = try await openFixturePage()
        fixture.hold("/range.bin")
        let entry = try await startDownload("/range.bin", in: tab)
        try await waitUntil { entry.completedBytes >= 64 * 1024 && entry.destination != nil }
        let destination = try XCTUnwrap(entry.destination)
        browser.pauseDownload(entry)
        try await waitUntil { entry.state == .paused }

        browser.clearHistory()
        XCTAssertNil(entry.address)

        fixture.letGo("/range.bin")
        browser.resumeDownload(entry)
        try await waitUntil { browser.loot.kept.contains { $0.path == destination.path } }
        XCTAssertNil(browser.loot.kept.first { $0.path == destination.path }?.address)
        XCTAssertNil(MarkDownloadedTests.whereFrom(destination), "the file said where it was from after History was cleared")
    }

    func testRightClickOnARowOffersItsAddressWhenItHasOne() async throws {
        let tab = try await openFixturePage()
        let host = NSHostingView(rootView: DownloadsPanel(browser: browser, loot: browser.loot))
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 680)
        let offscreen = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 560, height: 680),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        offscreen.isReleasedWhenClosed = false
        offscreen.contentView = host
        defer { offscreen.close() }

        let old = Keep(name: "old.zip", from: "example.test", path: "/tmp/old.zip", date: Date())
        let done = Keep(name: "done.zip", from: "example.test", path: "/tmp/done.zip", date: Date(),
                        address: "https://example.test/done.zip")
        browser.loot.add(old)
        browser.loot.add(done)
        try await waitUntil { rowMenus(in: host) == [["Copy Address"]] }

        // Only the file listed before addresses were noted is left: no menu.
        browser.loot.forget(done)
        try await waitUntil { rowMenus(in: host).isEmpty }

        let running = try await startDownload("/cancel.bin", in: tab)
        try await waitUntil { rowMenus(in: host) == [["Copy Address"]] }
        browser.cancelDownload(running)
    }

    /// A private tab's PDF isn't listed at all (see the test above), so
    /// its address can't be either.
    func testSavedPDFKeepsItsAddress() async throws {
        let address = URL(string: "https://example.test/paper.pdf")
        let tab = try await openFixturePage()
        browser.webView(tab.web, saveDataToFile: Data("%PDF".utf8), suggestedFilename: "paper.pdf",
                        mimeType: "application/pdf", originatingURL: address)
        XCTAssertEqual(browser.loot.kept.first?.address, address?.absoluteString)
    }

    /// A private tab in the browser's own column, whose downloads it counts.
    /// Not open(_:from:) a private tab, which now puts it in a private
    /// window of its own, shown (#352).
    private func privateTab() throws -> BrowserTab {
        browser.openShy(URL(string: "about:blank")!)
        let tab = try XCTUnwrap(browser.active)
        XCTAssertTrue(tab.shy)
        return tab
    }

    private func openFixturePage() async throws -> BrowserTab {
        let tab = browser.open(URL(string: "about:blank")!, foreground: true)
        page = tab
        window.contentView = tab.web
        tab.go(to: fixture.url("/page"))
        try await waitUntil { tab.committed == fixture.url("/page") && !tab.loading }
        try await waitUntil { fixture.completed("/page") == 1 }
        return tab
    }

    private func startDownload(_ path: String, in tab: BrowserTab) async throws -> FetchEntry {
        // The entry as the download starts: one that fails at once is out of
        // `running` by the time this goes on, on a busy Mac.
        let (_, entry) = await startedDownload(path, from: tab.web)
        return try XCTUnwrap(entry)
    }

    private func requestDownload(_ path: String, from webView: WKWebView, timeout: TimeInterval = 60) async throws -> WKDownload {
        await startedDownload(path, from: webView, timeout: timeout).download
    }

    private func startedDownload(_ path: String, from webView: WKWebView,
                                 timeout: TimeInterval = 60) async -> (download: WKDownload, entry: FetchEntry?) {
        let request = URLRequest(url: fixture.url(path), timeoutInterval: timeout)
        return await withCheckedContinuation { continuation in
            webView.startDownload(using: request) { download in
                // WebKit requires the delegate before this callback returns.
                // Attaching after await leaves a scheduling gap in which the
                // destination or failure callback can be lost on a cold runner.
                self.browser.keep(download, from: webView)
                continuation.resume(returning: (download, self.browser.fetches.entry(for: download)))
            }
        }
    }

    /// What a right-click offers anywhere down the panel: the question AppKit
    /// asks when the button goes down, without a menu coming up.
    private func rowMenus(in host: NSView) -> Set<[String]> {
        host.layoutSubtreeIfNeeded()
        return Set(stride(from: 0, to: host.bounds.height, by: 10).compactMap { y -> [String]? in
            let event = NSEvent.mouseEvent(
                with: .rightMouseDown, location: NSPoint(x: host.bounds.midX, y: y), modifierFlags: [], timestamp: 0,
                windowNumber: host.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            return event.flatMap { host.menu(for: $0) }?.items.map(\.title)
        })
    }

    private func writePanelSnapshot(to destination: URL) throws {
        let host = NSHostingView(rootView: DownloadsPanel(browser: browser, loot: browser.loot))
        host.frame = NSRect(x: 0, y: 0, width: 560, height: 680)
        let snapshotWindow = NSWindow(
            contentRect: NSRect(x: -20000, y: -20000, width: 560, height: 680),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        snapshotWindow.isReleasedWhenClosed = false
        snapshotWindow.contentView = host
        snapshotWindow.displayIfNeeded()
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw SnapshotError.couldNotRender
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw SnapshotError.couldNotEncode
        }
        try data.write(to: destination, options: .atomic)
        snapshotWindow.close()
    }

    /// These tests never put a window in, nor bring the app forward: one
    /// that did would be on someone's screen. It fails the test, and
    /// everything is put away at once.
    private func nothingShown(file: StaticString = #filePath, line: UInt = #line) throws {
        let shown = NSApp.windows.filter(\.isVisible)
        guard !shown.isEmpty || NSApp.isActive else { return }
        for window in NSApp.windows { window.orderOut(nil); window.close() }
        NSApp.hide(nil)
        XCTFail("a window was shown or the app came forward: \(shown)", file: file, line: line)
        throw WaitError.timedOut
    }

    // Hosted runners initialize WebKit services from a clean image.
    // Preserve the state assertions with a larger bounded CI deadline.
    private func waitUntil(
        timeout: TimeInterval = ProcessInfo.processInfo.environment["CI"] == "true" ? 60 : 15,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try nothingShown(file: file, line: line)
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let entries = browser.fetches.entries.map { "\($0.name): \($0.state), \($0.completedBytes) bytes" }
        XCTFail("Timed out waiting for the download state; entries: \(entries); completed: \(browser.loot.kept.map(\.name))", file: file, line: line)
        throw WaitError.timedOut
    }

    private static func rangeOffset(_ header: String?) -> Int {
        guard let header, let equals = header.firstIndex(of: "="), let dash = header.firstIndex(of: "-") else { return 0 }
        return Int(header[header.index(after: equals)..<dash]) ?? 0
    }

    private enum WaitError: Error { case timedOut }
    private enum SnapshotError: Error { case couldNotRender, couldNotEncode }
}
