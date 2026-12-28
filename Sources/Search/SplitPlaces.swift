import CoreGraphics

// A split's pages lie side by side or one above the other. Whatever counts
// along the way they lie — the stage's layout, its dividers, the places a tab
// is let go on — counts through these: in widths from the left, or in heights
// from the top.

extension TabSplit.Axis {
    /// A page shorter than this along the split is no use (see
    /// PaneStage.narrowest and lowest).
    var least: CGFloat { self == .horizontal ? PaneStage.narrowest : PaneStage.lowest }

    func length(_ size: CGSize) -> CGFloat { self == .horizontal ? size.width : size.height }

    func start(_ rect: CGRect) -> CGFloat { self == .horizontal ? rect.minX : rect.minY }

    func along(_ point: CGPoint) -> CGFloat { self == .horizontal ? point.x : point.y }

    /// The part of `area` that begins `start` into it and goes on for
    /// `length`, as wide or as high as `area` the other way.
    func part(of area: CGRect, from start: CGFloat, length: CGFloat) -> CGRect {
        self == .horizontal
            ? CGRect(x: area.minX + start, y: area.minY, width: length, height: area.height)
            : CGRect(x: area.minX, y: area.minY + start, width: area.width, height: length)
    }

    /// What `count` pages have between them of `size`, less the gutters.
    func room(for count: Int, in size: CGSize) -> CGFloat {
        length(size) - CGFloat(max(0, count - 1)) * PaneStage.gutter
    }

    /// Whether `size` has room for `count` pages, none under `least`.
    func fits(_ count: Int, in size: CGSize) -> Bool {
        room(for: count, in: size) >= CGFloat(count) * least
    }
}
