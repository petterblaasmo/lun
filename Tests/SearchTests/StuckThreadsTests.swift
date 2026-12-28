import XCTest
@testable import Search

/// A page process with every thread macOS allows it taken can't wind down
/// (Stuck.outOfThreads). Here the process counted is the tests' own;
/// Tests/stuck_process.py has a real page's, ended once its tab is closed.
@MainActor
final class StuckThreadsTests: XCTestCase {
    func testAProcessIsOutOfThreadsAtMacOSsLimit() {
        XCTAssertFalse(Stuck.outOfThreads(getpid()))
        let gate = DispatchSemaphore(value: 0)
        for _ in 0..<Stuck.mostThreads {
            let waiting = Thread { gate.wait() }
            waiting.stackSize = 64 << 10
            waiting.start()
        }
        XCTAssertTrue(settles { Stuck.outOfThreads(getpid()) }, "as many waiting as there may be")
        for _ in 0..<Stuck.mostThreads { gate.signal() }
        XCTAssertTrue(settles { !Stuck.outOfThreads(getpid()) }, "and not once they are done")
    }

    /// A process that can't be asked is left alone.
    func testAProcessThatIsGoneIsNot() {
        XCTAssertFalse(Stuck.outOfThreads(-1))
    }

    private func settles(_ met: () -> Bool) -> Bool {
        for _ in 0..<200 where !met() { usleep(50_000) }
        return met()
    }
}
