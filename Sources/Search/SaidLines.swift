import Foundation

// What the line at the foot of the page says, when more than one thing is
// said at once (dia-18).
//
// It held one line, and the next took its place that instant: two things
// done quickly, and the first was gone before it was read. A line now has
// `least` to itself before another takes its place, and what is said
// meanwhile waits its turn. The first of a burst is still up at once, so a
// key just pressed is answered as it always was.
//
// One rule keeps the wait from telling a lie. A line may say what it is
// `about`, and a later one about the same thing goes up at once in its
// place: it says how that stands now ("Autocorrect off" after "Autocorrect
// on", 121% after 110%), and the one before it is no longer true.
//
// Never far behind what is on screen: two wait at most, and one that has
// waited longer than `stale` when its turn comes is let go unsaid.

/// The line that is up and the ones waiting. Told the time rather than
/// asking for it, so the tests needn't wait (SaidLinesTests).
struct SaidLines {
    struct Line: Identifiable {
        let id = UUID()
        var text: String
        /// What it says something of, for a later line about the same.
        var about: String? = nil
        /// What a click on it goes to: a file, a tab, a refused pop-up.
        var file: URL? = nil
        var tab: Tab.ID? = nil
        /// What the words that go to that tab say.
        var going = "Go to tab"
        var popup: (tab: Tab.ID, popup: BlockedPopup)? = nil
        /// An agent's plan its Undo takes back.
        var plan: UUID? = nil
        /// How long it stays with nothing behind it.
        var stay: TimeInterval = 1.7

        /// The same words, or about the same thing.
        func follows(_ other: Line) -> Bool {
            text == other.text || (about != nil && about == other.about)
        }
    }

    /// A line's least time up: long enough to read a few words.
    static let least: TimeInterval = 0.8
    /// How many wait. One more pushes out the one that has waited longest.
    static let room = 2
    /// A line this old when its turn comes is about something long past.
    static let stale: TimeInterval = 3

    private(set) var up: Line?
    private(set) var waiting: [(line: Line, asked: TimeInterval)] = []
    private var since: TimeInterval = 0
    private var ends: TimeInterval = 0

    /// When there is next something to do (`turn`); nil with nothing up.
    var next: TimeInterval? {
        guard up != nil else { return nil }
        return waiting.isEmpty ? ends : min(ends, since + Self.least)
    }

    mutating func say(_ line: Line, at now: TimeInterval) {
        guard let shown = up else { return show(line, at: now) }
        if shown.text == line.text {
            // Counted once, and its time starts over. Not its `least`: it
            // has been read already, and what waits behind it has waited.
            up = line
            ends = now + line.stay
            return
        }
        if line.follows(shown) { return show(line, at: now) }
        if let at = waiting.firstIndex(where: { line.follows($0.line) }) {
            waiting[at] = (line, now)
            return
        }
        if waiting.isEmpty, now >= since + Self.least { return show(line, at: now) }
        waiting.append((line, now))
        if waiting.count > Self.room { waiting.removeFirst() }
    }

    /// The time `next` named has come: the one waiting goes up, or the line
    /// goes. Early, nothing happens.
    mutating func turn(at now: TimeInterval) {
        guard let next, now >= next else { return }
        dropStale(at: now)
        // Nothing left to make room for: it stays its whole time.
        guard !waiting.isEmpty || now >= ends else { return }
        advance(at: now)
    }

    /// A line no longer true, or done with: gone, up or waiting, and the
    /// next one up at once.
    mutating func takeBack(at now: TimeInterval, where gone: (Line) -> Bool) {
        waiting.removeAll { gone($0.line) }
        if let up, gone(up) { advance(at: now) }
    }

    private mutating func advance(at now: TimeInterval) {
        up = nil
        dropStale(at: now)
        if !waiting.isEmpty { show(waiting.removeFirst().line, at: now) }
    }

    private mutating func dropStale(at now: TimeInterval) {
        waiting.removeAll { now - $0.asked > Self.stale }
    }

    private mutating func show(_ line: Line, at now: TimeInterval) {
        up = line
        since = now
        ends = now + line.stay
    }

    /// "12 tabs cleared · ⌘Z": what was done, and the key that takes it
    /// back as it is now. Only the words with no key to press.
    static func naming(_ key: KeyCombo?, after text: String) -> String {
        key.map { "\(text) · \($0.display)" } ?? text
    }
}

extension Browser {
    /// What a line offering ⌘Z is about: one at a time, as ⌘Z undoes only
    /// the last thing done.
    static let undoing = "undo"
    /// macOS's own (KeyCombo.isReserved): never moved in Settings ›
    /// Shortcuts nor taken away, so there is no key to look up.
    static let undoKey = KeyCombo("z")

    /// A line up now says ⌘Z brings it back, and it does. The page isn't
    /// given the key first then (ContentView.pageFirst): a document would
    /// undo a word in itself instead.
    var offersUndo: Bool { said?.about == Browser.undoing && canUndoClose }

    /// Many tabs closed by one act, said once they have gone: "12 tabs
    /// cleared · ⌘Z". Counted from what left the row, so not a pin, which is
    /// only put down, nor an empty tab. The key only when ⌘Z brings back
    /// every one of them: not after closes remembered one by one, nor with a
    /// private tab among them, which nothing remembers. One tab gone is said
    /// by the row itself, but for a `group` going with it.
    ///
    /// `close` does the closing, and answers with what it was remembered as
    /// (closingTogether).
    func sayingHowMany(_ done: String, of going: [Tab], group: String? = nil, _ close: () -> UUID?) {
        let going = going.filter { !$0.isBlank }.map(\.id)
        let batch = close()
        let left = Set(tabs.map(\.id))
        let gone = going.filter { !left.contains($0) }.count
        guard gone > (group == nil ? 1 : 0) else { return }
        let back = batch.map { batch in ghosts.filter { $0.batch == batch }.count } ?? 0
        announce(group.map { "\($0) \(done)" } ?? "\(gone) tabs \(done)", undo: back == gone)
    }
}
