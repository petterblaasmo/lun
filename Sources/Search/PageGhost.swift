import AppKit
import QuartzCore

/// The page as it was last drawn at its old size, over the page while that
/// is laid out at its new one: the folded column out for a look with "Page
/// makes room for the sidebar" on (PageRide.whole).
///
/// A page laid out once is at its new layout from one frame to the next,
/// its middle 128 points off with a column of 256. So both drawings are
/// stretched to the card at every frame (PageRide.layout), which puts what
/// is at the page's edges and in its middle where the card has it, and this
/// one fades to show the other once WebKit has drawn it.
///
/// Its layers are WebKit's own, copied with what they hold, not a picture:
/// taking one means waiting for the page, which is busy laying itself out.
@MainActor
final class PageGhost: FoldCover {
    /// The size the page had when it was drawn.
    let size: CGSize
    /// How wide it was laid out: more than that for a page wider than its
    /// window.
    let laid: CGFloat
    /// The width of the stage it was last put over.
    private(set) var over: CGFloat = 0
    private let copy: CALayer
    private(set) var goingAway = false
    private var turn = 0

    /// Past this many layers, copying them would cost the slide a frame:
    /// such a page goes to its new layout at once, stretched all the same.
    static let most = 3000

    /// Not a FoldCover's opaque ground: a page can be clear where it is
    /// drawn over the window's own colour.
    override var isOpaque: Bool { false }

    /// The drawing of `page`, or nil where it is too much to copy. Not an
    /// initialiser that gives up: that lets go of a view AppKit has not set
    /// up, which it raises an exception over.
    static func make(of page: CALayer, drawn size: CGSize, laid: CGFloat) -> PageGhost? {
        var budget = most
        return copy(page, &budget).map { PageGhost(showing: $0, drawn: size, laid: laid) }
    }

    private init(showing copy: CALayer, drawn size: CGSize, laid: CGFloat) {
        self.size = size
        self.laid = max(1, laid)
        self.copy = copy
        super.init(frame: CGRect(origin: .zero, size: size))
        wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        copy.removeAllAnimations()
        copy.opacity = 1
        copy.anchorPoint = .zero
        copy.position = .zero
        layer?.masksToBounds = true
        layer?.addSublayer(copy)
        CATransaction.commit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Over the page in `stage`, `stretch` as wide as it was drawn and cut at
    /// `width`, both in the terms of the page's drawing now, which the stage
    /// stretches together with this one.
    func lie(over stage: NSView, stretch: CGFloat, width: CGFloat) {
        over = stage.bounds.width
        let place = CGRect(x: stage.bounds.minX, y: stage.isFlipped ? stage.bounds.minY : stage.bounds.maxY - size.height,
                           width: min(width, size.width * stretch), height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if frame != place { frame = place }
        if copy.transform.m11 != stretch { copy.transform = CATransform3DMakeScale(stretch, 1, 1) }
        CATransaction.commit()
    }

    /// Faded out over the page's new drawing, and gone after it; or, the
    /// slide turned back to the size this was drawn at, in again.
    func fade(out: Bool) {
        guard out != goingAway else { return }
        goingAway = out
        turn += 1
        let turn = turn
        let from = copy.presentation()?.opacity ?? copy.opacity
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = out ? 0 : 1
        fade.duration = Motion.duration(.reveal)
        fade.timingFunction = Motion.timing(.reveal)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.goingAway, turn == self.turn else { return }
                self.removeFromSuperview()
            }
        }
        copy.opacity = out ? 0 : 1
        copy.add(fade, forKey: "fade")
        CATransaction.commit()
    }

    /// What `layer` shows, in layers of our own: the same surfaces, held for
    /// as long as this is. Video and other parts drawn by another process
    /// are hosted by their context, and go on playing here.
    private static func copy(_ layer: CALayer, _ budget: inout Int) -> CALayer? {
        budget -= 1
        guard budget >= 0 else { return nil }
        let kinds = ["CALayerHost", "CABackdropLayer", "CAShapeLayer", "CATransformLayer"].compactMap { NSClassFromString($0) as? CALayer.Type }
        let copy = (kinds.first { layer.isKind(of: $0) } ?? CALayer.self).init()
        copy.anchorPoint = layer.anchorPoint
        copy.anchorPointZ = layer.anchorPointZ
        copy.bounds = layer.bounds
        copy.position = layer.position
        copy.zPosition = layer.zPosition
        copy.transform = layer.transform
        copy.sublayerTransform = layer.sublayerTransform
        copy.isGeometryFlipped = layer.isGeometryFlipped
        copy.isDoubleSided = layer.isDoubleSided
        copy.isHidden = layer.isHidden
        copy.opacity = layer.opacity
        copy.allowsGroupOpacity = layer.allowsGroupOpacity
        copy.isOpaque = layer.isOpaque
        // WebKit has its tiles' edges left hard, since they meet: smoothed,
        // each was a hairline down the page as soon as it was drawn smaller.
        copy.allowsEdgeAntialiasing = layer.allowsEdgeAntialiasing
        copy.edgeAntialiasingMask = layer.edgeAntialiasingMask
        copy.masksToBounds = layer.masksToBounds
        copy.cornerRadius = layer.cornerRadius
        copy.cornerCurve = layer.cornerCurve
        copy.maskedCorners = layer.maskedCorners
        copy.backgroundColor = layer.backgroundColor
        copy.borderColor = layer.borderColor
        copy.borderWidth = layer.borderWidth
        copy.contentsScale = layer.contentsScale
        copy.contentsGravity = layer.contentsGravity
        copy.contentsRect = layer.contentsRect
        copy.contentsCenter = layer.contentsCenter
        copy.contentsFormat = layer.contentsFormat
        copy.minificationFilter = layer.minificationFilter
        copy.magnificationFilter = layer.magnificationFilter
        copy.compositingFilter = layer.compositingFilter
        copy.filters = layer.filters
        copy.backgroundFilters = layer.backgroundFilters
        copy.contents = layer.contents
        if let layer = layer as? CAShapeLayer, let copy = copy as? CAShapeLayer {
            copy.path = layer.path
            copy.fillColor = layer.fillColor
            copy.fillRule = layer.fillRule
        }
        if String(describing: type(of: copy)) == "CALayerHost", layer.responds(to: NSSelectorFromString("contextId")) {
            copy.setValue(layer.value(forKey: "contextId"), forKey: "contextId")
        }
        // An animation the page has running goes on from where it is.
        for key in layer.animationKeys() ?? [] {
            if let animation = layer.animation(forKey: key) { copy.add(animation, forKey: key) }
        }
        if let mask = layer.mask {
            guard let cut = Self.copy(mask, &budget) else { return nil }
            copy.mask = cut
        }
        for sub in layer.sublayers ?? [] {
            guard let below = Self.copy(sub, &budget) else { return nil }
            copy.addSublayer(below)
        }
        return copy
    }
}
