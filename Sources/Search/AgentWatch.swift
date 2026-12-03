import AppKit
import WebKit

// Watching an agent's headless tab, and taking it over: show_tab puts the
// agent's own page in a window of its own, where you watch what it does —
// nothing you do there reaches the page — until you press Take Over (or the
// agent asks you to: a sign-in, a two-factor step, a CAPTCHA). Then the
// page is yours to use, and the agent is refused everything on that tab,
// reading included, until you press Hand Back. Whatever you did stays in
// the tab's store: signed in to a profile (AgentProfiles), it stays signed
// in for the next connection too.
//
// The page is the agent's own view, moved into the window and back into
// the room off every screen (PageRoom.headless) when the window closes, at
// the size it had: the agent sees no other page. A tab already in your
// window is just brought to the front.

@MainActor
final class AgentWatch: NSObject, NSWindowDelegate {
    static let shared = AgentWatch()

    /// The bar above the page.
    static let barHeight: CGFloat = 52

    final class Watch {
        let tab: Tab
        let client: String
        let window: NSWindow
        let cover = Cover()
        let words = NSTextField(wrappingLabelWithString: "")
        let button = NSButton(title: "Take Over", target: nil, action: nil)
        /// The page's size before: put back when the window closes.
        let size: NSSize
        var ask: String?
        var held = false
        var handedBack = 0

        init(tab: Tab, client: String, window: NSWindow, size: NSSize) {
            self.tab = tab
            self.client = client
            self.window = window
            self.size = size
        }
    }

    /// Over the page while it is only watched: every click, key and scroll
    /// stops here.
    final class Cover: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { isHidden ? nil : (frame.contains(point) ? self : nil) }
        override func mouseDown(with event: NSEvent) {}
        override func rightMouseDown(with event: NSEvent) {}
        override func otherMouseDown(with event: NSEvent) {}
        override func scrollWheel(with event: NSEvent) {}
        override var acceptsFirstResponder: Bool { false }
    }

    private var watches: [Tab.ID: Watch] = [:]

    func shown(_ id: Tab.ID) -> Bool { watches[id] != nil }
    func held(_ id: Tab.ID) -> Bool { watches[id]?.held == true }

    /// What show_tab says of a tab's window.
    func state(_ id: Tab.ID) -> [String: Any] {
        guard let watch = watches[id] else { return ["shown": false, "held": false] }
        return ["shown": true, "held": watch.held, "handedBack": watch.handedBack]
    }

    func handedBack(_ id: Tab.ID) -> Int { watches[id]?.handedBack ?? 0 }

    /// The tab in its window; `ask`, what the agent asks of you, said in
    /// the bar; `hold`, the page yours at once.
    func show(_ tab: Tab, client: String, ask: String?, hold: Bool) {
        let watch = watches[tab.id] ?? made(tab, client: client)
        watch.ask = ask.map { String($0.prefix(300)) } ?? watch.ask
        if hold, !watch.held { take(watch) } else { say(watch) }
        if hold || ask != nil {
            NSApp.activate(ignoringOtherApps: true)
            watch.window.makeKeyAndOrderFront(nil)
        } else {
            watch.window.orderFrontRegardless()
        }
    }

    private func made(_ tab: Tab, client: String) -> Watch {
        let web = tab.web
        let size = web.frame.size
        // A page bigger than the screen is laid out smaller while shown.
        let room = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame.size ?? NSSize(width: 1440, height: 900)
        let shown = NSSize(width: min(size.width, room.width - 40), height: min(size.height, room.height - 80 - Self.barHeight))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: shown.width, height: shown.height + Self.barHeight),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "\(client) — \(tab.title.isEmpty ? (tab.address?.host ?? "a page") : tab.title)"
        window.identifier = NSUserInterfaceItemIdentifier("AgentWatch")
        let watch = Watch(tab: tab, client: client, window: window, size: size)
        let content = NSView(frame: NSRect(x: 0, y: 0, width: shown.width, height: shown.height + Self.barHeight))
        web.removeFromSuperview()
        web.frame = NSRect(x: 0, y: 0, width: shown.width, height: shown.height)
        web.autoresizingMask = []
        content.addSubview(web)
        watch.cover.frame = web.frame
        content.addSubview(watch.cover)
        let bar = NSView(frame: NSRect(x: 0, y: shown.height, width: shown.width, height: Self.barHeight))
        watch.words.font = .systemFont(ofSize: 13)
        watch.words.maximumNumberOfLines = 2
        watch.words.lineBreakMode = .byTruncatingTail
        watch.button.bezelStyle = .rounded
        watch.button.controlSize = .regular
        watch.button.target = self
        watch.button.action = #selector(pressed(_:))
        watch.button.identifier = NSUserInterfaceItemIdentifier(tab.id.uuidString)
        let row = NSStackView(views: [watch.words, watch.button])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        watch.words.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        watch.words.setContentHuggingPriority(.defaultLow, for: .horizontal)
        watch.button.setContentHuggingPriority(.required, for: .horizontal)
        watch.button.setContentCompressionResistancePriority(.required, for: .horizontal)
        bar.addSubview(row)
        // In the middle of the bar, whatever the words' height.
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -10),
            row.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ])
        let line = NSBox(frame: NSRect(x: 0, y: 0, width: shown.width, height: 1))
        line.boxType = .separator
        bar.addSubview(line)
        content.addSubview(bar)
        window.contentView = content
        window.initialFirstResponder = watch.button
        window.delegate = self
        window.center()
        watches[tab.id] = watch
        say(watch)
        return watch
    }

    private func say(_ watch: Watch) {
        if watch.held {
            watch.words.stringValue = "This tab is yours now: \(watch.client) waits until you hand it back."
                + (watch.ask.map { "\n\($0)" } ?? "")
            watch.button.title = "Hand Back"
        } else {
            watch.words.stringValue = watch.ask.map { "\(watch.client) asks: \($0)" }
                ?? "Watching \(watch.client)'s tab. Nothing you do here reaches the page."
            watch.button.title = "Take Over"
        }
    }

    @objc private func pressed(_ sender: NSButton) {
        guard let id = sender.identifier.flatMap({ UUID(uuidString: $0.rawValue) }), let watch = watches[id] else { return }
        if watch.held { handBack(watch) } else { take(watch) }
    }

    private func take(_ watch: Watch) {
        watch.held = true
        watch.cover.isHidden = true
        say(watch)
        watch.window.makeFirstResponder(watch.tab.web)
    }

    private func handBack(_ watch: Watch) {
        watch.held = false
        watch.cover.isHidden = false
        watch.handedBack += 1
        watch.window.makeFirstResponder(watch.button)
        say(watch)
    }

    /// As its buttons would: for the bench, and for Hand Back from a menu.
    func press(_ id: Tab.ID, take wanted: Bool) {
        guard let watch = watches[id] else { return }
        if wanted, !watch.held { take(watch) } else if !wanted, watch.held { handBack(watch) }
    }

    /// The window gone, and the page back in the room at its size.
    func close(_ id: Tab.ID) {
        guard let watch = watches.removeValue(forKey: id) else { return }
        watch.window.delegate = nil
        watch.window.orderOut(nil)
        if watch.held { watch.handedBack += 1 }
        let web = watch.tab.web
        web.removeFromSuperview()
        PageRoom.headless.house(watch.tab, size: watch.size)
        PageRoom.seen(web)
        watch.window.contentView = nil
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let id = watches.first(where: { $0.value.window === window })?.key else { return }
        close(id)
    }
}
