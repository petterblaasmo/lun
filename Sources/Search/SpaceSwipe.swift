import SwiftUI

// Spaces, paged through: in the column, two fingers sideways go from one to
// the next, the rows following them, as in Arc; in the bar across the top,
// the same up and down, the row of tabs following them — or a mouse wheel's
// notch, one space at a time, or the mouse's back and forward buttons with
// the pointer over the tabs. Past the last space a new one is made in
// place; before the first, in the column, is the Library (Library.swift). The space's icon turns over as it goes (see SpaceDot).

/// The swipe between spaces. It reads the trackpad's own scroll events
/// before anything else sees them, and takes only a gesture that starts over
/// the tabs and sets off clearly along the spaces' axis — sideways in the
/// column, up or down in the bar; everything else (scrolling the tabs, a
/// long row of them sideways) goes on as it would have.
@MainActor
final class SpaceSwipe {
    static let shared = SpaceSwipe()

    private weak var browser: Browser?
    private var monitor: Any?
    private var buttons: Any?
    private var interrupts: Any?
    private var pointer: Any?
    private enum Axis { case undecided, across, along }
    private var axis = Axis.undecided
    private var tracking = false
    /// The glide after a swipe that was taken, which is taken too.
    private var gliding = false
    private var gathered = CGSize.zero
    /// When the wheel last turned over the bar, whether a space came of it
    /// or not. A spin of the wheel is a run of notches close together, and
    /// it brings one space: the next waits for the wheel to have rested.
    private var notched = Date.distantPast
    /// Until when a new gesture is let go by: the hand that just brought a
    /// space is often still moving, and its next stroke would take one more.
    private var resting = Date.distantPast
    /// A gesture let go by while resting, kept whole, glide included.
    private var ignoring = false
    /// A gesture begun while resting: let go by only once it shows it goes
    /// back the way the last space came (see moved).
    private var early = false
    /// Which way the last space came: 1 the next, -1 the one before.
    private var lastStep = 0
    /// Where the fingers had the rows lately, for how fast they were going
    /// as they let go (fingerSpeed).
    private var trail: [(at: CFTimeInterval, x: CGFloat)] = []
    /// That speed, in points a second, for the slide that follows (bring);
    /// nil for a slide the fingers didn't start.
    private var letGoSpeed: CGFloat?
    /// When two fingers last moved over the tabs (pressed).
    private var fingersAt: CFTimeInterval = 0
    /// True once the fingers have the rows, a slide they found under way
    /// stopped where it had them (moved), and the rows' place as they did.
    private var holding = false
    private var base: CGFloat = 0
    /// The stroke set off from the Library: it goes back to the rows, or
    /// stays.
    private var fromLibrary = false
    /// Two fingers resting on the trackpad, moving or not: the hand about
    /// to go on, so the space on its way in isn't taken yet (landSoon).
    private var fingersDown = false
    /// The space on its way in, to be taken a moment after its rows stop.
    private var landing: DispatchWorkItem?

    /// Not quite in place: drawn in place, the map still showing (land).
    static let hair: CGFloat = 0.001

    /// How long after a space comes before another can.
    static let rest: TimeInterval = 0.4
    /// How long after a stroke a stroke the other way is the hand coming
    /// back, let go by (began): for all of `rest`, a quick stroke back to
    /// the space just left often did nothing.
    static let back: TimeInterval = 0.2

    /// How far the fingers have to go for the next space to come: 50
    /// points in the column; in a bar only 52 tall, most of its height, so
    /// that scrolling the page with the pointer a little high doesn't.
    static func enough(for browser: Browser) -> CGFloat {
        browser.sidebar ? 50 : browser.layout.strip * 0.6
    }

    /// How much of the fingers' travel the rows take toward the card for a
    /// new space: heavily, for the stroke that brings it to be one that was
    /// meant (#246). 0.6 until then, and the card came at the end of a
    /// stroke to the last space that was only a little long.
    static let cardWeight: CGFloat = 0.45

    /// How far the rows stand from their place where letting go brings the
    /// card: 60 points in the column. It is where they stood before, when
    /// they took 0.6 of a stroke twice `enough` long; the place is the
    /// same and the way there a third longer, 133 points of the fingers'.
    static func cardReach(_ enough: CGFloat) -> CGFloat {
        2 * enough * 0.6
    }

    /// How far a stroke toward the card has come, for `travel` of the
    /// fingers that way: 0 before it sets off, 1 where letting go brings
    /// the card and from there on. One number for all of it, so they can't
    /// disagree: whether the card comes (ended), the disc's ring and its
    /// fill (CardDisc), and the tap as it closes (CardArming).
    static func cardProgress(travel: CGFloat, enough: CGFloat) -> CGFloat {
        guard enough > 0 else { return 0 }
        return min(1, abs(travel) * cardWeight / cardReach(enough))
    }

    /// Whether the stroke toward the card has closed, for one tap as it does.
    private var arming = CardArming()
    /// The tap: letting go now brings the card, said as firmly as a page's
    /// swipe says it. A test counts them here.
    var tap: () -> Void = { Touch.tap(.latch) }

    /// How far the stroke has come toward the card, told to the disc, with
    /// a tap as it closes. Told only as it changes: nothing is drawn for a
    /// stroke between two spaces.
    private func pull(_ browser: Browser, _ progress: CGFloat) {
        if browser.cardPull.progress != progress { browser.cardPull.progress = progress }
        if arming.closes(at: progress) { tap() }
    }

    /// A page of the spaces: the column's width, or the bar's height.
    static func page(_ browser: Browser) -> CGFloat {
        browser.sidebar ? browser.layout.columnWidth : browser.layout.strip
    }

    func start(for browser: Browser) {
        self.browser = browser
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            MainActor.assumeIsolated { SpaceSwipe.shared.takes(event) } ? nil : event
        }
        buttons = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .swipe]) { event in
            MainActor.assumeIsolated { SpaceSwipe.shared.pressed(event) } ? nil : event
        }
        // ⌃1–⌃9 go on from the space on its way in (Browser.goToSpace).
        interrupts = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { event in
            if event.type != .keyDown || !event.modifierFlags.contains(.control) {
                MainActor.assumeIsolated { SpaceSwipe.shared.interrupted() }
            }
            return event
        }
        // The pointer setting off once the rows stand still: the hand is
        // going for a tab, not on to another space (landSoon).
        pointer = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { event in
            if abs(event.deltaX) + abs(event.deltaY) > 2 {
                MainActor.assumeIsolated { SpaceSwipe.shared.reached() }
            }
            return event
        }
    }

    /// The mouse's back and forward buttons over the tabs: the space before,
    /// or the one after. Over the page they stay the page's back and forward
    /// (PageView.otherMouseDown). Past the last space, as with the wheel,
    /// the card for a new one.
    ///
    /// Most mice send them as buttons 3 and 4. A Logitech mouse set up with
    /// Logi Options+, Logitech's own driver, doesn't: it turns them into the
    /// swipe a trackpad sends for going back or forward a page — deltaX 1
    /// for back, -1 for forward, which is how Safari reads it. A swipe of
    /// that kind over the tabs is taken the same way, whoever sends it.
    private func pressed(_ event: NSEvent) -> Bool {
        switch event.type {
        case .otherMouseDown where event.buttonNumber == 3: return go(-1, event)
        case .otherMouseDown where event.buttonNumber == 4: return go(1, event)
        case .swipe where event.deltaX != 0: return swiped(event.deltaX, event)
        default: return false
        }
    }

    /// A swipe between pages. The same stroke over the tabs, sent again as
    /// one (Settings › Trackpad), took a second space after the first: only
    /// a swipe no fingers are moving the rows for counts — a mouse's, as
    /// Logitech's driver sends. The stroke's glide is the fingers' too: a
    /// swipe told as it ended, a second or more after a quick stroke let
    /// go, slid the rows on to the space after (idea 834).
    private func swiped(_ deltaX: CGFloat, _ event: NSEvent) -> Bool {
        guard CACurrentMediaTime() - fingersAt > 0.6 else { return true }
        return go(deltaX > 0 ? -1 : 1, event)
    }

    /// The bench's swipe between pages, told which window and where (feed).
    func feedSwipe(_ deltaX: CGFloat, carrier event: NSEvent, in window: NSWindow, at point: NSPoint) -> Bool {
        fed = (window, point)
        defer { fed = nil }
        return swiped(deltaX, event)
    }

    /// One space on (1) or back (-1), from a button or a swipe over the tabs.
    private func go(_ step: Int, _ event: NSEvent) -> Bool {
        guard let browser = Browsers.browser(for: window(of: event)), !browser.isPopup, browser.showsSpaces,
              !browser.folded || browser.peeking, overTabs(event, in: browser), !overEditing(event) else { return false }
        self.browser = browser
        if stepped(browser, step) { return true }
        let here = shown(browser)
        let target = here + step
        if let other = beyond(browser, target) {
            leave(browser, for: other, step: step)
        } else if target >= 0, target <= furthest(browser) {
            slide(browser, to: target, from: here)
        }
        return true
    }

    /// The furthest page a stroke or a notch can bring: the card for a new
    /// space, past the last one. With only one space too: a swipe is how a
    /// second one is made, and it did nothing at all there, which read as
    /// the gesture being broken.
    func furthest(_ browser: Browser) -> Int {
        browser.spaces.count
    }

    /// With profiles in one window, past this window's first space or its
    /// last: the space of the profile that comes before or after.
    private func beyond(_ browser: Browser, _ target: Int) -> UUID? {
        if target < 0 { return browser.spaceBeyond(-1) }
        if target >= browser.spaces.count, !browser.makingSpace { return browser.spaceBeyond(1) }
        return nil
    }

    /// Off to another profile's space, the same slide as to a space of this
    /// one (bring): that profile's window takes this one's place as the
    /// fingers let go, its page in front at once, and its rows go on from
    /// where they were drawn beside these (Browser.neighbour), at the
    /// fingers' speed. It draws these rows beside its own in turn, so they
    /// go on out as its come in (see OneWindow.swift).
    ///
    /// These rows were carried out first, over the whole slide, with
    /// nothing beside them; only then did the window change, in one frame,
    /// and the other profile's rows come in after, from a page off: two
    /// slides, and an empty column between them (#494).
    private func leave(_ browser: Browser, for space: UUID, step: Int) {
        let width = SpaceSwipe.page(browser)
        land(browser)
        // A slide under way ends where it was going, as one starting would end it.
        SwipeGlide.stop()
        browser.spaceStep = step
        resting = Date().addingTimeInterval(SpaceSwipe.rest)
        lastStep = step
        let from = SpaceSwipe.arrival(step: step, width: width, at: browser.spaceSwipe)
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            browser.switchSpace(to: space)
            browser.spaceSwipe = 0
        }
        guard let next = Browsers.front, next !== browser, next.spaceID == space else { return }
        self.browser = next
        next.spaceStep = step
        guard !Motion.reduced else { return }
        next.spaceSwipe = from
        SwipeGlide.start(next, to: 0, speed: letGoSpeed)
    }

    /// Another profile's window just come in place of this one by ⌃1–⌃9
    /// or the menu (Browser.goToSpace): its rows glide in from the side
    /// `step` says, as a space's of the same profile do. With Reduce
    /// Motion they are simply there.
    static func arrive(_ next: Browser, step: Int) {
        next.spaceStep = step
        guard !Motion.reduced else { return }
        next.spaceSwipe = CGFloat(step) * page(next)
        SwipeGlide.start(next, to: 0)
    }

    /// Where the rows of the window coming in start, these at `at`: where
    /// they were drawn beside these, a page along on the side of `step`.
    static func arrival(step: Int, width: CGFloat, at: CGFloat) -> CGFloat {
        at + CGFloat(step) * width
    }

    /// Space `id` brought in from the side `step` says: its page in front at
    /// once (Browser.showAhead), its rows — drawn ahead, beside these —
    /// carried into place a frame at a time from wherever the fingers left
    /// them, and only once they stand there the space itself, its rows
    /// drawn where those just stopped. Taking the space first and then
    /// moving its rows, the column made over its whole row before the
    /// first frame of the slide, and the slide began with a jolt.
    ///
    /// In the column the rows are the map's (SideBar.others), and the space
    /// is taken only once they stand still with no fingers moving them: a
    /// stroke begun while they slide carries them on from there, to the
    /// space after, and nothing is built until the hand is done. Taken as
    /// each came, a quick run across the spaces stalled at every one, up to
    /// a fifth of a second for a long space, and its next stroke waited.
    func bring(_ browser: Browser, _ id: UUID, step: Int) {
        let width = SpaceSwipe.page(browser)
        resting = Date().addingTimeInterval(SpaceSwipe.rest)
        lastStep = step
        browser.spaceStep = step
        guard !browser.sidebar else { return glide(browser, to: id, step: step, width: width) }
        browser.spaceComing = id
        // From further along: the bar's row beside drawn again for it.
        let jumps = browser.spaces.firstIndex { $0.id == id } != taken(browser) + step
        if jumps { browser.mapDrawn.value += 1 }
        browser.showAhead(id)
        browser.swipeShown()
        SwipeGlide.start(browser, to: -CGFloat(step) * width, speed: letGoSpeed, land: {
            if jumps { browser.mapDrawn.value += 1 }
            browser.spaceComing = nil
            browser.pageAhead = nil
            browser.makingSpace = false
            browser.switchSpace(to: id)
            // Its rows are the column's own now, and their place is its.
            return 0
        })
    }

    /// Along the map to space `id`: the one beside the space it shows, or
    /// back to its own; one from further along (⌃1–⌃9) is drawn beside it
    /// (Browser.mapSlot).
    private func glide(_ browser: Browser, to id: UUID, step: Int, width: CGFloat) {
        SwipeGlide.pause()
        // One that came from further along is taken before going on.
        if let coming = browser.spaceComing, let at = browser.spaces.firstIndex(where: { $0.id == coming }),
           browser.comingSlot != at - taken(browser) {
            land(browser)
        }
        let here = taken(browser), from = shown(browser)
        guard let to = browser.spaces.firstIndex(where: { $0.id == id }) else { return }
        let slot = to == here ? 0 : abs(to - from) <= 1 ? to - here : from - here + step
        // Carried back to its own space: the wash with it, not the one clicked.
        if to == here, browser.spaceHeading != nil { browser.spaceHeading = nil }
        // Carried on to another: its colour with its rows, as a click or
        // ⌃1–⌃9 brings it (goToSpace). The space itself is taken only once
        // the hand is still (landSoon), and until then, up to a click while
        // fingers rested on the trackpad, the column wore the last space's
        // colour under the new space's rows (idea 954).
        if to != here, browser.spaceHeading != id { withAnimation(Motion.quick) { browser.spaceHeading = id } }
        let moved = browser.spaceComing != (to == here ? nil : id) || browser.comingSlot != slot
        browser.spaceComing = to == here ? nil : id
        browser.comingSlot = slot
        // Drawn out of its order: the map is drawn again, even mid-swipe.
        if moved, slot != to - here { browser.mapDrawn.value += 1 }
        // The colours of the pages now in sight, the rows still where they
        // are: told once all of the above is said.
        browser.swipeShown()
        landing?.cancel()
        // Its page comes halfway: put in front as they set off, the
        // stage's work (and a page asleep woken) stalled the slide's first
        // frames, and on a run across the spaces each one's page was loaded
        // on the way; put there as they stopped, the page fell behind them.
        SwipeGlide.start(browser, to: -CGFloat(slot) * width, speed: letGoSpeed, halfway: { [weak browser] in
            guard let browser, browser.spaceComing == id || id == browser.spaceID else { return }
            browser.showAhead(id)
        }) { [weak self, weak browser] in
            guard let self, let browser, browser.spaceComing == id || id == browser.spaceID else { return }
            self.landSoon(browser)
        }
    }

    /// The space on its way in taken once the hand has been still a moment,
    /// or as the pointer sets off (reached): taken the moment its rows
    /// stopped, a quarter of a second of work for a long space, a stroke
    /// begun just after waited for it — and a third of a second after, a
    /// quick next stroke still ran into it, and started late or not at all.
    /// Its rows in the map are drawn as the column's will be, so nothing
    /// shows it.
    private func landSoon(_ browser: Browser) {
        landing?.cancel()
        guard browser.spaceComing != nil else { return }
        // For the pointer's moves to be told (reached).
        browser.window?.acceptsMouseMovedEvents = true
        let work = DispatchWorkItem { [weak self, weak browser] in
            guard let self, let browser, !self.fingersDown, !(self.tracking && self.holding) else { return }
            self.land(browser)
        }
        landing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    /// The pointer moved: the space on its way in taken, once its rows
    /// stand still and no fingers are on them.
    private func reached() {
        guard let browser, browser.spaceComing != nil, SwipeGlide.idle, !fingersDown, !tracking else { return }
        land(browser)
    }

    /// A key or a click: the space on its way in taken first, for it to
    /// be the one they act on.
    private func interrupted() {
        if let browser { land(browser) }
    }

    /// The space on its way in, taken: its rows the column's own, from
    /// where the map had them — still on their way, if they were.
    func land(_ browser: Browser) {
        guard let id = browser.spaceComing else { return }
        landing?.cancel()
        let width = SpaceSwipe.page(browser)
        let shift = CGFloat(browser.comingSlot) * width
        browser.spaceComing = nil
        browser.comingSlot = 0
        browser.pageAhead = nil
        if browser.makingSpace { browser.makingSpace = false }
        browser.switchSpace(to: id)
        browser.spaceSwipe += shift
        SwipeGlide.rebase(by: shift)
        base += shift
        // Its rows in the map a turn longer, a hair off their place and drawn
        // on it: the column's own scroll to its tab in front can come a pass
        // after the space, and shown at once, they were where the last space
        // left them for a frame, and then jumped.
        if browser.spaceSwipe == 0, SwipeGlide.idle, !holding {
            browser.spaceSwipe = SpaceSwipe.hair
            DispatchQueue.main.async { [weak browser] in
                guard let browser, browser.spaceSwipe == SpaceSwipe.hair else { return }
                browser.spaceSwipe = 0
            }
        }
    }

    /// The space the column has, and the one it shows: the one on its way
    /// in, if one is. One past the last while the card for a new one is up.
    private func taken(_ browser: Browser) -> Int {
        browser.makingSpace ? browser.spaces.count : (browser.spaces.firstIndex { $0.id == browser.spaceID } ?? 0)
    }

    private func shown(_ browser: Browser) -> Int {
        guard !browser.makingSpace, let id = browser.spaceComing else { return taken(browser) }
        return browser.spaces.firstIndex { $0.id == id } ?? taken(browser)
    }

    /// For the bench: ⌃1–⌃9 slide in a hidden window too, where they'd
    /// otherwise switch at once (Browser.goToSpace).
    static var glidesHidden = false

    /// Where the tabs are: the column, or the bar across the top.
    private func overTabs(_ event: NSEvent, in browser: Browser) -> Bool {
        guard let window = window(of: event), window === browser.window else { return false }
        let point = point(of: event)
        if browser.sidebar {
            return browser.prefs.sidePosition == .right
                ? point.x >= window.frame.width - browser.layout.columnWidth
                : point.x < browser.layout.columnWidth
        }
        return point.y > window.frame.height - browser.layout.strip
    }

    /// Over the field being typed in, the address in the column or a tab's
    /// name: a long one is moved along with two fingers, sideways as a space
    /// is gone to, so it keeps them. The window's field editor tells which
    /// field it is; a page's own fields are under the page, not the tabs.
    private func overEditing(_ event: NSEvent) -> Bool {
        guard let window = window(of: event), let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let field = editor.delegate as? NSTextField, field.window === window else { return false }
        return field.convert(field.bounds, to: nil).contains(point(of: event))
    }

    /// The bench's way in (Bench "spacestroke"): a trackpad's scroll
    /// events, made up off any window, read as the monitor reads the real
    /// ones, told which window they are over and where.
    func feed(_ event: NSEvent, in window: NSWindow, at point: NSPoint) -> Bool {
        fed = (window, point)
        defer { fed = nil }
        return takes(event)
    }
    private var fed: (window: NSWindow, point: NSPoint)?
    private func window(of event: NSEvent) -> NSWindow? { fed?.window ?? event.window }
    private func point(of event: NSEvent) -> NSPoint { fed?.point ?? event.locationInWindow }

    /// True for an event the swipe keeps for itself.
    private func takes(_ event: NSEvent) -> Bool {
        // The window the fingers are over, at the start of a gesture or a
        // turn of the wheel; the rest of a gesture stays with it.
        if event.phase == .began || !event.hasPreciseScrollingDeltas, let over = Browsers.browser(for: window(of: event)) {
            browser = over
        }
        guard let browser, browser.showsSpaces, !browser.folded || browser.peeking else { return false }
        // A mouse wheel over the tabs: a notch along the spaces' axis — up or down
        // in the bar, sideways in the column — brings one space. In the column
        // only a notch more sideways than up or down: scrolling the tabs is
        // never taken for it. A sideways notch brings the space two fingers
        // swiping the same way would: a wheel turned that way sends the
        // opposite sign to their stroke's, so its dx is read the other way.
        if !event.hasPreciseScrollingDeltas {
            let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
            let step = browser.sidebar ? (abs(dx) > abs(dy) ? -dx : 0) : dy
            guard step != 0, overTabs(event, in: browser), !overEditing(event) else { return false }
            let now = Date()
            let rested = now.timeIntervalSince(notched) > 0.3 && now > resting
            notched = now
            guard rested else { return true }
            if stepped(browser, step < 0 ? 1 : -1) { return true }
            let here = shown(browser)
            let target = here + (step < 0 ? 1 : -1)
            if let other = beyond(browser, target) {
                leave(browser, for: other, step: target - here)
            } else if target >= 0, target <= furthest(browser) {
                slide(browser, to: target, from: here)
            }
            return true
        }
        // The glide after a stroke taken is the stroke's still: a swipe
        // between pages told as it ends is that same stroke (swiped).
        if !event.momentumPhase.isEmpty {
            if gliding { fingersAt = CACurrentMediaTime() }
            return gliding
        }
        if tracking || event.phase == .began { fingersAt = CACurrentMediaTime() }
        switch event.phase {
        case .mayBegin:
            fingersDown = true
            return false
        case .began:
            fingersDown = true
            gliding = false
            ignoring = false
            // Only a gesture that starts over the tabs, and not over a field
            // being typed in: there it moves along the text (RoomyField).
            guard overTabs(event, in: browser), !overEditing(event) else {
                tracking = false
                return false
            }
            began()
            if ignoring { return true }
            return moved(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
        case .changed:
            if ignoring { return true }
            guard tracking else { return false }
            return moved(dx: event.scrollingDeltaX, dy: event.scrollingDeltaY)
        case .ended, .cancelled:
            fingersDown = false
            // Fingers lifted without going anywhere: the space can come.
            if !tracking, SwipeGlide.idle { landSoon(browser) }
            if ignoring {
                ignoring = false
                gliding = true
                return true
            }
            guard tracking else { return false }
            let taken = axis == .across
            ended(cancelled: event.phase == .cancelled)
            gliding = taken
            return taken
        default:
            return false
        }
    }

    // MARK: - the gesture, apart from where its events come from (the bench drives these)

    func began() {
        // The fingers take the rows from wherever a slide has them: in the
        // column, once they move them (moved), the space on its way in not
        // taken yet; in the bar, taken now.
        if browser?.sidebar != true { SwipeGlide.stop() }
        holding = false
        fromLibrary = false
        axis = .undecided
        gathered = .zero
        trail = []
        // A stroke that never heard its end leaves no disc behind.
        if let browser { pull(browser, 0) }
        // The spaces either side, drawn as the fingers move: one with
        // nothing in front drawn with its empty tab (Browser.blankAhead).
        if let browser { browser.blankBeside() }
        // Just after a space came, the hand's next stroke is let go by if
        // it goes back the way it came (moved): that is the hand coming back.
        // On the same way it is the next space, quickly — every stroke let
        // go by for 0.4 s, a quick run across the spaces stalled at each.
        early = Date() <= resting.addingTimeInterval(SpaceSwipe.back - SpaceSwipe.rest)
        ignoring = false
        tracking = true
    }

    /// True while the gesture is this one's to take. The spaces lie
    /// sideways in the column and one above the other in the bar.
    @discardableResult
    func moved(dx: CGFloat, dy: CGFloat) -> Bool {
        guard tracking, let browser else { return false }
        let (step, aside) = browser.sidebar ? (dx, dy) : (dy, dx)
        gathered.width += step
        gathered.height += aside
        if axis == .undecided {
            guard abs(gathered.width) + abs(gathered.height) > 6 else { return false }
            // A quick stroke is seldom quite level: at one and a half
            // times as far across as up or down, it was often taken for a
            // scroll of the rows.
            axis = abs(gathered.width) > abs(gathered.height) * 1.2 ? .across : .along
            // Scrolling the rows: those of the space on its way in.
            if axis == .along { land(browser) }
        }
        guard axis == .across else { return false }
        if early {
            early = false
            // Fingers to the left bring the next space (ended).
            let step = gathered.width < 0 ? 1 : -1
            if step != lastStep {
                ignoring = true
                tracking = false
                return true
            }
        }
        if !holding {
            // A space still to be taken is the one the Library comes before.
            if gathered.width > 0, reachesLibrary(browser) { land(browser) }
            holding = true
            // Scrolled since the map drew this space: drawn again, as the
            // column is now.
            if browser.mapScroll(fits: browser.mapDrew.fits) != browser.mapDrew.scrolled { browser.mapDrawn.value += 1 }
            SwipeGlide.pause()
            // On its way out too, where a space has the place it is leaving.
            fromLibrary = browser.libraryOpen || (browser.librarySlide.place == .moving && !reachesLibrary(browser))
            if fromLibrary { liftLibrary(browser) }
            // From where they are, not jumping the few points it took to
            // tell which way the fingers go.
            base = browser.spaceSwipe == 0 ? 0 : browser.spaceSwipe - resisted(gathered.width, in: browser)
        }
        carry(browser, to: base + resisted(gathered.width, in: browser))
        let armed = arming.armed
        pull(browser, toCard(gathered.width, in: browser)
             ? SpaceSwipe.cardProgress(travel: gathered.width, enough: SpaceSwipe.enough(for: browser)) : 0)
        // Turned back by the fingers. Not in pull: they lift there too.
        if armed, !arming.armed { Touch.tap(.unlatch) }
        let now = CACurrentMediaTime()
        trail.append((now, browser.spaceSwipe))
        trail.removeAll { now - $0.at > 0.08 }
        return true
    }

    /// How fast the fingers were carrying the rows over their last moves.
    private func fingerSpeed() -> CGFloat { SpaceSwipe.speed(over: trail) }

    /// How fast what is under the fingers went along `trail`, its last
    /// places. The floating video's flick reads it the same way (Float.swift).
    static func speed(over trail: [(at: CFTimeInterval, x: CGFloat)]) -> CGFloat {
        guard let first = trail.first, let last = trail.last, last.at - first.at > 0.008 else { return 0 }
        return (last.x - first.x) / CGFloat(last.at - first.at)
    }

    /// Along the spaces' axis, whichever it is — for the bench.
    @discardableResult
    func moved(along travel: CGFloat) -> Bool {
        guard let browser else { return false }
        return browser.sidebar ? moved(dx: travel, dy: 0) : moved(dx: 0, dy: travel)
    }

    func ended(cancelled: Bool = false) {
        let held = holding
        tracking = false
        holding = false
        // The disc goes as the fingers do, whatever comes of the stroke.
        if let browser { pull(browser, 0) }
        guard let browser, axis == .across, held else { return }
        let travel = gathered.width
        let speed = fingerSpeed()
        let here = shown(browser)
        // Far enough, or a flick: short, but quick and still going that way
        // as the fingers let go. Only the distance counted, and a quick
        // stroke, over before it had gone far, snapped back as if not made.
        let flick = abs(travel) >= 12 && abs(speed) > 400 && (speed < 0) == (travel < 0)
        // The card for a new space takes a longer stroke, and no flick: as
        // far as closes the disc's ring (cardProgress).
        let far = toCard(travel, in: browser)
            ? SpaceSwipe.cardProgress(travel: travel, enough: SpaceSwipe.enough(for: browser)) >= 1
            : abs(travel) >= SpaceSwipe.enough(for: browser) || flick
        // Off the Library, or back onto it; or onto it from the first space.
        if fromLibrary || (travel > 0 && far && !cancelled && reachesLibrary(browser)) {
            let leaves = fromLibrary && !cancelled && travel < 0 && (far || browser.spaceSwipe < SpaceSwipe.page(browser) / 2)
            return leaves ? closeLibrary(browser, speed: speed) : openLibrary(browser, speed: speed)
        }
        // Fingers to the left, or up, bring what is next.
        let target = cancelled || !far ? here : here + (travel < 0 ? 1 : -1)
        if target != here, let other = beyond(browser, target) {
            // On at the fingers' own speed, as within the profile (slide).
            letGoSpeed = speed
            leave(browser, for: other, step: target - here)
            letGoSpeed = nil
            return
        }
        guard target != here, target >= 0, target <= furthest(browser) else {
            // Back where they were: the space on screen, or on its way in.
            if let coming = browser.spaceComing, !browser.makingSpace, !Motion.reduced {
                letGoSpeed = speed
                bring(browser, coming, step: lastStep)
                letGoSpeed = nil
            } else if Motion.reduced {
                browser.spaceSwipe = 0
            } else {
                SwipeGlide.start(browser, to: 0, speed: speed)
            }
            return
        }
        letGoSpeed = speed
        slide(browser, to: target, from: here)
        letGoSpeed = nil
    }

    /// Nothing that way: the rows give a little, and come back. Toward the
    /// card for a new space they go heavily, for it not to come by chance.
    private func resisted(_ travel: CGFloat, in browser: Browser) -> CGFloat {
        if fromLibrary { return travel > 0 ? travel / 4 : travel }
        let here = shown(browser)
        let blocked = (travel > 0 && here == 0 && browser.profileBeyond(-1) == nil && !reachesLibrary(browser))
            || (travel < 0 && here >= furthest(browser))
        return blocked ? travel / 4 : toCard(travel, in: browser) ? travel * SpaceSwipe.cardWeight : travel
    }

    // MARK: - the Library, before the first space

    /// Whether what lies before the space shown is the Library: the first
    /// space of all, in a column with room for it.
    func reachesLibrary(_ browser: Browser) -> Bool {
        browser.sidebar && !browser.layout.iconColumn && !browser.makingSpace && shown(browser) == 0
            && browser.profileBeyond(-1) == nil
    }

    /// The rows where the fingers have them, the Library with them while it
    /// is in sight: no further in than its place, or off it than the rows'.
    private func carry(_ browser: Browser, to place: CGFloat) {
        guard fromLibrary || (place > 0 && reachesLibrary(browser)) else { return browser.spaceSwipe = place }
        let width = SpaceSwipe.page(browser)
        if place > 0 { browser.placeLibrary(.moving) }
        browser.spaceSwipe = place < 0 ? place / 4 : place > width ? width + (place - width) / 4 : place
    }

    /// The wheel's notch or the mouse's buttons, to the Library or off it.
    /// False where they go from space to space.
    private func stepped(_ browser: Browser, _ step: Int) -> Bool {
        if browser.libraryOpen {
            if step > 0 { closeLibrary(browser) }
            return true
        }
        guard step < 0, reachesLibrary(browser) else { return false }
        openLibrary(browser)
        return true
    }

    /// The Library standing open, ready to be moved off: the rows a page
    /// along, where it comes from, and nothing seen to change.
    func liftLibrary(_ browser: Browser) {
        browser.libraryComes(false)
        guard browser.librarySlide.place == .open else { return }
        browser.placeLibrary(.moving)
        browser.spaceSwipe = SpaceSwipe.page(browser)
    }

    /// The Library brought in, the rows carried out ahead of it, from
    /// wherever the fingers left them or from rest.
    func openLibrary(_ browser: Browser, speed: CGFloat? = nil) {
        guard browser.sidebar, !browser.layout.iconColumn else { return }
        land(browser)
        if browser.makingSpace {
            browser.cancelSpaceCreation()
            browser.makingSpace = false
        }
        if browser.bookmarksOpen { browser.bookmarksOpen = false }
        browser.libraryComes(true)
        guard browser.librarySlide.place != .open else { return }
        resting = Date().addingTimeInterval(SpaceSwipe.rest)
        lastStep = -1
        guard !Motion.reduced else {
            SwipeGlide.stop()
            withAnimation(Motion.dissolve) { browser.placeLibrary(.open) }
            browser.spaceSwipe = 0
            return
        }
        SwipeGlide.pause()
        browser.placeLibrary(.moving)
        SwipeGlide.start(browser, to: SpaceSwipe.page(browser), speed: speed) { [weak browser] in
            guard let browser, browser.libraryOpen else { return }
            // In its place before the rows are back in theirs, under it.
            browser.placeLibrary(.open)
            browser.spaceSwipe = 0
        }
    }

    /// The Library carried out the way it came, the rows in after it.
    func closeLibrary(_ browser: Browser, speed: CGFloat? = nil) {
        guard browser.librarySlide.place != .away else { return browser.libraryComes(false) }
        resting = Date().addingTimeInterval(SpaceSwipe.rest)
        lastStep = 1
        guard !Motion.reduced else {
            SwipeGlide.stop()
            browser.libraryComes(false)
            withAnimation(Motion.dissolve) { browser.placeLibrary(.away) }
            browser.spaceSwipe = 0
            return
        }
        SwipeGlide.pause()
        liftLibrary(browser)
        // The rows' place takes it out of sight (Browser.spaceSwipe).
        SwipeGlide.start(browser, to: 0, speed: speed)
    }

    /// Fingers going from the last space toward the card for a new one.
    private func toCard(_ travel: CGFloat, in browser: Browser) -> Bool {
        travel < 0 && !fromLibrary && !browser.makingSpace && shown(browser) == browser.spaces.count - 1 && beyond(browser, browser.spaces.count) == nil
    }

    /// The pages carry on the way the fingers went until the next one is
    /// where this one was; then it becomes the one on screen, in the same
    /// frame and without anything moving — it was already there. One past
    /// the last space is the card for a new one.
    func slide(_ browser: Browser, to target: Int, from here: Int) {
        let width = SpaceSwipe.page(browser)
        var target = target
        if browser.makingSpace, target != browser.spaces.count {
            browser.cancelSpaceCreation()
            // Off the card now, the rows where they are: left on it until
            // the space behind it was taken, a moment after its rows
            // stopped, the next stroke back started from the card again,
            // and brought that same space back.
            browser.makingSpace = false
            // Spaces are off, and the card was only looked at: back to the
            // space it came over, not to the last of those kept from when
            // they were on.
            if !browser.showsSpaces { target = taken(browser) }
            let shift = CGFloat(browser.spaces.count - taken(browser)) * width
            browser.spaceSwipe -= shift
            SwipeGlide.rebase(by: -shift)
            base -= shift
        }
        let away: CGFloat = target > here ? -1 : 1
        browser.spaceStep = target > here ? 1 : -1
        resting = Date().addingTimeInterval(SpaceSwipe.rest)
        lastStep = browser.spaceStep
        // Another space: its page in front the moment the fingers let go,
        // its rows carried on into place from where they left them, and the
        // space taken once they stand there (bring). The card for a new
        // space, as before.
        if target < browser.spaces.count, !Motion.reduced {
            bring(browser, browser.spaces[target].id, step: target > here ? 1 : -1)
            return
        }
        // From the space the column shows, taken first.
        land(browser)
        // Carried there a frame at a time, as a space's rows are (bring):
        // carried as one animation to their end, the last space's rows took
        // where they stop for the place they park, out of sight four pages
        // on, and were animated there, passing back across the column, whole,
        // as the card came in.
        let arrived = {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if target == browser.spaces.count {
                    browser.makingSpace = true
                } else {
                    browser.makingSpace = false
                    browser.switchSpace(to: browser.spaces[target].id)
                }
                browser.spaceSwipe = 0
            }
        }
        if Motion.reduced { return arrived() }
        SwipeGlide.start(browser, to: away * width, speed: letGoSpeed, done: arrived)
    }
}

// MARK: - the card

/// A new space, made where the next one would have been: its name, its
/// icon, and on its way. Escape, Cancel or two fingers back leave it.
struct NewSpaceCard: View {
    @ObservedObject var browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    /// In the bar across the top: one row, the height of the tabs.
    var inline = false
    /// What the bar has for it, inline.
    var room: CGFloat = .infinity
    @State private var name = ""
    @State private var icon = "briefcase"
    @State private var choosing = false
    /// Its colour, by its place in Spaces.colours; 0 for none.
    @State private var colour = 0
    /// Signed in where the other spaces are, starting with a copy of that, or afresh.
    @State private var signIns = SignInStart.shared
    @State private var hovering = false
    @FocusState private var typing: Bool

    /// The bar's row with all of its field, for the bar to keep that much
    /// clear of what moves the window.
    static let wide: CGFloat = 600
    /// That row but for the field: the icon, the sign-ins and the pills.
    static let besideField: CGFloat = 428

    /// The name's field gives way first, where the bar is short of room, and
    /// still shows a name of ten letters.
    static func field(in room: CGFloat) -> CGFloat { min(170, max(100, room - besideField)) }

    /// What a test run's card comes up filled in with, for a picture: a
    /// hidden window types nothing and hands a click to no button.
    static var staged: (name: String, icon: String?, colour: Int, signIns: SignInStart)?

    private var saying: String {
        signIns.saying(home: SignInCopy.home(among: browser.spaces, owns: Spaces.ownsStore), apart: apart)
    }

    /// Whether no space here shares its sign-ins.
    private var apart: Bool { SignInCopy.apart(browser.spaces, owns: Spaces.ownsStore) }

    var body: some View {
        Group {
            if inline {
                // The bar's row: the icon, the name, the sign-ins, and on its way.
                HStack(spacing: 8) {
                    pick(size: 13, box: CGSize(width: 28, height: 26))
                    field
                        .frame(width: Self.field(in: room))
                    Segmented(options: SignInStart.allCases.map { ($0, $0 == .shared && apart ? $0.name : $0.nameInBar) }, selection: $signIns)
                        .fixedSize()
                        .help(saying)
                    Pill("Cancel") { cancel() }
                    Pill("Create", filled: true) { create() }
                }
                .frame(height: layout.strip)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 6) {
                        Text("New space")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Spacer(minLength: 0)
                        pick(size: 13, box: CGSize(width: 26, height: 26))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        label("Name")
                        field
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        label("Colour")
                        HStack(spacing: 8) {
                            ForEach(Spaces.colours.indices, id: \.self) { index in swatch(index) }
                        }
                    }
                    // Most people want Google and the rest to know them here too;
                    // some to sign out here alone, or in as someone else.
                    VStack(alignment: .leading, spacing: 8) {
                        label("Sign-ins")
                        Segmented(options: SignInStart.allCases.map { ($0, $0.name) }, selection: $signIns, wide: true)
                        Text(saying)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        Pill("Cancel", large: true) { cancel() }
                        Pill("Create", filled: true, large: true) { create() }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity)
                .elevated(.float, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.bottom, 8)
            }
        }
        .onAppear {
            icon = browser.freeIcon
            if Store.testing, let staged = Self.staged {
                (name, icon, colour, signIns) = (staged.name, staged.icon ?? icon, staged.colour, staged.signIns)
            }
            DispatchQueue.main.async { typing = true }
        }
        .onExitCommand(perform: cancel)
    }

    /// The space's icon, and a click on it for the others: they aren't all
    /// laid out in the card.
    private func pick(size: CGFloat, box: CGSize) -> some View {
        Button { choosing = true } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: box.width, height: box.height)
                .background(
                    RoundedRectangle(cornerRadius: inline ? 8 : 10, style: .continuous)
                        .fill(hovering || choosing ? Palette.hover : .clear)
                )
                .contentShape(Rectangle())
                .id(icon)
                .transition(.opacity)
        }
        .buttonStyle(Gives(to: 0.92))
        .hovers($hovering)
        .help(inline ? "New space — choose its icon" : "Choose an icon")
        .popover(isPresented: $choosing, hangingFrom: .bottom) { icons }
    }

    private func label(_ words: String) -> some View {
        Text(words).font(.system(size: 12)).foregroundStyle(Palette.muted)
    }

    private func swatch(_ index: Int) -> some View {
        let none = index == 0
        return Hovered { hovering in
            Button { colour = index } label: {
                Circle()
                    .fill(none ? Palette.frame : Spaces.colours[index])
                    .overlay { if none { Circle().strokeBorder(Palette.faint, lineWidth: 1) } }
                    .frame(width: 22, height: 22)
                    .overlay {
                        // The ring the chosen one wears, fainter, under
                        // the pointer.
                        if colour == index {
                            Circle().strokeBorder(Palette.ink, lineWidth: 1.5).padding(-3.5)
                        } else if hovering {
                            Circle().strokeBorder(Palette.ring, lineWidth: 1.5).padding(-3.5)
                        }
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(Gives(to: 0.92))
        }
        .help(none ? "No colour" : Spaces.colourNames[index])
        .accessibilityLabel(none ? "No colour" : Spaces.colourNames[index])
        .accessibilityAddTraits(colour == index ? .isSelected : [])
    }

    private var field: some View {
        TextField(inline ? "New space" : "Name", text: $name)
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: inline ? 26 : 32)
            .background(RoundedRectangle(cornerRadius: inline ? 8 : 10, style: .continuous).fill(Palette.fill))
            .overlay {
                if typing, !inline {
                    // Three points out from the field, so three rounder (Radius).
                    RoundedRectangle(cornerRadius: Radius.card + 3, style: .continuous)
                        // The colour being picked for it, as it will wear it.
                        .strokeBorder(Palette.accent(colour > 0 ? Spaces.colours[colour] : nil), lineWidth: 2)
                        .padding(-3)
                }
            }
            .focused($typing)
            .onSubmit(create)
    }

    /// Every icon, a few to a row, the chosen one on a grey of its own;
    /// picking one puts the list away.
    private var icons: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(28), spacing: 4), count: 6), spacing: 4) {
            ForEach(Array(zip(Spaces.icons, Spaces.iconNames)), id: \.0) { symbol, name in
                // A button: the keyboard and VoiceOver can press it, it
                // answers the pointer and gives under the press. It was a
                // tap on a picture.
                Hovered { hovering in
                    Button {
                        withAnimation(Motion.quick) { icon = symbol }
                        choosing = false
                        typing = true
                    } label: {
                        Image(systemName: symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(symbol == icon || hovering ? Palette.ink : Palette.muted)
                            .frame(width: 28, height: 28)
                            .background(
                                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                                    .fill(symbol == icon ? Palette.wash : hovering ? Palette.hover : .clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Gives(to: 0.9))
                }
                .help(name)
                .accessibilityLabel(name)
                .accessibilityAddTraits(symbol == icon ? .isSelected : [])
            }
        }
        .padding(10)
    }

    private func create() {
        let named = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !named.isEmpty else { typing = true; return }
        browser.addSpace(named: named, icon: icon, colour: colour, signIns: signIns)
    }

    /// Back to the space it was made from, the way it came.
    private func cancel() {
        browser.cancelSpaceCreation()
        let back = browser.spaces.firstIndex { $0.id == browser.spaceID } ?? 0
        SpaceSwipe.shared.slide(browser, to: back, from: browser.spaces.count)
    }
}

/// How far a swipe between spaces has carried the rows (`Browser.spaceSwipe`).
final class SwipeOffset: ObservableObject {
    @Published var value: CGFloat = 0
}

/// Which way a swipe between spaces has carried the rows, -1, 0 or 1
/// (`Browser.swipeSide`): what decides whether a neighbour's rows are drawn.
/// Kept apart, for the pages alone (SwipeSided): published by the browser,
/// each swipe's start and end drew the whole window again, every row with
/// it, and the rows waited up to a tenth of a second to follow the fingers.
final class SwipeSide: ObservableObject {
    @Published var value = 0
}

/// The page or pair of the space on its way in, on the stage ahead of the
/// space (`Browser.ahead`), for SplitStage alone. Told again only as it
/// changes: the slide's halfway point sets it once, and every way of taking
/// the space clears it, most of them when it is already clear.
final class PageAhead: ObservableObject {
    struct Shown {
        /// The page in front: the one focused, for a pair.
        let front: Tab
        /// Every page on the stage, in the pair's order.
        let tabs: [Tab]
        /// The pair, as that space's row has it.
        let split: TabSplit?
    }

    @Published private(set) var shown: Shown?

    func show(_ next: Shown?) {
        guard next?.front !== shown?.front || next?.split != shown?.split
                || next?.tabs.map(ObjectIdentifier.init) != shown?.tabs.map(ObjectIdentifier.init) else { return }
        shown = next
    }
}

/// The two pages a swipe has in sight, side by side (`Browser.swipeBlend`):
/// the window's colour goes from the one's to the other's as the rows do,
/// where it waited for the fingers to let go and came a beat after them.
/// Kept apart, as SwipeSide is, for the washes and the space buttons alone,
/// and told again only as the rows pass from one pair to the next; how far
/// along they are changes with every step, and is kept apart too
/// (SwipeToward).
final class SwipeBlend: ObservableObject {
    @Published private(set) var ends: SwipeEnds?
    /// The space more than half in sight: its button the one lit.
    @Published private(set) var lit: UUID?

    /// Nothing changes while a swipe isn't told (SpaceWash's preview).
    static let still = SwipeBlend()

    func show(_ ends: SwipeEnds?, toward: CGFloat) {
        if ends != self.ends { self.ends = ends }
        // The card for a new space has no button: the last space's stays lit.
        let half = ends.flatMap { toward > 0.5 ? $0.far ?? $0.near : $0.near ?? $0.far }
        if half != lit { lit = half }
    }
}

/// Two pages a swipe has in sight: `near` the space the rows are leaving,
/// `far` the one a page further along. Nil is the card for a new space,
/// which has no colour. Where nothing is drawn — before the first space,
/// past the last with another profile's next — the other one stands in, so
/// the colour stays as it is. The spaces by their ids alone: made and
/// compared at every step of a swipe, it holds nothing slow to compare.
struct SwipeEnds: Equatable {
    let near: UUID?
    let far: UUID?
    /// Where they sit among the spaces, for the mark on their buttons: one
    /// past an end where nothing, or the card, is drawn.
    let nearAt: Int
    let farAt: Int

    /// Where the mark on the space buttons stands, `toward` of the way from
    /// the near one's button to the far one's (SpaceMark).
    func place(_ toward: CGFloat, count: Int) -> CGFloat {
        let place = CGFloat(nearAt) + CGFloat(farAt - nearAt) * toward
        return min(max(place, 0), CGFloat(max(count - 1, 0)))
    }

    /// What a page washes the chrome with, as strongly and as grained as
    /// its space asks: nothing, at Subtle and with no grain, for a space
    /// with no colour and for the card (Browser.washStrength, washGrain).
    static func worn(_ id: UUID?, in spaces: [Space]) -> (look: SpaceLook?, strength: SpaceStrength, grain: Double) {
        guard let space = spaces.first(where: { $0.id == id }), let look = space.look else { return (nil, .subtle, 0) }
        return (look, space.washStrength, space.washGrain)
    }
}

/// How far a swipe has carried the rows from its near page to its far one,
/// 0 to 1 (`Browser.swipeToward`): the one value the washes and the mark
/// follow, the views that draw the spaces left alone.
final class SwipeToward: ObservableObject {
    @Published var value: CGFloat = 0

    /// How many steps it is told in from one page to the next: more than
    /// the shades between two washes at their strongest, or the pixels
    /// from one space's button to the next, and a slow swipe's two hundred
    /// events a page draw the colour again no more often than this.
    static let steps: CGFloat = 64

    static let still = SwipeToward()
}

/// How much of one of the two pages a swipe has in sight is drawn: all of
/// the near one's colour at the start, all of the far one's a page along.
/// On its own, as SwipeShift is, so that at each step only the fade is
/// drawn again, not what it fades.
struct SwipeWeight: ViewModifier {
    enum Side { case near, far }
    @ObservedObject var toward: SwipeToward
    /// Nil when nothing is under way: drawn whole.
    let side: Side?
    /// How much of what is under it the far one hides once it is whole.
    /// The near one, under it, is drawn a little stronger for that, so the
    /// two together cover what one would: each simply faded against the
    /// other, the colour thinned halfway between two spaces.
    var under: Double = 0

    func body(content: Content) -> some View {
        content.opacity(SwipeWeight.weight(side, toward: toward.value, under: under))
    }

    static func weight(_ side: Side?, toward: CGFloat, under: Double) -> Double {
        let toward = Double(min(max(toward, 0), 1))
        switch side {
        case .near?: return (1 - toward) / max(1 - under * toward, 0.001)
        case .far?: return toward
        case nil: return 1
        }
    }
}

/// How far a stroke toward the card for a new space has come, 0 to 1
/// (`Browser.cardPull`, SpaceSwipe.cardProgress). Kept apart, for the disc
/// alone (CardDisc): it changes with every event of that stroke, and the
/// disc is all that is drawn again for it.
final class CardPull: ObservableObject {
    @Published var progress: CGFloat = 0
}

/// A stroke toward the card closing: true once each time it comes to where
/// letting go brings the card, not again until it has turned back from
/// there and closed anew. One tap per arming (SpaceSwipe.pull).
struct CardArming {
    private(set) var armed = false

    mutating func closes(at progress: CGFloat) -> Bool {
        let now = progress >= 1
        defer { armed = now }
        return now && !armed
    }
}

/// The disc a stroke toward the card for a new space brings in, at the
/// edge the card comes from: the back swipe's disc (Stage.swift), with a +.
/// A line of ink winds round it as the fingers go and unwinds if they turn
/// back; where it closes, letting go brings the card, and the disc says so
/// by filling in, the + in the ground's colour on ink. Without it nothing
/// said how far was far enough, and letting go was the only way to find out.
///
/// It follows the fingers directly, as that disc does, so with Reduce
/// Motion on it still winds; the fill comes at once either way. Only this
/// view watches the stroke (CardPull).
struct CardDisc: View {
    @ObservedObject var pull: CardPull

    var body: some View {
        let progress = pull.progress
        let armed = progress >= 1
        ZStack {
            if progress > 0 {
                ZStack {
                    if armed { Circle().fill(Palette.ink) }
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(Palette.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(0.75)
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(armed ? Palette.ground : Palette.ink.opacity(0.4 + 0.6 * progress))
                }
                .frame(width: 52, height: 52)
                .elevated(.float, in: Circle())
                // A little way in from the edge, and further as it closes.
                .scaleEffect(0.86 + 0.14 * progress)
                .offset(x: -(10 + 14 * progress))
                // Its frame is its own size, so it grows from where it is.
                .transition(.pop)
            }
        }
        .animation(Motion.dissolve, value: progress > 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Out of sight while a swipe is under way.
struct SwipeHides: ViewModifier {
    @ObservedObject var side: SwipeSide

    func body(content: Content) -> some View {
        content.opacity(side.value == 0 ? 1 : 0)
    }
}

/// The card for a new space beside the last, while the fingers bring it.
/// Its own view, told only what it needs: drawn by the column, in a closure
/// holding all of it, each swipe's start built the column's graph over
/// again, about 30 ms before the rows moved.
struct SwipeCard: View {
    @ObservedObject var side: SwipeSide
    let browser: Browser
    /// Where this window has its tabs (#502).
    private var layout: TabLayout { browser.layout }
    var at = 0
    var width: CGFloat = 0
    /// In the bar across the top: one row, coming up from below.
    var inline = false

    var body: some View {
        if inline, side.value < 0 {
            NewSpaceCard(browser: browser, inline: true, room: width)
                .fixedSize()
                .allowsHitTesting(false)
                .modifier(SwipeShift(offset: browser.spaceSwipeOffset, by: layout.strip))
        } else if !inline, side.value < 0, at + 1 >= browser.spaces.count, browser.drawsPage(after: at) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                NewSpaceCard(browser: browser)
            }
            .frame(maxHeight: .infinity)
            .padding(.horizontal, Metrics.sideInset)
            .frame(width: width, alignment: .topLeading)
            .modifier(SwipeShift(offset: browser.spaceSwipeOffset, by: width, across: true))
        }
    }
}

/// Content made again only as the swipe turns to another side.
struct SwipeSided<Content: View>: View {
    @ObservedObject var side: SwipeSide
    @ViewBuilder var content: (Int) -> Content

    var body: some View { content(side.value) }
}

/// Moves what it is put on with the swipe, `by` further, along one axis: the
/// one view that redraws as the fingers go.
struct SwipeShift: ViewModifier {
    @ObservedObject var offset: SwipeOffset
    var by: CGFloat = 0
    var across = false
    /// A page's width, for a page of the map: out of the way, standing
    /// still, while nothing moves or while it is a whole page or more away.
    var park: CGFloat?
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let shift = place
        return content.offset(x: across ? shift : 0, y: across ? 0 : shift)
            // Parked, hidden as well as out of the way: it lay over the
            // page, under it, and whatever moved in its rows — the ring of a
            // tab loading — drew the window again at every frame, for as
            // long as the tab took (idea 847).
            .opacity(parked ? 0 : 1)
    }

    private var parked: Bool {
        guard let park else { return false }
        return SwipeShift.parks(offset: offset.value, by: by, park: park)
    }

    /// Whether a page of the map stands out of the way: while nothing
    /// moves, or while it is more than a page off. Not at exactly a page
    /// off: that is where the rows end as they are carried off, and where
    /// another profile's window, coming in, starts its own from rest
    /// (SpaceSwipe.arrival).
    static func parks(offset: CGFloat, by: CGFloat, park: CGFloat) -> Bool {
        offset == 0 || abs(offset + by) > park
    }

    /// Where a page is drawn along the swipe's axis, `offset` along it:
    /// parked, four pages to the right whichever way the swipe goes. So
    /// nothing may animate the rows from or to a parked place, or they
    /// cross the column from the right; they are moved a frame at a time
    /// (SwipeGlide) instead.
    static func place(offset: CGFloat, by: CGFloat, park: CGFloat?) -> CGFloat {
        if let park, parks(offset: offset, by: by, park: park) { return 4 * park }
        return offset + by
    }

    private var place: CGFloat {
        let shift = SwipeShift.place(offset: offset.value, by: by, park: park)
        if parked { return shift }
        // On the screen's own pixels: moved by fractions of one, the titles
        // were drawn afresh at each frame, a little further between two
        // pixels, and flickered as the rows went slowly by.
        return (shift * scale).rounded() / scale
    }
}

/// The rows carried the rest of the way into place after a space has come
/// — let go of mid-swipe, or with ⌃1–⌃9 — on a spring, a frame at a time,
/// set as the fingers set them. Not a SwiftUI animation: in one, the rows
/// just given another space's tabs (Browser.rowKey) were caught changing —
/// their titles faded over, and the ground of the tab in front glided after
/// its row, out of step with it.
///
/// Critically damped, as Arc's and Dia's spaces move: under way gently with
/// ⌃1–⌃9, or on at the fingers' own speed as they let go, slowing into place
/// and never past it, settled in about a fifth of a second. Eased out over
/// a fixed 0.22 s, it set off at its fastest whatever the fingers had been
/// doing, and the rows whipped across rather than travelled.
@MainActor
final class SwipeGlide: NSObject {
    private static var current: SwipeGlide?

    private let browser: Browser
    private var from: CGFloat
    private var to: CGFloat
    private let speed: CGFloat?
    /// What to do as the rows come within a few points of their place,
    /// once: the space taken there (SpaceSwipe.bring), its rows' place
    /// handed back. Taken only once they stood still, the step that takes
    /// it fell late — a stroke begun before had to wait for it first.
    private var land: (() -> CGFloat)?
    /// What to do once the rows are halfway there, once (SpaceSwipe.glide).
    private var halfway: (() -> Void)?
    private let done: () -> Void
    private var began: CFTimeInterval?
    private var stepped: CFTimeInterval = 0
    private var link: CADisplayLink?
    /// Steps it on when no frame comes: a window that isn't drawn — a hidden
    /// one, as the bench's — gets none, and the rows stayed out of place.
    private var watch: Timer?
    /// How quickly the spring pulls, a second (Motion.spacePull).
    private static let pull = Motion.spacePull

    private init(_ browser: Browser, to: CGFloat, speed: CGFloat?, land: (() -> CGFloat)?,
                 halfway: (() -> Void)?, done: @escaping () -> Void) {
        self.browser = browser
        from = browser.spaceSwipe
        self.to = to
        self.speed = speed
        self.land = land
        self.halfway = halfway
        self.done = done
    }

    /// How many slides have set off, for the bench ("spacestroke").
    static var started = 0

    /// From where the rows are now to `to`, setting off at `speed` points a
    /// second — the fingers' own; without, at half the spring's own pace —
    /// `halfway` once half the way is behind them, `land` as they come
    /// within a few points of it, and then `done`.
    static func start(_ browser: Browser, to: CGFloat = 0, speed: CGFloat? = nil,
                      land: (() -> CGFloat)? = nil, halfway: (() -> Void)? = nil, done: @escaping () -> Void = {}) {
        stop()
        started += 1
        let glide = SwipeGlide(browser, to: to, speed: speed, land: land, halfway: halfway, done: done)
        guard let view = browser.window?.contentView else {
            glide.finish()
            return
        }
        current = glide
        let link = view.displayLink(target: glide, selector: #selector(frame))
        // As fast as the screen goes, for the moment it lasts:
        // left to choose, the system stepped it at 60 or less on a 120 Hz
        // screen, and the rows moved in visible steps.
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        glide.link = link
        link.add(to: .main, forMode: .common)
        let watch = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak glide] _ in
            MainActor.assumeIsolated {
                guard let glide, CACurrentMediaTime() - glide.stepped > 0.05 else { return }
                glide.step(at: CACurrentMediaTime())
            }
        }
        glide.watch = watch
        RunLoop.main.add(watch, forMode: .common)
    }

    /// The fingers have the rows now, or another slide does: this one
    /// done at once, where it was going — a space on its way in comes.
    static func stop() {
        guard let glide = current else { return }
        current = nil
        glide.end()
        glide.finish()
    }

    /// No slide under way.
    static var idle: Bool { current == nil }

    /// The fingers have the rows: this one stopped where it had them, and
    /// nothing more done.
    static func pause() {
        current?.end()
        current = nil
    }

    /// The rows' place moved by `shift` under it, the same frame as the
    /// rows: a space taken while it slides (SpaceSwipe.land).
    static func rebase(by shift: CGFloat) {
        guard let glide = current else { return }
        glide.from += shift
        glide.to += shift
    }

    /// In its place: landed, if it hadn't, and done.
    private func finish() {
        if let halfway {
            self.halfway = nil
            halfway()
        }
        if let land {
            self.land = nil
            to = land()
        }
        browser.spaceSwipe = to
        done()
    }

    private func end() {
        link?.invalidate()
        watch?.invalidate()
    }

    @objc private func frame(_ link: CADisplayLink) { step(at: link.timestamp) }

    private func step(at now: CFTimeInterval) {
        stepped = CACurrentMediaTime()
        // Timed from the first frame, not from the call: the frame that
        // brings a space comes late, and timed from before it, the rows
        // jumped most of the way in at once.
        let began = self.began ?? now
        self.began = began
        let t = now - began
        let x0 = Double(from - to)
        let (x, v) = Self.travel(from: from - to, speed: speed, at: t)
        if abs(x) <= abs(x0) / 2, let halfway {
            self.halfway = nil
            halfway()
        }
        if abs(x) < 3, let land {
            self.land = nil
            to = land()
        }
        browser.spaceSwipe = to + CGFloat(x)
        guard Self.settled(x: x, v: v, at: t) else { return }
        end()
        if Self.current === self { Self.current = nil }
        finish()
    }

    /// How far from its place the rows are `t` seconds in, having set off
    /// `from` it at `speed`, and how fast they close in.
    static func travel(from: CGFloat, speed: CGFloat?, at t: Double) -> (x: Double, v: Double) {
        // x(t) = (x0 + (v0 + ωx0)t)e^(−ωt), its speed (v0 − ω(v0 + ωx0)t)e^(−ωt).
        // Not set off by the fingers (⌃1–⌃9, the menu, the mouse's
        // buttons): under way at once, gently. From rest, the first moment
        // barely moved and the key seemed not to have been taken; at the
        // spring's whole pace, the rows whipped off.
        let w = pull, x0 = Double(from), v0 = speed.map(Double.init) ?? -0.5 * w * x0
        let fade = exp(-w * t)
        var x = (x0 + (v0 + w * x0) * t) * fade
        let v = (v0 - w * (v0 + w * x0) * t) * fade
        // A flick faster than the spring would have it goes all the way and
        // stops there, rather than past its place and back.
        if x * x0 < 0 { x = 0 }
        return (x, v)
    }

    /// Close enough to stand in its place.
    static func settled(x: Double, v: Double, at t: Double) -> Bool {
        x == 0 || (abs(x) < 1 && abs(v) < 30) || t > 0.8
    }
}
