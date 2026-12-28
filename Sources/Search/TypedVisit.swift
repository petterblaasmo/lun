import Foundation

/// An address typed into the field, until its page is in.
///
/// An address you typed that sends you to another site (twitter.com to
/// x.com) is kept in History beside the page it led to, so its first letters
/// finish it next time. It counted for whatever page came in within thirty
/// seconds: one that failed, with any other page opened after it, was kept
/// as if it had led there, and was then offered while typing (#2596). So it
/// is tied to the page load it started.
///
/// A redirect stays in the same load. What is a new load to WebKit and still
/// the same address to you is one to the same site: tried again by itself
/// (DNSRetry), over http:// where https:// had nothing (HTTPSGuess, HTTPS
/// first), or by Try again. And once the address has given a page, that page
/// may send you on as it likes, by a script before it was all in too.
struct TypedVisit {
    let url: URL
    /// The load that is the address's own: a WKNavigation.
    private var load: AnyObject?
    private var arrived = false

    init(_ url: URL) { self.url = url }

    /// A load to `address` began in the tab. False once it is another
    /// page's, and the typed address is done with.
    mutating func began(_ load: AnyObject, to address: URL?) -> Bool {
        if self.load === load { return true }
        guard arrived || TypedVisit.site(address) == TypedVisit.site(url) else {
            // Before its own has begun, one already under way is only late.
            return self.load == nil
        }
        self.load = load
        return true
    }

    /// The page of `load` came in, its first bytes.
    mutating func came(_ load: AnyObject?) {
        if let load, self.load === load { arrived = true }
    }

    /// Whether it was this address that led to the page that has now come in
    /// whole with `load`.
    func led(to load: AnyObject?) -> Bool {
        load != nil && self.load === load
    }

    private static func site(_ url: URL?) -> String? {
        url?.host().map { History.stripped($0) }
    }
}
