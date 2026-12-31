import Foundation
import WebKit

// The worlds Lun's own scripts run in, beside a page's (see Web.world).
//
// From macOS 27 a world can be made with a configuration
// (WKContentWorld.Configuration), and Lun's are made with two things in it:
//
// - none of them shows in the Web Inspector: somebody inspecting their own
//   site finds their own scripts there and an extension's, not Lun's;
// - `Web.world` and the cookie banners' see into closed shadow roots, where
//   some sign-ins, players and consent dialogs are kept: find in page, a
//   saved password, a translation, a dark page and an agent's read get there
//   as they get into an open one. The page itself sees no more than before.
//
// All of `Web.world`, rather than a world apart for the agents' scripts:
// what makes a field secret is kept there by the sign-in script and read by
// the agents' (__searchSecrets, __searchWatchSwaps), and in a world of their
// own they would hand over a password shown as text.
//
// WebKit opens too much, though: in such a world the insides of its own
// controls are shadow roots like any other. An <input type=password> has one
// with the password in it as plain text, and so do text boxes, <details>,
// <video>. No script of Lun's expects that: an outline would read the
// password out, a dark page would restyle every box. And a closed root is
// how somebody else's piece keeps apart: an extension's menu, a captcha.
// `guarding` runs first in the world and leaves only the page's own closed
// roots open to the scripts after it, so none of them has to know.
//
// Before macOS 27 nothing here changes anything: the worlds are the named
// ones they were, and see open roots only.

enum OwnWorlds {
    /// Whether the worlds made with `closedRoots` see into them, on this Mac.
    static let closedRoots: Bool = {
        #if compiler(>=6.4)
        if #available(macOS 27, *) { return true }
        #endif
        return early
    }()

    /// A world for scripts of Lun's. Each call makes another from macOS 27,
    /// one no name leads back to: keep it for the app's life, since the
    /// scripts and the handlers they post to must be given the same one.
    @MainActor static func make(_ name: String, closedRoots: Bool = false) -> WKContentWorld {
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            let wanted = WKContentWorld.Configuration()
            wanted.allowAccessingClosedShadowRoots = closedRoots
            wanted.isInspectable = false
            return WKContentWorld(configuration: wanted)
        }
        #endif
        #if DEBUG
        if early, let world = earlier(name, closedRoots: closedRoots) { return world }
        #endif
        return WKContentWorld.world(name: name)
    }

    // MARK: - trying it before macOS 27

    /// A hidden probe asked to run as on macOS 27 (LUN_CLOSED_ROOTS=1),
    /// through the private form the setting had before it was public. Only
    /// in a debug build, and only in a test's world.
    private static let early: Bool = {
        #if DEBUG
        return Store.testing && getenv("LUN_CLOSED_ROOTS") != nil && NSClassFromString(earlierName) != nil
        #else
        return false
        #endif
    }()

    #if DEBUG
    private static let earlierName = "_WKContentWorldConfiguration"

    /// As `make`, through macOS 26's private form, or nil where there is none.
    @MainActor static func earlier(_ name: String, closedRoots: Bool) -> WKContentWorld? {
        let make = NSSelectorFromString("_worldWithConfiguration:")
        guard let kind = NSClassFromString(earlierName) as? NSObject.Type,
              kind.instancesRespond(to: NSSelectorFromString("setAllowAccessToClosedShadowRoots:")),
              kind.instancesRespond(to: NSSelectorFromString("setInspectable:")),
              kind.instancesRespond(to: NSSelectorFromString("setName:")),
              (WKContentWorld.self as AnyObject).responds(to: make) else { return nil }
        let wanted = kind.init()
        wanted.setValue(name, forKey: "name")
        wanted.setValue(closedRoots, forKey: "allowAccessToClosedShadowRoots")
        wanted.setValue(false, forKey: "inspectable")
        return (WKContentWorld.self as AnyObject).perform(make, with: wanted)?.takeUnretainedValue() as? WKContentWorld
    }
    #endif

    // MARK: - what the scripts there may enter

    /// Ahead of any script that reads `shadowRoot` in a world that sees
    /// closed roots; nothing where none does.
    static let guarded = closedRoots ? guarding : ""

    /// Makes `shadowRoot` and an event's path answer for open roots and the
    /// page's own closed ones, and as they always did for the rest. Once in
    /// each document's world, however often it is run.
    ///
    /// A closed root is left shut when it is:
    /// - the browser's own, inside a control of the page;
    /// - on an element outside the body, where Lun puts its own marks and
    ///   some extensions their panels, or on the body itself, as a challenge
    ///   page's is;
    /// - on a custom element nobody has defined, as an extension's are: its
    ///   scripts can make one in a page and not define it there;
    /// - holding something of an extension's (its address on a frame, a
    ///   sheet, a picture or in a style), or a frame of another site's, as a
    ///   captcha does.
    ///
    /// An extension's root with none of those can't be told from the page's.
    static let guarding = #"""
    (function () {
      var proto = Element.prototype, was = Object.getOwnPropertyDescriptor(proto, 'shadowRoot');
      if (!was || !was.get || was.get.lun) return;
      var rootOf = was.get, pathOf = Event.prototype.composedPath, sheets = new WeakMap();
      var theirs = '[src*="-extension://"],[href*="-extension://"],[style*="-extension://"]';
      function elsewhere(frame) {
        var at = frame.src || frame.data || '';
        if (!at || /^about:/i.test(at)) return false;
        try { return new URL(at).origin !== self.origin; } catch (e) { return true; }
      }
      function extension(sheet) {
        if (!sheets.has(sheet)) sheets.set(sheet, sheet.textContent.indexOf('-extension://') >= 0);
        return sheets.get(sheet);
      }
      function pages(root) {
        var host = root.host, doc = host.ownerDocument, body = doc.body, some = Array.prototype.some;
        if (host.getRootNode() === doc && (!body || host === body || !body.contains(host))) return false;
        if (host.localName.indexOf('-') > 0 && !host.matches(':defined')) return false;
        return !root.querySelector(theirs) && !some.call(root.querySelectorAll('iframe,frame,embed,object'), elsewhere) &&
          !some.call(root.querySelectorAll('style'), extension);
      }
      function shut(root) { return root.mode !== 'open' && (root.mode !== 'closed' || !pages(root)); }
      function get() {
        var root = rootOf.call(this);
        return root && !shut(root) ? root : null;
      }
      get.lun = true;
      Object.defineProperty(proto, 'shadowRoot', { configurable: true, enumerable: true, get: get });
      Event.prototype.composedPath = function () {
        var path = pathOf.call(this);
        var left = path.filter(function (n) { return n.nodeType === 11 && n.host && shut(n); });
        if (!left.length) return path;
        return path.filter(function (n) {
          for (var r = n.getRootNode ? n.getRootNode() : null; r && r.host; r = r.host.getRootNode()) if (left.indexOf(r) >= 0) return false;
          return true;
        });
      };
    })();

    """#
}
