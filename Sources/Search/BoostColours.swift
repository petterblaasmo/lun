import Foundation

// Boost's colour on a page: every colour the page gives, taken toward the
// one picked on the pad, as Zen browser does it (BoostTint.swift).
//
// Zen recolours as Gecko paints. WebKit can't, so the page's own colours
// are twinned, as Darken This Site twins them (DuskColours.swift, the same
// engine): each rule of the page's that sets a colour gets a twin after it
// that sets the same colour taken through Zen's maths, and what a sheet
// from another site colours is read off the elements it lands on. The
// maths itself is written once, as custom properties on the page's root;
// every twin only refers to them. So a drag on the pad changes those few
// properties and nothing else, and the browser works the page out again
// once a frame. A colour the page names outright (#fff, rgb(), a name), as
// most are, is worked out by the script instead, once for each such colour
// on the page, and the twins refer to it by a property of its own: the
// browser then only fills in a colour, rather than doing the maths for
// every element (108 ms a move on a page of 8,000 elements, 600 coloured
// rules; see the PR). The relative colour is for the rest: a var(), a
// currentColor, a color-mix().
//
// The page's own script never sees any of it: Lun's own world, sheets the
// document adopts rather than elements in it, and a few marks on elements
// a sheet from another site colours, all gone when the colour is.

enum BoostColours {
    /// The root's properties are --office-boost-…, the marks
    /// data-office-boost-….
    static let prefix = "office-boost"

    /// What a page is told: the colour on, and its maths; or off.
    static func config(_ tint: Tint?) -> [String: Any] {
        guard let tint else { return ["on": false] }
        return ["on": true, "properties": tint.properties, "accents": tint.accentNumbers]
    }

    /// For a page about to load, with a colour; nil without one.
    static func script(_ tint: Tint?) -> String? {
        guard tint != nil, let data = try? JSONSerialization.data(withJSONObject: config(tint)),
              let json = String(data: data, encoding: .utf8) else { return nil }
        return "(\(whole))(\(json));"
    }

    /// For the page up now (Tab.callInSearch), with `config` as an argument.
    static let live = "(\(whole))(config);"

    /// How it stands on the page, for the bench.
    static let state = "return window.__officeBoost ? window.__officeBoost.state() : null"

    private static let whole = page.replacingOccurrences(of: DuskColours.slot, with: DuskColours.engine)
        .replacingOccurrences(of: "/*ZEN*/", with: ZenTint.script)

    /// The page script, run as a function of its config. The main frame
    /// only: a frame inside keeps its own colours.
    static let page = #"""
    function (config) {
      if (window.__officeBoost) { window.__officeBoost.update(config); return; }
      if (!config.on || window.top !== window) return;
      var doc = document, P = '--office-boost-';
      var zen = (/*ZEN*/);
      // A colour as the pad takes it: its own channels through the root's
      // maths, its alpha kept.
      var relative = function (v) { return 'oklab(from ' + v + ' var(' + P + 'l) var(' + P + 'a) var(' + P + 'b) / alpha)'; };
      // A colour named outright: drawn into a pixel and read back, so any
      // colour the page can name is sRGB here, and worked out once.
      var pixel = doc.createElement('canvas');
      pixel.width = pixel.height = 1;
      var pen = pixel.getContext('2d', { willReadFrequently: true });
      var read = function (v) {
        pen.clearRect(0, 0, 1, 1);
        pen.fillStyle = 'rgba(0, 0, 0, 0)';
        pen.fillStyle = v;
        if (pen.fillStyle === 'rgba(0, 0, 0, 0)' && !/^(transparent|rgba?\(0,\s*0,\s*0,\s*0\))$/i.test(v)) return null;
        pen.fillRect(0, 0, 1, 1);
        var d = pen.getImageData(0, 0, 1, 1).data;
        return [d[0], d[1], d[2], Math.round(d[3] / 255 * 1000) / 1000];
      };
      // Known only where it is used: the relative colour's.
      var live = /var\(|currentcolor|color-mix|light-dark|-webkit-|^(inherit|initial|unset|revert|revert-layer)$/i;
      var named = new Map(), colours = [], fresh = false;
      var tint = function (v) {
        var key = v.trim();
        if (live.test(key)) return relative(v);
        var n = named.get(key);
        if (n === undefined) {
          var rgba = read(key);
          n = rgba ? colours.length : -1;
          named.set(key, n);
          if (rgba) { colours.push(rgba); fresh = true; Promise.resolve().then(write); }
        }
        // The colour itself until the root has it, never nothing.
        return n < 0 ? relative(v) : 'var(' + P + 'c' + n + ', ' + key + ')';
      };
      // The maths, and the ground a page leaves to the browser.
      var maths = new CSSStyleSheet(), canvas = new CSSStyleSheet();
      // What no rule of the page's names: its writing and links as the
      // browser colours them. At no weight, so any rule of the page's wins,
      // and its twin with it.
      var base = ':where(:root) { color: ' + tint('CanvasText') + '; }'
        + ':where(:any-link) { color: ' + tint('LinkText') + '; }';
      var look = {
        name: 'office-boost', tint: tint, made: 'oklab(', base: base,
        // Darken This Site's sheets come after ours and darken our twins in
        // turn; ours never twin theirs.
        after: function (s) { var m = window.__officeEngineSheets; return !!m && m.get(s) === 'office-dusk'; }
      };
      var engine = (/*COLOURS*/);
      var paint = engine(doc, [maths, canvas], look);
      // Before macOS 15 there are no relative colours: the site keeps its own.
      if (!paint) return;
      var shown = false, written = '', bare = null, spent = 0, writes = 0;

      var attach = function (on) {
        var list = doc.adoptedStyleSheets.filter(function (s) { return s !== maths && s !== canvas; });
        doc.adoptedStyleSheets = on ? [maths, canvas].concat(list) : list;
      };

      // The page left its ground to the browser (nothing on the root or the
      // body): the canvas is white, and no twin reaches it. Only then is the
      // root given one, so a body's own ground still reaches the canvas.
      var ground = function () {
        if (!paint || !doc.body) return;
        canvas.disabled = true;
        var clear = paint.aside(function () {
          var see = function (el) { var c = getComputedStyle(el).backgroundColor; return c === 'transparent' || /^rgba\(.*,\s*0\)$/.test(c); };
          return see(doc.documentElement) && see(doc.body);
        });
        canvas.disabled = false;
        if (clear === bare) return;
        bare = clear;
        canvas.replaceSync(clear ? ':where(html) { background-color: ' + tint('Canvas') + '; }' : '');
      };

      // The maths into the root: the only thing a drag changes. Timed with
      // the page's style worked out again, which the frame would do anyway,
      // for the bench (state).
      var times = [];
      var write = function () {
        if (!config.on) return;
        var filter = zen(config.accents), list = [config.properties];
        colours.forEach(function (c, n) { list.push(P + 'c' + n + ': ' + filter(c[0], c[1], c[2], c[3])); });
        fresh = false;
        var text = ':root { ' + list.join('; ') + ' }';
        if (text === written) return;
        var t = performance.now();
        written = text;
        maths.replaceSync(text);
        if (paint && paint.started()) void getComputedStyle(doc.documentElement).color;
        var took = performance.now() - t;
        spent += took;
        writes++;
        times.push(took);
        if (times.length > 400) times.shift();
      };

      // From the document's start: each sheet is twinned as it arrives, so
      // the page is seen in its own colours for as short a time as can be.
      var ready = function () { return !!doc.documentElement; };
      var start = function () {
        if (!paint || !config.on || paint.started() || !ready()) return;
        // Once the sheets are twinned, whatever one from another site
        // colours is read off the elements: a page up already when the
        // colour came is never told it has loaded.
        paint.start(function () { if (paint) paint.again(); ground(); tell(); });
      };
      // Darken This Site twins our twins: told when ours come or go.
      var tell = function () { if (window.__officeDusk && window.__officeDusk.again) window.__officeDusk.again(); };

      // Off takes everything of it off the page, marks and all; on again
      // is a fresh start.
      var apply = function () {
        var on = !!config.on;
        if (on) {
          if (!paint) { paint = engine(doc, [maths, canvas], look); bare = null; }
          write();
          attach(true);
          paint.show(true);
          start();
          ground();
        } else {
          if (paint) { paint.stop(); paint = null; }
          attach(false);
          canvas.replaceSync('');
          bare = null;
          written = '';
        }
        if (on !== shown) { shown = on; tell(); }
      };

      // A drag sends a colour a frame or more; the last one each frame is
      // the one written.
      var pending = null, frame = 0;
      var later = function (next) {
        pending = next;
        if (frame) return;
        if (doc.hidden) { frame = 0; config = pending; pending = null; apply(); return; }
        frame = requestAnimationFrame(function () {
          frame = 0;
          if (!pending) return;
          config = pending;
          pending = null;
          apply();
        });
      };

      window.__officeBoost = {
        update: function (next) {
          // Only the colour moved: as a drag's, once a frame.
          if (shown && next.on && config.on) return later(next);
          if (frame) { cancelAnimationFrame(frame); frame = 0; pending = null; }
          config = next;
          apply();
        },
        state: function () {
          var sorted = times.slice().sort(function (a, b) { return a - b; });
          var at = function (p) { return sorted.length ? Math.round(sorted[Math.min(sorted.length - 1, Math.floor(p * sorted.length))] * 10) / 10 : 0; };
          return { shown: shown, bare: bare, writes: writes, ms: Math.round(spent * 10) / 10,
                   writeMedian: at(0.5), writeP95: at(0.95), writeMax: at(1),
                   colours: paint ? paint.stats() : null };
        }
      };

      apply();
      if (doc.readyState === 'loading') doc.addEventListener('DOMContentLoaded', function () { start(); if (shown) ground(); }, { once: true });
      addEventListener('load', function () { if (shown) ground(); }, { once: true });
    }
    """#
}
