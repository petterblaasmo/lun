import AppKit
import PDFKit
import WebKit

// Copy Page as Markdown: what you are reading, in the clipboard as text any
// notes app, email or assistant takes. The title and the address on top,
// then the words picked on the page if there are any, else the article as
// reading mode picks it (Reader.pick), else what shows in the page's main
// part. With several tabs picked in the column, one after another.
//
// It is made from what stands on the page, in Lun's own script world, and
// asks the network for nothing: a site's own Markdown copy (Reader.twin) is
// only used when it is the page itself. Nothing typed into a field comes
// along, nor anything that doesn't show: hidden words are the usual way to
// slip an assistant an order nobody saw.

@MainActor
enum PageMarkdown {
    /// The most of one page, in letters: a very long book. Several pages at
    /// once share four of these.
    static let most = 500_000

    /// What there is to say about one page.
    struct Page {
        enum Kind { case picked, page }
        var title: String
        var address: URL?
        var text = ""
        /// Nil for a page nothing was read of: its title and link alone.
        var kind: Kind?
        /// There was more of it than `most`.
        var cut = false
        /// From a private tab, kept or asleep.
        var shy = false
        var asleep = false
    }

    // MARK: - Written

    /// One page: its title, its address, its text.
    static func written(_ page: Page) -> String {
        var parts = ["# " + (heading(page.title) ?? page.address?.host() ?? "Page")]
        // A page that is its own address (data:) has it in its text already.
        if let url = page.address, ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") {
            parts[0] += "\n" + CleanLink.clean(url).absoluteString
        }
        if !page.text.isEmpty { parts.append(page.text) }
        if page.cut { parts.append("…") }
        return parts.joined(separator: "\n\n")
    }

    static func written(_ pages: [Page]) -> String {
        pages.map { written($0) }.joined(separator: "\n\n---\n\n") + "\n"
    }

    /// What is said once it is copied.
    static func said(_ pages: [Page]) -> String {
        let read = pages.filter { $0.kind != nil }
        guard pages.count > 1 else {
            switch pages.first?.kind {
            case .picked: return "Selection copied as Markdown"
            case .page: return pages[0].cut ? "Start of the page copied as Markdown" : "Page copied as Markdown"
            case nil: return "Title and link copied: " + (pages.first?.asleep == true ? "the tab is asleep" : "no text to read here")
            }
        }
        if read.isEmpty { return "\(pages.count) titles and links copied" }
        let bare = pages.count - read.count
        let count = read.count == 1 ? "1 page copied" : "\(read.count) pages copied"
        return bare == 0 ? count + " as Markdown" : count + ", \(bare) as a link only"
    }

    /// A title as one line of Markdown text; nil for none.
    nonisolated static func heading(_ title: String) -> String? {
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.isEmpty ? nil : escaped(line)
    }

    /// Text with the marks Markdown would read taken for what they are. The
    /// page's own script does the same (`escaping`), by the same rules; a
    /// test holds the two together.
    nonisolated static func escaped(_ text: String) -> String {
        let letters = Array(text)
        var out = "", at = 0
        func word(_ i: Int) -> Bool { letters.indices.contains(i) && (letters[i].isLetter || letters[i].isNumber) }
        func gap(_ i: Int) -> Bool { letters.indices.contains(i) && letters[i].isWhitespace }
        while at < letters.count {
            let mark = letters[at]
            var end = at + 1
            while end < letters.count, letters[end] == mark, mark == "_" || mark == "~" { end += 1 }
            let next = end < letters.count ? letters[end] : nil
            let read: Bool
            switch mark {
            case "`", "[", "]": read = true
            case "\\": read = next.map { $0.isASCII && ($0.isPunctuation || $0.isSymbol) } ?? true
            // Alone between two spaces it is a times sign or a bullet.
            case "*": read = !(gap(at - 1) && gap(end))
            // In the middle of a name (snake_case) it is only a letter.
            case "_": read = !(word(at - 1) && word(end))
            case "~": read = end - at > 1
            case "<": read = next.map { $0.isASCII && ($0.isLetter || "/!?".contains($0)) } ?? false
            case "&": read = String(letters[at...].prefix(40)).range(of: "^&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z][a-zA-Z0-9]*);", options: .regularExpression) != nil
            default: read = false
            }
            for _ in at..<end { out += (read ? "\\" : "") + String(mark) }
            at = end
        }
        return out
    }

    /// The same for a line's beginning, where a few more are read.
    nonisolated static func started(_ line: String) -> String {
        for (pattern, with) in [("^(#{1,6}|[-+*]|>)(?=\\s|$)", "\\\\$1"), ("^>", "\\\\>"), ("^([0-9]{1,9})([.)])(?=\\s|$)", "$1\\\\$2"),
                                ("^(=+|-{2,}|(- ?){3,})\\s*$", "\\\\$0")] {
            if line.range(of: pattern, options: .regularExpression) != nil {
                return line.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
            }
        }
        return line
    }

    /// Onto the clipboard. A private tab's words stay on this Mac, where
    /// Universal Clipboard would hand them on, and are marked as a capture
    /// from one is (Snap.copy), so clipboard managers don't keep them.
    static func put(_ text: String, passing: Bool, on board: NSPasteboard) {
        guard passing else {
            board.clearContents()
            board.setString(text, forType: .string)
            return
        }
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(text, forType: .string)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
    }

    // MARK: - Read

    /// A tab's page, read; just its title and link when it is asleep (it
    /// isn't woken for this), didn't load, or has nothing to read. `picked`:
    /// the words picked on it come instead of all of it.
    static func read(_ tab: Tab, picked: Bool, most: Int = PageMarkdown.most) async -> Page {
        var page = Page(title: tab.page?.title ?? tab.label, address: tab.address, shy: tab.shy, asleep: tab.asleep)
        guard !tab.asleep, tab.failure == nil, let web = tab.built else { return page }
        if tab.showsPDF {
            guard Browser.missing(ofPDFIn: tab) == nil,
                  let data = await withCheckedContinuation({ give in Browser.shownPDF(in: tab) { give.resume(returning: $0) } }),
                  let (text, cut) = await Task.detached(priority: .userInitiated, operation: { PageMarkdown.text(ofPDF: data, most: most) }).value
            else { return page }
            (page.text, page.cut, page.kind) = (text, cut, .page)
            return page
        }
        guard let found = await answer(of: web, ["picked": picked, "most": most]) else { return page }
        if let title = found["title"] as? String, !title.isEmpty { page.title = title }
        guard let text = found["text"] as? String, !text.isEmpty else { return page }
        page.text = text
        // A tab on its way somewhere else already has that address, and this
        // is still the page before.
        if let here = (found["address"] as? String).flatMap(URL.init(string:)) { page.address = here }
        page.cut = found["cut"] as? Bool ?? false
        page.kind = found["picked"] as? Bool == true ? .picked : .page
        return page
    }

    /// What the page's script says, or nil from a page too busy to answer:
    /// one tab stuck in a loop of its own mustn't keep the rest.
    private static func answer(of web: WKWebView, _ arguments: [String: Any]) async -> [String: Any]? {
        await withCheckedContinuation { give in
            var waiting: CheckedContinuation<[String: Any]?, Never>? = give
            func done(_ found: [String: Any]?) {
                waiting?.resume(returning: found)
                waiting = nil
            }
            web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: Web.world) { done((try? $0.get()) as? [String: Any]) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { done(nil) }
        }
    }

    /// A PDF's words, page by page; its lines are left as they are, which
    /// Markdown reads as one paragraph.
    nonisolated static func text(ofPDF data: Data, most: Int) -> (text: String, cut: Bool)? {
        guard let document = PDFDocument(data: data) else { return nil }
        var pages: [String] = [], length = 0
        for index in 0..<document.pageCount {
            guard length < most else { break }
            let lines = (document.page(at: index)?.string ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            let text = lines.map { started(escaped($0)) }.joined(separator: "\n")
            pages.append(text)
            length += text.count
        }
        let whole = pages.joined(separator: "\n\n")
        return whole.isEmpty ? nil : (String(whole.prefix(most)), whole.count > most)
    }

    // MARK: - The page's own script

    /// `escaped` and `started`, for the page's script.
    static let escaping = #"""
    function escaped(text) {
      var letter = /[\p{L}\p{N}]/u;
      return text.replace(/_+|~~+|[`\[\]*]|\\(?=[!-\/:-@\[-`{-~]|$)|<(?=[a-z\/!?])|&(?=(?:#\d+|#x[\da-f]+|[a-z][\da-z]*);)/gi, function (mark, at) {
        var before = text[at - 1] || '', after = text[at + mark.length] || '';
        // In the middle of a name (snake_case) it is only a letter.
        if (mark[0] === '_' && letter.test(before) && letter.test(after)) return mark;
        // Alone between two spaces it is a times sign.
        if (mark === '*' && /\s/.test(before) && /\s/.test(after)) return mark;
        return mark.replace(/[^]/g, '\\$&');
      });
    }
    function started(line) {
      if (/^(#{1,6}|[-+*]|>)(?=\s|$)/.test(line) || /^>/.test(line) || /^(=+|-{2,}|(- ?){3,})\s*$/.test(line)) return '\\' + line;
      return line.replace(/^(\d{1,9})([.)])(?=\s|$)/, '$1\\$2');
    }
    """#

    /// Answers {title, address, text, picked, cut}. `picked`: the words picked come
    /// first; `most`: where to stop. It works for a few milliseconds at a
    /// time, so the page stays quick under the hand however long it is.
    static let script = Reader.pick + escaping + #"""
    var used = 0, cut = false, range = null, headed = false, title = '', until = 0, enough = performance.now() + 4000;
    function full() { if (used > most || performance.now() > enough) cut = true; return cut; }
    function clean(text) { return (text || '').replace(/\s+/g, ' ').trim().replace(/\s*[#¶§]$/, ''); }

    // Never read: what isn't words, and every field, whatever is in it.
    var mute = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|INPUT|TEXTAREA|SELECT|DATALIST|CANVAS|VIDEO|AUDIO|OBJECT|EMBED|IFRAME|SVG|METER|PROGRESS|MAP|HEAD)$/;
    var blocks = 'address,article,aside,blockquote,center,dd,details,dialog,div,dl,dt,fieldset,figcaption,figure,footer,form,h1,h2,h3,h4,h5,h6,header,hr,li,main,menu,nav,ol,p,pre,section,summary,table,ul';
    var block = new RegExp('^(' + blocks.replace(/,/g, '|') + ')$', 'i');
    var headings = 'h1,h2,h3,h4,h5,h6';
    // Arranged around the words rather than part of them, as in reading mode.
    var around = 'nav, aside, footer:not(blockquote footer), [role="navigation"], [role="complementary"], [role="banner"], [role="contentinfo"], [role="search"], [role="dialog"], [role="alertdialog"], [role="toolbar"], [role="menu"], [aria-modal="true"], [aria-hidden="true"], .office-from';

    function holds(el) { return !!el.querySelector(blocks); }

    // Out of sight, whichever way it was put there.
    function hidden(el, look) {
      if (look.display === 'none' || look.contentVisibility === 'hidden') return true;
      if (look.display === 'contents') return false;
      // Unless it fades in as it is scrolled to, and hasn't been yet.
      if (+look.opacity === 0) {
        var fades = parseFloat(look.transitionDuration) > 0 || look.animationName !== 'none' || /opacity/.test(look.willChange);
        if (!fades || el.getBoundingClientRect().top < innerHeight) return true;
      }
      var away = look.position === 'absolute' || look.position === 'fixed';
      if (away && (parseFloat(look.left) <= -999 || parseFloat(look.top) <= -999)) return true;
      if (parseFloat(look.textIndent) <= -999 || /inset\((50|100)%/.test(look.clipPath)) return true;
      var hole = away && /^rect\((-?[\d.]+)px,? (-?[\d.]+)px,? (-?[\d.]+)px,? (-?[\d.]+)px\)$/.exec(look.clip);
      if (hole && (hole[3] - hole[1] <= 1 || hole[2] - hole[4] <= 1)) return true;
      if (look.display !== 'inline' && /hidden|clip/.test(look.overflowX + look.overflowY)) {
        var box = el.getBoundingClientRect();
        if (box.width <= 1 || box.height <= 1) return true;
      }
      return false;
    }

    // What holds inside `el`, or null when nothing of it comes along.
    function enter(el, c) {
      var tag = el.tagName.toUpperCase(), parent = el.parentNode;
      if (mute.test(tag) || (parent.shadowRoot && !el.assignedSlot)) return null;
      if (parent.tagName === 'DETAILS' && !parent.open && tag !== 'SUMMARY') return null;
      if (!range && (el.isContentEditable || el.matches(around))) return null;
      // A button is something to press, unless it is a heading that folds,
      // or a picture to see larger.
      if (tag === 'BUTTON' && !range && !c.heading && !el.querySelector(headings + ',img')) return null;
      if (tag === 'TD' && /(^|[\s_-])(gutter|linenos?|line-?numbers?)(\s|$)/i.test(el.className)) return null;
      var look = getComputedStyle(el);
      if (hidden(el, look) || (range && look.webkitUserSelect === 'none')) return null;
      // Icons written as words, drawn by their font.
      if (/^(I|SPAN)$/.test(tag) && /icons|symbols/i.test(look.fontFamily) && !holds(el)) return null;
      return inside(el, look, c, tag);
    }
    function inside(el, look, c, tag) {
      var ink = look.webkitBackgroundClip === 'text' || c.ink;
      return Object.assign({}, c, {
        tag: tag || el.tagName.toUpperCase(), display: look.display, floats: look.cssFloat !== 'none', ink: ink,
        seen: look.visibility === 'visible' && parseFloat(look.fontSize) >= 2 && (ink || !/^rgba\(.*, 0\)$/.test(look.color)),
        keep: /^(pre|break)/.test(look.whiteSpace),
        row: tag === 'TR' || (/flex/.test(look.display) && !/^column/.test(look.flexDirection)),
      });
    }

    function words(node, c) {
      if (!c.seen) return '';
      var data = node.data;
      if (range) data = data.slice(node === range.startContainer ? range.startOffset : 0, node === range.endContainer ? range.endOffset : data.length);
      data = data.slice(0, most);
      used += data.length;
      data = data.replace(/[\u00AD\uE000-\uF8FF]/g, '');
      return escaped(c.keep ? data.replace(/\r\n?/g, '\n').replace(/[ \t\f]+/g, ' ') : data.replace(/[ \t\r\n\f]+/g, ' '));
    }

    // A link after an exclamation mark would be read as a picture.
    function join(run, more) { return more[0] === '[' && /(^|[^\\])!$/.test(run) ? run.slice(0, -1) + '\\!' + more : run + more; }
    // The spaces at either end outside the marks, or they aren't read.
    function marked(mark, text) {
      return text.split(/(\n{2,})/).map(function (each) {
        var parts = /^(\s*)([^]*?)(\s*)$/.exec(each);
        return parts[2] ? parts[1] + mark + parts[2] + mark + parts[3] : each;
      }).join('');
    }
    function coded(text) {
      text = text.replace(/\s+/g, ' ').trim();
      if (!text) return '';
      var fence = '`'.repeat(Math.max(0, ...(text.match(/`+/g) || []).map(function (run) { return run.length; })) + 1);
      return fence + (/^`|`$/.test(text) ? ' ' + text + ' ' : text) + fence;
    }
    function goes(address) {
      return address.replace(/[()<>\s\\]/g, function (mark) { return '%' + mark.charCodeAt(0).toString(16).toUpperCase(); });
    }

    function image(el) {
      var from = el.currentSrc || el.src || '', box = el.getBoundingClientRect(), alt = clean(el.alt).slice(0, 300);
      if (/^\p{Extended_Pictographic}/u.test(alt) && box.width <= 48) return alt;
      if (!from || /^data:/.test(from) || (el.complete && el.naturalWidth <= 2)) {
        var late = ['data-src', 'data-original', 'data-lazy-src', 'data-lazy'].map(function (name) { return el.getAttribute(name); }).find(Boolean);
        try { from = late ? new URL(late, el.baseURI).href : ''; } catch (e) { from = ''; }
      }
      if (!/^(https?|file):/.test(from) || (!alt && box.width < 64 && box.height < 64)) return '';
      used += from.length;
      return '![' + escaped(alt) + '](' + goes(from) + ')';
    }
    function address(el) {
      // A button written as a link.
      if (el.getAttribute('href') === '#') return '';
      var href = el.href;
      if (href && typeof href === 'object') { try { href = new URL(href.baseVal, el.baseURI).href; } catch (e) { href = ''; } }
      return /^(https?|mailto|tel|file):/i.test(href || '') ? href : '';
    }
    function link(el, c) {
      var href = c.link ? '' : address(el), text = children(el, Object.assign({}, c, { link: true })), bare = text.replace(/\s+/g, ' ').trim();
      if (!bare || (/^(\\?[#¶§]|🔗)$/u.test(bare) && href.split('#')[0] === location.href.split('#')[0])) return '';
      if (!href) return text;
      used += href.length;
      var made = bare === escaped(href) ? '<' + href + '>' : '[' + bare + '](' + goes(href) + ')';
      return (/^\s/.test(text) ? ' ' : '') + made + (/\s$/.test(text) ? ' ' : '');
    }

    // The words of an element that is part of a line, and of one inside a
    // heading, whatever it is there.
    function children(el, c) {
      var run = '';
      for (var node = el.firstChild; node && !full(); node = node.nextSibling) {
        if (range && !range.intersectsNode(node)) continue;
        if (node.nodeType === 3) run = join(run, words(node, c));
        else if (node.nodeType === 1) {
          var inner = enter(node, c);
          if (!inner) continue;
          var text = inline(node, inner);
          run = join(run, inner.display === 'inline' || inner.display === 'contents' || inner.floats ? text : ' ' + text + ' ');
        }
      }
      return run;
    }
    function inline(el, c) {
      var tag = c.tag;
      if (tag === 'MATH' || el.matches('.katex, mjx-container')) {
        // A formula is drawn once and written once more, out of sight.
        var tex = el.querySelector('annotation[encoding="application/x-tex"]'), math = tag === 'MATH' ? el : el.querySelector('math');
        if (tex) return '$' + tex.textContent.trim() + '$';
        return math ? escaped(clean(math.textContent)) : '';
      }
      switch (tag) {
        case 'BR': return '\n';
        case 'IMG': return c.seen ? image(el) : '';
        case 'A': return link(el, c);
        case 'CODE': case 'KBD': case 'SAMP': case 'TT':
          // The name of a thing, linked to what it is.
          var only = el.children.length === 1 && el.firstElementChild;
          if (only && only.tagName === 'A' && !c.link && address(only) && clean(only.textContent) === clean(el.textContent)) {
            return '[' + coded(coding(el, c)) + '](' + goes(address(only)) + ')';
          }
          return coded(coding(el, c));
        case 'B': case 'STRONG':
          return c.strong || c.heading ? children(el, c) : marked('**', children(el, Object.assign({}, c, { strong: true })));
        case 'I': case 'EM':
          return c.em ? children(el, c) : marked('*', children(el, Object.assign({}, c, { em: true })));
        case 'DEL': case 'S': case 'STRIKE': return marked('~~', children(el, c));
        case 'SUP': case 'SUB':
          var small = children(el, c), name = tag.toLowerCase();
          return !small.trim() || /\]\(/.test(small) ? small : '<' + name + '>' + small.trim() + '</' + name + '>';
        case 'Q': return '“' + children(el, c) + '”';
      }
      return children(el, c);
    }

    // Code as it is laid out, without the numbers down its side and the
    // buttons over it, which can't be picked either.
    function coding(el, c) {
      var text = '', owed = false, picks = getComputedStyle(el).webkitUserSelect !== 'none';
      (function take(parent, seen) {
        for (var node = parent.firstChild; node && text.length < most; node = node.nextSibling) {
          if (range && !range.intersectsNode(node)) continue;
          if (node.nodeType === 3) {
            var data = node.data;
            if (range) data = data.slice(node === range.startContainer ? range.startOffset : 0, node === range.endContainer ? range.endOffset : data.length);
            if (!seen || !data) continue;
            if (owed && text && !text.endsWith('\n')) text += '\n';
            owed = false;
            text += data;
          } else if (node.nodeType === 1) {
            if (node.tagName === 'BR') { text += '\n'; continue; }
            if (node.tagName === 'BUTTON' || mute.test(node.tagName.toUpperCase())) continue;
            var look = getComputedStyle(node);
            if (hidden(node, look) || (picks && look.webkitUserSelect === 'none')) continue;
            if (/(^|[\s_-])(gutter|linenos?|line-?numbers?)(\s|$)/i.test(node.getAttribute('class') || '')) continue;
            var apart = !/^(inline|contents|table-cell)/.test(look.display);
            if (apart) owed = true;
            take(node, look.visibility === 'visible');
            if (apart) owed = true;
          }
        }
      })(el, c.seen);
      text = text.slice(0, most).replace(/\r\n?/g, '\n').replace(/[\u200B\uFEFF]/g, '');
      used += text.length;
      return text;
    }
    function language(el) {
      var inner = el.querySelector('code') || el;
      for (var at = inner, up = 0; at && at.getAttribute && up < 4; at = at.parentNode, up++) {
        var name = at.getAttribute('data-language') || at.getAttribute('data-lang') ||
          (/(?:^|\s)(?:lang(?:uage)?-|highlight-source-|highlight-text-|brush:\s*)([\w+#.-]+)/i.exec(at.className) || [])[1] ||
          (/(?:^|\s)hljs\s+(?!language-)([\w+#-]+)/.exec(at.className) || [])[1] || '';
        if (name) return /^(none|text|txt|plain(text)?|undefined|auto)$/i.test(name) ? '' : name.toLowerCase().replace(/[^\w+#.-]/g, '');
      }
      return '';
    }
    function code(el, c) {
      var text = coding(el, c).replace(/^\s*\n/, '').trimEnd();
      if (!text.trim()) return '';
      if (c.cell || (range && !/\n/.test(text))) return text.split('\n').map(coded).filter(Boolean).join('\n');
      var longest = Math.max(2, ...(text.match(/`{3,}/g) || []).map(function (run) { return run.length; }));
      var fence = '`'.repeat(longest + 1);
      return fence + language(el) + '\n' + text + '\n' + fence;
    }

    // A block's text: what Markdown would read at a line's start is made
    // plain, and a line that breaks on the page breaks here.
    function paragraphs(run) {
      return run.replace(/[ \t]*\n[ \t]*/g, '\n').replace(/ {2,}/g, ' ').split(/\n{2,}/).map(function (each) {
        return each.trim().split('\n').map(started).join('  \n');
      }).filter(Boolean);
    }
    // `tight`: a list right under its item. One that doesn't begin at 1 has
    // to stand apart, or it is read as more of the line.
    function sewn(kids, tight) {
      return kids.reduce(function (all, kid) {
        return all + (all && (kid.list && tight && /^(-|1\.) /.test(kid.text) ? '\n' : '\n\n')) + kid.text;
      }, '');
    }
    function indented(text, by) { return text.replace(/\n(?=[^\n])/g, '\n' + ' '.repeat(by)); }

    // Whether `el` is a block of its own, part of the line, or only a box
    // around some blocks.
    function shape(el, c, inner) {
      // Side by side, and short: a name and its value, a date and an author.
      var beside = c.row && !holds(el) && el.textContent.length < 80;
      if (block.test(inner.tag)) return beside && inner.tag === 'DIV' ? 'line' : 'block';
      var plain = /^(inline|contents|ruby.*)$/.test(inner.display);
      if (holds(el)) return plain && inner.tag !== 'A' ? 'box' : 'block';
      return plain || /^inline/.test(inner.display) || inner.floats || beside ? 'line' : 'block';
    }

    function* gather(el, c, out) {
      var run = '';
      function flush() {
        paragraphs(run).forEach(function (text) {
          if (c.card && !c.card.used && !c.card.headed && !/\]\(/.test(text)) { text = '[' + text.replace(/\s*\n/g, ' ') + '](' + c.card.to + ')'; c.card.used = true; }
          out.push({ text: text });
        });
        run = '';
      }
      function* into(parent, c) {
        for (var node = parent.firstChild; node && !full(); node = node.nextSibling) {
          if (performance.now() > until) yield;
          if (range && !range.intersectsNode(node)) continue;
          if (node.nodeType === 3) { run = join(run, words(node, c)); continue; }
          if (node.nodeType !== 1) continue;
          var inner = enter(node, c);
          if (!inner) continue;
          var way = shape(node, c, inner);
          if (way === 'box') yield* into(node, inner);
          else if (way === 'line') {
            var text = inline(node, inner);
            run = join(run, inner.display === 'inline' || inner.display === 'contents' || inner.floats ? text : ' ' + text + ' ');
          } else { flush(); yield* whole(node, inner, out); }
        }
      }
      yield* into(el, c);
      flush();
    }

    // One block, with the marks it has.
    function* whole(el, c, out) {
      var level = /^H[1-6]$/.test(c.tag) ? +c.tag[1] : el.getAttribute('role') === 'heading' ? Math.min(6, +el.getAttribute('aria-level') || 2) : 0;
      if (level) {
        var text = children(el, Object.assign({}, c, { heading: true })).replace(/\s+/g, ' ').trim().replace(/(\s)(#+)$/, '$1\\$2');
        if (!text) return;
        // The title is on top already.
        var again = !headed && clean(el.innerText).toLowerCase() === title.toLowerCase();
        headed = true;
        if (again) return;
        if (c.card && !c.card.used && !/\]\(/.test(text)) { text = '[' + text + '](' + c.card.to + ')'; c.card.used = true; }
        out.push({ text: c.cell ? marked('**', text) : '#'.repeat(level) + ' ' + text });
        return;
      }
      var kids = [], made;
      switch (c.tag) {
        case 'PRE': if ((made = code(el, c))) out.push({ text: made }); return;
        case 'HR': if (out.length) out.push({ text: '---' }); return;
        case 'UL': case 'OL': case 'MENU': if ((made = yield* list(el, c))) out.push({ text: made, list: true }); return;
        case 'TABLE': if (tabular(el)) { yield* table(el, c, out); return; } break;
        case 'BLOCKQUOTE':
          yield* gather(el, c, kids);
          if (kids.length) out.push({ text: sewn(kids).split('\n').map(function (line) { return line ? '> ' + line : '>'; }).join('\n') });
          return;
        case 'DT':
          made = marked('**', children(el, Object.assign({}, c, { strong: true })).replace(/\s+/g, ' '));
          if (made.trim()) out.push({ text: made.trim() });
          return;
        case 'A':
          if (!c.link && address(el)) c.card = { to: goes(address(el)), used: false, headed: !!el.querySelector(headings) };
      }
      // Code with no <pre> around it, laid out as if there were.
      if (c.keep && c.tag !== 'P' && el.childElementCount === 1 && el.firstElementChild.tagName === 'CODE' && /\n/.test(el.textContent)) {
        if ((made = code(el, c))) out.push({ text: made });
        return;
      }
      yield* gather(el, c, out);
    }

    function* list(el, c) {
      var ordered = c.tag === 'OL', n = ordered ? Math.max(0, el.start) : 0, items = [];
      for (var node = el.firstElementChild; node && !full(); node = node.nextElementSibling) {
        if (ordered && node.hasAttribute('value')) n = Math.max(0, +node.getAttribute('value') || 0);
        var number = n, kids = [];
        if (node.tagName === 'LI') n++;
        if (range && !range.intersectsNode(node)) continue;
        var inner = enter(node, c);
        if (!inner) continue;
        var nested = /^(UL|OL|MENU)$/.test(inner.tag);
        if (nested) yield* whole(node, inner, kids); else yield* gather(node, inner, kids);
        var mark = ordered ? number + '. ' : '- ', task = node.querySelector('input[type="checkbox"], [role="checkbox"]');
        // A list straight in a list belongs to the item before it.
        if (nested && items.length) {
          if (kids.length) items[items.length - 1] += '\n' + indented('  ' + (ordered ? ' ' : '') + kids[0].text, ordered ? 3 : 2);
          continue;
        }
        if (!kids.length) continue;
        var box = task && task.closest('li') === node ? ((task.checked || task.getAttribute('aria-checked') === 'true') ? '[x] ' : '[ ] ') : '';
        items.push(mark + box + indented(sewn(kids, true), mark.length));
      }
      return items.join('\n');
    }

    // A table that holds facts, not one that holds the page in place.
    function tabular(el) {
      if (/^(presentation|none)$/.test(el.getAttribute('role') || '') || el.querySelector('table')) return false;
      var wide = 0;
      for (var i = 0; i < el.rows.length && i < 50; i++) wide = Math.max(wide, el.rows[i].cells.length);
      if (wide < 2) return false;
      return !!el.querySelector('th') || (el.rows.length > 1 && !el.querySelector(headings + ',form,pre'));
    }
    function* table(el, c, out) {
      var grid = [], down = [], wide = 0, head = null;
      if (el.caption && (!range || range.intersectsNode(el.caption))) {
        var said = enter(el.caption, c);
        if (said) yield* gather(el.caption, said, out);
      }
      for (var i = 0; i < el.rows.length && !full(); i++) {
        var row = el.rows[i], inner = (!range || range.intersectsNode(row)) && enter(row, c);
        if (!inner) continue;
        var line = [], at = 0, facts = false;
        function skip() { while (down[at] > 0) { down[at]--; line[at++] = ''; } }
        for (var j = 0; j < row.cells.length; j++) {
          skip();
          var cell = row.cells[j], kids = [], own = (!range || range.intersectsNode(cell)) && enter(cell, inner);
          if (cell.tagName === 'TD') facts = true;
          if (own) yield* gather(cell, Object.assign({}, own, { cell: true, strong: cell.tagName === 'TH', row: false }), kids);
          var text = sewn(kids, true).replace(/\s*\n+\s*/g, '<br>').replace(/\|/g, '\\|');
          for (var k = 0; k < Math.min(50, Math.max(1, cell.colSpan)); k++) {
            line[at] = k ? '' : text;
            if (cell.rowSpan > 1) down[at] = Math.min(cell.rowSpan, 500) - 1;
            at++;
          }
        }
        skip();
        if (!line.some(Boolean)) continue;
        wide = Math.max(wide, line.length);
        if (!grid.length && !head && (!facts || row.parentNode.tagName === 'THEAD')) head = line; else grid.push(line);
      }
      if (!wide) return;
      function drawn(line) {
        var cells = [];
        for (var i = 0; i < wide; i++) cells.push(line[i] || '');
        return '| ' + cells.join(' | ') + ' |';
      }
      // Markdown has no table without a first row for the names: an empty
      // one, rather than a fact made into a name.
      out.push({ text: [drawn(head || []), '|' + ' --- |'.repeat(wide)].concat(grid.map(drawn)).join('\n') });
    }

    // The words picked: the block they are in, or the smallest that holds
    // them all. Picked inside one paragraph, item or heading, they are only
    // words; over several, each is what it was.
    function* chosen() {
      var top = range.commonAncestorContainer, out = [];
      if (top.nodeType !== 1) top = top.parentNode;
      var pre = top.closest('pre');
      if (pre) return code(pre, inside(pre, getComputedStyle(pre), {}));
      while (top !== document.body && top.parentNode.nodeType === 1 &&
             (/^(inline|contents|ruby)/.test(getComputedStyle(top).display) || /^(TBODY|THEAD|TFOOT|TR)$/.test(top.tagName))) top = top.parentNode;
      var c = inside(top, getComputedStyle(top), {});
      if (/^(UL|OL|MENU|TABLE)$/.test(top.tagName)) yield* whole(top, c, out); else yield* gather(top, c, out);
      return sewn(out);
    }

    function named(root) {
      var top = root.querySelector('h1') || document.querySelector('h1');
      var said = top && top.getClientRects().length ? clean(top.innerText) : '', own = clean(document.title);
      // A site's name is often its first heading: it counts when it is in
      // the article, or is the page's title too.
      var fits = said && ((root !== document.body && root.contains(top)) || own.toLowerCase().indexOf(said.toLowerCase()) >= 0);
      return fits ? said : own || said;
    }

    function* work() {
      var text = '', words = getSelection();
      if (picked && words && words.rangeCount && words.toString().trim()) {
        range = words.getRangeAt(0).cloneRange();
        title = named(document.body);
        text = yield* chosen();
        if (text.trim()) return { title: title, text: text, picked: true, cut: cut };
        range = null;
      }
      // Markdown already, a README opened as it is.
      if (/^text\/(x-)?markdown$/i.test(document.contentType) || (document.contentType === 'text/plain' && /\.(md|markdown)$/i.test(location.pathname))) {
        text = document.body.textContent;
        var top = /^\s*#[ \t]+([^\n]+)\n/.exec(text);
        if (top && !/[`*_\[<\\]/.test(top[1])) { title = clean(top[1]); text = text.slice(top[0].length); }
        return { title: title || clean(document.title), text: text.slice(0, most).trim(), cut: text.length > most };
      }
      var mains = Array.from(document.querySelectorAll('main, [role="main"]')).filter(function (el) { return el.getClientRects().length; })
        .sort(function (a, b) { return b.textContent.length - a.textContent.length; });
      var article = document.getElementsByTagName('*').length < 60000 ? best() : null, sheet = document.getElementById('office-reader');
      var roots = [sheet, article, mains[0], document.body, document.body], usual = around;
      for (var i = 0; i < roots.length; i++) {
        if (!roots[i]) continue;
        around = usual + (roots[i] === article ? ', form' : roots[i] === document.body ? ', body > header' : '');
        // Nothing but what stands around: that, then.
        if (i === 4) around = '.office-from';
        headed = false;
        title = named(roots[i]);
        var out = [];
        yield* gather(roots[i], inside(roots[i], getComputedStyle(roots[i]), {}), out);
        text = sewn(out);
        if (text.trim()) break;
      }
      return { title: title, text: text, cut: cut };
    }

    var going = work();
    for (;;) {
      until = performance.now() + 12;
      var step = going.next();
      if (step.done) {
        var made = step.value;
        made.address = location.href;
        if (made.text.length > most * 1.2) { made.text = made.text.slice(0, most); made.cut = true; }
        return made;
      }
      // Not a timer: a tab out of sight has those held back to one a second.
      await new Promise(function (on) {
        var turn = new MessageChannel();
        turn.port1.onmessage = function () { turn.port1.close(); on(); };
        turn.port2.postMessage(0);
      });
    }
    """#
}

extension Browser {
    /// Tabs › Copy Page as Markdown: the page in front's, or that of the tab
    /// its menu was opened on; with several tabs picked, theirs, as Copy
    /// Address has it.
    func copyPageMarkdown(of tab: Tab? = nil, to board: NSPasteboard = Browser.addressBoard) {
        if tab == nil, !(peekInFront && peekTab != nil), visibleSelectedTabCount > 1 { return copyPickedMarkdown(to: board) }
        guard let tab = tab ?? tabInFront, tab.isWeb else { return }
        // What is picked on a page behind another was picked for something
        // else, a while ago.
        let front = tab === tabInFront || LittleWindow.holding(tab.id) != nil
        copyMarkdown(of: [tab], picked: front, to: board)
    }

    /// The picked tabs' right-click Copy Pages as Markdown, in the column's
    /// order.
    func copyPickedMarkdown(to board: NSPasteboard = Browser.addressBoard) {
        copyMarkdown(of: pickedTabs.filter(\.isWeb), picked: false, to: board)
    }

    private func copyMarkdown(of tabs: [Tab], picked: Bool, to board: NSPasteboard) {
        guard !tabs.isEmpty else { return }
        let most = min(PageMarkdown.most, PageMarkdown.most * 4 / tabs.count)
        Task { @MainActor [weak self] in
            // All asked at once: each page has a process of its own.
            let reads = tabs.map { tab in Task { @MainActor in await PageMarkdown.read(tab, picked: picked, most: most) } }
            var pages: [PageMarkdown.Page] = []
            for read in reads { pages.append(await read.value) }
            PageMarkdown.put(PageMarkdown.written(pages), passing: pages.contains(where: \.shy), on: board)
            let said = PageMarkdown.said(pages)
            if tabs.count == 1, let little = LittleWindow.holding(tabs[0].id) { little.say(said) } else { self?.announce(said) }
        }
    }
}

extension PageMarkdown {
    /// The bench's `pagemarkdown`: the copy made as its menus make it, onto a
    /// pasteboard of the bench's own, never the Mac's; what it holds then and
    /// what was said. "by": "front" (the menu bar's), "tab" (that tab's
    /// menu's, or a small window's with "little") or "picked".
    static func bench(_ request: [String: Any], tab: Tab?, in browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { return answer(["error": "pagemarkdown only works on a --test run"]) }
        let board = NSPasteboard(name: NSPasteboard.Name("search.bench.page"))
        board.clearContents()
        let began = Date()
        switch request["by"] as? String ?? "front" {
        case "front": browser.copyPageMarkdown(to: board)
        case "tab": browser.copyPageMarkdown(of: tab, to: board)
        case "picked": browser.copyPickedMarkdown(to: board)
        default: return answer(["error": "pagemarkdown by: front, tab or picked"])
        }
        landed(on: board, by: began.addingTimeInterval(10)) { copied in
            let said = tab.flatMap { LittleWindow.holding($0.id)?.said } ?? browser.announcement
            answer(["copied": copied, "said": said ?? "", "ms": Date().timeIntervalSince(began) * 1000,
                    "types": (board.types ?? []).map(\.rawValue)])
        }
    }

    /// Once something is on the bench's pasteboard; "" when nothing came.
    static func landed(on board: NSPasteboard, by limit: Date, _ then: @escaping (String) -> Void) {
        if let text = board.string(forType: .string) {
            // Said in the same turn it is copied.
            DispatchQueue.main.async { then(text) }
        } else if Date() > limit {
            then("")
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.01) { landed(on: board, by: limit, then) }
        }
    }
}
