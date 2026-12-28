import AppKit

/// The menus open in the app, for the folded tabs (Fold.holding): a tab's
/// right-click menu, the column's own, a space's, a folder's, and what is
/// opened from one of them. A menu opens beside the column, so the hand
/// reading it has left the column, and the fold took that as its cue to
/// slide away under the menu.
///
/// Where the first of them was opened matters: only one opened from the
/// tabs holds them out. The page's own menu, or one off the menu bar, is
/// no reason for the column to stay.
@MainActor
enum OpenMenus {
    /// Menus tracking now. A submenu begins and ends within its menu's
    /// tracking, hence a count rather than a flag.
    private static var open = 0
    private static var watching = false
    /// Where the pointer was, on the screen, as the first of the menus open
    /// now came up; nil with none open.
    private(set) static var from: NSPoint?

    static var isOpen: Bool { open > 0 }

    /// Hears every menu begin and end, once, from the first window there is.
    static func watch() {
        guard !watching else { return }
        watching = true
        let centre = NotificationCenter.default
        centre.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                if open == 0 { from = BenchSeams.pointer ?? NSEvent.mouseLocation }
                open += 1
            }
        }
        centre.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                open = max(0, open - 1)
                if open == 0 { from = nil }
            }
        }
        // A menu is let go as the app goes behind, and one that didn't say
        // so would keep the column out for good.
        centre.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated {
                open = 0
                from = nil
            }
        }
    }
}
