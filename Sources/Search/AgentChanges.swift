import Foundation

// What a step did to the page, told with its answer. An agent clicked, was
// told the address and the title, and had to read the page again to learn
// what the click had done: a whole turn of its own for one line. The page
// is noted just before (PageScripts.watch) and compared once it is quiet
// (AgentQuiet); a step that led to another page gets that page's outline.

extension PageScripts {
    /// How many of an agent's reads of a page have handles that still work.
    static let reads = 5

    /// What is on the page now that wasn't as the watching began, or is
    /// different, or is gone: `text`, its controls numbered as an outline's
    /// (`mark`) and kept as read `snap`; `gone` when the page is another
    /// one, `much` when most of it is.
    static func changes(key: String, snap: Int, mark: String, most: Int = 25) -> String {
        call(noting + #"""
        (function (key, snap, mark, most, reads) {
          var w = globalThis[key + 'Watch'], before = w && !w.arrived && w.before;
          if (!before) return JSON.stringify({ gone: true });
          var now = note(), printed = [];
          function ref(el) { printed.push(el); return '[\u0001' + mark + (printed.length - 1) + '\u0002] '; }
          var came = [], went = [], other = [];
          now.els.forEach(function (line, el) {
            var was = before.els.get(el);
            if (was === undefined) came.push([el, line]); else if (was !== line) other.push([el, line, was]);
          });
          before.els.forEach(function (line, el) { if (!now.els.has(el)) went.push(line); });
          // Drawn again just as it was is no change.
          came = came.filter(function (c) { var i = went.indexOf(c[1]); if (i >= 0) went.splice(i, 1); return i < 0; });
          function without(a, b) {
            var left = new Map();
            b.forEach(function (t) { left.set(t, (left.get(t) || 0) + 1); });
            return a.filter(function (t) { var n = left.get(t) || 0; if (n) left.set(t, n - 1); return !n; });
          }
          var said = came.concat(other).map(function (c) { return c[1]; }).join('\n');
          var gone = went.join('\n') + '\n' + other.map(function (c) { return c[2]; }).join('\n');
          var words = without(now.words, before.words).filter(function (t) { return said.indexOf(t.slice(0, 60)) < 0; });
          var lost = without(before.words, now.words).filter(function (t) { return gone.indexOf(t.slice(0, 60)) < 0; });
          var all = came.length + other.length + went.length + words.length + lost.length;
          if (all > 60) return JSON.stringify({ much: true });
          var lines = [], first = /^(dialog|alertdialog|alert) /;
          function over(c) { return first.test(c[1]) ? 0 : 1; }
          came.sort(function (a, b) { return over(a) - over(b); });
          came.forEach(function (c) { if (lines.length < most) lines.push((over(c) ? '+ ' : '! ') + ref(c[0]) + c[1]); });
          other.forEach(function (c) { if (lines.length < most) lines.push('~ ' + ref(c[0]) + c[1] + ' (was ' + c[2].slice(0, 80) + ')'); });
          words.forEach(function (t) { if (lines.length < most) lines.push('+ "' + short(t, 160) + '"'); });
          went.forEach(function (t) { if (lines.length < most) lines.push('- ' + t); });
          lost.forEach(function (t) { if (lines.length < most) lines.push('- "' + short(t, 80) + '"'); });
          if (all > lines.length) lines.push('… ' + (all - lines.length) + ' more changes: outline_page');
          if (printed.length) keep(key, snap, printed, reads);
          return JSON.stringify({ text: lines.join('\n'), elements: printed.length });
        })
        """#, [key, snap, mark, most, reads])
    }

    /// The page as `changes` compares it: each control and heading in a
    /// line, and its words by the line. A secret field's value is never in
    /// it (`secret`).
    static let noting = #"""
    function short(t, n) {
      if (t.length <= n) return t;
      t = t.slice(0, n - 1);
      return (/[\uD800-\uDBFF]$/.test(t) ? t.slice(0, -1) : t) + '…';
    }
    // The characters that bracket a control's number never come from the page.
    function plain(t) { return String(t == null ? '' : t).replace(/[\u0001\u0002]/g, '').replace(/\s+/g, ' ').trim(); }
    function lined(el, r) {
      var line = r + ' "' + short(plain(name(el)), 80) + '"';
      if (/^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName) && !/^(checkbox|radio|submit|button|reset|image)$/i.test(el.type || '')) {
        if (secret(el)) line += el.value ? ' (secret, filled)' : ' (secret, empty)';
        else if (el.value) line += ' =' + JSON.stringify(short(plain(el.value), 40));
      }
      if (el.checked || el.getAttribute('aria-checked') === 'true') line += ' checked';
      if (el.getAttribute('aria-selected') === 'true') line += ' selected';
      if (el.getAttribute('aria-pressed') === 'true') line += ' pressed';
      var open = el.getAttribute('aria-expanded');
      if (open === 'true' || open === 'false') line += open === 'true' ? ' expanded' : ' collapsed';
      if (el.disabled || el.getAttribute('aria-disabled') === 'true') line += ' disabled';
      if (el.getAttribute('aria-invalid') === 'true') line += ' invalid';
      return line;
    }
    function note() {
      var els = new Map(), found = candidates();
      for (var i = 0; i < found.length && els.size < 1500; i++) {
        var r = wanted(found[i]);
        if (r && visible(found[i])) els.set(found[i], lined(found[i], r));
      }
      var words = (document.body ? document.body.innerText : '').slice(0, 200000).split('\n').map(plain).filter(Boolean);
      return { els: els, words: words };
    }

    """#

    /// Whether a field is written in, chosen from or ticked: "text",
    /// "select", "check", or "none" for what fill_form can't fill.
    static func fieldKind(key: String, snap: Int, index: Int) -> String {
        call(#"""
        (function (key, snap, i) {
          var kept = keptRead(key, snap);
          if (!kept) return JSON.stringify({ error: 'stale_element', message: 'The page has changed since that read_page' });
          var el = kept.els[i];
          if (!el || !el.isConnected) return JSON.stringify({ error: 'detached', message: 'That element is no longer in the page' });
          var kind = el.tagName === 'SELECT' ? 'select' : /^(checkbox|radio|switch|menuitemcheckbox|menuitemradio)$/.test(role(el)) ? 'check' :
            editable(el) ? 'text' : 'none';
          return JSON.stringify({ kind: kind, name: name(el) });
        })
        """#, [key, snap, index])
    }
}
