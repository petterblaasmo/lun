import AppKit

// Choosing pages in History, without a mode to turn on first: ⇧-click takes
// a range, the tick in the site's place takes one, and the keys do both. What
// is chosen is worked out here, apart from the list that shows it and by the
// pages' keys alone, so it stays right while the list grows under it.

/// Which pages are chosen, and where the keys are.
struct HistoryPick: Equatable {
    private(set) var chosen: Set<String> = []
    /// The page the arrows are on.
    private(set) var cursor: String?
    /// The last page chosen or clicked: a range is drawn out from here.
    private(set) var anchor: String?
    /// What was chosen before that range, so that a range drawn back in lets
    /// go of what it had taken and nothing else.
    private var before: Set<String> = []

    /// A page clicked, or come to with the arrows: nothing chosen by it.
    mutating func land(on key: String) {
        cursor = key
        anchor = key
        before = chosen
    }

    /// One page's tick, on or off, the others as they were.
    mutating func toggle(_ key: String) {
        if chosen.remove(key) == nil { chosen.insert(key) }
        land(on: key)
    }

    /// Every page from the last one chosen or clicked to `key`, both of them
    /// too, beside what was chosen before. With none, `key` alone.
    mutating func extend(to key: String, in order: [String]) {
        guard let end = order.firstIndex(of: key) else { return }
        let start = anchor.flatMap(order.firstIndex(of:)) ?? end
        chosen = before.union(order[min(start, end)...max(start, end)])
        anchor = order[start]
        cursor = key
    }

    /// The arrows: `rows` down the list, up for less than none, and no
    /// further than its ends. With `choosing` (⇧) they draw out the range.
    /// False from the first page and up: the way back to the search field.
    mutating func move(_ rows: Int, choosing: Bool, in order: [String]) -> Bool {
        guard !order.isEmpty else { return false }
        guard let at = cursor.flatMap(order.firstIndex(of:)) else {
            choosing ? extend(to: order[0], in: order) : land(on: order[0])
            return true
        }
        if at == 0, rows < 0, !choosing { return false }
        let to = order[min(max(at + rows, 0), order.count - 1)]
        guard choosing else {
            land(on: to)
            return true
        }
        if anchor.map(order.contains) != true { anchor = order[at] }
        extend(to: to, in: order)
        return true
    }

    /// ⌘A: all that is listed.
    mutating func chooseAll(_ order: [String]) {
        chosen = Set(order)
        before = chosen
    }

    /// Escape: nothing chosen, the keys where they were.
    mutating func letGo() {
        chosen = []
        before = []
    }

    /// Another list, for another search: what it doesn't show is no longer
    /// chosen, or Remove would take pages out of sight. The arrows start
    /// again from its top.
    mutating func keep(_ order: [String]) {
        chosen.formIntersection(order)
        before = chosen
        cursor = nil
        anchor = nil
    }

    /// Pages gone from the list, which was `order` until now: the keys go to
    /// the one that took the place of the one they were on.
    mutating func remove(_ keys: Set<String>, from order: [String]) {
        chosen.subtract(keys)
        before.subtract(keys)
        if let cursor, keys.contains(cursor), let at = order.firstIndex(of: cursor) {
            self.cursor = order[at...].first { !keys.contains($0) } ?? order[..<at].last { !keys.contains($0) }
        }
        if let anchor, keys.contains(anchor) { self.anchor = cursor }
    }
}

/// What a click on a page in the list means, by the keys held with it: as a
/// link's in a page (⌘ behind, ⇧⌘ in front), with ⇧ alone the list's own.
enum HistoryClick: Equatable {
    case here, behind, front, range

    init(_ flags: NSEvent.ModifierFlags) {
        switch (flags.contains(.command), flags.contains(.shift)) {
        case (true, false): self = .behind
        case (true, true): self = .front
        case (false, true): self = .range
        case (false, false): self = .here
        }
    }
}

/// A key pressed while the list has the keys.
enum HistoryKey: Equatable {
    enum Step { case row, page, end }

    case move(Step, down: Bool, choosing: Bool)
    case open(HistoryClick)
    case tick, all, remove, letGo

    /// Nil for a key the list has no use for.
    init?(code: UInt16, characters: String?, flags: NSEvent.ModifierFlags) {
        // An arrow's event says .numericPad and .function too.
        let held = flags.intersection([.command, .shift, .option, .control])
        let shifted = held == .shift
        switch code {
        case 125, 126, 121, 116, 119, 115:
            guard held.isEmpty || shifted else { return nil }
            let step: Step = switch code {
            case 125, 126: .row
            case 121, 116: .page
            default: .end
            }
            self = .move(step, down: [125, 121, 119].contains(code), choosing: shifted)
        case 36, 76:
            guard held.isEmpty || held == .command || held == [.command, .shift] else { return nil }
            self = .open(HistoryClick(held))
        case 49 where held.isEmpty: self = .tick
        case 51 where held.isEmpty, 117 where held.isEmpty: self = .remove
        case 53 where held.isEmpty: self = .letGo
        // Edit › Select All has the key first; this is for a list whose
        // window the menu bar isn't about.
        default:
            guard held == .command, characters?.lowercased() == "a" else { return nil }
            self = .all
        }
    }
}
