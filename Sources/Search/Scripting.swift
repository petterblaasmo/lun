import AppKit

// AppleScript, in Safari's words (#232): a window's `tabs` and its
// `current tab`, and each tab's `URL` and `name`; and the names of the
// window's `space` and `profile` (#836). Search.sdef says so, and build.sh
// puts it in the app. All of it is to read, but for two things, both as in
// Safari: a script may say which of a window's tabs is the one in front
// (`set current tab of window 1 to tab 2 of window 1`), and send a tab to
// another address (`set URL of tab 1 of window 1 to "https://…"`), which is
// how a focus app takes a site away for a while (see Scripting.send).
// Nothing here runs anything in a page, or opens, closes or moves a tab.
//
// Only an app allowed in System Settings › Privacy & Security › Automation
// gets this far: macOS asks once for each app, so neither has a switch.
// Private tabs are never shown to it: they are left out of the list, and a
// window whose tab in front is private has no current tab, space or profile
// (missing value). Not being in the list, a private tab can't be gone to or
// sent anywhere by a script either.

/// A tab as a script sees it: where its page is and what it's called.
@MainActor
@objc(ScriptTab)
final class ScriptTab: NSObject {
    fileprivate let tab: Tab
    /// Its place among the tabs a script sees, private ones left out, which
    /// is what `tab N of window …` counts.
    private let index: Int
    fileprivate private(set) weak var window: NSWindow?

    init(_ tab: Tab, index: Int, in window: NSWindow) {
        self.tab = tab
        self.index = index
        self.window = window
    }

    /// The page that is on screen, not an address typed, loading or held.
    /// With no page, asleep, where it will wake: the last one it showed may
    /// be another window's news by now (Browser.follow).
    /// Never a name or password written into the address (user:password@).
    /// Set, the tab goes there (see Scripting.send).
    @objc var url: String {
        get {
            guard let page = tab.built == nil && tab.held == nil ? tab.address : tab.pageAddress else { return "" }
            guard var parts = URLComponents(url: page, resolvingAgainstBaseURL: false), parts.user != nil || parts.password != nil
            else { return page.absoluteString }
            parts.user = nil
            parts.password = nil
            return parts.url?.absoluteString ?? ""
        }
        set { Scripting.send(self, to: newValue) }
    }
    /// That page's title. The tab's own is emptied as soon as a load starts;
    /// the page's stays until the next one has arrived, as the address does.
    @objc var name: String {
        if tab.committed != nil, let page = tab.built { return page.title ?? "" }
        return tab.title
    }

    override var objectSpecifier: NSScriptObjectSpecifier? {
        guard let window, let container = window.objectSpecifier,
              let description = container.keyClassDescription
        else { return nil }
        return NSIndexSpecifier(
            containerClassDescription: description,
            containerSpecifier: container, key: "scriptTabs", index: index
        )
    }
}

extension NSWindow {
    /// Its own browser's tabs, private ones left out. A window that isn't a
    /// browser's — Settings, a panel — has none.
    @MainActor @objc var scriptTabs: [ScriptTab] {
        Scripting.shown(in: self).enumerated().map { ScriptTab($0.element, index: $0.offset, in: self) }
    }

    /// The tab in front, unless it is private. Set, that tab comes to the
    /// front of this window (see Scripting.go).
    @MainActor @objc var scriptCurrentTab: ScriptTab? {
        get { Scripting.front(of: self).map { ScriptTab($0.tab, index: $0.index, in: self) } }
        set { Scripting.go(to: newValue, in: self) }
    }

    /// The name of the space the window shows. With spaces off, that is its
    /// profile's first space, whose tabs and sign-ins the window has. Read
    /// from `Spaces.known`: a popup window never refreshes its own list, so
    /// it would keep a space's old name after a rename.
    @MainActor @objc var scriptSpace: String? {
        Scripting.front(of: self).map { Spaces.known[$0.browser.spaceID]?.name ?? $0.browser.space.name }
    }

    /// The name of the profile the window is in: Personal's, while it is the
    /// only one.
    @MainActor @objc var scriptProfile: String? {
        Scripting.front(of: self).map { Profiles.shared.profile($0.browser.profileID).name }
    }
}

@MainActor
enum Scripting {
    /// The tabs a script may see in a window: its browser's, without the
    /// private ones.
    static func shown(in window: NSWindow) -> [Tab] {
        Browsers.browser(for: window)?.tabs.filter { !$0.shy } ?? []
    }

    /// A window's browser and its tab in front, with that tab's place among
    /// the ones shown; nil for a window that isn't a browser's, or whose tab
    /// in front is private, so `space` and `profile` never reveal one (#836).
    static func front(of window: NSWindow) -> (browser: Browser, tab: Tab, index: Int)? {
        guard let browser = Browsers.browser(for: window), let active = browser.active, !active.shy,
              let index = shown(in: window).firstIndex(where: { $0 === active })
        else { return nil }
        return (browser, active, index)
    }

    /// `set current tab of window … to tab …`: that tab in front, in the
    /// window it is in. Only one of the tabs the script was shown in this
    /// same window; any other, or none, is refused and nothing changes. The
    /// window stays where it is among the others: a script switching tabs
    /// is no reason to take the screen from what you are doing.
    @discardableResult
    static func go(to picked: ScriptTab?, in window: NSWindow) -> Bool {
        guard let picked, let browser = Browsers.browser(for: window),
              shown(in: window).contains(where: { $0 === picked.tab })
        else {
            refuse("The current tab of a window can only be set to one of that window's tabs.")
            return false
        }
        if browser.activeID != picked.tab.id { browser.select(picked.tab) }
        return true
    }

    /// `set URL of tab … to …`: that tab goes there, as it would from its
    /// own address bar. The page it was on is one step Back, words typed in
    /// it and all, so the bar asks nothing first and nor does this. Nothing
    /// comes to the front, and the tab keeps its place, its pin, its name
    /// and its group. One asleep wakes there with its history behind it.
    /// What isn't allowed is refused before anything is touched (refusal).
    ///
    /// With Same tabs in every window on, a tab is in each window's row and
    /// its page live in one of them (PageHandover.swift). Named in a window
    /// where it sleeps, it is that live page that goes, and the rows follow
    /// it (Browser.follow): sent here instead, the tab would be two pages,
    /// and the one being read would stay.
    @discardableResult
    static func send(_ picked: ScriptTab, to text: String) -> Bool {
        if let words = refusal(picked, to: text) {
            refuse(words, Int(errAEWriteDenied))
            return false
        }
        guard let url = address(text), let browser = Browsers.browser(for: picked.window) else { return false }
        let tab = picked.tab
        let live = browser.holders(of: tab)
        if let page = live.first(where: { $0.browser.holder($0.tab).shown }) ?? live.first {
            go(page.tab, to: url)
            return true
        }
        let empty = tab.isBlank && browser.activeID == tab.id
        if tab.asleep {
            tab.elsewhere = nil
            // Read in another window since: from there on, as when picked.
            browser.catchUp(tab)
        }
        go(tab, to: url)
        // The field over the empty tab in front has nothing in it, and goes
        // as it does for a link from another app (Browser.arrive).
        if empty, !browser.summoning, !browser.launching { browser.editing = false }
        return true
    }

    /// Not again while it is on its way there: a focus app looks every
    /// second or so and asks until the page has come, and a slow one started
    /// over each time never would.
    private static func go(_ tab: Tab, to url: URL) {
        if tab.loading, Browser.samePage(url, tab.address) { return }
        tab.go(to: url, fromSleep: true)
    }

    /// Why a script may not send a tab to `text`; nil when it may. Only one
    /// of the tabs it is shown, still in that window, and never one a coding
    /// agent or a test works in. And never an empty tab with words typed in
    /// it: they would be gone, and there is no page there to send away.
    static func refusal(_ picked: ScriptTab, to text: String) -> String? {
        let tab = picked.tab
        guard let window = picked.window, let browser = Browsers.browser(for: window),
              shown(in: window).contains(where: { $0 === tab })
        else { return "That tab isn't in the window any more." }
        guard !tab.bench, !tab.agent else { return "A coding agent's tab can't be sent anywhere by a script." }
        guard address(text) != nil else { return "The URL of a tab can only be set to an http or https address." }
        guard !tab.isBlank || !browser.holdsWords(tab) else { return "That tab is empty, with something typed in its address field." }
        return nil
    }

    /// The address a script may send a tab to: http or https, with a host.
    /// Never javascript:, which would run in the page, nor file:, data:,
    /// about:, an extension's page or one of Lun's own.
    static func address(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }

    /// What the script is told when what it asked for isn't done.
    private static func refuse(_ words: String, _ number: Int = errAEEventNotPermitted) {
        guard let command = NSScriptCommand.current() else { return }
        command.scriptErrorNumber = number
        command.scriptErrorString = words
    }
}
