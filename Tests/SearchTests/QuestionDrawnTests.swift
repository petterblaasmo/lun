import AppKit
import SwiftUI
import XCTest
@testable import Search

/// Lun's own questions (LunDialog.swift), in place of the system's alert:
/// the keys, the sheet they hang from, and the card drawn light and dark in
/// a borderless window far off every screen. LUN_PICTURES keeps the
/// pictures. Every name and site here is made up.
@MainActor
final class QuestionDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    private func key(_ code: UInt16, _ characters: String, to window: NSWindow) {
        window.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, characters: characters,
                                          charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!)
    }

    private func parent() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 640, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        windows.append(window)
        return window
    }

    private func sheet(on window: NSWindow) async throws -> QuestionSheet {
        for _ in 0..<100 {
            if window.attachedSheet != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        return try XCTUnwrap(window.attachedSheet as? QuestionSheet)
    }

    /// A sheet of the card's own: no frame, no ground and no shadow of the
    /// system's round it, so the corner and the shadow are Lun's.
    func testItIsASheetWithNothingOfTheSystemsRoundTheCard() async throws {
        _ = NSApplication.shared
        let window = parent()
        let question = Question("Rename Space", confirm: "Rename", fields: [.init(placeholder: "Atlas", initial: "Atlas")])
        var said: Bool?
        question.ask(over: window) { said = $0 }
        let sheet = try await sheet(on: window)
        XCTAssertTrue(sheet.styleMask.contains(.borderless))
        XCTAssertFalse(sheet.isOpaque)
        XCTAssertEqual(sheet.backgroundColor, .clear)
        XCTAssertFalse(sheet.hasShadow)
        XCTAssertGreaterThanOrEqual(sheet.frame.width, QuestionCard.width + 2 * QuestionSheet.shadowRoom)
        question.texts[0] = "Fjord"
        key(36, "\r", to: sheet)
        XCTAssertEqual(said, true)
        XCTAssertEqual(question.text, "Fjord")
        for _ in 0..<50 where window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(window.attachedSheet, "Answered, it goes")
    }

    func testEscapeCancelsAndReturnAnswers() {
        let plain = Question("Open “Atlas”?", confirm: "Open")
        plain.pressReturn()
        XCTAssertEqual(plain.answered, true)

        let cancelled = Question("Open “Atlas”?", confirm: "Open")
        cancelled.pressEscape()
        XCTAssertEqual(cancelled.answered, false)

        let guarded = Question("Delete “Atlas”?", confirm: "Delete", destructive: true, returnCancels: true)
        guarded.pressReturn()
        XCTAssertEqual(guarded.answered, false, "Return is Cancel's for a yes that can't be undone")

        let said = Question("No feed found", confirm: "OK", cancel: nil)
        said.pressEscape()
        XCTAssertEqual(said.answered, true, "Something said has nothing to cancel")
    }

    func testAnsweredOnceWhateverComesAfter() {
        var answers: [Bool] = []
        let question = Question("Remove “Atlas”?", confirm: "Remove", destructive: true)
        question.ask(over: parent()) { answers.append($0) }
        question.dismiss()
        question.answer(true)
        question.pressReturn()
        XCTAssertEqual(answers, [false])
    }

    /// Looked at, and still to be answered; answered, what was opened from
    /// it goes too.
    func testLookingAtSomethingLeavesTheQuestionUp() async throws {
        _ = NSApplication.shared
        let window = parent()
        var opened: NSWindow?
        let question = Question("staging.example can't prove who it is", confirm: "Continue Anyway", cancel: "Go Back",
                                destructive: true, returnCancels: true,
                                aside: .init(title: "Show Certificate") { sheet in
                                    let shown = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                                        styleMask: .borderless, backing: .buffered, defer: false)
                                    shown.isReleasedWhenClosed = false
                                    opened = shown
                                    sheet.beginSheet(shown) { _ in }
                                })
        var answers: [Bool] = []
        question.ask(over: window) { answers.append($0) }
        let sheet = try await sheet(on: window)
        question.aside?.show(sheet)
        for _ in 0..<100 where sheet.attachedSheet == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(sheet.attachedSheet === opened)
        XCTAssertNil(question.answered)
        XCTAssertTrue(answers.isEmpty)
        question.dismiss()
        for _ in 0..<100 where window.attachedSheet != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(window.attachedSheet)
        XCTAssertNil(opened?.sheetParent)
        XCTAssertEqual(answers, [false])
    }

    /// Each kind the app asks, drawn on the window's own grey.
    func testDrawnLightAndDark() async throws {
        _ = NSApplication.shared
        let asked: [(String, Question)] = [
            ("confirm", Question("Delete “Atlas”?",
                                 detail: "Its tabs and pins close. Your sign-ins, history and bookmarks stay.",
                                 confirm: "Delete", destructive: true)),
            ("name", Question("Rename Space", confirm: "Rename", fields: [.init(placeholder: "Atlas", initial: "Atlas")])),
            ("new-space", Question("New Space", detail: "Its own tabs. Signed in where your other spaces are, unless it starts afresh.",
                                   confirm: "Create", fields: [.init(placeholder: "Work")],
                                   check: "Start signed out, with its own cookies")),
            ("sign-in", Question("staging.example asks you to sign in", detail: "“Fjord staging”", confirm: "Sign In",
                                 fields: [.init(placeholder: "Name"), .init(placeholder: "Password", secret: true)])),
            ("feedback", Feedback.question()),
            ("certificate", Question("staging.example can't prove who it is",
                                     detail: CertificateTrouble.selfMade.says + " Someone could be reading what you send. Continue only if you know why it looks like this.",
                                     confirm: "Continue Anyway", cancel: "Go Back", destructive: true, returnCancels: true,
                                     aside: .init(title: "Show Certificate") { _ in })),
            ("download-again", SameDownload.question(about: Keep(name: "fjordkart-2026.pdf", from: "kart.example",
                                                                 path: "/made-up/Downloads/fjordkart-2026.pdf",
                                                                 date: Date(timeIntervalSinceNow: -90_000)))),
            ("page-alert", Question("kart.example", detail: "Your changes are saved.", confirm: "OK", cancel: nil)),
        ]
        for dark in [false, true] {
            for (name, question) in asked {
                let host = NSHostingView(rootView: QuestionCard(question: question).background(Palette.frame))
                XCTAssertLessThanOrEqual(host.fittingSize.width, QuestionCard.reading + 2 * QuestionSheet.shadowRoom, "\(name): its buttons fit the card")
                let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 420, height: 300),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.setContentSize(host.fittingSize)
                window.orderFrontRegardless()
                windows.append(window)
                try await Task.sleep(for: .milliseconds(300))
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                XCTAssertGreaterThan(rep.size.height, 2 * QuestionSheet.shadowRoom + 60, name)
                if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                   let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("question-\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
