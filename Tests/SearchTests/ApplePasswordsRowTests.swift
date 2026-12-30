import Combine
import XCTest
@testable import Search

/// Idea 781: on a Mac whose helper macOS stops as it starts, Connect… pressed
/// again and again must leave the Settings row as it is.
@MainActor
final class ApplePasswordsRowTests: XCTestCase {
    /// Its accounts show only while Lun fills sign-ins in: with that off, the
    /// Connect… and Connected rows, and the switch's own row, name the switch
    /// that turns it on (#997).
    func testRowsNameTheSwitchThatShowsSuggestions() throws {
        let master = try XCTUnwrap(SettingsIndex.item("passwords.save")).title
        XCTAssertTrue(try XCTUnwrap(SettingsIndex.item("passwords.apple")).detail.contains(master))
        XCTAssertTrue(ApplePasswordsCard.connectDetail(fillsPasswords: false).contains(master))
        XCTAssertTrue(ApplePasswordsCard.connectedDetail(kept: false, fillsPasswords: false).contains(master))
        XCTAssertTrue(ApplePasswordsCard.connectedDetail(kept: false, fillsPasswords: false).hasPrefix("Until Lun quits."))

        let on = ApplePasswordsCard.connectedDetail(kept: false, fillsPasswords: true)
        XCTAssertTrue(on.contains("Accounts show under sign-in boxes"))
        XCTAssertFalse(on.contains(master))
        XCTAssertFalse(ApplePasswordsCard.connectDetail(fillsPasswords: true).contains(master))
        XCTAssertTrue(ApplePasswordsCard.connectedDetail(kept: true, fillsPasswords: true).hasPrefix("Until Lun has been closed for a day"))
    }

    private func titles(of apple: ApplePasswords) -> (AnyCancellable, () -> [String]) {
        var seen: [String] = []
        let watch = Publishers.CombineLatest3(apple.$state, apple.$trouble, apple.$connecting).sink {
            seen.append(ApplePasswords.title(state: $0, trouble: $1, connecting: $2))
        }
        return (watch, { seen })
    }

    func testRepeatedConnectOnAHelperKilledAtLaunchKeepsTheRowStill() async {
        let apple = ApplePasswords(makeLink: { KilledHelper() }, entitled: false)
        await apple.connect()
        let first = apple.trouble
        XCTAssertEqual(first, "Apple's Passwords helper wouldn't run for this copy of Lun")
        XCTAssertFalse(apple.refused, "a copy without the entitlement may be tried again")
        let (watch, seen) = titles(of: apple)
        for _ in 0..<5 { await apple.connect() }
        try? await Task.sleep(nanoseconds: 50_000_000)
        watch.cancel()
        XCTAssertEqual(Set(seen()), [first!], "row titles seen: \(seen())")
    }

    func testAnEntitledCopyStoppedAtLaunchSaysSoAndIsNotRetried() async {
        var made = 0
        let apple = ApplePasswords(makeLink: { made += 1; return KilledHelper() }, entitled: true)
        await apple.connect()
        XCTAssertTrue(apple.refused)
        XCTAssertEqual(apple.state, .idle)
        XCTAssertEqual(apple.trouble, "Apple's Passwords helper isn't available to Lun on this version of macOS")
        await apple.connect()
        XCTAssertEqual(made, 1)
    }

    func testASlowStartSaysConnectingAndAWorkingHelperIsNotRefused() async {
        let slow = SlowHelper()
        let apple = ApplePasswords(makeLink: { slow }, entitled: true)
        let (watch, seen) = titles(of: apple)
        Task { await apple.connect() }
        try? await Task.sleep(nanoseconds: 1_200_000_000)
        XCTAssertEqual(apple.state, .starting)
        XCTAssertTrue(apple.connecting)
        XCTAssertEqual(seen().last, "Connecting…")
        slow.onEnd?()
        try? await Task.sleep(nanoseconds: 50_000_000)
        watch.cancel()
        XCTAssertFalse(apple.refused, "a helper that ran a while wasn't stopped by its launch constraint")
        XCTAssertFalse(apple.connecting)
    }

    /// Over a real pipe: a program killed by signal 9 as it starts, as macOS
    /// kills Apple's helper for a parent its launch constraint doesn't admit.
    @available(macOS 15.4, *)
    func testOverAPipeAProgramKilledAtLaunchIsRefusedQuietly() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("apw-killed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let program = folder.appendingPathComponent("helper")
        try "#!/bin/sh\nkill -9 $$\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let apple = ApplePasswords(makeLink: { HelperLink(program: program) }, entitled: true)
        let (watch, seen) = titles(of: apple)
        await apple.connect()
        watch.cancel()
        XCTAssertTrue(apple.refused)
        XCTAssertFalse(seen().contains("Connecting…"), "row titles seen: \(seen())")
        XCTAssertEqual(apple.trouble, "Apple's Passwords helper isn't available to Lun on this version of macOS")
    }
}

/// A helper macOS stops the instant it starts (a launch constraint): the
/// first message still goes into the pipe, then its output closes.
private final class KilledHelper: AppleLink {
    var onMessage: (([String: Any]) -> Void)?
    var onEnd: (() -> Void)?
    func start() throws { DispatchQueue.main.async { self.onEnd?() } }
    func send(_ message: [String: Any]) throws {}
    func stop() {}
}

/// A helper that runs but never answers.
private final class SlowHelper: AppleLink {
    var onMessage: (([String: Any]) -> Void)?
    var onEnd: (() -> Void)?
    func start() throws {}
    func send(_ message: [String: Any]) throws {}
    func stop() {}
}
