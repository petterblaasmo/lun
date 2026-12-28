import Combine
import XCTest
@testable import Search

/// Whether any tab is on a call (Calls.swift), by the holds alone: that a
/// tab keeps one while its page has the camera or the microphone is
/// TabCaptureTests'.
@MainActor
final class CallsTests: XCTestCase {
    func testOnUntilTheLastLetsGoAndSaidOnlyThen() async throws {
        let calls = Calls(grace: .milliseconds(20))
        var said: [Bool] = []
        let watch = calls.$on.dropFirst().sink { said.append($0) }
        defer { watch.cancel() }
        XCTAssertFalse(calls.on)
        // Let go of by nobody but the array: a tab freed without being closed.
        var tabs = [calls.hold(), calls.hold()]
        XCTAssertTrue(calls.on)
        tabs.removeLast()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(tabs.count, 1)
        XCTAssertTrue(calls.on, "another tab is still on one")
        tabs.removeLast()
        try await over(calls)
        XCTAssertEqual(said, [true, false], "a second call says nothing new")
        // And another later.
        tabs = [calls.hold()]
        XCTAssertTrue(calls.on)
        tabs.removeLast()
        try await over(calls)
        XCTAssertEqual(said, [true, false, true, false])
    }

    /// Hung up and joined again, or the microphone changed for another.
    func testJoinedAgainInTimeIsTheSameCall() async throws {
        let calls = Calls(grace: .seconds(1))
        var said: [Bool] = []
        let watch = calls.$on.dropFirst().sink { said.append($0) }
        defer { watch.cancel() }
        var tabs = [calls.hold()]
        tabs.removeLast()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(calls.on, "not over at once")
        tabs = [calls.hold()]
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(tabs.count, 1)
        XCTAssertEqual(said, [true], "the wait from before is dropped")
        tabs.removeLast()
        try await over(calls)
        XCTAssertEqual(said, [true, false])
    }

    private func over(_ calls: Calls) async throws {
        let deadline = Date().addingTimeInterval(10)
        while calls.on {
            guard Date() < deadline else { return XCTFail("the call never ended") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
