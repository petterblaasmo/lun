import AppKit
import Combine
import WebKit

// The page a link to another app leaves behind closes by itself.
//
// A meeting link — Zoom's, Teams' — or an app's own sign-in opens a page
// whose only job is to send you on to the app. Once the app has the link the
// page has nothing left to do, and was closed by hand, a few times a day. It
// can't close itself: WebKit lets a page close only a window a script opened.
//
// From Search's "Close the leftover tab when a link opens an app" (#2714), a
// setting there and off. Here it is how Lun works, so it is more careful:
//
// - Only a page a link opened, from another app or out of a page: in a tab,
//   a small window or a pop-up's. One you opened yourself may be the site,
//   open to be used. Never a pin, one lifted into a small window, one you
//   named or put in a split, a private one, a coding agent's or a script's.
// - Never one you have done something with: pressed, scrolled or typed in,
//   gone further in than the page the link opened, or moved.
// - Only once the app has said it took the link (openApp). Turned down, with
//   no app for it, or an error: the page is all there is, and it stays.
// - Five seconds later, and not while something goes on in it: what you do
//   in the page meanwhile keeps it (LeftoverTabs.wait).
//
// It is an ordinary closed tab after that: ⇧⌘T brings it back. A page that
// can't be brought back as it was is left open instead. Back, it waits for
// you: loading, it would hand its link over again (LeftoverTabs.holds).

/// What a tab remembers of the link it was opened for.
struct Errand: Equatable {
    /// Opened for a link, from another app or clicked out of a page, rather
    /// than by you. A tab with an opener is one too.
    var link = false
    /// Something was done with it by hand: it is yours, and stays.
    var used = false
    /// How many times its page has asked for another app. Asked again, the
    /// first time didn't do, and the page is still needed.
    var asked = 0
    /// Closed by itself once (Browser.dropLeftover), and brought back if it
    /// is in a row.
    var left = false
}

enum LeftoverTabs {
    /// Links that do something on the page you are on rather than take you
    /// from it: a list of addresses or numbers is still read after one.
    static let staying: Set<String> = ["mailto", "tel", "sms", "imessage", "facetime", "facetime-audio"]

    /// How long a page is left once the app has its link: time to see what
    /// it says, and to put a hand on it.
    @MainActor static var wait: TimeInterval = 5
    /// How many times it is looked at, a wait apart, while something keeps
    /// it: a minute in all, and then it stays.
    static let looks = 12
    /// What an app answers in a test run, where none is ever opened.
    @MainActor static var appTakes = true
    /// Whether the question before an app is opened is answered yes in a test
    /// run, which can't show it (Browser.handOff).
    @MainActor static var saysYesInTest = false
    /// The line for the last one that closed, until Lun is in front again.
    @MainActor static var unsaid: AnyCancellable?

    /// Whether handing this kind of link to an app leaves its page over.
    static func leaves(scheme: String) -> Bool { !staying.contains(scheme.lowercased()) }

    /// Whether a tab is one a link opened, for nothing but its link.
    @MainActor static func closes(_ tab: Tab) -> Bool {
        (tab.errand.link || tab.opener != nil) && !tab.errand.used && tab.errand.asked == 1
            && tab.pin == nil && tab.name == nil && tab.page == nil
            && !tab.shy && !tab.agent && !tab.asYou && !tab.bench && !wentOn(tab.built)
    }

    /// Whether a page that closed by itself, and was brought back, is kept
    /// from handing its link over again: until you do something with it.
    @MainActor static func holds(_ tab: Tab) -> Bool {
        tab.errand.left && !tab.errand.used && !wentOn(tab.built)
    }

    @MainActor static func wentOn(_ web: WKWebView?) -> Bool {
        guard let list = web?.backForwardList else { return false }
        return wentOn(back: list.backList.map(\.url), here: list.currentItem?.url, forward: list.forwardList.map(\.url))
    }

    /// Whether a tab has been on another page than the one it is on. The
    /// same page with another fragment isn't one: Zoom's own #success has
    /// made the history two pages long by the time its app has the link.
    static func wentOn(back: [URL], here: URL?, forward: [URL]) -> Bool {
        func page(_ url: URL?) -> String? { url?.absoluteString.components(separatedBy: "#").first }
        return (back + forward).contains { page($0) != page(here) }
    }

    /// Whether the pointer rests on the page, in the app in front. With
    /// another app in front it only lies where it was left.
    @MainActor static func pointed(at web: WKWebView?) -> Bool {
        guard NSApp.isActive, let web, let window = web.window, !web.isHiddenOrHasHiddenAncestor else { return false }
        let pointer = NSEvent.mouseLocation
        return window.convertToScreen(web.convert(web.bounds, to: nil)).contains(pointer)
            && NSWindow.windowNumber(at: pointer, belowWindowWithWindowNumber: 0) == window.windowNumber
    }

    /// `key`: Reopen Closed Tab's as it is bound now, or nil if it has none.
    static func said(_ app: String, key: String?) -> String {
        "Closed the page that opened \(app). \(key ?? "Reopen Closed Tab") brings it back"
    }
}

extension Browser {
    /// A page's link opened in its app, `name` as people know it. The page
    /// goes once the app says it has the link (see above).
    func openApp(_ url: URL, name: String, from webView: WKWebView) {
        let leaves = LeftoverTabs.leaves(scheme: url.scheme ?? "")
        // A test run opens no other app.
        if Store.testing {
            if leaves, LeftoverTabs.appTakes { leaveOver(webView, to: name) }
            return
        }
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { [weak self, weak webView] app, error in
            // No app and no error is no answer to close a page on.
            guard leaves, app != nil, error == nil else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let webView else { return }
                    self.leaveOver(webView, to: name)
                }
            }
        }
    }

    private func leaveOver(_ webView: WKWebView, to app: String, looks: Int = LeftoverTabs.looks) {
        DispatchQueue.main.asyncAfter(deadline: .now() + LeftoverTabs.wait) { [weak self, weak webView] in
            MainActor.assumeIsolated {
                // Moved to another window since, it is that one's: yours.
                guard let self, let webView, let tab = self.popupTab(for: webView), LeftoverTabs.closes(tab) else { return }
                guard self.mayLeave(tab) else {
                    if looks > 1 { self.leaveOver(webView, to: app, looks: looks - 1) }
                    return
                }
                tab.unsaved { [weak self, weak tab] typed in
                    // The page took a moment to answer: looked at again.
                    guard !typed, let self, let tab, LeftoverTabs.closes(tab), self.mayLeave(tab) else { return }
                    self.dropLeftover(tab, to: app)
                }
            }
        }
    }

    /// Whether a page left over may go this very moment. A page in a peek,
    /// or in a space you aren't in, has nowhere to be brought back to.
    private func mayLeave(_ tab: Tab) -> Bool {
        guard let home = homeOfLeftover(tab), Spaces.store(for: home.spaceID) === tab.store else { return false }
        guard split(for: tab) == nil, !tab.loading, busy(tab) == nil else { return false }
        // The field up over it, being typed in.
        if tab.id == activeID, editing { return false }
        return !LeftoverTabs.pointed(at: tab.built)
    }

    /// The window whose ⇧⌘T brings the page back: this one, and for a
    /// pop-up's window, which goes whole, the one it was opened from.
    private func homeOfLeftover(_ tab: Tab) -> Browser? {
        if LittleWindow.holding(tab.id) != nil { return self }
        guard tabs.contains(where: { $0 === tab }) else { return nil }
        guard isPopup else {
            // An empty tab closed with nowhere to go but its own place takes
            // the window in front with it (see close).
            return tab.isBlank && tab.id == activeID && tabBefore(tab, awake: true) == nil ? nil : self
        }
        guard tabs.count == 1, let opener = tab.opener else { return nil }
        return Browsers.all.first { !$0.isPopup && $0.tabs.contains { $0.id == opener } }
    }

    private func dropLeftover(_ tab: Tab, to app: String) {
        guard let home = homeOfLeftover(tab) else { return }
        tab.errand.left = true
        if let little = LittleWindow.holding(tab.id) {
            // Remembered as it closes (LittleWindow.windowWillClose).
            little.close()
        } else if home !== self {
            home.rememberLifted(tab)
            window?.close()
        } else {
            // Where you were, a pin too, before the row is asked: with only
            // pins beside it, the last tab leaves a new one in its place.
            if tab.id == activeID, let before = tabBefore(tab, awake: true) { select(before) }
            close(tab)
        }
        // With no address there is nothing to bring back, or to say.
        if home.ghosts.last?.was == tab.id { home.sayLeft(app) }
    }

    /// Said where it can be read: the app that took the link is in front as
    /// its page goes, so the line waits for Lun to be, and only the last one.
    private func sayLeft(_ app: String) {
        let line = LeftoverTabs.said(app, key: ShortcutStore.shared.display("file.reopen"))
        guard !NSApp.isActive, !Store.testing else { return announce(line) }
        LeftoverTabs.unsaid = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .first()
            .sink { [weak self] _ in
                // Something else closed since is what ⇧⌘T would bring back.
                guard let self, self.ghosts.last?.left == true else { return }
                self.announce(line)
            }
    }
}
