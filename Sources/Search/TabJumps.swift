import Foundation

/// Previous and Next Visited Tab: the tabs of one space in the order you
/// were on them, walked a press at a time with nothing on screen. A quick
/// ⌃Tab goes back to the tab before and then comes again; here the next
/// press goes one further back. Each tab is on the trail once, where you
/// last were on it, so back is never the same two over and over. Going to a
/// tab any other way after walking back drops the steps ahead, as a page's
/// Back and Forward do. Only in memory: a launch begins with none.
struct TabJumps {
    private(set) var trail: [UUID] = []
    /// Where the tab on screen is on the trail.
    private(set) var index = -1
    static let limit = 100

    /// A tab gone to. One reached by `step` is already where the trail is,
    /// and changes nothing.
    mutating func visit(_ id: UUID) {
        if trail.indices.contains(index), trail[index] == id { return }
        trail = trail.prefix(index + 1).filter { $0 != id } + [id]
        if trail.count > Self.limit { trail.removeFirst(trail.count - Self.limit) }
        index = trail.count - 1
    }

    /// The next tab back, or ahead, that `usable` takes, and the trail there
    /// with it. One that is closed or in another space is passed over. Nil
    /// with nowhere to go, the trail left where it was.
    mutating func step(back: Bool, usable: (UUID) -> Bool) -> UUID? {
        let way = back ? Array(trail.indices.prefix(max(index, 0)).reversed()) : Array(trail.indices.dropFirst(index + 1))
        guard let at = way.first(where: { usable(trail[$0]) }) else { return nil }
        index = at
        return trail[at]
    }

    /// A tab that stands where another did, the same page to you: a page
    /// handed over from another window (PageHandover).
    mutating func replace(_ old: UUID, with new: UUID) {
        guard old != new, let at = trail.firstIndex(of: old) else { return }
        trail[at] = new
        // On it from before, when it was last in this window.
        guard let before = trail.indices.first(where: { $0 != at && trail[$0] == new }) else { return }
        trail.remove(at: before)
        if before <= index { index -= 1 }
    }
}
