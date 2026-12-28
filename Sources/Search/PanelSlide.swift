import SwiftUI
import WebKit

// The side panel opening and closing, the page beside it going along.
//
// It slides in from its own edge of the window on ⌘S's motion
// (Motion.docking), and the page gives it the room as it comes: the same
// hold, card and ride as the column's (Browser.holdPage, CardClip,
// PageRide), on the other side. The panel's edge, the page's and the card's
// corners are one motion, and a heavy page is laid out once, not at every
// width on the way. Before, the page was at its new width from one frame to
// the next and the panel faded in beside it.
//
// The panel is laid out as wide as it ends up and only carried, so its own
// page is never given another size either. Closing, it shows what it closed
// on until it is out of the window: closed as far as anyone asks, its page
// let go once it is out of sight (SidePanelPages.slidAway).

extension Browser {
    /// The side panel up (`out`) or closed, by `change`. At once, nothing
    /// sliding, where `sliding` is false: it came or went with a tab, which
    /// is a cut itself. As it was under Reduce Motion: the page its room at
    /// once, the panel fading (ContentView).
    func slidePanel(out: Bool, sliding: Bool = true, _ change: () -> Void) {
        // Up already, another page in it: nothing moves.
        guard sidePanelShown != out else { return change() }
        // Held back beside a private page, it isn't seen to go.
        guard sliding, !Motion.reduced, window != nil, out || !sidePanelHeld else {
            var still = Transaction()
            still.disablesAnimations = !Motion.reduced
            return withTransaction(still) { change() }
        }
        // The pages' own ground stays on, as in ⌘S's slide.
        let pages = shownPages
        pages.forEach { FoldCover.sliding.add($0) }
        holdTicket += 1
        let ticket = holdTicket
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if out {
                foldHold.startPanel()
            } else {
                SidePanelPages.shared.leave(in: self)
                foldHold.startPanel(closing: sidePanel) { [weak self] in
                    if let self { SidePanelPages.shared.slidAway(in: self) }
                }
            }
        }
        withAnimation(Motion.docking(out: out)) { change() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Motion.foldRested(out: out)) { [weak self] in
            pages.forEach { FoldCover.sliding.remove($0) }
            // ⌘S, or the panel again, since: that slide ends it.
            guard let self, ticket == self.holdTicket else { return }
            withTransaction(still) { self.foldHold.end() }
        }
    }
}
