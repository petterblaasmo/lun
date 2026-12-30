import WebKit

// What the page says about itself that a browser has to know: where the
// keyboard is, whether it is about to take the screen, and whether there is a
// sign-in on it — and when one has just been sent, so the password can be
// offered a place in the keychain.
//
// Filling goes through the field's own setter and fires the events a keystroke
// would. Assigning to .value behind a framework's back leaves it thinking the
// box is still empty, which is a sign-in button that stays grey.

final class FormRelay: NSObject, WKScriptMessageHandler {
    static let name = "officeForms"

    /// Fill in your contact details is on (Prefs.fillsContacts): the form
    /// script looks at boxes for your card. Off, it doesn't, and costs the
    /// pages nothing.
    @MainActor static var contacts = false
    /// Said to a page, before its own scripts, with that on; and to the
    /// pages up when it changes.
    static let contactsOn = "window.__officeContacts = true;"
    static func contacts(_ on: Bool) -> String { "window.__officeContacts = \(on);" }
    /// Cards and addresses saved in Lun is on (Prefs.fillsCards): the
    /// form script looks at boxes for a card (CardRelay.core). Off, it
    /// doesn't, and costs the pages nothing.
    @MainActor static var cards = false

    weak var tab: Tab?

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard let body = message.body as? [String: Any],
              let kind = body["kind"] as? String
        else { return }
        MainActor.assumeIsolated {
            // A frame only ever says where the caret is, and only a frame of
            // the page's own origin, or a sign-in frame of the page's own
            // site (the script runs in no other). Anything else from a
            // frame — a sign-in sent, a full screen — is not its to say,
            // and is dropped.
            if !message.frameInfo.isMainFrame {
                guard kind == "focus" else { return }
                let origin = message.frameInfo.securityOrigin
                if !Self.sameOrigin(origin, as: tab?.pageAddress) {
                    guard Self.sameSite(scheme: origin.protocol, host: origin.host, as: tab?.pageAddress) else { return }
                    tab?.signInFrameFocus(message.frameInfo, body: body)
                    return
                }
            }
            switch kind {
            case "cardSent":
                // A form went out from the page with a card typed in, or a
                // payment frame's card may be (Tab.cardSent asks it).
                tab?.cardSent(body["card"] as? [String: Any])
            case "form":
                tab?.foundSignIn()
            case "submit":
                tab?.sentSignIn(
                    user: body["user"] as? String ?? "",
                    password: body["password"] as? String ?? ""
                )
            case "name":
                tab?.gaveName(body["user"] as? String ?? "")
            case "settled":
                tab?.settleSignIn(navigated: false)
            case "focus":
                // Set only when it changes: every assignment to a published
                // value redraws whatever watches the tab, same value or not.
                let typing = body["typing"] as? Bool ?? false
                if tab?.typing != typing { tab?.typing = typing }
                // Which sign-in box the caret is in, and where it sits on the
                // page — so a list of accounts can hang from it.
                // A box of a name and password, or one the page marks for
                // passkeys alone ("webauthn"), which takes no password.
                tab?.fieldFrameHost = message.frameInfo.isMainFrame ? nil : message.frameInfo.securityOrigin.host
                // The page's own word: the box with the caret is here, not in
                // a payment frame of another origin (CardRelay).
                let card = body["card"] as? String
                if body["rect"] is [String: Double] || card != nil {
                    tab?.cardFrameLeft()
                    tab?.signInFrameLeft()
                }
                // A payment or sign-in frame has the caret: the page's
                // "nothing here" is about the frame's element, and isn't heard.
                if !(body["rect"] is [String: Double]), tab?.cardFrameFocused == true || tab?.signInFrameFocused == true {
                    let typing = body["typing"] as? Bool ?? false
                    if tab?.typing != typing { tab?.typing = typing }
                    break
                }
                tab?.fieldFrame = card != nil ? message.frameInfo : nil
                if let rect = body["rect"] as? [String: Double],
                   let x = rect["x"], let y = rect["y"], let w = rect["w"], let h = rect["h"] {
                    // `wide`: a box that is clearly a sign-in's, offered the
                    // accounts of the site's other hosts too; otherwise only
                    // those kept for this very host.
                    // `code`: a box for a verification code, not a sign-in's;
                    // `wide` then means it says so, rather than a guess.
                    // A box for a detail of your own: what hangs from it is
                    // your card in Contacts, not an account.
                    // A box for a new password, in the page itself alone.
                    let new = message.frameInfo.isMainFrame ? (body["generate"] as? [String: Any]).flatMap(Self.newPassword) : nil
                    tab?.fieldFocused(CGRect(x: x, y: y, width: w, height: h), passwords: body["passwords"] as? Bool ?? true,
                                      name: body["name"] as? Bool ?? false, wide: body["wide"] as? Bool ?? true,
                                      code: body["code"] as? Bool ?? false, typed: body["typed"] as? String ?? "",
                                      fill: new.map { .generate($0) } ?? card.map { .card($0, box: body["box"] as? Int ?? 0) }
                                        ?? (body["contact"] as? String).map { .contact($0, box: body["box"] as? Int ?? 0) })
                } else {
                    tab?.fieldFocused(nil)
                }
            case "fullscreen":
                // Late, the page's word (see immersed() below): WebKit's
                // state has said it already. A "going" still on its way when
                // WebKit started to give the page back is stale.
                let on = body["on"] as? Bool ?? false
                if on, tab?.built?.fullscreenState == .exitingFullscreen { break }
                if tab?.immersed != on { tab?.immersed = on }
            default:
                break
            }
        }
    }

    nonisolated static func newPassword(_ said: [String: Any]) -> NewPasswordBox? {
        guard let id = said["id"] as? String, !id.isEmpty else { return nil }
        return NewPasswordBox(id: id, rules: (said["rules"] as? String).map { String($0.prefix(1000)) },
                              minLength: said["min"] as? Int, maxLength: said["max"] as? Int)
    }

    /// Whether a frame's origin is the page's own: scheme, host and port,
    /// a port left out standing for the scheme's own.
    nonisolated static func sameOrigin(_ origin: WKSecurityOrigin, as page: URL?) -> Bool {
        sameOrigin(scheme: origin.protocol, host: origin.host, port: origin.port, as: page)
    }

    /// Whether a frame of another origin may hang the page's sign-in list
    /// from its boxes: an https frame of an https page on the same site
    /// (registrable domain), as App Store Connect's page puts Apple's
    /// sign-in from idmsa.apple.com in a frame (#1364). A frame of any
    /// other site is never looked at.
    nonisolated static func sameSite(scheme: String, host: String, as page: URL?,
                                     isSuffix: ((String) -> Bool)? = Passkeys.publicSuffix.map { test in { test($0 as CFString) } })
        -> Bool {
        guard scheme.lowercased() == "https", page?.scheme?.lowercased() == "https",
              let pageHost = page?.host()?.lowercased(), !pageHost.isEmpty, !host.isEmpty
        else { return false }
        return Registrable.sameSite(host, pageHost, isSuffix: isSuffix)
    }

    nonisolated static func sameOrigin(scheme: String, host: String, port: Int, as page: URL?) -> Bool {
        guard let page, let pageScheme = page.scheme?.lowercased(), let pageHost = page.host()?.lowercased(),
              !pageHost.isEmpty
        else { return false }
        let scheme = scheme.lowercased()
        func plain(_ host: String) -> String { host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }
        func usual(_ port: Int?) -> Int {
            guard let port, port != 0 else { return 0 }
            return (scheme == "http" && port == 80) || (scheme == "https" && port == 443) ? 0 : port
        }
        return scheme == pageScheme && plain(host) == plain(pageHost) && usual(port) == usual(page.port)
    }

    /// Whether sites are offered passkeys here (Settings › Passwords).
    ///
    /// A build without Apple's browser entitlement can't do them: WebKit then
    /// answers isUserVerifyingPlatformAuthenticatorAvailable() with false,
    /// yet the API object exists, so sites offer the passkey path and strand
    /// you there. Told there are none, they go straight to the password
    /// (see withoutPasskeys). Signed with the entitlement, as releases are,
    /// this is on, and Search carries out the sites' requests itself (see
    /// Passkeys.swift).
    ///
    /// Held here, not read from the store: a build of your own running beside
    /// a release shares the store, and its first run writes passkeys off into
    /// it, which would take them from the release's new pages while its
    /// switch still says on. Preferences sets it from the switch before the
    /// first page, and so does every flip of the switch.
    static var passkeysOffered = false

    /// The passkey object stays, and says there are none here, as Safari's
    /// does on a Mac with nothing to sign in with: isConditionalMediation
    /// Available() and isUserVerifyingPlatformAuthenticatorAvailable() are
    /// false, getClientCapabilities() offers none, and a passkey asked for
    /// or made is refused at once (NotAllowedError), under the name field
    /// too. Sites take that to mean the password. navigator.credentials
    /// keeps its other half — stored passwords, identities — untouched.
    ///
    /// It used to be taken away, its name left on the window with nothing
    /// in it: a site that looks for a method on it (X's sign-in asks
    /// `'isUserVerifyingPlatformAuthenticatorAvailable' in
    /// window.PublicKeyCredential`) threw there and never went on to the
    /// password, and a request under the field never ended.
    ///
    /// Unless an extension answers passkey requests itself — a password
    /// manager with your passkeys in it, as 1Password is. It puts its own get
    /// and create on navigator.credentials, and reaches for the passkey object
    /// from its own script as it does; from then on sites hear WebKit's own
    /// answers to those questions, or the extension's where it gives its own,
    /// and the extension is the one they ask. Whatever it leaves to the
    /// browser is refused at once, as if you had said no, where WebKit would
    /// try and fail.
    ///
    /// Save for a security key. Where Search's own handling stands ahead of
    /// this (PasskeyRelay.keysOnly, in a build that can reach a key), a
    /// request only a key answers goes to it: a sign-in naming a key over
    /// USB, NFC or Bluetooth, or a key to be made on one. Search's side asks
    /// the same of it again (Passkeys.forSecurityKey) and offers the key
    /// alone, never the Mac's passkeys.
    static let withoutPasskeys = """
    (function () {
      var real = window.PublicKeyCredential;
      if (!real) return;
      var claimed = false;
      function answered() {
        if (claimed) return true;
        try {
          if (navigator.credentials && Object.getOwnPropertyDescriptor(navigator.credentials, 'get')) claimed = true;
          else if ((new Error().stack || '').indexOf('-extension://') >= 0) claimed = true;
        } catch (e) {}
        return claimed;
      }
      function refused() { return new DOMException('The operation either timed out or was not allowed.', 'NotAllowedError'); }
      // Methods, not arrow functions: their names and lengths are WebKit's.
      var none = {
        isConditionalMediationAvailable() { return Promise.resolve(false); },
        isUserVerifyingPlatformAuthenticatorAvailable() { return Promise.resolve(false); },
        getClientCapabilities() {
          var native = none.native.getClientCapabilities;
          return Promise.resolve(native ? native.call(real) : {}).then(function (caps) {
            var told = {};
            Object.keys(caps || {}).forEach(function (key) { told[key] = caps[key]; });
            ['conditionalCreate', 'conditionalGet', 'hybridTransport', 'passkeyPlatformAuthenticator',
             'userVerifyingPlatformAuthenticator'].forEach(function (key) { told[key] = false; });
            return told;
          });
        },
        native: {}
      };
      ['isConditionalMediationAvailable', 'isUserVerifyingPlatformAuthenticatorAvailable', 'getClientCapabilities'].forEach(function (name) {
        var native = real[name];
        if (typeof native !== 'function') return;
        none.native[name] = native;
        var ours = none[name];
        var wrapped = { [name]() { return answered() ? native.apply(this, arguments) : ours.apply(this, arguments); } }[name];
        try { Object.defineProperty(real, name, { configurable: true, writable: true, enumerable: true, value: wrapped }); } catch (e) {}
      });
      var proto = CredentialsContainer.prototype;
      // Search's own handling, if it stands ahead of this: then `native` is it.
      var relayed = !!proto[Symbol.for('search.passkeys')];
      function forKey(name, options) {
        var pk = options.publicKey;
        if (name === 'create') return !!(pk.authenticatorSelection && pk.authenticatorSelection.authenticatorAttachment === 'cross-platform');
        if (options.mediation === 'conditional') return false;
        return Array.prototype.some.call(pk.allowCredentials || [], function (c) {
          return Array.prototype.some.call((c && c.transports) || [], function (t) { return t === 'usb' || t === 'nfc' || t === 'ble'; });
        });
      }
      ['get', 'create'].forEach(function (name) {
        var native = proto[name];
        try {
          Object.defineProperty(proto, name, {
            configurable: true, writable: true,
            value: { [name](options) {
              if (!options || !options.publicKey) return native.apply(this, arguments);
              var signal = options.signal;
              if (signal && signal.aborted) return Promise.reject(signal.reason || new DOMException('The operation was aborted.', 'AbortError'));
              try { if (relayed && forKey(name, options)) return native.apply(this, arguments); } catch (e) {}
              return Promise.reject(refused());
            } }[name]
          });
        } catch (e) {}
      });
    })();
    """

    static let script = """
    (function () {
      // Search's own forms object carries this; a page's frame named
      // "__officeForms" is reachable by that name too, and doesn't.
      var mark = Symbol.for('search.forms');
      try { if (window.__officeForms && window.__officeForms[mark] === true) return; } catch (err) {}
      // A frame runs this only when it is of the page's own origin, and so
      // is every frame between it and the page: a sign-in a portal puts in
      // a frame of its own is offered the page's accounts there, and the
      // page's fill reaches it (inFrame). A frame of anywhere else is never
      // looked at, offered anything or filled. A frame only hangs the list
      // from its boxes: what a sign-in sends is the page's to watch.
      //
      // Save for a sign-in frame of the page's own site (`remote`): an
      // https frame right under an https page, both under one domain, as
      // App Store Connect puts Apple's sign-in from idmsa.apple.com in a
      // frame. It hangs the list from its sign-in boxes alone, and is
      // filled by the browser in its own frame (Tab.signInFrame). The
      // domain is only roughly matched here, to keep the script out of
      // other sites' frames; FormRelay.sameSite decides.
      var framed = window !== window.top;
      var remote = false;
      if (framed) {
        try {
          for (var w = window; w !== w.top; w = w.parent) {
            if (!w.frameElement || w.location.origin !== w.parent.location.origin) throw 0;
          }
        } catch (err) {
          try {
            var ancestors = location.ancestorOrigins;
            if (location.protocol !== 'https:' || window.parent !== window.top || !ancestors || ancestors.length !== 1) return;
            var parentSite = new URL(ancestors[0]);
            var tail = function (host) { return host.toLowerCase().split('.').slice(-2).join('.'); };
            if (parentSite.protocol !== 'https:' || parentSite.hostname.indexOf('.') < 0 || tail(parentSite.hostname) !== tail(location.hostname)) return;
            remote = true;
          } catch (e) { return; }
        }
      }

      // Fields that hold a secret, kept in Search's own world where no page
      // reaches: a password box from the moment it is focused or typed in,
      // and every box Search fills with a password or a code. A coding
      // agent's reads, checks and pictures (PageScripts, AgentControl)
      // keep their values back for good, even after a "show password"
      // button turns one into a text box.
      var secrets = globalThis.__searchSecrets || (globalThis.__searchSecrets = new WeakSet());
      // `kept`: something was ever added, so the swap watch below is
      // wanted. A WeakSet has no size to ask; PageHands marks it the same
      // way, and may have before this script ran.
      function keepSecret(box) { try { if (box) { secrets.add(box); secrets.kept = true; watchSwaps(); } } catch (e) {} }
      // A password box, or a text box that says it takes the password (a
      // page that draws its own dots, or a "show password" left on).
      function passwordBox(el) {
        if (!el || el.tagName !== 'INPUT') return false;
        var kind = (el.type || '').toLowerCase();
        return kind === 'password' || (kind === 'text' && /(^|\\s)current-password(\\s|$)/i.test(el.getAttribute('autocomplete') || ''));
      }
      // A password box a password can be put in: a text box only while it
      // draws dots over what is typed (-webkit-text-security), so a fill
      // never shows the password in clear text.
      function maskedBox(el) {
        if (!passwordBox(el)) return false;
        if ((el.type || '').toLowerCase() === 'password') return true;
        try {
          var s = getComputedStyle(el);
          var mask = s.webkitTextSecurity || s.getPropertyValue('-webkit-text-security') || 'none';
          return mask !== 'none';
        } catch (e) { return false; }
      }
      // A box there to see and type in, asked of the boxes a sign-in could
      // be filled into: a few pixels each way at least, not faded to
      // nothing, hidden or clipped away, and somewhere on the page rather
      // than far off past its edges. A box kept out of sight ahead of the
      // real one, to catch robots or a password, is passed over.
      function shown(el) {
        var r = el.getBoundingClientRect();
        if (r.width < 4 || r.height < 4) return false;
        var doc = document.documentElement, x = window.scrollX, y = window.scrollY;
        if (r.right + x <= 0 || r.bottom + y <= 0
            || r.left + x >= Math.max(doc.scrollWidth, doc.clientWidth)
            || r.top + y >= Math.max(doc.scrollHeight, doc.clientHeight)) return false;
        try {
          if (el.checkVisibility && !el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) return false;
        } catch (e) {}
        for (var up = el, i = 0; up && up.nodeType === 1 && i < 12; up = up.parentElement || (up.getRootNode && up.getRootNode().host), i++) {
          var s = getComputedStyle(up);
          if (!(parseFloat(s.opacity) > 0)) return false;
          if (up === el && s.visibility !== 'visible') return false;
          if (/inset\\(\\s*(50|100)%|circle\\(\\s*0|polygon\\(\\s*0(px)?\\s+0(px)?\\s*\\)/.test(s.clipPath || '')) return false;
          var clip = /^rect\\((.*)\\)$/.exec(s.clip || '');
          if (clip && (s.position === 'absolute' || s.position === 'fixed')) {
            var edge = clip[1].split(/[\\s,]+/).map(parseFloat);
            if (edge.length === 4 && edge.every(isFinite) && (edge[1] - edge[3] < 4 || edge[2] - edge[0] < 4)) return false;
          }
          if (up !== el && (s.overflowX !== 'visible' || s.overflowY !== 'visible')) {
            var b = up.getBoundingClientRect();
            if (b.width < 4 || b.height < 4) return false;
          }
        }
        return true;
      }
      var passwordBoxes = 'input[type="password"], input[autocomplete~="current-password" i]';
      // The box the caret is in, inside open shadow roots too: from out
      // here, the active element is only their host.
      function active() {
        var a = document.activeElement;
        for (var i = 0; a && a.shadowRoot && a.shadowRoot.activeElement && i < 32; i++) a = a.shadowRoot.activeElement;
        return a;
      }
      // Every box on the page in its order, those in open shadow roots
      // where their host is: web components (a design system's inputs,
      // a sign-in widget) keep theirs there. Only looked through for a box
      // in a shadow root.
      function deepInputs() {
        var out = [];
        (function walk(root, depth) {
          var all = root.querySelectorAll('*');
          for (var i = 0; i < all.length; i++) {
            if (all[i].tagName === 'INPUT') out.push(all[i]);
            if (all[i].shadowRoot && depth < 8) walk(all[i].shadowRoot, depth + 1);
          }
        })(document, 0);
        return out;
      }
      // Password boxes something typed or filled into: a keystroke, a
      // paste, a password manager or Search's own fill all say so with an
      // input or a change. Only their passwords are offered a place in the
      // keychain. A box the page filled by itself — a masked key or secret
      // shown on a dashboard — never is, whatever button is pressed near it.
      var touched = new WeakSet(), lastTyped = weakly(null);
      // The box its name is in, and how long the password typed is.
      var typedFor = weakly(null), typedLong = 0;
      function touch(box) {
        try {
          if (!box) return;
          touched.add(box);
          typedLong = box.value.length;
          if (box === lastTyped()) return;
          lastTyped = weakly(box);
          var both = framed ? null : pair(box);
          typedFor = weakly(both && both.pass === box ? both.user : null);
        } catch (e) {}
      }
      // A box remembered from one moment to the next is held weakly: one
      // held here outlived the form it was sent with, words and all, and
      // the page counted as holding something typed for good (PageDrafts).
      // Null for no box, undefined for one that is gone.
      function weakly(box) {
        var ref = box ? new WeakRef(box) : null;
        return function () { return ref && ref.deref(); };
      }
      // The box itself, inside an open shadow root too: the event's target
      // is only its host from out here. The path is asked for only then:
      // made for every input event, it cost the page's own work. A target
      // with no open shadow root is the path's first step anyway.
      function boxOf(e) {
        var t = e.target;
        if (!t || !t.shadowRoot || !e.composedPath) return t;
        return e.composedPath()[0] || t;
      }
      ['focusin', 'input', 'change'].forEach(function (kind) {
        document.addEventListener(kind, function (e) {
          var box = boxOf(e);
          if (passwordBox(box)) { if (kind !== 'focusin') touch(box); return keepSecret(box); }
          // A code typed in by hand: a one-time-code box, or one of a row
          // of one-character boxes.
          if (kind !== 'focusin' && box && box.tagName === 'INPUT') {
            try { if ((box.getAttribute('autocomplete') || '').indexOf('one-time-code') >= 0 || saysCode(box) || cells(box)) keepSecret(box); } catch (err) {}
          }
        }, true);
      });
      // A "show password" that swaps the box for a new one holding the
      // same value: the new one is as secret as the one it replaced.
      //
      // Watched only from the first secret on, in this frame or seen by
      // PageHands (__searchWatchSwaps): before that, no box that goes away
      // holds anything to carry over. Watching every change to every page
      // and frame cost the page's own work dearly (Speedometer, #515).
      var swaps = null;
      function watchSwaps() {
        if (swaps) return;
        try {
        swaps = new MutationObserver(function (changes) {
          var gone = [], came = [];
          function inputs(node, into) {
            if (!node || node.nodeType !== 1) return;
            if (node.tagName === 'INPUT' || node.tagName === 'TEXTAREA') into.push(node);
            if (node.querySelectorAll) Array.prototype.push.apply(into, node.querySelectorAll('input, textarea'));
          }
          // What went first: what came is only wanted if a secret went.
          changes.forEach(function (c) {
            Array.prototype.forEach.call(c.removedNodes, function (n) { inputs(n, gone); });
          });
          var held = gone.filter(function (b) { return secrets.has(b) && b.value; }).map(function (b) { return b.value; });
          if (!held.length) return;
          changes.forEach(function (c) {
            Array.prototype.forEach.call(c.addedNodes, function (n) { inputs(n, came); });
          });
          var typed = gone.filter(function (b) { return touched.has(b) && b.value; }).map(function (b) { return b.value; });
          came.forEach(function (b) {
            if (held.indexOf(b.value) >= 0) keepSecret(b);
            if (typed.indexOf(b.value) >= 0) touch(b);
          });
        });
        swaps.observe(document, { childList: true, subtree: true });
        } catch (err) {}
      }
      globalThis.__searchWatchSwaps = watchSwaps;
      if (secrets.kept) watchSwaps();
      // After `swaps` is set above: keepSecret starts the watch.
      Array.prototype.forEach.call(document.querySelectorAll('input[type="password"]'), keepSecret);

      // The password box, and the last box before it that could hold a name.
      // `near`, the box the caret is in: the password box it is, or the
      // first after it in its form, or else on the page. Without it, or
      // with nothing to go by, the first password box to see on the page —
      // which on a page with a sign-up form above the sign-in, or a box
      // kept out of sight ahead of the real one, is not the sign-in's.
      function pair(near) {
        var root = near && near.getRootNode ? near.getRootNode() : document;
        var shadowed = root !== document && root.nodeType === 11;
        function seenBox(b) { return maskedBox(b) && shown(b); }
        var boxes = Array.prototype.filter.call((shadowed ? root : document).querySelectorAll(passwordBoxes), seenBox);
        if (shadowed && !boxes.length) boxes = deepInputs().filter(seenBox);
        if (!boxes.length) return null;
        var pass = boxes[0];
        if (near && boxes.indexOf(near) >= 0) {
          pass = near;
        } else if (near && near.tagName === 'INPUT') {
          var form = formOf(near);
          var mine = form ? boxes.filter(function (b) { return formOf(b) === form; }) : boxes;
          var after = mine.filter(function (b) { return near.compareDocumentPosition(b) === Node.DOCUMENT_POSITION_FOLLOWING; });
          if (after.length) pass = after[0];
          else if (form && mine.length) pass = mine[0];
        }
        var scope = formOf(pass);
        var all = scope ? scope.querySelectorAll('input')
          : pass.getRootNode() === document ? document.querySelectorAll('input') : deepInputs();
        var user = null, blind = blanket(pass);
        for (var i = 0; i < all.length; i++) {
          if (all[i] === pass) break;
          if (couldBeName(all[i], !scope, blind)) user = all[i];
        }
        return { user: user, pass: pass };
      }
      // A box a sign-in's name could be in: one to type text, an address
      // or a phone number into, that is there to see and to type in. Not a
      // list's picker, a page size, a search or a code: a dashboard's
      // "40 items" was offered as the name. One marked autocomplete=
      // "username" or "email" is, even hidden or read-only, as the name a
      // password step keeps out of sight for password managers. With no
      // form around the password, any box on the page comes before it, so
      // only one that says it takes a name counts. `blind`: the page marks
      // every box new-password (blanket, below), so a name box saying so
      // counts, form or not.
      function couldBeName(el, loose, blind) {
        var kind = (el.type || 'text').toLowerCase();
        if (kind !== 'text' && kind !== 'email' && kind !== 'tel') return false;
        if (passwordBox(el)) return false;
        if (vouched(el) && !elsewhere(el)) return true;
        if (el.disabled || el.readOnly || el.getAttribute('aria-hidden') === 'true') return false;
        if (!shown(el)) return false;
        var off = !!blind && sayNothing(el);
        return !aside(el) && !elsewhere(el, off) && (off || !loose || claimsName(el));
      }
      // A page that turns password managers off by marking every box
      // autocomplete="new-password", the box for the name too: an app
      // framework's sign-in (an airline crew portal's, idea 1169) with no
      // form, no names and a placeholder alone. A box to type a name in that
      // says new-password, and is not a password shown in clear, says
      // nothing; nor then does the one password box after it, the only one
      // in its form (or on the page): a sign-up asks for the name with its
      // own hint and, often, for the password twice.
      function sayNothing(el) {
        if (!el || el.tagName !== 'INPUT' || passwordBox(el) || el.disabled || el.readOnly) return false;
        var kind = (el.type || 'text').toLowerCase();
        if (kind !== 'text' && kind !== 'email' && kind !== 'tel') return false;
        return tokens(el).indexOf('new-password') >= 0
          && !/pass|pwd|mot de passe|contrase|kennwort|wachtwoord|senha|parol|adgangskode|kodeord|l[o\\u00f6]senord/.test(words(el));
      }
      function blanket(pass) {
        if (!pass || tokens(pass).indexOf('new-password') < 0) return false;
        var within = formOf(pass) || (pass.getRootNode ? pass.getRootNode() : document);
        var boxes = Array.prototype.filter.call(within.querySelectorAll(passwordBoxes), function (b) { return maskedBox(b) && shown(b); });
        if (boxes.length !== 1 || boxes[0] !== pass) return false;
        var all = within.querySelectorAll('input');
        for (var i = 0; i < all.length && all[i] !== pass; i++) {
          if (sayNothing(all[i]) && shown(all[i])) return true;
        }
        return false;
      }

      // Which boxes a saved account is offered in. Strict on purpose, as
      // Safari's and Chrome's are: an account list under a project's name
      // or a message is noise, and a pick there types a login into a page
      // that never asked for one (#631).
      //
      // A password box, unless it is for a new password. A name box beside
      // a password, in its form or saying it is one. Or, with no password
      // box in sight — impots.gouv.fr, Google, Microsoft, Okta, which ask
      // for the name first — a box that says it takes a name, an address
      // or a phone number, alone in its form or nearly, and never one for
      // a search, a code, a title, a message or a checkout. Its page then
      // has to look like a sign-in's (its address, its form's, a button
      // labelled Next or Sign in) for the site's other hosts' accounts to
      // come; otherwise only accounts kept for this very host do (wide:
      // false).
      function texty(el) {
        if (!el || (el.tagName || '').toLowerCase() !== 'input' || el.disabled || el.readOnly) return false;
        var kind = (el.type || 'text').toLowerCase();
        if (['text', 'email', 'tel', 'number'].indexOf(kind) < 0) return false;
        var r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0;
      }
      function tokens(el) {
        return (el.getAttribute('autocomplete') || '').toLowerCase().split(/\\s+/).filter(Boolean);
      }
      // autocomplete says it is something else: a person's name, an
      // organisation, an address, a card, a code, a delivery's email.
      var foreign = /^(name|honorific-prefix|given-name|additional-name|family-name|honorific-suffix|nickname|organization|organization-title|one-time-code|new-password|street-address|postal-code|country|country-name|bday(-.*)?|sex|url|photo|language|impp|transaction-.*|cc-.*|address-.*|shipping|billing)$/;
      // `blind`: new-password, from a page marking every box so (blanket), is no sign.
      function elsewhere(el, blind) {
        return tokens(el).some(function (t) { return !(blind && t === 'new-password') && foreign.test(t); });
      }
      function vouched(el) {
        return tokens(el).some(function (t) { return /^(username|email|webauthn)$/.test(t); });
      }
      function labels(el) {
        var out = [];
        try { (el.labels || []).forEach(function (l) { out.push(l.textContent || ''); }); } catch (e) {}
        var by = el.getAttribute('aria-labelledby');
        if (by) by.split(/\\s+/).forEach(function (id) {
          var l = document.getElementById(id);
          if (l) out.push(l.textContent || '');
        });
        return out.join(' ').slice(0, 200);
      }
      function words(el) {
        return [el.name, el.id, el.getAttribute('aria-label'), el.getAttribute('placeholder'), labels(el)]
          .join(' ').toLowerCase();
      }
      function aside(el) {
        var said = words(el);
        if (/^(q|to|cc|bcc|subject)$/.test(((el.name || '') + '').toLowerCase()) || /^(q|to|cc|bcc|subject)$/.test((el.id || '').toLowerCase())) return true;
        if (/(^|[\\s_\\-\\[])title($|[\\s_\\-\\]])|query|search|recherche|suche|buscar|otp|otc|one-time|captcha|coupon|promo|voucher|gift|recipient|destinataire|comment|message|description|project|projet/.test(said) || asideNordic.test(said)) return true;
        if (/code/.test(said) || codeNordic.test(said)) { if (!namesUser(said)) return true; }
        return !!(el.closest && el.closest('[role="search"], [role="combobox"] input, form[role="search"]'))
          || (el.getAttribute('role') || '') === 'combobox' && !vouched(el);
      }
      // The same in Norwegian, Danish and Swedish: a code, a search, a
      // message, a subject, a comment, a description, a title, a recipient,
      // a gift card, a project, a review. Held to a word's edge where the
      // letters stand in other words too, and by hand: a regular
      // expression's own edge takes ø, å and ä for the end of a word. A code
      // ends its word (engangskode, postkod, koden), so the Danish for a
      // password, kodeord, isn't one. A search starts its word, so a visit
      // (besøk) isn't one, nor is an application (søknad) or whoever makes
      // it (søker). A message stands alone: an error (feilmelding) and a
      // text (tekstmelding) are said of a sign-in's own boxes.
      var codeNordic = /kode?n?(?![a-z\\u00df-\\u00ff])/;
      var asideNordic = /engangs|eng\\u00e5ngs|(^|[^a-z\\u00df-\\u00ff])(s(\\u00f8|\\u00f6|oe)[kg](?!nad|er|and|ende)|sok(e(felt|ord|tekst|boks)?)?(?![a-z\\u00df-\\u00ff])|melding(en|er)?(?![a-z\\u00df-\\u00ff])|meddel(else|ande)|beskj?ed|emne|\\u00e4mne|titt?el(?![a-z\\u00df-\\u00ff]))|kommentar|beskriv(else|ning)|overskrift|rubrik|mottak(er|are)|mottagar|modtager|gavekort|presentkort|kupong|prosjekt|projekt|anmeldelse/;
      // What a box says it takes: a name to sign in with, in a few languages.
      var who = /user|login|log-in|logon|e-?mail|courriel|correo|identifi|account|compte|cuenta|konto(?!r)|phone|mobile|portable|t[e\\u00e9]l[e\\u00e9]phone|benutzer|nutzer|anmelde|usuario|utente|utilizador|gebruiker|nom d.utilisateur|fiscal|(^|[\\s_\\-])spi($|[\\s_\\-])/;
      // The same in Norwegian, Danish and Swedish: a user, an email, a phone
      // number, a sign-in. Not a consumer (forbruker), nor the end of
      // "create-post" and "repost", nor mobility: "epost" and "mobil" start
      // their word, or come after what a box's id has before them.
      var whoNordic = /(?<!f[o\\u00f6]r)bru[gk][ea]r|anv[a\\u00e4]ndar|(^|[^a-z\\u00df-\\u00ff]|txt|input|login|bruker|bruger|kunde)(e[_\\-]?post(?!er|ing|ed)|mobil(?!it|is)|tlf)|mailadress|mejl|telefon|inn?logg|p[a\\u00e5]logg/;
      function saysWho(said) { return who.test(said) || whoNordic.test(said); }
      function claimsName(el) {
        return vouched(el) || (el.type || '').toLowerCase() === 'email' || saysWho(words(el)) || saysWho(caption(el));
      }
      // What is written just above or before a box that has no <label>, no
      // name and no placeholder, as an app's boxes are drawn (a div saying
      // "Email" over a bare input, idea 1031): the element before it, or
      // before its wrapper, when that is a few words with no box of its own.
      function caption(el) {
        var up = el;
        for (var i = 0; up && i < 3; i++, up = up.parentElement) {
          var before = up.previousElementSibling;
          if (!before) continue;
          if (before.matches('input, select, textarea, button') || before.querySelector('input, select, textarea, button')) return '';
          var said = (before.textContent || '').replace(/\\s+/g, ' ').trim();
          return said.length <= 40 ? said.toLowerCase() : '';
        }
        return '';
      }
      // A box that says user name outright. A broker's sign-in asks for
      // "Client Code/ User Name" in a box with no name of its own (upstream
      // #2831), a Norwegian one for "Brukernavn eller kundekode": the code
      // there is the client's, not one to check. Not a code sent to a user
      // name, nor a country's or a promotion's beside one.
      var codeSent = /(^|[^a-z])(sms|sent|sendt|skicka)/;
      var userName = /(user|login)[\\s_\\-]?(name|id)(?![a-z])|benutzername|nutzername|gebruikersnaam|nom d.utilisateur|nombre de usuario|nome (de )?(usu[a\\u00e1]rio|utilizador|utente)|(?<!f[o\\u00f6]r)bru[gk][ea]r[\\s_\\-]?(navn(et)?|namn(et)?|id)(?![a-z\\u00df-\\u00ff])|anv[a\\u00e4]ndar[\\s_\\-]?(namn(et)?|id)(?![a-z\\u00df-\\u00ff])/;
      function namesUser(said) {
        return userName.test(said) && !codeSent.test(said) && !codeWords.test(said) && !saysCodeAbroad(said) && !otherCode.test(said);
      }
      // A form, or a page, that is clearly about something else.
      var otherForm = /project|projet|title|titre|descri|comment|message|compose|reply|(?<!e-?mail[\\s_\\-]?)address|adresse|coupon|promo|newsletter|subscri|abonn|checkout|cart|basket|panier|shipping|billing|payment|paiement|search|contact|feedback|survey|invite|share/;
      var otherPage = /checkout|\\/cart|basket|panier|commande|payment|paiement|newsletter|subscribe|abonnement/;
      // The same in Norwegian, Danish and Swedish: a contact form's, a
      // newsletter's or a basket's "E-post" is no more a sign-in than its
      // "Email" is.
      var otherFormNordic = /kontakt|nyhe[td]sbrev|p(\\u00e5|aa?)melding|tilmelding|tilbakemelding|anm[a\\u00e4]lan|kommentar|meddel|beskj?ed|handle(kurv|vogn)|indk(\\u00f8|oe?)bskurv|varukorg|kundvagn|betaling|betalning|levering|leverans|(^|[^a-z\\u00df-\\u00ff])(s(\\u00f8|\\u00f6|oe)[kg](?!nad|er|and|ende)|sok(?![a-df-z]))|unders(\\u00f8|\\u00f6|oe?)[kg]|prosjekt|projekt|invita|inbjud|rabatt/;
      var otherPageNordic = /\\/kass[ae]n?([^a-z]|$)|handle(kurv|vogn)|\\/kurv|indkoebskurv|varukorg|kundvagn|betaling|betalning|nyhe[td]sbrev/;
      function isOtherForm(said) { return otherForm.test(said) || otherFormNordic.test(said); }
      function onOtherPage() {
        var path = location.pathname.toLowerCase();
        return otherPage.test(path) || otherPageNordic.test(path);
      }
      function about(scope) {
        if (!scope || scope === document || !scope.getAttribute) return '';
        return [scope.id, scope.getAttribute('name'), scope.getAttribute('class'), scope.getAttribute('aria-label'),
          scope.getAttribute('action')].join(' ').toLowerCase();
      }
      // The page looks like a sign-in: its address or its form's says so,
      // or a button near the box is a sign-in's.
      var signInPath = /log-?in|log-?on|sign-?in|sign_in|signon|auth(?!or)|account|identif|connexion|connect|session|sso|saml|idp|logg-?inn|logga-?in|inn?logg|p(aa?|%c3%a5)logg|konto(?!r)/;
      var signInHost = /^(login|signin|auth|accounts?|sso|id|idp|identity|connexion|connect|secure|compte|konto|logg-?inn|logga-?in|innlogging|inloggning)\\./;
      var signInButton = /^(next|continue|continuer|suivant|sign ?in|log ?in|login|log on|se connecter|connexion|me connecter|s.identifier|weiter|anmelden|einloggen|siguiente|continuar|iniciar sesi[o\\u00f3]n|entrar|acceder|avanti|accedi|volgende|inloggen|doorgaan|dalej|zaloguj|logg inn|logg? p\\u00e5|log ind|logga in|neste|n\\u00e6ste|n\\u00e4sta|fortsett|forts\\u00e6t|forts\\u00e4tt|(g\\u00e5 )?vid[ea]re|hald fram)(\\s|$)/;
      function looksLikeSignIn(el, scope) {
        if (signInHost.test(location.hostname) || signInPath.test(location.pathname.toLowerCase())) return true;
        var action = scope && scope.getAttribute ? scope.getAttribute('action') : '';
        if (action) {
          try { if (signInPath.test(new URL(action, location.href).pathname.toLowerCase())) return true; } catch (e) {}
        }
        // The nearest buttons: the form's, or those of the few boxes around
        // the field when there is no form (Google's Next is outside it).
        var near = el;
        for (var up = 0; near && up < 5; up++, near = near.parentElement) {
          var buttons = near.querySelectorAll('button, input[type="submit"], [role="button"]');
          for (var i = 0; i < buttons.length && i < 20; i++) {
            var b = buttons[i];
            var said = ((b.tagName || '').toLowerCase() === 'input' ? b.value : b.textContent) || b.getAttribute('aria-label') || '';
            said = said.replace(/[^\\p{L}\\s']/gu, ' ').replace(/\\s+/g, ' ').trim().toLowerCase();
            if (said.length <= 40 && signInButton.test(said)) return true;
          }
          if (near === scope) break;
        }
        return false;
      }
      // The name box of a sign-in that asks for the password on the next
      // page: "wide", "exact" (only this host's accounts), or nothing.
      function firstStep(el) {
        // What the box says of itself first: texty measures it, which lays
        // the page out, and most boxes never claim a name.
        if (!el || (el.tagName || '').toLowerCase() !== 'input' || elsewhere(el) || !claimsName(el) || aside(el) || !texty(el)) return null;
        var scope = el.form || (el.closest && el.closest('form')) || document;
        if (isOtherForm(about(scope)) || onOtherPage()) return null;
        var all = scope.querySelectorAll('input'), others = 0;
        for (var i = 0; i < all.length; i++) {
          if (all[i] !== el && texty(all[i]) && !aside(all[i])) others++;
        }
        if (others > (vouched(el) ? 1 : 0)) return null;
        if (!vouched(el) && !scope.querySelector('button, input[type="submit"], input[type="image"], [role="button"]')) return null;
        return looksLikeSignIn(el, scope) ? 'wide' : 'exact';
      }
      function nameBox(el) { return !!firstStep(el); }
      function newPassword(el) { return tokens(el).indexOf('new-password') >= 0 && !blanket(el); }
      // What a box the caret is in is offered: null for nothing.
      function judge(el) {
        if (!el || (el.tagName || '').toLowerCase() !== 'input') return null;
        var both = pair(el);
        if (both) {
          if (el === both.pass) return newPassword(el) ? null : { name: false, wide: true };
          if (el !== both.user || newPassword(both.pass)) return null;
          var off = sayNothing(el) && blanket(both.pass);
          if (aside(el) || elsewhere(el, off)) return null;
          var together = !!el.form && el.form === both.pass.form;
          return together || off || claimsName(el) ? { name: false, wide: true } : null;
        }
        var step = firstStep(el);
        return step ? { name: true, wide: step === 'wide' } : null;
      }
      // The name box of a first step, if this page is one: the box the
      // caret is in, or else the one box on the page that is. A page with
      // more than a handful of boxes to type in is not a first step.
      function named() {
        if (pair()) return null;
        var el = active();
        if (nameBox(el)) return el;
        var all = document.querySelectorAll('input'), seen = [];
        for (var i = 0; i < all.length; i++) {
          if (texty(all[i]) && !aside(all[i])) seen.push(all[i]);
          if (seen.length > 6) return null;
        }
        for (var j = 0; j < seen.length; j++) { if (nameBox(seen[j])) return seen[j]; }
        return null;
      }

      // Which boxes a verification code from the Passwords app is offered
      // in: one that says so, a row of boxes of one character each, or one
      // whose words say so. A wrong guess costs little, since nothing comes
      // up on a site with no code kept for it; the words that rule a box out
      // still keep a discount, a card's or a postal code from asking at all.
      // Only a box that says so gets the codes of the site's other hosts: a
      // guess gets this host's alone. A box marked for passkeys stays theirs.
      //
      // The box's row: the nearest few boxes around it, all of one character.
      function cells(el) {
        // maxLength first: texty measures the box, which lays the page out,
        // and this runs on every input event a page sends.
        if (!el || el.maxLength !== 1 || !texty(el)) return null;
        var up = el.parentElement;
        for (var i = 0; up && i < 4; i++, up = up.parentElement) {
          var row = Array.prototype.filter.call(up.querySelectorAll('input'), function (b) { return texty(b); });
          if (row.length < 4) continue;
          return row.length <= 8 && row.every(function (b) { return b.maxLength === 1; }) ? row : null;
        }
        return null;
      }
      var codeWords = /otp([^a-z]|$)|(^|[^a-z])[th]?otp(code|pin|token|input|field|value)|(^|[^a-z])otc([^a-z]|$)|one[\\s_\\-]?time|(^|[^a-z0-9])[2tm]fa|two[\\s_\\-]?(factor|step)|2[\\s_\\-]?step|second[\\s_\\-]?factor|passcode|authenticator|usage unique|verif[a-z]*[\\s_\\-]?code|security[\\s_\\-]?code|auth[a-z]*[\\s_\\-]?code|login[\\s_\\-]?code|code[\\s_\\-]+(de[\\s_\\-]+|d.)?(v[e\\u00e9]rif|valid|s[e\\u00e9]curit|authentif|authentic|confirm)/;
      // The same, in the other languages of Europe a sign-in asks in (idea
      // 1346: a Catalan university's SSO says "Introdueixi codi de
      // verificacio", accented): a code to check, confirm or sign in with,
      // and a code for one use.
      var codeWordsAbroad = [
        /(code|codi|codice|c[o\\u00f3]digo|(^|[^a-z])cod|(^|[^a-z])kod|koodi)[\\s_\\-]*(de[\\s_\\-]+|di[\\s_\\-]+|do[\\s_\\-]+|da[\\s_\\-]+|d.)?(v[e\\u00e9]rifi|verifica|valida|confirma|seguretat|seguridad|seguran|sicurezza|autentica|acc[e\\u00e9]s|accesso|weryfik|jednoraz|bezpiecz|un[\\s_\\-]+(solo|sol|s\\u00f3l)|uso[\\s_\\-]+([\\u00fau]nico)|monouso)/,
        /(best\\u00e4tigungs|verifizierungs|sicherheits|einmal|anmelde|pr\\u00fcf)[\\s_\\-]?(code|kennwort|passwort)/,
        /(verificatie|bevestigings|beveiligings|eenmalige|inlog)[\\s_\\-]?code/,
        /(verifierings|verifikations|eng\\u00e5ngs|s\\u00e4kerhets|bekr\\u00e6ftelses|bekreftelses|engangs|sikkerheds|verifiserings|sikkerhets)[\\s_\\-]?(kod|kode)([^a-z]|$)/,
        /(vahvistus|varmennus|turva|kertak\\u00e4ytt\\u00f6)[\\s_\\-]?koodi/,
        /ov\\u011b\\u0159ovac\\u00ed[\\s_\\-]+k\\u00f3d|do\\u011frulama[\\s_\\-]+kodu|(^|[^a-z])cod[\\s_\\-]+(de[\\s_\\-]+)?verificare/
      ];
      function saysCodeAbroad(said) { return codeWordsAbroad.some(function (re) { return re.test(said); }); }
      var plainCode = /code([^a-z]|$)|c[o\\u00f3]digo|codi([^a-z]|$)|codice|(^|[^a-z])kod([^a-z]|$)|koodi/;
      var otherCode = /promo|coupon|voucher|discount|gift|cadeau|r[e\\u00e9]duc|gutschein|rabatt|descuento|descompte|cup[o\\u00f3]n|regal|sconto|buono|desconto|(^|[^a-z])vale([^a-z]|$)|korting|tarjeta|targeta|cart[a\\u00e3]o|kreditkart|postleitzahl|postal|post[\\s_\\-]?[ck]od|area[\\s_\\-]?code|dial[\\s_\\-]?code|land[es]?[\\s_\\-]?kod|kampa(n[jk]|gne)|country|referr|parrain|invit|affili|sponsor|captcha|barcode|backup|recovery|secours|r[e\\u00e9]cup|card|carte|siret|siren|product|produit|source|embed|snippet|license|licence|activation|serial|(^|[^a-z])(zip|pays|qr|vat|tva|tax|sku|iban|cvv|cvc|csc)/;
      function digitsOnly(el) {
        var kind = (el.type || 'text').toLowerCase(), mode = (el.getAttribute('inputmode') || '').toLowerCase();
        return kind === 'tel' || kind === 'number' || mode === 'numeric' || mode === 'decimal'
          || /\\\\d|0-9/.test(el.getAttribute('pattern') || '') || (el.maxLength >= 4 && el.maxLength <= 10);
      }
      function saysCode(el) { return tokens(el).indexOf('one-time-code') >= 0; }
      function codeBox(el) {
        if (!texty(el) || forPasskeys(el)) return false;
        if (saysCode(el) || cells(el)) return true;
        if (elsewhere(el) || vouched(el) || (el.type || '').toLowerCase() === 'email') return false;
        var said = words(el);
        if (otherCode.test(said) || namesUser(said)) return false;
        var scope = el.form || (el.closest && el.closest('form')) || document;
        // Not what a form's address asks: that is often a long random token.
        if (isOtherForm(about(scope).split('?')[0]) || onOtherPage()) return false;
        if (el.closest && el.closest('[role="search"], form[role="search"]')) return false;
        // What is written before a box with no label of its own counts too:
        // a line over a bare box (idea 1346).
        var above = caption(el);
        if (above && otherCode.test(above)) return false;
        if (codeWords.test(said) || saysCodeAbroad(said) || codeWords.test(above) || saysCodeAbroad(above)) return true;
        if (!plainCode.test(said) && !plainCode.test(above)) return bareCode(el, said, scope);
        // Only "code": the one thing its form asks for, and for digits or a sign-in.
        var all = scope.querySelectorAll('input');
        for (var i = 0; i < all.length; i++) {
          if (all[i] !== el && texty(all[i]) && !aside(all[i])) return false;
        }
        return digitsOnly(el) || looksLikeSignIn(el, scope);
      }
      // A box that says nothing of itself, alone in a sign-in's form, for a
      // few digits: the step after the password of an SSO that labels it
      // only in a line of its own, or not at all. A guess, so it gets this
      // host's codes alone.
      function bareCode(el, said, scope) {
        if (claimsName(el) || /[a-z]{3}/.test(said.replace(/(^|\\s)(input|field|text|value|valor|valeur|wert|v\\d+|\\d+)(?=\\s|$)/g, ' '))) return false;
        var mode = (el.getAttribute('inputmode') || '').toLowerCase(), kind = (el.type || 'text').toLowerCase();
        var digits = mode === 'numeric' || kind === 'tel' || kind === 'number' || /\\\\d|0-9/.test(el.getAttribute('pattern') || '');
        if (!digits || !(el.maxLength >= 4 && el.maxLength <= 8)) return false;
        var all = scope.querySelectorAll('input');
        for (var i = 0; i < all.length; i++) {
          if (all[i] !== el && texty(all[i]) && !aside(all[i])) return false;
        }
        return looksLikeSignIn(el, scope);
      }
      // The box a code was last offered under: a click on the list can take
      // the caret out of it.
      var codeAt = weakly(null);

      // A payment card's boxes (CardRelay.core), looked at only with Cards
      // and addresses saved in Lun on (__officeCards, set by Tab).
      \(CardRelay.core)
      var cards = null;
      function cardsOn() {
        if (window.__officeCards !== true) return null;
        if (!cards) {
          cards = searchCardsCore(keepSecret);
          try { Object.defineProperty(cards, Symbol.for('search.cards'), { value: true }); } catch (e) {}
          window.__searchCards = cards;
        }
        return cards;
      }
      cardsOn();

      // A box for something on your own card in Contacts (MeCard): a name,
      // an email, a phone number, a part of an address. What the page says
      // it is (autocomplete) counts first; a page that says "off", or
      // nothing, is read by its name and label. None of it runs unless
      // Fill in your contact details is on (__officeContacts, set by Tab).
      var contactToken = /^(name|given-name|additional-name|family-name|organization|email|tel|tel-national|street-address|address-line[12]|address-level[12]|postal-code|country|country-name)$/;
      // In order: "company name" is a company's, "e-mail address" an email.
      var contactGuesses = [
        ['email', /e-?mail|courriel|correo/],
        ['tel', /phone|mobile|(^|[^a-z])cell|portable|handy|telefon|t[e\\u00e9]l[e\\u00e9]fono|(^|[^a-z])t[e\\u00e9]l([^a-z]|$)/],
        ['given-name', /first.?name|given.?name|(^|[^a-z])fname|forename|pr[e\\u00e9]nom|vorname|(^|[^a-z])nombre/],
        ['family-name', /last.?name|family.?name|surname|(^|[^a-z])lname|nom.?de.?famille|nachname|apellido/],
        ['organization', /company|organi[sz]ation|business|firma|soci[e\\u00e9]t[e\\u00e9]|empresa|entreprise/],
        ['address-line2', /address.?(line)?.?2|addr2|apartment|(^|[^a-z])apt|suite|(^|[^a-z])unit|compl[e\\u00e9]ment|adresszusatz/],
        ['postal-code', /zip|postal|post.?code|postleitzahl|(^|[^a-z])plz|code.?postal|c[o\\u00f3]digo.?postal/],
        ['address-level2', /city|town|ville|stadt|ciudad|localit|suburb|commune|(^|[^a-z])ort([^a-z]|$)/],
        ['address-level1', /(^|[^a-z])state([^a-z]|$)|province|region|county|bundesland|provincia|prefecture/],
        ['country', /country|(^|[^a-z])pays|(^|[^a-z])pa[i\\u00ed]s([^a-z]|$)|(^|[^a-z])land([^a-z]|$)/],
        ['address-line1', /address|street|(^|[^a-z])addr|adresse|stra(ss|\\u00df)e|direcci[o\\u00f3]n|line.?1/],
        ['name', /full.?name|your.?name|nom.?complet|(^|[^a-z_])name([^a-z]|$)|^\\s*nom\\s*$/]
      ];
      // Rails' user[email] and a profile's profile_email are yours; a
      // username, a file's name, a card's holder, a friend's address and a
      // fax number are not.
      var notContact = /user.?name|user.?id|login|log-in|passw|search|query|captcha|coupon|promo|voucher|gift|comment|message|subject|title|descri|project|repositor|(^|[^a-z])file|(^|[^a-z])card|otp|one.?time|verif|passcode|2fa|mfa|recipient|friend|destinat|usuario|utilisateur|benutzer|display.?name|nick|wallet|(^|[^a-z])fax|pager/;
      // Not an email, though they end in one: voicemail, a mailing address.
      var notEmail = /voice.?mail|e-?mailing/g;
      // Kinds that say a form is about you, beside a name: a "Name" with a
      // "Region" is a cloud console's new server as often as a person.
      var strongKind = /^(email|tel|tel-national|street-address|address-line1|address-level2|postal-code)$/;
      // Which of a checkout's addresses a box is part of: shipping or
      // billing, and a section the page names. Boxes of one are never
      // filled from a pick in the other.
      function contactGroup(t, w) {
        var section = t.filter(function (x) { return /^section-/.test(x); })[0] || '';
        var mode = t.indexOf('shipping') >= 0 ? 'shipping' : t.indexOf('billing') >= 0 ? 'billing'
          : /(^|[^a-z])(shipping|ship.?to|delivery|livraison|lieferung)/.test(w) ? 'shipping'
          : /(^|[^a-z])(billing|bill.?to|invoice|facturation|rechnung)/.test(w) ? 'billing' : '';
        return section + (section && mode ? ' ' : '') + mode;
      }
      // A box you could type or choose a detail into, and that you can see.
      // Cheap: asked of every box of a form whenever the caret moves.
      function slot(el) {
        if (!el || el.disabled || el.readOnly) return false;
        var tag = (el.tagName || '').toLowerCase();
        if (tag === 'input') {
          if (['text', 'email', 'tel', ''].indexOf((el.getAttribute('type') || '').toLowerCase()) < 0) return false;
        } else if (tag !== 'select' && tag !== 'textarea') {
          return false;
        }
        var r = el.getBoundingClientRect();
        if (!(r.width > 1 && r.height > 1) || r.right + window.scrollX < 0 || r.bottom + window.scrollY < 0) return false;
        // Where it can't be told, it isn't seen.
        try {
          return !!el.checkVisibility && el.checkVisibility({ opacityProperty: true, visibilityProperty: true });
        } catch (e) { return false; }
      }
      // Whether a box is really there to see, asked of the boxes a pick is
      // about to fill: a form hides boxes away to catch robots, or keeps
      // them for a step you haven't reached, and your details don't go in
      // them. Out of the way of keys (tabindex -1), hidden from screen
      // readers, past the page's end, clipped away by a box around it,
      // faded to nothing, or under something else.
      function seen(el) {
        if (el.tabIndex < 0 || (el.closest && el.closest('[inert], [aria-hidden="true"]'))) return false;
        var r = el.getBoundingClientRect(), doc = document.documentElement;
        if (r.left + window.scrollX >= Math.max(doc.scrollWidth, doc.clientWidth)
            || r.top + window.scrollY >= Math.max(doc.scrollHeight, doc.clientHeight)) return false;
        var left = r.left, top = r.top, right = r.right, bottom = r.bottom, alpha = 1;
        for (var up = el; up && up.nodeType === 1 && up !== doc; up = up.parentElement) {
          var s = getComputedStyle(up);
          alpha *= parseFloat(s.opacity) || 0;
          if (alpha < 0.1) return false;
          if (/inset\\(\\s*(50|100)%|circle\\(\\s*0/.test(s.clipPath || '') || /^rect\\(\\s*0/.test(s.clip || '')) return false;
          if (up !== el && (s.overflowX !== 'visible' || s.overflowY !== 'visible')) {
            var b = up.getBoundingClientRect();
            left = Math.max(left, b.left); top = Math.max(top, b.top);
            right = Math.min(right, b.right); bottom = Math.min(bottom, b.bottom);
            if (right - left < 1 || bottom - top < 1) return false;
          }
          if (s.position === 'fixed') break;
        }
        // On screen: what is at its middle is the box, or something small
        // beside it, as a label drawn over it; not a sheet laid over all.
        var x = (left + right) / 2, y = (top + bottom) / 2;
        if (x >= 0 && y >= 0 && x < window.innerWidth && y < window.innerHeight) {
          var hit = document.elementFromPoint(x, y);
          if (hit && hit !== el && !el.contains(hit)) {
            var h = hit.getBoundingClientRect();
            var beside = el.parentElement && el.parentElement.contains(hit) && h.width * h.height <= r.width * r.height * 1.5;
            if (!beside && !(hit.closest && hit.closest('label'))) return false;
          }
        }
        return true;
      }
      // What a box takes from your card: { kind, sure, group }, or null.
      function contactKind(el) {
        if (!slot(el)) return null;
        var all = tokens(el);
        // A fax's or a pager's number is not your phone's.
        if (all.indexOf('fax') >= 0 || all.indexOf('pager') >= 0) return null;
        var t = all.filter(function (w) { return !/^(section-.*|shipping|billing|home|work|mobile)$/.test(w); });
        var last = t[t.length - 1];
        var w = words(el).replace(notEmail, ' ');
        if (last && contactToken.test(last)) return { kind: last, sure: true, group: contactGroup(all, w) };
        // A part of a number split over boxes (tel-area-code…) takes no
        // whole number.
        if (last && (foreign.test(last) || /^(username|current-password|new-password|webauthn|cc-.*|one-time-code|tel-.*)$/.test(last))) return null;
        if (/^(q|to|cc|bcc|subject)$/.test(((el.name || el.id || '') + '').toLowerCase())) return null;
        if (el.closest && el.closest('[role="search"], form[role="search"]')) return null;
        // One character a box: a digit of a code, never a detail of yours.
        if (notContact.test(w) || el.maxLength === 1) return null;
        var kind = (el.getAttribute('type') || '').toLowerCase(), group = contactGroup(all, w);
        if (kind === 'email') return { kind: 'email', sure: false, group: group };
        if (kind === 'tel') return { kind: 'tel', sure: false, group: group };
        for (var i = 0; i < contactGuesses.length; i++) {
          if (contactGuesses[i][1].test(w)) return { kind: contactGuesses[i][0], sure: false, group: group };
        }
        return null;
      }
      function formOf(el) { return el.form || (el.closest && el.closest('form')) || null; }
      // How many boxes are under a node, stopping once past `most`.
      function boxesUnder(node, most) {
        var n = 0;
        for (var i = 0, tags = ['input', 'select', 'textarea']; i < tags.length && n <= most; i++) {
          n += node.getElementsByTagName(tags[i]).length;
        }
        return n;
      }
      // The boxes that go with this one: its form's, or, with no form, those
      // of the widest box around it holding twenty or fewer.
      function contactScope(el) {
        var form = formOf(el);
        if (form) return form;
        var best = el.parentElement, up = el.parentElement;
        for (var level = 0; up && level < 8; level++, up = up.parentElement) {
          if (boxesUnder(up, 20) > 20) break;
          best = up;
        }
        return best || document;
      }
      // The boxes of a scope your card has something for, the one the caret
      // is in among them however far down a long form it is. Hidden boxes,
      // ticks and buttons aren't looked at, and other forms' boxes inside a
      // scope with no form of its own are left to them.
      var fillable = 'input:not([type=hidden]):not([type=checkbox]):not([type=radio]):not([type=submit]):not([type=button]):not([type=password]):not([type=file]), select, textarea';
      function contactBoxes(scope, el) {
        var all = scope.querySelectorAll(fillable), out = [], mine = false, form = el ? formOf(el) : null;
        for (var i = 0; i < all.length && out.length < 40; i++) {
          if (scope.tagName !== 'FORM' && formOf(all[i]) !== form) continue;
          var k = contactKind(all[i]);
          if (!k) continue;
          out.push({ box: all[i], kind: k.kind, group: k.group });
          if (all[i] === el) mine = true;
        }
        if (el && !mine) {
          var own = contactKind(el);
          if (own) out.push({ box: el, kind: own.kind, group: own.group });
        }
        return out;
      }
      // Whether your details are offered under a box, and as what. A box
      // the page marks is enough; a box read by its name only if its form
      // asks for an email, a phone or an address besides: "Name" alone is a
      // project's as often as yours.
      function contactBox(el) {
        if (!el || ['input', 'textarea'].indexOf((el.tagName || '').toLowerCase()) < 0) return null;
        var k = contactKind(el);
        if (!k) return null;
        if (k.sure) return k.kind;
        var kinds = {};
        contactBoxes(contactScope(el), el).forEach(function (b) { kinds[b.kind] = true; });
        var all = Object.keys(kinds);
        if (all.length < 2 || !all.some(function (x) { return strongKind.test(x); })) return null;
        return k.kind;
      }
      // Each box the caret has been in, by a number that goes with the list
      // hung from it: a pick fills the box it was offered under, or nothing.
      var boxIds = new WeakMap(), lastBoxId = 0;
      function boxId(el) {
        if (!boxIds.has(el)) boxIds.set(el, ++lastBoxId);
        return boxIds.get(el);
      }
      // Lists you have chosen from yourself, which a pick never changes back.
      var chosen = new WeakSet();
      ['input', 'change'].forEach(function (kind) {
        document.addEventListener(kind, function (e) { if (e.isTrusted && e.target) chosen.add(e.target); }, true);
      });
      // A list still showing what it came with, or asking you to choose.
      function unchosen(select) {
        if (chosen.has(select)) return false;
        var o = select.options[select.selectedIndex];
        return !o || o.disabled || !o.value || o.defaultSelected || select.selectedIndex === 0;
      }
      function put(box, value) {
        if (!box) return;
        var tag = (box.tagName || '').toLowerCase();
        var proto = tag === 'textarea' ? window.HTMLTextAreaElement.prototype
          : tag === 'select' ? window.HTMLSelectElement.prototype : window.HTMLInputElement.prototype;
        var setter = Object.getOwnPropertyDescriptor(proto, 'value');
        if (setter && setter.set) { setter.set.call(box, value); } else { box.value = value; }
        box.dispatchEvent(new Event('input', { bubbles: true }));
        box.dispatchEvent(new Event('change', { bubbles: true }));
      }
      // The option of a list that says what the card says: by its value
      // or its words, the country by its code or its name.
      function choose(select, wanted) {
        var want = wanted.filter(Boolean).map(function (w) { return w.trim().toLowerCase(); });
        for (var i = 0; i < select.options.length; i++) {
          var o = select.options[i];
          if (want.indexOf((o.value || '').trim().toLowerCase()) >= 0 || want.indexOf((o.text || '').trim().toLowerCase()) >= 0) {
            put(select, o.value);
            return true;
          }
        }
        return false;
      }
      // What of a card goes into a box that takes `max` characters at most:
      // a ZIP+4 code's first five, and otherwise nothing cut short.
      function fits(value, kind, max) {
        if (!(max > 0) || value.length <= max) return value;
        var head = kind === 'postal-code' ? value.split(/[\\s-]/)[0] : '';
        return head && head.length <= max ? head : null;
      }

      // The boxes a pick filled flash in the Mac's accent colour and fade
      // back, box after box a beat apart, so it reads as running down the
      // form, as Safari marks what it filled. An animation of the box (the
      // Web Animations API), not a change to its style: nothing of it is
      // left on the box once it ends, and it fades back to whatever the
      // box's own colour is by then.
      function flash(box, tint, delay) {
        try {
          box.animate([{ backgroundColor: tint }, { backgroundColor: tint, offset: 0.08 }],
            { duration: 950, delay: delay, easing: 'ease-out' });
        } catch (e) {}
      }

      // A card's details into the boxes that go with the one the caret is
      // in. That one always; the others only if still empty, so nothing
      // typed is written over, only those of its own address (shipping or
      // billing), and only those you can see. `alone` (a shift-click): that
      // one only. `box`: the box the list was offered under, which has to be
      // the one the caret is still in. `tint`: the colour they flash, if.
      function fillContact(card, alone, box, tint) {
        var el = active();
        if (box != null && (!el || boxId(el) !== box)) return 0;
        var kind = contactBox(el);
        if (!kind) return 0;
        var boxes = alone ? [{ box: el, kind: kind, group: '' }] : contactBoxes(contactScope(el), el);
        var mine = boxes.filter(function (b) { return b.box === el; })[0];
        var group = (mine && mine.group) || (boxes.filter(function (b) { return b.group; })[0] || {}).group || '';
        var filled = 0, took = [];
        boxes.forEach(function (b) {
          var box = b.box, kind = b.kind, tag = (box.tagName || '').toLowerCase();
          if (box !== el) {
            if (b.group && b.group !== group) return;
            if (tag === 'select' ? !unchosen(box) : (box.value || '').trim()) return;
            if (!seen(box)) return;
          }
          var value = kind === 'country' && tag !== 'select' ? card['country-name'] : card[kind];
          if (kind === 'street-address' && tag !== 'textarea' && value) value = value.replace(/\\s*\\n\\s*/g, ', ');
          if (tag === 'select') {
            var wanted = kind === 'country' || kind === 'country-name' ? [card['country'], card['country-name']] : [value];
            if (choose(box, wanted)) { filled++; took.push(box); }
            return;
          }
          value = value && fits(value, kind, box.maxLength);
          if (!value) return;
          put(box, value);
          filled++;
          took.push(box);
        });
        try { el.focus(); } catch (e) {}
        if (tint) took.forEach(function (box, i) { flash(box, tint, i * 30); });
        return filled;
      }

      // The forms of a frame, if it is of this page's origin and this
      // script runs there: checked for the mark, since a frame of anywhere
      // else can put a frame of its own named "__officeForms" where they
      // would be. Null for any other frame.
      function formsOf(frame) {
        try {
          var w = frame.contentWindow;
          if (!w || w.location.origin !== location.origin) return null;
          var forms = w.__officeForms;
          return forms && forms[mark] === true ? forms : null;
        } catch (e) { return null; }
      }
      function isFrame(el) { return !!el && /^i?frame$/i.test(el.tagName || ''); }
      // The same-origin frame the caret is in, if this script runs there:
      // what the page is asked to fill goes to it. With the caret in any
      // other frame, `false`: nothing is filled anywhere, least of all the
      // page's own first password box.
      function inFrame() {
        var a = active();
        if (!isFrame(a)) return null;
        return formsOf(a) || false;
      }
      // The box a made-up password would go in, and the one that repeats it:
      // the first new password of its form, still empty, on an https page
      // that sends it over https. A box for the current password may stand
      // before it, and is left alone. Anything else — a second new
      // password that isn't said to be the same one — is yours to fill in.
      // Both held weakly, as the rest are.
      var generation = null, made = weakly(null);
      var repeats = /confirm|repeat|again|retype|re-?enter|verif|bekreft|gjenta|bekr\\u00e6ft|gentag|upprepa|wiederhol|best\\u00e4tig|herhaal|r[e\\u00e9]p[e\\u00e9]t|repet|confer|ripeti/;
      function takesMade(b) {
        return b.isConnected && maskedBox(b) && !b.disabled && !b.readOnly && !b.value && shown(b) && !forPasskeys(b);
      }
      function newBoxes(el) {
        if (framed || location.protocol !== 'https:' || !el || el.tagName !== 'INPUT' || !newPassword(el) || !takesMade(el)) return null;
        var form = formOf(el);
        // Asked of the attribute: a box named "action" would answer for the form.
        var action = form && form.getAttribute('action');
        if (action) { try { if (new URL(action, document.baseURI).protocol !== 'https:') return null; } catch (e) { return null; } }
        var root = form || (el.getRootNode ? el.getRootNode() : document);
        var all = Array.prototype.filter.call(root.querySelectorAll(passwordBoxes), function (b) { return b === el || shown(b); });
        var at = all.indexOf(el), before = all.slice(0, at), after = all.slice(at + 1);
        if (before.length > 1 || before.some(function (b) { return newPassword(b); }) || after.length > 1) return null;
        if (after.length) {
          var again = after[0];
          if (tokens(again).indexOf('current-password') >= 0 || !takesMade(again)) return null;
          if (!newPassword(again) && !repeats.test(words(again) + ' ' + caption(again))) return null;
        }
        return [el].concat(after);
      }
      function generationFor(el) {
        var boxes = newBoxes(el);
        if (!boxes) return null;
        // The same boxes keep their number: said again on every scroll.
        if (generation && generation.boxes.length === boxes.length
            && boxes.every(function (b, i) { return b === generation.boxes[i](); })) return generation;
        var min = 0, max = -1, rules = '';
        boxes.forEach(function (b) {
          if (b.minLength > min) min = b.minLength;
          if (b.maxLength >= 0 && (max < 0 || b.maxLength < max)) max = b.maxLength;
          rules = rules || b.getAttribute('passwordrules') || '';
        });
        return { id: 'g' + (++generations), boxes: boxes.map(function (b) { return weakly(b); }), form: weakly(formOf(el)), min: min, max: max, rules: rules };
      }
      var generations = 0;
      window.__officeForms = {
        // The first of `offers` the boxes' own pattern takes, into the box
        // `id` names and the one that repeats it: which one, or -1.
        generate: function (id, offers) {
          var target = generation, el = active();
          if (!target || target.id !== id || el !== target.boxes[0]() || generationFor(el) !== target) return -1;
          var boxes = target.boxes.map(function (b) { return b(); }), form = target.form();
          var at = -1;
          for (var i = 0; i < offers.length && at < 0; i++) {
            // On a box of our own: nothing of the page hears of one that
            // doesn't fit.
            var fits = boxes.every(function (b) {
              if (!b.pattern) return true;
              var probe = document.createElement('input');
              probe.pattern = b.pattern;
              probe.value = offers[i];
              return !probe.validity.patternMismatch;
            });
            if (fits) at = i;
          }
          if (at < 0) return -1;
          generation = null;
          for (var j = 0; j < boxes.length; j++) {
            var b = boxes[j];
            // The page hears the first box fill, and may change the second.
            if ((formOf(b) || null) !== form || !takesMade(b)) return -1;
            keepSecret(b);
            touch(b);
            put(b, offers[at]);
          }
          made = weakly(boxes[0]);
          return at;
        },
        // The name beside the made-up password, and whether it is still in
        // its box.
        madeFor: function () {
          var box = made(), both = box && box.isConnected ? pair(box) : null;
          return both && both.user ? both.user.value.trim() : '';
        },
        madeStays: function () { var box = made(); return !!(box && box.isConnected && box.value); },
        fill: function (user, password) {
          var frame = inFrame();
          if (frame === false) return false;
          if (frame) return frame.fill(user, password);
          var both = pair(active());
          if (!both) return false;
          // A name already there stays, unless the pick was made from under
          // its box: what is typed there was only the start of it.
          if (both.user && (!both.user.value || (user && active() === both.user))) put(both.user, user);
          keepSecret(both.pass);
          touch(both.pass);
          put(both.pass, password);
          return true;
        },
        // The name alone, into a first step's box: there is no password
        // box yet, and none is filled anywhere.
        name: function (user) {
          var frame = inFrame();
          if (frame === false) return false;
          if (frame) return frame.name(user);
          var box = named();
          if (!box) return false;
          put(box, user);
          return true;
        },
        // A verification code, into the box it was offered under: digit by
        // digit across a row of boxes, and only if it fits.
        code: function (value) {
          var frame = inFrame();
          if (frame === false) return false;
          if (frame) return frame.code(value);
          var box = codeBox(active()) ? active() : codeAt();
          if (!box || !box.isConnected || !codeBox(box)) return false;
          var row = cells(box);
          if (!row) { keepSecret(box); put(box, value); return true; }
          if (row.length !== value.length) return false;
          row.forEach(function (b, i) { keepSecret(b); put(b, value.charAt(i)); });
          return true;
        },
        // Whether a box is offered codes, for the tests.
        coded: function (el) { return codeBox(el || active()); },
        // Whether there is still a sign-in on the page. Asked after a
        // password went out, to tell a sign-in that took from one refused.
        hasPassword: function () { return !!pair(); },
        // Your card's details, picked from under a box for one: how many
        // boxes took one.
        contact: function (card, alone, box, tint) { return fillContact(card || {}, !!alone, box, tint); },
        // What a box is offered from your card, for the tests: a kind
        // ("email", "postal-code"…) or null.
        contactVerdict: function (el) { return contactBox(el || active()); },
        // What a box would be offered, for the tests: null, or whether a
        // pick puts in the name alone and whether the site's other hosts'
        // accounts come too.
        verdict: function (el) { return judge(el || active()); },
        // The page scrolled under a frame's box: the list follows it.
        moved: function () { moved(); },
        // A form the browser has just seen go out. Sent from the page's
        // script — form.submit() fires no submit event, and the link or
        // timer that called it is no button — nothing below heard it.
        // Unless something did a moment ago: a page that swaps the
        // password for a hash of it before sending would have the hash
        // saved instead.
        sent: function () {
          var was = taken;
          taken = null;
          if (Date.now() - offered > 2000 && !offer() && was) say(was.user, was.password);
          cardSent();
        },
        // Where the frame the caret is in sits on the page, for a list to
        // hang from a payment frame's box (CardRelay).
        frameBox: function () {
          var a = active();
          if (!isFrame(a)) return null;
          var r = a.getBoundingClientRect(), s = getComputedStyle(a);
          return { x: r.left + a.clientLeft + (parseFloat(s.paddingLeft) || 0), y: r.top + a.clientTop + (parseFloat(s.paddingTop) || 0) };
        },
        // What a box is offered of a card, for the tests: a kind or null.
        cardVerdict: function (el) { var c = cardsOn(); return c ? c.verdict(el || active()) : null; }
      };
      try { Object.defineProperty(window.__officeForms, mark, { value: true }); } catch (err) {}

      // What is in the boxes when they are sent. Said every time — a click
      // on "show password" says it too — because the browser only listens
      // once the page has moved on, and keeps the last thing it heard.
      //
      // A first step says the name it is sending: the page after it asks
      // for the password alone, and the name is what the browser saves it
      // under.
      var offered = 0;
      // Answers whether a password was said.
      function offer() {
        if (framed) return false;
        var both = pair();
        if (!both) {
          var box = named();
          var name = box ? box.value.trim() : '';
          if (name) {
            offered = Date.now();
            window.webkit.messageHandlers.officeForms.postMessage({ kind: 'name', user: name });
          }
          return false;
        }
        // Only a password that was typed or filled in: one the page put
        // there by itself is not a sign-in going out. The one last typed in
        // goes with its own name, not a sign-up form's above it.
        var last = lastTyped();
        if (last && last.isConnected && last !== both.pass) both = pair(last) || both;
        // A made-up password goes out as the new one, whichever box of its
        // form was typed in last: the current one, often.
        var fresh = made();
        if (fresh && fresh.isConnected && fresh.value && both.pass !== fresh && formOf(fresh) === formOf(both.pass)) both = pair(fresh) || both;
        if (!both.pass.value || !touched.has(both.pass)) return false;
        say(both.user ? both.user.value : '', both.pass.value);
        return true;
      }
      function say(user, password) {
        offered = Date.now();
        window.webkit.messageHandlers.officeForms.postMessage({ kind: 'submit', user: user, password: password });
      }
      // What a form took along as it was made ready to go, which is said
      // for form.submit() too. The boxes are looked at only once the browser
      // has seen it leave (`sent`, above), and a page may have emptied them
      // or put them out of sight by then: "Please wait". Only a password
      // typed or filled in, and as long as it was then: a page may have put
      // a hash of it in its place. Never said from here, as a page asks for
      // a form's data for its own reasons too, and gone in five seconds.
      var taken = null, forgetting = 0;
      if (!framed) document.addEventListener('formdata', function (e) {
        if (!e.isTrusted) return;
        // Which form it is, for the question before an agent's goes out
        // (PageScripts.sending).
        globalThis.__searchLeaving = new WeakRef(e.target);
        var pass = lastTyped(), name = typedFor();
        if (!pass || !pass.value || pass.value.length !== typedLong || formOf(pass) !== e.target) return;
        taken = { user: name && name.isConnected ? name.value : '', password: pass.value };
        clearTimeout(forgetting);
        forgetting = setTimeout(function () { taken = null; }, 5000);
      }, true);

      document.addEventListener('submit', offer, true);
      // A form with a card going out: the card typed into the page (Luhn
      // checked), or word that a payment frame may hold one. Saved only
      // once you say so (Browser.cardOffering).
      var cardSaid = '', cardAt = 0;
      function cardSent() {
        var c = framed ? null : cardsOn();
        if (!c) return;
        var found = c.found();
        var key = found ? JSON.stringify(found) : '';
        if (key === cardSaid && Date.now() - cardAt < 3000) return;
        cardSaid = key; cardAt = Date.now();
        window.webkit.messageHandlers.officeForms.postMessage({ kind: 'cardSent', card: found });
      }
      document.addEventListener('submit', cardSent, true);
      // offer() does nothing in a frame, so a frame's Enter and clicks
      // aren't looked into: looking laid the frame out again on every
      // Enter a page's script sent.
      document.addEventListener('keydown', function (e) {
        if (framed || e.key !== 'Enter') return;
        var el = active(), both = pair(el);
        if (cards && cards.kindOf(el)) cardSent();
        if (both && (el === both.pass || el === both.user)) offer();
        else if (!both && nameBox(el)) offer();
      }, true);
      // Plenty of sign-in buttons aren't in a form and never fire submit.
      document.addEventListener('click', function (e) {
        var el = e.target;
        if (framed || !el || !el.closest) return;
        if (el.closest('button, input[type="submit"], [role="button"]')) {
          setTimeout(offer, 0);
          if (cards) setTimeout(cardSent, 0);
        }
      }, true);

      var told = false;
      function tell() {
        if (framed || told || !pair()) return;
        told = true;
        window.webkit.messageHandlers.officeForms.postMessage({ kind: 'form' });
      }
      if (document.readyState === 'complete') { tell(); }
      else { window.addEventListener('load', tell); }
      // A form the page builds for itself, a moment after it loads — or the
      // password step of a sign-in that asks for the name first.
      setTimeout(tell, 700);
      setTimeout(tell, 2200);
      // The boxes going away without a new page — a sign-in done in place —
      // is the other way a sign-in shows it took.
      //
      // Looked at a quarter of a second after the page changes, not at every
      // change: a chat writing out its answer changes the page on every word,
      // and looking for the boxes each time — through the whole page — made
      // a long conversation slower with every word it wrote (3,000 words:
      // 0.3 s without this, up to 3.7 s with it, and climbing).
      var settling = null, looking = null;
      function look() {
        looking = null;
        if (!told) { tell(); return; }
        if (pair()) return;
        told = false;
        clearTimeout(settling);
        settling = setTimeout(function () {
          if (pair()) return;
          window.webkit.messageHandlers.officeForms.postMessage({ kind: 'settled' });
        }, 400);
      }
      if (!framed) new MutationObserver(function () {
        if (!looking) looking = setTimeout(look, 250);
      }).observe(document.documentElement, { childList: true, subtree: true });

      // Whether the caret is somewhere on the page that takes typing.
      //
      // The browser gives Tab to its own row of tabs, which is right until you
      // are filling something in: plenty of fields offer a completion you take
      // with Tab, and stealing the key there would make them unusable.
      function editable(el) {
        if (!el) return false;
        var tag = (el.tagName || '').toLowerCase();
        if (tag === 'textarea') return true;
        if (el.isContentEditable === true) return true;
        if (el.getAttribute && el.getAttribute('role') === 'textbox') return true;
        // A document that types into a frame of its own — Google Docs keeps
        // the caret there. ⌘⇧V is that document's paste, so the frame counts.
        if (tag === 'iframe') {
          try { return editable(el.contentDocument && el.contentDocument.activeElement); }
          catch (e) { return false; }
        }
        if (tag !== 'input') return false;
        var kind = (el.type || 'text').toLowerCase();
        return ['text', 'search', 'email', 'url', 'tel', 'password', 'number',
                'date', 'datetime-local', 'month', 'week', 'time'].indexOf(kind) >= 0;
      }

      // What was last said, so a scroll can keep quiet when nothing moved
      // that anyone is listening for.
      var said = null;
      // The box the last list hung from. The caret going straight from it
      // to a box of another form says it left first: a pick made in one
      // form keeps the list from coming back under the boxes it just
      // filled, not under every box after it on the page. Within one form,
      // from the name to the password, it stays away.
      var hungFrom = weakly(null);
      // A box the page says takes a passkey: autocomplete="username webauthn".
      function forPasskeys(el) {
        return !!(el && (el.tagName || '').toLowerCase() === 'input' &&
          /(^|\\s)webauthn(\\s|$)/i.test(el.getAttribute('autocomplete') || ''));
      }
      // What the box the caret is in was judged to be: judged again when the
      // caret moves, not on every frame of a scroll, which only moves it.
      var judged = { el: weakly(null), verdict: null, named: false, typed: '', code: false, sure: false, contact: null, card: null };
      // What is typed in a sign-in's name box is said to the browser, for
      // the accounts under it to narrow to. A password never is, so any box
      // a password may be in counts as a secret here, whatever it looks like
      // now: a password box, one drawing dots over its text, one that was a
      // password's at any point (its eye turned on, or a name step's box
      // the page made into the password step's under the caret), and one
      // whose own words say it takes one, shown in clear from the start. A
      // name box wrongly kept back only loses its narrowing.
      var saysSecret = /passw|passord|passcode|passphrase|pass(?![a-z])|pwd|secret|(^|[^a-z])(pin|mdp)([^a-z]|$)|pin-?[ck]ode|contrase|(^|[^a-z])clave|mot[ _-]?de[ _-]?passe|senha|wachtwoord|l\\u00f6sen|salasana|has\\u0142o|(^|[^a-z])haslo|heslo|geslo|lozinka|jelsz\\u00f3|\\u043f\\u0430\\u0440\\u043e\\u043b|\\u5bc6\\u7801|\\u5bc6\\u78bc|\\u30d1\\u30b9\\u30ef\\u30fc\\u30c9|\\ube44\\ubc00\\ubc88\\ud638|kennwort|parol|adgangskode|kodeord|\\u015fifre|sifre|kata sandi|m\\u1eadt kh\\u1ea9u|\\u0643\\u0644\\u0645\\u0629 \\u0627\\u0644\\u0645\\u0631\\u0648\\u0631|\\u0643\\u0644\\u0645\\u0629 \\u0627\\u0644\\u0633\\u0631|\\u05e1\\u05d9\\u05e1\\u05de|\\u0e23\\u0e2b\\u0e31\\u0e2a\\u0e1c\\u0e48\\u0e32\\u0e19|\\u03ba\\u03c9\\u03b4\\u03b9\\u03ba|\\u092a\\u093e\\u0938\\u0935\\u0930\\u094d\\u0921/;
      // A box once a secret stays one, even with its dots taken off again.
      // A set of its own: `secrets` also decides what is kept from agents
      // and carried over a swap.
      var onceSecret = new WeakSet();
      function secretBox(el) {
        if (onceSecret.has(el)) return true;
        if (!secretNow(el)) return false;
        onceSecret.add(el);
        return true;
      }
      function secretNow(el) {
        if (passwordBox(el) || secrets.has(el)) return true;
        // Its words, not its autocomplete: a page that marks every box
        // new-password (blanket) does so on its name box too.
        if (saysSecret.test(words(el) + ' ' + (el.getAttribute('title') || '').toLowerCase() + ' ' + caption(el))) return true;
        try {
          var s = getComputedStyle(el);
          return (s.webkitTextSecurity || s.getPropertyValue('-webkit-text-security') || 'none') !== 'none';
        } catch (e) { return true; }
      }
      // The name box of a sign-in, and nothing else of it.
      function nameOf(el, verdict) {
        if (!verdict || secretBox(el)) return false;
        var both = pair(el);
        return !both || both.user === el;
      }
      // Asked again before every word about it: one box can be the name step
      // and then the password step without the caret leaving it.
      function stillNamed() {
        if (judged.named && secretBox(judged.el())) { judged.named = false; judged.typed = ''; }
        return judged.named;
      }
      // Where a frame's boxes are on the page: its frames' places added up.
      function offset() {
        var x = 0, y = 0;
        try {
          for (var w = window; w !== w.top; w = w.parent) {
            var f = w.frameElement, r = f.getBoundingClientRect(), s = w.parent.getComputedStyle(f);
            x += r.left + f.clientLeft + (parseFloat(s.paddingLeft) || 0);
            y += r.top + f.clientTop + (parseFloat(s.paddingTop) || 0);
          }
        } catch (e) { return null; }
        return { x: x, y: y };
      }
      function caret(scrolled) {
        var el = active();
        // The caret in a frame that runs this: the frame says where it is,
        // and follows a scroll of the page around it.
        if (isFrame(el)) {
          var frame = formsOf(el);
          if (frame) { if (scrolled === true) frame.moved(); return; }
        }
        // The boxes are only looked for with the caret in one: this runs on
        // every frame of every scroll, and looking goes through the whole page.
        if (scrolled !== true || judged.el() !== el) {
          var seen = judge(el);
          var coded = !seen && codeBox(el);
          // A sign-in frame of another origin: its sign-in boxes alone.
          generation = !seen && !coded && !remote ? generationFor(el) : null;
          var c = !seen && !coded && !remote ? cardsOn() : null;
          var card = c ? c.verdict(el) : null;
          // What the name box holds as the caret comes to it. From then on
          // only a keystroke changes it (the input listener below), not a
          // click in the box or the page's own writing.
          var named = nameOf(el, seen);
          var had = !named ? '' : judged.el() === el && judged.named ? judged.typed : String(el.value || '');
          judged = { el: weakly(el), verdict: seen, named: named, typed: had, code: coded, sure: coded && saysCode(el), card: card,
                     contact: !seen && !coded && !card && !remote && window.__officeContacts === true ? contactBox(el) : null };
          if (coded) codeAt = weakly(el);
        }
        var verdict = judged.verdict;
        var code = judged.code;
        // A box for your name, email, phone or address: your card's
        // details hang from it.
        var contact = judged.contact;
        // A box for a payment card: the cards saved in Lun hang from it.
        var card = judged.card;
        var rect = null;
        // A first step's name box: the accounts hang from it as from a
        // name box beside a password, and a pick puts in the name alone.
        var passwords = !!verdict;
        var name = !!(verdict && verdict.name);
        var wide = code ? judged.sure : !verdict || verdict.wide;
        if (passwords || generation || code || contact || card || forPasskeys(el)) {
          // A sign-in frame of another origin can't see where it sits on
          // the page: its box is said within it, and the page adds that.
          var r = el.getBoundingClientRect(), at = framed && !remote ? offset() : { x: 0, y: 0 };
          if (at && r.width > 0 && r.height > 0) rect = { x: r.left + at.x, y: r.top + at.y, w: r.width, h: r.height };
        }
        var typing = editable(el);
        // Cut off where no account's name is as long.
        var typed = rect && stillNamed() ? judged.typed.slice(0, 256) : '';
        // A frame the caret has left says nothing: where it went speaks,
        // and would be talked over. Unless it is a sign-in frame of
        // another origin: the page doesn't speak for that one's boxes
        // (FormRelay), so it says the caret left.
        if (framed && !remote && !rect && !document.hasFocus()) return;
        var now = typing + (rect ? ' ' + passwords + ' ' + name + ' ' + wide + ' ' + code + ' ' + contact + ' ' + card + ' ' + (generation && generation.id) + ' ' + rect.x + ' ' + rect.y + ' ' + rect.w + ' ' + rect.h + ' ' + typed : '');
        if (scrolled === true && now === said) return;
        said = now;
        // One that is gone since was in another form too.
        var from = hungFrom();
        if (rect && from !== null && from !== el && (!from || contactScope(from) !== contactScope(el))) {
          window.webkit.messageHandlers.officeForms.postMessage({ kind: 'focus', typing: typing, rect: null });
        }
        hungFrom = weakly(rect ? el : null);
        window.webkit.messageHandlers.officeForms.postMessage({
          kind: 'focus',
          typing: typing,
          rect: rect,
          passwords: passwords,
          name: name,
          wide: wide,
          code: code,
          contact: contact,
          card: card,
          generate: generation && { id: generation.id, rules: generation.rules, min: generation.min, max: generation.max },
          box: card ? cards.idOf(el) : contact ? boxId(el) : null,
          typed: typed
        });
      }

      // The box moves when the page scrolls or the window changes size, and
      // whatever hangs from it has to move too. Once a frame at most, and
      // only when something did change: with the caret nowhere near a sign-in,
      // every frame of every scroll used to send the same answer again.
      var moving = false;
      function moved() {
        if (moving) return;
        moving = true;
        requestAnimationFrame(function () { moving = false; caret(true); });
      }
      window.addEventListener('scroll', moved, true);
      window.addEventListener('resize', moved);

      // A page's full screen, in and out. WebKit's own state says it first
      // (Tab.immersed follows web.fullscreenState): in once WebKit has the
      // page in its window, back as it starts to give it back. This comes
      // after each and is only a fallback. It used to be said early, on the
      // request itself, which laid the page out at the whole window's size
      // in ours a moment before WebKit took it, and the way back then
      // started from that size.
      function immersed() {
        var on = !!(document.fullscreenElement || document.webkitFullscreenElement);
        window.webkit.messageHandlers.officeForms.postMessage({
          kind: 'fullscreen', on: on
        });
      }
      if (!framed) {
        document.addEventListener('fullscreenchange', immersed, true);
        document.addEventListener('webkitfullscreenchange', immersed, true);
      }

      document.addEventListener('focusin', caret, true);
      // A keystroke in a sign-in's name box: the accounts under it narrow.
      // Only a real one, never an input event the page makes up, and one in
      // any other box costs nothing. Read a beat later, not as it lands:
      // this runs before the page's own listeners, and a page that makes the
      // box its password's on the first letter would have that letter said.
      document.addEventListener('input', function (e) {
        // Something in the box: no longer one to make a password up for.
        if (generation && boxOf(e) === judged.el()) { caret(); return; }
        if (!e.isTrusted || !judged.named || boxOf(e) !== judged.el()) return;
        var el = judged.el();
        if (!stillNamed()) { caret(true); return; }
        setTimeout(function () {
          if (judged.el() !== el) return;
          if (stillNamed()) judged.typed = String(el.value || '');
          caret(true);
        }, 120);
      }, true);
      document.addEventListener('focusout', function () { setTimeout(caret, 0); }, true);
      document.addEventListener('mouseup', function () { setTimeout(caret, 0); }, true);
      caret();
    })();
    """
}
