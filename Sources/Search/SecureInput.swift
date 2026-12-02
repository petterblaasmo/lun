import AppKit
import Carbon.HIToolbox
import WebKit

/// Secure Event Input, the Mac's lock on the keyboard while a password is
/// typed, let go of once no password field has the keys. WebKit takes it for
/// a focused password field and gives it back only when its view resigns the
/// keys in a window: a page taken out of the window or made unseen with the
/// keys still in it kept it on for good, and every hot key app (Raycast,
/// BetterTouchTool) stopped working until Lun quit (#693).
@MainActor
enum SecureInput {
    /// The keys taken from `view`, or from anything in it, while it is still
    /// in its window: WebKit hears it lost them and gives the lock back.
    static func resign(_ view: NSView) {
        guard let window = view.window,
              let responder = window.firstResponder as? NSView,
              responder === view || responder.isDescendant(of: view) else { return }
        window.makeFirstResponder(nil)
    }

    /// Whether anything may still rightly hold the lock: a password field of
    /// ours, or a page you can see, with the keys in the window in front.
    /// WebKit's own rule, so nothing it holds for a field you're in is taken.
    static func mayNeed(keyWindow: NSWindow?) -> Bool {
        guard let window = keyWindow, window.isVisible, !window.isMiniaturized,
              let responder = window.firstResponder else { return false }
        if responder is NSSecureTextField { return true }
        if let text = responder as? NSTextView,
           text.delegate is NSSecureTextField || NSStringFromClass(type(of: text)).contains("Secure") {
            return true
        }
        var view = responder as? NSView
        while let node = view {
            if let web = node as? WKWebView {
                return !web.isHiddenOrHasHiddenAncestor && web.alphaValue > 0
            }
            view = node.superview
        }
        return false
    }

    /// What WebKit left on, given back once nothing may need it. Each call
    /// takes back only Lun's own count, never another app's.
    @discardableResult
    static func releaseIfUnneeded(keyWindow: NSWindow?) -> Int {
        guard !mayNeed(keyWindow: keyWindow) else { return 0 }
        return drain()
    }

    /// On the next turn: AppKit and WebKit see the keys move first.
    static func scheduleRelease() {
        DispatchQueue.main.async { releaseIfUnneeded(keyWindow: NSApp.keyWindow) }
    }

    /// Lun's own count, to nothing. Disable answers an error once this
    /// process holds none, whoever else still does.
    @discardableResult
    static func drain(limit: Int = 32) -> Int {
        var released = 0
        while released < limit, IsSecureEventInputEnabled(), DisableSecureEventInput() == noErr {
            released += 1
        }
        return released
    }
}
