import Foundation

// Pop-under ads (#867; Search #2025).
//
// On some streaming and download sites the first click anywhere on the
// page — on the video, on blank space — opens an ad for another site in a
// new tab. It comes from a real click and is that click's one window, so
// the pop-up blocker lets it through, as Safari's and Chrome's do. The
// blocker's lists miss it too: these networks move to fresh domains every
// few days. And wrapping window.open in the page doesn't stop it: the
// scripts check that it's native, then go through an empty frame's, or
// post a form to _blank.
//
// So the new tab is judged by what was pressed. A tab for another site,
// asked for right after a press of the mouse that wasn't on a link to that
// site, is refused. When the press was comes from AppKit's mouse-down on
// the page view, before the page hears of it (PageView); what it was on
// from Lun's own world, which the page can't see or take away, before the
// page's handlers run (PopupGestureRelay). A report not yet there when the
// page asks counts as no link.
//
// Still allowed: a window the page sizes (Sign in with Google or Apple, a
// payment, a share sheet open that way); anything on the page's own site
// or the site of the frame that asked; the site of the link pressed
// (target=_blank, ⌘-click, the middle button); and a tab with no press of
// the mouse just before it (a key; the link menu's items, chosen later).
// A refused tab shows where a refused pop-up does, with Open, so a wrong
// guess costs one click. Only where the blocker is at work: Block Ads and
// Trackers off, everywhere or for the site, lets them through.

/// The last press of the mouse on a page: when AppKit had it, and the site
/// of the link under it once Lun's world has said (nil until then, or for
/// none).
struct PagePress: Equatable {
    let time: TimeInterval
    var link: String?
}

enum PopUnders {
    /// How long after a press a tab the page asks for counts as for it: the
    /// window a click grants (PopupGesture).
    static let window: TimeInterval = 5

    /// Whether a tab the page asked for, for a click, is refused as a
    /// pop-under. `page` is the page's address, `frame` the site of the frame
    /// asking, `press` the last press of the mouse, if any.
    static func refuses(_ target: URL?, page: URL?, frame: String?, press: PagePress?, sized: Bool,
                        now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard !sized, let press, now >= press.time, now - press.time <= window,
              // about:blank, data:, a page's own blob: have no site to judge.
              let site = BlockedPopups.site(of: target) else { return false }
        return ![BlockedPopups.site(of: page), frame, press.link].contains(site)
    }
}
