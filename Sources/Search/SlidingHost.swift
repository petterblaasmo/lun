import AppKit
import SwiftUI

/// What SwiftUI draws in a view of AppKit's laid over the pages, coming in
/// and going out: the find bar, the accounts under a sign-in box, Apple
/// Passwords' code card (PaneStage). A subview is there in one frame and
/// gone in the next, and a SwiftUI transition never reaches one, so every
/// other bar slid and these three blinked.
///
/// Only the layer is offset, by an animation of its own, and never its
/// transform, which AppKit puts back as it lays the view out. The frame is
/// left to whoever lays it out: a window resized, ⌘S or a divider on the
/// way has it in its place all along.
class SlidingHost<Content: View>: NSHostingView<Content> {
    /// On its way out: drawn as it was until it has faded, and nothing more.
    /// A click goes to what is under it, accessibility doesn't find it, and
    /// whoever asks whether it is open is told no.
    private(set) var leaving = false
    private var came = false
    /// Goes up with every coming and going, so the end of one that was
    /// overtaken doesn't take away what has come back (as Fold.slide's).
    private var slides = 0

    /// In from `offset` points under its place (over it, negative). Asked
    /// again while it is there, nothing; on its way out, it turns round from
    /// where it is on screen.
    func come(from offset: CGFloat, on kind: Motion.Kind) {
        guard leaving || !came else { return }
        let start = leaving ? shown : (offset, 0)
        came = true
        leaving = false
        setAccessibilityHidden(false)
        slide(from: start, to: (0, 1), on: kind)
    }

    /// In its place already, with nothing to see: it was drawn right there a
    /// frame ago by something else.
    func stand() {
        guard leaving || !came else { return }
        came = true
        leaving = false
        slides += 1
        setAccessibilityHidden(false)
        layer?.removeAnimation(forKey: SlideKey.offset)
        layer?.removeAnimation(forKey: SlideKey.fade)
    }

    /// Out to `offset`, then `gone`, which takes it out of its superview: at
    /// once where nothing should move. Asked again on the way, nothing.
    func go(to offset: CGFloat, on kind: Motion.Kind, then gone: @escaping @MainActor () -> Void) {
        guard !leaving else { return }
        leaving = true
        setAccessibilityHidden(true)
        // Keys it still has go back to the window now, as they do when a
        // view is taken out: fading, it went on taking what was typed.
        if let held = window?.firstResponder as? NSView, held.isDescendant(of: self) { window?.makeFirstResponder(nil) }
        slide(from: shown, to: (offset, 0), on: kind, then: gone)
    }

    /// Where it is on screen this moment, and how much it shows. Nil before
    /// it was ever drawn.
    var shown: (offset: CGFloat, opacity: CGFloat)? {
        guard let now = layer?.presentation() else { return nil }
        let offset = now.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
        return (offset * down, CGFloat(now.opacity))
    }

    /// Down is +y in a superview that is flipped, as the stage is.
    private var down: CGFloat { superview?.isFlipped == true ? 1 : -1 }

    private func slide(from start: (offset: CGFloat, opacity: CGFloat)?, to end: (offset: CGFloat, opacity: CGFloat),
                       on kind: Motion.Kind, then done: (@MainActor () -> Void)? = nil) {
        slides += 1
        let slide = slides
        wantsLayer = true
        guard window != nil, let layer, let start,
              let moving = Motion.animation(kind, keyPath: "transform.translation.y"),
              let fading = Motion.animation(kind, keyPath: "opacity")
        else {
            layer?.removeAnimation(forKey: SlideKey.offset)
            layer?.removeAnimation(forKey: SlideKey.fade)
            done?()
            return
        }
        // Reduce Motion keeps a fade, on the kinds that are one, and
        // nothing travels with it.
        let way = Motion.reduced ? 0 : down
        moving.fromValue = start.offset * way
        moving.toValue = end.offset * way
        fading.fromValue = start.opacity
        fading.toValue = end.opacity
        // Held at the end until it is taken away, or it stood there whole
        // again for a frame.
        for animation in [moving, fading] where done != nil {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, slide == self.slides else { return }
                done?()
            }
        }
        layer.add(moving, forKey: SlideKey.offset)
        layer.add(fading, forKey: SlideKey.fade)
        CATransaction.commit()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        leaving ? nil : super.hitTest(point)
    }

    override func accessibilityChildren() -> [Any]? {
        leaving ? [] : super.accessibilityChildren()
    }
}

private enum SlideKey {
    static let offset = "slide.offset"
    static let fade = "slide.fade"
}
