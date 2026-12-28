import Foundation

/// How far a load has come, as far as reading the page goes: what the
/// loading line ends on (LoadingLine), while the ring in the tab turns until
/// WebKit is done with the last image and tracker.
///
/// No one thing WebKit says is right alone. Its first drawing is too soon:
/// an app's page that is still empty counts as drawn as soon as its few
/// lines of HTML are in, and so does a header whose article is on its way.
/// The document being in (DOMContentLoaded) is too late for a page whose
/// text has been up for seconds while a script at its foot is waited for,
/// and too soon for one whose style sheet is still coming, which is white
/// until then. So: drawn, and either filled, by WebKit's own measure of
/// text and of the window covered, or with its document in.
struct PageArrival: Equatable {
    /// Which load this is: a new one in the same page starts the line over.
    private(set) var load = 0
    private var stage = Stage.still
    private var drawn = false
    private var filled = false
    private var documentIn = false

    private enum Stage {
        case still
        /// WebKit has been asked for a page and says it loads; the load
        /// itself hasn't been said to start yet.
        case asked
        case started
        /// The new page is the one in the view. What is drawn before this
        /// is the page being left.
        case here
    }

    /// There is something to read, though the page may go on loading.
    var readable: Bool { drawn && (filled || documentIn) }
    /// Loading, with nothing to read yet.
    var waits: Bool { stage != .still && !readable }

    /// WebKit's isLoading.
    mutating func loading(_ on: Bool) {
        if !on { at(.still) } else if stage == .still { load += 1; at(.asked) }
    }

    /// A load started: the one asked for, or another in its place.
    mutating func started() {
        if stage != .asked { load += 1 }
        at(.started)
    }

    mutating func came() { at(.here) }

    /// WebKit's rendering progress events (PageView.firstFrame, .filled).
    mutating func drew(_ events: UInt) {
        guard stage == .here else { return }
        if events & PageView.firstFrame != 0 { drawn = true }
        if events & PageView.filled != 0 { filled = true }
    }

    mutating func documentCame() {
        if stage == .here { documentIn = true }
    }

    private mutating func at(_ next: Stage) {
        stage = next
        drawn = false
        filled = false
        documentIn = false
    }
}

/// Where the loading line is and where it goes next, from 0 to 1 of the
/// page's width. On each step to WebKit's number, and between steps slowly
/// on from there, so that a slow server never looks like a hung browser:
/// never past halfway to `most`, and never back within one load.
///
/// The line itself is one Core Animation move (Motion.through) that nothing
/// here ticks. Where it has got to is worked out from when it set off, not
/// asked of the layer: a layer's presentation was found up to a tenth of a
/// second old, and right after a move is handed over it is the last move's.
struct LoadingCourse: Equatable {
    /// At once, so that a press is answered before the server is.
    static let least = 0.08
    /// What the line heads for between steps, and only gets halfway to: the
    /// rest is for the page.
    static let most = 0.94

    /// One stretch of the way: where to, and how long it takes.
    struct Leg: Equatable {
        var to: Double
        var takes: TimeInterval
    }

    /// The furthest WebKit has said in this load.
    private(set) var reached = 0.0
    private(set) var from = 0.0
    private(set) var legs: [Leg] = []
    private(set) var began: TimeInterval = 0

    /// WebKit's number as the load before left it.
    private var stale: Double?

    /// A new load, or one come back to while under way, at its `place`.
    /// `stale` is what WebKit's number is as it begins: a link pressed while
    /// the last picture of a page is still coming goes on from that page's
    /// number, which says nothing of this one until it changes.
    mutating func start(at place: Double = 0, stale: Double? = nil) {
        self.stale = stale
        reached = max(LoadingCourse.least, place)
        from = reached
        legs = []
    }

    /// WebKit's number: whether the line has anywhere new to go. Not where
    /// it has crept past that number and is still on its way: it goes on as
    /// it was. Come to rest there, it goes on from where it stands.
    mutating func step(_ progress: Double, now: TimeInterval,
                       runs: TimeInterval = Motion.lineRuns, creeps: TimeInterval = Motion.lineCreeps) -> Bool {
        if progress != stale { stale = nil }
        let progress = stale == nil ? progress : 0
        let here = place(at: now)
        let ahead = progress > max(here, reached)
        reached = max(reached, min(1, progress))
        guard ahead || !moving(at: now) else { return false }
        let to = max(here, reached)
        let toward = to + max(0, LoadingCourse.most - to) / 2
        run(from: here, to: to, now, runs)
        if toward > to, creeps > 0 { legs.append(Leg(to: toward, takes: creeps)) }
        return true
    }

    /// The page is there to read, or loading is over: all the way.
    mutating func finish(now: TimeInterval, runs: TimeInterval = Motion.lineRuns) {
        run(from: place(at: now), to: 1, now, runs)
        reached = 1
    }

    /// Nobody sees it: it stands where it has got to.
    mutating func rest(now: TimeInterval) {
        from = place(at: now)
        legs = []
    }

    func place(at now: TimeInterval) -> Double {
        var start = from
        var left = max(0, now - began)
        for leg in legs {
            if left < leg.takes { return start + (leg.to - start) * Motion.eased(left / leg.takes) }
            left -= leg.takes
            start = leg.to
        }
        return start
    }

    func moving(at now: TimeInterval) -> Bool {
        now - began < legs.reduce(0) { $0 + $1.takes }
    }

    /// Where the line is once it has come to rest.
    var end: Double { legs.last?.to ?? from }

    private mutating func run(from here: Double, to: Double, _ now: TimeInterval, _ takes: TimeInterval) {
        began = now
        from = takes > 0 ? here : to
        legs = takes > 0 && to > here ? [Leg(to: to, takes: takes)] : []
    }
}
