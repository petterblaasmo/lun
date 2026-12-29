import SwiftUI

// The column's edge past its widest and its narrowest.
//
// Pulled there, the edge stopped dead while the hand went on, and read as
// stuck. It goes on a few points now, less and less, for as long as it is
// held, and comes back as it is let go. Only the edge: the column is drawn
// that much wider or narrower and what is in it stays laid out as it was at
// the limit, the page beside it slides along without being laid out again,
// and the width kept is the limit's.

extension SideBar {
    /// As far as the edge goes past a limit, however long the pull.
    static let giveReach: CGFloat = 12

    /// How far past the column's widest (over nought) or its narrowest
    /// (under) the edge stands, pulled to where the column would be `wanted`
    /// wide: on whole pixels, so its line stays sharp. Not under the
    /// narrowest where the column goes to icons there (`narrows`): that pull
    /// already does something. Nought under Reduce Motion, which keeps the
    /// hard stop.
    static func give(_ wanted: CGFloat, narrows: Bool, scale: CGFloat = 2, reduced: Bool = Motion.reduced) -> CGFloat {
        let over = wanted > Metrics.sideMax ? wanted - Metrics.sideMax
            : !narrows && wanted < Metrics.sideMin ? wanted - Metrics.sideMin : 0
        guard over != 0, !reduced else { return 0 }
        let scale = max(1, scale)
        return (Float.stretch(over, reach: giveReach) * scale).rounded() / scale
    }

    /// The narrowest the column is ever drawn while its edge is held: what
    /// the page beside it is laid out for, once (ContentView.heldRoom).
    static func leastDrawn(narrows: Bool, reduced: Bool = Motion.reduced) -> CGFloat {
        narrows || reduced ? Metrics.sideMin : Metrics.sideMin - giveReach
    }

    /// Whether the hand is told as its pull takes the column from `was` to
    /// `width`: at the usual width as it takes hold, and at the limits as
    /// they are reached. Not while it is held there, nor going away again.
    static func tells(from was: CGFloat, to width: CGFloat?, narrows: Bool) -> Bool {
        guard let width, width != was else { return false }
        return width == Metrics.side || width == Metrics.sideMax || (width == Metrics.sideMin && !narrows)
    }
}

extension HeldEdges {
    /// How much of `side` is only what the edge gives past the column's
    /// limits: for what stays where the limit has it.
    var given: CGFloat {
        side.map { $0 - min(Metrics.sideMax, max(Metrics.sideMin, $0)) } ?? 0
    }
}
