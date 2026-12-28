import AppKit
import XCTest
@testable import Search

/// Restart to Update asks before it stops a download or closes private tabs,
/// as ⌘Q does (RestartQuestion.swift). What happens while it waits for the
/// download is in DownloadLifecycleTests, with a real one.
@MainActor
final class RestartQuestionTests: XCTestCase {
    private var restarted = 0
    private var restarts: (@MainActor () -> Void)!
    private var privateTabsOpen: (() -> Bool)!
    private var stoppedHalfway: (() -> Bool)!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        restarted = 0
        restarts = Updater.shared.restarts
        privateTabsOpen = Browsers.privateTabsOpen
        stoppedHalfway = RestartLoss.stoppedHalfway
        Updater.shared.restarts = { [unowned self] in restarted += 1 }
        Links.downloading = { false }
        Links.unsaved = { nil }
        Browsers.privateTabsOpen = { false }
        RestartLoss.stoppedHalfway = { false }
    }

    override func tearDown() async throws {
        Updater.shared.restarts = restarts
        Links.downloading = { Shared.fetches.downloading }
        Links.unsaved = { Disk.unsaved() }
        Browsers.privateTabsOpen = privateTabsOpen
        RestartLoss.stoppedHalfway = stoppedHalfway
    }

    func testNothingToLoseRestartsAtOnce() {
        Updater.shared.relaunch()
        XCTAssertEqual(restarted, 1)
    }

    /// Return waits for the download; only a click on Restart Now stops it.
    func testADownloadIsAskedAbout() {
        Links.downloading = { true }
        relaunch { question in
            XCTAssertEqual([question.confirm, question.other, question.cancel], ["When It's Done", "Restart Now", "Cancel"])
            XCTAssertEqual(question.detail, "A download is still coming in. Restarting now stops it.")
            question.pressReturn()
        }
        XCTAssertEqual(restarted, 0)
        XCTAssertNotNil(Updater.shared.whenDone)

        // Asked again while it waits, and cancelled: it no longer does.
        relaunch { $0.pressEscape() }
        XCTAssertEqual(restarted, 0)
        XCTAssertNil(Updater.shared.whenDone)

        relaunch { $0.pressOther() }
        XCTAssertEqual(restarted, 1)
        XCTAssertNil(Updater.shared.whenDone)
    }

    /// Done while the question was up: nothing left to wait for.
    func testADownloadThatArrivedWhileAskedRestartsAtOnce() {
        Links.downloading = { true }
        relaunch { question in
            Links.downloading = { false }
            question.pressReturn()
        }
        XCTAssertEqual(restarted, 1)
        XCTAssertNil(Updater.shared.whenDone)
    }

    /// Private tabs don't come back, so Return is Cancel's.
    func testPrivateTabsAreAskedAbout() {
        Browsers.privateTabsOpen = { true }
        relaunch { question in
            XCTAssertNil(question.other)
            XCTAssertTrue(question.returnCancels)
            question.pressReturn()
        }
        XCTAssertEqual(restarted, 0)
        relaunch { $0.answer(true) }
        XCTAssertEqual(restarted, 1)
    }

    func testBothAreSaidTogether() {
        let both = RestartLoss(download: true, privateTabs: true)
        XCTAssertTrue(both.detail.contains("download"))
        XCTAssertTrue(both.detail.contains("private"))
        XCTAssertEqual(both.question().other, "Restart Now")
        XCTAssertTrue(RestartLoss().isNone)
    }

    /// A paused one can't be gone on with by the next Lun.
    func testADownloadStoppedHalfwayIsAskedAbout() {
        RestartLoss.stoppedHalfway = { true }
        relaunch { question in
            XCTAssertNil(question.other, "nothing comes in to wait for")
            XCTAssertEqual(question.detail, "A download that stopped halfway can't go on after a restart.")
            question.pressReturn()
        }
        XCTAssertEqual(restarted, 0)
        relaunch { $0.answer(true) }
        XCTAssertEqual(restarted, 1)
    }

    /// Tabs that can't be saved don't open again.
    func testWhatCantBeSavedIsAskedAbout() {
        Links.unsaved = { .full }
        relaunch { question in
            XCTAssertEqual(question.detail?.contains("The disk is full"), true)
            XCTAssertTrue(question.destructive)
            question.pressReturn()
        }
        XCTAssertEqual(restarted, 0)
        Browsers.privateTabsOpen = { true }
        relaunch { question in
            XCTAssertEqual(question.detail?.contains("Your other windows"), false)
            question.pressEscape()
        }

        // The download in while asked, and Return pressed for it: asked
        // again about what isn't saved.
        Links.downloading = { true }
        relaunch { question in
            Links.downloading = { false }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let next = (NSApp.modalWindow as? QuestionSheet)?.question
                XCTAssertNil(next?.other)
                XCTAssertEqual(next?.detail?.contains("The disk is full"), true)
                next?.pressReturn()
            }
            question.pressReturn()
        }
        XCTAssertEqual(restarted, 0)
        relaunch { $0.answer(true) }
        XCTAssertEqual(restarted, 1)
    }

    /// Restart, with the question answered as `answering` does.
    private func relaunch(_ answering: @escaping @MainActor (Question) -> Void) {
        let fallback = Timer(timeInterval: 5, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.stopModal(withCode: .abort) }
        }
        RunLoop.main.add(fallback, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let question = (NSApp.modalWindow as? QuestionSheet)?.question else { return XCTFail("Not asked") }
            answering(question)
        }
        Updater.shared.relaunch()
        XCTAssertTrue(fallback.isValid)
        fallback.invalidate()
    }
}
