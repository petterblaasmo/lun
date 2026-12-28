import AppKit
import Combine
import SwiftUI
import WebKit

// "Darken this page?": the one time Lun says that it can.
//
// A site with no dark look of its own stays white in a dark window, and Lun
// has two answers to it that nobody finds: ⇧⌘D for the site, and darkening
// every page that stays light. So the first time a page in front measures
// light in a dark Lun, a line at the foot of the window asks. Try darkens
// the site as View › Boost › Darken This Site does; Always turns the darkening of
// pages on (`pages.dusk`), and its row is in Settings › Appearance from then
// on; No, or no answer, and it is left to the menu. Shown once, ever.
//
// Nothing is measured to find out until it could be shown: only in a dark
// frame, for the page in front, once everything else about it is right, and
// never again once it has been. One look a site (Dusk.look), kept in memory
// for the session as Dusk's own are.
@MainActor
final class DuskOffer: ObservableObject {
    static let shared = DuskOffer(store: Store.settings)

    /// Set as the offer comes up: it never does again.
    static let key = "dusk.offered"

    /// The bench's word, in a test run only: offer as a person would see it.
    static var benchAsks = false

    /// How long a page has been in before it is asked about, and how long
    /// the first one since Lun opened has.
    var waits: (page: TimeInterval, first: TimeInterval) = (3, 20)
    /// How long the question waits for its answer, as the other lines at the
    /// foot do (RuleOffer); and how long what it says afterwards is up.
    var stays: (asking: TimeInterval, said: TimeInterval) = (12, 5)

    enum Answer: String { case once = "try", always, no }

    /// The line as it is up: about which page, in which window, and what it
    /// says once it has been answered.
    struct Up: Equatable {
        let host: String
        let tab: Tab.ID
        let window: ObjectIdentifier
        var said: String?
    }

    @Published private(set) var up: Up?

    private let store: UserDefaults
    /// Read once: asked at every page that comes in.
    private(set) var offered: Bool

    private weak var browser: Browser?
    private var firstPage: Date?
    private var until = Date.distantPast
    private var waiting: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    private var watches: Set<AnyCancellable> = []
    private var keys: Any?

    init(store: UserDefaults) {
        self.store = store
        offered = store.bool(forKey: Self.key)
    }

    // MARK: - whether

    /// What decides it, read from the window.
    struct Scene: Equatable {
        /// The site, as its Boost is kept by; nil in a private tab, on Lun's
        /// own pages and on a file.
        var host: String? = "example.com"
        /// Lun and this window both: a space can have a look of its own.
        var dark = true
        /// Pages that stay light are darkened already.
        var darkens = false
        /// The site was darkened or left alone by hand before.
        var chosen = false
        /// A page someone opened to read: not an agent's or a script's tab,
        /// a pop-up, a PDF, the reader, a load that failed or one under way.
        var plain = true
        /// Nothing else asks, says or covers anything over the page.
        var clear = true
        /// The window in front, of the app in front.
        var front = true
    }

    /// Whether the question may come up over this.
    static func allows(_ scene: Scene) -> Bool {
        guard let host = scene.host, Dusk.filters(host) else { return false }
        return scene.dark && !scene.darkens && !scene.chosen && scene.plain && scene.clear && scene.front
    }

    /// How long after a page has come in, with the first of this run in
    /// `since` seconds ago.
    static func wait(since: TimeInterval, _ waits: (page: TimeInterval, first: TimeInterval)) -> TimeInterval {
        max(waits.page, waits.first - since)
    }

    /// A key that writes something, for putting the question away as someone
    /// starts to type. Space and the arrows scroll, and Tab and Return are
    /// how the question itself is answered from the keys.
    nonisolated static func writes(_ characters: String?, _ flags: NSEvent.ModifierFlags) -> Bool {
        guard flags.isDisjoint(with: [.command, .control]), let first = characters?.unicodeScalars.first else { return false }
        return first.value > 0x20 && first.value != 0x7F && !(0xF700...0xF8FF).contains(first.value)
    }

    private static func scene(of tab: Tab, in browser: Browser) -> Scene {
        let host = BoostDoor.host(for: tab)
        let styles = SiteStyles.shared
        let window = browser.window?.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        return Scene(
            host: host,
            dark: Dusk.frameIsDark && window != .aqua,
            darkens: browser.prefs.darkensPages,
            chosen: host.map { Dusk.shared.sites[$0] != nil || styles.darkens($0) || styles.isOff($0) } ?? false || tab.dusked,
            plain: tab.page == nil && !tab.bench && !tab.agent && !browser.isPopup && !tab.showsPDF && !tab.reader
                && !tab.loading && tab.failure == nil && !(tab.address.map(StoreOffer.isStorePage) ?? false),
            clear: clear(browser),
            front: tab.id == browser.activeID && (Store.testing || NSApp.isActive && browser.window?.isKeyWindow == true))
    }

    private static func clear(_ browser: Browser) -> Bool {
        // Lun's own, from the first welcome to a question from a site.
        if browser.welcoming || browser.receiving != nil || browser.asking != nil || browser.offering != nil
            || browser.cardOffering != nil || browser.suggestionShown != nil || browser.applePairing != nil
            || browser.ruleOffer != nil || browser.announcement != nil { return false }
        if AgentControl.shared.asking != nil || AgentAsk.shared.pending(in: browser) != nil { return false }
        // What someone is in the middle of.
        if browser.fieldShowing || browser.finding || browser.veiling || browser.boosting != nil
            || browser.tabSwitcher.visible || browser.peekInFront { return false }
        // One page, in its place: with two, the foot of the window is
        // neither's, and over a video there is nothing to darken.
        return browser.activeSplit == nil && !browser.frontFillsHere
    }

    // MARK: - when

    /// A page came in (Browser's didFinish). Once the question has been
    /// asked, or with Lun light, this is all that happens.
    func pageFinished(_ tab: Tab, in browser: Browser) {
        guard !offered, !Store.testing || Self.benchAsks,
              tab.id == browser.activeID, BoostDoor.host(for: tab) != nil else { return }
        let first = firstPage ?? Date()
        firstPage = first
        waiting?.cancel()
        guard Dusk.frameIsDark, !browser.prefs.darkensPages else { return }
        let wait = Self.wait(since: Date().timeIntervalSince(first), waits)
        waiting = Task { [weak self, weak tab, weak browser] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self, let tab, let browser else { return }
            self.consider(tab, in: browser)
        }
    }

    /// The page as it now stands: nobody typing in it, and light. What stops
    /// it here stops it for this page alone; the next one is asked about.
    private func consider(_ tab: Tab, in browser: Browser) {
        guard !offered, Self.allows(Self.scene(of: tab, in: browser)), let web = tab.built, let url = web.url,
              let host = BoostDoor.host(for: tab), Dusk.shared.measured(host) != true else { return }
        web.evaluateInSearch(Self.typing) { [weak self, weak tab, weak browser] typing in
            MainActor.assumeIsolated {
                guard typing as? Bool == false else { return }
                Dusk.look(at: web) { dark in
                    MainActor.assumeIsolated {
                        guard let self, let tab, let browser, let dark, tab.built === web, web.url == url else { return }
                        Dusk.shared.saw(host, dark: dark)
                        guard !dark, !self.offered, Self.allows(Self.scene(of: tab, in: browser)) else { return }
                        self.show(host, tab, in: browser)
                    }
                }
            }
        }
    }

    /// Whether the page's focus is in something that takes the keys, a
    /// password's box and a frame's page among them: wider than
    /// Browser.ownBox, since here the question is whether to keep quiet.
    static let typing = """
    (function () {
      var el = document.activeElement;
      for (var i = 0; el && el.shadowRoot && el.shadowRoot.activeElement && i < 32; i++) el = el.shadowRoot.activeElement;
      return !!el && (el.isContentEditable || /^(INPUT|TEXTAREA|SELECT|IFRAME|EMBED|OBJECT)$/.test(el.tagName));
    })()
    """

    // MARK: - up, and gone

    func show(_ host: String, _ tab: Tab, in browser: Browser) {
        offered = true
        store.set(true, forKey: Self.key)
        self.browser = browser
        up = Up(host: host, tab: tab.id, window: ObjectIdentifier(browser))
        leave(after: stays.asking)
        watch(tab, on: host, in: browser)
        AccessibilityNotification.Announcement(Self.question).post()
    }

    /// Only about the page it was asked over: it goes with the tab, the
    /// site, the dark, and the first key typed into the page.
    private func watch(_ tab: Tab, on host: String, in browser: Browser) {
        browser.$activeID.dropFirst().filter { $0 != tab.id }
            .sink { [weak self] _ in self?.away() }.store(in: &watches)
        tab.$address.dropFirst().filter { SiteStyles.host(of: $0) != host }
            .sink { [weak self] _ in self?.away() }.store(in: &watches)
        // ⇧⌘D pressed instead of an answer.
        tab.$dusked.dropFirst().filter { $0 }
            .sink { [weak self] _ in if self?.up?.said == nil { self?.away() } }.store(in: &watches)
        NSApp.publisher(for: \.effectiveAppearance).dropFirst()
            .sink { [weak self] _ in if !Dusk.frameIsDark { self?.away() } }.store(in: &watches)
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                if Self.writes(event.characters, event.modifierFlags), event.window === self?.browser?.window { self?.away() }
            }
            return event
        }
    }

    private func leave(after time: TimeInterval) {
        until = Date().addingTimeInterval(time)
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(time))
            if !Task.isCancelled { self?.away() }
        }
    }

    /// It waits while the pointer is on it, and a moment after.
    func held(_ over: Bool) {
        guard up != nil else { return }
        if over { leaving?.cancel() } else { leave(after: max(2, until.timeIntervalSinceNow)) }
    }

    func away() {
        leaving?.cancel()
        watches.removeAll()
        if let keys { NSEvent.removeMonitor(keys) }
        keys = nil
        if up != nil { up = nil }
    }

    // MARK: - answered

    static let question = "Darken this page?"

    func answer(_ answer: Answer) {
        guard let up, up.said == nil, let browser else { return away() }
        switch answer {
        case .no:
            away()
        case .once:
            if !SiteStyles.shared.darkens(up.host) { SiteStyles.shared.toggleDark(on: up.host) }
            say(Self.tried(up.host, key: ShortcutStore.shared.display(Command.darken)))
        case .always:
            browser.prefs.darkensPages = true
            say(Self.turnedOn)
        }
    }

    /// The question turns into what was done, with the way back.
    private func say(_ text: String) {
        up?.said = text
        leave(after: stays.said)
        AccessibilityNotification.Announcement(text).post()
    }

    static func tried(_ host: String, key: String?) -> String {
        "\(host) is dark now. \(key ?? "View › Boost › Darken This Site") turns it back"
    }
    static let turnedOn = "Bright pages go dark now. Settings › Appearance has the switch"

    /// Never offered, for the bench.
    func forget() {
        away()
        waiting?.cancel()
        (offered, firstPage) = (false, nil)
        store.removeObject(forKey: Self.key)
    }
}

/// The question at the foot of the window, among what else rises there
/// (ContentView.bars), and drawn as those are.
struct DuskOfferBar: View {
    let browser: Browser
    @ObservedObject private var offer = DuskOffer.shared

    var body: some View {
        let up = offer.up.flatMap { $0.window == ObjectIdentifier(browser) ? $0 : nil }
        Group {
            if let up {
                DuskOfferPill(said: up.said, held: offer.held) { offer.answer($0) }
                    .transition(.bar(.bottom))
            }
        }
        // Outside the `if`: on the pill itself nothing carries it in.
        .animation(Motion.settle, value: up)
    }
}

/// The line itself, apart from the window.
struct DuskOfferPill: View {
    var said: String?
    var held: (Bool) -> Void = { _ in }
    let answer: (DuskOffer.Answer) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: said == nil ? "moon" : "moon.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
                .accessibilityHidden(true)
            Text(said ?? DuskOffer.question)
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
            if said == nil {
                HStack(spacing: 6) {
                    Pill("No") { answer(.no) }
                        .help("It stays in View › Boost › Darken This Site")
                    Pill("Always") { answer(.always) }
                        .help("Every page that stays bright while Lun is dark")
                    Pill("Try", filled: true) { answer(.once) }
                        .help("This site only")
                }
                // Theirs first, whatever is left for the words, which can
                // go over two lines: the stack takes the words for the more
                // flexible of the two, and cut No and Always to three dots.
                .fixedSize()
                .transition(.opacity)
            }
        }
        // As tall with its buttons gone, so only its width moves.
        .frame(minHeight: 24)
        .padding(.leading, 16)
        .padding(.trailing, said == nil ? 10 : 16)
        .padding(.vertical, 9)
        .elevated(.float, in: Capsule())
        .padding(.horizontal, 16)
        .onHover(perform: held)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(said ?? DuskOffer.question)
    }
}
