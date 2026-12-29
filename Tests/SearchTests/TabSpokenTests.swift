import AppKit
import WebKit
import XCTest
@testable import Search

/// What a tab, and the heading over some, says to VoiceOver and offers there
/// (TabSpoken): its state in words, only what is so, and an action for each
/// thing on its row that can be pressed, only while it is there.
@MainActor
final class TabSpokenTests: XCTestCase {
    private var browser: Browser!
    private var oldSplitView = false
    private var oldNewTabAfterLast = false

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        oldSplitView = browser.prefs.splitView
        oldNewTabAfterLast = browser.prefs.newTabAfterLast
        browser.prefs.newTabAfterLast = false
        browser.closeAll()
    }

    override func tearDown() {
        for tab in browser?.tabs ?? [] where tab.pin != nil { browser.unpin(tab) }
        browser?.closeAll()
        browser?.prefs.splitView = oldSplitView
        browser?.prefs.newTabAfterLast = oldNewTabAfterLast
        browser = nil
        super.tearDown()
    }

    private func titles(_ told: TabSpoken) -> [String] { told.acts.map(\.title) }

    // MARK: - in words

    func testAnOrdinaryTabSaysNoMoreThanItsTitle() {
        XCTAssertEqual(TabSpoken().words, "")
        XCTAssertEqual(titles(TabSpoken()), ["Close Tab"])
    }

    func testEachStateIsSaidInWords() {
        XCTAssertEqual(TabSpoken(address: "Not secure — example.org").words, "Not secure — example.org")
        XCTAssertEqual(TabSpoken(pinned: true).words, "Pinned")
        XCTAssertEqual(TabSpoken(loading: true).words, "Loading")
        XCTAssertEqual(TabSpoken(asleep: true).words, "Asleep")
        XCTAssertEqual(TabSpoken(unread: "99+").words, "99+ unread")
        XCTAssertEqual(TabSpoken(asking: true).words, "Asking a question")
        XCTAssertEqual(TabSpoken(recording: true).words, "Recording")
        XCTAssertEqual(TabSpoken(peeked: true).words, "Peek open")
        XCTAssertEqual(TabSpoken(helper: "Opened by a script").words, "Opened by a script")
        XCTAssertEqual(TabSpoken(shy: true).words, "Private")
    }

    func testSeveralAreSaidOneAfterAnother() {
        XCTAssertEqual(TabSpoken(pinned: true, loading: true, muted: true, unread: "3").words, "Pinned, Loading, 3 unread, Muted")
    }

    /// Muted, it may be playing or not: either way it isn't heard.
    func testAMutedTabIsNotSaidToPlay() {
        XCTAssertEqual(TabSpoken(noisy: true).words, "Playing sound")
        XCTAssertEqual(TabSpoken(muted: true).words, "Muted")
        XCTAssertEqual(TabSpoken(noisy: true, muted: true).words, "Muted")
    }

    // MARK: - what is offered

    func testTheRowsButtonIsOfferedByWhatItDoes() {
        XCTAssertEqual(titles(TabSpoken(end: .close)), ["Close Tab"])
        XCTAssertEqual(titles(TabSpoken(end: .putDown)), ["Put Away"])
        XCTAssertEqual(titles(TabSpoken(pinned: true, end: .removePin)), ["Remove Pin", "Unpin"])
        XCTAssertEqual(titles(TabSpoken(pinned: true, end: .none)), ["Unpin"], "no button, nothing to press")
    }

    func testPinIsOfferedOnlyWhereThereIsSomethingToPin() {
        XCTAssertEqual(titles(TabSpoken(pin: "Pin")), ["Close Tab", "Pin"])
        XCTAssertEqual(titles(TabSpoken(pin: "Pin Split View")), ["Close Tab", "Pin Split View"])
        XCTAssertEqual(titles(TabSpoken(pinned: true, end: .putDown, strayed: true)), ["Put Away", "Unpin", "Back to Pinned Page"])
    }

    func testMuteIsOfferedOnlyWithSomethingToMute() {
        XCTAssertEqual(TabSpoken(noisy: true).acts, [.end(.close), .mute(true)])
        XCTAssertEqual(titles(TabSpoken(noisy: true)), ["Close Tab", "Mute Tab"])
        XCTAssertEqual(TabSpoken(muted: true).acts, [.end(.close), .mute(false)])
        XCTAssertEqual(titles(TabSpoken(noisy: true, muted: true)), ["Close Tab", "Unmute Tab"])
    }

    func testTheCameraAndTheMicrophoneArePausedAndResumed() {
        let live = TabSpoken(capture: Tab.Capture(camera: .active, microphone: .active))
        XCTAssertEqual(live.words, "Using the camera, Using the microphone")
        XCTAssertEqual(titles(live), ["Close Tab", "Pause Camera", "Pause Microphone"])
        let paused = TabSpoken(capture: Tab.Capture(camera: .muted))
        XCTAssertEqual(paused.words, "Camera paused")
        XCTAssertEqual(titles(paused), ["Close Tab", "Resume Camera"])
    }

    func testARefusedPopupIsOfferedAsItsSignOffersIt() {
        let one = BlockedPopup(url: URL(string: "https://www.example.org/first"))
        let two = BlockedPopup(url: URL(string: "https://example.org/second"))
        let script = BlockedPopup(url: URL(string: "javascript:alert(1)"))
        XCTAssertEqual(TabSpoken(blocked: [one]).words, "Pop-up blocked")
        let told = TabSpoken(blocked: [one, two, script], popups: BlockedPopups.allowing("example.org", shy: false))
        XCTAssertEqual(told.words, "3 pop-ups blocked")
        XCTAssertEqual(titles(told), ["Close Tab", "Open example.org/second", "Open example.org/first",
                                      "Always Allow Pop-ups from example.org"], "newest first, and never a script")
    }

    func testATranslationIsSaidAndCanBeTakenBack() {
        let done = TabSpoken(translation: TranslationMark(from: "fr", to: "en", phase: .done), always: "Always translate French")
        XCTAssertEqual(done.words, "Translated from French")
        XCTAssertEqual(titles(done), ["Close Tab", "Show Original", "Always translate French"])
        let failed = TabSpoken(translation: TranslationMark(from: nil, to: "en", phase: .failed("It didn't work.")))
        XCTAssertEqual(failed.words, "It didn't work.")
        XCTAssertEqual(titles(failed), ["Close Tab", "Try Again"])
        let never = TabSpoken(translation: TranslationMark(from: "en", to: "en", phase: .failed("This page is already in English.")))
        XCTAssertEqual(titles(never), ["Close Tab"], "asking again would say the same")
    }

    // MARK: - read off a tab

    private func tab(_ name: String, shy: Bool = false, bench: Bool = false) -> Tab {
        let tab = Tab(shy: shy, bench: bench)
        tab.restore(url: URL(string: "about:blank#\(name)")!, title: name)
        return tab
    }

    private func told(_ tab: Tab, end: RowEnd? = nil) -> TabSpoken {
        TabSpoken(tab, in: browser, end: end, rest: nil, unread: nil, asking: false, peeked: false)
    }

    func testATabAsleepIsSaidToBe() {
        let (front, behind) = (tab("front"), tab("behind"))
        browser.showRow([front, behind], active: front.id)
        XCTAssertEqual(told(behind).words, "Asleep")
        XCTAssertEqual(titles(told(behind)), ["Close Tab", "Pin"])
        behind.mutedByHand = true
        XCTAssertEqual(told(behind).words, "Asleep, Muted")
        XCTAssertEqual(titles(told(behind)), ["Close Tab", "Pin", "Unmute Tab"])
    }

    func testAPinPutDownOffersWhatItsShapeDoes() {
        let (pin, front) = (tab("pin"), tab("front"))
        browser.showRow([pin, front], active: front.id)
        browser.pin(pin, listed: true)
        browser.select(front)
        XCTAssertEqual(told(pin).words, "Pinned, Asleep")
        // Its row has a cross that removes it; a square has nothing to press.
        XCTAssertEqual(titles(told(pin, end: .removePin)), ["Remove Pin", "Unpin"])
        XCTAssertEqual(titles(told(pin)), ["Unpin"])
        pin.restore(url: URL(string: "about:blank#elsewhere")!, title: "elsewhere")
        XCTAssertTrue(titles(told(pin)).contains("Back to Pinned Page"))
    }

    func testAPrivateTabCannotBePinnedAndAScriptsSaysSo() {
        let (front, shy, script) = (tab("front"), tab("shy", shy: true), tab("script", bench: true))
        browser.showRow([front, shy, script], active: front.id)
        XCTAssertEqual(told(shy).words, "Asleep, Private")
        XCTAssertEqual(titles(told(shy)), ["Close Tab"])
        XCTAssertEqual(told(script).words, "Asleep, Opened by a script")
    }

    func testAPairIsPinnedWhole() {
        browser.prefs.splitView = true
        let (left, right, loose) = (tab("left"), tab("right"), tab("loose"))
        browser.showRow([left, right, loose], active: left.id)
        browser.pair(right, with: left, onLeft: false)
        XCTAssertTrue(titles(told(left)).contains("Pin Split View"))
        XCTAssertTrue(titles(told(loose)).contains("Pin"))
        XCTAssertFalse(titles(told(loose)).contains("Pin Split View"))
    }

    // MARK: - headings

    /// A group and a pin folder look and fold much alike: said apart (#1950).
    func testAHeadingSaysWhatItIsAndWhetherItIsOpen() {
        XCTAssertEqual(SpokenHeading.words(.group, folded: false), "Group, Expanded")
        XCTAssertEqual(SpokenHeading.words(.group, folded: true), "Group, Collapsed")
        XCTAssertEqual(SpokenHeading.words(.folder, folded: false), "Folder, Expanded")
        XCTAssertEqual(SpokenHeading.words(.folder, folded: true), "Folder, Collapsed")
    }
}
