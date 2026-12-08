import Foundation

// Google Docs' "Paste without formatting" and "Paste from Markdown" (#1181).
//
// Docs turns "Paste without formatting" on, and registers what it does, only
// when navigator.userAgent names Chrome or Firefox. Under a Safari name it
// stays greyed out, and "Paste from Markdown", which hands its work to it,
// does nothing when clicked. The paste itself is one WebKit has:
// execCommand("Paste"), with WebKit's own Paste button to confirm it, and
// Docs' own test for that path already lets Safari 13 and later through.
//
// So, in a document's editor only, in the page's own world ahead of its
// scripts, navigator names Chrome. Nothing is added besides the name: no
// window.chrome and no Chrome-only functions, so whatever Docs looks for
// before using it still finds WebKit's. The request still names Lun, and so
// does every other Google page: the Docs home, Sheets, Slides and the
// sign-in, which turns away a Safari engine naming Chrome (see
// ChromeOnlySites.swift). The top frame only. Page-world patches show their
// source, never hidden (see LiveRate.swift).

enum DocsPaste {
    static let host = "docs.google.com"

    /// A document's editor: /document/d/<id>/…, and /document/u/<n>/d/<id>/…
    /// when an account is picked.
    static func applies(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.host()?.lowercased() == host else { return false }
        return editor(url.path)
    }

    static func editor(_ path: String) -> Bool {
        path.range(of: #"^/document/(u/\d+/)?d/[^/]+"#, options: .regularExpression) != nil
    }

    /// In the page's own world, the main frame, before any of the page's
    /// scripts.
    static var page: String {
        """
        (function () {
          'use strict';
          if (window.top !== window || location.hostname !== '\(host)' ||
              !/^\\/document\\/(u\\/\\d+\\/)?d\\/[^\\/]+/.test(location.pathname)) return;
          try {
            var ua = navigator.userAgent;
            if (/ Chrome\\//.test(ua)) return;
            var chrome = ua.replace(/ Version\\/[\\d.]+.*$/, '').replace(/ Safari\\/[\\d.]+$/, '') +
              ' Chrome/\(Crx.chromeVersion) Safari/537.36';
            var version = chrome.replace(/^Mozilla\\//, '');
            Object.defineProperty(Navigator.prototype, 'userAgent', { get: function () { return chrome; }, configurable: true, enumerable: true });
            Object.defineProperty(Navigator.prototype, 'appVersion', { get: function () { return version; }, configurable: true, enumerable: true });
          } catch (e) {}
        })();
        """
    }
}
