import AppKit
import Combine
import SwiftUI

// A week to try Lun as the Mac's default browser. "Make Lun the Default" is
// a lot to ask of someone who has had the app for a minute, and "Not now" is
// the easy answer, so the welcome's page says that Lun remembers the browser
// they had. Seven days later, once, a quiet card at the foot of the column
// asks: Keep Lun, or Go Back to Safari. With the tabs across the top it is a
// pill where the update's is, with the two a click away.
//
// Only the welcome's button starts a week, and only once macOS has made Lun
// the default. Settings' Make Default promises nothing and starts nothing.
// The default changed by hand meanwhile, or the old browser gone from the
// Mac, and there is nothing left to ask: the note goes, and no card comes.
// Any answer, × among them, is the last of it.
//
// The note is this Mac's own. It has lines of its own in the settings, in
// neither list of what leaves the Mac (SettingsFile.lines, SharedSettings).

/// What a week asks of the Mac: which app opens web links, and the time.
/// NSWorkspace and the clock in the app people use (DefaultBrowserWorkspace),
/// a made-up Mac in a test world (DefaultBrowserStandIn), which so never
/// reads or changes the real one's default browser.
@MainActor
protocol DefaultBrowserMac: AnyObject {
    var now: Date { get }
    /// The app web links open in now. Nil when macOS doesn't say, which is
    /// no news either way.
    func opener() -> DefaultForAWeek.Handler?
    /// Where a browser is now, moved or updated since it was noted. Nil once
    /// it is gone from this Mac.
    func find(_ handler: DefaultForAWeek.Handler) -> URL?
    /// Asks macOS to open web links with the app at `url`. It puts up its
    /// own dialog, and `done` comes once that is answered, either way.
    func hand(to url: URL, _ done: @escaping @MainActor () -> Void)
    func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void)
}

@MainActor
final class DefaultForAWeek: ObservableObject {
    static let shared = DefaultForAWeek(mac: Store.testing ? DefaultBrowserStandIn() : DefaultBrowserWorkspace(),
                                        store: Store.settings)

    /// An app web links open in.
    struct Handler: Codable, Equatable {
        let id: String
        let path: String
        let name: String

        /// Lun, whichever copy of it.
        var isLun: Bool { id.hasPrefix(Store.ownIdentifier) }
    }

    /// The browser there was, and when Lun took its place.
    struct Note: Codable, Equatable {
        let had: Handler
        var since: Date
    }

    nonisolated static let key = "default.week"
    /// Answered, so never offered or asked again.
    nonisolated static let overKey = "default.week.over"
    static let length: TimeInterval = 7 * 86_400
    /// How far into a launch the card may come: you opened Lun for
    /// something, and this isn't it.
    static let settling: TimeInterval = 60

    let mac: DefaultBrowserMac
    private let store: UserDefaults
    var note: Note? {
        didSet {
            guard note != oldValue else { return }
            if let data = note.flatMap({ try? JSONEncoder().encode($0) }) {
                store.set(data, forKey: Self.key)
            } else {
                store.removeObject(forKey: Self.key)
            }
        }
    }
    /// The browser to go back to, while the card is up.
    @Published private(set) var card: Handler?
    /// The window with the card: the one in front, or the last one that was
    /// when a private window or a popup is.
    private weak var home: Browser?
    /// When Lun was opened. Until it is, no card.
    var launched: Date?
    private var waiting: Date?
    private var watching: Set<AnyCancellable> = []

    init(mac: DefaultBrowserMac, store: UserDefaults) {
        self.mac = mac
        self.store = store
        note = store.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Note.self, from: $0) }
    }

    /// At launch. Without a note, nothing is asked of macOS, now or later.
    func start() {
        launched = mac.now
        Front.shared.$browser.sink { [weak self] in self?.follow($0) }.store(in: &watching)
        // The default may have been changed in System Settings meanwhile.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.look() }.store(in: &watching)
        look()
    }

    // MARK: - the welcome's button

    var over: Bool { store.bool(forKey: Self.overKey) }

    /// The browser a week would remember: the default one now, unless that
    /// is Lun, or a week was answered before.
    var previous: Handler? {
        guard !over, let opener = mac.opener(), !opener.isLun else { return nil }
        return opener
    }

    /// Asks macOS to make Lun the default, and starts the week if it did.
    /// `done` hears whether links open in Lun now.
    func tryLun(_ done: @escaping @MainActor (Bool) -> Void) {
        // Read before macOS is asked: afterwards it is Lun.
        let had = previous
        mac.hand(to: Bundle.main.bundleURL) { [self] in
            let ours = mac.opener()?.isLun == true
            if ours, let had {
                note = Note(had: had, since: mac.now)
                look()
            }
            done(ours)
        }
    }

    // MARK: - the card

    /// The browser to go back to, in the window that has the card. One card
    /// at a time: "Update ready" goes first.
    func shown(in browser: Browser) -> Handler? {
        guard let card, home === browser, Self.takes(browser),
              UpdateNotice.shown(Updater.shared, browser.prefs) == nil else { return nil }
        return card
    }

    private static func takes(_ browser: Browser) -> Bool { !browser.isPopup && !browser.isPrivate }

    private func follow(_ browser: Browser?) {
        guard let browser, browser !== home, Self.takes(browser) else { return }
        if card != nil { objectWillChange.send() }
        home = browser
    }

    /// Whether it is time, and whether there is still something to ask.
    func look() {
        guard let note, let launched else { return show(nil) }
        // A launch has enough to do: macOS isn't asked in it either.
        let settled = launched.addingTimeInterval(Self.settling)
        guard mac.now >= settled else { return wait(until: settled) }
        guard let opener = mac.opener() else { return }
        guard opener.isLun else { return forget() }
        let due = note.since.addingTimeInterval(Self.length)
        guard mac.now >= due else {
            show(nil)
            return wait(until: due)
        }
        guard mac.find(note.had) != nil else { return forget() }
        show(note.had)
    }

    private func wait(until date: Date) {
        guard waiting != date else { return }
        waiting = date
        mac.after(date.timeIntervalSince(mac.now)) { [weak self] in
            guard let self, waiting == date else { return }
            waiting = nil
            look()
        }
    }

    private func show(_ had: Handler?) {
        if card != had { card = had }
    }

    private func forget() {
        note = nil
        show(nil)
    }

    private func end() {
        store.set(true, forKey: Self.overKey)
        forget()
    }

    /// Keep Lun, and the card's ×.
    func keep() { end() }

    /// Go Back to Safari. macOS asks about this too; whatever is answered
    /// there, the week is over, and `say` tells how it went.
    func goBack(_ say: @escaping @MainActor (String) -> Void) {
        guard let had = card else { return }
        end()
        guard let url = mac.find(had) else { return say(Self.stayed) }
        mac.hand(to: url) { [mac] in
            guard let opener = mac.opener(), !opener.isLun else { return say(Self.stayed) }
            say(Self.wentBack(to: opener.name))
        }
    }

    /// The same, said at the foot of a window, for long enough to read
    /// where to change it.
    func goBack(in browser: Browser) {
        goBack { [weak browser] in (browser ?? Browsers.frontBrowser).announce($0, stay: 4) }
    }

    // MARK: - its words

    static let title = "A week with Lun"
    static let keepTitle = "Keep Lun"
    static func backTitle(_ had: Handler) -> String { "Go Back to \(had.name)" }
    static func help(_ had: Handler) -> String { "Before Lun, links from other apps opened in \(had.name)." }
    static func wentBack(to name: String) -> String { "Links open in \(name) again. Change it in Settings › General." }
    /// Lun has no way to give the default away, so macOS's own is named.
    static let stayed = "Lun is still your default browser. Change it in System Settings › Desktop & Dock."

    /// A browser as people say it: Chrome, not Google Chrome.
    nonisolated static func called(_ name: String) -> String {
        var words = name.split(separator: " ")
        if words.count > 1, ["Google", "Microsoft"].contains(words[0]) { words.removeFirst() }
        if words.count > 1, words.last == "Browser" { words.removeLast() }
        return words.joined(separator: " ")
    }
}

/// The Mac itself.
@MainActor
final class DefaultBrowserWorkspace: DefaultBrowserMac {
    var now: Date { Date() }

    func opener() -> DefaultForAWeek.Handler? {
        guard let app = Links.opener, let id = Bundle(url: app)?.bundleIdentifier else { return nil }
        return .init(id: id, path: app.path, name: DefaultForAWeek.called(Mail.name(of: app)))
    }

    func find(_ handler: DefaultForAWeek.Handler) -> URL? {
        let noted = URL(fileURLWithPath: handler.path)
        if Bundle(url: noted)?.bundleIdentifier == handler.id { return noted }
        // Launch Services can still know one in the Trash.
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: handler.id)
            .flatMap { $0.pathComponents.contains(".Trash") ? nil : $0 }
    }

    func hand(to url: URL, _ done: @escaping @MainActor () -> Void) {
        Links.makeDefault(url) { _ in MainActor.assumeIsolated { done() } }
    }

    /// By the clock on the wall: a Mac asleep for the week has still had it.
    func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + delay) { MainActor.assumeIsolated { work() } }
    }
}

// MARK: - drawn

/// The card at the foot of the column, a hairline round the column's own
/// ground as "Update ready" is. The answers are under its name, not beside
/// it: they are two, and one has a browser's name in it.
struct DefaultWeekCard: View {
    @Environment(\.greys) private var greys
    let had: DefaultForAWeek.Handler
    /// The size of a title in the column.
    let size: CGFloat
    let keep: () -> Void
    let goBack: () -> Void

    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(DefaultForAWeek.title)
                    .font(.system(size: size))
                    .foregroundStyle(hovering ? Palette.ink : Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                // Its room kept while it is away, so the title stays put.
                IconButton("xmark", label: DefaultForAWeek.keepTitle, glyph: 8, weight: .semibold, size: 15, hit: 22,
                           round: true, wash: Palette.fill, action: keep)
                    .opacity(hovering ? 1 : 0)
            }
            // A column too narrow for the browser's name has it in the help,
            // and macOS's own question says it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) { answers(DefaultForAWeek.backTitle(had)) }
                HStack(spacing: 6) { answers("Go Back") }
                VStack(alignment: .leading, spacing: 6) { answers("Go Back") }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.top, 7)
        .padding(.bottom, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(hovering ? greys.hover : .clear))
        .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(shape)
        .hovers($hovering)
        .contextMenu { DefaultWeekMenu(had: had, keep: keep, goBack: goBack) }
        .help(DefaultForAWeek.help(had))
        .animation(Motion.quick, value: hovering)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(DefaultForAWeek.title)
    }

    @ViewBuilder
    private func answers(_ back: String) -> some View {
        CardButton(title: DefaultForAWeek.keepTitle, act: keep)
        CardButton(title: back, act: goBack)
    }
}

/// With the tabs across the top: the update's pill, at the far end of the
/// strip. A click opens the two answers, where a single one couldn't do.
struct DefaultWeekPill: View {
    let browser: Browser
    /// For the update put away in them, whose place this is then.
    @ObservedObject var prefs: Preferences
    @ObservedObject private var week = DefaultForAWeek.shared
    @ObservedObject private var updater = Updater.shared

    @State private var hovering = false
    @State private var open = false

    var body: some View {
        if let had = week.shown(in: browser) {
            Button { open.toggle() } label: {
                NoticePillFace(symbol: "calendar", title: DefaultForAWeek.title, lit: hovering || open)
            }
            .buttonStyle(Gives(to: 0.95))
            .focusable(false)
            .hovers($hovering)
            .contextMenu { DefaultWeekMenu(had: had, keep: week.keep) { week.goBack(in: browser) } }
            .help(DefaultForAWeek.help(had))
            .accessibilityHint("Shows how to keep Lun or go back to \(had.name)")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 12) {
                    Text(DefaultForAWeek.help(had))
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                    HStack(spacing: 8) {
                        Pill(DefaultForAWeek.keepTitle) { week.keep() }
                        Pill(DefaultForAWeek.backTitle(had)) { week.goBack(in: browser) }
                    }
                }
                .padding(14)
            }
            .animation(Motion.quick, value: hovering)
        }
    }
}

private struct DefaultWeekMenu: View {
    let had: DefaultForAWeek.Handler
    let keep: () -> Void
    let goBack: () -> Void

    var body: some View {
        Button(DefaultForAWeek.keepTitle, action: keep)
        Button(DefaultForAWeek.backTitle(had), action: goBack)
    }
}
