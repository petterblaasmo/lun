import AppKit

extension NSMenu {
    /// Opens the menu at `point` on screen, in `window`'s content view when
    /// there is one. With no view AppKit can't tell which screen the menu
    /// belongs to: near the foot of a screen with another display above it,
    /// it was fitted against the wrong one and opened far from its button,
    /// cut short with a scroll arrow (#495).
    func popUp(atScreen point: NSPoint, over window: NSWindow?) {
        let (at, view) = NSMenu.place(point, over: window)
        popUp(positioning: nil, at: at, in: view)
    }

    /// `point` on screen as `popUp(positioning:at:in:)` takes it: in
    /// `window`'s content view, or on screen with no view.
    static func place(_ point: NSPoint, over window: NSWindow?) -> (point: NSPoint, view: NSView?) {
        guard let window, let view = window.contentView else { return (point, nil) }
        return (view.convert(window.convertPoint(fromScreen: point), from: nil), view)
    }
}
