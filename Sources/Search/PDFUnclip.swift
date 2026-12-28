import WebKit

// The whole of a page that scrolls inside a box, for Export as PDF…, the
// agents' pdf and Capture's Whole Page.
//
// createPDF takes the document's own length. A web app, a bank's statement
// or a mail reader keeps the document one window tall and scrolls a box
// inside it instead, so what came out was the part on screen. When the
// document doesn't scroll and a box in it does, that box and what is round
// it are let out to their full height for the moment WebKit draws, and put
// back as they were, scrolled where they were. A page that scrolls itself is
// drawn as before, untouched.
//
// From upstream Search c89bba20 (idea 1762). Its box was the one with the
// most left to scroll, which in a mail reader is the list of mails, not the
// mail being read. Here it is the one that fills the most of the window,
// and the others go along where they are no longer than it is.
//
// In Lun's own world (Web.world): the page can see its styles change for
// that moment, never the script or what it keeps to put them back.

@MainActor
enum PDFUnclip {
    /// Lets the page's scrolling box out: false if there was none, and the
    /// page is as it was.
    static let unclip = """
    const root = document.scrollingElement || document.documentElement;
    if (!document.body || window.__lunPDFKept) return false;
    // What is above an element as it is drawn: out of a shadow root, and
    // through the slot that shows it.
    const above = (el) => el.assignedSlot || el.parentElement
        || (el.parentNode instanceof ShadowRoot ? el.parentNode.host : null);
    // The boxes in sight, found from points spread over the window, so that
    // one behind a dialog, or in a view that is hidden, is not among them.
    const boxes = new Map(), seen = new Set(), short = new Set(), steps = 8;
    // The body is such a box where html has an overflow of its own; without
    // one the body's is the window's, and the page scrolls itself.
    const page = document.documentElement, body = document.body;
    const bodyToo = getComputedStyle(page).overflowY !== 'visible';
    for (let row = 0; row < steps; row++) for (let column = 0; column < steps; column++) {
        const x = innerWidth * (column + 0.5) / steps, y = innerHeight * (row + 0.5) / steps;
        let el = document.elementFromPoint(x, y);
        while (el && el.shadowRoot) {
            const inner = el.shadowRoot.elementFromPoint(x, y);
            if (!inner || inner === el) break;
            el = inner;
        }
        for (; el && el !== root && el !== page && (el !== body || bodyToo) && !seen.has(el); el = above(el)) {
            seen.add(el);
            const over = el.scrollHeight - el.clientHeight;
            if (over <= 2) continue;
            const y = getComputedStyle(el).overflowY;
            if (y !== 'visible') short.add(el);
            if (el.clientHeight < innerHeight / 4 || el.clientWidth < innerWidth / 5) continue;
            if (el instanceof HTMLTextAreaElement || el instanceof HTMLSelectElement) continue;
            if (/auto|scroll|overlay/.test(y)) boxes.set(el, over);
        }
    }
    let main = null;
    const share = (el) => el.clientWidth * el.clientHeight;
    // Nor is it the body, round everything else, for the little it scrolls.
    if (boxes.size > 1 && boxes.get(body) <= innerHeight / 4) boxes.delete(body);
    for (const el of boxes.keys()) if (!main || share(el) > share(main)) main = el;
    // A document that scrolls a little is still an app when its box has more
    // to show; one with more of its own is a page, whatever scrolls in it.
    if (!main || root.scrollHeight - innerHeight > Math.min(innerHeight / 4, boxes.get(main))) return false;

    const kept = window.__lunPDFKept = new Map();
    const keep = (el) => {
        kept.set(el, { style: el.getAttribute('style'), top: el.scrollTop, left: el.scrollLeft });
        return (name, value) => el.style.setProperty(name, value, 'important');
    };
    // A height from edge to edge, as this element's own style counts it.
    const counted = (el, high) => {
        const look = getComputedStyle(el), n = (name) => parseFloat(look[name]) || 0;
        return look.boxSizing === 'border-box' ? high
            : high - n('paddingTop') - n('paddingBottom') - n('borderTopWidth') - n('borderBottomWidth');
    };
    const letOut = (box) => {
        // As long as all it holds: its own height would leave out what is
        // laid over it by hand (position: absolute), as long lists often are.
        const whole = counted(box, box.scrollHeight + box.offsetHeight - box.clientHeight);
        // What holds it grows by as much, also where all in it is laid by
        // hand and gives it no height: a bar along its bottom edge belongs
        // under the box, not over the middle of it. Counted before any of
        // it is changed.
        const grown = new Map();
        if (box === main) for (let el = above(box); el; el = above(el)) {
            // html has the window to itself, and no height when all is so laid.
            const high = el === page ? Math.max(el.offsetHeight, innerHeight) : el.offsetHeight;
            if (high) grown.set(el, counted(el, high + boxes.get(box)));
        }
        for (let el = box; el; el = above(el)) {
            if (kept.has(el)) break;
            const { position, display, overflowY } = getComputedStyle(el), set = keep(el);
            set('transition', 'none');
            // What clips also keeps its first and last margins inside.
            if (display === 'block' && overflowY !== 'visible') set('display', 'flow-root');
            set('overflow', 'visible');
            set('height', 'auto');
            set('max-height', 'none');
            set('contain', 'none');
            if (position === 'fixed' || position === 'absolute') set('bottom', 'auto');
            // What is fixed doesn't count in the document's length.
            if (position === 'fixed') set('position', 'absolute');
            if (grown.has(el)) set('min-height', grown.get(el) + 'px');
            // What is laid out from the window's edges, from the page's.
            if (el === page && position === 'static') set('position', 'relative');
        }
        box.style.setProperty('min-height', whole + 'px', 'important');
        box.style.setProperty('flex-shrink', '0', 'important');
    };
    const longest = main.scrollHeight;
    const foot = main.getBoundingClientRect().top + main.offsetHeight - main.clientHeight + longest;
    // The rest, a list of nine hundred mails say, go no further down than the
    // main one does: with the height round them gone they would stretch it.
    const rest = [...short].map((el) => [el, Math.max(el.offsetHeight, foot - el.getBoundingClientRect().top)]);
    letOut(main);
    for (const el of boxes.keys()) if (el !== main && el.scrollHeight <= longest) letOut(el);
    for (const [el, high] of rest) if (!kept.has(el)) keep(el)('max-height', counted(el, high) + 'px');
    // createPDF goes by the length from the last time the page was laid out.
    void root.scrollHeight;
    return true;
    """

    /// Puts back every style `unclip` changed, and where each was scrolled to.
    static let restore = """
    const kept = window.__lunPDFKept;
    delete window.__lunPDFKept;
    if (!kept) return 0;
    for (const [el, was] of kept) {
        // Read first: WebKit writes the attribute only when asked for it, and
        // one it hasn't written is emptied by removeAttribute, not removed.
        if (was.style === null) { el.getAttribute('style'); el.removeAttribute('style'); }
        else el.setAttribute('style', was.style);
    }
    for (const [el, was] of kept) {
        if (el.scrollTop !== was.top || el.scrollLeft !== was.left) el.scrollTo({ top: was.top, left: was.left, behavior: 'instant' });
    }
    return kept.size;
    """

    /// The page as a PDF, all of it.
    static func pdf(of web: WKWebView, then give: @escaping @MainActor (Result<Data, Error>) -> Void) {
        // The page as it stands, held over the page while its box is out:
        // on screen it would be seen to jump to its top and back.
        let cover = cover(web)
        web.callInSearch(unclip, arguments: [:]) { out in
            if out as? Bool == false {
                cover?.removeFromSuperview()
                return web.createPDF(configuration: WKPDFConfiguration()) { give($0) }
            }
            // No answer is a script that broke off: put back all the same.
            web.createPDF(configuration: WKPDFConfiguration()) { result in
                web.callInSearch(restore, arguments: [:]) { _ in
                    give(result)
                    guard let cover else { return }
                    drawn(web) { cover.removeFromSuperview() }
                }
            }
        }
    }

    private static func cover(_ web: WKWebView) -> NSView? {
        guard web.window != nil, !web.isHiddenOrHasHiddenAncestor, let page = web.layer,
              let ghost = PageGhost.make(of: page, drawn: web.bounds.size, laid: web.bounds.width) else { return nil }
        web.addSubview(ghost)
        ghost.lie(over: web, stretch: 1, width: web.bounds.width)
        return ghost
    }

    /// Once what the page has now is on its way to the screen, or half a
    /// second on: a page whose process died never says.
    private static func drawn(_ web: WKWebView, _ then: @escaping @MainActor () -> Void) {
        var done = false
        let once = { @MainActor in if !done { done = true; then() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { once() }
        let ask = NSSelectorFromString("_doAfterNextPresentationUpdate:")
        guard web.responds(to: ask), let imp = web.method(for: ask) else { return once() }
        typealias After = @convention(c) (AnyObject, Selector, @escaping @convention(block) () -> Void) -> Void
        unsafeBitCast(imp, to: After.self)(web, ask) {
            MainActor.assumeIsolated {
                Web.keepPastCallback(web)
                once()
            }
        }
    }
}
