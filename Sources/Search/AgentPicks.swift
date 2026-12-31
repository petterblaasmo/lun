import AppKit
import WebKit

// Send to Agent and Copy for Agent: an element you right-click, handed to a
// coding agent. "Send to <agent>" keeps it for that agent's connection,
// which reads it with get_selection (it can't be told in its chat: MCP has
// no way to speak first); "Copy for Agent" puts the same, as text, on the
// clipboard for any chat app. Both only while Let coding agents use Lun is
// on, and Send never from a private tab.
//
// What goes: where the element is (address, a CSS selector, how Playwright
// would find it, and, in the agent's own tab, an element handle it can use
// straight away), what it is (tag, attributes, text, the start of its
// HTML, its box and computed styles, its parents), where it came from in
// the source when the page says (React's components and _debugSource,
// Vue's __file, Svelte's __svelte_meta, Sentry's data-sentry-* attributes),
// and a picture of it with password and card fields hidden. A secret
// field's value never goes.
//
// The element is the one under your last right-click, kept by `watch` in
// Search's world; the source is read in the page's own world, where a
// framework keeps it, and only read.

@MainActor
final class AgentPicks {
    static let shared = AgentPicks()

    struct Pick {
        let id: Int
        let at: Date
        let tab: Tab.ID
        /// What the element is and where, as get_selection gives it.
        let details: [String: Any]
        let png: Data?
        /// Its place among the agent's last read_page elements, when it
        /// read this tab: an element handle.
        let snap: Int?
        let index: Int?
    }

    /// The last pick sent to each agent's connection (AgentSession.id).
    private(set) var sent: [UUID: Pick] = [:]
    /// The last pick each connection has been given.
    var given: [UUID: Int] = [:]
    /// get_selection calls waiting for something now, per connection: sent
    /// while one waits, the agent has it at once; otherwise only once it
    /// asks, as nothing in MCP lets Lun tell it first.
    private var listening: [UUID: Int] = [:]
    /// Agents that stopped waiting for a pick they asked for.
    fileprivate var abandoned: Set<UUID> = []
    private var counter = 0

    /// How long a right-click's element is taken as the one meant.
    static let fresh: TimeInterval = 120

    /// The element under your last right-click in the main frame, in
    /// Search's world: a page's own made-up contextmenu never counts.
    static let watch = #"""
    (function () {
      if (window.__lunPickWatch) return;
      Object.defineProperty(window, '__lunPickWatch', { value: true });
      document.addEventListener('contextmenu', function (e) {
        if (!e.isTrusted) return;
        var path = e.composedPath(), el = null;
        for (var i = 0; i < path.length; i++) if (path[i].nodeType === 1) { el = path[i]; break; }
        window.__lunPicked = el;
        window.__lunPickedAt = Date.now();
      }, true);
    })();
    """#

    // MARK: - the menu

    /// The page menu's items for a tab: Send to each agent connected, and
    /// Copy for Agent. None while agents are off.
    func items(for tab: Tab) -> [NSMenuItem] {
        guard Shared.prefs.agents else { return [] }
        var out: [NSMenuItem] = []
        let shy = !tab.web.configuration.websiteDataStore.isPersistent
        let agents = AgentControl.shared.sessions.filter { $0.consent.state == .allowed }
        let mine = agents.filter { $0.own.contains(tab.id) }
        // A private page goes to no agent but one working in it.
        let reachable = shy ? mine : agents
        if reachable.count == 1, let session = reachable.first {
            let send = Item(title: "Send to \(session.name)") { [weak self, weak tab, weak session] in
                guard let tab, let session else { return }
                self?.send(tab, to: session)
            }
            send.toolTip = Self.sendTip(session.name)
            out.append(send)
            out.append(Item(title: "Pick for \(session.name)…") { [weak self, weak tab, weak session] in
                guard let tab, let session else { return }
                self?.startPicking(tab, for: session)
            })
        } else if reachable.count > 1 {
            for (title, picking) in [("Send to Agent", false), ("Pick for Agent", true)] {
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                let menu = NSMenu(title: title)
                for session in reachable {
                    let one = Item(title: session.name + (picking ? "…" : "")) { [weak self, weak tab, weak session] in
                        guard let tab, let session else { return }
                        if picking { self?.startPicking(tab, for: session) } else { self?.send(tab, to: session) }
                    }
                    if !picking { one.toolTip = Self.sendTip(session.name) }
                    menu.addItem(one)
                }
                item.submenu = menu
                out.append(item)
            }
        }
        if AgentNotes.can(tab) {
            let note = Item(title: "Note for Agent…") { [weak tab] in
                if let tab { AgentNotes.shared.start(tab, clicked: true) }
            }
            note.toolTip = "Write what you want of this; it goes with your next message"
            out.append(note)
        }
        let copy = Item(title: "Copy for Agent") { [weak self, weak tab] in
            guard let tab else { return }
            self?.copy(tab)
        }
        copy.toolTip = "Copies this element as text, to paste into any agent's chat"
        out.append(copy)
        return out
    }

    static func sendTip(_ client: String) -> String {
        "Kept for \(client) until it asks for it, or sent at once if it is waiting"
    }

    // MARK: - who is waiting

    func listen(_ session: UUID) { listening[session, default: 0] += 1 }

    func stopListening(_ session: UUID) {
        guard let count = listening[session] else { return }
        listening[session] = count > 1 ? count - 1 : nil
    }

    /// What the outline says once something is sent: received now, or kept
    /// until the agent asks.
    func sentLabel(_ session: AgentSession) -> String {
        (listening[session.id] ?? 0) > 0 ? "Sent to \(session.name)" : "\(session.name) gets it next time it asks"
    }

    private final class Item: NSMenuItem {
        private let run: () -> Void

        init(title: String, run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(go), keyEquivalent: "")
            target = self
        }

        required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

        @objc private func go() { run() }
    }

    // MARK: - sending and copying

    func send(_ tab: Tab, to session: AgentSession) {
        Task { @MainActor in
            guard let pick = await take(tab) else { return NSSound.beep() }
            sent[session.id] = pick
            await flash(tab, pick, label: sentLabel(session))
        }
    }

    func copy(_ tab: Tab) {
        Task { @MainActor in
            guard let pick = await take(tab) else { return NSSound.beep() }
            Self.board.clearContents()
            Self.board.setString(Self.markdown(pick.details), forType: .string)
            await flash(tab, pick, label: "Copied, paste it into your agent's chat")
        }
    }

    /// The clipboard; a test run's own, so a probe never touches yours.
    static var board: NSPasteboard {
        Store.testing ? NSPasteboard(name: NSPasteboard.Name("com.lunbrowser.lun.agent-picks-test")) : .general
    }

    /// Forgotten with the connection.
    func forget(_ session: UUID) {
        sent[session] = nil
        given[session] = nil
        listening[session] = nil
    }

    /// The element under the last right-click, read, sourced and pictured.
    func take(_ tab: Tab) async -> Pick? {
        let web = tab.web
        let nonce = UUID().uuidString
        guard let raw = await Self.run(web, PageScripts.call(Self.gather, [nonce, AgentControl.key, Self.fresh * 1000])) as? String,
              var details = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
              details["error"] == nil else { return nil }
        let snap = details.removeValue(forKey: "snap") as? Int
        let index = details.removeValue(forKey: "index") as? Int
        let view = details.removeValue(forKey: "view") as? [Double] ?? []
        if let locate = details.removeValue(forKey: "locate") as? [String: Any], let found = AgentRecorder.locator(locate) {
            details["playwright"] = found
        }
        if let source = try? await web.callAsyncJavaScript(Self.source, arguments: ["nonce": nonce], in: nil, contentWorld: .page),
           let found = Self.cleaned(source), !found.isEmpty {
            details["source"] = found
        }
        let png = await picture(web, view)
        counter += 1
        details["id"] = counter
        return Pick(id: counter, at: Date(), tab: tab.id, details: details, png: png, snap: snap, index: index)
    }

    /// What the page's world said of the source, as plain strings and
    /// numbers only: the page could have said anything.
    static func cleaned(_ value: Any?) -> [String: Any]? {
        guard let said = value as? [String: Any] else { return nil }
        var out: [String: Any] = [:]
        for key in ["framework", "file", "component"] {
            if let text = said[key] as? String, !text.isEmpty { out[key] = String(text.prefix(500)) }
        }
        for key in ["line", "column"] {
            if let number = said[key] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { out[key] = number.intValue }
        }
        if let names = said["components"] as? [Any] {
            let kept = names.compactMap { ($0 as? String).map { String($0.prefix(100)) } }.prefix(8)
            if !kept.isEmpty { out["components"] = Array(kept) }
        }
        return out
    }

    /// The element's part of the view, secret fields hidden for the time
    /// it is taken.
    private func picture(_ web: WKWebView, _ view: [Double]) async -> Data? {
        guard view.count == 4, view[2] >= 1, view[3] >= 1 else { return nil }
        let zoom = web.pageZoom > 0 ? Double(web.pageZoom) : 1
        let bounds = web.bounds
        var rect = CGRect(x: view[0] * zoom, y: view[1] * zoom, width: view[2] * zoom, height: view[3] * zoom)
            .intersection(CGRect(origin: .zero, size: bounds.size))
        guard !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
        if !web.isFlipped { rect.origin.y = bounds.height - rect.maxY }
        let key = AgentControl.key + "Picked"
        _ = await Self.run(web, PageScripts.hidden(key: key))
        let configuration = WKSnapshotConfiguration()
        configuration.rect = rect
        configuration.afterScreenUpdates = true
        let image = try? await web.takeSnapshot(configuration: configuration)
        _ = await Self.run(web, PageScripts.shown(key: key))
        guard let image, let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// An outline over the element for a moment, with what was done.
    private func flash(_ tab: Tab, _ pick: Pick, label: String) async {
        guard let box = pick.details["viewBox"] as? [Double] else { return }
        _ = await Self.run(tab.web, PageScripts.call(Self.outline, [box, label]))
    }

    /// A script in Search's world, its result or nil.
    private static func run(_ web: WKWebView, _ script: String) async -> Any? {
        await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
            web.evaluateJavaScript(script, in: nil, in: Web.world) { result in
                done.resume(returning: try? result.get())
            }
        }
    }

    // MARK: - for a chat app

    /// The pick as text to paste into any agent's chat.
    static func markdown(_ details: [String: Any], html whole: Bool = true) -> String {
        var lines = ["An element from \(details["title"] as? String ?? "a page") (\(details["url"] as? String ?? "")), picked in Lun:"]
        if let selector = details["selector"] as? String { lines.append("- Selector: `\(selector)`") }
        if let locator = details["playwright"] as? String { lines.append("- Playwright: `\(locator)`") }
        if let source = details["source"] as? [String: Any] {
            var place = source["file"] as? String ?? ""
            if !place.isEmpty, let line = source["line"] { place += ":\(line)" }
            var said: [String] = []
            if !place.isEmpty { said.append(place) }
            if let names = source["components"] as? [String], !names.isEmpty {
                said.append("\(source["framework"] as? String ?? "component"): \(names.joined(separator: " › "))")
            } else if let component = source["component"] as? String {
                said.append("component \(component)")
            }
            if !said.isEmpty { lines.append("- Source: " + said.joined(separator: " (") + (said.count > 1 ? ")" : "")) }
        }
        if let box = details["box"] as? [String: Any] {
            lines.append("- Box: \(box["width"] ?? 0)×\(box["height"] ?? 0) at \(box["x"] ?? 0),\(box["y"] ?? 0) (CSS pixels on the page)")
        }
        if let text = details["text"] as? String, !text.isEmpty { lines.append("- Text: \(text)") }
        if let styles = details["styles"] as? [String: String], !styles.isEmpty {
            lines.append("- Styles: " + styles.keys.sorted().map { "\($0): \(styles[$0]!)" }.joined(separator: "; "))
        }
        if let parents = details["parents"] as? [String], !parents.isEmpty {
            lines.append("- Inside: " + parents.joined(separator: " < "))
        }
        if whole, let html = details["html"] as? String, !html.isEmpty {
            lines.append("")
            lines.append("```html")
            lines.append(html)
            lines.append("```")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - the scripts

    /// The element read in Search's world: what it is, where, and how it
    /// would be found; marked with `nonce` for `source`, and added to the
    /// agent's elements from its last read_page when there are some.
    private static let gather = #"""
    (function (nonce, key, fresh) {
      var el = window.__lunPicked;
      if (!el || !el.isConnected || Date.now() - (window.__lunPickedAt || 0) > fresh) return JSON.stringify({ error: 'none' });
      var hidden = secret(el), r = el.getBoundingClientRect();
      var out = { url: location.href, title: document.title, tag: el.tagName.toLowerCase(), role: role(el), name: name(el),
        box: { x: Math.round(r.left + scrollX), y: Math.round(r.top + scrollY), width: Math.round(r.width), height: Math.round(r.height) },
        view: [r.left, r.top, r.width, r.height],
        viewBox: [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)],
        viewport: { width: innerWidth, height: innerHeight, scrollX: Math.round(scrollX), scrollY: Math.round(scrollY) } };
      if (hidden) out.secret = true;
      var text = String(el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
      if (text && !hidden) out.text = text.slice(0, 500);
      var attributes = {};
      for (var i = 0; i < el.attributes.length && i < 40; i++) {
        var a = el.attributes[i];
        attributes[a.name] = hidden && a.name === 'value' ? '(kept back)' : String(a.value).slice(0, 300);
      }
      out.attributes = attributes;
      if (hidden) {
        var open = el.cloneNode(false); open.removeAttribute('value');
        out.html = open.outerHTML.slice(0, 2000);
      } else {
        var html = el.outerHTML || '';
        out.html = html.length > 2000 ? html.slice(0, 1999) + '…' : html;
      }
      // How a test would find it, as AgentRecorder writes it.
      var at = { role: role(el), name: name(el) };
      if (el.tagName === 'INPUT' && /^password$/i.test(el.type || '')) at.role = 'password';
      if (closedIn(el)) at.closed = true;
      var tid = el.getAttribute('data-testid');
      if (tid && document.querySelectorAll('[data-testid="' + CSS.escape(tid) + '"]').length === 1) at.testId = tid;
      var same = candidates().filter(function (c) { return c === el || (visible(c) && role(c) === at.role && name(c) === at.name); });
      at.count = same.length; at.nth = same.indexOf(el);
      if (/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) {
        var label = el.labels && el.labels.length ? squash(labelled(el.labels[0])) : '';
        if (label) at.label = label;
        var placeholder = squash(el.getAttribute('placeholder'));
        if (placeholder) at.placeholder = placeholder;
      }
      if (el.getRootNode() === document) {
        if (el.id && document.querySelectorAll('#' + CSS.escape(el.id)).length === 1) at.css = '#' + CSS.escape(el.id);
        else {
          var parts = [];
          for (var n = el; n && n !== document.documentElement; n = n.parentElement) {
            var k = 1;
            for (var p = n.previousElementSibling; p; p = p.previousElementSibling) if (p.tagName === n.tagName) k++;
            parts.unshift(n.tagName.toLowerCase() + ':nth-of-type(' + k + ')');
          }
          var path = 'html > ' + parts.join(' > ');
          if (document.querySelector(path) === el) at.css = path;
        }
        if (at.css) out.selector = at.css;
      }
      out.locate = at;
      var cs = getComputedStyle(el), styles = {};
      ['display', 'position', 'width', 'height', 'margin', 'padding', 'box-sizing', 'border', 'border-radius', 'color',
       'background-color', 'background-image', 'font-family', 'font-size', 'font-weight', 'line-height', 'text-align',
       'opacity', 'z-index', 'overflow', 'flex-direction', 'justify-content', 'align-items', 'gap',
       'grid-template-columns', 'transform', 'box-shadow'].forEach(function (prop) {
        var v = cs.getPropertyValue(prop);
        // What every element has unless told otherwise says nothing.
        var plain = !v || v === 'none' || v === 'normal' || v === 'auto' || v === '0px' || v === 'rgba(0, 0, 0, 0)' || v === 'visible' || v === 'static' ||
          (prop === 'opacity' && v === '1') || (prop === 'text-align' && v === 'start') || (prop === 'box-sizing' && v === 'content-box') ||
          (prop === 'border' && /^0px none/.test(v)) ||
          (/^(flex-direction|justify-content|align-items|gap|grid-template-columns)$/.test(prop) && !/flex|grid/.test(cs.display));
        if (!plain || prop === 'display' || prop === 'width' || prop === 'height') styles[prop] = String(v).slice(0, 200);
      });
      out.styles = styles;
      var parents = [];
      for (var up = el.parentElement; up && up !== document.documentElement && parents.length < 5; up = up.parentElement) parents.push(described(up));
      out.parents = parents;
      var kept = globalThis[key];
      if (kept && kept.els) {
        var known = kept.els.indexOf(el);
        if (known < 0) { kept.els.push(el); if (kept.says) kept.says.push(role(el) + ' "' + name(el) + '"'); known = kept.els.length - 1; }
        out.snap = kept.snap; out.index = known;
      }
      el.setAttribute('data-lun-pick', nonce);
      return JSON.stringify(out);
    })
    """#

    /// Where the element came from in the source, as the page's own
    /// framework keeps it, read in the page's world and only read.
    private static let source = #"""
    const el = document.querySelector('[data-lun-pick="' + nonce + '"]');
    if (!el) return null;
    el.removeAttribute('data-lun-pick');
    const out = {};
    try {
      for (const [attr, key] of [['data-sentry-source-file', 'file'], ['data-sentry-component', 'component'],
                                 ['data-inspector-relative-path', 'file'], ['data-inspector-line', 'line']]) {
        const found = el.closest('[' + attr + ']');
        if (found && out[key] == null) out[key] = key === 'line' ? Number(found.getAttribute(attr)) : found.getAttribute(attr);
      }
      const fiberKey = (n) => Object.keys(n).find((k) => k.startsWith('__reactFiber$') || k.startsWith('__reactInternalInstance$'));
      let node = el;
      while (node && !fiberKey(node)) node = node.parentElement;
      if (node) {
        const components = [];
        for (let f = node[fiberKey(node)]; f && components.length < 8; f = f.return) {
          const type = f.type;
          const named = type && (typeof type === 'function' || typeof type === 'object') ? (type.displayName || type.name || (type.render && type.render.name)) : null;
          if (named && typeof named === 'string') components.push(named);
          if (out.file == null && f._debugSource) {
            out.file = f._debugSource.fileName; out.line = f._debugSource.lineNumber; out.column = f._debugSource.columnNumber;
          }
        }
        if (components.length) { out.framework = 'react'; out.components = components; }
      }
      if (!out.framework) {
        let n = el;
        while (n && !n.__vueParentComponent && !n.__vue__) n = n.parentElement;
        if (n && n.__vueParentComponent) {
          const names = [];
          for (let c = n.__vueParentComponent; c && names.length < 8; c = c.parent) {
            const t = c.type || {};
            if (t.__name || t.name) names.push(t.__name || t.name);
            if (out.file == null && t.__file) out.file = t.__file;
          }
          out.framework = 'vue'; if (names.length) out.components = names;
        } else if (n && n.__vue__) {
          out.framework = 'vue';
          const o = n.__vue__.$options || {};
          if (o.__file) out.file = o.__file;
          if (o.name) out.components = [o.name];
        }
      }
      if (!out.framework) {
        let n = el;
        while (n && !n.__svelte_meta) n = n.parentElement;
        if (n) {
          const loc = n.__svelte_meta.loc || {};
          out.framework = 'svelte';
          if (loc.file) { out.file = loc.file; out.line = loc.line; out.column = loc.column; }
        }
      }
    } catch (e) {}
    return out;
    """#

    /// An outline over the element for a moment, in a shadow root of its
    /// own so nothing of the page's styles reaches it.
    private static let outline = #"""
    (function (box, label) {
      var host = document.createElement('div');
      host.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647';
      var root = host.attachShadow({ mode: 'closed' });
      var frame = document.createElement('div');
      frame.style.cssText = 'position:fixed;box-sizing:border-box;border:2px solid #2563eb;border-radius:4px;' +
        'background:rgba(37,99,235,.12);transition:opacity .4s;left:' + box[0] + 'px;top:' + box[1] + 'px;width:' +
        Math.max(box[2], 4) + 'px;height:' + Math.max(box[3], 4) + 'px';
      var tag = document.createElement('span');
      tag.textContent = label;
      tag.style.cssText = 'position:absolute;left:-2px;background:#2563eb;color:#fff;font:600 12px -apple-system,system-ui,sans-serif;' +
        'padding:3px 7px;border-radius:4px;white-space:nowrap;' + (box[1] < 26 ? 'top:' + (Math.max(box[3], 4) + 2) + 'px' : 'top:-24px');
      frame.appendChild(tag);
      root.appendChild(frame);
      document.documentElement.appendChild(host);
      setTimeout(function () { frame.style.opacity = '0'; }, 2000);
      setTimeout(function () { host.remove(); }, 2500);
      return JSON.stringify({ ok: true });
    })
    """#
}

// MARK: - the picker

// Picking on the page instead of right-clicking: started by an agent
// (get_selection with pick) or from the menu (Pick for <agent>…, which
// starts on the element right-clicked, ↑ for what holds it). Moving
// the pointer outlines the element under it with its size; ↑ goes to its
// parent and ↓ back; a click or Enter picks it, and Esc or Cancel stops.
// While picking, the page gets none of the clicks and keys the picker
// takes, and only yours count: a page's own made-up events are ignored.
//
// Started by an agent, it says so ("Claude Code asks you to pick an
// element"), and never cuts into your typing: it waits for a pause in it,
// and keys meant for a field you are typing in (Enter, the arrows) stay
// the field's; only Esc is the picker's there.

extension AgentPicks {
    enum Picked {
        case picked(Pick)
        case cancelled
        case timedOut
        case failed
    }

    /// Its client stopped waiting for the pick it asked for: the picker is
    /// taken down.
    func abandon(_ session: UUID) {
        if listening[session] != nil { abandoned.insert(session) }
    }

    /// The picker on the tab's page until something is picked, stopped or
    /// `timeout` runs out; picked, it is sent to `session`.
    func pick(_ tab: Tab, for session: AgentSession, timeout: TimeInterval, fromRightClick: Bool = false) async -> Picked {
        let web = tab.web
        let words = fromRightClick ? "Click what to send to \(session.name)" : "\(session.name) asks you to pick an element"
        if !fromRightClick { await Self.pause(in: tab) }
        guard await Self.run(web, PageScripts.call(Self.picker, [words, fromRightClick ? Self.fresh * 1000 : 0])) as? String == "picking" else {
            return .failed
        }
        let ends = Date().addingTimeInterval(timeout)
        abandoned.remove(session.id)
        while Date() < ends {
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard AgentControl.shared.sessions.contains(where: { $0 === session }), abandoned.remove(session.id) == nil else { break }
            switch await Self.run(web, "window.__lunPickerState || ''") as? String ?? "" {
            case "picking":
                continue
            case "picked":
                guard let pick = await take(tab) else { return .failed }
                sent[session.id] = pick
                await flash(tab, pick, label: sentLabel(session))
                return .picked(pick)
            case "cancelled":
                return .cancelled
            default:
                // The page went: a new document has no picker.
                return .cancelled
            }
        }
        _ = await Self.run(web, "window.__lunPicker && window.__lunPicker.stop('timeout'); true")
        return .timedOut
    }

    /// Until you stop typing in the tab's window, for a few seconds at
    /// most: an agent's picker put up mid-word was in the way of it.
    private static func pause(in tab: Tab) async {
        let ends = Date().addingTimeInterval(5)
        while Date() < ends, NSApp.isActive, tab.web.window?.isKeyWindow == true,
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 1.5 {
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
    }

    /// From the menu: picking on this tab, for `session`.
    func startPicking(_ tab: Tab, for session: AgentSession) {
        Task { @MainActor in
            if case .failed = await pick(tab, for: session, timeout: 120, fromRightClick: true) { NSSound.beep() }
        }
    }

    /// `plain`: a colour, for a picker that is no agent's (WatchPicker): the
    /// outline in it, saying what the element says rather than what it is.
    static let picker = #"""
    (function (words, fresh, plain) {
      if (window.__lunPicker) window.__lunPicker.stop('replaced');
      var host = document.createElement('div');
      host.style.cssText = 'position:fixed;inset:0;pointer-events:none;z-index:2147483647';
      var root = host.attachShadow({ mode: 'closed' });
      var style = document.createElement('style');
      style.textContent =
        '.box{position:fixed;box-sizing:border-box;border:2px solid #2563eb;background:rgba(37,99,235,.10);border-radius:3px;display:none}' +
        '.tag{position:absolute;left:-2px;top:-22px;background:#2563eb;color:#fff;font:600 11px -apple-system,system-ui,sans-serif;' +
        'padding:2px 6px;border-radius:3px;white-space:nowrap}' +
        // One line where there is room; half a split's page has less, and the
        // words then go on to the next one, with Cancel still beside them.
        '.bar{position:fixed;left:0;right:0;top:12px;margin:0 auto;width:max-content;max-width:calc(100% - 24px);box-sizing:border-box;' +
        'background:rgba(20,20,22,.92);color:#fff;font:500 13px/1.4 -apple-system,system-ui,sans-serif;padding:8px 8px 8px 14px;' +
        'border-radius:10px;box-shadow:0 4px 16px rgba(0,0,0,.25);pointer-events:auto;display:flex;align-items:center}' +
        '.says{display:flex;flex-wrap:wrap;gap:2px 10px;min-width:0}.bar b{font-weight:600}.bar span{opacity:.7}' +
        '.bar button{all:unset;flex:none;white-space:nowrap;margin-left:12px;padding:3px 10px;border-radius:6px;background:rgba(255,255,255,.16);' +
        'font:500 12px -apple-system,system-ui,sans-serif;color:#fff;cursor:default}';
      if (plain) style.textContent += '.box{border-color:' + plain + ';background:color-mix(in srgb,' + plain + ' 12%,transparent)}' +
        '.tag{background:' + plain + ';font-size:12px;top:-24px;max-width:40vw;overflow:hidden;text-overflow:ellipsis}';
      var box = document.createElement('div'); box.className = 'box';
      var tag = document.createElement('div'); tag.className = 'tag'; box.appendChild(tag);
      var bar = document.createElement('div'); bar.className = 'bar';
      var says = document.createElement('div'); says.className = 'says'; bar.appendChild(says);
      var said = document.createElement('b'); said.textContent = words; says.appendChild(said);
      var keys = document.createElement('span'); keys.textContent = '↑ ↓ parent and back · Esc to cancel'; says.appendChild(keys);
      var cancel = document.createElement('button'); cancel.textContent = 'Cancel'; bar.appendChild(cancel);
      root.appendChild(style); root.appendChild(box); root.appendChild(bar);
      document.documentElement.appendChild(host);
      var current = null, trail = [];
      function hit(x, y) {
        var el = document.elementFromPoint(x, y);
        while (el && el.shadowRoot) {
          var deeper = el.shadowRoot.elementFromPoint(x, y);
          if (!deeper || deeper === el) break;
          el = deeper;
        }
        // The bar takes the pointer for its Cancel: never itself picked.
        return el === document.documentElement || el === host ? null : el;
      }
      function show(el) {
        current = el;
        var r = el.getBoundingClientRect();
        box.style.display = 'block';
        box.style.left = r.left + 'px'; box.style.top = r.top + 'px';
        box.style.width = Math.max(r.width, 2) + 'px'; box.style.height = Math.max(r.height, 2) + 'px';
        var name = el.tagName.toLowerCase() + (el.id ? '#' + el.id : '');
        if (typeof el.className === 'string' && el.className.trim()) name += '.' + el.className.trim().split(/\s+/).slice(0, 2).join('.');
        tag.textContent = plain ? String(el.innerText || '').replace(/\s+/g, ' ').trim().slice(0, 80) || 'No words here'
          : name + '  ' + Math.round(r.width) + ' × ' + Math.round(r.height);
        tag.style.top = r.top < 26 ? (Math.max(r.height, 2) + 2) + 'px' : plain ? '-24px' : '-22px';
      }
      function moved(e) {
        if (!e.isTrusted) return;
        var el = hit(e.clientX, e.clientY);
        if (el && el !== current && trail.indexOf(el) < 0) { trail = []; show(el); }
      }
      // A field being typed in keeps its keys: only Esc is the picker's.
      function typing(el) {
        while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
        return !!el && (el.isContentEditable || el.tagName === 'TEXTAREA' || el.tagName === 'SELECT' ||
          (el.tagName === 'INPUT' && !/^(button|submit|reset|checkbox|radio|range|color|file|image)$/i.test(el.type)));
      }
      function keyed(e) {
        if (!e.isTrusted) return;
        if (e.key === 'Escape') finish('cancelled');
        else if (typing(document.activeElement)) return;
        else if (e.key === 'ArrowUp' && current && current.parentElement && current.parentElement !== document.documentElement) {
          trail.push(current); show(current.parentElement);
        } else if (e.key === 'ArrowDown' && trail.length) show(trail.pop());
        else if (e.key === 'Enter' && current) finish('picked');
        else return;
        e.preventDefault(); e.stopImmediatePropagation();
      }
      // A click picks; it and the presses around it never reach the page.
      function clicked(e) {
        if (!e.isTrusted) return;
        e.preventDefault(); e.stopImmediatePropagation();
        // On the bar: Cancel, or nothing; the bar is never what is picked.
        var r = bar.getBoundingClientRect();
        if (e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom) {
          var c = cancel.getBoundingClientRect();
          if (e.type === 'click' && e.clientX >= c.left && e.clientX <= c.right && e.clientY >= c.top && e.clientY <= c.bottom) {
            finish('cancelled');
          }
          return;
        }
        if (e.type !== 'click') return;
        if (!trail.length) { var el = hit(e.clientX, e.clientY); if (el) current = el; }
        if (current) finish('picked');
      }
      var taken = ['mousedown', 'mouseup', 'pointerdown', 'pointerup', 'click', 'dblclick', 'auxclick', 'contextmenu'];
      function stop(state) {
        removeEventListener('mousemove', moved, true);
        removeEventListener('keydown', keyed, true);
        taken.forEach(function (type) { removeEventListener(type, clicked, true); });
        host.remove();
        window.__lunPicker = null;
        if (state) window.__lunPickerState = state;
      }
      function finish(state) {
        if (state === 'picked') { window.__lunPicked = current; window.__lunPickedAt = Date.now(); }
        // The click's own up and click are still to come: taken a moment longer.
        setTimeout(function () { stop(state); }, 250);
        removeEventListener('mousemove', moved, true);
        removeEventListener('keydown', keyed, true);
        box.style.display = 'none'; bar.style.display = 'none';
      }
      addEventListener('mousemove', moved, true);
      addEventListener('keydown', keyed, true);
      taken.forEach(function (type) { addEventListener(type, clicked, true); });
      // From the right-click menu: on what was right-clicked, ↑ for what holds it.
      var right = window.__lunPicked;
      if (fresh && right && right.isConnected && Date.now() - (window.__lunPickedAt || 0) < fresh) show(right);
      window.__lunPickerState = 'picking';
      window.__lunPicker = { stop: stop, says: words };
      return 'picking';
    })
    """#
}
