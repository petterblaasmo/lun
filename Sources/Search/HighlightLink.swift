import AppKit
import WebKit

// Copy Link with Highlight: a link to this page that opens at the words
// picked on it and marks them, in any browser of today.
//
// The item is WebKit's own, in the page's right-click menu since Safari got
// it. What it copies is made again here, as WebKit's maker fell short on this
// Mac (macOS 26.6): an "&" in the words was left as it is and cut the link
// short, a section already in the address (`#here`) was lost, a pick that ends
// in half a word was not made whole, words in code over two lines gave the
// bare address, and a table's cells were run together, which only WebKit then
// finds again. WebKit's own still answers where this can't read the page.
//
// The link is `#:~:text=[prefix-,]start[,end][,-suffix]`, as the WICG's text
// on Scroll to Text Fragment has it. The words around are added only until
// the pick is the only place on the page that fits.

@MainActor
final class HighlightLink: NSObject {
    static let webKits = "WKMenuItemIdentifierCopyLinkWithHighlight"
    static let title = "Copy Link with Highlight"

    private weak var page: PageView?
    private let theirs: (target: AnyObject?, action: Selector?)
    /// The one in the menu that is up. A menu item doesn't hold on to its
    /// target, and WebKit's own action reads what the item stands for.
    private static var inMenu: HighlightLink?

    private init(_ page: PageView, theirs: (target: AnyObject?, action: Selector?)) {
        self.page = page
        self.theirs = theirs
    }

    /// WebKit's item, answered by this; on a macOS whose WebKit has none, one
    /// of the same name under Copy. A menu with Paste in it is a field's,
    /// where the words are the person's own and not the page's.
    static func place(in menu: NSMenu, for page: PageView) {
        guard isWeb(page.url) else { return }
        func at(_ id: String) -> Int? { menu.items.firstIndex { $0.identifier?.rawValue == id } }
        let item: NSMenuItem
        if let index = at(webKits) {
            item = menu.items[index]
        } else if let copy = at("WKMenuItemIdentifierCopy"), at("WKMenuItemIdentifierPaste") == nil {
            item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(webKits)
            menu.insertItem(item, at: copy + 1)
        } else {
            return
        }
        let made = HighlightLink(page, theirs: (item.target, item.action))
        item.target = made
        item.action = #selector(chosen(_:))
        inMenu = made
    }

    static func isWeb(_ url: URL?) -> Bool {
        ["http", "https"].contains(url?.scheme?.lowercased() ?? "") && url?.host()?.isEmpty == false
    }

    @objc private func chosen(_ item: NSMenuItem) {
        guard let page else { return }
        Self.copy(from: page) { [theirs] in
            guard let action = theirs.action else { return false }
            return NSApp.sendAction(action, to: theirs.target, from: item)
        }
    }

    /// `otherwise`: WebKit's own way, for a pick this can't read (in a part
    /// of the page closed to scripts, or on a page too long to look through);
    /// false when there is none.
    static func copy(from page: PageView, to board: NSPasteboard = Browser.addressBoard,
                     otherwise: @escaping () -> Bool = { false }) {
        guard let address = page.url else { return }
        page.callAsyncJavaScript(script, arguments: [:], in: nil, in: Web.world) { [weak page] result in
            guard let page else { return }
            // The words are the page's, so a private page's are kept from
            // the clipboard's keepers, as its text is.
            let passing = !page.configuration.websiteDataStore.isPersistent
            switch (try? result.get()) as? String {
            case nil:
                if otherwise() { return say("Link with highlight copied", over: page) }
                PageMarkdown.put(address.absoluteString, passing: passing, on: board)
                say("Address copied, without the highlight", over: page)
            case "":
                PageMarkdown.put(address.absoluteString, passing: passing, on: board)
                say("Address copied: those words are on the page more than once", over: page)
            case let words?:
                PageMarkdown.put(link(to: address, words: words), passing: passing, on: board)
                say("Link with highlight copied", over: page)
            }
        }
    }

    /// Where the page is: a small window says it at its own foot.
    private static func say(_ text: String, over page: PageView) {
        if let little = LittleWindow.all.first(where: { $0.tab.built === page }) { return little.say(text) }
        page.window.flatMap { Browsers.browser(for: $0) }?.announce(text)
    }

    /// The address with the words after its own `#section`, which still
    /// takes a browser that knows nothing of highlights to that section.
    /// Words an address came with already are replaced.
    static func link(to address: URL, words: String) -> String {
        let text = address.absoluteString
        let whole = text.range(of: ":~:").map { String(text[..<$0.lowerBound]) } ?? text
        return whole + (whole.contains("#") ? "" : "#") + ":~:text=" + words
    }

    /// Text made to compare: no accents, no case, one kind of quotation mark
    /// and none of the marks that show as nothing. A browser looks for the
    /// words as loosely as this, or less, so what is alone here is alone
    /// there. And one part of the link, as an address has it: `-`, `,` and
    /// `&` are the link's own marks, and the last few end a link too early
    /// where a chat finds the links in what is written.
    static let words = #"""
    function fold(text) {
      return text.normalize('NFKD').replace(/[\p{M}\u00AD\u200B-\u200D\u2060\uFEFF]/gu, '').toLowerCase()
        .replace(/[‘’‚‛′]/g, "'").replace(/[“”„‟″«»]/g, '"');
    }
    function part(text) {
      var bare = text.replace(/[\u00AD\u200B\u2060\uFEFF]/g, '').toWellFormed().trim();
      return encodeURIComponent(bare).replace(/[-'()*!~]|\.$/g, function (mark) {
        return '%' + mark.charCodeAt(0).toString(16).toUpperCase();
      });
    }

    // Whether the words `d` ({prefix, start, end, suffix}, folded) are found
    // at `at` ([line, letter]) in `lines` (folded) and nowhere else. 'first'
    // when they are elsewhere too, but further down: a browser goes to the
    // first. Each line is a block of the page, as no part of a link reaches
    // out of its block.
    function alone(d, at, lines) {
      var letter = /[\p{L}\p{N}]/u;
      // Chinese, Japanese, Thai and their like put no space between words.
      var unspaced = /[\p{Script=Han}\u3040-\u30FF\u0E00-\u0EFF\u1000-\u109F\u1780-\u17FF]/u;
      function edge(line, i) {
        var one = line[i - 1] || '', two = line[i] || '';
        return !(letter.test(one) && letter.test(two)) || unspaced.test(one) || unspaced.test(two);
      }
      function before(l, i) {
        if (!d.prefix) return true;
        var text = lines[l].slice(0, i).trimEnd();
        if (!text && l) text = lines[l - 1].trimEnd();
        return text.endsWith(d.prefix) && edge(text, text.length - d.prefix.length);
      }
      function after(l, i) {
        if (!d.suffix) return true;
        var text = lines[l].slice(i).trimStart();
        if (!text && l + 1 < lines.length) text = lines[l + 1].trimStart();
        return text.startsWith(d.suffix) && edge(text, d.suffix.length);
      }
      function next(words, l, i, fits) {
        for (; l < lines.length; l++, i = 0) {
          for (var p = lines[l].indexOf(words, i); p >= 0; p = lines[l].indexOf(words, p + 1)) {
            if (edge(lines[l], p) && edge(lines[l], p + words.length) && fits(l, p)) return [l, p];
          }
        }
        return null;
      }
      var fits = function (l, p) { return before(l, p) && (d.end || after(l, p + d.start.length)); };
      var first = next(d.start, 0, 0, fits);
      if (!first || first[0] !== at[0] || first[1] !== at[1]) return '';
      if (d.end) {
        var last = next(d.end, at[0], at[1] + d.start.length, function (l, p) { return after(l, p + d.end.length); });
        if (!last || last[0] !== at[2] || last[1] + d.end.length !== at[3]) return '';
      }
      return next(d.start, at[0], at[1] + 1, fits) ? 'first' : 'only';
    }

    // The link's words for the pick from letter `i` of line `a` to letter
    // `j` of line `b`: '' when the page says the same elsewhere, higher up,
    // with the same words around it.
    function directive(lines, a, i, b, j) {
      var cutter = new Intl.Segmenter(undefined, { granularity: 'word' }), folded = lines.map(fold);
      function cuts(text) { return Array.from(cutter.segment(text)); }
      // Whole words: the half of one picked at either end is made whole.
      cuts(lines[a]).forEach(function (w) { if (w.isWordLike && w.index < i && w.index + w.segment.length > i) i = w.index; });
      cuts(lines[b]).some(function (w) {
        if (w.isWordLike && w.index < j && w.index + w.segment.length > j) { j = w.index + w.segment.length; return true; }
      });
      function first(text, n) {
        var all = cuts(text), end = 0;
        for (var k = 0; k < all.length && n; k++) if (all[k].isWordLike) { end = all[k].index + all[k].segment.length; n--; }
        return n && all.length ? text : text.slice(0, end);
      }
      function last(text, n) {
        var all = cuts(text), start = text.length;
        for (var k = all.length - 1; k >= 0 && n; k--) if (all[k].isWordLike) { start = all[k].index; n--; }
        return n ? text : text.slice(start);
      }
      var one = a === b && j - i <= 100;
      var head = (a === b ? lines[a].slice(i, j) : lines[a].slice(i)).trimEnd(), tail = a === b ? head : lines[b].slice(0, j).trimStart();
      var ahead = lines[a].slice(0, i).trim() || (a ? lines[a - 1] : ''), behind = lines[b].slice(j).trim() || lines[b + 1] || '';
      var place = [a, fold(lines[a].slice(0, i)).length, b, fold(lines[b].slice(0, j)).length];
      function written(d) {
        return [d.prefix && part(d.prefix) + '-', part(d.start), d.end && part(d.end), d.suffix && '-' + part(d.suffix)]
          .filter(Boolean).join(',');
      }
      function found(d) {
        return alone({ prefix: fold(d.prefix).trim(), start: fold(d.start), end: fold(d.end), suffix: fold(d.suffix).trim() }, place, folded);
      }
      var kept = '';
      for (var n = 0; n <= 12; n++) {
        var d = { prefix: n ? last(ahead, n) : '', suffix: n ? first(behind, n) : '', start: head, end: '' };
        if (!one) { d.start = first(head, 3 + n); d.end = last(tail, 3 + n); }
        // Picked in one block, the two ends have to stay clear of each other.
        if (!one && a === b && d.start.length + d.end.length >= head.length) { d.start = head; d.end = ''; }
        var fit = found(d);
        if (fit === 'only') {
          // One side is often enough.
          var less = Object.assign({}, d, { prefix: '' }), other = Object.assign({}, d, { suffix: '' });
          if (n && found(less) === 'only') d = less; else if (n && found(other) === 'only') d = other;
          return written(d);
        }
        if (fit) kept = written(d);
      }
      return kept;
    }
    """#

    /// The page's text, in the lines a browser looks for the words in, with
    /// where the pick begins and ends in them. Null when that can't be read.
    static let script = words + #"""
    var picked = getSelection();
    if (!picked || !picked.rangeCount || !picked.toString().trim()) return null;
    var range = picked.getRangeAt(0), lines = [''], spaced = true, from = null, to = null;
    var enough = performance.now() + 800, over = false;

    function line() {
      if (!lines[lines.length - 1].trim()) lines[lines.length - 1] = ''; else lines.push('');
      spaced = true;
    }
    function put(text, exact) {
      if (exact) {
        text.split('\n').forEach(function (each, n) { if (n) line(); lines[lines.length - 1] += each; });
        spaced = false;
        return;
      }
      text = text.replace(/[ \t\r\n\f]+/g, ' ');
      if (spaced) text = text.replace(/^ /, '');
      if (!text) return;
      lines[lines.length - 1] += text;
      spaced = text.endsWith(' ');
    }
    function here() { return [lines.length - 1, lines[lines.length - 1].length]; }
    // Where the walk is: before the pick, in it or past it. Asking the range
    // about each node instead goes through all its neighbours every time.
    var begun = false, ended = false, head = range.startContainer, tail = range.endContainer;
    function meets(parent, node) {
      if (parent === head && node === (head.childNodes[range.startOffset] || null)) begun = true;
      if (parent === tail && node === (tail.childNodes[range.endOffset] || null)) ended = true;
    }
    function passes(node) {
      if (node.contains(head)) begun = true;
      if (node.contains(tail)) ended = true;
    }
    function take(node, exact) {
      var data = node.data, start = 0, end = data.length;
      if (node === head) { start = range.startOffset; begun = true; }
      if (node === tail) end = range.endOffset;
      var inside = begun && !ended ? data.slice(start, end) : '', lead = /^\s*/.exec(inside)[0].length;
      if (node === tail) ended = true;
      if (lead === inside.length) return put(data, exact);
      put(data.slice(0, start + lead), exact);
      if (!from) from = here();
      inside = inside.slice(lead).trimEnd();
      put(inside, exact);
      to = here();
      put(data.slice(start + lead + inside.length), exact);
    }
    // What a browser passes over as it looks (the WICG's "search invisible",
    // and what is never drawn).
    var silent = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|TEXTAREA|SELECT|VIDEO|AUDIO|IFRAME|OBJECT|METER|PROGRESS|TITLE|DESC|METADATA|DEFS)$/i;
    function walk(parent, seen, exact) {
      for (var node = parent.firstChild; node && !over; node = node.nextSibling) {
        meets(parent, node);
        if (node.nodeType === 3) { if (seen) take(node, exact); else passes(node); continue; }
        if (node.nodeType !== 1) continue;
        if (node.tagName === 'BR') { line(); continue; }
        if (performance.now() > enough) { over = true; return; }
        var look = getComputedStyle(node);
        if (look.display === 'none' || silent.test(node.tagName) || (parent.shadowRoot && !node.assignedSlot) ||
            (parent.tagName === 'DETAILS' && !parent.open && node.tagName !== 'SUMMARY')) { passes(node); continue; }
        var apart = !/^(inline|contents|ruby.*)$/.test(look.display);
        if (apart) line();
        walk(node, look.visibility === 'visible', /^(pre|break)/.test(look.whiteSpace) && look.whiteSpace !== 'pre-line');
        if (apart) line();
      }
      meets(parent, null);
    }
    walk(document.body, true, false);
    if (over || !from || !to) return null;
    return directive(lines, from[0], from[1], to[0], to[1]);
    """#
}

extension HighlightLink {
    /// The bench's `highlightlink`: the link to what is picked on a tab's
    /// page, onto a pasteboard of the bench's own. With "menu", a list of
    /// WebKit's item names, a menu of those is dressed as a right-click's
    /// would be and never shown; "pick": true chooses the item in it. "marked":
    /// true copies nothing and answers what WebKit marked on the page as it
    /// opened: the words, and where they are, counted in letters.
    static func bench(_ request: [String: Any], tab: Tab?, in browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { return answer(["error": "highlightlink only works on a --test run"]) }
        guard let page = tab?.built else { return answer(["error": "highlightlink needs a tab with its page"]) }
        if request["marked"] as? Bool == true {
            let words = NSSelectorFromString("_getTextFragmentMatchWithCompletionHandler:")
            let ranges = NSSelectorFromString("_textFragmentRangesWithCompletionHandlerForTesting:")
            guard page.responds(to: words), page.responds(to: ranges) else { return answer(["error": "WebKit doesn't say"]) }
            typealias Ask<Said> = @convention(c) (AnyObject, Selector, @escaping @convention(block) (Said?) -> Void) -> Void
            unsafeBitCast(page.method(for: words), to: Ask<NSString>.self)(page, words) { text in
                unsafeBitCast(page.method(for: ranges), to: Ask<NSArray>.self)(page, ranges) { found in
                    let at = (found as? [NSValue] ?? []).map(\.rangeValue).map { [$0.location, $0.length] }
                    answer(["words": text as String? ?? "", "at": at])
                }
            }
            return
        }
        let menu = NSMenu()
        for id in request["menu"] as? [String] ?? [] {
            let item = NSMenuItem(title: id, action: nil, keyEquivalent: "")
            item.identifier = NSUserInterfaceItemIdentifier(id)
            menu.addItem(item)
        }
        place(in: menu, for: page)
        let items = menu.items.map(\.title)
        if request["menu"] != nil, request["pick"] as? Bool != true { return answer(["items": items]) }
        let kept = Browser.addressBoard, board = NSPasteboard(name: NSPasteboard.Name("search.bench.highlight"))
        board.clearContents()
        if let item = menu.items.first(where: { $0.target is HighlightLink }) {
            Browser.addressBoard = board
            (item.target as? HighlightLink)?.chosen(item)
        } else {
            copy(from: page, to: board)
        }
        PageMarkdown.landed(on: board, by: Date().addingTimeInterval(5)) { copied in
            Browser.addressBoard = kept
            answer(["copied": copied, "said": browser.announcement ?? "", "items": items, "types": (board.types ?? []).map(\.rawValue)])
        }
    }
}
