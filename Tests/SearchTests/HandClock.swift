import Foundation
@testable import Search

/// The time a test's hand goes by (TabDrag.testClock), in place of the
/// Mac's: it stands still until the test lets some pass, and what the drag
/// meant to look at again by then, it looks at. A tab held 0.3 s over another
/// makes a split of the two, and on GitHub's Macs one move of a hand that
/// never stops can take longer than that.
@MainActor
final class HandClock: TabDragClock {
    private(set) var now: TimeInterval = 1000
    private var looks: [(at: TimeInterval, work: DispatchWorkItem)] = []

    func after(_ seconds: TimeInterval, _ work: DispatchWorkItem) {
        looks.append((now + seconds, work))
    }

    /// Lets `seconds` pass, each look taken at its own moment on the way: one
    /// of them can ask for another. One called off does nothing.
    func pass(_ seconds: TimeInterval) {
        let end = now + seconds
        while let next = looks.indices.filter({ looks[$0].at <= end }).min(by: { looks[$0].at < looks[$1].at }) {
            let look = looks.remove(at: next)
            now = look.at
            look.work.perform()
        }
        now = end
    }
}
