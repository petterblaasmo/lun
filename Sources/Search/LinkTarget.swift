import AppKit

// Where a link from another app goes, and whether it got there (Links.swift),
// worked out from each window's state alone: the unit tests try every mix of
// windows — the app hidden, a window in the Dock, on another desktop, in full
// screen, kept away — with nothing brought forward (LinksTargetTests).
//
// A link that brought the app forward and changed nothing (0.1.7) had gone to
// a window the Mac didn't show: one ordered front while the app was still
// behind, on another desktop or in a full screen of its own, which the app
// then came forward without. A new page now lands on the desktop you are on,
// in a window there or brought there, or in Lun's full screen, and a page open
// already is gone to wherever it is. Whatever went wrong, half a second on the link's tab is
// checked for, and brought on screen once more if it isn't there.

/// A browser window as a link from another app sees it.
struct LinkWindow: Equatable {
    /// There to be seen, and a browser's: not closed and kept, nor tucked
    /// behind another profile's (Browser.isOpen).
    var open = true
    var popup = false
    var isPrivate = false
    /// Ordered in: on this desktop or another, covered or not.
    var visible = true
    var key = false
    var minimised = false
    var fullScreen = false
    var onThisDesktop = true
    /// Kept off screen for a small window or the space chooser
    /// (Browsers.keepAway).
    var away = false

    /// On screen on the desktop you are on.
    var here: Bool { open && visible && onThisDesktop && !minimised && !away }

    /// On screen, or one that can be: out of the Dock, back from being kept
    /// away, on a desktop or in a full screen the Mac switches to, or behind
    /// the app while it is hidden. Not one ordered out by anything else,
    /// which nothing here would bring back.
    func reachable(appHidden: Bool) -> Bool {
        open && (visible || minimised || away || appHidden)
    }

    /// On screen on the desktop you are on once brought back: out of the
    /// Dock, back from being kept away, or with the app shown again. Never
    /// one in full screen, which has a desktop of its own.
    func comesHere(appHidden: Bool) -> Bool {
        open && !fullScreen && (minimised || away || (appHidden && onThisDesktop))
    }

    /// On another desktop, and not in full screen there: it can be brought
    /// to the one you are on.
    func movable(appHidden: Bool) -> Bool {
        open && !fullScreen && !minimised && !away && (visible || appHidden) && !onThisDesktop
    }

    /// For the log.
    var said: String {
        "open=\(open) visible=\(visible) key=\(key) minimised=\(minimised) fullScreen=\(fullScreen) "
            + "onThisDesktop=\(onThisDesktop) away=\(away)"
    }
}

enum LinkTarget {
    /// Of the windows with the page already in a tab (`having`, indexes into
    /// `windows`), the one to go to: one on the desktop you are on, the
    /// window in front first, then the newest; else the window in front,
    /// then the newest, that can be brought there. Nil when none can: the
    /// page opens anew where the link lands, rather than in a window the
    /// Mac never shows.
    static func tabWindow(_ windows: [LinkWindow], having: [Int], front: Int?, appHidden: Bool) -> Int? {
        let has = Set(having.filter { windows.indices.contains($0) && windows[$0].open && !windows[$0].popup })
        let order = (front.map { [$0] } ?? []) + windows.indices.reversed()
        let candidates = order.filter(has.contains)
        return candidates.first { windows[$0].here }
            ?? candidates.first { windows[$0].reachable(appHidden: appHidden) }
    }

    /// Where a link lands: a window, as it is or brought to the desktop you
    /// are on.
    enum Landing: Equatable {
        case window(Int)
        case moveHere(Int)
    }

    /// The window a link lands in, its blank tab or a new one: one on the
    /// desktop you are on, the window in front first, then the newest; else
    /// one that comes back there, out of the Dock or kept away; else one on
    /// another desktop, brought to this one; else one in a full screen of
    /// its own, which the Mac switches to, as Safari does; else one ordered
    /// out by something else, as it is. Never a new window while one is
    /// open: with Lun in full screen, every link from another app opened a
    /// window of its own beside it. Never a popup or a private window. Nil
    /// when no window is open: one is brought back for it
    /// (Browsers.ensureWindow).
    static func landing(_ windows: [LinkWindow], front: Int?, appHidden: Bool) -> Landing? {
        let fits = { (i: Int) in windows[i].open && !windows[i].popup && !windows[i].isPrivate }
        let front = front.flatMap { windows.indices.contains($0) && fits($0) ? $0 : nil }
        let order = (front.map { [$0] } ?? []) + windows.indices.reversed().filter { fits($0) && $0 != front }
        if let i = order.first(where: { windows[$0].here }) { return .window(i) }
        if let i = order.first(where: { windows[$0].comesHere(appHidden: appHidden) }) { return .window(i) }
        if let i = order.first(where: { windows[$0].movable(appHidden: appHidden) }) { return .moveHere(i) }
        if let i = order.first(where: { windows[$0].fullScreen && windows[$0].reachable(appHidden: appHidden) }) {
            return .window(i)
        }
        return order.first.map { .window($0) }
    }

    /// Where the link's tab is in its window.
    enum TabPlace { case front, behind, gone }

    /// What keeps a link's page from being seen, in the log's words.
    enum Reason: String, CaseIterable {
        case gone = "its window gone"
        case tabGone = "its tab closed"
        case behind = "another tab in front"
        case hidden = "app hidden"
        case inactive = "app not active"
        case away = "window kept away"
        case minimised = "window in the Dock"
        case offScreen = "window not on screen"
        case elsewhere = "window on another desktop"
        case notKey = "window not key"
    }

    /// Why the link's page isn't in front where you are; none when it is.
    static func missing(_ window: LinkWindow?, tab: TabPlace, active: Bool, hidden: Bool) -> [Reason] {
        guard let window, window.open else { return [.gone] }
        var reasons: [Reason] = []
        switch tab {
        case .front: break
        case .behind: reasons.append(.behind)
        case .gone: reasons.append(.tabGone)
        }
        if hidden { reasons.append(.hidden) }
        if !active { reasons.append(.inactive) }
        if window.away { reasons.append(.away) }
        if window.minimised { reasons.append(.minimised) }
        // Hidden, kept away or in the Dock says why already.
        if !window.visible, !hidden, !window.away, !window.minimised { reasons.append(.offScreen) }
        if !window.onThisDesktop { reasons.append(.elsewhere) }
        if !window.key { reasons.append(.notKey) }
        return reasons
    }

    /// Whether all that's in the way is a desktop the Mac may still be
    /// switching to: the page in front, the app too, its window key there.
    static func switching(_ reasons: [Reason]) -> Bool { reasons == [.elsewhere] }

    /// One try at putting the page on screen, a step for each thing in the
    /// way, in this order.
    enum Step: String {
        case unhide
        case bringBack = "bring back"
        case deminiaturize = "out of the Dock"
        case selectTab = "select its tab"
        case orderFront = "order front"
        case activate
    }

    /// The steps for what is in the way. None when the window is gone, or
    /// nothing but the tab is, closed by now: nothing to show.
    static func healing(_ reasons: [Reason]) -> [Step] {
        guard !reasons.isEmpty, !reasons.contains(.gone), reasons != [.tabGone] else { return [] }
        var steps: [Step] = []
        if reasons.contains(.hidden) { steps.append(.unhide) }
        if reasons.contains(.away) { steps.append(.bringBack) }
        if reasons.contains(.minimised) { steps.append(.deminiaturize) }
        if reasons.contains(.behind) { steps.append(.selectTab) }
        return steps + [.orderFront, .activate]
    }

    /// How a link's check ended.
    enum Outcome: Equatable {
        case shown
        case recovered(from: [Reason])
        case stillNotShown(was: [Reason], now: [Reason])
        /// Its window was gone, with nothing to try.
        case lost([Reason])
    }
}
