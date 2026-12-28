import Foundation

// For tests that something stays quick. On GitHub's Macs, shared with who
// knows what, the same work takes from one to ten times as long by the
// clock, so what is judged there is how much work it is, against other work
// done on the same Mac in the same moment.

/// Whether a wait here is one a person would feel: this is somebody's own
/// Mac, not one of GitHub's.
let onAPersonsMac = ProcessInfo.processInfo.environment["CI"] == nil

/// The processor time this thread spends on `work`, whatever else the Mac
/// is doing meanwhile.
func processorTime(_ work: () -> Void) -> TimeInterval {
    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
    work()
    return TimeInterval(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
}

/// How many times the processor time of `less` `more` takes, the two done
/// side by side and each at its best. Done again, three times at most, only
/// while it isn't under `limit`: a Mac may stall in the middle of one of
/// them, never each time in the same one.
func timesTheWork(under limit: Double, of less: () -> Void, in more: () -> Void) -> Double {
    var small = Double.infinity, big = Double.infinity
    for _ in 0..<3 {
        small = min(small, processorTime(less))
        big = min(big, processorTime(more))
        if big < small * limit { break }
    }
    return big / small
}
