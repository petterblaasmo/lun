import WebKit

/// One new browsing context for a recent real interaction. WebKit's form
/// submission path still uses its synchronous gesture indicator; after a
/// fetch, a POST to _blank can be refused even while userActivation is active.
/// Search keeps the short-lived permission outside the page instead.
struct PopupGesture {
    private var origin: String?
    private var recorded = false
    private var time: TimeInterval = 0
    private var consumed = false
    /// Whether this interaction already handed a link to another app.
    private var handed = false
    /// The interaction was on the page itself, not in one of its frames.
    private var onPage = false
    private var input = false
    private var menu = false
    /// The interaction was the middle button: a window the page opens for
    /// it goes behind, as a middle-clicked link's tab does (#1243).
    private(set) var middle = false
    /// ⌘ or ⇧ was held for it. WebKit hands a window the page opens over
    /// with no modifier flags, so the press says (#392).
    private(set) var command = false
    private(set) var shift = false
    /// The window this interaction grants goes behind: for the middle
    /// button or ⌘, as a link's tab would, unless ⇧ brings it forward.
    var behind: Bool { (middle || command) && !shift }
    /// A key was held: not a plain click.
    var held: Bool { command || shift }
    /// Which interaction this is, kept across clear(), and the tab the
    /// page's own window for it became (see opened(_:) and claim()).
    private var serial = 0
    private var made: (serial: Int, tab: UUID)?
    /// The last press of the mouse, for pop-unders (PopUnders.swift): nil
    /// once a key came after it, or the page went.
    private(set) var press: PagePress?

    /// AppKit had a press of the mouse on the page, before the page did:
    /// on no link until Lun's world says otherwise.
    mutating func pressed(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        press = PagePress(time: now)
    }

    /// Lun's world says what the press was on: the site of the link under
    /// it, or nil for none, whether it was a button the page made, and
    /// whether it was in another site's player. Only for a press AppKit had.
    mutating func pressed(on link: String?, control: Bool = false, player: PagePress.Player? = nil) {
        press?.link = link
        press?.control = control
        press?.player = player
    }

    /// A key came after the press: what the page opens now is for the key.
    mutating func keyed() {
        press = nil
    }

    mutating func record(origin: String?, kind: String, mainFrame: Bool = false, command: Bool = false, shift: Bool = false,
                         now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        // A press of the middle button is an input like any other; it only
        // says where the window it grants goes.
        let pressedMiddle = kind == "middle"
        let kind = pressedMiddle ? "input" : kind
        // Click and contextmenu follow mousedown (or keyboard activation). They must not
        // grant a second window after the first event already opened one,
        // even when the button was held for most of the activation window.
        if kind != "input", input, self.origin == origin, now >= time, now - time <= 5 {
            if kind == "menu" { menu = true }
            return
        }
        self.origin = origin
        serial += 1
        recorded = true
        time = now
        consumed = false
        handed = false
        onPage = mainFrame
        input = kind != "click"
        menu = kind == "menu"
        middle = pressedMiddle
        self.command = command
        self.shift = shift
    }

    mutating func take(origin: String?, mainFrame: Bool = false, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        // Activation in an iframe also activates its top-level document.
        // It does not activate an unrelated third-party sibling frame.
        // Opaque origins have no tuple to compare. They can activate the
        // top-level document, never another opaque (or named) subframe.
        guard recorded, (mainFrame || (origin != nil && self.origin == origin)),
              !consumed, now >= time, now - time <= 5 else { return false }
        consumed = true
        return true
    }

    /// Whether a refused window came from an interaction that already
    /// had its one: a second window for the same click, or a page's own
    /// beside the tab Search opened for a ⌘-click (see claim()). That one
    /// is the duplicate one click must not make, not a pop-up to offer.
    func spent(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        recorded && consumed && now >= time && now - time <= 5
    }

    /// Whether the page had a real click or key within the activation
    /// window, without spending it: pointer lock asks for one (see
    /// PointerLock) but opens nothing.
    func recent(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        recorded && now >= time && now - time <= 5
    }

    /// Whether the last real click or key was in a frame of this origin,
    /// within the activation window, without spending it: a passkey asked
    /// for from a frame of another site needs one in that frame (see
    /// Passkeys.delegable).
    func recent(in origin: String?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        recorded && origin != nil && self.origin == origin && now >= time && now - time <= 5
    }

    /// A link for another app (ms-excel:, zoommtg:…) asked for by a frame of
    /// another site, right after a real click or key in that very frame:
    /// Excel and Word for the web, in their officeapps.live.com frame on a
    /// SharePoint page, hand "Open in Desktop App" over this way, from a
    /// script a moment after the click (idea 1215). Or right after one on
    /// the page itself: OneDrive's own Open in app, on its page, has Word's
    /// frame of another site hand the link over (idea 1315). Never after a
    /// click in another of the page's frames. Once per interaction, and
    /// apart from the one window it grants (take()).
    mutating func takeHandOff(origin: String?, now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        guard recorded, origin != nil, self.origin == origin || onPage,
              !handed, now >= time, now - time <= 5 else { return false }
        handed = true
        return true
    }

    mutating func clear() {
        let serial = serial
        self = PopupGesture()
        self.serial = serial
    }

    /// The window take() just granted became this tab.
    mutating func opened(_ tab: UUID) {
        made = (serial, tab)
    }

    /// A tab Search opens itself for a click — ⌘-click, the middle button.
    /// One click makes one tab: a page that also calls window.open from the
    /// same click (Gmail's links do, beside their own target=_blank) gets no
    /// second one, whichever comes first. Returns the tab the page's window
    /// already became for this interaction, if it came first; otherwise the
    /// interaction is spent, so a window.open after this is refused.
    mutating func claim(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> UUID? {
        guard recorded, now >= time, now - time <= 5 else { return nil }
        if consumed, let made, made.serial == serial { return made.tab }
        consumed = true
        return nil
    }

    /// A native menu can remain open beyond the activation window. Keep the
    /// recorded frame and one-use limit when its action finally reaches WebKit.
    mutating func menuClosed(now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard menu else { return }
        menu = false
        guard recorded, !consumed, now >= time else { return }
        time = now
    }

    /// Whether a main-frame navigation leaves the page's document, which
    /// takes the interaction with it. A jump to a #fragment of the same
    /// address stays in the document, as in Safari and Chrome: a page that
    /// sets location.hash on a click and then opens its sign-in window had
    /// the window refused (idea 1200, Teams' "sign in again" banner did
    /// nothing). A reload or a POST to the same address is a new document.
    nonisolated static func leavesDocument(to url: URL?, from current: URL?, reload: Bool, method: String?) -> Bool {
        guard !reload, (method ?? "GET").uppercased() == "GET",
              let url, let current, url.fragment != nil else { return true }
        func bare(_ u: URL) -> String? {
            var parts = URLComponents(url: u, resolvingAgainstBaseURL: false)
            parts?.fragment = nil
            return parts?.string
        }
        guard let to = bare(url), let from = bare(current) else { return true }
        return to != from
    }

    static func origin(_ info: WKFrameInfo) -> String? {
        let origin = info.securityOrigin
        if let key = originKey(scheme: origin.protocol, host: origin.host, port: origin.port) { return key }
        // A sandboxed frame has an opaque origin: no tuple, so its own click
        // never matched the link it was on, and every target=_blank link in
        // it did nothing (answers some AI chats draw in a sandbox). It is
        // keyed by its own document instead, never matching a frame with a
        // tuple, nor an opaque top-level page (that one goes by mainFrame).
        guard !info.isMainFrame, let url = info.request.url?.absoluteString, !url.isEmpty else { return nil }
        return "opaque " + url
    }

    static func originKey(scheme: String, host: String, port: Int) -> String? {
        guard !scheme.isEmpty, !host.isEmpty else { return nil }
        return "\(scheme)://\(host):\(port)"
    }
}

/// Only the isolated Search world has this handler. Website code cannot
/// call it or replace its listener; dispatched events do not grant windows.
final class PopupGestureRelay: NSObject, WKScriptMessageHandler {
    static let name = "officePopupGesture"

    static let script = """
    (() => {
      const keys = new Set();
      function note(e) {
        if (!e.isTrusted) return;
        if (e.type === 'keydown' && (e.key === 'Escape' ||
            ['Shift', 'Control', 'Alt', 'Meta'].includes(e.key))) return;
        if (e.type === 'keydown') keys.add(e.code || e.key);
        if (e.repeat) return;
        // Enter can produce trusted clicks while held; those clicks have no
        // repeat flag. The initial keydown already supplied their one grant.
        if (e.type === 'click' && e.detail === 0 && keys.size) return;
        // And the keys held for it, which say where its window goes. A
        // press of the mouse says so, the link under it, if any, and the
        // button, read before the page's own handlers can change them
        // (PopUnders.swift).
        let link = '', control = null, anchor = null;
        if (e.type === 'mousedown') {
          for (const node of (e.composedPath ? e.composedPath() : [])) {
            if (!(node instanceof Element)) continue;
            if (!control && button(node)) control = node;
            if (node.localName !== 'a' && node.localName !== 'area') continue;
            const href = typeof node.href === 'string' ? node.href : node.href && node.href.animVal;
            if (href) { link = String(href); anchor = node; break; }
          }
        }
        // In a frame, whether a video lies under the pointer, and then
        // whether the press was on something small shown on it, or on the
        // player itself (PopUnders.swift).
        const player = e.type === 'mousedown' && framed() ? under(e) : 0;
        const shown = player && onIt(e, anchor || control, player);
        window.webkit.messageHandlers.officePopupGesture.postMessage(
          (e.type === 'click' ? 'click' : e.type === 'contextmenu' ? 'menu'
            : e.type === 'mousedown' && e.button === 1 ? 'middle' : 'input')
          + (e.metaKey ? '+cmd' : '') + (e.shiftKey ? '+shift' : '')
          + (e.type === 'mousedown' ? '+press' : '') + (control && !video() && small(control) ? '+control' : '')
          + (player ? '+player' : '') + (shown ? '+shown' : '')
          + (link ? '\\n' + link : ''));
      }
      // A control the page made to be pressed, not a box it listens on.
      function button(node) {
        const name = node.localName;
        if (name === 'button') return !node.disabled;
        if (name === 'input') return ['button', 'submit', 'image'].includes(String(node.type).toLowerCase()) && !node.disabled;
        return typeof node.getAttribute === 'function' && node.getAttribute('role') === 'button'
          && node.getAttribute('aria-disabled') !== 'true';
      }
      // On a page with a video, or laid over half the page, a button is as
      // likely the ad's catch (PopUnders.swift).
      function video() {
        try { return !!document.querySelector('video'); } catch (_) { return true; }
      }
      // The size of the video under the pointer, whatever is laid over it:
      // one that is really shown, not a sound, a texture or a speck. 0 for
      // none.
      function under(e) {
        try {
          for (const one of document.querySelectorAll('video')) {
            const box = one.getBoundingClientRect();
            if (box.width < 200 || box.height < 100) continue;
            if (e.clientX < box.left || e.clientX > box.right || e.clientY < box.top || e.clientY > box.bottom) continue;
            if (typeof one.checkVisibility === 'function'
                && !one.checkVisibility({ visibilityProperty: true, opacityProperty: true })) continue;
            return box.width * box.height;
          }
        } catch (_) {}
        return 0;
      }
      // A button or a link that covers less than half of the video and of the
      // frame, or anything else pressed, a sign-in made of a <div>, that
      // covers less than a quarter.
      function onIt(e, made, video) {
        try {
          const node = made || (e.composedPath ? e.composedPath()[0] : null);
          if (!(node instanceof Element) || node.localName === 'video') return false;
          const box = node.getBoundingClientRect();
          return box.width * box.height < Math.min(video, innerWidth * innerHeight) / (made ? 2 : 4);
        } catch (_) { return false; }
      }
      function framed() { return !!window.parent && window.parent !== window; }
      function small(node) {
        try {
          const box = node.getBoundingClientRect();
          return box.width * box.height < innerWidth * innerHeight / 2;
        } catch (_) { return false; }
      }
      addEventListener('mousedown', note, true);
      addEventListener('keydown', note, true);
      addEventListener('click', note, true);
      addEventListener('contextmenu', note, true);
      addEventListener('keyup', e => { if (e.isTrusted) keys.delete(e.code || e.key); }, true);
      addEventListener('blur', e => { if (e.isTrusted && e.target === window) keys.clear(); }, true);
    })();
    """

    @MainActor static func install(on controller: WKUserContentController) {
        controller.add(PopupGestureRelay(), contentWorld: Web.world, name: name)
    }

    @MainActor static var userScript: WKUserScript {
        Armed.script(script, .atDocumentStart, mainFrameOnly: false, in: Web.world)
    }

    // Extension pages share a controller, so its most recently installed
    // relay must route by the message's view, not by the tab that made it.
    @MainActor static func tab(for webView: WKWebView) -> Tab? {
        (webView.navigationDelegate as? Browser)?.popupTab(for: webView)
    }

    /// "input", or "input+cmd+shift" with the keys held; "+press" for a
    /// press of the mouse, "+control" for one on a button, "+player" for one
    /// on a video in a frame and "+shown" when it was on something small laid
    /// over it, then the link under it on a line of its own.
    nonisolated static func read(_ body: String)
        -> (kind: String, command: Bool, shift: Bool, press: Bool, control: Bool, player: PagePress.Player?, link: URL?)? {
        let lines = body.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        let parts = (lines.first ?? "").split(separator: "+").map(String.init)
        guard let kind = parts.first, ["input", "middle", "click", "menu"].contains(kind),
              Set(parts.dropFirst()).isSubset(of: ["cmd", "shift", "press", "control", "player", "shown"]) else { return nil }
        let link = lines.count > 1 ? URL(string: String(lines[1])) : nil
        let press = parts.contains("press")
        let player: PagePress.Player? = press && parts.contains("player") ? (parts.contains("shown") ? .shown : .bare) : nil
        return (kind, parts.contains("cmd"), parts.contains("shift"), press, press && parts.contains("control"), player, link)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String, let press = Self.read(body) else { return }
        MainActor.assumeIsolated {
            guard let webView = message.webView, let tab = Self.tab(for: webView) else { return }
            tab.errand.used = true
            tab.popupGesture.record(origin: PopupGesture.origin(message.frameInfo), kind: press.kind,
                                     mainFrame: message.frameInfo.isMainFrame,
                                     command: press.command, shift: press.shift)
            if press.press {
                (webView as? PageView)?.pressedLink = press.link.map { ($0, Date()) }
                // A player in a frame of the page's own site is the page's.
                let origin = message.frameInfo.securityOrigin
                let ours = BlockedPopups.site(scheme: origin.protocol, host: origin.host)
                    == BlockedPopups.site(of: tab.committed ?? webView.url)
                tab.popupGesture.pressed(on: BlockedPopups.site(of: press.link), control: press.control,
                                         player: message.frameInfo.isMainFrame || ours ? nil : press.player)
            } else if press.kind == "input" {
                tab.popupGesture.keyed()
            }
        }
    }
}
