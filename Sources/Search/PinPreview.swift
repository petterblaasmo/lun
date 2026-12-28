import AppKit
import SwiftUI

// A glance at a pin (idea 1205): rest the pointer on a pinned Gmail, Calendar
// or any other pin in the column and, after a moment, a small card beside it
// shows a picture of its page, its title and, for a mailbox, how many are
// unread — the way Chrome's tab hover cards and Arc's previews do, without
// going to it. Moving along the pins while one is up shows the next at once.
// A row, pinned or loose, gives the same card, beside the row (#350).
//
// Only what is already there is shown: a page that is loaded is pictured as
// it is, one asleep by the picture kept for its waking, and one never opened
// since launch by its name alone. Nothing is loaded or woken to be shown.
//
// The card is drawn only: clicks go through it, and it goes as the pointer
// leaves the pin, at a click, or as Lun goes to the back. Off in Lun, with
// no switch (RetiredSettings.fixed).

/// What a page's title says is waiting, beyond the "(3) …" at its front
/// that Unread reads: a mailbox's own way of saying it, "Inbox (3) – … –
/// Gmail".
enum Glance {
    /// Webmail that says its unread count inside its title.
    static let mailHosts: Set<String> = ["mail.google.com", "outlook.live.com", "outlook.office.com",
                                         "outlook.office365.com", "mail.proton.me", "app.fastmail.com",
                                         "mail.yahoo.com", "mail.zoho.com", "app.hey.com"]

    /// The unread count, as the pin's badge shows one: "3", "99+"; nil for none.
    static func unread(title: String, host: String?) -> String? {
        if let front = Unread.count(in: title) { return front }
        guard let host = host?.lowercased(), mailHosts.contains(host) else { return nil }
        // The mailbox's own part, before the account and the site's name.
        let first = title.components(separatedBy: " - ").first ?? title
        let part = first.components(separatedBy: " – ").first ?? first
        guard let open = part.firstIndex(of: "("), let close = part[open...].firstIndex(of: ")") else { return nil }
        let inside = part[part.index(after: open)..<close].replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: " ", with: "")
        return Unread.count(in: "(\(inside))")
    }
}

@MainActor
enum PinPreview {
    /// How long the pointer rests before the first card; the next pin's
    /// while one is up.
    static let firstDelay: TimeInterval = 0.6
    static let nextDelay: TimeInterval = 0.08

    private static var panel: NSPanel?
    private static weak var shownTab: Tab?
    private static var waiting: DispatchWorkItem?
    private static var leaving: DispatchWorkItem?
    private static var monitor: Any?
    private static var resign: Any?
    /// For the bench: the last card asked for, shown or not, and why not.
    private(set) static var last: [String: Any] = [:]

    static var isShown: Bool { panel != nil }

    /// The pointer onto a pin's square or a row (`on`), or off it.
    static func hover(_ on: Bool, tab: Tab, in browser: Browser) {
        waiting?.cancel()
        waiting = nil
        guard on else {
            // A moment's grace, for the pointer going from one pin to the
            // next: the card is taken by the next one, not put away first.
            let away = DispatchWorkItem { MainActor.assumeIsolated { hide() } }
            leaving = away
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: away)
            return
        }
        guard browser.prefs.pinPreviews else { return }
        leaving?.cancel()
        leaving = nil
        let delay = panel == nil ? firstDelay : nextDelay
        let work = DispatchWorkItem { [weak tab, weak browser] in
            MainActor.assumeIsolated {
                guard let tab, let browser else { return }
                show(tab, in: browser)
            }
        }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Why a card for `tab` would not be shown now, nil when it would.
    static func refusal(_ tab: Tab, in browser: Browser) -> String? {
        if !browser.prefs.pinPreviews { return "off" }
        // Another space's page, drawn in a swipe, or a tab of another window.
        if !browser.tabs.contains(where: { $0 === tab }) { return "not in this space" }
        if browser.active === tab { return "the tab in front" }
        if browser.editingPin == tab.id || browser.editingTab == tab.id { return "being edited" }
        // Held down is a drag of a tab, or a press about to be one.
        if NSEvent.pressedMouseButtons != 0 { return "a button is down" }
        guard let window = browser.window, window.isVisible, window.isKeyWindow, NSApp.isActive else {
            return "window not in front"
        }
        if spot(for: tab.id, in: window) == nil { return "nowhere drawn" }
        return nil
    }

    // MARK: - a row

    /// Where the row under the pointer is in its window, from the top left,
    /// as it last measured itself. A row hangs no site card, so it isn't
    /// kept among the squares (SiteCardPanel); and only the row under the
    /// pointer measures itself, so a scroll of a long list asks nothing of
    /// the others.
    private static var rows: [Tab.ID: (frame: CGRect, owner: UUID)] = [:]

    /// On a row of the column: says where it is while the pointer is on it.
    struct Row: ViewModifier {
        let id: Tab.ID
        let on: Bool
        func body(content: Content) -> some View {
            content.background {
                // A new view for another tab come into the row
                // (Browser.rowKey), which lets go of the last one's place.
                if on { Measure(id: id).id(id) }
            }
        }
    }

    private struct Measure: View {
        let id: Tab.ID
        @State private var me = UUID()
        var body: some View {
            Color.clear
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { rows[id] = ($0, me) }
                .onDisappear { if rows[id]?.owner == me { rows[id] = nil } }
        }
    }

    /// The square's or the row's place in `window`'s own coordinates; nil
    /// when neither is drawn there.
    static func spot(for id: Tab.ID, in window: NSWindow?) -> NSRect? {
        if let square = SiteCardPanel.square(for: id, in: window) { return square.convert(square.bounds, to: nil) }
        guard let window, let content = window.contentView, let frame = rows[id]?.frame,
              frame.width > 0, frame.height > 0 else { return nil }
        let rect = content.isFlipped ? frame
            : CGRect(x: frame.minX, y: content.bounds.height - frame.maxY, width: frame.width, height: frame.height)
        guard content.bounds.intersects(rect) else { return nil }
        return content.convert(rect, to: nil)
    }

    private static func show(_ tab: Tab, in browser: Browser) {
        let why = refusal(tab, in: browser)
        last = ["tab": tab.id.uuidString, "shown": why == nil, "why": why ?? "",
                "unread": glance(tab) ?? "", "picture": tab.keptPicture != nil || !tab.asleep]
        guard why == nil else { return }
        if shownTab === tab, panel != nil { return }
        // The picture first, so the card comes in at its size: the one
        // kept for a sleeping page, or the page as it is. A private tab's
        // page is never pictured outside it.
        asked = tab.id
        guard !tab.shy else { return present(tab, picture: nil, in: browser) }
        tab.preview(width: PinPreviewCard.width) { [weak tab, weak browser] image in
            MainActor.assumeIsolated {
                guard let tab, let browser, asked == tab.id else { return }
                present(tab, picture: image, in: browser)
            }
        }
    }

    /// The pin a picture is on its way for.
    private static var asked: UUID?

    private static func present(_ tab: Tab, picture: NSImage?, in browser: Browser) {
        // Still on it, and still nothing in the way.
        guard refusal(tab, in: browser) == nil, let window = browser.window,
              let rect = spot(for: tab.id, in: window) else { return }
        hide()
        shownTab = tab
        last["pictured"] = picture != nil

        let card = PinPreviewCard(tab: tab, unread: glance(tab), picture: picture, split: browser.split(for: tab)?.name)
        let host = NSHostingView(rootView: card)
        host.sizingOptions = [.intrinsicContentSize]
        let size = host.fittingSize
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.contentView = host
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The card casts its own elevation, inside the panel's margin.
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = true
        panel.appearance = window.appearance

        // Beside the square or the row, a card's gap from it on the page's
        // side, its top in line with the square's; kept on the screen. The
        // panel is the card and its margin.
        let margin = PinPreviewCard.margin
        let drawn = NSSize(width: size.width - margin * 2, height: size.height - margin * 2)
        let origin = place(drawn, beside: window.convertToScreen(rect), in: window.frame, visible: window.screen?.visibleFrame)
        panel.setFrameOrigin(NSPoint(x: origin.x - margin, y: origin.y - margin))
        panel.alphaValue = 0
        window.addChildWindow(panel, ordered: .above)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Motion.duration(.reveal)
            panel.animator().alphaValue = 1
        }
        self.panel = panel

        // Away at any click or key, and as Lun goes to the back.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown, .scrollWheel]) { event in
            MainActor.assumeIsolated { hide() }
            return event
        }
        resign = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                                        queue: .main) { _ in MainActor.assumeIsolated { hide() } }
    }

    /// Where a card of `size` goes beside `spot`, all on the screen: on
    /// the side of the window the page is, its top in line with the
    /// spot's, kept on the screen.
    static func place(_ size: NSSize, beside spot: NSRect, in window: NSRect, visible: NSRect?) -> NSPoint {
        let pageOnRight = spot.midX < window.midX
        let x = pageOnRight ? spot.maxX + Metrics.cardGap : spot.minX - Metrics.cardGap - size.width
        var origin = NSPoint(x: x, y: spot.maxY - size.height)
        if let visible {
            origin.y = max(visible.minY + 4, min(origin.y, visible.maxY - size.height - 4))
            origin.x = max(visible.minX + 4, min(origin.x, visible.maxX - size.width - 4))
        }
        return origin
    }

    static func hide() {
        waiting?.cancel()
        waiting = nil
        asked = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resign { NotificationCenter.default.removeObserver(resign) }
        resign = nil
        shownTab = nil
        guard let panel else { return }
        self.panel = nil
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    /// What the pin's page says is waiting, awake: asleep, the title it last
    /// had may be long out of date (as Tab.unread).
    static func glance(_ tab: Tab) -> String? {
        tab.asleep ? nil : Glance.unread(title: tab.title, host: tab.pageAddress?.host())
    }
}

/// The card: the page's picture when there is one, then its title, and
/// what is waiting.
struct PinPreviewCard: View {
    let tab: Tab
    let unread: String?
    let picture: NSImage?
    /// The name of the split it is pinned in (TabSplit.name), first: two
    /// squares side by side show nothing of it.
    var split: String? = nil

    static let width: CGFloat = 260

    /// The name it was given (Rename) over its page's title: a square, and
    /// a favourite's tile above all, shows no title of its own, and the
    /// card is where its name is seen.
    static func heading(_ tab: Tab) -> String {
        if let name = tab.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { return name }
        return tab.title.isEmpty ? tab.label : tab.title
    }
    /// Room round the card in its panel for the .float elevation's shadow,
    /// as the launcher has (LauncherPanel.margin).
    static let margin: CGFloat = 32

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let picture {
                Image(nsImage: picture)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: Self.width, height: Self.width * 0.62, alignment: .top)
                    .clipped()
            }
            VStack(alignment: .leading, spacing: 3) {
                if let split {
                    Text(split)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                }
                Text(Self.heading(tab))
                    .font(.system(size: 12, weight: split == nil ? .medium : .regular))
                    .foregroundStyle(split == nil ? Palette.ink : Palette.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let host = tab.pageAddress.map(SiteCard.site) {
                        Text(host).lineLimit(1)
                    }
                    if let unread {
                        Text("·")
                        Text("\(unread) unread").foregroundStyle(Palette.ink)
                    } else if tab.asleep {
                        Text("·")
                        Text("Asleep")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: Self.width, alignment: .leading)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        // Floating over the page beside the column, as the site card does.
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .padding(Self.margin)
    }
}
