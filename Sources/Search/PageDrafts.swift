import WebKit

/// A page that can hold something typed: a tab's, and the website's in the
/// side panel (PanelSiteView).
@MainActor
protocol DraftHolder: WKWebView {
    var draftFrames: [WKFrameInfo] { get set }
}

/// Only a frame with a hand-edited field registers. WebKit supplies its identity;
/// the only thing Search asks that document for is whether it still holds a draft.
@MainActor
final class PageDrafts: NSObject, WKScriptMessageHandler {
    static let name = "officeDrafts"
    static let shared = PageDrafts()

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let web = message.webView as? any DraftHolder, message.body as? Bool == true else { return }
        web.draftFrames.append(message.frameInfo)
    }

    /// Whether the page holds something typed and not sent. A field the page
    /// has taken out, still with words in it, can't be told: a site swapping
    /// its views may put it back, or it went with a form that was sent. The
    /// clock lets that count, and leaves the tab awake; a question put to a
    /// person counts only what is `onPage`, or it would ask about a comment
    /// already posted.
    static func unsaved(in web: (any DraftHolder)?, onPage: Bool = false, _ done: @escaping (Bool) -> Void) {
        guard let web, !web.draftFrames.isEmpty else { return done(false) }
        let asked = DispatchGroup()
        let check = "globalThis.__officeDrafts ? globalThis.__officeDrafts() : false"
        var away = Set<ObjectIdentifier>()
        for frame in web.draftFrames {
            asked.enter()
            web.evaluateJavaScript(check, in: frame, in: Web.world) { result in
                defer { asked.leave() }
                switch result {
                case .success(let answer):
                    if answer is NSNull {
                        if onPage { away.insert(ObjectIdentifier(frame)) }
                        return
                    }
                    guard answer as? Bool == false else { return }
                case .failure(let error as WKError):
                    guard [.javaScriptInvalidFrameTarget, .webContentProcessTerminated, .webViewInvalidated].contains(error.code) else { return }
                case .failure: return
                }
                web.draftFrames.removeAll { $0 === frame }
            }
        }
        // A frame first edited while the others answered counts too.
        asked.notify(queue: .main) {
            done(web.draftFrames.contains { !away.contains(ObjectIdentifier($0)) })
        }
    }

    static let script = """
    (() => {
      if (globalThis.__officeDrafts) return;
      // Held weakly: on a site that swaps its views without loading a page,
      // a field held here kept the whole view it was in. The marker, seen
      // only in Search's world, finds a field's reference again and stays
      // on it for as long as the page has the field, in sight or put aside.
      const marker = Symbol();
      const fields = new Set();
      let registered = false;
      function eligible(el) {
        return el instanceof HTMLTextAreaElement || el.isContentEditable ||
          (el instanceof HTMLInputElement && ['text','email','url','tel','number'].includes(el.type));
      }
      // Told by what the field is, not by whether it can be written in:
      // off the page, WebKit calls nothing editable.
      function holds(el) {
        return el instanceof HTMLTextAreaElement || el instanceof HTMLInputElement
          ? el.value.trim() !== '' && el.value !== el.defaultValue
          : el.textContent.trim() !== '';
      }
      function register() {
        if (registered || !fields.size) return;
        registered = true;
        window.webkit.messageHandlers.officeDrafts.postMessage(true);
      }
      document.addEventListener('input', event => {
        if (!event.isTrusted) return;
        // Typed inside a web component, the event says its host here: the
        // field itself is first in the path, for an open shadow root.
        const el = event.composedPath()[0];
        if (!el || fields.has(el[marker])) return;
        if (!eligible(el)) return;
        for (const old of fields) if (!old.deref()) fields.delete(old);
        el[marker] = new WeakRef(el);
        fields.add(el[marker]);
        register();
      }, true);
      // True for a draft on the page, null when the only ones are in fields
      // the page has taken out, false for none.
      globalThis.__officeDrafts = () => {
        for (const ref of fields) {
          const el = ref.deref();
          if (!el || !holds(el) || (el.isConnected && !eligible(el))) fields.delete(ref);
          else if (el.isConnected) return true;
        }
        if (fields.size) return null;
        registered = false;
        return false;
      };
      window.addEventListener('pageshow', event => {
        if (event.persisted) { registered = false; register(); }
      });
    })();
    """
}
