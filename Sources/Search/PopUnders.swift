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
// site or on a button, is refused. When the press was comes from AppKit's
// mouse-down on the page view, before the page hears of it (PageView); what
// it was on from Lun's own world, which the page can't see or take away,
// before the page's handlers run (PopupGestureRelay). A report not yet there
// when the page asks counts as no link and no button.
//
// A button is there because an admin console's Open, a SaaS app's "open in
// a new window" or a sign-in that doesn't size its window open another
// site from a button's own click, and from here that looked exactly like
// an ad's: the tab never came and the page looked dead (#1643). A <button>,
// an <input> of type button, submit or image, or anything the page marks
// role=button counts; a box, a picture, a video, blank space don't. The
// price: a script that opens its ad on any first click rides along when
// that click happens to land on a button — a cookie banner's Accept, a
// download site's Download made a <button>. Two things keep that narrow,
// both read in Lun's world at the press. No button on a page with a video
// counts, because that is where these scripts live and a player's own
// controls are buttons. And none that covers half the page counts, because
// a see-through layer over everything is how such scripts catch the click
// in the first place, and role=button costs them nothing.
//
// A player in a frame of another site gets less trust still (#1798), as
// most streaming pages have one and its scripts have more ways out: a blank
// tab sent on afterwards, a page of the player's own that redirects, a
// window with a size, a link laid over the whole player, or the page itself
// sent away. So for a press in a frame of another site with a video under the
// pointer, one that is shown and not tiny, whatever lies over it:
//   on the player itself, or on what covers much of it: only the page's own
//   site or the frame's opens, and the frame's may not lead on to a third
//   (PlayerTrip). A blank tab, sized or not, doesn't open.
//   on something smaller, a button, a link or a plain box: a sized window opens (Share, Sign in), and
//   the frame's own pages may lead on. A blank tab may, once, to where it
//   could have opened straight away.
//   the page itself is sent away by the frame only where a tab could go, or
//   by a form posted for a press on something smaller: that may be a payment,
//   and Open can't send again what the form held.
// Any other press in a frame is judged as before, also when the frame has a
// video elsewhere or hidden: a checkout beside a clip, a game drawn on a
// canvas. A blocked payment is worse than an ad. Not seen: an ad behind
// something small on the player that has a size, posts a form or goes by the
// player's own site, a video made only after the press, and a button in a
// frame that holds the player in yet another.
//
// Still allowed: a window the page sizes (Sign in with Google or Apple, a
// payment, a share sheet open that way); anything on the page's own site
// or the site of the frame that asked; the site of the link pressed
// (target=_blank, ⌘-click, the middle button); and a tab with no press of
// the mouse just before it (a key; the link menu's items, chosen later).
// A refused tab shows where a refused pop-up does, with Open, and the
// window says so at its foot too, with Open as well: the sign beside the
// title is small, and it isn't there at all with the column folded away,
// as icons, or in a narrow half of a split, so a click that opened nothing
// read as a broken page. A wrong guess costs one click. Only where the
// blocker is at work: Block Ads and Trackers off, everywhere or for the
// site, lets them through.

/// The last press of the mouse on a page: when AppKit had it, and the site
/// of the link under it once Lun's world has said (nil until then, or for
/// none), and whether it was on a button the page made for it.
struct PagePress: Equatable {
    let time: TimeInterval
    var link: String?
    var control = false
    /// On a video in a frame of another site: on the player itself, or on
    /// something small shown on it. nil anywhere else.
    var player: Player?

    enum Player { case bare, shown }
}

/// A page let through for a press on a framed player, watched for where it
/// goes on to: a blank tab sent on, or the player's own site redirecting.
struct PlayerTrip {
    let sites: Set<String>
    let until: TimeInterval
    /// Only the first site it goes to is judged (a button's blank tab).
    let once: Bool
    /// Who asked for it, when it is a tab of its own.
    weak var opener: Tab?

    /// Whether going to `target` is refused.
    func refuses(_ target: URL?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard now <= until, let site = BlockedPopups.site(of: target) else { return false }
        return !sites.contains(site)
    }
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
        if let answer = player(target, page: page, frame: frame, press: press, sized: sized, now: now) {
            if case .refuse = answer { return true }
            return false
        }
        guard !sized, let press, !press.control, now >= press.time, now - press.time <= window,
              // about:blank, data:, a page's own blob: have no site to judge.
              let site = BlockedPopups.site(of: target) else { return false }
        return ![BlockedPopups.site(of: page), frame, press.link].contains(site)
    }

    enum Answer { case open, watch(PlayerTrip), refuse }

    /// What becomes of a tab, or of the page itself, sent to `target` for a
    /// press on a framed player; nil when the last press wasn't on one.
    static func player(_ target: URL?, page: URL?, frame: String?, press: PagePress?, sized: Bool,
                       now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Answer? {
        guard let press, let player = press.player, now >= press.time, now - press.time <= window else { return nil }
        let shown = player == .shown
        let own = BlockedPopups.site(of: page)
        // A link laid over the player says nothing about where you wanted to go.
        let sites = Set([own, frame, shown ? press.link : nil].compactMap { $0 })
        func trip(once: Bool) -> Answer {
            .watch(PlayerTrip(sites: sites, until: press.time + window, once: once))
        }
        guard let site = BlockedPopups.site(of: target) else {
            return !shown ? .refuse : sized ? .open : trip(once: true)
        }
        if sites.contains(site) { return shown || site == own ? .open : trip(once: false) }
        return shown && sized ? .open : .refuse
    }
}
