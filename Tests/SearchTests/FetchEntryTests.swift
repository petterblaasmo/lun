import AppKit
import Combine
import Foundation
import WebKit
import XCTest
@testable import Search

@MainActor
final class FetchEntryTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
    }

    func testCopyAddressOffersOnlyWhatAnotherAppCanFetch() {
        func address(_ text: String) -> String? { Keep.address(of: URL(string: text)) }

        // A signed link only works exactly as it was asked.
        let signed = "https://cdn.example.test/a%20b.zip?x-amz-signature=a%2Fb+c&y=1#part"
        XCTAssertEqual(address(signed), signed)
        XCTAssertEqual(address("http://example.test/a.zip"), "http://example.test/a.zip")
        XCTAssertEqual(address("https://me:made-up@example.test/a.zip"), "https://example.test/a.zip")

        XCTAssertNil(address("blob:https://example.test/1234"))
        XCTAssertNil(address("data:text/plain,hello"))
        XCTAssertNil(address("file:///tmp/a.zip"))
        XCTAssertNil(Keep.address(of: nil))
        XCTAssertNil(FetchEntry(name: "a.zip", request: nil, webView: nil).address)
    }

    func testAListWrittenBeforeAddressesStillReads() throws {
        let written = #"[{"name":"a.zip","from":"example.test","path":"/tmp/a.zip","date":0}]"#
        let list = try JSONDecoder().decode([Keep].self, from: Data(written.utf8))
        XCTAssertEqual(list.first?.name, "a.zip")
        XCTAssertNil(list.first?.address)
    }

    func testAnAddressSurvivesTheListsFile() throws {
        let keep = Keep(name: "a.zip", from: "example.test", path: "/tmp/a.zip", date: Date(timeIntervalSince1970: 0),
                        address: "https://example.test/a.zip")
        let read = try JSONDecoder().decode(Keep.self, from: JSONEncoder().encode(keep))
        XCTAssertEqual(read, keep)
    }

    func testFailedResumeDataAllowsResumeWithoutOriginalRequest() async throws {
        let webView = makeWebView()
        let entry = FetchEntry(name: "archive.zip", request: nil, webView: webView)
        entry.failed(NSError(domain: "DownloadFixture", code: 1), resumeData: Data([1, 2, 3]))

        XCTAssertEqual(entry.state, .failed)
        XCTAssertTrue(entry.canResume)
        XCTAssertFalse(entry.canRetry)
        XCTAssertEqual(try XCTUnwrap(Fetches().beginResume(entry)?.resumeData), Data([1, 2, 3]))
    }

    func testAFileThatCannotBeCreatedOffersRetryNotResume() async throws {
        let webView = makeWebView()
        let request = URLRequest(url: URL(string: "https://example.test/archive.zip")!)
        let entry = FetchEntry(name: "archive.zip", request: request, webView: webView)
        entry.failed(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotCreateFile), resumeData: Data([1, 2, 3]))

        XCTAssertEqual(entry.state, .failed)
        XCTAssertFalse(entry.canResume)
        XCTAssertTrue(entry.canRetry)
    }

    func testADownloadThatStopsMovingSaysStalledUntilBytesComeAgain() async throws {
        let entry = FetchEntry(name: "archive.zip", request: nil, webView: makeWebView())
        entry.stallAfter = 0.05
        let progress = Progress(totalUnitCount: 100)
        progress.completedUnitCount = 10
        entry.record(progress, trackFile: false)
        XCTAssertFalse(entry.stalled)

        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(entry.stalled)

        progress.completedUnitCount = 20
        entry.record(progress, trackFile: false)
        XCTAssertFalse(entry.stalled)
    }

    func testAStalledDownloadThatFailsIsNoLongerStalled() async throws {
        let entry = FetchEntry(name: "archive.zip", request: nil, webView: makeWebView())
        entry.stallAfter = 0.05
        let progress = Progress(totalUnitCount: 100)
        progress.completedUnitCount = 10
        entry.record(progress, trackFile: false)
        entry.failed(NSError(domain: "DownloadFixture", code: 1), resumeData: nil)

        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(entry.stalled)
    }

    func testPauseWithoutResumeDataBecomesRetryableWithVisibleReason() async throws {
        let webView = makeWebView()
        let request = URLRequest(url: URL(string: "https://example.test/archive.zip")!)
        let entry = FetchEntry(name: "archive.zip", request: request, webView: webView)

        entry.stopped(.pause, data: nil)

        XCTAssertEqual(entry.state, .failed)
        XCTAssertFalse(entry.canResume)
        XCTAssertTrue(entry.canRetry)
        XCTAssertTrue(try XCTUnwrap(entry.errorDescription).contains("doesn't let this download pause"))
    }

    func testACancelInFlightRedrawsTheRow() {
        let entry = FetchEntry(name: "archive.zip", request: nil, webView: nil)
        _ = entry.preparingToStop(.pause)
        XCTAssertEqual(entry.stopping, "Pausing…")
        var redraws = 0
        let watching = entry.objectWillChange.sink { redraws += 1 }

        // What upgradeStopToCancel does when Cancel is pressed mid-pause.
        entry.pendingStop = .cancel

        XCTAssertEqual(redraws, 1)
        XCTAssertEqual(entry.stopping, "Cancelling…")
        watching.cancel()
    }

    func testCancelSaysCancellingWhileItStops() {
        let entry = FetchEntry(name: "archive.zip", request: nil, webView: nil)
        _ = entry.preparingToStop(.cancel)
        XCTAssertEqual(entry.state, .pausing)
        XCTAssertEqual(entry.stopping, "Cancelling…")
    }

    func testBeginResumeRejectsDuplicateActionWhileWebKitStarts() async throws {
        let webView = makeWebView()
        let entry = FetchEntry(name: "archive.zip", request: nil, webView: webView)
        entry.failed(NSError(domain: "DownloadFixture", code: 1), resumeData: Data([1]))
        let fetches = Fetches()

        let first = try XCTUnwrap(fetches.beginResume(entry))

        XCTAssertTrue(fetches.accepts(first))
        XCTAssertNil(fetches.beginResume(entry))
    }

    func testRemovingPendingStartInvalidatesItsCallback() async throws {
        let webView = makeWebView()
        let request = URLRequest(url: URL(string: "https://example.test/archive.zip")!)
        let entry = FetchEntry(name: "archive.zip", request: request, webView: webView)
        entry.failed(NSError(domain: "DownloadFixture", code: 1), resumeData: nil)
        let fetches = Fetches()
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("retry.zip")
        let start = try XCTUnwrap(fetches.beginRetry(entry, destination: { target }))

        XCTAssertTrue(fetches.accepts(start))
        fetches.removeStarting(entry)

        XCTAssertFalse(fetches.accepts(start))
        XCTAssertNil(entry.request)
        XCTAssertNil(entry.webView)
    }

    /// A download that ended before it was measured takes the file at its
    /// place for its own only when it can be nobody else's (#1749).
    func testAnUnmeasuredDownloadClaimsOnlyTheFileItBegan() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Search-claims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let lost = URLError(.networkConnectionLost)

        /// Received `received`, `there` bytes on disk, made `made` seconds
        /// from now: whether taking the row away takes the file.
        func goes(_ name: String, received: Int64, there: Int, made: TimeInterval = 0, _ error: Error? = lost, before: Bool = false) throws -> Bool {
            let file = folder.appendingPathComponent(name)
            func write() throws {
                try Data(count: there).write(to: file)
                try FileManager.default.setAttributes([.creationDate: Date(timeIntervalSinceNow: made)], ofItemAtPath: file.path)
            }
            let entry = FetchEntry(name: name, request: nil, webView: nil)
            if before { try write() }
            entry.reached(file)
            if !before { try write() }
            let progress = Progress(totalUnitCount: 100_000)
            progress.completedUnitCount = received
            entry.recordTerminal(progress, error: error)
            entry.discardOwnedPartialFile()
            return !FileManager.default.fileExists(atPath: file.path)
        }

        XCTAssertTrue(try goes("its own", received: 1000, there: 1000))
        XCTAssertTrue(try goes("stopped", received: 1000, there: 1000, nil))
        XCTAssertTrue(try goes("empty", received: 0, there: 0))
        XCTAssertFalse(try goes("there before", received: 1000, there: 1000, before: true))
        XCTAssertFalse(try goes("another size", received: 1000, there: 999))
        XCTAssertFalse(try goes("older, moved in", received: 1000, there: 1000, made: -3600))
        XCTAssertFalse(try goes("in WebKit's way", received: 0, there: 0, URLError(.cancelled)))
        XCTAssertFalse(try goes("refused", received: 0, there: 0, URLError(.cannotCreateFile)))
    }

    /// An exFAT or FAT drive numbers a file only with its first byte: the
    /// empty one macOS showed a moment before is the same file.
    func testAFileOnAnExternalDriveKeepsItsIdentityPastItsFirstByte() {
        let made = Date()
        func version(_ inode: UInt64, _ size: UInt64, volume: UInt64 = 1, made: Date? = made) -> FetchEntry.PartialFileVersion {
            .init(volume: volume, inode: inode, size: size, modified: Date(), created: made)
        }
        let empty = version(18_446_744_073_709_551_612, 0), begun = version(9, 1000)
        XCTAssertTrue(empty.isSameFile(as: begun))
        XCTAssertTrue(begun.isSameFile(as: version(9, 2000)))
        XCTAssertFalse(begun.isSameFile(as: version(10, 2000)), "another file put there")
        XCTAssertFalse(empty.isSameFile(as: version(9, 1000, made: made.addingTimeInterval(1))), "made later: another file")
        XCTAssertFalse(empty.isSameFile(as: version(9, 1000, volume: 2)))
        XCTAssertFalse(version(8, 0).isSameFile(as: begun), "on a Mac's own disk an empty file has its number")
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        return WKWebView(frame: .zero, configuration: configuration)
    }
}
