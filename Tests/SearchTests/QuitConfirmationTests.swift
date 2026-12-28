import AppKit
import XCTest
@testable import Search

@MainActor
final class QuitConfirmationTests: XCTestCase {

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// A download coming in, for every test but the first.
    override func setUp() async throws {
        _ = NSApplication.shared
        Links.downloading = { true }
        Links.unsaved = { nil }
    }

    override func tearDown() async throws {
        Links.downloading = { Shared.fetches.downloading }
        Links.unsaved = { Disk.unsaved() }
    }

    /// Lun decides: always asked, the switch gone whatever it held
    /// (RetiredSettings). Return quits when nothing is coming in.
    func testAsksEvenWithNoDownload() {
        XCTAssertNil(SettingsIndex.item("quit.confirm"))
        XCTAssertTrue(RetiredSettings.keys.contains(Preferences.confirmQuitKey))
        Links.downloading = { false }
        Store.settings.set(false, forKey: Preferences.confirmQuitKey)
        defer { Store.settings.removeObject(forKey: Preferences.confirmQuitKey) }
        XCTAssertFalse(answer("Cancel"))
        XCTAssertFalse(answer { self.press(keyCode: 53, "\u{1b}") })
        XCTAssertTrue(answer {
            let question = (NSApp.modalWindow as? QuestionSheet)?.question
            XCTAssertEqual(question?.returnCancels, false)
            XCTAssertEqual(question?.destructive, false)
            self.press(keyCode: 36, "\r")
        })
    }

    func testCancelDeclinesQuitAndCanAskAgain() {
        XCTAssertFalse(answer("Cancel"))
        XCTAssertTrue(answer("Quit"))
    }

    /// Return is Cancel's: only a click on Quit stops the download.
    func testReturnDeclinesQuit() {
        XCTAssertFalse(answer {
            let question = (NSApp.modalWindow as? QuestionSheet)?.question
            XCTAssertEqual(question?.confirm, "Quit")
            XCTAssertEqual(question?.cancel, "Cancel")
            XCTAssertEqual(question?.returnCancels, true)
            self.press(keyCode: 36, "\r")
        })
    }

    /// Tabs that can't be saved don't open again, so it says that instead, and
    /// Return keeps Lun open.
    func testWhatCantBeSavedIsAskedAbout() {
        for (trouble, coming) in [(Disk.Trouble.full, false), (.other, false), (.full, true)] {
            Links.unsaved = { trouble }
            Links.downloading = { coming }
            XCTAssertFalse(answer {
                let question = (NSApp.modalWindow as? QuestionSheet)?.question
                XCTAssertEqual(question?.detail?.contains("couldn't save your latest tabs"), true)
                XCTAssertEqual(question?.detail?.contains("disk is full"), trouble == .full)
                XCTAssertEqual(question?.detail?.contains("download"), coming)
                XCTAssertEqual(question?.detail?.contains("open again"), false)
                XCTAssertEqual(question?.destructive, true)
                self.press(keyCode: 36, "\r")
            })
            XCTAssertTrue(answer("Quit"))
        }
    }

    func testEscapeDeclinesQuit() {
        XCTAssertFalse(answer { self.press(keyCode: 53, "\u{1b}") })
    }

    func testRepeatedQuitDoesNotOpenAnotherQuestion() {
        XCTAssertFalse(answer("Cancel") {
            let window = NSApp.modalWindow
            XCTAssertFalse(Links.shouldQuit())
            XCTAssertTrue(NSApp.modalWindow === window)
        })
    }

    func testConfirmationWithoutBrowserWindowsAndOverExistingSheet() {
        XCTAssertTrue(answer("Quit"))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 400, height: 200),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                             styleMask: .titled, backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        window.beginSheet(sheet)
        XCTAssertFalse(answer("Cancel"))
        XCTAssertTrue(window.attachedSheet === sheet)
        window.endSheet(sheet)
        sheet.close()
        window.close()
    }

    private func answer(_ title: String? = nil, whileAsking: (() -> Void)? = nil) -> Bool {
        var answered = false
        let fallback = Timer(timeInterval: 2, repeats: false) { _ in
            MainActor.assumeIsolated {
                if !answered { NSApp.stopModal(withCode: .abort) }
            }
        }
        RunLoop.main.add(fallback, forMode: .common)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard let question = (NSApp.modalWindow as? QuestionSheet)?.question else { return XCTFail("No quit confirmation") }
            whileAsking?()
            guard let title else { return }
            switch title {
            case question.confirm: question.answer(true)
            case question.cancel: question.answer(false)
            default: XCTFail("No \(title) button")
            }
        }
        let result = Links.shouldQuit()
        answered = true
        XCTAssertTrue(fallback.isValid, "The native action must dismiss the confirmation")
        fallback.invalidate()
        return result
    }

    /// A key pressed in the question's own window, as the keyboard sends it.
    private func press(keyCode: UInt16, _ characters: String) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                     windowNumber: NSApp.modalWindow!.windowNumber, context: nil,
                                     characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: keyCode)!
        NSApp.sendEvent(event)
    }
}
