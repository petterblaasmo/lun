import AppKit
import Combine
import SecurityInterface
import SwiftUI

// The site card: what a click on the tab you are on shows under its address,
// in the column and in the bar across the top alike — whether the connection
// is private, and the few things that belong to the page (copy its address,
// print it, its zoom, whether the blocker works there, whether it may play
// sound by itself, whether its videos float out). Right-click › Site
// Information… opens the same. It goes as soon as you type, when the
// address is left, or when one of its lines is used.
// From #56, whose bar it came with; the bar itself stayed out, since Search
// has the column or the strip, never a second row over the page.

/// The card's own small window, under the tab's address. It never takes the
/// keys: the address stays in the tab being edited, the caret where it was,
/// and a click on the card is only a click.
@MainActor
enum SiteCardPanel {
    private static var panel: Panel?
    private static var resign: Any?

    static var isShown: Bool { panel != nil }
    /// The middle of what the card hangs from, on the screen.
    private static var hung: NSPoint?
    /// Where the card that is up in `window` hangs from, on the screen: the
    /// folded tabs stay out while it is one of theirs (Fold.holding).
    static func from(in window: NSWindow?) -> NSPoint? {
        guard let panel, let window, panel.parent === window else { return nil }
        return hung
    }
    /// The tab the card that is up is about.
    private(set) static weak var shownTab: Tab?

    /// Which tab's card is up, for the buttons that open it: the site
    /// controls stay in sight while their card is (SiteDoor).
    final class Up: ObservableObject {
        @Published fileprivate(set) var tab: Tab.ID?
    }
    static let up = Up()

    // MARK: - a pin's square

    /// A pin drawn as a square has no address to open, so the card hangs
    /// from the square itself (idea 1081): where each square is in its
    /// window, from the top left, as the square last measured itself.
    /// Kept as a place rather than as a view of the square's own: SwiftUI
    /// let go of those views as it drew the squares again — for a pin
    /// brought back at launch, the one you are on, or one put down — and
    /// Site Settings… did nothing on them (idea 1118).
    /// A tab can have two for a moment, the newest last: pinned in the column
    /// of icons, its loose tile is still on its way out, measuring itself, as
    /// the pin's comes. It took the pin's place, and then went with it.
    private static var squares: [Tab.ID: [(owner: UUID, frame: CGRect)]] = [:]

    private static func note(_ frame: CGRect, of id: Tab.ID, by owner: UUID) {
        if let i = squares[id]?.firstIndex(where: { $0.owner == owner }) {
            squares[id]?[i].frame = frame
        } else {
            squares[id, default: []].append((owner, frame))
        }
    }

    /// What `owner` said of `id`, forgotten, and nothing another square said.
    private static func forget(_ id: Tab.ID, by owner: UUID) {
        squares[id]?.removeAll { $0.owner == owner }
        if squares[id]?.isEmpty == true { squares[id] = nil }
    }

    /// What the card hangs from under a square: a view of no size to speak
    /// of, never hit, moved onto the square each time.
    private static var mark: NSView?

    /// The square's place in `window`, made into a view the card can hang
    /// from; nil when the square isn't drawn there.
    static func square(for id: Tab.ID, in window: NSWindow?) -> NSView? {
        guard let window, let content = window.contentView, let frame = squares[id]?.last?.frame,
              frame.width > 0, frame.height > 0 else { return nil }
        let rect = content.isFlipped ? frame
            : CGRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height)
        guard content.bounds.intersects(rect) else { return nil }
        let view = mark ?? Spot()
        mark = view
        if view.superview !== content { view.removeFromSuperview(); content.addSubview(view) }
        view.frame = rect
        return view
    }

    /// Whether `id` has a square drawn somewhere to hang the card from.
    static func hasSquare(_ id: Tab.ID) -> Bool { squares[id] != nil }

    /// On a pin's square (or a tile of the column of icons): says where it
    /// is, for its card. The map of every space's rows draws the squares
    /// too, and leaves this out.
    struct Square: ViewModifier {
        let id: Tab.ID
        /// Off for a square only drawn, as another space's are.
        var on = true
        @State private var me = UUID()
        @State private var frame = CGRect.zero
        func body(content: Content) -> some View {
            content
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { now in
                    frame = now
                    if on { note(now, of: id, by: me) }
                }
                .onChange(of: on) { _, on in
                    if on { note(frame, of: id, by: me) } else { forget(id, by: me) }
                }
                // Another tab come into this square (Browser.rowKey).
                .onChange(of: id) { was, now in
                    guard on, squares[was]?.contains(where: { $0.owner == me }) == true else { return }
                    forget(was, by: me)
                    note(frame, of: now, by: me)
                }
                .onDisappear { forget(id, by: me) }
        }
    }

    private final class Spot: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// The card under a pin's square, from its menu's Site Settings…;
    /// a click anywhere but the card puts it away, as the address bar's
    /// button's does.
    static func show(for tab: Tab, in browser: Browser) {
        // After the edit any other tab had is let go of (follow hides the
        // card as an edit ends), so this card isn't put away with it; and
        // where the square is once picking it has settled.
        DispatchQueue.main.async {
            guard let square = square(for: tab.id, in: browser.window) else { return }
            toggle(for: tab, in: browser, under: square, button: square)
        }
    }

    /// Where the card is and the field with the caret it should hang from,
    /// on the screen, for the bench: [x, y, width, height] each.
    static func geometry(_ browser: Browser) -> [String: [Double]] {
        var out: [String: [Double]] = [:]
        let rect = { (r: NSRect) in [r.minX, r.minY, r.width, r.height].map { Double($0) } }
        if let panel { out["card"] = rect(panel.frame) }
        if let window = browser.window ?? Links.window { out["window"] = rect(window.frame) }
        if let window = browser.window ?? Links.window,
           let field = (window.firstResponder as? NSTextView)?.delegate as? NSTextField ?? anchor, field.window != nil {
            out["field"] = rect(window.convertToScreen(field.convert(field.bounds, to: nil)))
        }
        return out
    }

    // MARK: - when

    /// The field the address is being edited in. SwiftUI can make it and
    /// throw it away several times as the edit begins, so the card follows
    /// the browser's edit rather than any one field, and stands under the one
    /// with the caret.
    private static weak var anchor: NSView?
    private static var watching: [ObjectIdentifier: AnyCancellable] = [:]
    /// The address as the edit began with it.
    private static var original: String?

    static func follow(_ browser: Browser, anchor field: NSView) {
        anchor = field
        let key = ObjectIdentifier(browser)
        guard watching[key] == nil else { return }
        watching[key] = browser.$editingTab.combineLatest(browser.$tabDraft)
            .receive(on: DispatchQueue.main)
            .sink { [weak browser] editing, draft in
                MainActor.assumeIsolated {
                    guard let browser else { return }
                    guard let id = editing, !browser.renamingTab,
                          let tab = browser.tabs.first(where: { $0.id == id }), tab.isWeb
                    else { original = nil; hide(); return }
                    if original == nil {
                        // The edit began: the card comes up under the field once it
                        // is in its window.
                        original = draft
                        if browser.tabEditCard { place(tab, browser, tries: 0) }
                    } else if draft != original {
                        // Typing somewhere else: the card was about the page you are on.
                        hide()
                    }
                }
            }
    }

    /// Shown once the field it hangs from is on the window and has stopped
    /// moving: the same place at two looks a moment apart. A double-click
    /// on a tab you aren't on picks it with the first click and opens its
    /// address with the second, while the row is still settling around the
    /// tab now in front, and the field may not be where it ends up yet: the
    /// card came up near the middle of the screen (#1310).
    private static func place(_ tab: Tab, _ browser: Browser, tries: Int, last: NSRect? = nil) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            guard original != nil, browser.editingTab == tab.id, browser.tabDraft == original else { return }
            guard let field = field(in: browser), let spot = spot(of: field) else {
                if tries < 15 { place(tab, browser, tries: tries + 1) }
                return
            }
            if spot != last, tries < 15 { return place(tab, browser, tries: tries + 1, last: spot) }
            show(for: tab, in: browser, under: field)
            keepUnder(browser)
        }
    }

    /// The field with the caret in it, the one on screen; failing that, the
    /// latest one made.
    private static func field(in browser: Browser) -> NSView? {
        let focused = ((browser.window ?? Links.window)?.firstResponder as? NSTextView)?.delegate as? NSTextField
        return focused ?? anchor
    }

    /// Where `field` is on the screen, when it is somewhere the card can hang
    /// from: in a window, shown, with a size, and inside the window's content.
    private static func spot(of field: NSView) -> NSRect? {
        guard let window = field.window, !field.isHiddenOrHasHiddenAncestor, !field.bounds.isEmpty,
              let content = window.contentView else { return nil }
        let inWindow = field.convert(field.bounds, to: nil)
        guard content.frame.intersects(inWindow), !field.visibleRect.isEmpty else { return nil }
        return window.convertToScreen(inWindow)
    }

    /// While the card is up, it goes where the field goes: the row moving on
    /// as a tab opens, closes or settles beside it.
    private static var follower: Timer?
    private static func keepUnder(_ browser: Browser) {
        follower?.invalidate()
        follower = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak browser] timer in
            MainActor.assumeIsolated {
                // The window or the card gone: nothing left to follow.
                guard let browser, let panel else { return timer.invalidate() }
                guard let field = field(in: browser), let spot = spot(of: field) else { return }
                let (origin, _) = placement(panel.frame.size, under: spot, on: field.window?.screen)
                if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
            }
        }
    }

    /// Under the address, lined up with the tab's own edge — or over it,
    /// for a tab too near the bottom of the screen to have the room. Only
    /// ever beside the field: pushed up onto it, the card covered the
    /// address being edited, and what was typed there with it. True when
    /// it is over the field. `trailing`: its right edge lined up with the
    /// spot's instead, for the Site Settings button at the right end of the
    /// address row across the top: the card hung out to the right of it,
    /// past the window's edge (#773).
    static func placement(_ size: NSSize, under spot: NSRect, on screen: NSScreen?, trailing: Bool = false) -> (NSPoint, Bool) {
        var origin = NSPoint(x: trailing ? spot.maxX - size.width : spot.minX - 12, y: spot.minY - 12 - size.height)
        var above = false
        if let screen = screen?.visibleFrame {
            origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
            if origin.y < screen.minY + 8 {
                above = true
                origin.y = min(spot.maxY + 12, screen.maxY - size.height - 8)
            }
        }
        return (origin, above)
    }

    /// From a button of its own, the address bar's (AddressLine.swift): the
    /// card under `line`, or put away if it is up. There is no edit to end
    /// it there, so a click anywhere but the card, or the button again,
    /// puts it away. `trailing`: lined up with the right end of `line`, for
    /// a button at the right end of a row (#773).
    static func toggle(for tab: Tab, in browser: Browser, under line: NSView, button: NSView, trailing: Bool = false) {
        guard !isShown else { return hide() }
        show(for: tab, in: browser, under: line, trailing: trailing)
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak button] event in
            MainActor.assumeIsolated {
                // The button's own click toggles it; the card's is the card's.
                let onButton = button.map { $0.window === event.window && $0.bounds.contains($0.convert(event.locationInWindow, from: nil)) } ?? false
                if event.window !== panel, !onButton { hide() }
            }
            return event
        }
    }
    private static var clicks: Any?

    /// Under `field`, the tab's address, in `browser`'s window.
    private static func show(for tab: Tab, in browser: Browser, under field: NSView, trailing: Bool = false) {
        guard let window = field.window else { return }
        hide()
        shownTab = tab
        up.tab = tab.id
        let card = SiteCard(browser: browser, tab: tab) {
            SiteCardPanel.hide()
            browser.cancelTabEdit()
        }
        let host = FirstClick(rootView: AnyView(card.fixedSize()))
        let size = host.fittingSize
        let panel = Panel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.hidesOnDeactivate = true
        let under = window.convertToScreen(field.convert(field.bounds, to: nil))
        hung = NSPoint(x: under.midX, y: under.midY)
        let (origin, above) = placement(size, under: under, on: window.screen, trailing: trailing)
        panel.setFrameOrigin(origin)
        window.addChildWindow(panel, ordered: .above)
        // Its size follows the card, keeping the edge nearest the address
        // where it is, and the right one when it is lined up there.
        host.onResize = { [weak panel] fitted in
            guard let panel, fitted.width > 0, fitted.height > 0,
                  panel.frame.size != fitted else { return }
            var frame = panel.frame
            if !above { frame.origin.y += frame.height - fitted.height }
            if trailing { frame.origin.x += frame.width - fitted.width }
            frame.size = fitted
            panel.setFrame(frame, display: true)
        }
        self.panel = panel
        Motion.arrive(panel)
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SiteCardPanel.hide() }
        }
    }

    static func hide() {
        shownTab = nil
        if up.tab != nil { up.tab = nil }
        follower?.invalidate()
        follower = nil
        if let resign { NotificationCenter.default.removeObserver(resign) }
        resign = nil
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        guard let panel else { return }
        self.panel = nil
        Motion.leave(panel) {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
        }
    }

    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Takes the first click even though its window never becomes key, and
    /// says when what it shows changes size.
    private final class FirstClick: NSHostingView<AnyView> {
        var onResize: ((NSSize) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func layout() {
            super.layout()
            // SwiftUI can lay out a different card without invalidating the
            // host's intrinsic size. Measure after layout and resize outside it.
            let fitted = fittingSize
            let size = NSSize(width: ceil(fitted.width), height: ceil(fitted.height))
            guard size != frame.size else { return }
            DispatchQueue.main.async { [weak self] in self?.onResize?(size) }
        }
    }
}

/// The site the tab is on: how private the connection is, and the few things
/// that belong to this page rather than to the browser. The connection's line
/// goes a step further in, to what it means and the certificate behind it.
struct SiteCard: View {
    let browser: Browser
    @ObservedObject var prefs: Preferences
    @ObservedObject var tab: Tab
    /// Not read: the certificate and what came unsecured are the page's
    /// view's, which are all there once it has loaded.
    @ObservedObject var nav: Navigation
    let close: () -> Void

    /// One step in: the connection, said in full.
    @State private var deeper: Bool
    @State private var showingPermissions = false
    @ObservedObject private var notifications = SiteNotifications.shared
    /// Reach Servers on This Mac's line comes and goes with Developer Mode.
    @ObservedObject private var devMode = DevMode.shared
    /// Whether this Mac trusts the site's certificate. Unknown until it has
    /// been asked, off the main thread: asking can go to the network.
    @State private var certified: Bool?

    init(browser: Browser, tab: Tab, deeper: Bool = false, close: @escaping () -> Void) {
        self.browser = browser
        self.prefs = browser.prefs
        self.tab = tab
        nav = tab.nav
        self.close = close
        _deeper = State(initialValue: deeper)
    }

    var body: some View {
        // A step in slides over from the right and back: the card cut from
        // one face to the other, and a press on Site Permissions looked to
        // have done nothing until the eye found the new rows.
        Group {
            if showingPermissions {
                permissions.transition(.face(.trailing))
            } else if deeper, let safety {
                security(safety).transition(.face(.trailing))
            } else {
                front.transition(.face(.leading))
            }
        }
        .padding(6)
        .frame(width: 320)
        .fixedSize()
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .background(Palette.raised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Palette.rule, lineWidth: 0.5))
        .transition(.opacity)
        .animation(Motion.settle, value: deeper)
        .animation(Motion.settle, value: showingPermissions)
        .onAppear(perform: certify)
    }

    /// The host as a person says it, without the www. A page with no host —
    /// a file, about:blank — is named by what it is.
    static func site(_ url: URL) -> String {
        if let host = url.host(), !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        if url.isFileURL { return "File" }
        return url.scheme ?? url.absoluteString
    }

    // MARK: - the card, drawn as the system draws a menu

    private var front: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let url = tab.pageAddress {
                HStack(spacing: 12) {
                    Mark(icon: tab.icon, letter: tab.monogram, size: 28, globe: true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(SiteCard.site(url))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .truncationMode(.head)
                        if let safety {
                            Said(words: safety.title, tint: safety.tint) { deeper = true }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 8)
            }
            // Boost first: the site's colour, font, what is hidden on it
            // and CSS of yours (BoostPanel.swift), with what is hidden
            // here counted. Its paintbrush beside the extensions is gone,
            // as in Arc: the card is the way in, and ⌥⌘B. Not in a
            // private tab.
            if let host = BoostDoor.host(for: tab) {
                Row("Boost This Site…", note: BoostDoor.said(BoostDoor.count(host, curtain: browser.curtain)).map { "\($0) hidden" },
                    keys: ShortcutStore.shared.key(for: "view.style")?.display ?? "") {
                    after { browser.openBoost() }
                }
            }
            Lines {
                zoom
                blocker
                if let origin, !tab.shy {
                    // What this site was answered, where it can be changed;
                    // the rest a step in.
                    ForEach(answered(origin)) { kind in Permission(browser: browser, prefs: prefs, kind: kind, origin: origin) }
                }
                heard
                sound
                grounded
                darken
                if DevMode.host(of: tab.pageAddress) != nil {
                    Developer(tab: tab)
                }
                if let host = LocalServers.site(tab.pageAddress, shy: tab.shy) {
                    LocalServersLine(host: host, ready: LocalServers.ready(tab.built))
                }
                // While coding agents may use Lun: whether one asks you
                // before it sends a form here, as the hand on its line sets.
                if prefs.agents, !tab.shy, origin != nil, let site = AgentAsk.site(tab.pageAddress) {
                    AgentsAsk(site: site)
                }
                if prefs.keepsSitesAwake, tab.awakeHost != nil {
                    Line("Keep This Site Awake") {
                        Switch(on: Binding(get: { browser.keepsAwake(tab) }, set: { browser.keepAwake($0, for: tab) }))
                            .accessibilityRepresentation {
                                Toggle("Keep This Site Awake", isOn: Binding(get: { browser.keepsAwake(tab) }, set: { browser.keepAwake($0, for: tab) }))
                            }
                            .focusable()
                            .onKeyPress(.space) { browser.keepAwake(!browser.keepsAwake(tab), for: tab); return .handled }
                    }
                    .help(tab.shy ? "Only in this private tab, until it closes. Uses more memory." : "Prevents sleep and automatic closure, even when memory is low. You can still close the tab.")
                }
            }
            VStack(spacing: 0) {
                // Always there for a web page, article or not: finding out
                // takes a look at the whole page, so it is done once asked
                // for, and a page with nothing to read says so then.
                if Self.reads(tab) {
                    Row(Self.reading(tab), keys: ShortcutStore.shared.key(for: "view.reader")?.display ?? "") {
                        after { browser.toggleReader(tab) }
                    }
                    .help("The article alone, with your own text size and colours")
                }
                Row("Copy Address", keys: ShortcutStore.shared.key(for: "tabs.copyAddress")?.display ?? "") { after { browser.copyAddress() } }
                Row("Print…", keys: ShortcutStore.shared.key(for: "file.print")?.display ?? "") { after { browser.printPage() } }
                if origin != nil {
                    Row("Site Permissions", submenu: true) { showingPermissions = true }
                    // One site's fresh start, where Clear Browsing Data
                    // signs you out of every site (#455).
                    Row("Clear Cookies and Site Data") { after { browser.clearSiteData(of: tab) } }
                        .help("Signs you out of this site and loads it again. Other sites keep theirs.")
                }
            }
        }
    }

    private var origin: String? {
        guard let url = tab.pageAddress, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host() else { return nil }
        return Browser.origin(scheme, host, url.port ?? 0)
    }

    /// The permissions this site has an answer to.
    private func answered(_ origin: String) -> [CaptureChoices.Kind] {
        [.camera, .microphone, .location, .notifications].filter { kind in CaptureChoices.saved().contains { $0.kind == kind && $0.origin == origin } }
    }

    @ViewBuilder private var permissions: some View {
        if let origin {
            VStack(alignment: .leading, spacing: 6) {
                // The way back first, where the eye is when the face
                // arrives: it was under the last row.
                Row("Back", back: true) { showingPermissions = false }
                Header(title: origin)
                if tab.shy {
                    note("Permissions aren't saved in a private tab.")
                } else {
                    Lines {
                        ForEach([CaptureChoices.Kind.camera, .microphone, .location, .notifications]) { kind in
                            Permission(browser: browser, prefs: prefs, kind: kind, origin: origin)
                        }
                    }
                    if !prefs.siteNotifications {
                        note("Notifications are off in Settings › Privacy & Passwords.")
                    }
                    if [CaptureChoices.Kind.camera, .microphone, .location, .notifications].contains(where: { CaptureChoices.choice($0, origin: origin) == .different }) {
                        note("Saved two ways for this site. Pick one to keep.")
                    }
                }
            }
        }
    }

    private func note(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 12))
            .foregroundStyle(Palette.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
    }

    /// One permission and its answer.
    private struct Permission: View {
        let browser: Browser
        @ObservedObject var prefs: Preferences
        let kind: CaptureChoices.Kind
        let origin: String
        @State private var hovering = false

        var body: some View {
            let now = CaptureChoices.choice(kind, origin: origin).title
            Line(kind.title) {
                // The pop-up every other choice has (PopUp), over a menu
                // of things to do: an answer saved two ways is none of
                // the three, so there is no one value to tick.
                Menu {
                    Button("Ask") { browser.setSitePermission(nil, kind: kind, origin: origin) }
                    Button("Allow") { browser.setSitePermission(true, kind: kind, origin: origin) }
                        .disabled(kind == .notifications && !prefs.siteNotifications)
                    Button("Refuse") { browser.setSitePermission(false, kind: kind, origin: origin) }
                } label: {
                    PopUpFace(shows: now, hovering: hovering)
                }
                .menuStyle(.button)
                // Plain: its menu comes up on the press itself, with nothing to give.
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .hovers($hovering)
                .accessibilityLabel("\(kind.title): \(now)")
            }
        }
    }

    /// Whether the site's videos float out on their own (see Grounded), and
    /// whether they do as you scroll past them (ScrolledPast).
    /// Only on a streaming site, or one playing a video now (they float
    /// from any site since idea 1248), with one of Settings › General's
    /// Float the video switches on, and not in a private tab.
    @ViewBuilder private var grounded: some View {
        if !tab.shy, browser.prefs.floatsOnLeave || browser.prefs.floatsAway,
           let url = tab.pageAddress, ["http", "https"].contains(url.scheme?.lowercased()),
           Players.knows(url) || tab.playingVideo || tab.noisy, let host = url.host() {
            Ground(host: host)
        }
    }

    /// Whether Search darkens the site (see Dusk.swift), a switch like the
    /// sound's. Only while dark pages are on and doing something: not
    /// paused, and the frame dark. It takes effect on the page at once.
    @ViewBuilder private var darken: some View {
        if browser.canDusk(tab) {
            Darken(on: Binding(get: { tab.dusked }, set: { browser.dusk($0, tab) }))
        }
    }

    /// Whether the blocker works on this site (see Shield.pause), a switch
    /// like the sound's. Only with the blocker on and nothing wrong with it,
    /// and not in a private tab, which remembers nothing. The page reloads,
    /// as the blocker is decided for a page as it starts (#861).
    @ViewBuilder private var blocker: some View {
        if let host = Self.blockerHost(tab, browser) {
            Blocker(host: host) { browser.block($0, on: host, reloading: tab, asking: close, then: $1) }
        }
    }

    /// Whether the card has the Reading Mode row: a page that came as a web
    /// page, from the web or from a file. A PDF is laid out as it is, and so
    /// is a feed or JSON (DataPages.swift).
    static func reads(_ tab: Tab) -> Bool {
        guard tab.isWeb, !tab.showingPDF, tab.showsData == nil else { return false }
        return ["http", "https", "file"].contains(tab.pageAddress?.scheme?.lowercased())
    }

    /// What that row says: the words change with what a press will do.
    static func reading(_ tab: Tab) -> String { tab.reader ? "Leave Reading Mode" : "Reading Mode" }

    /// The site the blocker line is about, when the card has that line: of a
    /// page the blocker stopped whole, the site it would have been on, not the
    /// page still underneath.
    static func blockerHost(_ tab: Tab, _ browser: Browser) -> String? {
        guard !tab.shy, browser.prefs.shielded, Shield.shared.trouble == nil,
              let url = tab.failure != nil ? tab.shownURL : tab.pageAddress, ["http", "https"].contains(url.scheme?.lowercased())
        else { return nil }
        return browser.curtain.host(of: url)
    }

    /// Whether the site is heard at all (see MutedSites): off, no tab on it
    /// is. Not in a private tab, which remembers nothing.
    @ViewBuilder private var heard: some View {
        if let site = MutedSites.offered(for: tab) { Heard(site: site) }
    }

    /// Whether the site may play sound by itself (see Autoplay), a switch at
    /// the end of its line. Not in a private tab, which remembers nothing,
    /// nor on a muted site, where it says nothing, and only under Settings ›
    /// Auto-play's Stop Media with Sound: Never lets no site play, and Allow
    /// All lets every one.
    @ViewBuilder private var sound: some View {
        if !tab.shy, !MutedSites.holds(tab.pageAddress), !Store.settings.bool(forKey: Preferences.waitsKey),
           !Store.settings.bool(forKey: Preferences.soundKey),
           let url = tab.pageAddress, ["http", "https"].contains(url.scheme?.lowercased()),
           let host = url.host() {
            Sound(host: host)
        }
    }

    /// The page's size, remembered for the site (see Tab.rememberZoom), as a
    /// menu puts a control on one of its lines: the name, and the steps at
    /// its end. The number puts it back to the size every site starts at.
    private var zoom: some View {
        Line("Zoom") {
            HStack(spacing: 2) {
                Step(symbol: "minus", help: "Zoom Out", shortcut: "view.zoomOut") { browser.zoom(by: 1 / 1.1) }
                // The number is a button too (back to the size sites start
                // at): the wash and the give the steps beside it have.
                Hovered { hovering in
                    Button { browser.resetZoom() } label: {
                        Text("\(Int((tab.zoom * 100).rounded()))%")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink)
                            .frame(width: 44, height: 22)
                            .background(hovering ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(Gives(to: 0.94))
                }
                .shortcutHelp("Actual Size", "view.actualSize")
                Step(symbol: "plus", help: "Zoom In", shortcut: "view.zoomIn") { browser.zoom(by: 1.1) }
            }
            .padding(2)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    /// Its line. On is heard; it holds at once, in every tab on the site.
    private struct Heard: View {
        let site: String
        @State private var on: Bool

        init(site: String) {
            self.site = site
            _on = State(initialValue: !MutedSites.all.contains(site))
        }

        var body: some View {
            Line("Sound") {
                Switch(on: $on)
            }
            .help("Turn off to mute every tab on \(site)")
            .onChange(of: on) { _, value in MutedSites.mute(site, !value) }
        }
    }

    /// The line itself. WebKit takes it as a page loads, so a page already
    /// open stays as it came, and the line says so once flipped.
    private struct Sound: View {
        let host: String
        private let was: Bool
        @State private var on: Bool

        init(host: String) {
            self.host = host
            was = Autoplay.allowed(host)
            _on = State(initialValue: was)
        }

        var body: some View {
            Line("Play Sound by Itself") {
                if on != was {
                    Text("from the next page")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                Switch(on: $on)
            }
            .onChange(of: on) { _, value in Autoplay.set(value, for: host) }
        }
    }

    /// Its line: on is the blocker at work here.
    private struct Blocker: View {
        let host: String
        let turn: (Bool, @escaping () -> Void) -> Void
        @State private var on: Bool

        init(host: String, turn: @escaping (Bool, @escaping () -> Void) -> Void) {
            self.host = host
            self.turn = turn
            _on = State(initialValue: !Shield.shared.isPaused(on: host))
        }

        var body: some View {
            Line("Block Ads and Trackers") {
                // It moves once the page may go: asked first about something
                // typed, Cancel finds it where it was.
                Switch(on: Binding(get: { on }, set: { value in
                    turn(value) { withAnimation(Motion.settle) { on = value } }
                }))
            }
            .help("Turn off here if the site breaks; the page reloads")
        }
    }

    /// Its line. Asked each time a video would float, so it holds at once,
    /// for the page already open too. And under it, unless that is on and
    /// nothing floats here, the one that has the video come along as you
    /// scroll past it (ScrolledPast), off until it is asked for.
    private struct Ground: View {
        let host: String
        @State private var on: Bool
        @State private var scrolls: Bool

        init(host: String) {
            self.host = host
            _on = State(initialValue: Grounded.holds(host))
            _scrolls = State(initialValue: ScrolledPast.holds(host))
        }

        var body: some View {
            Line("Don't Float Videos Here") {
                Switch(on: $on)
            }
            .onChange(of: on) { _, value in
                Grounded.set(value, for: host)
                ScrolledPast.changed(host)
            }
            if !on {
                Line("Float Videos as You Scroll") {
                    Switch(on: $scrolls)
                }
                .help("Scroll past a video playing on this site and it goes into picture in picture, and back into the page once you scroll to it")
                .onChange(of: scrolls) { _, value in ScrolledPast.set(value, for: host) }
            }
        }
    }

    private struct Darken: View {
        @Binding var on: Bool

        var body: some View {
            Line("Darken This Site") {
                // The key as it is now: Settings › Shortcuts can move it.
                if let keys = ShortcutStore.shared.key(for: "view.dusk")?.display {
                    Text(keys)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                Switch(on: $on)
            }
        }
    }

    /// Developer Mode for the site (DevMode.swift): its bar over the page,
    /// at once.
    private struct Developer: View {
        @ObservedObject var tab: Tab
        @ObservedObject private var mode = DevMode.shared

        var body: some View {
            Line("Developer Mode") {
                if let keys = ShortcutStore.shared.key(for: "view.developerMode")?.display {
                    Text(keys)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                Switch(on: Binding(get: { mode.isOn(tab) }, set: { mode.set($0, for: tab.pageAddress, shy: tab.shy) }))
            }
            .help("The page's whole address and quick tools: Web Inspector, reload ignoring cache, cache off")
        }
    }

    /// Reach Servers on This Mac (LocalServers.swift): under Developer
    /// Mode, only while it is on for an https site, and never in a private
    /// tab. On takes effect from the page's next load, and the line says
    /// so; off holds at once.
    private struct LocalServersLine: View {
        let host: String
        /// Whether this tab's page view has the handler (LocalServers.ready).
        let ready: Bool
        private let was: Bool
        @State private var on: Bool

        init(host: String, ready: Bool) {
            self.host = host
            self.ready = ready
            was = LocalServers.chosen(host)
            _on = State(initialValue: was)
        }

        var body: some View {
            Line("Reach Servers on This Mac") {
                if on, !was {
                    Text(ready ? "after a reload" : "in a new tab")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                Switch(on: $on)
            }
            .help("Lets this site's page reach http servers on localhost, 127.0.0.1 and [::1], as Chrome does. "
                + "No cookies are sent; CORS still applies; frames from other sites can't use it. Not WebSockets or workers.")
            .onChange(of: on) { _, value in LocalServers.set(value, for: host) }
        }
    }

    /// Ask before submitting for the site (AgentAsk.swift), before any
    /// agent is here.
    private struct AgentsAsk: View {
        let site: String
        @ObservedObject private var ask = AgentAsk.shared

        var body: some View {
            Line("Agents Ask Before Submitting") {
                Switch(on: Binding(get: { ask.sites.contains(site) }, set: { ask.set($0, for: site) }))
            }
            .help("A coding agent asks you before it sends a form on \(site), naming the button, and goes on only once you say Submit. "
                + "Every such site is listed in Settings › Privacy › Show Sites…")
        }
    }

    // MARK: - one step in

    private func security(_ safety: Safety) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Row("Back", back: true) { deeper = false }
            if let url = tab.pageAddress {
                Header(title: SiteCard.site(url))
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: safety.symbol).font(.system(size: 12, weight: .medium))
                    Text(safety.title).font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(safety.tint)
                Text(safety.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(spacing: 0) {
                if let trust = safety.trust {
                    Row(certified == false ? "Show Certificate (Not Valid)…" : "Show Certificate…") {
                        after { SiteCard.show(trust, over: Links.window) }
                    }
                }
            }
        }
    }

    // MARK: - the connection

    /// What there is to say about the connection, from a page's own address
    /// and what WebKit knows of how it came.
    private struct Safety {
        let symbol: String
        let title: String
        let detail: String
        let tint: Color
        /// The certificate the page came with, for an https page.
        let trust: SecTrust?
    }

    /// Asked when the card opens: a page that pulls in something over plain
    /// http after that is not worth a card that changes under you.
    private var safety: Safety? {
        switch tab.pageAddress?.scheme {
        case "https":
            let trust = tab.built?.serverTrust
            // Only a certificate this Mac refused and you let through anyway
            // (see Dialogs.trust) gets this far untrusted.
            if certified == false {
                return Safety(
                    symbol: "lock.open", title: "Connection is not secure",
                    detail: "This site's certificate isn't trusted by this Mac. Someone could be reading what you send.",
                    tint: Palette.unsafe, trust: trust
                )
            }
            if tab.built?.hasOnlySecureContent == false {
                return Safety(
                    symbol: "lock.trianglebadge.exclamationmark", title: "Parts of this page are not secure",
                    detail: "The page came privately, but some of what it shows was fetched over plain http, where anyone on the network could read or change it.",
                    tint: Palette.unsafe, trust: trust
                )
            }
            return Safety(
                symbol: "lock", title: "Connection is secure",
                detail: "Your information (for example, passwords or credit card numbers) is private when it is sent to this site.",
                tint: Palette.safe, trust: trust
            )
        case "http":
            return Safety(
                symbol: "lock.open", title: "Connection is not secure",
                detail: "Don't enter passwords or credit card numbers here: anything sent to this site can be read on the way.",
                tint: Palette.unsafe, trust: nil
            )
        default:
            return nil
        }
    }

    /// Asks whether this Mac trusts the certificate, the way it would for
    /// any app. Off the main thread: the answer can need a revocation check.
    private func certify() {
        guard certified == nil, let trust = tab.built?.serverTrust else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = SecTrustEvaluateWithError(trust, nil)
            DispatchQueue.main.async { certified = ok }
        }
    }

    /// The system's own certificate sheet, over the window, or over a
    /// question about that very certificate (Browser.askTrust).
    static func show(_ trust: SecTrust, over window: NSWindow?) {
        // One panel for the whole app: up already, it can't come up again.
        guard let window, let panel = SFCertificatePanel.shared(), !panel.isVisible else { return }
        panel.beginSheet(
            for: window, modalDelegate: nil, didEnd: nil, contextInfo: nil, trust: trust, showGroup: false
        )
    }

    /// The card goes first, then the thing is done: a print panel or a sheet
    /// coming up under a popover still on its way out lands behind it.
    private func after(_ act: @escaping () -> Void) {
        close()
        DispatchQueue.main.async(execute: act)
    }

    /// The lines of settings, on a ground of their own with a rule between
    /// each two. The ones there is nothing to say on are simply absent.
    private struct Lines<Content: View>: View {
        @ViewBuilder let content: Content

        var body: some View {
            _VariadicView.Tree(Ruled()) { content }
                .background(Palette.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }

        private struct Ruled: _VariadicView_MultiViewRoot {
            func body(children: _VariadicView.Children) -> some View {
                VStack(spacing: 0) {
                    ForEach(children) { child in
                        if child.id != children.first?.id {
                            Rectangle().fill(Palette.rule).frame(height: 1).padding(.horizontal, 12)
                        }
                        child
                    }
                }
            }
        }
    }

    /// A setting's line: its name, and its control at the end.
    private struct Line<Control: View>: View {
        let title: String
        @ViewBuilder let control: Control

        init(_ title: String, @ViewBuilder control: () -> Control) {
            self.title = title
            self.control = control()
        }

        var body: some View {
            HStack(spacing: 8) {
                Text(title).font(.system(size: 13)).foregroundStyle(Palette.ink).lineLimit(1)
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
            .turnsItsSwitch(title)
        }
    }

    /// One thing to do: its title, a key equivalent at the end, the chevron
    /// where it opens more, and a wash under the pointer. The downloads
    /// card's Clear List is one too, so the two cards read as one kind.
    struct Row: View {
        let title: String
        /// A word more after the title, in grey.
        var note: String? = nil
        var keys = ""
        var submenu = false
        /// The way back out of a face a step in: an arrow before it.
        var back = false
        let act: () -> Void

        @State private var hovering = false

        init(_ title: String, note: String? = nil, keys: String = "", submenu: Bool = false, back: Bool = false, act: @escaping () -> Void) {
            self.title = title
            self.note = note
            self.keys = keys
            self.submenu = submenu
            self.back = back
            self.act = act
        }

        // A button: it gives under the press and the keyboard can press it.
        // It was a tap on a stack, with nothing to say it had been pressed.
        var body: some View {
            Button(action: act) { line }
                .buttonStyle(Gives(to: 0.98))
                .hovers($hovering)
        }

        private var line: some View {
            HStack(spacing: 0) {
                if back {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .padding(.trailing, 8)
                }
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                if let note {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.leading, 6)
                }
                Spacer(minLength: 24)
                if !keys.isEmpty {
                    Text(keys)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .fixedSize()
                }
                if submenu {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            // The card's corner less the gap to it (16 − 6).
            .background(hovering ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .contentShape(Rectangle())
        }
    }

    /// Words that open something: underlined under the pointer, so they
    /// read as something to press.
    private struct Said: View {
        let words: String
        let tint: Color
        let act: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                // The arrow is a symbol, as a row's is: it was a "›" typed
                // after the words, and underlined with them.
                HStack(spacing: 4) {
                    Text(words)
                        .font(.system(size: 12))
                        .underline(hovering)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                }
                .foregroundStyle(tint)
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.97))
            .hovers($hovering)
            .pointingHand()
            .accessibilityLabel(words)
        }
    }

    /// The site's name over a card a step in.
    private struct Header: View {
        let title: String

        var body: some View {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 2)
        }
    }

    /// A step of the zoom: the symbol alone, on a wash under the pointer.
    private struct Step: View {
        let symbol: String
        let help: String
        var shortcut: String? = nil
        let act: () -> Void

        @State private var hovering = false

        var body: some View {
            Button(action: act) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 26, height: 22)
                    .background(hovering ? Palette.fill : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.88))
            .hovers($hovering)
            .shortcutHelp(help, shortcut)
        }
    }
}

/// A menu's measurements, as macOS lays out an NSMenu (measured from one:
/// NSMenu.size with the same items), so the card sits beside the tab's
/// right-click menu as one of its own.
enum MenuMetrics {
    static let font = Font(NSFont.menuFont(ofSize: 0))
    /// One item.
    static let row: CGFloat = 24
    /// A separator's band.
    static let separator: CGFloat = 11
    /// Above the first item and under the last.
    static let pad: CGFloat = 5
    /// Where the highlight starts, from the menu's edge.
    static let inset: CGFloat = 5
    /// Where an item's text starts, from the menu's edge: a context menu
    /// without a checkmark column, as the tab's right-click is.
    static let text: CGFloat = 17
    /// From the end of the text, or of its key equivalent, to the menu's edge.
    static let trailing: CGFloat = 17
    /// A separator's line, in from either edge.
    static let rule: CGFloat = 16
    static let highlight: CGFloat = 6
    static let corner: CGFloat = 12
    /// The line under the pointer: the accent colour as a menu shows it over
    /// its glass, lighter than the accent itself (111, 162, 249 for blue).
    static let selection = Color(nsColor: NSColor(name: nil) { appearance in
        let accent = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? accent.blended(withFraction: 0.15, of: .black) ?? accent
            : accent.blended(withFraction: 0.42, of: .white) ?? accent
    })
    /// The panel's hairline edge.
    static let edge = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.26)
    }
}

extension Browser {
    /// Whether a tab's menu offers Site Settings…: a tab with a page,
    /// a pin's too (idea 1081), whose blocker and the rest were out of reach.
    static func offersSiteInformation(_ tab: Tab) -> Bool {
        !tab.isBlank && tab.address != nil
    }

    /// The tab's menu › Site Settings…: the card a click on the tab you
    /// are on shows under its address. A pin drawn as a square has no
    /// address to open, and its own click goes back to its page: the card
    /// hangs from the square instead.
    func showSiteInformation(_ tab: Tab) {
        if activeID != tab.id { select(tab) }
        // The column of icons has no address in a tile either: the card
        // hangs from the tile, as from a square.
        if tab.pin != nil || layout.iconColumn, SiteCardPanel.hasSquare(tab.id) {
            if editingTab != nil { cancelTabEdit() }
            SiteCardPanel.show(for: tab, in: self)
        } else {
            beginTabEdit(tab, card: true)
        }
    }
}

// MARK: - what loads the page again

extension Browser {
    /// `act`, which loads the tab's page again: at once, unless it has
    /// unsaved form entries. Then asked first, as Move to Space asks, and
    /// Cancel leaves everything as it was. A form that won't send is the
    /// usual reason to turn the blocker off, and what was written in it was
    /// gone with no word said. `asking`, before the question comes up: the
    /// card it came from goes first (see SiteCard.after).
    func askUnsaved(reloading tab: Tab, _ title: String, detail: String, confirm: String,
                    asking: @escaping () -> Void = {}, then act: @escaping () -> Void) {
        tab.unsaved(onPage: true) { unsaved in
            guard unsaved else { return act() }
            asking()
            DispatchQueue.main.async { Ask.sure(title, detail: detail, confirm: confirm, then: act) }
        }
    }

    /// Site Information's Block Ads and Trackers, turned for `host`. `done`
    /// once it is, and never after Cancel.
    func block(_ on: Bool, on host: String, reloading tab: Tab, asking: @escaping () -> Void = {},
               then done: @escaping () -> Void = {}) {
        askUnsaved(
            reloading: tab, "Reload Page?",
            detail: "This page has unsaved form entries. It will reload with the blocker \(on ? "on" : "off") for this site, so the entries may be lost.",
            confirm: "Reload", asking: asking
        ) { [weak tab] in
            Shield.shared.pause(host, !on)
            tab?.reload()
            done()
        }
    }
}
