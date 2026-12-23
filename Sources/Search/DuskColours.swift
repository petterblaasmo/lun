import Foundation

// Dark pages, in the site's own colours (see Dusk.swift for when and why).
//
// For every rule of the page's that sets a colour, a twin: the same
// selector, in the same order, with the colour taken to dark. The twins go
// in after the page's own sheets, so the cascade settles every element
// exactly as it did for the site, only in dark colours. Nothing is turned
// over, so a picture is never touched and a colour keeps its gamut.
//
// The browser does the arithmetic. A twin is written in relative colour
// syntax, `oklch(from <the site's colour> <new lightness> c h / alpha)`,
// which takes any colour the site names: hex, oklch, a P3 colour, a
// system colour, or a variable whose value is only known on the element.
// Lightness is moved along one of three curves, by the part a colour
// plays; hue and chroma are kept.
//
// WebKit has had relative colour syntax since Safari 18 (macOS 15); before
// that, the filter (Dusk.swift) does the darkening on its own.

enum DuskColours {
    /// Where the engine goes in the page script (Dusk.script).
    static let slot = "/*COLOURS*/"

    /// A function of the page script's, called once per page with the
    /// document and the page script's own sheets, which aren't the page's.
    /// Nil where the browser can't do relative colours.
    ///
    /// `look`, when given, is another use of the same twins: Boost's colour
    /// (BoostColours.swift). It names its own marks (`name`), takes every
    /// colour through one function of its own (`tint`) whose values compute
    /// to `made`, gives its own ground (`base`), and leaves alone the sheets
    /// `after` says are another's that come after it (Dusk's, which twins
    /// Boost's twins in turn: the site recoloured, then darkened). Without
    /// it, the twins are Dusk's own.
    ///
    /// `editors`: what is being typed into keeps its site's colours, and is
    /// turned over by the filter instead (Dusk.keepsEditors).
    static let engine = #"""
    function (doc, others, look, editors) {
      var isDusk = !look, name = look ? look.name : 'office-dusk';
      // Every sheet an engine makes, by its name, for any other one on the
      // page to tell from the page's own.
      var marked = window.__officeEngineSheets || (window.__officeEngineSheets = new WeakMap());
      var after = look && look.after ? look.after : function () { return false; };
      // Each curve gives way to the site's own lightness by as much as
      // --office-dusk-keep says: 1 on what is laid over a picture (see the
      // page script's frames), where dark writing on a light photo must
      // stay dark, and nothing everywhere else.
      var curve = function (to) {
        return function (v) { return 'oklch(from ' + v + ' calc(' + to + ' + (l - (' + to + ')) * var(--office-dusk-keep, 0)) c h / alpha)'; };
      };
      // Writing: dark goes light, light stays light. Black lands at 0.87.
      var fg = 'max(0.25 + l * 0.75, 0.87 - l * 0.5)';
      // A ground: light goes dark, dark stays dark. White lands at 0.2. A
      // strong colour keeps more of its lightness, so a brand's orange bar
      // stays orange rather than going brown; never lighter than it was.
      // An icon drawn through a mask is painted by its ground, and is
      // writing however it is made: --office-dusk-mask, set by the twin of
      // any rule that gives a mask, turns its ground into writing, whichever
      // rule the colour came from.
      var bg = 'min(l, min(l * 0.8, 0.6 - l * 0.4) + c * 1.2)';
      var BG = curve('(' + bg + ' + (' + fg + ' - ' + bg + ') * var(--office-dusk-mask, 0))');
      var FG = curve(fg);
      // A line: between the two, so a border still shows on its ground.
      var LINE = curve('min(l * 0.9, 0.75 - l * 0.45)');
      if (look) BG = FG = LINE = look.tint;
      // The mask's mark is the element's own: its children aren't icons.
      if (isDusk) try { CSS.registerProperty({ name: '--office-dusk-mask', syntax: '<number>', inherits: false, initialValue: '0' }); } catch (e) {}
      if (!CSS.supports('color', BG('red'))) return null;
      // Google Sheets reads back the computed colour of the text in its
      // cell editor, to keep as the cell's, and its parser knows hex, rgb()
      // and names but no oklch(): darkened, the next edit threw "An error
      // occurred" and the sheet took no more (#1219). So on Google's
      // editors every twin is two values, and which one shows is a space
      // toggle (an empty custom property, or one left invalid, which gives
      // its fallback): the dark one on the page, and inside an editor the
      // site's own, which computes to what the site wrote. Writing an
      // editor only inherits comes in by --office-dusk-ink, the site's own
      // colour beside each dark one. The editor is then turned over whole
      // by the filter, as the canvas under it is (see base), and no
      // computed colour in it changes.
      var EDIT = '[contenteditable]:not([contenteditable="false"])';
      editors = isDusk && editors === true;
      var editing = function (el) { return editors && !!(el.closest && el.closest(EDIT)); };
      if (editors) {
        var toggled = function (make) {
          return function (v) { return 'var(--office-dusk-edit, ' + v + ') var(--office-dusk-page, ' + make(v) + ')'; };
        };
        BG = toggled(BG);
        FG = toggled(FG);
        LINE = toggled(LINE);
      }

      var roles = {
        'color': FG, '-webkit-text-fill-color': FG, '-webkit-text-stroke-color': FG,
        'text-decoration-color': FG, 'caret-color': FG, 'fill': FG, 'stroke': FG,
        'background-color': BG,
        'border-top-color': LINE, 'border-right-color': LINE, 'border-bottom-color': LINE, 'border-left-color': LINE,
        'border-block-start-color': LINE, 'border-block-end-color': LINE,
        'border-inline-start-color': LINE, 'border-inline-end-color': LINE,
        'outline-color': LINE, 'column-rule-color': LINE
      };
      // A shorthand written with var() has longhands the CSSOM can't say
      // until the value is known: `border: 1px solid var(--line)` reads as
      // an empty border-top-color. The colour is found in the shorthand.
      var shorthands = {
        'background': ['background-color', BG], 'border': ['border-color', LINE], 'border-color': ['border-color', LINE],
        'border-top': ['border-top-color', LINE], 'border-right': ['border-right-color', LINE],
        'border-bottom': ['border-bottom-color', LINE], 'border-left': ['border-left-color', LINE],
        'border-block': ['border-block-color', LINE], 'border-inline': ['border-inline-color', LINE],
        'outline': ['outline-color', LINE], 'column-rule': ['column-rule-color', LINE],
        'text-decoration': ['text-decoration-color', FG]
      };
      // Values that aren't a colour of the rule's own to move.
      var leave = /^(inherit|initial|unset|revert|revert-layer|currentcolor|transparent|none|auto|context-fill|context-stroke)$/i;

      // A value cut outside any brackets, a function whole: into its words,
      // or a background into its layers.
      var split = function (v, cut) {
        var out = [], depth = 0, part = '';
        for (var i = 0; i < v.length; i++) {
          var ch = v[i];
          if (ch === '(') depth++;
          if (ch === ')') depth--;
          if (depth === 0 && cut(ch)) { out.push(part); part = ''; } else part += ch;
        }
        out.push(part);
        return out;
      };
      var words = function (v) { return split(v, function (ch) { return ch === ' ' || ch === '\t' || ch === '\n'; }).filter(Boolean); };
      var layers = function (v) { return split(v, function (ch) { return ch === ','; }); };
      var colourish = /^(var\(|#|rgba?\(|hsla?\(|hwb\(|lab\(|lch\(|oklab\(|oklch\(|color\(|light-dark\()/i;
      // Every colour in a gradient, as a ground. A var() that turns out to
      // be a length makes the twin invalid, and the site's gradient stays.
      var stops = /#[0-9a-f]{3,8}\b|(?:rgba?|hsla?|hwb|lab|lch|oklab|oklch|color)\([^()]*\)|var\([^()]*(?:\([^()]*\)[^()]*)*\)|\b(?:white|black)\b/gi;
      var called = function (layer) { return layer.slice(0, layer.indexOf('(')).trim().toLowerCase(); };
      var isGradient = function (layer) { return called(layer).slice(-'gradient'.length) === 'gradient'; };
      // A picture's address, made whole against its sheet: the twin's sheet
      // is the page's, where a relative one would be looked for instead.
      var whole = function (layer, base) {
        var address = layer.trim().slice(4, -1).trim(), quote = address[0];
        if ((quote === '"' || quote === "'") && address[address.length - 1] === quote) address = address.slice(1, -1);
        try { return 'url("' + new URL(address, base || doc.baseURI).href + '")'; } catch (e) { return null; }
      };
      // Each gradient taken dark, a picture's layer kept: a white veil over
      // a picture, its blend undone (see twin), would grey the whole box.
      // Null where a layer can't be carried over (image-set()).
      var gradient = function (v, base) {
        var out = layers(v).map(function (layer) {
          if (isGradient(layer)) return layer.replace(stops, function (c) { return BG(c); });
          if (called(layer) === 'url') return whole(layer, base);
          return layer.trim() === 'none' ? layer : null;
        });
        return out.indexOf(null) < 0 ? out.join(',') : null;
      };
      var inShorthand = function (v) {
        var found = null;
        words(v).forEach(function (w) { if (colourish.test(w)) found = w; });
        return found;
      };

      // One rule's colours, twinned. `always`: important whatever the
      // original was, for a style attribute, which beats any sheet. `base`:
      // the address of the sheet it was written in.
      var twin = function (style, always, base) {
        var out = '', pending = false;
        var mask = (style.getPropertyValue('-webkit-mask-image') || style.getPropertyValue('mask-image') || '').trim();
        if (isDusk && mask && !/^none$/i.test(mask)) out += '--office-dusk-mask:1;';
        for (var i = 0; i < style.length; i++) {
          var p = style[i], make = roles[p];
          var v;
          if (p === 'background-image') {
            v = style.getPropertyValue(p).trim();
            var dark = v.indexOf('gradient(') >= 0 && gradient(v, base);
            if (dark) out += p + ':' + dark + (always || style.getPropertyPriority(p) ? ' !important;' : ';');
            continue;
          }
          if (p === 'mix-blend-mode' || p === 'background-blend-mode') {
            // Multiply and its kin darken by what is under them: meant to
            // lose a photo's white on a light tile, onto a dark one they
            // take the picture and everything on it down to black.
            if (isDusk && /^(multiply|darken|color-burn)$/i.test(style.getPropertyValue(p).trim()))
              out += p + ':normal' + (always || style.getPropertyPriority(p) ? ' !important;' : ';');
            continue;
          }
          if (!make) continue;
          v = style.getPropertyValue(p).trim();
          if (!v) { pending = true; continue; }
          if (leave.test(v) || v.indexOf('url(') >= 0 || v.indexOf('gradient(') >= 0) continue;
          out += p + ':' + make(v) + (always || style.getPropertyPriority(p) ? ' !important;' : ';');
          if (editors && p === 'color') out += '--office-dusk-ink:' + v + (always || style.getPropertyPriority(p) ? ' !important;' : ';');
        }
        if (pending) {
          for (var s in shorthands) {
            var whole = style.getPropertyValue(s);
            if (!whole || whole.indexOf('var(') < 0) continue;
            var c = inShorthand(whole);
            if (c) out += shorthands[s][0] + ':' + shorthands[s][1](c) + (always || style.getPropertyPriority(s) ? ' !important;' : ';');
          }
        }
        return out;
      };

      // A list of rules, twinned, with every group they sit in kept around
      // them: a twin must match only where its original does, and in a
      // cascade layer it must lose and win where its original would.
      var rules = function (list, base) {
        var out = '';
        for (var i = 0; i < list.length; i++) {
          var r = list[i], inner;
          if (r instanceof CSSStyleRule) {
            var own = twin(r.style, false, base);
            inner = r.cssRules && r.cssRules.length ? rules(r.cssRules, base) : '';
            if (own || inner) out += r.selectorText + '{' + own + inner + '}';
          } else if (r instanceof CSSImportRule) {
            // Made whole against its sheet: the base for the addresses in it.
            var address = null, from = null;
            try { address = new URL(r.href, base || doc.baseURI).href; } catch (e) {}
            try { from = r.styleSheet && r.styleSheet.cssRules; } catch (e) {}
            if (from) {
              inner = rules(from, address);
              var media = r.media && r.media.mediaText;
              if (inner) out += media && media !== 'all' ? '@media ' + media + '{' + inner + '}' : inner;
            } else {
              unreadable = true;
            }
          } else if (r instanceof CSSMediaRule) {
            inner = rules(r.cssRules, base);
            if (inner) out += '@media ' + r.media.mediaText + '{' + inner + '}';
          } else if (r instanceof CSSSupportsRule) {
            inner = rules(r.cssRules, base);
            if (inner) out += '@supports ' + r.conditionText + '{' + inner + '}';
          } else if (window.CSSLayerBlockRule && r instanceof CSSLayerBlockRule) {
            inner = rules(r.cssRules, base);
            if (inner) out += '@layer ' + r.name + '{' + inner + '}';
          } else if (r.cssRules && r.cssRules.length && !(r instanceof CSSKeyframesRule)) {
            // @container, @scope and whatever comes next: the rule's own
            // opening, as the browser writes it.
            inner = rules(r.cssRules, base);
            var text = r.cssText;
            if (inner) out += text.slice(0, text.indexOf('{')) + '{' + inner + '}';
          }
        }
        return out;
      };

      // Each of the page's sheets has a twin sheet of its own, kept in the
      // same order after all of them, so one that changes is twinned again
      // alone. A sheet from another site can't be read from here, and it
      // isn't asked for again: that would be a request the page never
      // made. What such a sheet colours is read off the elements it lands on
      // instead (see paint).
      var twins = new Map();
      // A page whose styles never settle would cost a twin for every sheet it
      // ever shows, and the whole of one again for every rule it adds. So a
      // page has a budget: how many twins it may hold at once, how much twin
      // text it may hold at once, and how much twin text it may cost in all,
      // which is what churn adds up to while the first two stay small. Past
      // any of them the colours give up on the page for good (see giveUp) and
      // it is left to the filter, as on a Mac that can't do colours. Real
      // pages are well inside: Bulma's 763 KB of CSS twins to 670 thousand
      // characters, Primer's 1.3 MB to 266 thousand.
      var LIMIT = { sheets: 2000, held: 8e6, made: 48e6 };
      var made = 0, over = false;
      var held = function () {
        var n = 0;
        twins.forEach(function (t) { if (t.text) n += t.text.length; });
        return n;
      };
      var ground = new CSSStyleSheet(), marks = new CSSStyleSheet();
      ground.disabled = marks.disabled = true;
      // While our sheets come and go under the page (to measure it, or to
      // show it darkened), a site's transitions would animate every colour
      // they change: a field fading to white and back each time the page
      // is measured. Held still for that moment, and let go once the page's
      // style has settled where it was.
      var still = new CSSStyleSheet();
      still.replaceSync('*, *::before, *::after { transition: none !important; }');
      still.disabled = true;
      var settle = function () { void doc.documentElement.offsetWidth; };
      var quietly = function (change) {
        still.disabled = false;
        settle();
        change();
        settle();
        still.disabled = true;
      };
      var started = false, showing = false, readyAt = 0, spent = 0, onReady = null, unreadable = false;
      // Where the time goes, for the bench: twinning sheets, painting what
      // they can't reach, and marking what the markup colours.
      var took = { twins: 0, paint: 0, paints: 0, markups: 0, refreshes: 0, paintRead: 0, paintWrite: 0, painted: 0 };

      var mine = new Set([ground, marks, still].concat(others));
      mine.forEach(function (s) { marked.set(s, name); });
      // The document, and every open shadow root in it. A shadow root's
      // sheets style only what is inside it, and the document's twins don't
      // reach in there either: each root gets twins of its own, beside its
      // own sheets, and our ground, marks and stillness too.
      var roots = [doc], rooted = new WeakSet();
      // WebKit lists a root's adopted sheets in its styleSheets too (Safari
      // 26), ours among them: they are left out of both, or every twin was
      // twinned again on the next look, each time longer, until the page ran
      // out of budget and every site was left to the filter.
      // Another engine's sheet that is set aside (Boost's, while it isn't
      // shown) has nothing to twin either.
      var source = function (s) { return !mine.has(s) && !after(s) && !(s.disabled && marked.has(s)); };
      var sources = function (root) {
        var list = [];
        [].forEach.call(root.styleSheets, function (s) { if (source(s)) list.push(s); });
        root.adoptedStyleSheets.forEach(function (s) { if (source(s) && list.indexOf(s) < 0) list.push(s); });
        return list;
      };

      var twinOf = function (s) {
        if (over) return;
        var t = twins.get(s);
        if (!t) {
          if (twins.size >= LIMIT.sheets) { over = true; return; }
          t = { sheet: new CSSStyleSheet(), count: -1, text: null };
          t.sheet.disabled = !showing;
          twins.set(s, t);
          mine.add(t.sheet);
          marked.set(t.sheet, name);
        }
        var list = null;
        try { list = s.cssRules; } catch (e) {}
        if (!list) { unreadable = true; return t; }
        if (list.length === t.count) return t;
        t.count = list.length;
        var start = performance.now();
        var text = rules(list, s.href);
        spent += performance.now() - start;
        took.twins += performance.now() - start;
        var media = s.media && s.media.mediaText;
        if (text && media && media !== 'all') text = '@media ' + media + '{' + text + '}';
        if (text !== t.text) {
          // Before it is parsed, which is where the memory goes.
          var now = held() - (t.text ? t.text.length : 0) + text.length;
          if (now > LIMIT.held || made + text.length > LIMIT.made) { over = true; return; }
          made += text.length;
          t.text = text;
          t.sheet.replaceSync(text);
        }
        return t;
      };

      // Colours a page gives in its markup rather than a sheet: bgcolor,
      // <font color>, <body text>, and an SVG's fill and stroke. Each value
      // is matched by the attribute holding it, at no specificity at all, so
      // any rule of the page's (and its twin) still wins over it, as the
      // attribute itself always lost to them.
      var PAINT = 'data-' + name + '-paint';
      var sides = [['backgroundColor', 'background-color', BG, null, 'bg'], ['color', 'color', FG, null, 'fg'],
                   ['borderTopColor', 'border-top-color', LINE, 'borderTopWidth', 'bt'],
                   ['borderRightColor', 'border-right-color', LINE, 'borderRightWidth', 'br'],
                   ['borderBottomColor', 'border-bottom-color', LINE, 'borderBottomWidth', 'bb'],
                   ['borderLeftColor', 'border-left-color', LINE, 'borderLeftWidth', 'bl'],
                   ['fill', 'fill', FG, null, 'fill'], ['stroke', 'stroke', FG, null, 'stroke']];
      // fill and stroke are an SVG's: an HTML element reports the black
      // they start as, which is no colour of its own.
      var htmlSides = sides.filter(function (side) { return side[0] !== 'fill' && side[0] !== 'stroke'; });
      var inherited = { color: true, fill: true, stroke: true };
      // A ::before or ::after has colours of its own too, and an unread
      // sheet's are read off it as an element's are: a header's white
      // ground is often one's. It can't hold a property, but takes its
      // element's, so its dark colour goes on the element under its own
      // name (beforebg), and a rule for the pseudo-element puts it to use.
      // Each side of it, with which of the two it is at the end.
      var pseudoSides = [];
      ['before', 'after'].forEach(function (p) {
        htmlSides.forEach(function (side) { pseudoSides.push(side.slice(0, 4).concat([p + side[4], p])); });
      });
      // A frame keeps the scheme it had: one whose document's scheme isn't
      // its frame's is given an opaque canvas, and a light frame inside a
      // page turned dark was a white box (Google's sign-in prompt).
      var base = (look ? look.base : ':root { color-scheme: dark !important; } :where(iframe) { color-scheme: normal; }'
        + '[data-office-dusk-over] { --office-dusk-keep: 1; }'
        + 'img[data-office-dusk-icon] { filter: invert(1) hue-rotate(180deg) !important; }'
        // As the filter turns a page: white lands near the colours' own
        // dark ground, and black writing short of pure white.
        + 'canvas[data-office-dusk-paper] { filter: invert(1) hue-rotate(180deg) contrast(.85) !important; }')
        // An editor in its site's colours (see editors), turned over as the
        // filter turns a page, once for the outermost, its pictures turned
        // back.
        + (editors ? ':root { --office-dusk-edit: ; }'
          + EDIT + ' { --office-dusk-edit: initial; --office-dusk-page: ; }'
          + ':where(' + EDIT + ') { color: var(--office-dusk-ink); }'
          + EDIT + ':not(' + EDIT + ' *) { filter: invert(1) hue-rotate(180deg) contrast(.85) !important; }'
          + ':is(' + EDIT + ') :is(img, video, picture, canvas):not(:is(img, video, picture, canvas) *) { filter: contrast(1.1765) hue-rotate(180deg) invert(1) !important; }' : '')
        // What paint finds, one rule a part, written once: the colour itself
        // sits on the element (see paint). Two ids nobody has, so a rule of
        // the unread sheet's with !important and a longer selector can't win.
        + sides.concat(pseudoSides).map(function (side) {
          return '[' + PAINT + '~="' + side[4] + '"]:not(#' + name + '):not(#' + name + ')' + (side[5] ? '::' + side[5] : '')
            + '{' + side[1] + ':var(--' + name + '-' + side[4] + ') !important}';
        }).join('');
      // What the ground says as of the last time it was written whole, and
      // nothing once a rule has been put in after (see marker).
      var given = {}, grounded = null;
      var legacy = [['bgcolor', 'background-color', BG], ['text', 'color', FG], ['color', 'color', FG],
                    ['fill', 'fill', FG], ['stroke', 'stroke', FG]];
      var legacyFind = '[bgcolor], body[text], font[color], svg[fill], svg [fill], svg [stroke]';
      var hex = /^[0-9a-f]{3}([0-9a-f]{3})?$/i;
      var noteLegacy = function (el) {
        legacy.forEach(function (l) {
          var v = el.getAttribute(l[0]);
          if (!v || l[0] === 'text' && el.tagName !== 'BODY' || l[0] === 'color' && el.tagName !== 'FONT') return;
          v = v.trim();
          var key = l[0] + '=' + v;
          if (given[key] || leave.test(v) || v.indexOf('url(') >= 0) return;
          var colour = hex.test(v) ? '#' + v : v;
          var match = '[' + l[0] + '="' + v.replace(/["\\]/g, '\\$&') + '"]';
          given[key] = { match: match, rule: ':where(' + match + '){' + l[1] + ':' + l[2](colour) + '}' };
          try { ground.insertRule(given[key].rule, ground.cssRules.length); } catch (e) {}
          grounded = null;
        });
      };

      // Colours set on one element rather than by a rule: the element is
      // marked with the twin's number, and the twin is a rule for that
      // mark. Elements with the same colours share one.
      var marker = function (attr, sheet) {
        // `written`: what the sheet says as of the last prune, nothing once a
        // rule has been put in after it.
        var numbered = {}, count = 0, written = '';
        var put = function (el, decls) {
          if (!decls) { if (el.hasAttribute(attr)) el.removeAttribute(attr); return; }
          var n = numbered[decls];
          if (!n) {
            n = numbered[decls] = String(++count);
            sheet.insertRule('[' + attr + '="' + n + '"]{' + decls + '}', sheet.cssRules.length);
            written = null;
          }
          if (el.getAttribute(attr) !== n) el.setAttribute(attr, n);
        };
        // Only the numbers some element still carries, in any root. A sheet
        // is rewritten only when it says something else: even with what it
        // already says, that has the page's whole style worked out again.
        var prune = function () {
          var text = '';
          Object.keys(numbered).forEach(function (decls) {
            var sel = '[' + attr + '="' + numbered[decls] + '"]';
            if (anywhere(sel)) text += sel + '{' + decls + '}';
            else delete numbered[decls];
          });
          if (text !== written) { written = text; sheet.replaceSync(text); }
        };
        return { put: put, prune: prune, count: function () { return Object.keys(numbered).length; } };
      };
      var anywhere = function (sel) { return roots.some(function (r) { return !!r.querySelector(sel); }); };

      // A style attribute's colours.
      var STYLED = 'data-' + name + '-style';
      var styled = marker(STYLED, marks);
      // Looked at again only when its style attribute says something else,
      // and read only when it names a colour: a page that animates its
      // elements' transforms through the attribute changes it every frame.
      var colourful = /color|background|border|outline|fill|stroke|blend|mask/i, lastStyle = new WeakMap();
      var markStyle = function (el) {
        var text = el.getAttribute('style') || '';
        if (lastStyle.get(el) === text) return;
        lastStyle.set(el, text);
        styled.put(el, colourful.test(text) && el.style && el.style.length && !editing(el) ? twin(el.style, true) : '');
      };

      // What a sheet that can't be read colours, read off the elements it
      // lands on: each one's computed ground, writing and lines that no twin
      // has taken (a twin's colour computes to oklch), taken to dark. Read
      // for every element first and written after, so the page's style is
      // worked out once. Only on a page with such a sheet. Writing an element
      // only inherits isn't its own, and is left to its parent's.
      //
      // The dark colour goes on the element itself, as a custom property,
      // and one of the rules above (a rule a part, written once) puts it to
      // use. A rule per colour would change our sheet with every colour
      // found, and a changed sheet has the whole page's style worked out
      // again: 180 ms a time on a news front page.
      var untwinned = function (v) {
        return v && v.indexOf(look ? look.made : 'oklch(') !== 0 && v !== 'transparent' && v !== 'none' && !/^rgba\(.*,\s*0\)$/.test(v) && !/^url\(/.test(v);
      };
      // `alone`: each of `tops` by itself, with nothing under it (see
      // classes).
      var paint = function (tops, alone) {
        if (!unreadable) return;
        back();
        roots.forEach(watchClasses);
        var t = performance.now(), writing = 0;
        var all = [];
        tops.forEach(function (top) {
          if (!top || top.nodeType !== 1 && top.nodeType !== 11) return;
          if (alone) {
            if (top.nodeType === 1) all.push(top);
            return;
          }
          // Inside another of the batch, it is read with that one.
          if (tops.some(function (other) { return other !== top && other.contains && other.contains(top); })) return;
          // The root too: a site colours it as often as the body.
          if (top === doc.body) all.push(doc.documentElement);
          if (top.nodeType === 1) all.push(top);
          all.push.apply(all, top.querySelectorAll('*'));
        });
        // A colour the same as the parent's may be inherited, or a rule's of
        // its own, as a link coloured like the writing around it. It's read
        // again once the parent is written, and taken if it hasn't followed.
        // A pseudo-element's is held against its element's the same way.
        var read = function (el, list, found, unsure) {
          var mine = getComputedStyle(el), parent = el.parentElement && getComputedStyle(el.parentElement);
          var parts = [], later = [], pseudo = {};
          // Read by itself, as its class changed: a colour the page fades
          // in is taken as where it is going (see heading).
          var goes = alone ? heading(el) : {};
          list.forEach(function (side) {
            var its = mine, from = parent;
            if (side[5]) {
              // Only one the page has made: without content there is none.
              its = pseudo[side[5]] || (pseudo[side[5]] = getComputedStyle(el, '::' + side[5]));
              if (its.content === 'none' || its.content === 'normal') return;
              from = mine;
            }
            if (side[3] && parseFloat(its[side[3]]) === 0) return;
            var v = !side[5] && goes[side[0]] || its[side[0]];
            if (!untwinned(v)) return;
            if (inherited[side[0]] && from && from[side[0]] === v) later.push(side);
            else parts.push([side[4], side[2](v)]);
          });
          if (parts.length) found.push([el, parts]);
          if (later.length) unsure.push([el, later]);
        };
        var write = function (found) {
          var w = performance.now();
          found.forEach(function (f) {
            var keys = (f[0].getAttribute(PAINT) || '').split(' ').filter(Boolean);
            f[1].forEach(function (part) {
              f[0].style.setProperty('--' + name + '-' + part[0], part[1]);
              if (keys.indexOf(part[0]) < 0) keys.push(part[0]);
            });
            f[0].setAttribute(PAINT, keys.join(' '));
          });
          writing += performance.now() - w;
        };
        var todo = [], painted = 0;
        all.forEach(function (el) {
          if (!skip[el.tagName] && !el.hasAttribute(STYLED) && !editing(el)) todo.push([el, el instanceof SVGElement ? sides : htmlAndPseudoSides]);
        });
        for (var round = 0; todo.length && round < 8; round++) {
          var found = [], unsure = [];
          todo.forEach(function (item) { read(item[0], item[1], found, unsure); });
          // Nothing changed: what was unsure is inherited after all.
          if (!found.length) break;
          write(found);
          painted += found.length;
          todo = unsure;
        }
        took.paintRead += performance.now() - t - writing;
        took.paintWrite += writing;
        took.painted += painted;
        spent += performance.now() - t;
        took.paint += performance.now() - t;
        took.paints++;
      };
      var htmlAndPseudoSides = htmlSides.concat(pseudoSides);
      // Where an element's colours are going, by property, while a
      // transition of the page's carries them there. A class that turns a
      // header white often fades it in: read as the fade starts, its ground
      // is still what it was, and it went white a moment later and stayed.
      var heading = function (el) {
        var to = {};
        if (!el.getAnimations) return to;
        el.getAnimations().forEach(function (a) {
          if (!a.transitionProperty || !a.effect || !a.effect.getKeyframes) return;
          var frames = a.effect.getKeyframes(), last = frames[frames.length - 1];
          if (last) Object.keys(last).forEach(function (key) { to[key] = last[key]; });
        });
        return to;
      };
      var skip = { SCRIPT: 1, STYLE: 1, NOSCRIPT: 1, TEMPLATE: 1, HEAD: 1, LINK: 1, META: 1, TITLE: 1, BR: 1 };

      // A logo or an icon drawn dark on nothing: invisible on a dark ground.
      // Small pictures are looked at, drawn into a few pixels: mostly clear,
      // and what isn't clear dark, it is turned over. Only what the page can
      // read already: a picture from another site can't be drawn and read,
      // and isn't asked for again. Kept by address, so each is looked at
      // once.
      var ICON = 'data-office-dusk-icon', verdicts = {}, lens = doc.createElement('canvas').getContext('2d', { willReadFrequently: true });
      var judge = function (source, w, h) {
        var cw = Math.max(1, Math.min(48, Math.round(w))), ch = Math.max(1, Math.min(48, Math.round(h)));
        lens.canvas.width = cw; lens.canvas.height = ch;
        lens.clearRect(0, 0, cw, ch);
        lens.drawImage(source, 0, 0, cw, ch);
        var d = lens.getImageData(0, 0, cw, ch).data, clear = 0, seen = 0, dark = 0;
        for (var i = 0; i < d.length; i += 4) {
          if (d[i + 3] < 26) { clear++; continue; }
          seen++;
          if (0.2126 * d[i] + 0.7152 * d[i + 1] + 0.0722 * d[i + 2] < 90) dark++;
        }
        return clear >= (clear + seen) * 0.3 && seen > 0 && dark >= seen * 0.6;
      };
      // Logos and icons come as SVG, PNG or GIF; a photo as JPEG, WebP or
      // AVIF, and decoding one to look at it is most of what this costs on
      // a page of thumbnails.
      var drawn = /(\.(svg|png|gif)([?#]|$))|^data:image\/(svg|png|gif)/i;
      var lookAt = function (img) {
        if (!isDusk || img.hasAttribute(ICON) || editing(img)) return;
        var src = img.currentSrc || img.src;
        if (!src || !drawn.test(src)) return;
        if (!img.complete || !img.naturalWidth) return;
        var w = img.width, h = img.height;
        if (w * h > 400 * 200 || w < 8 || h < 8) return;
        if (!(src in verdicts)) {
          try { verdicts[src] = judge(img, w, h); } catch (e) { verdicts[src] = false; }
        }
        if (verdicts[src] && !img.closest('[data-office-dusk-over]')) img.setAttribute(ICON, '');
      };

      // A document drawn on a canvas, as Google Docs and Sheets draw theirs:
      // no colour of ours reaches what is drawn there, so the page went
      // dark and the document stayed white (#498). A canvas that is mostly
      // paper (opaque and light) or ink (dark on nothing) is turned over,
      // as a dark icon is. A photo, a chart in colour, or a canvas already
      // dark is left as the site drew it. Apps draw their canvases after
      // they are added and add more as they scroll, long after the page
      // stops being watched, so while it is darkened its canvases are
      // looked over a few times a second, each until it has a verdict. A
      // blank one is asked again, since nothing on it says what it will be,
      // but not for ever: a WebGL map reads blank every time, and reading
      // it costs the page.
      var PAPER = 'data-office-dusk-paper', canvases = doc.getElementsByTagName('canvas'), asked = new WeakMap(), sweeper = 0;
      var paper = function (c) {
        var w = c.offsetWidth, h = c.offsetHeight;
        // Not shown (yet): nothing to say, and nothing counted against it.
        if (w < 32 || h < 32 || !c.width || !c.height) return undefined;
        var cw = Math.min(64, Math.round(w)), ch = Math.min(64, Math.round(h));
        lens.canvas.width = cw; lens.canvas.height = ch;
        lens.clearRect(0, 0, cw, ch);
        lens.drawImage(c, 0, 0, cw, ch);
        var d = lens.getImageData(0, 0, cw, ch).data, seen = 0, lit = 0, dark = 0;
        for (var i = 0; i < d.length; i += 4) {
          if (d[i + 3] < 8) continue;
          seen++;
          var y = 0.2126 * d[i] + 0.7152 * d[i + 1] + 0.0722 * d[i + 2];
          if (y > 200) lit++;
          else if (y < 90) dark++;
        }
        if (!seen) return null;
        return seen * 2 >= cw * ch ? lit >= seen * 0.7 : dark >= seen * 0.6;
      };
      var sweep = function () {
        if (!showing) { clearInterval(sweeper); sweeper = 0; return; }
        if (doc.hidden) return;
        for (var i = 0; i < canvases.length; i++) {
          var c = canvases[i], n = asked.get(c) || 0;
          if (n >= 8 || c.hasAttribute(PAPER) || editing(c)) continue;
          var verdict;
          // Another site's picture drawn on it, and it can't be read.
          try { verdict = paper(c); } catch (e) { verdict = false; n = 8; }
          if (verdict && !c.closest('[data-office-dusk-over]')) c.setAttribute(PAPER, '');
          else if (verdict !== undefined) asked.set(c, n + (verdict === null ? 0.25 : 1));
        }
      };

      var markups = function (top) {
        if (over || !top || top.nodeType !== 1 && top.nodeType !== 11) return;
        var t = performance.now();
        if (top.nodeType === 1) {
          if (top.tagName === 'IMG') lookAt(top);
          if (top.hasAttribute('style')) markStyle(top);
          if (top.matches(legacyFind)) noteLegacy(top);
        }
        top.querySelectorAll('img').forEach(lookAt);
        top.querySelectorAll('[style]').forEach(markStyle);
        top.querySelectorAll(legacyFind).forEach(noteLegacy);
        took.markups += performance.now() - t;
      };

      // The page's scheme dark: its default colours, its form controls and
      // its scrollbars, which no rule of its own ever names.
      ground.replaceSync(base);
      grounded = base;

      // Ours after all of the page's, in the page's order: the ground first,
      // then each sheet's twin, then the elements' own.
      var place = function (root) {
        var theirs = root.adoptedStyleSheets.filter(function (s) { return !mine.has(s) || others.indexOf(s) >= 0; });
        var ordered = [ground];
        sources(root).forEach(function (s) { var t = twins.get(s); if (t) ordered.push(t.sheet); });
        ordered.push(marks, still);
        // Another's that come after ours stay after them.
        var later = theirs.filter(after);
        theirs = theirs.filter(function (s) { return !after(s); });
        var now = root.adoptedStyleSheets, want = theirs.concat(ordered, later);
        if (now.length !== want.length || want.some(function (s, i) { return now[i] !== s; })) root.adoptedStyleSheets = want;
      };

      // A shadow root is made without a mutation to say so: looked for in
      // what is added, and swept for while the page is watched.
      var shadows = function (top) {
        if (!top || !top.querySelectorAll) return;
        if (top.shadowRoot && !rooted.has(top.shadowRoot)) adopt(top.shadowRoot);
        var all = top.querySelectorAll('*');
        for (var i = 0; i < all.length; i++) {
          var sr = all[i].shadowRoot;
          if (sr && !rooted.has(sr)) adopt(sr);
        }
      };
      var adopt = function (sr) {
        rooted.add(sr);
        roots.push(sr);
        if (awake) watch(sr);
        markups(sr);
        shadows(sr);
      };

      // The twin of a sheet the page has taken out or replaced goes with it,
      // as it is noticed rather than when the page has gone quiet: a page
      // that swaps its sheets all the time never does, and each twin held the
      // sheet it was made from as well. `present`: every sheet there is now.
      // The twins leave `twins` at once, so they count for nothing against
      // the budget, but stay ours until the roots have been placed (which
      // takes them out of the roots) and `release` has let them go: a sheet
      // that isn't ours is taken for the page's, and kept.
      var forget = function (present) {
        var gone = [];
        twins.forEach(function (t, s) { if (!present.has(s)) { twins.delete(s); gone.push(t.sheet); } });
        return gone;
      };
      var release = function (gone) { gone.forEach(function (s) { mine.delete(s); }); };
      var current = function () {
        var present = new Set();
        roots.forEach(function (r) { sources(r).forEach(function (s) { present.add(s); }); });
        return present;
      };

      var refresh = function () {
        if (!started || over) return;
        listen();
        took.refreshes++;
        var t = performance.now();
        // A root whose host has left the page goes with it.
        roots = roots.filter(function (r) { return r === doc || r.host.isConnected; });
        var gone = forget(current());
        roots.forEach(function (root) {
          if (over) return;
          sources(root).forEach(twinOf);
          if (!over) place(root);
        });
        if (over) return giveUp(gone);
        release(gone);
        spent += performance.now() - t;
        if (!readyAt) {
          readyAt = performance.now();
          if (onReady) onReady();
        }
      };

      // What no longer has anything to colour goes, so our sheets shrink
      // with the page as well as grow with it: the twin of a sheet the page
      // took out, the marks no element carries, and the attribute colours
      // no element has.
      var prune = function () {
        var gone = forget(current());
        roots.forEach(place);
        release(gone);
        styled.prune();
        var text = base;
        Object.keys(given).forEach(function (key) {
          if (anywhere(given[key].match)) text += given[key].rule;
          else delete given[key];
        });
        if (text !== grounded) { grounded = text; ground.replaceSync(text); }
      };

      // Watched for a while, not for the page's life: from the start until
      // ten seconds after the page has loaded, and ten seconds again when it
      // moves to another address of its own (again). Rules a script adds
      // without touching the markup are looked for once a second in that
      // time. What stays for the page's life is small: the <head>, for a
      // new sheet, and a sheet's load.
      var observers = [], ticker = 0, until = 0, awake = false, SPELL = 10000;
      var wake = function () {
        if (over) return;
        until = performance.now() + SPELL;
        if (awake) return;
        awake = true;
        roots.forEach(watch);
        ticker = setInterval(function () {
          if (performance.now() > until) return rest();
          if (!showing) return;
          roots.slice().forEach(shadows);
          refresh();
        }, 1000);
      };
      var unwatch = function () {
        awake = false;
        clearInterval(ticker);
        observers.forEach(function (o) { o.disconnect(); });
        observers = [];
      };
      var rest = function () {
        unwatch();
        prune();
      };

      // The page's styles never settle (see LIMIT): everything of ours goes
      // from it, and nothing is watched or made for it again. The page script
      // is told, and puts the filter where the colours were in the same go.
      var giveUp = function (gone) {
        unwatch();
        classes.disconnect();
        if (head) head.disconnect();
        quietly(function () { own().forEach(function (s) { s.disabled = true; }); });
        showing = false;
        twins.forEach(function (t) { gone.push(t.sheet); });
        twins.clear();
        // Not even the disabled sheets stay in the page's roots.
        roots.forEach(function (root) {
          root.adoptedStyleSheets = root.adoptedStyleSheets.filter(function (s) { return !mine.has(s) || others.indexOf(s) >= 0; });
        });
        release(gone);
        marks.replaceSync('');
        ground.replaceSync('');
        grounded = '';
        if (onReady) onReady();
      };

      var changed = function (records) {
        var sheets = false;
        records.forEach(function (r) {
          if (r.type === 'attributes') {
            if (r.attributeName === 'style') markStyle(r.target);
            else noteLegacy(r.target);
            return;
          }
          var node = r.target;
          if (node.nodeName === 'STYLE' || node.parentNode && node.parentNode.nodeName === 'STYLE') sheets = true;
          for (var i = 0; i < r.addedNodes.length; i++) {
            var one = r.addedNodes[i];
            if (one.nodeName === 'STYLE' || one.nodeName === 'LINK') sheets = true;
            if (one.nodeType === 1) later(one);
          }
          for (var j = 0; j < r.removedNodes.length; j++) {
            var gone = r.removedNodes[j].nodeName;
            if (gone === 'STYLE' || gone === 'LINK') sheets = true;
          }
        });
        // Before the frame is drawn: a new sheet's colours are never seen.
        if (sheets) refresh();
      };

      // What is added is taken in a batch, once a frame and before it is
      // drawn, rather than as each piece arrives: marked, swept for shadow
      // roots, and painted with every element read first and written after,
      // so the page's style is worked out once for all of it. A page adding
      // a thousand things as it loads was worked out a thousand times.
      var queued = [], flushing = false;
      var later = function (node) {
        queued.push(node);
        if (flushing) return;
        flushing = true;
        var frame = 0, timer = 0;
        var go = function () {
          cancelAnimationFrame(frame);
          clearTimeout(timer);
          if (flushing) flush();
        };
        frame = requestAnimationFrame(go);
        timer = setTimeout(go, 100);
      };
      var flush = function () {
        flushing = false;
        // Something added inside something else added in the same frame is
        // taken with it: walked once, not once for each level it came in at.
        var all = new Set(queued);
        var batch = queued.filter(function (n) {
          if (!n.isConnected) return false;
          for (var up = n.parentNode; up; up = up.parentNode) if (all.has(up)) return false;
          return true;
        });
        queued = [];
        batch.forEach(function (n) { markups(n); if (started) shadows(n); });
        if (showing && unreadable) { toPaint.push.apply(toPaint, batch); paintSoon(); }
      };
      // Painting reads every new element's colours, which has the page's
      // style worked out first; on a page that changes its own style all the
      // time that is 50 ms a read. So it waits a little and takes what came
      // meanwhile in one go: the twins have what the readable sheets colour
      // at once, and only what an unreadable one colours waits.
      var toPaint = [], paintTimer = 0;
      var paintSoon = function () {
        if (paintTimer) return;
        paintTimer = setTimeout(function () {
          paintTimer = 0;
          var batch = toPaint.filter(function (n) { return n.isConnected; });
          toPaint = [];
          if (showing && batch.length) paint(batch);
        }, 300);
      };
      // A class the page sets brings in whatever an unread sheet gives it,
      // long after the page is no longer watched: a header turns white as
      // it sticks to the top of the page, by a class set on scroll and a
      // ::before under it. So on a page with such a sheet, and only there,
      // the element whose class changed is read again before the frame is
      // drawn, for the page's life. It alone, with its ::before and
      // ::after, not what is under it: a page that sets a class on its
      // body at every scroll has one element read each time, not the whole
      // page. What a readable sheet colours has its twin, computes to
      // oklch and is passed over. No more than CAP in a frame: the rest
      // wait for the next.
      var restyled = new Set(), restyling = false, classed = new WeakSet(), CAP = 200;
      var restyle = function () {
        if (restyling) return;
        restyling = true;
        var frame = 0, timer = 0;
        var go = function () {
          cancelAnimationFrame(frame);
          clearTimeout(timer);
          if (!restyling) return;
          restyling = false;
          if (!showing) return restyled.clear();
          var batch = [];
          restyled.forEach(function (el) {
            if (batch.length >= CAP) return;
            restyled.delete(el);
            if (el.isConnected) batch.push(el);
          });
          if (batch.length) paint(batch, true);
          if (restyled.size) restyle();
        };
        frame = requestAnimationFrame(go);
        timer = setTimeout(go, 100);
      };
      var classes = new MutationObserver(function (records) {
        if (!showing) return;
        records.forEach(function (r) {
          // Set to what it already was, as classList.add of one it has.
          if (r.oldValue !== r.target.getAttribute('class')) restyled.add(r.target);
        });
        if (restyled.size) restyle();
      });
      var watchClasses = function (root) {
        if (classed.has(root)) return;
        classed.add(root);
        classes.observe(root, { attributes: true, attributeOldValue: true, subtree: true, attributeFilter: ['class'] });
      };
      var watch = function (root) {
        var o = new MutationObserver(changed);
        o.observe(root, { childList: true, subtree: true, characterData: true,
                          attributes: true, attributeFilter: ['style', 'bgcolor', 'text', 'color', 'fill', 'stroke'] });
        observers.push(o);
      };

      var head = null;
      var start = function (ready) {
        if (started) return;
        started = true;
        onReady = ready;
        markups(doc.body);
        shadows(doc);
        wake();
        // A new sheet in the <head> wakes it again, for the page's life.
        if (doc.head) {
          head = new MutationObserver(function (records) {
            if (records.some(function (r) { return r.target.nodeName === 'STYLE' || [].some.call(r.addedNodes, function (n) { return n.nodeName === 'STYLE' || n.nodeName === 'LINK'; }); })) {
              refresh();
              wake();
            }
          });
          head.observe(doc.head, { childList: true, subtree: true, characterData: true });
        }
        if (doc.readyState !== 'complete') addEventListener('load', function () { wake(); refresh(); if (showing) paint([doc.body]); }, { once: true });
        refresh();
        // A <link> is only a sheet once it has loaded, and a picture can
        // only be looked at once it has.
        doc.addEventListener('load', function (e) {
          if (over) return;
          if (e.target.nodeName === 'LINK') refresh();
          if (e.target.nodeName === 'IMG') lookAt(e.target);
        }, true);
      };

      var own = function () {
        var list = [ground, marks];
        twins.forEach(function (t) { list.push(t.sheet); });
        return list;
      };

      // Something being written: an email, a post. When two lines are joined
      // with ⌫, a list is made or something is pasted, WebKit keeps the
      // writing's look by writing the colour it computes onto it, and what is
      // copied, cut or dragged is given its computed colours too. Those were
      // ours: an email went out light grey, on the reader's white page
      // (#1750). So ours are set aside while WebKit does it, and it writes
      // what it would have without us. It tells before each edit, whether
      // typed, pasted, dropped or a script's, and does it at once: ours are
      // back in the same turn's timer or frame, before anything is drawn.
      // Held still for the change alone, not for what WebKit does then: it
      // copies every rule that matches, and that one would go along. (Not
      // quietly's way, which works the style out once more: this is waited
      // for.)
      var lent = false, lentFrame = 0, lentTimer = 0;
      var swap = function (on) {
        still.disabled = false;
        own().forEach(function (s) { s.disabled = on; });
        settle();
        still.disabled = true;
      };
      var lend = function () {
        if (!showing || lent) return;
        lent = true;
        swap(true);
        lentFrame = requestAnimationFrame(back);
        lentTimer = setTimeout(back, 0);
      };
      var back = function () {
        if (!lent) return;
        lent = false;
        cancelAnimationFrame(lentFrame);
        clearTimeout(lentTimer);
        swap(!showing);
      };
      // Typing, Return and ⌫ within a line's words put no colour on
      // anything, and setting ours aside has the page's style worked out
      // again: not at every key. All the words gone is another matter, as
      // their look is kept for what is typed next, and so is Return on an
      // empty line, which takes it out of a list. (insertHTML says it is
      // insertText too, with no text to tell.)
      var plain = function (e) {
        var type = e.inputType, ranges = e.getTargetRanges(), at = ranges[0];
        if (/^history/.test(type)) return true;
        if (ranges.length !== 1) return false;
        var words = at.startContainer === at.endContainer && at.startContainer.nodeType === 3 && at.startContainer.length;
        if (/^insert(Text|CompositionText)$/.test(type) && typeof e.data === 'string')
          return at.collapsed || words && at.endOffset - at.startOffset < words;
        if (/^insert(Paragraph|LineBreak)$/.test(type)) return at.collapsed && !!words;
        return /^delete(Content|Word)/.test(type) && !at.collapsed && words && at.endOffset - at.startOffset < words;
      };
      var edited = function (e) {
        var el = e.composedPath()[0];
        if (showing && el && el.isContentEditable && !plain(e)) lend();
      };
      // Not something the page has made draggable: a picture of it is what
      // is dragged, and that is to look as it does.
      var dragged = function (e) {
        var el = e.composedPath()[0];
        if (el && el.nodeType !== 1) el = el.parentElement;
        if (el && !el.closest('[draggable="true"]')) lend();
      };
      // Again at every refresh, which does nothing where they are there
      // still: a frame written with document.open(), as some editors' are,
      // has every listener taken off it.
      var listen = function () {
        addEventListener('beforeinput', edited, true);
        addEventListener('copy', lend, true);
        addEventListener('cut', lend, true);
        addEventListener('dragstart', dragged, true);
      };
      listen();

      return {
        start: start,
        ready: function () { return readyAt > 0 && !over; },
        started: function () { return started; },
        showing: function () { return showing; },
        // Given up on this page, for good (see LIMIT): the filter's now.
        over: function () { return over; },
        // Taken off for good, nothing of it left: no sheet, no watching,
        // and no mark or property on any element. For a look that goes
        // (Boost's colour, off); another start is another engine.
        stop: function () {
          if (!over) { over = true; giveUp([]); }
          showing = false;
          roots.forEach(function (root) {
            if (!root.querySelectorAll) return;
            root.querySelectorAll('[' + PAINT + '], [' + STYLED + '], [' + ICON + '], [' + PAPER + ']').forEach(function (el) {
              (el.getAttribute(PAINT) || '').split(' ').forEach(function (key) { if (key) el.style.removeProperty('--' + name + '-' + key); });
              el.removeAttribute(PAINT);
              el.removeAttribute(STYLED);
              if (isDusk) { el.removeAttribute(ICON); el.removeAttribute(PAPER); }
            });
          });
        },
        show: function (on) {
          if (on === showing) return;
          showing = on;
          if (on) roots.forEach(place);
          quietly(function () { own().forEach(function (s) { s.disabled = !on; }); });
          // Read with the twins in place, so what they took is left alone.
          if (on) paint([doc.body]);
          if (on && isDusk && !sweeper) { sweep(); sweeper = setInterval(sweep, 250); }
        },
        // The page has moved to another address of its own: watched again.
        again: function () {
          if (!started || over) return;
          wake();
          refresh();
          markups(doc.body);
          if (showing) paint([doc.body]);
        },
        // The page's own colours, read with ours set aside for a moment.
        aside: function (read) {
          if (!showing) return read();
          var result;
          quietly(function () {
            own().forEach(function (s) { s.disabled = true; });
            result = read();
            own().forEach(function (s) { s.disabled = false; });
          });
          return result;
        },
        stats: function () {
          var n = 0;
          twins.forEach(function (t) { if (t.text) n += t.sheet.cssRules.length; });
          return { sheets: twins.size, twins: n, text: held(), made: made, over: over,
                   marked: styled.count(), painted: doc.querySelectorAll('[' + PAINT + ']').length, unreadable: unreadable,
                   ms: Math.round(spent), shadows: roots.length - 1, watching: awake,
                   took: { twins: Math.round(took.twins), paint: Math.round(took.paint), paints: took.paints,
                           markups: Math.round(took.markups), refreshes: took.refreshes,
                           paintRead: Math.round(took.paintRead), paintWrite: Math.round(took.paintWrite), painted: took.painted } };
        }
      };
    }
    """#
}
