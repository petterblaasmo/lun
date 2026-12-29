import SwiftUI

// What a tab says to VoiceOver, and what can be done to it there. A row
// says what it is with a ground, a ring, a speaker, a dot on an icon and a
// cross under the pointer, none of which is heard: it was read as its title
// alone, and a pinned square, a picture, as nothing. Now it is a button with
// the tab's title, selected when it is the one in front, its state in words
// after it, and everything on it that can be pressed is an action by name.
//
// One modifier for every shape a tab is drawn in (a row, a square, a tile, a
// tab across the top, a half of a split), so they all say the same, and one
// for the headings of groups and pin folders. Each goes under the view's
// context menu, never over it: children: .ignore drops what the views inside
// say and answer, and Show Menu would go with them.

/// What there is to tell of a tab beside its title: plain values, read off
/// it as its row is drawn, so what is said and what is offered are worked
/// out with no window.
struct TabSpoken {
    /// Where the page is, while its row says so in the title's place
    /// (AtRest): "Not secure" and the host, or every page's with the address
    /// shown on the tab.
    var address: String?
    var pinned = false
    var loading = false
    var asleep = false
    var noisy = false
    var muted = false
    /// Silent because its site is, not by hand (TabSound).
    var siteMuted = false
    /// The badge on a pin's icon (UnreadBadge).
    var unread: String?
    /// Its half of a split is asking something, over the page.
    var asking = false
    var capture = Tab.Capture()
    /// An extension records from the page.
    var recording = false
    /// The windows its page asked for and was refused, and the site that
    /// could always be let.
    var blocked: [BlockedPopup] = []
    var popups: String?
    var translation: TranslationMark?
    /// The switch the translation's sign opens, by name, while it is off.
    var always: String?
    /// A page opened from it is up over it.
    var peeked = false
    /// Whose it is, when not yours: a coding agent's or a script's.
    var helper: String?
    var shy = false
    /// What the button at the end of its row does.
    var end = RowEnd.close
    /// Its menu's Pin, by name, while there is something to pin.
    var pin: String?
    /// A pin away from the page it was pinned at.
    var strayed = false

    /// Its state in words, only what is so: most tabs say nothing more than
    /// their title.
    @MainActor var words: String {
        var said: [String] = []
        if let address { said.append(address) }
        if pinned { said.append("Pinned") }
        if loading { said.append("Loading") }
        if asleep { said.append("Asleep") }
        if let unread { said.append("\(unread) unread") }
        if asking { said.append("Asking a question") }
        if muted { said.append(siteMuted ? "Site muted" : "Muted") } else if noisy { said.append("Playing sound") }
        said += CaptureSign.words(capture)
        if recording { said.append("Recording") }
        if !blocked.isEmpty { said.append(BlockedPopups.said(blocked.count)) }
        if let translation { said.append(TranslateMenu.heading(translation)) }
        if peeked { said.append("Peek open") }
        if let helper { said.append(helper) }
        if shy { said.append("Private") }
        return said.joined(separator: ", ")
    }

    /// Something in the row that can be pressed, by the name its button, or
    /// the tab's menu, gives it.
    enum Act: Hashable {
        case end(RowEnd)
        case pin(String)
        case unpin
        case home
        /// True to mute, false to let it be heard again.
        case mute(Bool)
        case camera(pause: Bool)
        case microphone(pause: Bool)
        case popup(BlockedPopup.ID, String)
        case allow(String)
        case original
        case retranslate
        case always(String)

        var title: String {
            switch self {
            case .end(let end): return end.said ?? ""
            case .pin(let title), .allow(let title), .always(let title): return title
            case .unpin: return "Unpin"
            case .home: return "Back to Pinned Page"
            case .mute(let mute): return mute ? "Mute Tab" : "Unmute Tab"
            case .camera(let pause): return pause ? "Pause Camera" : "Resume Camera"
            case .microphone(let pause): return pause ? "Pause Microphone" : "Resume Microphone"
            case .popup(_, let page): return "Open \(page)"
            case .original: return "Show Original"
            case .retranslate: return "Try Again"
            }
        }
    }

    /// What is offered beside picking it, each only while it is there to be
    /// pressed. The signs that open a list (a refused pop-up's, a
    /// translation's) offer what is in the list instead.
    @MainActor var acts: [Act] {
        var acts: [Act] = []
        if end != .none { acts.append(.end(end)) }
        if pinned { acts.append(.unpin) } else if let pin { acts.append(.pin(pin)) }
        if strayed { acts.append(.home) }
        if muted || noisy { acts.append(.mute(!muted)) }
        if capture.camera != .none { acts.append(.camera(pause: capture.camera == .active)) }
        if capture.microphone != .none { acts.append(.microphone(pause: capture.microphone == .active)) }
        for (popup, url) in BlockedPopups.offered(blocked) {
            acts.append(.popup(popup.id, BlockedPopups.label(url)))
        }
        if let popups { acts.append(.allow(popups)) }
        switch translation?.phase {
        case .working, .done: acts.append(.original)
        case .failed(let message): if !TranslateMenu.lasting(message) { acts.append(.retranslate) }
        case nil: break
        }
        if let always { acts.append(.always(always)) }
        return acts
    }
}

extension TabSpoken {
    /// Read off the tab as its row is drawn, which the row does again when
    /// any of this changes: nothing here watches it a second time.
    @MainActor
    init(_ tab: Tab, in browser: Browser, end: RowEnd?, rest: AtRest?, unread: String?, asking: Bool, peeked: Bool) {
        self.init()
        address = rest?.text
        pinned = tab.pin != nil
        loading = tab.loading
        asleep = tab.asleep
        noisy = tab.noisy
        muted = tab.muted
        siteMuted = tab.sound.site != nil
        self.unread = unread
        self.asking = asking
        capture = tab.capture
        recording = tab.recording
        if !tab.blockedPopups.isEmpty {
            blocked = tab.blockedPopups
            popups = BlockedPopups.site(of: tab.pageAddress).map { BlockedPopups.allowing($0, shy: tab.shy) }
        }
        if let mark = tab.translation {
            translation = mark
            if !mark.failed, let from = mark.from, from != mark.to, !tab.alwaysTranslates(from) {
                always = TranslateMenu.alwaysTitle(from, shy: tab.shy)
            }
        }
        self.peeked = peeked
        helper = AgentMark.words(tab) ?? (tab.bench ? "Opened by a script" : nil)
        shy = tab.shy
        self.end = end ?? RowEnd.of(tab, in: browser)
        // As the tab's menu has them (TabMenu).
        if browser.pinnableSplit(tab) != nil {
            pin = "Pin Split View"
        } else if tab.isWeb && !tab.shy {
            pin = "Pin"
        }
        strayed = PinDouble.wandered(tab)
    }
}

extension RowEnd {
    /// The button's name; none for no button.
    var said: String? {
        switch self {
        case .none: return nil
        case .close: return "Close Tab"
        case .putDown: return "Put Away"
        case .removePin: return "Remove Pin"
        }
    }

    /// For a tab drawn with no button of its own to say it (a square), or
    /// one that only closes: what Close Tab does to it, and for a pin
    /// already put down, nothing.
    @MainActor static func of(_ tab: Tab, in browser: Browser) -> RowEnd {
        guard tab.pin == nil else { return browser.canClose(tab) ? .putDown : .none }
        return browser.putsAway(tab) ? .putDown : .close
    }
}

/// A tab as VoiceOver meets it. It holds what was read as the row was drawn,
/// its title too: read here from the tab instead, a new title was a change
/// this modifier couldn't tell it had been given.
struct SpokenTab: ViewModifier {
    private let browser: Browser
    private let tab: Tab
    private let title: String
    private let told: TabSpoken
    private let live: Bool
    private let editing: Bool
    private let half: Bool
    private let close: () -> Void

    /// `live`: the tab in front, or the page of a split the keys go to.
    /// `editing`: its address or its letter is being typed in it. `half`: a
    /// page of a split. `end`: what the button at its row's end does, where
    /// the row has worked it out. `rest`: the address, where the row shows
    /// it. `close`: what that button and a middle click call.
    init(_ tab: Tab, in browser: Browser, live: Bool, editing: Bool = false, half: Bool = false,
         end: RowEnd? = nil, rest: AtRest? = nil, unread: String? = nil, asking: Bool = false,
         peeked: Bool = false, close: @escaping () -> Void) {
        self.browser = browser
        self.tab = tab
        let label = tab.label
        title = label.isEmpty ? "New Tab" : label
        told = TabSpoken(tab, in: browser, end: end, rest: rest, unread: unread, asking: asking, peeked: peeked)
        self.live = live
        self.editing = editing
        self.half = half
        self.close = close
    }

    func body(content: Content) -> some View {
        content
            // One thing to hear, except while a field is in it to type in.
            .accessibilityElement(children: editing ? .contain : .ignore)
            .accessibilityLabel(title)
            // Its state, and on a calendar's pin the next meeting after it.
            .modifier(MeetingSpoken(tab, after: told.words))
            .accessibilityAddTraits(traits)
            .accessibilityAction { choose() }
            .accessibilityActions {
                ForEach(told.acts, id: \.self) { act in
                    Button(act.title) { press(act) }
                }
            }
    }

    private var traits: AccessibilityTraits {
        if editing { return [] }
        return live ? [.isButton, .isSelected] : .isButton
    }

    /// Picked, as a click picks it.
    private func choose() {
        guard !editing else { return }
        browser.clearTabSelection()
        if half { browser.focusPane(tab) } else { browser.select(tab) }
    }

    /// Each through what its own button calls.
    private func press(_ act: TabSpoken.Act) {
        switch act {
        case .end(let end):
            if end == .removePin { browser.removePin(tab) } else { close() }
        case .pin: browser.pin(tab)
        case .unpin: browser.unpin(tab)
        case .home:
            // A row's icon, or for a square the double-click that opens it
            // and takes it home.
            guard !PinIconHome.clicked(tab, in: browser) else { return }
            choose()
            browser.goHome(tab)
        case .mute: tab.toggleMute()
        case .camera(let pause): tab.pauseCamera(pause)
        case .microphone(let pause): tab.pauseMicrophone(pause)
        case .popup(let id, _):
            if let popup = tab.blockedPopups.first(where: { $0.id == id }) { browser.openBlocked(popup, from: tab) }
        case .allow: browser.allowPopups(from: tab)
        case .original: tab.translator?.end(restore: true)
        case .retranslate: tab.toggleTranslation()
        case .always:
            if let from = tab.translation?.from { tab.setAlwaysTranslates(from, true) }
        }
    }
}

/// A group's heading, or a pin folder's, as VoiceOver meets it: its name,
/// which of the two it is, whether it is open, and the fold a click on it
/// does. The kind is after the name, not in it, so the name alone is still
/// what Voice Control presses it by.
struct SpokenHeading: ViewModifier {
    enum Kind: String { case group = "Group", folder = "Folder" }

    let kind: Kind
    let name: String
    let folded: Bool
    /// Its name is being typed in it.
    var editing = false
    let fold: () -> Void

    static func words(_ kind: Kind, folded: Bool) -> String { "\(kind.rawValue), \(folded ? "Collapsed" : "Expanded")" }

    func body(content: Content) -> some View {
        content
            .accessibilityElement(children: editing ? .contain : .ignore)
            .accessibilityLabel(name)
            .accessibilityValue(Self.words(kind, folded: folded))
            .accessibilityAddTraits(editing ? [] : .isButton)
            .accessibilityAction { if !editing { fold() } }
    }
}
