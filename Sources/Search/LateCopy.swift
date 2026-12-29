import AppKit
import WebKit

// A copy button whose page asks a moment after the click (#1784).
//
// ChatGPT's copy button in a link's bubble hands the click to a worker, and
// the page calls navigator.clipboard.writeText when the worker answers. Until
// WebKit 624.4 (macOS 26.6) a page could only copy while the click itself was
// being handled, so it was turned down: "Couldn't copy to clipboard". From
// 624.4 a page may for five seconds after a click or key, as in Chrome.
// Safari brings its own newer WebKit to an older macOS; Lun has macOS's.
//
// So on an older WebKit a refused writeText is asked of Lun, which holds it
// to the newer one's rule and more: plain text only, from the tab in front,
// within five seconds of a real click or key in that very frame's site
// (PopupGesture, which a page can't reach). Never reading, and never in an
// agent's tab. On a newer WebKit none of this is in a page at all.

/// The request comes from Search's own world, not straight from the page.
@MainActor
final class LateCopy: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = LateCopy()
    nonisolated static let name = "lateCopy"
    /// The page's word to Search's side, and the answer back (see `bridge`).
    private nonisolated static let asked = "search-copy-ask"
    private nonisolated static let answered = "search-copy-answer"
    /// More than anything a copy button copies.
    nonisolated static let limit = 8 << 20

    /// Whether this Mac's WebKit turns such a copy down.
    static let needed = old || lacking(Bundle(for: WKWebView.self).infoDictionary?["CFBundleVersion"] as? String)

    /// A test run on a newer Mac, told to turn late copies down as an older
    /// WebKit does (`asOld`): "1", or "alone" without Lun's help after.
    private static let told = Store.testing ? ProcessInfo.processInfo.environment["SEARCH_OLD_CLIPBOARD"] : nil
    static var old: Bool { told != nil }
    static var helps: Bool { needed && told != "alone" }

    /// 20621.3.11 is WebKit 621.3 for macOS 15 (see Web.safariVersion). One
    /// that can't be read is taken for a new one: pages are left alone.
    nonisolated static func lacking(_ webKit: String?) -> Bool {
        let parts = (webKit ?? "").split(separator: ".").prefix(2).compactMap { Int($0) }
        guard parts.count == 2 else { return false }
        return [parts[0] % 1000, parts[1]].lexicographicallyPrecedes([624, 4])
    }

    /// Why a page may not copy, or nil when it may.
    nonisolated static func refusal(agent: Bool, front: Bool, input: Bool, size: Int) -> String? {
        if agent { return "agent" }
        if !front { return "not in front" }
        if !input { return "no gesture" }
        if size > limit { return "too long" }
        return nil
    }

    /// Where the text goes: the clipboard, or in a test run a board of its
    /// own, so a probe never touches what the person copied.
    static var board: NSPasteboard {
        Store.testing ? NSPasteboard(name: NSPasteboard.Name("com.lunbrowser.lun.late-copy-test")) : .general
    }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage,
        replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void
    ) {
        guard let text = message.body as? String, let web = message.webView,
              let browser = web.navigationDelegate as? Browser, let tab = PopupGestureRelay.tab(for: web) else {
            return replyHandler(false, nil)
        }
        let front = tab.id == browser.activeID || tab === browser.peekTab || LittleWindow.all.contains { $0.tab === tab }
        let why = Self.refusal(agent: tab.agent, front: front,
                               input: tab.popupGesture.recent(in: PopupGesture.origin(message.frameInfo)),
                               size: text.utf8.count)
        guard why == nil else { return replyHandler(false, nil) }
        let board = Self.board
        board.clearContents()
        replyHandler(board.setString(text, forType: .string), nil)
    }

    /// In the page's own world, ahead of its scripts: WebKit is asked first,
    /// and its refusal stands unless Lun wrote the text.
    nonisolated static let page = """
    (function () {
      var proto = window.Clipboard && Clipboard.prototype;
      if (!proto || typeof proto.writeText !== 'function') return;
      var native = proto.writeText, waiting = {}, last = 0;
      window.addEventListener('\(answered)', function (event) {
        var reply;
        try { reply = JSON.parse(event.detail); } catch (e) { return; }
        var done = reply && waiting[reply.token];
        if (!done) return;
        delete waiting[reply.token];
        done(reply.copied === true);
      });
      Object.defineProperty(proto, 'writeText', {
        value: function writeText(text) {
          return native.apply(this, arguments).catch(function (error) {
            if (!error || error.name !== 'NotAllowedError') throw error;
            return new Promise(function (resolve, reject) {
              var token = String(++last);
              waiting[token] = function (copied) { if (copied) resolve(); else reject(error); };
              window.dispatchEvent(new CustomEvent('\(asked)', { detail: JSON.stringify({ token: token, text: String(text) }) }));
            });
          });
        },
        writable: true, enumerable: true, configurable: true
      });
    })();
    """

    /// In Search's world: the only side with a line to Lun.
    nonisolated static let bridge = """
    (function () {
      var handler = window.webkit && webkit.messageHandlers && webkit.messageHandlers.\(name);
      if (!handler) return;
      window.addEventListener('\(asked)', function (event) {
        var message;
        try { message = JSON.parse(event.detail); } catch (e) { return; }
        if (!message || typeof message.token !== 'string' || typeof message.text !== 'string') return;
        function answer(copied) {
          window.dispatchEvent(new CustomEvent('\(answered)', { detail: JSON.stringify({ token: message.token, copied: copied }) }));
        }
        handler.postMessage(message.text).then(function (copied) { answer(copied === true); }, function () { answer(false); });
      });
    })();
    """

    /// Only in a test run told to (`old`), ahead of `page`: writeText as an
    /// older WebKit has it. What it lets through is kept in the page, never
    /// written. WebKit still answers whether Copy is on by the older rule.
    nonisolated static let asOld = """
    (function () {
      if (!window.Clipboard) return;
      Clipboard.prototype.writeText = function (text) {
        if (!document.queryCommandEnabled('copy')) return Promise.reject(new DOMException('Turned down as by an older WebKit.', 'NotAllowedError'));
        window.__copiedByWebKit = String(text);
        return Promise.resolve();
      };
    })();
    """
}
