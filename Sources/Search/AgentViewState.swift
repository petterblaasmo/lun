import Foundation
import WebKit

/// A page served from this Mac or the local network, as a dev server is:
/// localhost, 127.0.0.1, [::1] and *.local. The address field badges it.
enum LabDevHost {
    static func matches(_ url: URL?) -> Bool {
        guard let url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              var host = url.host(percentEncoded: false)?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }
        if host.hasSuffix(".") { host.removeLast() }
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" { return true }
        if host.hasSuffix(".local"), host.count > ".local".count { return true }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts[0] == "127" && parts.allSatisfy { part in
            guard let number = Int(part), part.count <= 3 else { return false }
            return (0...255).contains(number)
        }
    }
}

extension PageScripts {
    /// Where you last clicked in a page: the element at that point, kept in
    /// Search's own world, where the page can't read or fake it. Taken as
    /// the click comes in, from the click itself, so an agent's own clicks
    /// are never yours.
    static func youClicked(x: Double, y: Double) -> String {
        call(#"""
        (function (x, y) {
          var el = document.elementFromPoint(x, y);
          while (el && el.shadowRoot) {
            var deeper = el.shadowRoot.elementFromPoint(x, y);
            if (!deeper || deeper === el) break;
            el = deeper;
          }
          var target = el && el.closest ? (el.closest(SEL) || el) : el;
          globalThis.__lunYou = target ? { role: role(target), name: name(target), at: Date.now() } : null;
          return JSON.stringify({ ok: true });
        })
        """#, [x, y])
    }

    /// view_state's page part: the viewport, the scroll, and you: your last
    /// click, what you have selected and what has the keys. A secret
    /// field's text is never given, nor what is selected in it.
    static func viewState() -> String {
        call(#"""
        (function () {
          var you = globalThis.__lunYou || null, click = null;
          if (you) click = { role: you.role, name: you.name, ago: Math.max(0, Math.round((Date.now() - you.at) / 1000)) };
          var el = document.activeElement, selection = null, focused = null;
          if (el && (el.tagName === 'INPUT' || el.tagName === 'TEXTAREA')) {
            if (!secret(el)) {
              try {
                var from = el.selectionStart, to = el.selectionEnd;
                if (from != null && to > from) selection = String(el.value).slice(from, to).slice(0, 500);
              } catch (e) {}
            }
          } else {
            var text = String(getSelection() || '').trim();
            if (text) selection = text.slice(0, 500);
          }
          if (el && el !== document.body && el !== document.documentElement) {
            focused = { role: role(el), name: name(el) };
            if (secret(el)) focused.secret = true;
          }
          var root = document.documentElement;
          return JSON.stringify({
            viewport: { width: innerWidth, height: innerHeight },
            scroll: { x: Math.round(scrollX), y: Math.round(scrollY), height: root ? root.scrollHeight : 0 },
            you: { last_click: click, selection: selection, focused: focused }
          });
        })
        """#, [])
    }
}
