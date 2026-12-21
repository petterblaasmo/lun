import WebKit

// A website talking to an extension that lists it (#496).
//
// An extension's manifest can name websites under `externally_connectable`,
// and those pages may send it messages: claude.ai hands Claude in Chrome its
// sign-in that way, with chrome.runtime.sendMessage(extensionId, …). WebKit
// already does the work: it puts a `browser.runtime` in the page's own world,
// and what a listed page sends reaches the extension's
// runtime.onMessageExternal with the page's origin and address as the sender
// (a page that isn't listed is answered with nothing). What it doesn't do is
// name it `chrome`, the name every page written for Chrome calls.
//
// WebKit gives every page that `browser` once any extension is loaded, so the
// name can't simply follow it: a `chrome` on every site would tell them all
// this is Chrome. Only a page some loaded extension lists, by the same rules
// as Chrome's match patterns, gets `chrome.runtime` — the same two calls,
// with Chrome's callbacks as well as promises — and only if it has no
// `chrome` of its own. The list is read again for every page that loads.
//
// And a page that was up before its extension is told when it arrives (#288).
// Extensions load after the window is up, so the tab in front at launch can
// be loading, or loaded, before the one that lists it: with nothing listed
// yet it got no `chrome`, the extension's script in the page found none
// (FrankerFaceZ on Twitch fell back and never finished starting), and only
// a reload put it right. So the work is in two parts. The page's world holds
// what makes `chrome.runtime`, and no list; the list is matched in Search's
// world, which no page can reach, and only the ids that list this page are
// said across, in an event the first part hears first and stops. Both can be
// put into a page that has long been running its own scripts, which may
// have replaced anything by then: all it could overhear is which extensions
// list it, what it can find by asking. It can say the event itself, and
// only gets a `chrome` whose messages nothing answers.
//
// A message for an extension that isn't there, or doesn't list the page,
// fails as in Chrome ("Receiving end does not exist") instead of going to
// WebKit, which answers it with nothing. claude.ai's sign-in tries Anthropic's
// own build of Claude in Chrome first and takes any answer but a refusal for
// done: given nothing, it never asked the real one and spun for good.

enum ExtensionExternal {
    /// The `externally_connectable` patterns of every extension loaded now,
    /// those Chrome would take and no others, by the extension's id.
    @available(macOS 15.4, *)
    @MainActor static func listings(for owner: Extensions) -> [String: [String]] {
        var found: [String: [String]] = [:]
        for (id, context) in owner.contexts {
            let patterns = patterns(in: context.webExtension.manifest)
            if !patterns.isEmpty { found[id] = patterns }
        }
        return found
    }

    /// What one manifest lists, of the patterns Chrome would take.
    nonisolated static func patterns(in manifest: [String: Any]) -> [String] {
        let listed = manifest["externally_connectable"] as? [String: Any]
        return Array(Set(((listed?["matches"] as? [String]) ?? []).filter(allowed))).sorted()
    }

    /// Chrome refuses a pattern for every site (`*://*/*`) and a wildcard
    /// over a whole top-level domain (`*.com`): a wildcard needs a domain
    /// with a dot in it, which fails closed where Chrome reads the public
    /// suffix list. Google's sites are left out too: a page there with a
    /// partial `chrome` and a Safari name is what its sign-in and reCAPTCHA
    /// look for to turn a browser away, the reason Search keeps its own
    /// names out of pages (and nothing that needs this lives there).
    nonisolated static func allowed(_ pattern: String) -> Bool {
        guard let start = pattern.range(of: "://") else { return false }
        let scheme = pattern[..<start.lowerBound]
        guard ["*", "http", "https"].contains(scheme) else { return false }
        let rest = pattern[start.upperBound...]
        var host = String(rest.prefix { $0 != "/" }).lowercased()
        guard rest.dropFirst(host.count).hasPrefix("/") else { return false }
        if let colon = host.lastIndex(of: ":"), !host.hasSuffix("]") { host = String(host[..<colon]) }
        guard host != "*", !host.isEmpty else { return false }
        if host.hasPrefix("*.") {
            let base = host.dropFirst(2)
            guard base.contains("."), !base.contains("*") else { return false }
        } else if host.contains("*") {
            return false
        }
        let labels = host.split(separator: ".")
        return !labels.dropLast().contains("google")
    }

    /// In the page's own world, in every frame: `chrome.runtime` for the
    /// extensions it is told list the page, made when it is first told of
    /// one and only if the page has no `chrome` of its own. It asks as it
    /// starts, for a matcher that ran before it: WebKit runs a document's
    /// scripts world by world, in no order it promises.
    nonisolated static let page = """
    (function () {
      var made = window.browser, runtime = made && made.runtime;
      if (!runtime || typeof runtime.sendMessage !== 'function') return;
      // The extensions that list this page: the only ones it can reach.
      var reached = [], named = false;
      var chromeRuntime = {
        sendMessage: function (id, message, options, callback) {
          if (typeof options === 'function') { callback = options; options = undefined; }
          var sent = reached.indexOf(id) < 0
            ? Promise.reject(new Error('Could not establish connection. Receiving end does not exist.'))
            : options === undefined ? runtime.sendMessage(id, message) : runtime.sendMessage(id, message, options);
          if (typeof callback !== 'function') return sent;
          Promise.resolve(sent).then(function (reply) { callback(reply); }, function (error) {
            chromeRuntime.lastError = { message: String(error && error.message || error) };
            try { callback(); } finally { delete chromeRuntime.lastError; }
          });
        }
      };
      if (typeof runtime.connect === 'function') {
        chromeRuntime.connect = function () { return runtime.connect.apply(runtime, arguments); };
      }
      addEventListener('search-external', function (event) {
        event.stopImmediatePropagation();
        String(event.detail).split(' ').forEach(function (id) { if (id && reached.indexOf(id) < 0) reached.push(id); });
        if (named || typeof window.chrome !== 'undefined') return;
        named = true;
        try {
          Object.defineProperty(window, 'chrome', {
            value: { runtime: chromeRuntime }, configurable: true, writable: true, enumerable: false
          });
        } catch (e) {}
      }, true);
      dispatchEvent(new Event('search-external-ask'));
    })();
    """

    /// In Search's world, in every frame: which of these extensions list the
    /// page, said to the script above, now and whenever it asks. Nil with
    /// nothing listed.
    nonisolated static func matcher(for listings: [String: [String]]) -> String? {
        guard !listings.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: listings, options: .sortedKeys),
              let list = String(data: data, encoding: .utf8)
        else { return nil }
        return """
        (function (listings) {
          // Chrome's match patterns: scheme, host, then path. A host with a
          // port matches that port only; one without, any.
          var glob = function (text) {
            return new RegExp('^' + text.replace(/[.+?^${}()|[\\]\\\\]/g, '\\\\$&').replace(/\\*/g, '.*') + '$');
          };
          var listed = function (pattern) {
            var parts = /^(\\*|https?):\\/\\/([^\\/]+)(\\/.*)$/.exec(pattern);
            if (!parts) return false;
            var scheme = location.protocol.slice(0, -1);
            if (parts[1] === '*' ? scheme !== 'http' && scheme !== 'https' : parts[1] !== scheme) return false;
            var host = parts[2], port = '';
            var colon = host.lastIndexOf(':');
            if (colon > 0 && host.indexOf(']') < colon) { port = host.slice(colon + 1); host = host.slice(0, colon); }
            if (port && port !== '*' && port !== location.port) return false;
            var here = location.hostname;
            if (host.indexOf('*.') === 0) {
              var base = host.slice(2);
              if (base.indexOf('.') < 0) return false;
              if (here !== base && here.slice(-base.length - 1) !== '.' + base) return false;
            } else if (host !== here) return false;
            return glob(parts[3]).test(location.pathname + location.search);
          };
          var reached = Object.keys(listings).filter(function (id) { return listings[id].some(listed); });
          if (!reached.length) return;
          var tell = function () { dispatchEvent(new CustomEvent('search-external', { detail: reached.join(' ') })); };
          addEventListener('search-external-ask', tell, true);
          tell();
        })(\(list));
        """
    }

    /// For the page about to load, every extension of its profile loaded now.
    @available(macOS 15.4, *)
    @MainActor static func matcher(for owner: Extensions) -> String? { matcher(for: listings(for: owner)) }

    /// An extension about to load, said to the pages already up, before
    /// WebKit runs its scripts in them: one of those may put code in the
    /// page that looks for `chrome.runtime` as it starts.
    @available(macOS 15.4, *)
    @MainActor static func arriving(_ id: String, manifest: [String: Any], owner: Extensions) {
        let patterns = patterns(in: manifest)
        guard !patterns.isEmpty, let matcher = matcher(for: [id: patterns]) else { return }
        let tabs = Browsers.all.flatMap { $0.tabs + $0.parkedTabs + [$0.peekTab].compactMap { $0 } } + LittleWindow.all.map(\.tab)
        // Only its own profile's pages: another's never hear of it.
        for tab in tabs where tab.extensionOwner === owner {
            guard let web = tab.built, let controller = tab.contentController else { continue }
            give(matcher, to: web, controller)
        }
    }

    /// Both scripts into every frame of the page that is up, and into the
    /// document it may be on its way to (the next arming replaces them). A
    /// page that had them only gains the ids. WebKit's own way of running a
    /// content script in a page already open; without it, the top frame.
    @MainActor static func give(_ matcher: String, to web: WKWebView, _ controller: WKUserContentController) {
        for (source, world) in [(page, WKContentWorld.page), (matcher, Web.world)] {
            let script = WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
            if controller.responds(to: atOnce) {
                controller.perform(atOnce, with: script)
            } else {
                controller.addUserScript(script)
                web.evaluateJavaScript(source, in: nil, in: world)
            }
        }
    }

    private static let atOnce = NSSelectorFromString("_addUserScriptImmediately:")
}
