import Foundation

// Sites that turn away every browser but Chrome before they look at anything
// else, and work once they see it (#707).
//
// Superhuman Mail (mail.superhuman.com) runs on its own Chrome extension,
// which Lun installs from the Chrome Web Store. Before it loads, the page
// asks whether this is Chrome: window.chrome and
// window.webkitRequestFileSystem must both be there, and navigator.appVersion
// must name Chrome 114 or later. In Lun neither was, so even with the
// extension in, "Get Started" led to Superhuman's desktop app download.
//
// window.chrome is the extension's to give: a page its extension lists gets
// chrome.runtime (ExtensionExternal.swift), and that is how Superhuman talks
// to it. So, on these sites only, in the page's own world ahead of its
// scripts, navigator names Chrome and webkitRequestFileSystem is there. With
// the extension in, the page goes on to sign in; without it there is still no
// window.chrome, and Superhuman offers its desktop app as before.
//
// The top frame only, and only while it is on the site: a sign-in at Google
// or Microsoft, in a frame or after a redirect that wasn't armed again, sees
// Lun, since a Safari engine naming Chrome is what their sign-in turns away
// (see ExtensionExternal.allowed). Page-world patches show their source,
// never hidden (see LiveRate.swift).

enum ChromeOnlySites {
    /// Hosts that ask for Chrome by name and by Chrome's own functions.
    static let hosts: Set<String> = ["mail.superhuman.com"]

    static func applies(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", let host = url.host()?.lowercased() else { return false }
        return hosts.contains(host)
    }

    /// In the page's own world, the main frame, before any of the page's
    /// scripts.
    static var page: String {
        let hostList = hosts.sorted().map { "'\($0)'" }.joined(separator: ", ")
        return """
        (function () {
          'use strict';
          if (window.top !== window || [\(hostList)].indexOf(location.hostname) < 0) return;
          try {
            var ua = navigator.userAgent;
            if (!/ Chrome\\//.test(ua)) {
              var chrome = ua.replace(/ Version\\/[\\d.]+.*$/, '').replace(/ Safari\\/[\\d.]+$/, '') +
                ' Chrome/\(Crx.chromeVersion) Safari/537.36';
              var version = chrome.replace(/^Mozilla\\//, '');
              Object.defineProperty(Navigator.prototype, 'userAgent', { get: function () { return chrome; }, configurable: true, enumerable: true });
              Object.defineProperty(Navigator.prototype, 'appVersion', { get: function () { return version; }, configurable: true, enumerable: true });
            }
          } catch (e) {}
          // Only looked for, never used. Called, it fails as Chrome's does
          // where the old file system is turned off, later and never at once.
          if (typeof window.webkitRequestFileSystem === 'undefined') {
            var requestFileSystem = function webkitRequestFileSystem(type, size, success, failure) {
              if (typeof failure !== 'function') return;
              setTimeout(function () { failure(new DOMException('The operation is not supported.', 'NotSupportedError')); }, 0);
            };
            try {
              Object.defineProperty(window, 'webkitRequestFileSystem', { value: requestFileSystem, configurable: true, writable: true, enumerable: false });
            } catch (e) {}
          }
        })();
        """
    }
}
