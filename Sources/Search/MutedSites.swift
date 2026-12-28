import Foundation

// Sound, a switch on the site card: off, every tab on that site is silent,
// now and on every page to come, in every window, space, peek and small
// window. A news site that plays on each article had to be muted again in
// each tab.
//
// What a tab does, held by TabSoundTests:
//   - Muted by hand (its speaker, Mute Tab), it stays muted wherever it goes,
//     and is saved so. That is apart from the site's mute, and outlives it.
//   - Muted by its site, it is silent there and on the way there, and heard
//     again once the page of another site is in. None of that is saved.
//   - Its speaker pressed on a muted site, that one tab is heard for as long
//     as it stays there; pressed again, it is silent again. Gone from the
//     site and back, it is as silent as the site.
//   - The switch on again, the site is heard in every tab but those muted by
//     hand.
//
// The mute is the view's (Muter), so it is put on before the new page has
// a process to play in (Tab.heading), not as the page arrives.

/// Whether one tab is heard, and what silences it.
struct TabSound: Equatable {
    /// Muted from its speaker or its menu.
    var byHand = false
    /// The muted site it is on, or going to, that silences it.
    private(set) var site: String?
    /// The muted site it is heard on all the same.
    private(set) var letIn: String?

    var muted: Bool { byHand || site != nil }

    /// Its page is on `here` and it is going to `there`, the same at rest;
    /// nil for a page that is on no site.
    mutating func at(_ here: String?, goingTo there: String?, muted sites: Set<String>) {
        if let site = letIn, !sites.contains(site) || (here != site && there != site) { letIn = nil }
        site = [there, here].compactMap { $0 }.first { sites.contains($0) && $0 != letIn }
    }

    /// Its speaker pressed: whatever it was, it is the other now.
    mutating func press() {
        if muted {
            byHand = false
            if let site { letIn = site }
            site = nil
        } else if let back = letIn {
            site = back
            letIn = nil
        } else {
            byHand = true
        }
    }

    /// What the speaker says of itself: what a press does, and why the tab is
    /// silent when nobody muted the tab.
    var says: String {
        site != nil ? "This site is muted. Press to hear it in this tab." : muted ? "Unmute Tab" : "Mute Tab"
    }
}

/// The sites that are muted, kept as Shield keeps the ones it is off for:
/// by host without the www, which is the name the card is headed with, so a
/// subdomain is a site of its own (music.youtube.com is heard with
/// youtube.com muted). A private tab goes by the list and adds nothing to it:
/// its card has no such line.
@MainActor
enum MutedSites {
    private static let key = "sites.muted"

    private(set) static var all = Set(Store.settings.stringArray(forKey: key) ?? [])

    /// The site a page is on; nil for one that is no website's.
    static func site(of url: URL?) -> String? { Dusk.host(of: url) }

    static func holds(_ url: URL?) -> Bool { site(of: url).map(all.contains) ?? false }

    /// The site the card's line is about, when the card has it.
    static func offered(for tab: Tab) -> String? { tab.shy ? nil : site(of: tab.pageAddress) }

    static func mute(_ site: String, _ off: Bool) {
        guard off != all.contains(site) else { return }
        if off { all.insert(site) } else { all.remove(site) }
        if all.isEmpty {
            Store.settings.removeObject(forKey: key)
        } else {
            Store.settings.set(all.sorted(), forKey: key)
        }
        for tab in Browsers.all.flatMap({ $0.dressed + $0.agentPages }) { tab.settleSound() }
    }
}
