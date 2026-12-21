import Foundation
import WebKit

// A script of an extension's own, run in a page whose Content Security
// Policy refused it.
//
// In Chrome, a <script src="chrome-extension://<id>/file.js"> that a content
// script puts in a page loads whatever the page's policy says: the
// extension's own files are outside it. WebKit holds them to the page's
// policy, and YouTube's script-src names no extension — Language Reactor's
// and Ambient light's scripts never ran there, and nothing of theirs showed.
//
// The content script's shim notices its own script element refused and asks
// here, through a message handler that exists only in that extension's
// content-script world ("searchPageScript", in WebExtension-<id>): neither
// the page, nor the extension's own pages, nor another extension can reach
// it, and WebKit says which tab and frame the message came from. Run only if
// - the frame is a tab's top frame, the tab isn't held for a sign-in nor
//   on its way to another address, and the frame's document is an http(s)
//   page the extension has been granted;
// - the extension may run scripts there: it has `scripting`, or a content
//   script of its manifest is for that page;
// - the file is its own, a file inside its folder named by a normalized path
//   (no "." or ".." part, links resolved) that its manifest's
//   web_accessible_resources list for that page;
// then, in one evaluation in the page's own world, without a user gesture:
// first a check that the document there is still the one at that address
// (else nothing runs), then document.currentScript set to the element (the
// page's own descriptor put back in a microtask), then the file. Nothing
// else: no inline code, no other extension's file, no frame. Every refusal
// goes to the extension's error list.
//
// And such a script, however it came to run, is told where it is from
// (addresses, below). In the page's world WebKit gives an extension's
// address as webkit-masked-url://hidden/, to the extension's own script as
// well, and a bundle that finds its styles and chunks from
// document.currentScript.src (webpack's automatic public path) points them
// nowhere: FrankerFaceZ on Twitch (#228). Chrome gives the address to
// anyone. Here the element's own `src` gives it only while that element is
// the script running; the page reading the element gets what it got before.
// The file is one the manifest opens to that page, or it would not run
// there, so the page can fetch it by that address already: what a page
// that sets traps for the running script could now learn, the address of a
// file open to it, tells it nothing it couldn't ask for.
//
// And it finds a `window.chrome`, as on every page in Chrome. Backpack's
// looks for one to tell the extension from its phone app: with none it sent
// every call to an app that isn't there, and a site's Connect waited for
// ever (#1354). Only while that script is the one running: a `chrome` any
// site could see would tell it this is Chrome (see ExtensionExternal). It
// is empty, as Chrome's has no `runtime` on a page no extension lists, and a
// page that has a `chrome` keeps its own.

@available(macOS 15.4, *)
@MainActor
enum ExtensionPageScript {
    static let handlerName = "searchPageScript"

    /// Tokens already run, per extension: a request asked twice runs once.
    private static var ran = Set<String>()

    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    // MARK: - what may run

    /// The path as a list of decoded parts: no empty, "." or ".." part, no
    /// NUL, no backslash. Nil if it isn't one.
    nonisolated static func normalized(_ path: String) -> String? {
        guard let decoded = path.removingPercentEncoding else { return nil }
        var parts = decoded.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.first == "" { parts.removeFirst() }
        guard !parts.isEmpty, !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("\0") || $0.contains("\\") })
        else { return nil }
        return parts.joined(separator: "/")
    }

    /// Whether a manifest's web_accessible_resources let a page at `page`
    /// load `path` (normalized, relative). MV2's list of globs is for every
    /// page; MV3's entries each name the pages they are for.
    nonisolated static func accessible(_ path: String, to page: URL, manifest: [String: Any]) -> Bool {
        let entries = manifest["web_accessible_resources"] as? [Any] ?? []
        for entry in entries {
            if let glob = entry as? String {
                if globMatches(glob, path) { return true }
                continue
            }
            guard let entry = entry as? [String: Any],
                  let resources = entry["resources"] as? [String],
                  resources.contains(where: { globMatches($0, path) }) else { continue }
            if patterns(entry["matches"], cover: page) { return true }
        }
        return false
    }

    /// Whether any of these match patterns takes the page.
    nonisolated static func patterns(_ list: Any?, cover page: URL) -> Bool {
        for string in list as? [String] ?? [] {
            if string == "<all_urls>", ["http", "https"].contains(page.scheme?.lowercased() ?? "") { return true }
            if let pattern = try? WKWebExtension.MatchPattern(string: string), pattern.matches(page) { return true }
        }
        return false
    }

    /// May the extension put a script in this page at all: with `scripting`,
    /// or by a content script its manifest names for the page.
    nonisolated static func mayScript(_ page: URL, manifest: [String: Any], hasScripting: Bool) -> Bool {
        if hasScripting { return true }
        for entry in manifest["content_scripts"] as? [[String: Any]] ?? [] {
            if patterns(entry["matches"], cover: page), !patterns(entry["exclude_matches"], cover: page) { return true }
        }
        return false
    }

    /// Chrome's resource glob: `*` stands for anything, `/` included.
    nonisolated static func globMatches(_ glob: String, _ path: String) -> Bool {
        let trimmed = glob.hasPrefix("/") ? String(glob.dropFirst()) : glob
        let pattern = "^" + trimmed.split(separator: "*", omittingEmptySubsequences: false)
            .map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: ".*") + "$"
        return path.range(of: pattern, options: .regularExpression) != nil
    }

    /// The file a normalized path names inside the extension's folder,
    /// still inside once links are resolved, and a file.
    nonisolated static func file(_ relative: String, in folder: URL) -> URL? {
        let url = relative.split(separator: "/").reduce(folder) { $0.appendingPathComponent(String($1)) }
        guard let base = realpath(folder.path, nil) else { return nil }
        defer { free(base) }
        guard let real = realpath(url.path, nil) else { return nil }
        defer { free(real) }
        let inside = String(cString: base) + "/"
        var directory: ObjCBool = false
        guard String(cString: real).hasPrefix(inside),
              FileManager.default.fileExists(atPath: String(cString: real), isDirectory: &directory), !directory.boolValue
        else { return nil }
        return URL(fileURLWithPath: String(cString: real))
    }

    /// The address as `location.origin + location.pathname +
    /// location.search` reads it — what the evaluation's first line checks,
    /// with nothing of the page's (no String method it could replace).
    /// Nil for one that can't be put so; then nothing runs.
    nonisolated static func pageAddress(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parts.percentEncodedHost?.lowercased(), !host.isEmpty else { return nil }
        let port = parts.port.flatMap { ($0 == 80 && scheme == "http") || ($0 == 443 && scheme == "https") ? nil : ":\($0)" } ?? ""
        let path = parts.percentEncodedPath.isEmpty ? "/" : parts.percentEncodedPath
        let query = parts.percentEncodedQuery.flatMap { $0.isEmpty ? nil : "?" + $0 } ?? ""
        return scheme + "://" + host + port + path + query
    }

    /// The address without its fragment.
    nonisolated static func withoutFragment(_ url: URL) -> String {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        parts?.fragment = nil
        return parts?.url?.absoluteString ?? url.absoluteString
    }

    /// What is evaluated: the check, the element, then the file. A source
    /// that starts in strict mode keeps it: its "use strict" goes first.
    /// The element reads its `src` as `address` while the file runs, as it
    /// would loaded by WebKit (see addresses): put back with currentScript,
    /// and so is the `chrome` the file finds.
    nonisolated static func evaluation(source: String, expected: String, token: String, address: String = "") -> String {
        let strict = source.range(of: #"^\s*(?:(?://[^\n]*\n|/\*[\s\S]*?\*/)\s*)*(["'])use strict\1"#, options: .regularExpression) != nil
        let literal = { (text: String) in
            (try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes]))
                .flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) } ?? "\"\""
        }
        let quoted = literal(expected), from = literal(address)
        let name = "search-page-script-" + token
        return (strict ? "\"use strict\";" : "") + """
        (() => {
          if (location.origin + location.pathname + location.search !== \(quoted)) throw "\(movedMarker)";
          let element = null;
          const take = (event) => { element = event.target; };
          document.addEventListener("\(name)", take, true);
          document.dispatchEvent(new Event("\(name)-ask"));
          document.removeEventListener("\(name)", take, true);
          const saved = Object.getOwnPropertyDescriptor(document, "currentScript");
          const ours = element instanceof HTMLScriptElement && element.isConnected;
          const src = ours && Object.getOwnPropertyDescriptor(HTMLScriptElement.prototype, "src");
          const savedSrc = ours && Object.getOwnPropertyDescriptor(element, "src");
          const chrome = window.chrome === undefined ? {} : null;
          const savedChrome = chrome && Object.getOwnPropertyDescriptor(window, "chrome");
          queueMicrotask(() => {
            try {
              if (chrome && window.chrome === chrome) {
                if (savedChrome) Object.defineProperty(window, "chrome", savedChrome); else delete window.chrome;
              }
            } catch (e) {}
            try { if (saved) Object.defineProperty(document, "currentScript", saved); else delete document.currentScript; } catch (e) {}
            try { if (savedSrc) Object.defineProperty(element, "src", savedSrc); else if (src) delete element.src; } catch (e) {}
          });
          // Whether or not the element is still in the page: Backpack takes
          // its own out as soon as it is in.
          try { if (chrome) Object.defineProperty(window, "chrome", { configurable: true, writable: true, value: chrome }); } catch (e) {}
          if (ours) {
            try { Object.defineProperty(document, "currentScript", { configurable: true, get: () => element }); } catch (e) {}
            try {
              if (src && \(from)) Object.defineProperty(element, "src", { configurable: true, enumerable: true,
                get: () => \(from), set(value) { src.set.call(element, value); } });
            } catch (e) {}
          }
        })();
        """ + source + "\n;void 0"
    }

    nonisolated static let movedMarker = "search: the page has moved on"

    // MARK: - telling it its address

    /// In the page's own world, in every frame, before any of the page's
    /// scripts — so what it calls is WebKit's, whatever the page replaces
    /// later, and its listener is the first on the window, where every
    /// event starts: it stops the event there, and no listener of the
    /// page's hears an address. A content script's shim says the address on
    /// the element it has just put in the page (ExtensionShims, `tell`);
    /// the element then gets a `src` of its own that reads as the address
    /// while it is document.currentScript, as WebKit's own getter says, and
    /// as WebKit gives it otherwise. No prototype of the page's is changed.
    /// The page can say an address for a script of its own; it only fools
    /// itself, and the first said for an element stays.
    ///
    /// WebKit runs a document's scripts world by world, in no order it
    /// promises, so a content script that puts its script in as the document
    /// starts may have said so before this listens. It asks as it starts,
    /// and what went unheard is said again on the window: the address, then
    /// the element as a relatedTarget, since it may be out of the page by
    /// then (Backpack takes its own out at once).
    ///
    /// `window.chrome` is there from then until the last such script has
    /// loaded, failed or been refused, and reads as undefined to all but them.
    nonisolated static let addresses = """
    (() => {
      const apply = Reflect.apply, define = Object.defineProperty, page = document;
      const getter = (proto, name) => Object.getOwnPropertyDescriptor(proto, name).get;
      const current = getter(Document.prototype, "currentScript");
      const src = Object.getOwnPropertyDescriptor(HTMLScriptElement.prototype, "src");
      const target = getter(Event.prototype, "target"), detail = getter(CustomEvent.prototype, "detail");
      const related = getter(FocusEvent.prototype, "relatedTarget"), heard = Event.prototype.preventDefault;
      const stop = Event.prototype.stopImmediatePropagation, listen = EventTarget.prototype.addEventListener;
      const describe = Object.getOwnPropertyDescriptor, remove = Reflect.deleteProperty, view = window;
      const told = new WeakSet(), has = told.has, add = told.add;
      const chrome = {};
      let waiting = 0, late;
      const seen = () => {
        const script = apply(current, page, []);
        return script && apply(has, told, [script]) ? chrome : undefined;
      };
      const refused = "securitypolicyviolation", unlisten = EventTarget.prototype.removeEventListener;
      const policy = SecurityPolicyViolationEvent.prototype, blocked = getter(policy, "blockedURI"), kind = getter(policy, "disposition");
      const lend = (element, address) => {
        const there = describe(view, "chrome");
        if (there ? there.get !== seen : "chrome" in view) return;
        if (!there) define(view, "chrome", { __proto__: null, configurable: true, enumerable: false, get: seen,
          set(value) { define(view, "chrome", { __proto__: null, configurable: true, enumerable: true, writable: true, value }); } });
        waiting++;
        let done = false;
        const finish = () => {
          if (done) return;
          done = true;
          apply(unlisten, view, [refused, stopped, true]);
          if (--waiting) return;
          const left = describe(view, "chrome");
          if (left && left.get === seen) remove(view, "chrome");
        };
        // WebKit fires neither for one the page's policy refuses; the
        // browser runs that one itself, with a `chrome` of its own (evaluation).
        const stopped = (event) => {
          try { if (apply(kind, event, []) === "enforce" && apply(blocked, event, []) === address) finish(); } catch (e) {}
        };
        apply(listen, view, [refused, stopped, true]);
        apply(listen, element, ["load", finish]);
        apply(listen, element, ["error", finish]);
      };
      addEventListener("search-script-address", (event) => {
        apply(stop, event, []);
        apply(heard, event, []);
        let element, address;
        // Said again: the getter throws for any event but a FocusEvent.
        try { element = apply(related, event, []); } catch (e) {}
        // Not a script element, or not an event with a detail: nothing.
        try {
          if (element) address = late;
          else { element = apply(target, event, []); address = apply(detail, event, []); }
          if (element === view) { late = address; return; }
          apply(src.get, element, []);
        } catch (e) { return; }
        if (typeof address !== "string" || apply(has, told, [element])) return;
        apply(add, told, [element]);
        define(element, "src", { __proto__: null, configurable: true, enumerable: true,
          get() { return apply(current, page, []) === element ? address : apply(src.get, element, []); },
          set(value) { apply(src.set, element, [value]); } });
        lend(element, address);
      }, true);
      dispatchEvent(new Event("search-script-address-ask"));
    })();
    """

    // MARK: - the handler

    /// One per extension, in its content-script world (attached beside
    /// ExtensionWorkerRecovery's).
    final class Handler: NSObject, WKScriptMessageHandlerWithReply {
        let id: String
        let world: WKContentWorld

        init(id: String) {
            self.id = id
            world = .world(name: "WebExtension-" + id)
            super.init()
        }

        func attach(_ controller: WKUserContentController) {
            controller.addScriptMessageHandler(self, contentWorld: world, name: ExtensionPageScript.handlerName)
        }

        func detach(_ controller: WKUserContentController) {
            controller.removeScriptMessageHandler(forName: ExtensionPageScript.handlerName, contentWorld: world)
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping @MainActor (Any?, String?) -> Void) {
            let body = message.body as? [String: Any] ?? [:]
            let path = body["path"] as? String ?? "", token = body["token"] as? String ?? ""
            let id = self.id
            Task { @MainActor in
                do {
                    let ran = try await ExtensionPageScript.run(path: path, token: token, from: message, extension: id)
                    replyHandler(["ran": ran], nil)
                } catch {
                    Extensions.owner(of: message.webView)?.noteError("page script \(String(path.prefix(200))) not run — \(error.localizedDescription)", for: id)
                    replyHandler(["ran": false], nil)
                }
            }
        }
    }

    // MARK: - running it

    static func run(path: String, token: String, from message: WKScriptMessage, extension id: String) async throws -> Bool {
        guard let owner = Extensions.owner(of: message.webView), let context = owner.contexts[id], context.isLoaded else { throw Refused(why: "the extension isn't loaded") }
        guard message.frameInfo.isMainFrame else { throw Refused(why: "only a tab's top frame is supported") }
        guard let web = message.webView,
              let tab = owner.browsers.lazy.flatMap({ $0.tabs }).first(where: { $0.built === web }) else {
            throw Refused(why: "not asked from a tab")
        }
        guard !tab.shy || context.hasAccessToPrivateData else { throw Refused(why: "it isn't let into private tabs") }
        guard tab.held == nil else { throw Refused(why: "the tab is held for a sign-in") }
        // The document the content script is in, as WebKit has it. A tab
        // still loading (content scripts run while it does) must be loading
        // that same document, not another address it is on its way to; and
        // the check the evaluation starts with holds it to that document as
        // it runs, whatever has happened since.
        guard let page = message.frameInfo.request.url, let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw Refused(why: "the frame isn't showing a web page")
        }
        guard let shown = web.url, withoutFragment(shown) == withoutFragment(page) else {
            throw Refused(why: web.isLoading ? "the tab is on its way to another page" : "the frame isn't the page the tab shows")
        }
        guard token.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else { throw Refused(why: "malformed request") }
        let key = id + ":" + token
        guard !ran.contains(key) else { return true }
        let status = context.permissionStatus(for: page)
        guard status == .grantedExplicitly || status == .grantedImplicitly else { throw Refused(why: "the extension hasn't been granted this site") }
        let manifest = context.webExtension.manifest
        let scripting = context.permissionStatus(for: WKWebExtension.Permission.scripting)
        guard mayScript(page, manifest: manifest, hasScripting: scripting == .grantedExplicitly || scripting == .grantedImplicitly) else {
            throw Refused(why: "it has neither scripting nor a content script for this site")
        }
        guard let relative = normalized(path) else { throw Refused(why: "not a plain path") }
        guard accessible(relative, to: page, manifest: manifest) else {
            throw Refused(why: "not among the manifest's web_accessible_resources for this site")
        }
        guard let url = file(relative, in: owner.package(id)),
              let source = try? String(contentsOf: url, encoding: .utf8) else { throw Refused(why: "no such file in the extension") }
        // Without a user gesture: a page given one could open windows and
        // play sound as though you had clicked.
        let evaluate = NSSelectorFromString("_evaluateJavaScript:withSourceURL:inFrame:inContentWorld:withUserGesture:completionHandler:")
        guard web.responds(to: evaluate) else { throw Refused(why: "this version of WebKit can't run it without a user gesture") }
        ran.insert(key)
        if ran.count > 1000 { ran.removeAll() }
        guard let expected = pageAddress(page) else { throw Refused(why: "the page's address can't be checked") }
        let address = URL(string: "\(Extensions.scheme)://\(id)/\(relative)")
        let script = evaluation(source: source, expected: expected, token: token, address: address?.absoluteString ?? "")
        typealias Evaluate = @convention(c) (AnyObject, Selector, NSString, NSURL?, WKFrameInfo?, WKContentWorld, Bool,
                                             @escaping @convention(block) (Any?, Error?) -> Void) -> Void
        let call = unsafeBitCast(web.method(for: evaluate), to: Evaluate.self)
        let error: Error? = await withCheckedContinuation { done in
            call(web, evaluate, script as NSString, address as NSURL?, nil, .page, false) { _, error in done.resume(returning: error) }
        }
        // The check refused it: another document is there now. Anything
        // else the script threw is the script's own, as a loaded script that
        // throws still fires load.
        if let error = error as NSError?,
           (error.userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription).contains(movedMarker) {
            ran.remove(key)
            throw Refused(why: "the page has moved on")
        }
        return true
    }
}
