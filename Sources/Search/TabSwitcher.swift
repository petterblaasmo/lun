import SwiftUI

/// ⌃Tab: the tabs of the space on screen as pictures, the one you are on
/// first and then the ones you last left, latest first: the planet. The
/// small windows sit beside it as its moons. From a small window it is the
/// same picture, walked from the moon you are on. One gesture's order stays
/// fixed until ⌃ is let go of, so walking it does not rearrange what is
/// being walked.
@MainActor
final class TabSwitcher: ObservableObject {
    enum Direction { case left, right, up, down }

    /// A letter pressed with ⌃ still held, on the card picked: what its ⌘
    /// key does to the tab on screen, done to that card instead. Only with
    /// Settings › Tabs › Keys in the tab switcher on.
    enum Action {
        /// ⌃W: closed as ⌘W closes it (a pin is put down); a small window closed.
        case close
        /// ⌃R: its page loaded again.
        case reload
        /// ⌃M: its sound off, or on again.
        case mute
        /// ⌃O: a small window into the row, as its Open in Search.
        case keep

        init?(_ event: NSEvent) {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard flags == .control else { return nil }
            // As Search's other shortcuts read their keys: through the Latin
            // layout when the one in use can't type Latin (see KeyLayout).
            switch event.shortcutCharacters {
            case "w": self = .close
            case "r": self = .reload
            case "m": self = .mute
            case "o": self = .keep
            default: return nil
            }
        }
    }

    /// The tabs left, latest first, in every space: going back to a space
    /// finds its order where it was. Kept only while the switcher is on.
    private var recentIDs: [Tab.ID] = []
    /// The grid's order: the tabs left and the links opened behind the page,
    /// latest first: of a dozen links opened from one page, the newest keep
    /// their cards and the oldest go out. A link never on screen was never
    /// left, and fell after every tab left, past the tenth card.
    /// Apart from `recentIDs` so that `lastLeft`, which closing a tab and a
    /// pin's number go back to, still names only tabs you were on.
    private var usedIDs: [Tab.ID] = []
    @Published private(set) var candidates: [Tab.ID] = []
    /// The small windows (Little.swift), the one in front first: out of the
    /// grid, beside it, as a moon is beside its planet. They aren't the
    /// row's, and picking one brings its window forward and leaves the row
    /// as it was.
    @Published private(set) var moons: [Tab.ID] = []
    static let maxMoons = 9
    private static let maxCards = 10
    /// Up to three to a column, and the columns even: four moons are two
    /// and two, not three and one.
    private static func columns(_ moons: Int) -> Int { (moons + 2) / 3 }
    private static func perColumn(_ moons: Int) -> Int {
        let columns = columns(moons)
        return columns == 0 ? 0 : (moons + columns - 1) / columns
    }
    @Published private(set) var selectedID: Tab.ID?
    @Published private(set) var visible = false
    /// Show All Tabs (#513): every open tab of the row, in the row's order,
    /// up with no key held. A click or Return takes a card; Escape, a click
    /// outside or the same key again puts it away. Letting ⌃ go doesn't.
    @Published private(set) var overview = false
    fileprivate typealias Pictures = [Tab.ID: (address: URL, image: NSImage)]
    @Published private var previews: Pictures = [:]

    /// What the overlay draws: the cards as they stand while the switcher is
    /// up, and as they stood while it fades away. By then the switcher itself
    /// has let go of them, and takes no key and no click: a gesture begun
    /// before the last one has faded starts from nothing, as any other.
    @MainActor
    struct Board {
        /// Which gesture's: the panel is a new one for each.
        let gesture: UUID
        let home: Tab.ID?
        let candidates: [Tab.ID]
        let moons: [Tab.ID]
        let partners: [Tab.ID: Tab.ID]
        let selectedID: Tab.ID?
        fileprivate let previews: Pictures

        var moonColumns: Int { TabSwitcher.columns(moons.count) }
        var moonsPerColumn: Int { TabSwitcher.perColumn(moons.count) }
        /// See `TabSwitcher.preview(for:)`.
        func preview(for tab: Tab) -> NSImage? { TabSwitcher.preview(for: tab, in: previews) }
    }

    /// The last gesture's cards, until they have faded.
    @Published private var leaving: Board?
    var board: Board? {
        guard visible else { return leaving }
        return Board(gesture: generation, home: home, candidates: candidates, moons: moons, partners: partners,
                     selectedID: selectedID, previews: previews)
    }
    /// Put away, and still to be seen over the page.
    var fading: Bool { !visible && leaving != nil }

    /// A pair's other page, by its first: the pair is one card, with both
    /// pages pictured side by side (see Browser.switchTabs).
    var partners: [Tab.ID: Tab.ID] = [:]

    /// The card the button is down on, until it comes up: it gives under
    /// the press, as a tab does (see `press(at:)` and `lift(at:pick:)`).
    @Published private(set) var pressedID: Tab.ID?

    /// The card whose page is on its way to it under a pinch, or from it: its
    /// place is empty meanwhile (PinchToTabs).
    @Published var carriedID: Tab.ID?

    /// Where the panel and each card are in the window, for the pointer to be
    /// matched against (see `hover(at:)` and Browser.pressTabSwitcher). From
    /// #358, by oddharsh.
    var panelFrame: CGRect = .zero
    var moonsFrame: CGRect = .zero
    var cardFrames: [Tab.ID: CGRect] = [:]
    /// Where the pointer was when the panel first felt it, and whether it has
    /// gone anywhere since.
    private var rest: CGPoint?
    private var moved = false

    /// The pointer over the panel picks the card under it, once it has moved.
    /// The panel comes up wherever the pointer happens to be, and a card that
    /// lands under a still pointer would otherwise take the pick from the keys
    /// before anyone reached for the mouse.
    func hover(at point: CGPoint) {
        guard visible else { return }
        if !moved {
            guard let rest else { return self.rest = point }
            guard abs(point.x - rest.x) + abs(point.y - rest.y) > 2 else { return }
            moved = true
        }
        if let id = card(at: point), id != selectedID { selectedID = id }
    }

    /// The card at a point in the window, if any.
    func card(at point: CGPoint) -> Tab.ID? {
        cardFrames.first { $0.value.contains(point) && ring.contains($0.key) }?.key
    }

    /// The button going down while the panel is up, at a point in the
    /// window's top-left coordinates: on a card, that card is the pick and
    /// gives under the press until the button comes up (`lift`); outside
    /// the panel, the switcher goes. True when the press was the
    /// switcher's.
    ///
    /// A card was taken the moment the button went down, and the switcher
    /// was gone with it: nothing said the press had landed, where every
    /// other thing pressed gives first. The tab is yours when you let go,
    /// as letting go of ⌃ takes the card the keys are on.
    func press(at point: CGPoint) -> Bool {
        guard visible else { return false }
        guard panelFrame.contains(point) || moonsFrame.contains(point) else {
            cancel()
            return true
        }
        // Between two cards: the switcher's, and nothing happens.
        if let id = card(at: point) {
            if selectedID != id { selectedID = id }
            pressedID = id
        }
        return true
    }

    /// The button coming up: over the card it went down on, that card is
    /// taken; anywhere else the press is let go of and the switcher stays.
    /// True when there was a press of the switcher's to end.
    func lift(at point: CGPoint, pick: (Tab.ID) -> Void) -> Bool {
        guard let pressed = pressedID else { return false }
        pressedID = nil
        if visible, card(at: point) == pressed { pick(pressed) }
        return true
    }

    /// The card the gesture started on: the tab on screen, or the small
    /// window the keys were in. The switcher shows over its window.
    private(set) var home: Tab.ID?
    /// Walked from a small window: its moons come first, then the planet.
    private var moonsLead = false

    /// Every card in the order ⌃Tab walks them: the grid, then its moons,
    /// or the moons first when the gesture started on one.
    private var ring: [Tab.ID] { moonsLead ? moons + candidates : candidates + moons }

    /// How a tab is pictured: its page, but for a test's own.
    private let picture: @MainActor (Tab, @escaping (NSImage?) -> Void) -> Void

    init(picture: @escaping @MainActor (Tab, @escaping (NSImage?) -> Void) -> Void = { $0.preview(width: 180, $1) }) {
        self.picture = picture
    }

    private var previewRequests: [Tab.ID: UUID] = [:]
    /// Held loosely: a picture still to be taken is no reason to keep a
    /// closed tab. Its page is gone already: closing lets go of that itself.
    private struct Waiting {
        weak var tab: Tab?
    }
    /// Tabs just left, to be pictured once the switching stops (see `left`).
    private var leftBehind: [Tab.ID: Waiting] = [:]
    /// The picture being waited for before the next is asked for.
    private var capturing: UUID?
    private var picturing: DispatchWorkItem?
    private var reveal: DispatchWorkItem?
    private var previewRequested = false
    private var generation = UUID()
    var active: Bool { home != nil }

    /// The latest tab left that is still among `row`, other than `id`: where
    /// a pin's number pressed again goes back to.
    func lastLeft(among row: Set<Tab.ID>, other id: Tab.ID) -> Tab.ID? {
        recentIDs.first { $0 != id && row.contains($0) }
    }

    /// The tab just left goes to the front, with a picture of it as it was.
    /// Tabs that are gone fall out, and only the ten latest keep a picture.
    /// `current`: the tab arrived at, whose picture is taken fresh as the
    /// grid opens, so a hop away and straight back asks for none.
    func left(_ tab: Tab, alive: Set<Tab.ID>, current: Tab.ID? = nil) {
        recentIDs = [tab.id] + recentIDs.filter { $0 != tab.id && alive.contains($0) }
        usedIDs = [tab.id] + usedIDs.filter { $0 != tab.id && alive.contains($0) }
        prune { kept($0) }
        // Pictured a moment after the switching stops, rather than at it:
        // the page left had to draw itself for the picture in the very frame
        // the page arriving needed for its first, and ⌘1–⌘9 hopped along a
        // row asked for one picture a hop.
        leftBehind = leftBehind.filter { kept($0.key) && $0.key != current }
        if tab.isWeb, tab.id != current, alive.contains(tab.id) { leftBehind[tab.id] = Waiting(tab: tab) }
        picturing?.cancel()
        picturing = nil
        guard !leftBehind.isEmpty else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.picturing = nil
            self?.pictureNext()
        }
        picturing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// The next of the tabs left, latest first, once the last one's picture
    /// is in: asked for together, every page hopped past drew itself at the
    /// same time, just as the one stopped at was being read. A hop in
    /// between starts the wait again, picture on its way or not.
    private func pictureNext() {
        guard capturing == nil, picturing == nil, let tab = nextWaiting() else { return }
        let ticket = UUID()
        capturing = ticket
        let advance = { [weak self] in
            guard let self, capturing == ticket else { return }
            capturing = nil
            pictureNext()
        }
        requestPreview(of: tab, gesture: nil, done: advance)
        // A page can stop answering: the next has its turn all the same. An
        // answer after that still fills its card.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { advance() }
    }

    /// The cards are about to be seen: all still waiting are asked for now,
    /// together. One by one the last came after the panel, a card at a time.
    private func pictureRest() {
        picturing?.cancel()
        picturing = nil
        while let tab = nextWaiting() { requestPreview(of: tab, gesture: nil) }
    }

    private func nextWaiting() -> Tab? {
        for id in recentIDs.prefix(Self.maxCards) {
            if let tab = leftBehind.removeValue(forKey: id)?.tab, tab.isWeb { return tab }
        }
        return nil
    }

    /// The first ⌃Tab of a gesture takes the space's tabs in that order, the
    /// ones never left after them in the row's order, and stops on the one
    /// before this one: a quick press goes back to the last tab, and the
    /// next comes back again. ⇧ starts from the far end, which is the last
    /// moon when there are any: the walk is one ring, grid then moons.
    func step(row: [Tab.ID], current: Tab.ID, backwards: Bool, moons: [Tab.ID] = [], behindFirst: Bool = false) {
        guard active else {
            guard row.contains(current) else { return }
            let planet = ordered(row: row, current: current, behindFirst: behindFirst)
            begin(home: current, planet: planet, moons: moons.filter { !planet.contains($0) },
                  moonsLead: false, backwards: backwards)
            return
        }
        walk(backwards: backwards)
    }

    /// ⌃Tab in a small window: the same planet and moons, the moons first,
    /// from the one the keys are in. A quick press goes back to the small
    /// window last left, and walking on goes out to the tabs. `planet` comes
    /// in its own order, the browser's (see `ordered`).
    func step(fromMoon moon: Tab.ID, moons: [Tab.ID], planet: [Tab.ID], backwards: Bool) {
        guard active else {
            guard moons.contains(moon) else { return }
            var seen: Set<Tab.ID> = []
            let latest = ([moon] + recentIDs + moons).filter { moons.contains($0) && seen.insert($0).inserted }
            begin(home: moon, planet: Array(planet.prefix(Self.maxCards)), moons: latest, moonsLead: true, backwards: backwards)
            return
        }
        walk(backwards: backwards)
    }

    /// A row's tabs as the grid shows them: the one on screen, the tabs left
    /// and the links opened behind, latest first, then the rest in the row's
    /// order; ten at most. Without `behindFirst` (Settings › Tabs) the last
    /// tab left keeps the second card, so a quick ⌃Tab still goes back to it.
    func ordered(row: [Tab.ID], current: Tab.ID?, behindFirst: Bool) -> [Tab.ID] {
        let valid = Set(row)
        let back = behindFirst ? [] : recentIDs.first { $0 != current && valid.contains($0) }.map { [$0] } ?? []
        var seen: Set<Tab.ID> = []
        return Array(([current].compactMap { $0 } + back + usedIDs + row)
            .filter { valid.contains($0) && seen.insert($0).inserted }
            .prefix(Self.maxCards))
    }

    /// Show All Tabs: `row`, all of it, on the tab you are on. With ten
    /// look-alike titles open, the pictures tell them apart, which ⌃Tab's
    /// ten latest can't when the one wanted is older.
    func showAll(row: [Tab.ID], current: Tab.ID) {
        cancel()
        guard row.contains(current) else { return }
        pictureRest()
        candidates = row
        home = current
        selectedID = current
        overview = true
        show()
    }

    /// A link just opened behind the page: the latest in the grid.
    func openedBehind(_ id: Tab.ID) {
        usedIDs = [id] + usedIDs.filter { $0 != id }
    }

    private func begin(home: Tab.ID, planet: [Tab.ID], moons: [Tab.ID], moonsLead: Bool, backwards: Bool) {
        // The tab just left, still waiting for its picture: taken now, for
        // the card it is about to have.
        pictureRest()
        candidates = planet
        self.moons = Array(moons.prefix(Self.maxMoons))
        self.moonsLead = moonsLead
        // One tab and a small window is still somewhere to go.
        guard ring.count > 1, ring.first == home else {
            candidates = []
            self.moons = []
            self.moonsLead = false
            return
        }
        self.home = home
        selectedID = backwards ? ring.last : ring[1]
        let work = DispatchWorkItem { [weak self] in self?.show() }
        reveal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    private func walk(backwards: Bool) {
        let ring = ring
        guard let selectedID, let index = ring.firstIndex(of: selectedID) else { return }
        let next = (index + (backwards ? -1 : 1) + ring.count) % ring.count
        self.selectedID = ring[next]
        show()
    }

    /// Left and right go round the ring, grid and moons both; up and down
    /// stay in the grid's columns, or the moons' own.
    func move(_ direction: Direction) {
        let ring = ring
        guard let selectedID, let index = ring.firstIndex(of: selectedID) else { return }
        show()
        switch direction {
        case .left: self.selectedID = ring[(index - 1 + ring.count) % ring.count]
        case .right: self.selectedID = ring[(index + 1) % ring.count]
        case .up, .down:
            if let moon = moons.firstIndex(of: selectedID) {
                let per = Self.perColumn(moons.count)
                let next = direction == .up ? moon - 1 : moon + 1
                // Within its own column.
                guard moons.indices.contains(next), next / per == moon / per else { return }
                self.selectedID = moons[next]
            } else if let card = candidates.firstIndex(of: selectedID) {
                if direction == .up {
                    guard card >= 5 else { return }
                    self.selectedID = candidates[card - 5]
                } else {
                    // Any row but the last: Show All Tabs has more than two.
                    guard card / 5 < (candidates.count - 1) / 5 else { return }
                    self.selectedID = candidates[min(card + 5, candidates.count - 1)]
                }
            }
        }
    }

    /// A card closed from the switcher: out of the grid or the moons, and
    /// the pick on to the next one. The one the gesture started on closed
    /// ends it, as ⌘W there would; so does nowhere left to go.
    func remove(_ id: Tab.ID) {
        guard active else { return }
        guard id != home else { return cancel() }
        let before = ring
        guard let index = before.firstIndex(of: id) else { return }
        candidates.removeAll { $0 == id }
        moons.removeAll { $0 == id }
        cardFrames[id] = nil
        guard ring.count > 1 else { return cancel() }
        if pressedID == id { pressedID = nil }
        if selectedID == id { selectedID = before[(index + 1) % before.count] }
    }

    /// A card changed without the switcher's own lists changing (a tab
    /// muted from it): drawn again.
    func redraw() { objectWillChange.send() }

    func finish(picking id: Tab.ID? = nil) -> Tab.ID? {
        let target = id ?? selectedID
        let valid = target.flatMap { ring.contains($0) ? $0 : nil }
        cancel()
        return valid
    }

    /// Everything let go of at once, whatever was picked: only what is drawn
    /// stays a moment, fading over the page gone to (see `board`).
    func cancel() {
        guard active || reveal != nil || visible else { return }
        // Under a pinch the panel has faded with the fingers already
        // (PinchToTabs), and is drawn whole again as the page lands: fading
        // from there, it flashed.
        if visible, carriedID == nil { fade() }
        reveal?.cancel()
        reveal = nil
        generation = UUID()
        candidates = []
        moons = []
        home = nil
        moonsLead = false
        selectedID = nil
        pressedID = nil
        carriedID = nil
        visible = false
        overview = false
        panelFrame = .zero
        moonsFrame = .zero
        cardFrames = [:]
        rest = nil
        moved = false
        prune { kept($0) }
        previewRequested = false
    }

    private func fade() {
        let length = Motion.duration(.reveal)
        leaving = board
        let gesture = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + length) { [weak self] in
            // Unless another gesture has faded away since.
            guard let self, leaving?.gesture == gesture else { return }
            leaving = nil
        }
    }

    /// Whether a tab's picture is kept between gestures: one of the ten tabs
    /// left last. Pictures are only ever kept in memory, never on disk.
    private func kept(_ id: Tab.ID) -> Bool {
        recentIDs.prefix(Self.maxCards).contains(id)
    }

    /// A tab closed: its picture goes now, one waiting to be taken or on its
    /// way too. Closed behind the page, it stayed until the next tab left.
    func forget(_ id: Tab.ID) {
        leftBehind[id] = nil
        previewRequests[id] = nil
        if previews[id] != nil { previews[id] = nil }
    }

    /// Turned off: nothing kept, not the order and not the pictures.
    func reset() {
        cancel()
        leaving = nil
        picturing?.cancel()
        picturing = nil
        capturing = nil
        leftBehind = [:]
        recentIDs = []
        usedIDs = []
        previewRequests = [:]
        if !previews.isEmpty { previews = [:] }
    }

    /// Only the pictures of tabs in `keep`, and nothing published when
    /// nothing goes.
    private func prune(to keep: (Tab.ID) -> Bool) {
        previewRequests = previewRequests.filter { keep($0.key) }
        if previews.keys.contains(where: { !keep($0) }) { previews = previews.filter { keep($0.key) } }
    }

    func preview(for id: Tab.ID, address: URL?) -> NSImage? {
        Self.preview(for: id, address: address, in: previews)
    }

    private static func preview(for id: Tab.ID, address: URL?, in previews: Pictures) -> NSImage? {
        guard let cached = previews[id], cached.address == address else { return nil }
        return cached.image
    }

    /// A tab's picture, unless it holds no page and kept no picture to wake
    /// with: a pin put down (or a tab brought back) draws its mark, not the
    /// page it showed before (#1050).
    func preview(for tab: Tab) -> NSImage? { Self.preview(for: tab, in: previews) }

    private static func preview(for tab: Tab, in previews: Pictures) -> NSImage? {
        guard !tab.asleep || tab.hasKeptPicture else { return nil }
        return preview(for: tab.id, address: tab.address, in: previews)
    }

    func cachePreview(_ image: NSImage, for id: Tab.ID, address: URL) {
        let shown = ring.contains(id) || candidates.contains { partners[$0] == id }
        guard kept(id) || (visible && shown) else { return }
        previews[id] = (address, image)
    }

    /// `tab`: a card's tab by its id, whether the row's or a small window's.
    func capturePreviews(of tab: (Tab.ID) -> Tab?, current: Tab.ID?) {
        guard visible, !previewRequested else { return }
        previewRequested = true
        let token = generation
        let firsts = [selectedID].compactMap { $0 } + ring.filter { $0 != selectedID }
        let orderedIDs = firsts.flatMap { id in [id] + [partners[id]].compactMap { $0 } }
        let ordered = orderedIDs.compactMap(tab)
            .filter { $0.id == current || preview(for: $0) == nil }
        for (index, tab) in ordered.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(index) * 0.04) { [weak self, weak tab] in
                guard let self, let tab, self.generation == token, self.visible else { return }
                guard tab.id == current || self.preview(for: tab) == nil else { return }
                self.requestPreview(of: tab, gesture: token)
            }
        }
    }

    /// `done`: answered, with a picture or without.
    private func requestPreview(of tab: Tab, gesture: UUID?, done: @escaping () -> Void = {}) {
        guard let address = tab.address else { return done() }
        let id = tab.id
        let request = UUID()
        previewRequests[id] = request
        picture(tab) { [weak self, weak tab] image in
            defer { done() }
            guard let self, self.previewRequests[id] == request else { return }
            self.previewRequests[id] = nil
            guard let tab, let image, tab.address == address,
                  gesture == nil || (self.generation == gesture && self.visible)
            else { return }
            self.cachePreview(image, for: id, address: address)
        }
    }

    private func show() {
        guard active, !visible else { return }
        reveal?.cancel()
        reveal = nil
        let seconds = Set(candidates.compactMap { partners[$0] })
        previews = previews.filter { key, _ in ring.contains(key) || seconds.contains(key) }
        leaving = nil
        visible = true
    }
}

/// The switcher stays in the window it came up in, above its page and
/// address field: a browser window, or a small window.
struct TabSwitcherOverlay: View {
    @ObservedObject var switcher: TabSwitcher
    @ObservedObject private var prefs = Shared.prefs
    /// A card's tab by its id: one of the row's, or a small window's.
    let tab: (Tab.ID) -> Tab?
    /// The tab on screen, whose picture is always taken fresh.
    let current: Tab.ID?
    /// Only over the window whose tab this is: the small windows share one
    /// switcher, and each has this over its page. None for a browser's,
    /// which has a switcher of its own.
    var host: Tab.ID?
    /// The glass the window under it wears (Browser.panelGlass): the
    /// panels wear it too. None over a small window, which has none.
    var glass: GlassStyle?
    let pick: (Tab.ID) -> Void

    /// A moon's card beside a grid card, at its biggest: small, as the
    /// small window is.
    private static let moonScale: CGFloat = 0.62

    /// How far a card gives under the press: a row's, less than a tab's,
    /// as a card is the larger. By the switcher's own word for the press
    /// (TabSwitcher.pressedID), not a button's: the window takes the click
    /// before any view does (Browser.pressTabSwitcher).
    private static let give: CGFloat = 0.98

    /// A moon's size by its page's length, as a moon's goes by its mass: a
    /// page one screen long is the smallest, sixteen screens or more fills
    /// the column, on a log scale between, so a 40-comment thread and a
    /// 400-comment one still differ. One whose page hasn't said is between.
    static func moonSize(screens: Double?) -> CGFloat {
        guard let screens else { return 0.8 }
        return 0.6 + 0.4 * CGFloat(min(1, max(0, log2(screens) / 4)))
    }

    var body: some View {
        if let board = switcher.board, host == nil || board.home == host {
            let fading = switcher.fading
            GeometryReader { geometry in
                let columns = min(5, board.candidates.count)
                let moonColumns = board.moonColumns
                // The moons' panel, its gap to the grid and its own padding,
                // come out of the room the grid's cards had.
                let moonRoom: CGFloat = moonColumns == 0 ? 0 : 14 + 24 + CGFloat(moonColumns - 1) * 6
                let width = min(176, (geometry.size.width - 64 - CGFloat(columns - 1) * 8 - moonRoom)
                    / (CGFloat(columns) + Self.moonScale * CGFloat(moonColumns)))
                let previewHeight = (width - 16) * 0.62
                let cardHeight = previewHeight + 39
                ZStack {
                    Cover(fading: fading)
                        .onTapGesture { switcher.cancel() }

                    HStack(alignment: .center, spacing: 14) {
                        grid(board, width: width, previewHeight: previewHeight, cardHeight: cardHeight)
                        if moonColumns > 0 { moons(board, width: width * Self.moonScale) }
                    }
                    // Clear of the window's edges when Show All Tabs fills it.
                    .padding(.vertical, 24)
                    // The grid's cards and the moons' both.
                    .onPreferenceChange(CardFrames.self) { frames in
                        MainActor.assumeIsolated { switcher.cardFrames = frames }
                    }
                    .onContinuousHover(coordinateSpace: .global) { phase in
                        if case .active(let point) = phase { switcher.hover(at: point) }
                    }
                    .task(id: board.selectedID) {
                        try? await Task.sleep(nanoseconds: 120_000_000)
                        guard !Task.isCancelled else { return }
                        switcher.capturePreviews(of: tab, current: current)
                    }
                    // Another gesture's panel is another panel: raised again
                    // while the last one fades, nothing of it slides over
                    // from there, and its cards say where they are anew.
                    .id(board.gesture)
                    // There at once and whole, and only its going is a fade.
                    .opacity(fading ? 0 : 1)
                    .animation(fading ? Motion.reveal : nil, value: fading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // The page under it is the one gone to, and is used at once.
            .allowsHitTesting(!fading)
            .accessibilityHidden(fading)
        }
    }

    /// The page out of the way behind the panel, as behind ⌘T's field
    /// (Omnibox), and faded as it is: in while the panel is already there,
    /// and out with it over the page gone to.
    private struct Cover: View {
        let fading: Bool
        @State private var over = false

        var body: some View {
            Palette.ground.opacity(0.74)
                .ignoresSafeArea()
                .opacity(over && !fading ? 1 : 0)
                .animation(Motion.reveal, value: fading)
                .onAppear { withAnimation(Motion.reveal) { over = true } }
        }
    }

    /// The planet: the tabs, five to a row. Show All Tabs can hold more
    /// rows than the window: then they scroll, keeping the card picked in
    /// sight.
    private func grid(_ board: TabSwitcher.Board, width: CGFloat, previewHeight: CGFloat, cardHeight: CGFloat) -> some View {
        ViewThatFits(in: .vertical) {
            cards(board, width: width, previewHeight: previewHeight, cardHeight: cardHeight)
            ScrollViewReader { scroller in
                ScrollView(.vertical) {
                    cards(board, width: width, previewHeight: previewHeight, cardHeight: cardHeight)
                }
                .scrollIndicators(.never)
                .onAppear { scroller.scrollTo(board.selectedID, anchor: .center) }
                .onChange(of: board.selectedID) { _, id in
                    withAnimation(Motion.glide) { scroller.scrollTo(id) }
                }
            }
        }
        .padding(16)
        .elevated(.overlay, in: RoundedRectangle(cornerRadius: 16, style: .continuous), glass: glass)
        .background(GeometryReader { box in
            Color.clear.preference(key: PanelFrame.self, value: box.frame(in: .global))
        })
        .onPreferenceChange(PanelFrame.self) { frame in
            MainActor.assumeIsolated { switcher.panelFrame = frame }
        }
    }

    private func cards(_ board: TabSwitcher.Board, width: CGFloat, previewHeight: CGFloat, cardHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            if let selected = board.selectedID,
               let index = board.candidates.firstIndex(of: selected) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Palette.fill)
                    .frame(width: width, height: cardHeight)
                    // With the card on it, or the card would shrink in it.
                    .modifier(Give(pressed: switcher.pressedID == selected, to: Self.give))
                    .offset(
                        x: CGFloat(index % 5) * (width + 8),
                        y: CGFloat(index / 5) * (cardHeight + 8)
                    )
                    .animation(Motion.glide, value: board.selectedID)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<((board.candidates.count + 4) / 5), id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(Array(board.candidates.dropFirst(row * 5).prefix(5)), id: \.self) { id in
                            if let tab = tab(id) {
                                card(tab, on: board, width: width, previewHeight: previewHeight, height: cardHeight)
                                    .id(id)
                            }
                        }
                    }
                }
                if prefs.switcherKeys { legend(board) }
            }
        }
    }

    /// The letters that act on the card picked while ⌃ is held (see
    /// TabSwitcher.Action), under the grid; Open in Search only on a moon.
    private func legend(_ board: TabSwitcher.Board) -> some View {
        let moon = board.selectedID.map(board.moons.contains) == true
        let keys = [("W", "Close"), ("R", "Reload"), ("M", "Mute")] + (moon ? [("O", "Open in Lun")] : [])
        return HStack(spacing: 14) {
            ForEach(keys, id: \.0) { key, name in
                HStack(spacing: 4) {
                    Text("⌃" + key).font(.system(size: 12, weight: .medium)).foregroundStyle(Palette.ink)
                    Text(name).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
    }

    /// The moons: the small windows, in a panel of their own beside the
    /// grid, in even columns, their cards smaller than a tab's and sized by
    /// their pages. `width` is a column's, the biggest a moon can be.
    private func moons(_ board: TabSwitcher.Board, width: CGFloat) -> some View {
        let per = board.moonsPerColumn
        return HStack(alignment: .center, spacing: 6) {
            ForEach(0..<board.moonColumns, id: \.self) { column in
                VStack(spacing: 6) {
                    ForEach(Array(board.moons.dropFirst(column * per).prefix(per)), id: \.self) { id in
                        if let tab = tab(id) {
                            let size = width * Self.moonSize(screens: tab.screens)
                            moon(tab, on: board, width: size, previewHeight: (size - 12) * 0.62)
                        }
                    }
                }
                .frame(width: width)
            }
        }
        .padding(8)
        .elevated(.overlay, in: RoundedRectangle(cornerRadius: 16, style: .continuous), glass: glass)
        .background(GeometryReader { box in
            Color.clear.preference(key: MoonsFrame.self, value: box.frame(in: .global))
        })
        .onPreferenceChange(MoonsFrame.self) { frame in
            MainActor.assumeIsolated { switcher.moonsFrame = frame }
        }
    }

    /// Where the panel is, and each card by its tab, in the window's own
    /// top-left coordinates, the ones a click is turned into.
    private struct PanelFrame: PreferenceKey {
        static let defaultValue: CGRect = .zero
        static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
            let next = nextValue()
            if next != .zero { value = next }
        }
    }

    private struct MoonsFrame: PreferenceKey {
        static let defaultValue: CGRect = .zero
        static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
            let next = nextValue()
            if next != .zero { value = next }
        }
    }

    private struct CardFrames: PreferenceKey {
        static let defaultValue: [Tab.ID: CGRect] = [:]
        static func reduce(value: inout [Tab.ID: CGRect], nextValue: () -> [Tab.ID: CGRect]) {
            value.merge(nextValue()) { $1 }
        }
    }

    private func picture(_ tab: Tab, on board: TabSwitcher.Board, width: CGFloat, height: CGFloat, mark: CGFloat = 26) -> some View {
        ZStack {
            Palette.hover
            if let preview = board.preview(for: tab) {
                Image(nsImage: preview)
                    .resizable()
                    .scaledToFill()
                    .frame(width: width, height: height)
                    .clipped()
            } else {
                Mark(icon: prefs.glyph == .icons ? tab.icon : nil, letter: tab.monogram, size: mark, globe: prefs.glyph == .icons)
            }
        }
        .frame(width: width, height: height)
    }

    /// A card whose sound is off, as ⌃M leaves it.
    private var mutedMark: some View {
        Image(systemName: "speaker.slash.fill")
            .font(.system(size: 9.5))
            .foregroundStyle(Palette.muted)
            .accessibilityLabel("Muted")
    }

    private func card(_ tab: Tab, on board: TabSwitcher.Board, width: CGFloat, previewHeight: CGFloat, height: CGFloat) -> some View {
        let partner: Tab? = board.partners[tab.id].flatMap(self.tab)
        let caption: String = partner.map { tab.label + " · " + $0.label } ?? tab.label
        let side: CGFloat = partner == nil ? width - 16 : (width - 18) / 2
        return Button { pick(tab.id) } label: {
            VStack(spacing: 7) {
                // A pair: its two pages side by side, as on screen.
                HStack(spacing: 2) {
                    picture(tab, on: board, width: side, height: previewHeight)
                    if let partner {
                        picture(partner, on: board, width: side, height: previewHeight)
                    }
                }
                .frame(width: width - 16, height: previewHeight)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    let picked = tab.id == board.selectedID
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(picked ? Palette.ink : Palette.rule, lineWidth: picked ? 2 : 1)
                        .animation(Motion.quick, value: picked)
                }
                .opacity(tab.id == switcher.carriedID ? 0 : 1)

                HStack(spacing: 6) {
                    if prefs.glyph == .icons, !tab.isBlank {
                        Mark(icon: tab.icon, letter: tab.monogram, size: 14, globe: true)
                    }
                    FadingLine(text: caption)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink)
                    if tab.muted || partner?.muted == true { mutedMark }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(8)
            .frame(width: width, height: height, alignment: .topLeading)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        // Plain: the card gives itself, held by a click or by its key (pressedID).
        .buttonStyle(.plain)
        .modifier(Give(pressed: switcher.pressedID == tab.id, to: Self.give))
        .background(GeometryReader { box in
            Color.clear.preference(key: CardFrames.self, value: [tab.id: box.frame(in: .global)])
        })
        .accessibilityLabel("Switch to \(tab.label)")
        .accessibilityValue(tab.id == board.selectedID ? "Selected" : "")
    }

    /// A small window's card: its page under a thin line, as the window
    /// itself has one, and its title, which tells one thread of a site from
    /// the next where the site alone wouldn't.
    private func moon(_ tab: Tab, on board: TabSwitcher.Board, width: CGFloat, previewHeight: CGFloat) -> some View {
        let selected = tab.id == board.selectedID
        return Button { pick(tab.id) } label: {
            VStack(spacing: 5) {
                VStack(spacing: 0) {
                    Palette.hairline.frame(height: 5)
                    picture(tab, on: board, width: width - 12, height: previewHeight - 5, mark: 18)
                }
                .frame(width: width - 12, height: previewHeight)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Palette.hairline))

                HStack(spacing: 4) {
                    Text(tab.label)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if tab.muted { mutedMark }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
            .frame(width: width, alignment: .topLeading)
            .background(selected ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .animation(Motion.glide, value: selected)
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        // Plain: the card gives itself, held by a click or by its key (pressedID).
        .buttonStyle(.plain)
        .modifier(Give(pressed: switcher.pressedID == tab.id, to: Self.give))
        .background(GeometryReader { box in
            Color.clear.preference(key: CardFrames.self, value: [tab.id: box.frame(in: .global)])
        })
        .accessibilityLabel("Switch to the small window \(tab.label)")
        .accessibilityValue(selected ? "Selected" : "")
    }
}
