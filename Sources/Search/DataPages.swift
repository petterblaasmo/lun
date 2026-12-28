import AppKit
import UniformTypeIdentifiers
import WebKit

// Feeds, sitemaps and other XML drawn as a tree, and JSON set out.
// From upstream Search 047acf5264 and 24bba85510 (#1842), written anew.
//
// XML had WebKit's own tree, which it draws wherever the Web Inspector is on:
// white in the dark, its addresses plain text, folded by the mouse alone, and
// for a sitemap of 50,000 addresses 3.9 GB and seven seconds of a page that
// doesn't answer. JSON is shown as it was sent, most often one long line,
// with its letters garbled when no character set was named. Here both fold,
// follow light and dark, and have links and keys. JSON has Chrome's
// Pretty-print box over it: ticked from the start for what this Mac or its
// network serves, where it is somebody's own server being worked on, and
// unticked elsewhere, until you say otherwise.
//
// Only a document of these types gets the script, put in as its answer comes
// (Browser's decidePolicyFor response): any other page is given nothing. An
// XML file that names or carries a style or a script of its own is drawn the
// way it asks, and so are XHTML, SVG and MathML, which are pages and
// pictures.
//
// What a file says is never markup: its names and values go in as text, and
// only http and https addresses become links. The script runs in Lun's own
// world, so a file with a script in it finds nothing of Lun's to call.
//
// JSON is read here and not by JSON.parse, which rounds a long number, moves
// keys that are numbers to the front and keeps one of two keys alike. What is
// shown is the file's own text with other white space, and copied it is
// that text. So is XML's, short of what the parser itself lets go (the
// quotes round an attribute, how a character was escaped).
//
// The folds are <details>: a server that sandboxes its file
// (Content-Security-Policy: sandbox) stops every listener and timer in it,
// Lun's too, and there they still open and close, and the box still works.
enum DataPages {
    enum Kind {
        case json, xml

        var type: UTType { self == .json ? .json : .xml }
        var ending: String { self == .json ? "json" : "xml" }
    }

    /// What a document of this type is drawn as, or nil for one that isn't
    /// Lun's to draw.
    static func kind(_ type: String?) -> Kind? {
        guard let type = type?.lowercased() else { return nil }
        if type == "application/json" || type == "text/json" || type.hasSuffix("+json") { return .json }
        if ["application/xhtml+xml", "image/svg+xml", "application/mathml+xml"].contains(type) { return nil }
        return type == "text/xml" || type == "application/xml" || type.hasSuffix("+xml") ? .xml : nil
    }

    /// Past these a file is shown as its text. A line costs WebKit some 8 KB
    /// once it is drawn, so 40,000 of them are 350 MB; the text alone, in one
    /// piece, is a tenth of that. Measured on macOS 26.6 with made-up files:
    /// 4 MB is read in 25 ms, and the lines are put in 12 ms at a time.
    static let mostLines = 40_000
    static let mostText = 4_000_000

    /// What such a file is saved as: its own name, or the site's when its
    /// address ends in none, with the ending its kind has.
    static func name(of url: URL?, _ kind: Kind) -> String {
        let last = (url?.lastPathComponent ?? "").replacingOccurrences(of: "/", with: "")
        let type = UTType(filenameExtension: (last as NSString).pathExtension)
        let own = type?.conforms(to: .json) == true || type?.conforms(to: .xml) == true
        let stem = own ? (last as NSString).deletingPathExtension : last
        return (stem.isEmpty ? url?.host() ?? "Page" : stem).replacingOccurrences(of: ":", with: "-") + "." + kind.ending
    }

    // MARK: - Pretty from the start or not

    /// Whether `url` is this Mac or something on its network.
    @MainActor static func near(_ url: URL?) -> Bool {
        guard let url else { return false }
        if url.isFileURL { return true }
        guard let host = DevMode.host(of: url) else { return false }
        if DevMode.isLocal(host) || Address.privateRange(host) { return true }
        // An IPv6 address of the network's own (fc00::/7) or of the link (fe80::/10).
        if host.contains(":") { return ["fc", "fd", "fe8", "fe9", "fea", "feb"].contains { host.hasPrefix($0) } }
        return !host.contains(".") || host.hasSuffix(".local")
    }

    /// The box as you last left it, for what is near and for the rest of the
    /// web. A private window's lasts until Lun quits.
    @MainActor private static func key(_ url: URL?) -> String { near(url) ? "data.pretty.near" : "data.pretty.web" }
    @MainActor private static var privately: [String: Bool] = [:]

    @MainActor static func startsPretty(_ url: URL?, shy: Bool, store: UserDefaults = Store.settings) -> Bool {
        let key = key(url)
        if shy, let chosen = privately[key] { return chosen }
        return store.object(forKey: key) as? Bool ?? near(url)
    }

    @MainActor static func chose(_ pretty: Bool, on url: URL?, shy: Bool, store: UserDefaults = Store.settings) {
        if shy { privately[key(url)] = pretty } else { store.set(pretty, forKey: key(url)) }
    }

    // MARK: - The script

    /// What the next document is to be drawn as.
    struct Start: Equatable {
        var kind: Kind
        var pretty = false
        /// The server named no character set. JSON is UTF-8 then, where
        /// WebKit takes it for Windows-1252 and garbles every "å".
        var unnamed = false
        var lines = DataPages.mostLines
        var text = DataPages.mostText
    }

    /// For an answer to a tab's own page. An agent reads JSON as it was sent.
    @MainActor static func start(for response: URLResponse, shy: Bool, agent: Bool) -> Start? {
        guard let kind = kind(response.mimeType) else { return nil }
        return Start(kind: kind, pretty: !agent && startsPretty(response.url, shy: shy),
                     unnamed: response.textEncodingName == nil)
    }

    /// Before the document: says it is one of these, and covers it until it
    /// is drawn. `end` draws it.
    @MainActor static func script(_ start: Start) -> String {
        let options: [String: Any] = [
            "json": start.kind == .json, "pretty": start.pretty, "unnamed": start.unnamed,
            "lines": start.lines, "text": start.text, "css": sheet, "boost": SiteStyles.element,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: options) else { return "" }
        return "(\(page))(\(String(decoding: data, as: UTF8.self)));"
    }

    static let end = "window.__lunData && window.__lunData.draw();"

    // MARK: - Its look

    /// Design.swift's colours, as a stylesheet has them.
    @MainActor static let sheet: String = {
        let colours: [(String, NSColor)] = [
            ("ground", Palette.NS.ground), ("ink", Palette.NS.ink), ("muted", Palette.NS.muted), ("line", Palette.NS.hairline),
            ("name", Palette.NS.codeName), ("string", Palette.NS.codeString), ("word", Palette.NS.codeWord),
            ("comment", Palette.NS.codeComment),
        ]
        func said(dark: Bool) -> String {
            var css = ""
            NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
                for (name, colour) in colours {
                    guard let c = colour.usingColorSpace(.sRGB) else { continue }
                    let parts = [c.redComponent, c.greenComponent, c.blueComponent].map { String(Int(($0 * 255).rounded())) }
                    css += "--\(name):rgb(\(parts.joined(separator: " ")));"
                }
            }
            return css
        }
        return ":root{color-scheme:light dark;\(said(dark: false))}"
            + "@media screen and (prefers-color-scheme:dark){:root{\(said(dark: true))}}"
            + "@media print{:root{color-scheme:light}}"
            + rules
    }()

    // A line's indent is spaces in the text, so that it is copied along. The
    // padding with the indent taken back gives a line too long for the window
    // its next rows two characters in from where it started.
    private static let rules = """
    html,body{margin:0;padding:0;background:var(--ground);color:var(--ink)}
    pre,.tree{font:13px/1.6 ui-monospace,Menlo,monospace;margin:0;padding:12px 16px 32px}
    pre,.l,summary{white-space:pre-wrap;overflow-wrap:anywhere}
    .bar{display:block;font:13px/1.4 -apple-system,system-ui,sans-serif;padding:9px 16px;border-bottom:1px solid var(--line)}
    input + .bar{padding-left:38px;-webkit-user-select:none;user-select:none}
    .bar[data-says]::after{content:attr(data-says)}
    input{position:absolute;margin:0;left:16px;top:11px;width:14px;height:14px}
    input:checked ~ pre,input:not(:checked) ~ .tree{display:none}
    .tree{--deep:0}
    /* Far in, a line keeps room for a few words and the page scrolls sideways,
       rather than be squeezed to a letter a row. */
    .l,summary{--in:calc(var(--deep)*2ch + 2ch);min-width:24ch;padding-left:calc(18px + var(--in));text-indent:calc(var(--in)*-1) each-line}
    .passage{padding-left:calc(18px + var(--deep)*2ch);text-indent:0}
    summary{display:block;list-style:none;position:relative}
    summary::-webkit-details-marker{display:none}
    summary i{position:absolute;left:calc(var(--deep)*2ch);top:0;width:18px;height:1.6em;text-indent:0}
    summary i::before{content:"";position:absolute;left:4px;top:calc(.8em - 3px);width:5px;height:5px;
    border:solid var(--muted);border-width:0 1.5px 1.5px 0;transform:rotate(-45deg)}
    details[open]>summary>i::before{left:5px;top:calc(.8em - 5px);transform:rotate(45deg)}
    summary i:hover::before{border-color:var(--ink)}
    details:not([open])>summary::after{content:attr(data-shut);color:var(--muted)}
    /* Another width, so that WebKit lays the whole line out again: given only
       new words at its end, it forgets the line's indent (macOS 26.6). */
    details:not([open])>summary{padding-right:1px}
    a{color:inherit;text-underline-offset:2px;text-decoration-color:color-mix(in srgb,currentColor 45%,transparent)}
    a:hover{text-decoration-color:currentColor}
    .xml .l,.xml summary,.number{color:var(--name)}
    .string{color:var(--string)}
    .word{color:var(--word)}
    .xml .comment{color:var(--comment)}
    .xml .text{color:var(--ink)}
    @media print{.bar,input,summary i{display:none}}
    """

    // MARK: - In the page

    /// Called with what `script` hands it, in Lun's world, once the document
    /// has a root. Everything it makes goes in as text.
    private static let page = #"""
    function (o) {
      "use strict";
      const d = document, root = d.documentElement, XHTML = "http://www.w3.org/1999/xhtml";
      if (window.__lunData || !root) return;
      const type = (d.contentType || "").toLowerCase();
      if (o.json) {
        if (!/[\/+]json$/.test(type)) return;
      } else {
        const pages = [XHTML, "http://www.w3.org/2000/svg", "http://www.w3.org/1998/Math/MathML"];
        if (!/[\/+]xml$/.test(type) || pages.includes(root.namespaceURI)) return;
        for (const n of d.childNodes) if (n.nodeType === 7 && n.target === "xml-stylesheet") return;
        // WebKit has a tree of its own for XML where the Web Inspector is on,
        // as it is in every tab (Web.inspectable): white in the dark, no
        // links, nothing for the keyboard. It stands back from a document
        // that has made an element of SVG's, and only a name SVG doesn't
        // have counts (Document::createElement, sawElementsInKnownNamespaces).
        // Should that change, WebKit's tree is what shows.
        d.createElementNS("http://www.w3.org/2000/svg", "lun");
      }

      const tell = (said) => { try { webkit.messageHandlers.lunData.postMessage(said); } catch (_) {} };
      // A sheet made here and not a <style>: the file's own policy may turn
      // styles away (default-src 'none').
      const wear = (css) => {
        const sheet = new CSSStyleSheet();
        sheet.replaceSync(css);
        d.adoptedStyleSheets = [...d.adoptedStyleSheets, sheet];
        return sheet;
      };
      const drop = (sheet) => { d.adoptedStyleSheets = d.adoptedStyleSheets.filter((s) => s !== sheet); };
      const own = wear(o.css);
      // Not seen, nor laid out, until it is drawn: words run together, or a
      // long line about to be set out. A file still coming after a second is
      // shown as it comes.
      const cover = o.json && !o.pretty ? null : wear((o.json ? "pre" : ":root") + "{display:none}");
      if (cover) setTimeout(() => drop(cover), 1000);
      const shown = { shows: true, json: o.json };
      tell(shown);
      // Back from WebKit's cache of pages: drawn already.
      addEventListener("pageshow", (e) => { if (e.persisted && window.__lunData) tell(shown); });

      const el = (tag, cls) => {
        const e = d.createElementNS(XHTML, tag);
        if (cls) e.className = cls;
        return e;
      };
      const say = (cls, text) => { const e = el("span", cls); e.textContent = text; return e; };
      const web = (s) => s.length < 4096 && /^https?:\/\/\S+$/i.test(s);
      const link = (cls, address, shown) => {
        const a = el("a", cls);
        a.href = address;
        a.textContent = shown;
        return a;
      };
      const count = (n, one, more) => n.toLocaleString("en-US") + " " + (n === 1 ? one : more);

      // Whether anything is heard here: not in a sandbox, where the tree is
      // drawn in one go, and so only a smaller one.
      let heard = false;
      const ear = el("i");
      ear.addEventListener("click", () => { heard = true; });
      ear.click();
      const most = heard ? o.lines : Math.min(o.lines, 10000);
      // Boxes in boxes past this are shown as their text: no file means to
      // go so deep, and each is laid out within the one outside it.
      const DEEP = 100;

      // ---- writing lines

      const tree = el("div", "tree" + (o.json ? "" : " xml"));
      // Where the next line goes, its indent, and the block it shares with
      // the lines before it: forty in one cost WebKit a fifth less than each
      // in its own. `tail` is text still to go in, so that the end of one
      // line and the start of the next are one node.
      let at = tree, pad = "", block = null, held = 0, tail = "", lines = 0, stop = null;
      const around = [];
      const flush = () => { if (tail) block.append(tail); tail = ""; };
      const begin = (e) => { flush(); block = e; held = 0; };
      const put = (parts) => {
        for (const part of parts) {
          if (typeof part === "string") { tail += part; continue; }
          flush();
          block.append(part);
        }
      };
      const line = (...parts) => {
        if (!block || held === 40) {
          begin(el("div", "l"));
          at.append(block);
        }
        held++;
        lines++;
        tail += pad;
        put(parts);
      };
      // Text with line breaks of its own, in a block of its own: every row
      // of it under the first, and copied without an indent it never had.
      const passage = (part) => {
        begin(el("div", "l passage"));
        at.append(block);
        lines++;
        put([part, "\n"]);
        begin(null);
      };
      const open = (...parts) => {
        const box = el("details"), top = el("summary"), kids = el("div");
        box.setAttribute("open", "");
        // One stop for Tab in the whole tree; the arrows go between them.
        if (heard) { top.tabIndex = stop ? -1 : 0; stop = stop || top; }
        begin(top);
        top.append(el("i"));
        tail = pad;
        put(parts);
        begin(null);
        lines++;
        around.push(at);
        pad += "  ";
        kids.style.setProperty("--deep", around.length);
        box.append(top, "\n", kids);
        at.append(box);
        at = kids;
      };
      // `shut`: what stands for the inside while it is folded. `name`: what
      // VoiceOver calls the fold.
      const close = (shut, name, ...parts) => {
        const box = at.parentNode, top = box.firstChild;
        top.dataset.shut = shut;
        top.setAttribute("aria-label", name);
        begin(null);
        at = box;
        pad = pad.slice(2);
        line(...parts);
        begin(null);
        at = around.pop();
      };

      // ---- JSON

      // Reads JSON once, handing `out` each value as the text it is, and
      // gives way after each. Ends with -1, or where the text stops being
      // JSON.
      function* json(text, out) {
        const number = /-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?/y;
        // A short list of numbers, a place on a map most often, stays on
        // one line.
        const numbers = /^\[\s*-?\d[\d.eE+-]*(?:\s*,\s*-?\d[\d.eE+-]*)*\s*\]/;
        const VALUE = 0, KEY = 1, END = 2;
        const inside = [];
        let i = 0, key = null, want = VALUE;
        const space = () => {
          for (;; i++) {
            const c = text.charCodeAt(i);
            if (c !== 32 && c !== 10 && c !== 13 && c !== 9) return c;
          }
        };
        const string = () => {
          for (let j = i + 1; (j = text.indexOf('"', j)) > 0; j++) {
            let back = j;
            while (text.charCodeAt(back - 1) === 92) back--;
            if ((j - back) % 2 === 0) { i = j + 1; return true; }
          }
          return false;
        };
        const whole = () => {
          for (let deep = 0; ; i++) {
            const c = text.charCodeAt(i);
            if (c !== c) return false;
            if (c === 34) { if (!string()) return false; i--; }
            else if (c === 123 || c === 91) deep++;
            else if ((c === 125 || c === 93) && --deep === 0) { i++; return true; }
          }
        };
        const after = () => {
          const comma = inside.length > 0 && space() === 44;
          if (comma) i++;
          want = !comma ? END : inside[inside.length - 1].list ? VALUE : KEY;
          return comma ? "," : "";
        };
        for (;; yield) {
          const c = space(), from = i;
          if (want === KEY) {
            if (c !== 34 || !string()) return i;
            key = text.slice(from, i);
            if (space() !== 58) return i;
            i++;
            want = VALUE;
            continue;
          }
          if (want === END) {
            if (!inside.length) return c === c ? i : -1;
            const top = inside[inside.length - 1];
            if (c !== (top.list ? 93 : 125)) return i;
            i++;
            inside.pop();
            out.close(top.key, top.list, top.n, after());
            continue;
          }
          if (inside.length) inside[inside.length - 1].n++;
          const named = key;
          let kind = "text", shown;
          key = null;
          if (c === 123 || c === 91) {
            const list = c === 91;
            const near = list && numbers.exec(text.slice(i, i + 80));
            i++;
            if (space() === (list ? 93 : 125)) {
              i++;
              shown = list ? "[]" : "{}";
            } else if (near) {
              i = from + near[0].length;
              kind = "numbers";
              shown = near[0].slice(1, -1).replace(/\s+/g, "").replace(/,/g, ", ");
            } else if (inside.length >= DEEP) {
              i = from;
              if (!whole()) return i;
            } else {
              inside.push({ list, n: 0, key: named });
              out.open(named, list);
              want = list ? VALUE : KEY;
              continue;
            }
          } else if (c === 34) {
            kind = "string";
            if (!string()) return i;
          } else if (c === 45 || (c >= 48 && c <= 57)) {
            kind = "number";
            number.lastIndex = i;
            if (!number.test(text)) return i;
            i = number.lastIndex;
          } else {
            kind = "word";
            const word = ["true", "false", "null"].find((w) => text.startsWith(w, i));
            if (!word) return i;
            i += word.length;
          }
          if (shown === undefined) shown = text.slice(from, i);
          out.leaf(named, kind, shown, after());
        }
      }

      const keyed = (key) => key === null ? "" : key + ": ";
      const values = {
        open(key, list) { open(keyed(key) + (list ? "[" : "{")); },
        close(key, list, n, comma) {
          const size = list ? count(n, "item", "items") : count(n, "key", "keys"), end = (list ? "]" : "}") + comma;
          close(" " + size + " " + end, (key ? key.slice(1, -1) + ", " : "") + size, end + "\n");
        },
        leaf(key, kind, shown, comma) {
          const end = comma + "\n";
          if (kind === "text") return line(keyed(key) + shown + end);
          if (kind === "numbers") return line(keyed(key) + "[", say("number", shown), "]" + end);
          if (kind === "string" && /^"https?:/i.test(shown)) {
            // Some write "https:\/\/": the link goes where the string says.
            let address = "";
            try { address = JSON.parse(shown); } catch (_) {}
            if (web(address)) return line(keyed(key) + '"', link("string", address, shown.slice(1, -1)), '"' + end);
          }
          line(keyed(key), say(kind, shown), end);
        },
      };

      // ---- XML

      const blank = (n) => n.nodeType === 3 && !/\S/.test(n.data);
      const escaped = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
      const written = (n) => new XMLSerializer().serializeToString(n);
      const words = (n) => {
        if (n.nodeType === 4) return say("string", "<![CDATA[" + n.data + "]]>");
        const s = n.data.trim();
        return web(s) ? link("text", s, escaped(s)) : say("text", escaped(s));
      };
      const tag = (n) => {
        const parts = ["<" + n.nodeName];
        for (const a of n.attributes) {
          const shown = escaped(a.value).replace(/"/g, "&quot;");
          // The names of the namespaces look like addresses and aren't.
          const goes = web(a.value) && !/^xmlns(:|$)/.test(a.name);
          parts.push(" ", say("word", a.name), "=");
          if (goes) parts.push('"', link("string", a.value, shown), '"');
          else parts.push(say("string", '"' + shown + '"'));
        }
        return parts;
      };
      function* xml(top) {
        const inside = [];
        for (let n = top; ; yield) {
          while (n && blank(n)) n = n.nextSibling;
          if (!n) {
            n = inside.pop();
            const end = "</" + n.nodeName + ">", size = n.childElementCount;
            close("…" + end, n.nodeName + (size ? ", " + count(size, "element", "elements") : ""), end + "\n");
          } else if (n.nodeType === 1) {
            let first = n.firstChild, last = n.lastChild;
            while (first && blank(first)) first = first.nextSibling;
            while (last && blank(last)) last = last.previousSibling;
            const alone = first && first === last && (first.nodeType === 3 || first.nodeType === 4);
            if (!first) {
              line(...tag(n), "/>\n");
            } else if (alone && !first.data.trim().includes("\n")) {
              line(...tag(n), ">", words(first), "</" + n.nodeName + ">\n");
            } else if (inside.length >= DEEP) {
              passage(say("text", written(n)));
            } else {
              open(...tag(n), ">");
              inside.push(n);
              n = first;
              continue;
            }
          } else {
            const part = n.nodeType === 3 || n.nodeType === 4 ? words(n)
              : say(n.nodeType === 8 ? "comment" : "word", written(n));
            if (part.textContent.includes("\n")) passage(part); else line(part, "\n");
          }
          if (!inside.length) return;
          n = n.nextSibling;
        }
      }
      function* everything(parts) { for (const n of parts) yield* xml(n); }

      // ---- drawing, a few milliseconds at a time

      let left = null, waiting = false;
      const draw = () => {
        // A page out of sight is given a turn once a second.
        const until = performance.now() + (d.hidden ? 100 : 12);
        waiting = false;
        for (let n = 1; !left.next().done; n++) {
          if (!heard || n % 32 || performance.now() < until) continue;
          // What is on screen by now is not added to again.
          begin(null);
          waiting = true;
          setTimeout(draw, 0);
          return;
        }
        begin(null);
        left = null;
      };

      // ---- folding by hand and by key, and copying

      const near = (e, back) => {
        do e = back ? e.previousElementSibling : e.nextElementSibling; while (e && e.localName !== "details");
        return e;
      };
      const within = (box, last) => {
        const e = last ? box.children[1].lastElementChild : box.children[1].firstElementChild;
        return !e || e.localName === "details" ? e : near(e, last);
      };
      const outside = (box) => box.parentNode.closest("details");
      const below = (box) => {
        let to = box.open && within(box, false);
        for (let b = box; !to && b; b = outside(b)) to = near(b, false);
        return to;
      };
      const above = (box) => {
        let to = near(box, true);
        if (!to) return outside(box);
        for (let e = to; e; e = to.open && within(to, true)) to = e;
        return to;
      };
      const all = (box, on) => {
        box.open = on;
        for (const b of box.getElementsByTagName("details")) b.open = on;
      };
      const listen = () => {
        tree.addEventListener("focusin", (e) => {
          if (e.target.localName !== "summary") return;
          if (stop) stop.tabIndex = -1;
          stop = e.target;
          stop.tabIndex = 0;
        });
        // The arrow folds, and so does a folded line anywhere on it; an open
        // one's words are for selecting. With ⌥, everything inside too, as in
        // Safari's tree and the Finder's lists.
        tree.addEventListener("click", (e) => {
          const top = e.target.closest("summary");
          if (!top || e.target.closest("a")) return;
          const box = top.parentNode, arrow = e.target.localName === "i" || !e.detail;
          if (box.open && !arrow) e.preventDefault();
          else if (e.altKey) { all(box, !box.open); e.preventDefault(); }
        });
        tree.addEventListener("pointerover", (e) => {
          if (e.target.localName === "i") e.target.title = "⌥-click for everything inside";
        });
        tree.addEventListener("keydown", (e) => {
          if (e.target.localName !== "summary" || e.metaKey || e.ctrlKey || e.shiftKey) return;
          const box = e.target.parentNode, on = e.key === "ArrowRight";
          let to = null;
          if (on || e.key === "ArrowLeft") {
            if (e.altKey) all(box, on);
            else if (box.open !== on) box.open = on;
            else to = on ? within(box, false) : outside(box);
          } else if (e.altKey) return;
          else if (e.key === "ArrowDown") to = below(box);
          else if (e.key === "ArrowUp") to = above(box);
          else return;
          if (to) to.firstChild.focus();
          e.preventDefault();
        });
        // The text of what is selected, what is folded in it included.
        d.addEventListener("copy", (e) => {
          const picked = getSelection();
          if (!picked.rangeCount || picked.isCollapsed || !tree.getClientRects().length) return;
          const range = picked.getRangeAt(0).cloneRange(), whole = d.createRange();
          if (!range.intersectsNode(tree)) return;
          whole.selectNodeContents(tree);
          if (range.compareBoundaryPoints(Range.START_TO_START, whole) < 0) range.setStart(tree, 0);
          if (range.compareBoundaryPoints(Range.END_TO_END, whole) > 0) range.setEnd(tree, tree.childNodes.length);
          e.clipboardData.setData("text/plain", range.toString());
          e.preventDefault();
        });
      };

      // ---- the two kinds

      // The bytes WebKit read as another character set, read as UTF-8; or
      // the text as it is, when they aren't that.
      const reread = (text) => {
        if (!o.unnamed || d.characterSet === "UTF-8" || !/[^\x00-\x7f]/.test(text)) return text;
        try {
          const decoder = new TextDecoder(d.characterSet), byte = new Map();
          for (let b = 0; b < 256; b++) byte.set(decoder.decode(new Uint8Array([b])).charCodeAt(0), b);
          const bytes = new Uint8Array(text.length);
          for (let i = 0; i < bytes.length; i++) {
            const b = byte.get(text.charCodeAt(i));
            if (b === undefined) return text;
            bytes[i] = b;
          }
          return new TextDecoder("utf-8", { fatal: true }).decode(bytes);
        } catch (_) { return text; }
      };

      const drawJSON = () => {
        const pre = d.body && d.body.children.length === 1 && d.body.firstElementChild;
        if (!pre || pre.localName !== "pre") return;
        const sent = pre.textContent, bar = el("label", "bar");
        const only = (says) => { bar.dataset.says = says; d.body.prepend(bar); };
        if (sent.length > o.text) return only("Too large to pretty-print.");
        const text = reread(sent);
        if (text !== sent) pre.textContent = text;
        if (!/\S/.test(text)) return;
        let found = 0, step;
        const add = () => { found++; };
        const check = json(text, { open: add, close: add, leaf: add });
        do step = check.next(); while (!step.done);
        if (step.value >= 0) {
          const before = text.slice(0, step.value).split("\n");
          return only("Not valid JSON: line " + before.length + ", column " + (before[before.length - 1].length + 1) + ".");
        }
        if (found > most) return only("Too large to pretty-print.");
        // One value, or an empty list: nothing to set out.
        if (found < 2) return;
        const box = el("input");
        box.type = "checkbox";
        box.id = bar.htmlFor = "lun-pretty-print";
        box.checked = o.pretty;
        box.setAttribute("aria-label", "Pretty-print");
        // Drawn from the sheet and not words in the page, which Find would
        // count and Select All would copy.
        only("Pretty-print");
        d.body.prepend(box);
        d.body.append(tree);
        left = json(text, values);
        if (o.pretty || !heard) draw();
        listen();
        box.addEventListener("change", () => {
          tell({ pretty: box.checked });
          if (box.checked && left && !waiting) draw();
        });
      };

      const drawXML = () => {
        // Your own CSS for the site (SiteStyles), put in as an element.
        const boost = d.getElementById(o.boost);
        if (boost) boost.remove();
        if (["style", "script"].some((name) => d.getElementsByTagNameNS(XHTML, name).length)
          || [...d.getElementsByTagNameNS(XHTML, "link")].some((l) => l.relList.contains("stylesheet"))) {
          if (boost) root.append(boost);
          drop(own);
          delete window.__lunData;
          tell({ shows: false });
          return;
        }
        const html = el("html"), body = el("body"), bar = el("div", "bar");
        html.append(el("head"), body);
        // WebKit puts what is wrong first in the root, in words.
        const broken = [...root.children].find((e) => e.localName === "parsererror" && e.namespaceURI === XHTML);
        if (broken) {
          const said = broken.children[1];
          bar.textContent = "This XML is broken, so this is only the start of it: " + (said ? said.textContent.trim() : "");
          body.append(bar);
          broken.remove();
        }
        if (d.getElementsByTagName("*").length > most) {
          const pre = el("pre");
          pre.textContent = written(d);
          if (!broken) bar.dataset.says = "Too large to show as a tree. This is its text.";
          body.append(bar, pre);
        } else {
          body.append(tree);
          left = everything([...d.childNodes]);
          draw();
          listen();
        }
        d.replaceChild(html, root);
      };

      window.__lunData = {
        // Once, whether it went well or not: a file is never left covered.
        draw() {
          this.draw = () => {};
          try { if (o.json) drawJSON(); else drawXML(); } finally { if (cover) drop(cover); }
        },
        get busy() { return waiting; },
      };
    }
    """#
}

/// A document saying that it is one of these, and the box as you leave it.
final class DataRelay: NSObject, WKScriptMessageHandler {
    static let name = "lunData"

    weak var tab: Tab?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let said = message.body as? [String: Bool] else { return }
        MainActor.assumeIsolated {
            guard let tab, let web = tab.built, web === message.webView else { return }
            if let shows = said["shows"] { tab.showsData = !shows ? nil : said["json"] == true ? .json : .xml }
            if let pretty = said["pretty"], !tab.agent { DataPages.chose(pretty, on: web.url, shy: tab.shy) }
        }
    }
}
