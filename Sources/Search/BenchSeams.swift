#if BENCH
import AppKit
import ObjectiveC
import WebKit

/// The bench's `seam`, test runs only: a hidden probe's browser window told
/// it is in full screen, in or out of sight, or minimised, without AppKit
/// moving it or showing it. A hidden window never enters full screen and is never in
/// view, so the code that asks (the key monitor's Escape, idea 582; the
/// floating video waiting for the window to be out of sight, idea 470) is
/// reached only this way. The window's own class answers `styleMask` and
/// `occlusionState` as told, for that one window, and counts what reaches
/// it; every other window, and that one once let go, is answered as before.
/// (A subclass swapped in for the window's own broke SwiftUI's KVO on it.)
@MainActor
enum BenchSeams {
    /// Full screen as told, or AppKit's own (nil).
    nonisolated(unsafe) static var fullScreen: Bool?
    /// In sight as told, or AppKit's own (nil).
    nonisolated(unsafe) static var visible: Bool?
    /// Minimised as told, or AppKit's own (nil): a hidden window can't be
    /// put in the Dock without showing the app.
    nonisolated(unsafe) static var minimized: Bool?
    /// Parked off every screen as told, or by where the window is (nil): a
    /// hidden window is never ordered in to be parked (Browser.parked).
    nonisolated(unsafe) static var parked: Bool?
    /// Where the pointer is as told, on the screen, or the Mac's own (nil):
    /// a hidden window is never under the real one, so the folded tabs'
    /// edge (Fold.follow) is reached only this way.
    nonisolated(unsafe) static var pointer: NSPoint?
    /// Escape presses that went on to the window itself (sendEvent), where
    /// AppKit would take a window out of full screen on one.
    nonisolated(unsafe) static var escapes = 0
    /// Asks to leave or enter full screen, kept from AppKit while faked.
    nonisolated(unsafe) static var toggles = 0
    nonisolated(unsafe) private static weak var target: NSWindow?
    private static var installed: Set<ObjectIdentifier> = []

    /// A force click on a page, at a point of it in its own pixels: the
    /// mouse's press, what AppKit's recognizer tells WebKit and what it plays
    /// as the press goes all the way, in AppKit's order, then the finger
    /// moving on 60 points and lifting. The hit test, WebKit's question to
    /// the view and what the page makes of the mouse are the real ones; the
    /// recognizer finding the force is not, for it takes a finger. What is
    /// macOS's own to play (its preview, Look Up) is named and let go of
    /// instead of played: it would come up on the screen.
    static func force(_ page: WKWebView, at point: [Double], _ answer: @escaping ([String: Any]) -> Void) {
        guard let window = page.window,
              let finger = page.gestureRecognizers.first(where: { NSStringFromClass(type(of: $0)) == "NSImmediateActionGestureRecognizer" }),
              let webKit = finger.value(forKey: "delegate") as? NSObject,
              let place = class_getInstanceMethod(type(of: finger), #selector(NSGestureRecognizer.location(in:)))
        else { answer(["error": "no recognizer on the page"]); return }
        let zoom = Double(page.pageZoom)
        let local = NSPoint(x: point[0] * zoom, y: page.isFlipped ? point[1] * zoom : page.bounds.height - point[1] * zoom)
        let spot = page.convert(local, to: nil)
        // It has been pressed by nobody, so it is told where it was.
        let own = method_getImplementation(place)
        method_setImplementation(place, imp_implementationWithBlock({ (_: AnyObject, view: NSView) -> NSPoint in
            view.convert(spot, from: nil)
        } as @convention(block) (AnyObject, NSView) -> NSPoint))
        func mouse(_ type: NSEvent.EventType, _ dx: Double = 0) -> NSEvent? {
            NSEvent.mouseEvent(with: type, location: NSPoint(x: spot.x + dx, y: spot.y), modifierFlags: [],
                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)
        }
        func tell(_ who: NSObject, _ name: String) {
            let selector = NSSelectorFromString(name)
            if who.responds(to: selector) { who.perform(selector, with: finger) }
        }
        var played: NSObject?
        let steps: [() -> Void] = [
            { mouse(.leftMouseDown).map(page.mouseDown(with:)) },
            { tell(webKit, "immediateActionRecognizerWillPrepare:") },
            {
                tell(webKit, "immediateActionRecognizerWillBeginAnimation:")
                played = finger.value(forKey: "animationController") as? NSObject
                guard let ours = played as? ForcePeek else { return }
                tell(ours, "recognizerWillBeginAnimation:")
                tell(webKit, "immediateActionRecognizerDidUpdateAnimation:")
                tell(ours, "recognizerDidUpdateAnimation:")
            },
            {
                guard let ours = played as? ForcePeek else {
                    tell(webKit, "immediateActionRecognizerDidCancelAnimation:")
                    return
                }
                tell(webKit, "immediateActionRecognizerDidCompleteAnimation:")
                tell(ours, "recognizerDidCompleteAnimation:")
            },
            { for step in 1...6 { mouse(.leftMouseDragged, Double(step) * 10).map(page.mouseDragged(with:)) } },
            { mouse(.leftMouseUp, 60).map(page.mouseUp(with:)) },
        ]
        for (index, step) in steps.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1 * Double(index), execute: step)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1 * Double(steps.count)) {
            method_setImplementation(place, own)
            let height = window.contentView?.bounds.height ?? 0
            answer(["plays": played.map { NSStringFromClass(type(of: $0)) } ?? "", "at": [spot.x, height - spot.y]])
        }
    }

    static func fake(_ window: NSWindow) {
        target = window
        guard var cls: AnyClass = object_getClass(window) else { return }
        // KVO's class stands in front of the window's own.
        if NSStringFromClass(cls).hasPrefix("NSKVONotifying_"), let own = class_getSuperclass(cls) { cls = own }
        guard installed.insert(ObjectIdentifier(cls)).inserted else { return }

        typealias Getter = @convention(c) (AnyObject, Selector) -> UInt
        typealias Send = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        /// The class's own method put in place of what it had, or inherited.
        func override(_ sel: Selector, _ types: String, _ make: (IMP) -> Any) {
            guard let method = class_getInstanceMethod(cls, sel) else { return }
            let old = method_getImplementation(method)
            let imp = imp_implementationWithBlock(make(old))
            if !class_addMethod(cls, sel, imp, types) { method_setImplementation(method, imp) }
        }
        override(#selector(getter: NSWindow.styleMask), "Q@:") { old in
            { (me: AnyObject) -> UInt in
                var mask = NSWindow.StyleMask(rawValue: unsafeBitCast(old, to: Getter.self)(me, #selector(getter: NSWindow.styleMask)))
                if me === BenchSeams.target, let on = BenchSeams.fullScreen {
                    if on { mask.insert(.fullScreen) } else { mask.remove(.fullScreen) }
                }
                return mask.rawValue
            } as @convention(block) (AnyObject) -> UInt
        }
        override(#selector(getter: NSWindow.occlusionState), "Q@:") { old in
            { (me: AnyObject) -> UInt in
                var state = NSWindow.OcclusionState(rawValue: unsafeBitCast(old, to: Getter.self)(me, #selector(getter: NSWindow.occlusionState)))
                if me === BenchSeams.target, let on = BenchSeams.visible {
                    if on { state.insert(.visible) } else { state.remove(.visible) }
                }
                return state.rawValue
            } as @convention(block) (AnyObject) -> UInt
        }
        typealias Flag = @convention(c) (AnyObject, Selector) -> Bool
        override(#selector(getter: NSWindow.isMiniaturized), "B@:") { old in
            { (me: AnyObject) -> Bool in
                if me === BenchSeams.target, let on = BenchSeams.minimized { return on }
                return unsafeBitCast(old, to: Flag.self)(me, #selector(getter: NSWindow.isMiniaturized))
            } as @convention(block) (AnyObject) -> Bool
        }
        // Out of the Dock as told: the window was never really in it.
        override(#selector(NSWindow.deminiaturize(_:)), "v@:@") { old in
            { (me: AnyObject, sender: AnyObject?) in
                if me === BenchSeams.target, BenchSeams.minimized != nil { BenchSeams.minimized = false; return }
                unsafeBitCast(old, to: Send.self)(me, #selector(NSWindow.deminiaturize(_:)), sender)
            } as @convention(block) (AnyObject, AnyObject?) -> Void
        }
        override(#selector(NSWindow.sendEvent(_:)), "v@:@") { old in
            { (me: AnyObject, event: NSEvent) in
                if me === BenchSeams.target, event.type == .keyDown, event.keyCode == 53 { BenchSeams.escapes += 1 }
                unsafeBitCast(old, to: Send.self)(me, #selector(NSWindow.sendEvent(_:)), event)
            } as @convention(block) (AnyObject, NSEvent) -> Void
        }
        // Never a real full screen from a probe told it is in one: it would
        // show the window.
        override(#selector(NSWindow.toggleFullScreen(_:)), "v@:@") { old in
            { (me: AnyObject, sender: AnyObject?) in
                if me === BenchSeams.target, BenchSeams.fullScreen != nil { BenchSeams.toggles += 1; return }
                unsafeBitCast(old, to: Send.self)(me, #selector(NSWindow.toggleFullScreen(_:)), sender)
            } as @convention(block) (AnyObject, AnyObject?) -> Void
        }
    }

    /// The window answered by AppKit again.
    /// Parked as told, for the window told so only.
    static func parking(of window: NSWindow) -> Bool? {
        window === target ? parked : nil
    }

    static func restore(_ window: NSWindow) {
        if target === window { target = nil }
    }
}
#endif
