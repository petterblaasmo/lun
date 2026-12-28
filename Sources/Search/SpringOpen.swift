import AppKit
import SwiftUI

/// What something dragged opens by being held over it: a tab, a folded tab
/// group, a folded pin folder.
enum SpringPlace: Hashable {
    case tab(UUID), group(UUID), pinFolder(UUID)
}

/// When a place held over opens, and the warning before it does: worked out
/// from the clock it is handed, so the tests can hold it.
struct SpringHold {
    /// How long it is held: the Bookmarks' folders open after as long.
    static let wait: TimeInterval = 0.7
    /// Just before, its grey comes on for this long and goes for as long:
    /// a hand on its way elsewhere sees it in time to move on.
    static let pulse: TimeInterval = 0.12

    private(set) var place: SpringPlace?
    private var since: TimeInterval = 0
    /// Opened, or tried to: not again until the hand has left it.
    private var opened = false

    /// The hand is over `place`, or over nothing that opens. True when that
    /// is news: held where it is, it goes on counting.
    mutating func over(_ place: SpringPlace?, at time: TimeInterval) -> Bool {
        guard place != self.place else { return false }
        self.place = place
        since = time
        opened = false
        return true
    }

    /// The place the grey is under at `time`.
    func lit(at time: TimeInterval) -> SpringPlace? {
        let left = since + SpringHold.wait - time
        return !opened && left <= 2 * SpringHold.pulse && left > SpringHold.pulse ? place : nil
    }

    /// The place to open at `time`: once.
    mutating func due(at time: TimeInterval) -> SpringPlace? {
        guard let place, !opened, time >= since + SpringHold.wait else { return nil }
        opened = true
        return place
    }

    /// When something is next to change, held where it is.
    func next(after time: TimeInterval) -> TimeInterval? {
        guard place != nil, !opened else { return nil }
        let opens = since + SpringHold.wait
        return [opens - 2 * SpringHold.pulse, opens - SpringHold.pulse, opens].first { $0 > time } ?? opens
    }
}

/// The button a drag is held by. Of one let go elsewhere, or called off, the
/// app is told nothing: the button coming up says it, looked at a few times
/// a second. A test's hand presses none, and stands in for it here.
@MainActor
enum Hand {
    static var down = pressed
    static let pressed: () -> Bool = { NSEvent.pressedMouseButtons & 1 != 0 }

    /// `done` once the button is up, seen so twice: the drop itself, or the
    /// drag's end where it is told, has had its turn by then.
    static func whenUp(_ done: @escaping @MainActor () -> Void) -> Timer {
        let up = Up()
        let timer = Timer(timeInterval: 0.2, repeats: true) { timer in
            let over = MainActor.assumeIsolated {
                defer { up.seen = !Hand.down() }
                return up.seen && !Hand.down()
            }
            guard over else { return }
            timer.invalidate()
            MainActor.assumeIsolated { done() }
        }
        // About then will do: woken with the Mac's other work.
        timer.tolerance = 0.02
        // While a drag is tracked too.
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private final class Up: @unchecked Sendable { var seen = false }
}

/// A drag of one of Lun's own rows, to be sorted among its own: a group's
/// heading, a bookmark, a tile, a space. It means nothing to the tabs it
/// passes over, and what it carries is said only once it is let go.
@MainActor
enum OwnDrag {
    private(set) static var underWay = false
    private static var watching: Timer?

    /// What such a drag sets off with (Browser.ownDrag).
    static func carry(_ mark: String) -> NSItemProvider {
        underWay = true
        watching?.invalidate()
        watching = Hand.whenUp { underWay = false }
        return NSItemProvider(object: mark as NSString)
    }
}

/// A file, a picture, words or a link held over a tab brings it forward, to
/// be let go on its page; over a folded group or pin folder, it opens that,
/// and once the drag is over folds it again if nothing landed in it. As the
/// Mac's folders and Chrome's tabs do. TabsDrop says what the hand is over.
@MainActor
final class SpringOpen: ObservableObject {
    static let shared = SpringOpen()

    /// The place about to open, its grey on (SpringLight).
    @Published private(set) var lit: SpringPlace?
    private(set) weak var browser: Browser?

    private var hold = SpringHold()
    private var looking: DispatchWorkItem?
    /// Where the hand was last looked at: held still, it is told of over and
    /// over, and the tabs under it are not worked out each time.
    private var last: CGPoint?
    /// What this drag has opened, to be folded again, and the tab in front
    /// as it did.
    private var opened: [(place: SpringPlace, front: Tab.ID?)] = []
    private var watching: Timer?

    private init() {}

    /// The hand at `point`, over what `find` says.
    func over(_ point: CGPoint, in browser: Browser, find: (CGPoint) -> SpringPlace?) {
        guard point != last || browser !== self.browser else { return }
        last = point
        over(find(point), in: browser)
    }

    /// The hand over `place`, or over nothing that opens (nil).
    func over(_ place: SpringPlace?, in browser: Browser) {
        if browser !== self.browser {
            end()
            self.browser = browser
        }
        if hold.over(place.flatMap { opens($0, in: browser) ? $0 : nil }, at: now) { look() }
    }

    /// Off the tabs, the drag still under way: what it opened stays open.
    func leave() {
        last = nil
        if hold.over(nil, at: now) { look() }
    }

    /// The drag is over: let go in `group`, or anywhere else, or called off.
    func end(in group: UUID? = nil) {
        leave()
        watching?.invalidate()
        watching = nil
        let folding = opened.reversed()
        opened = []
        guard let browser else { return }
        for (place, front) in folding where !landed(in: place, group: group, front: front, browser) {
            switch place {
            case .group(let id): withAnimation(Motion.settle) { browser.toggleTabGroup(id) }
            case .pinFolder(let id): PinFolderHeading.fold(id, in: browser)
            case .tab: break
            }
        }
    }

    /// Whether this drag opened `group`: a link let go in it stays there.
    func opened(_ group: UUID) -> Bool { opened.contains { $0.place == .group(group) } }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Not a tab already in front, nor what is open.
    private func opens(_ place: SpringPlace, in browser: Browser) -> Bool {
        switch place {
        case .tab(let id): !browser.visibleTabIDs.contains(id)
        case .group(let id): browser.tabGroups.first { $0.id == id }?.collapsed == true
        case .pinFolder(let id): browser.pinFolders.first { $0.id == id }?.collapsed == true
        }
    }

    private func look() {
        looking?.cancel()
        looking = nil
        let now = now
        if let place = hold.due(at: now) { open(place) }
        let lit = hold.lit(at: now)
        if self.lit != lit { withAnimation(Motion.reveal) { self.lit = lit } }
        guard let next = hold.next(after: now) else { return }
        let work = DispatchWorkItem { [weak self] in self?.look() }
        looking = work
        DispatchQueue.main.asyncAfter(deadline: .now() + next - now, execute: work)
    }

    private func open(_ place: SpringPlace) {
        guard let browser else { return }
        // What the hand is over may have moved under it.
        last = nil
        let front = browser.activeID
        switch place {
        case .tab(let id):
            guard let tab = browser.tabs.first(where: { $0.id == id }) else { return }
            browser.select(tab)
        case .group(let id):
            withAnimation(Motion.settle) { browser.toggleTabGroup(id) }
        case .pinFolder(let id):
            PinFolderHeading.fold(id, in: browser)
        }
        Touch.tap(.notch)
        if case .tab = place { return }
        opened.append((place, front))
        if watching == nil { watching = Hand.whenUp { [weak self] in self?.end() } }
    }

    /// Something of the drag's is in `place`: what was let go, or a tab in
    /// it brought forward on the way, for its page to take it.
    private func landed(in place: SpringPlace, group: UUID?, front: Tab.ID?, _ browser: Browser) -> Bool {
        let now = browser.activeID == front ? nil : browser.active
        switch place {
        case .group(let id):
            let inside = Set(GroupTree.subtree(of: id, in: browser.tabGroups))
            return [group, now.flatMap(browser.group(of:))].contains { $0.map(inside.contains) == true }
                || browser.tabGroups.first { $0.id == id }?.collapsed != false
        case .pinFolder(let id):
            let folder = now.flatMap { $0.pin == nil ? nil : $0.pinFolder }
            return folder.map { $0 == id || PinTree.ancestors(of: $0, in: browser.pinFolders).contains(id) } == true
                || browser.pinFolders.first { $0.id == id }?.collapsed != false
        case .tab:
            return true
        }
    }
}

/// The grey under what is about to open: one for the whole column, or row,
/// drawn only while it is on, where `rect` says the place is.
struct SpringLight: View {
    let browser: Browser
    let rect: (SpringPlace) -> CGRect?
    @Environment(\.greys) private var greys
    @ObservedObject private var spring = SpringOpen.shared

    var body: some View {
        if spring.browser === browser, let rect = spring.lit.flatMap(rect) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(greys.wash)
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}
