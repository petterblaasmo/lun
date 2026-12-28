import WebKit

// Whether a page holds something you filled in, asked before a coding agent's
// plan puts its tab away (AgentArrange). Stricter than PageDrafts, which
// hears of typing as it is done and lets a field go once it stands at its
// default: a page that keeps the default equal to what is typed, as React
// does, a field in a component's own tree (a shadow root), a choice, a date
// and a box ticked are all lost with the page as well.
//
// Nothing runs in the page before it is asked. WebKit itself knows which
// fields a person has changed: they match :user-valid or :user-invalid, from
// when the field is left on, and stay so when the form is sent, so one sent
// by script and left filled in counts too. The field you are in now is found
// by its caret. What was typed to search isn't something to lose, or every
// site you had searched would stay.
@MainActor
enum AgentDrafts {
    /// `drafts`: something typed, as PageDrafts has heard it, and what the
    /// page holds now. PageDrafts can't tell what a field is for: where the
    /// only words on the page are in its search boxes, those are what it
    /// heard.
    static func held(drafts: Bool, _ found: Found) -> Bool {
        found == .filled || (drafts && found != .searched)
    }

    enum Found {
        case nothing
        /// Words in a search box, and nowhere else.
        case searched
        case filled
    }

    /// Asked in the page and every frame in it. A page that can't be asked
    /// counts as one with something in it.
    static func look(in web: PageView?, _ done: @escaping @MainActor (Found) -> Void) {
        guard let web, web.url != nil else { return done(.nothing) }
        frames(of: web) { frames in
            let asked = DispatchGroup()
            var said = Set<String>()
            for frame in frames {
                asked.enter()
                web.evaluateJavaScript(script, in: frame, in: Web.world) { result in
                    MainActor.assumeIsolated {
                        defer { asked.leave() }
                        switch result {
                        case .success(let answer): said.insert(answer as? String ?? "filled")
                        case .failure(let error): if keeps(error, in: frame, of: web) { said.insert("filled") }
                        }
                    }
                }
            }
            asked.notify(queue: .main) {
                MainActor.assumeIsolated {
                    done(said.contains("filled") ? .filled : said.contains("searched") && !said.contains("words") ? .searched : .nothing)
                }
            }
        }
    }

    /// A page or a frame that is gone has nothing left to lose. A frame the
    /// site lets run no script (a letter in a webmail) can't be asked, and
    /// has no use for a field; from the same site, the page above it looks
    /// into it (see `script`).
    private static func keeps(_ error: Error, in frame: WKFrameInfo?, of web: WKWebView) -> Bool {
        if let code = (error as? WKError)?.code,
           [.javaScriptInvalidFrameTarget, .webContentProcessTerminated, .webViewInvalidated].contains(code) { return false }
        guard frame?.isMainFrame ?? true else { return false }
        // The same for a file shown as it is, on a site that shuts it in.
        let kind = web.responds(to: NSSelectorFromString("_MIMEType")) ? web.value(forKey: "_MIMEType") as? String : nil
        return kind.map { $0.contains("html") } ?? true
    }

    /// The page (nil) and every frame in it, whichever site each is from.
    /// WebKit gives them outside its public framework, so it is asked first;
    /// from one that doesn't, the page and the frames typed in.
    private static func frames(of web: PageView, _ give: @escaping @MainActor ([WKFrameInfo?]) -> Void) {
        let ask = NSSelectorFromString("_frames:")
        guard web.responds(to: ask) else { return give([nil] + web.draftFrames.filter { !$0.isMainFrame }) }
        typealias Ask = @convention(c) (AnyObject, Selector, @escaping @convention(block) (NSObject?) -> Void) -> Void
        unsafeBitCast(web.method(for: ask), to: Ask.self)(web, ask) { tree in
            MainActor.assumeIsolated {
                var out: [WKFrameInfo?] = [nil], next = below(tree)
                while let node = next.popLast() {
                    if let frame = node.value(forKey: "info") as? WKFrameInfo, !frame.isMainFrame { out.append(frame) }
                    next += below(node)
                }
                give(out)
            }
        }
    }

    private static func below(_ node: NSObject?) -> [NSObject] {
        guard let node, node.responds(to: NSSelectorFromString("childFrames")) else { return [] }
        return node.value(forKey: "childFrames") as? [NSObject] ?? []
    }

    static let script = """
    (() => {
      const changed = ':user-valid, :user-invalid';
      const finds = /search|s[øoö]k|suche|recherch|busca|cerca|zoek|haku|szukaj|поиск|検索|搜索|검색/i;
      // Up through the components it sits in too.
      function searches(el) {
        for (let at = el; at; at = at.getRootNode().host)
          if (at.closest('[type=search], [role=searchbox], [role=search], search')) return true;
        if (el.getAttribute('role') !== 'combobox') return false;
        return el.enterKeyHint === 'search' || /^(q|s|k|query|keywords?)$/i.test(el.name || '') ||
          finds.test([el.name, el.id, el.placeholder, el.title, el.getAttribute('aria-label')].join(' '));
      }
      const choice = el => el.localName === 'select' || el.type === 'checkbox' || el.type === 'radio';
      const isText = el => el.localName === 'textarea' || (el.localName === 'input' && !choice(el) &&
        !['button', 'submit', 'reset', 'image', 'hidden', 'file', 'range', 'color'].includes(el.type));
      const button = el => el.localName === 'button' ||
        (el.localName === 'input' && ['button', 'submit', 'reset', 'image', 'hidden'].includes(el.type));
      // Sending a form marks every field in it, touched or not, and its
      // button: a choice still as the page made it isn't one you made.
      const sent = form => !!form && [...form.elements].some(el => button(el) && el.matches(changed));
      const asMade = el => el.localName !== 'select' ? el.checked === el.defaultChecked :
        [...el.options].some(o => o.defaultSelected) ? [...el.options].every(o => o.selected === o.defaultSelected) :
        el.selectedIndex <= 0;
      function filled(el) {
        if (button(el) || !('value' in el)) return false;
        if (isText(el)) return !!el.value.trim() || !!el.validity?.badInput;
        return !(choice(el) && sent(el.form) && asMade(el));
      }
      function written(el) {
        let text = el.textContent;
        for (const hint of el.querySelectorAll('[data-slate-placeholder]')) text = text.replace(hint.textContent, '');
        return !!text.replace(/[\\s\\u200B\\u2060\\uFEFF]/g, '');
      }
      function holds([root, own]) {
        for (const el of root.querySelectorAll(changed)) if (filled(el) && !searches(el)) return true;
        const at = root.activeElement;
        if (at && at !== root.body || at?.isContentEditable) {
          if (at.isContentEditable) { if (written(at) && !searches(at)) return true; }
          else if (isText(at)) { if (!at.readOnly && !at.disabled && filled(at) && !searches(at)) return true; }
          // The caret in a component that lets nobody look into it.
          else if (at.localName.includes('-') && !at.shadowRoot && !at.hasAttribute('tabindex')) return true;
        }
        for (const el of root.querySelectorAll('*')) {
          // Half a date is no change yet, and only a person writes one.
          if (el.localName === 'input' && el.validity.badInput && !searches(el)) return true;
          if (own && el.isContentEditable && el.hasAttribute('contenteditable') && written(el) && !searches(el)) return true;
        }
        return false;
      }
      // The page, each component's tree in it, and the frames of its own
      // site: one that runs no script of its own can be asked from here.
      const roots = [[document, false]];
      for (const [root] of roots) for (const el of root.querySelectorAll('*')) {
        if (el.shadowRoot) roots.push([el.shadowRoot, true]);
        if (el.localName !== 'iframe' && el.localName !== 'frame') continue;
        try { if (el.contentDocument) roots.push([el.contentDocument, false]); } catch {}
      }
      if (roots.some(holds)) return 'filled';
      // Words the page hasn't said are yours (PageDrafts may have).
      const words = roots.flatMap(([root]) => [root.body, ...root.querySelectorAll('input, textarea, [contenteditable]')])
        .filter(el => el && (el.isContentEditable ? written(el) : isText(el) && el.value.trim() && el.value !== el.defaultValue));
      return !words.length ? 'nothing' : words.every(searches) ? 'searched' : 'words';
    })()
    """
}
