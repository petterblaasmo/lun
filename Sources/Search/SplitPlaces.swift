import CoreGraphics

// A split's pages lie side by side or one above the other. Whatever counts
// along the way they lie — the stage's layout, its dividers, the places a tab
// is let go on — counts through these: in widths from the left, or in heights
// from the top.

extension TabSplit.Axis {
    /// A page shorter than this along the split is no use (see
    /// PaneStage.narrowest and lowest).
    var least: CGFloat { self == .horizontal ? PaneStage.narrowest : PaneStage.lowest }

    /// Its mark: two pages side by side, or one above the other.
    var symbol: String { self == .horizontal ? "rectangle.split.2x1" : "rectangle.split.1x2" }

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

/// The bands along a page's edges where a tab carried over it is let go to
/// split it. The sides are what they always were, and theirs are the
/// corners: the bands at the top and the foot have only what is between
/// them. The page's middle is none of theirs.
extension TabSplit.Edge {
    /// The sides reach in about a quarter of the page's width, and no less
    /// than this: carried across the middle of a page on its way elsewhere,
    /// a tab splits nothing.
    static let band: CGFloat = 120
    static let bandShare: CGFloat = 0.24
    /// The top and the foot, across the hand's way from the column, reach
    /// in less.
    static let lowBand: CGFloat = 64
    static let lowShare: CGFloat = 0.18

    /// How far in from this edge its band reaches, on a page of `size`.
    func reach(in size: CGSize) -> CGFloat {
        axis == .horizontal ? max(Self.band, size.width * Self.bandShare)
            : min(size.height / 2, max(Self.lowBand, size.height * Self.lowShare))
    }

    /// The edge of `edges` whose band `point`, from the page's top left, is
    /// in; nil in the middle. The band of the one `shown` already goes on
    /// for `slack` more.
    static func at(_ point: CGPoint, on size: CGSize, of edges: Set<Self>, shown: Self? = nil, slack: CGFloat = 0) -> Self? {
        allCases.first { edge in
            let off = switch edge {
            case .left: point.x
            case .right: size.width - point.x
            case .top: point.y
            case .bottom: size.height - point.y
            }
            return edges.contains(edge) && off <= edge.reach(in: size) + (edge == shown ? slack : 0)
        }
    }
}
