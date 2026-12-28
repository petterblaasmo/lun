import WebKit

// The site the field has filled in, made ready before Return.
//
// Going to a site starts with finding it and shaking hands with it, and all
// of that waited for Return, though the field had known where it would go
// since the third letter. So once you have stopped typing for a moment, the
// blank tab's page, already warm (Browser.warmBlank), is asked to have the
// connection standing. Nothing is asked for over it: no page, no cookie, no
// address beyond the site's name.
//
// Only a site you have been to, so a half-typed word never says anything to
// anyone new. And never where it could go another way than the page will: in
// a private tab, with a proxy, or from another space's store.

@MainActor
final class ServerAhead {
    /// As long as a stop between two words is, not one between two keys.
    static let pause: TimeInterval = 0.15

    /// The site to have ready for `place`, where Return would go; nil for
    /// none. `asked`: the ones asked for already, by name. `visited`:
    /// whether History has been to a site by that name.
    static func site(for place: URL?, shy: Bool, proxied: Bool, sameStore: Bool,
                     asked: Set<String>, visited: (String) -> Bool) -> URL? {
        guard !shy, !proxied, sameStore,
              let place, place.scheme?.lowercased() == "https",
              // This Mac and the network it is on: nothing to win there.
              !HTTPSFirst.local(place),
              let host = place.host()?.lowercased(), !asked.contains(host), visited(host),
              var parts = URLComponents(url: place, resolvingAgainstBaseURL: false) else { return nil }
        parts.user = nil
        parts.password = nil
        parts.path = "/"
        parts.query = nil
        parts.fragment = nil
        return parts.url
    }

    /// Asks WebKit; another in a test.
    var connect: (WKWebView, URL) -> Void = { page, site in
        // Private, so asked first: a WebKit without it is left alone.
        let selector = NSSelectorFromString("_preconnectToServer:")
        guard page.responds(to: selector) else { return }
        page.perform(selector, with: site as NSURL)
    }

    private var waiting: DispatchWorkItem?
    /// Asked for from this blank tab: once each, however the words change.
    private var asked: Set<String> = []
    private var tab: Tab.ID?

    func stop() {
        waiting?.cancel()
        waiting = nil
    }

    /// A key typed in `tab`'s field, blank and with its page made.
    func typed(in tab: Tab, of browser: Browser) {
        stop()
        let work = DispatchWorkItem { [weak self, weak tab, weak browser] in
            guard let self, let tab, let browser else { return }
            self.waiting = nil
            self.ask(tab, browser)
        }
        waiting = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.pause, execute: work)
    }

    private func ask(_ tab: Tab, _ browser: Browser) {
        guard tab.isBlank, browser.active === tab, let page = tab.built else { return }
        if self.tab != tab.id {
            self.tab = tab.id
            asked = []
        }
        let proxy = BrowserProxy.shared
        guard let site = Self.site(for: browser.returnPlace, shy: tab.shy || browser.isPrivate,
                                   proxied: proxy.effective(route: proxy.route(of: tab.store)) != nil,
                                   sameStore: tab.store === Spaces.store(for: browser.spaceID),
                                   asked: asked, visited: { browser.history.hasBeen(to: $0) }),
              let host = site.host()?.lowercased() else { return }
        asked.insert(host)
        connect(page, site)
    }
}
