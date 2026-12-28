import AppKit
import ImageIO
import WebKit

// What a tab in the sidebar's player says it plays, and its Next and
// Previous (Player.swift).
//
// A page tells the system what it plays through navigator.mediaSession: a
// title, an artist, covers in several sizes, and a handler for each button
// it can take. The title, the artist and the covers are read from Search's
// own world. The handlers can't be: a page only ever hands them over, so
// `page` below keeps the two the row has buttons for, in the page's own
// world, as Meet's is kept (MeetPiP.swift).
//
// Read only while the tab has a row, as the row comes and then when
// something says it changed: the page setting what it plays or a handler,
// its title changing, its sound coming back, a button of the row's pressed.
// Nothing asks on a clock.
//
// WebKit has an observer of its own for this, private
// (_setNowPlayingMetadataObserver:). Tried: called with an empty title and
// artist for a page out of sight, and not again for its next track.
//
// The main frame's alone: a player embedded from another site has the
// page's own title and icon, as before.

/// The track a page says it plays, and which buttons it takes.
struct Playing: Equatable {
    /// The media session's own names for them.
    enum Step: String, CaseIterable {
        case previoustrack, nexttrack

        var label: String { self == .nexttrack ? "Next Track" : "Previous Track" }
        var symbol: String { self == .nexttrack ? "forward.fill" : "backward.fill" }
    }

    /// Empty for a page that hasn't said: the tab's own title stands.
    var title = ""
    /// Only ever beside a title.
    var artist = ""
    var cover: URL?
    var takes: Set<Step> = []

    /// From what `PlayerTrack.look` answers.
    init(_ answer: Any?) {
        guard let said = answer as? [String: Any] else { return }
        title = Self.line(said["title"])
        if !title.isEmpty { artist = Self.line(said["artist"]) }
        cover = Self.cover(of: said["art"] as? [[String]] ?? [])
        takes = Set((said["can"] as? String ?? "").split(separator: " ").compactMap { Step(rawValue: String($0)) })
    }

    /// On one line, whatever the page put in it.
    private static func line(_ text: Any?) -> String {
        (text as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The smallest of a page's covers that is as large as it is drawn;
    /// failing that one with no size given, and then the largest there is.
    /// Each is its address, its sizes ("96x96 128x128") and its kind. One
    /// that is a blob is the page's own, out of reach from here, and an SVG
    /// is never decoded in Search's process (#680): the next is taken, or
    /// none, and the row has the site's icon.
    static func cover(of art: [[String]]) -> URL? {
        var best: (url: URL, rank: Int)?
        for one in art where one.count == 3 {
            guard !one[2].lowercased().contains("svg"), let url = URL(string: one[0]),
                  let scheme = url.scheme?.lowercased(), ["https", "http", "data"].contains(scheme) else { continue }
            let sides = one[1].lowercased().split(separator: " ").compactMap { size -> Int? in
                let numbers = size.split(separator: "x").compactMap { Int($0) }
                return numbers.count == 2 ? min(numbers[0], numbers[1]) : nil
            }
            // Lowest first: 34 and up as they are, the unknown, the small.
            let rank = sides.filter { $0 >= Covers.side }.min()
                ?? sides.max().map { 200_000 - $0 } ?? 100_000
            if best.map({ rank < $0.rank }) ?? true { best = (url, rank) }
        }
        return best?.url
    }
}

/// A tab's track, for its row.
@MainActor
final class PlayerTrack: NSObject, ObservableObject, WKScriptMessageHandler {
    static let name = "officeTrack"

    weak var tab: Tab?
    @Published private(set) var now = Playing(nil)
    /// Its cover, once it is in. The one before stays up until then.
    @Published private(set) var art: NSImage?
    /// Next or Previous was pressed a moment ago: quiet between the two
    /// tracks, the tab keeps its row under the pointer (Browser.heard).
    private(set) var skipping = false
    /// How long a page has to start the next one.
    static let gap: TimeInterval = 5

    /// How many rows show it.
    private var rows = 0
    private var reading = false
    private var again = false
    private var skips = 0
    /// The cover `art` is, or is about to be.
    private var worn: URL?

    // MARK: - the page's side

    /// In the page's own world, the main frame, before the page's scripts:
    /// the page's two handlers are kept, and Search's world told when they
    /// or what plays is set. A titled page alone doesn't do: most radio
    /// sites keep one title all day.
    ///
    /// The page's own call comes first, with what it was given, and its
    /// answer or its error is the page's. Nothing is hidden, and nothing is
    /// added to a page that never uses mediaSession but these two wrapped.
    /// Around MeetPiP's or under it, each keeps the names that are its own.
    /// The events carry words alone, and calling a page's handler is
    /// nothing the page couldn't do itself. Kept without comments: every
    /// page carries it.
    static let page = """
    (function () {
      var media = window.MediaSession && MediaSession.prototype;
      var set = media && media.setActionHandler, data = media && Object.getOwnPropertyDescriptor(media, 'metadata');
      if (!set || !data || !data.set) return;
      var call = Reflect.apply, target = EventTarget.prototype, listen = target.addEventListener;
      var send = target.dispatchEvent, Custom = CustomEvent;
      var kept = { __proto__: null, previoustrack: null, nexttrack: null }, used = false;
      function say() {
        var can = (kept.previoustrack ? 'previoustrack ' : '') + (kept.nexttrack ? 'nexttrack' : '');
        call(send, window, [new Custom('__searchTrack:say', { detail: can })]);
      }
      function changed() {
        if (!used) {
          used = true;
          call(listen, window, ['__searchTrack:ask', say]);
          call(listen, window, ['__searchTrack:go', function (e) {
            var action = e.detail, handler = kept[action];
            if (handler) handler({ action: action });
          }]);
        }
        say();
      }
      Object.defineProperty(media, 'setActionHandler', { value: function setActionHandler(action, handler) {
        var answer = call(set, this, arguments);
        if (action === 'nexttrack' || action === 'previoustrack') {
          kept[action] = typeof handler === 'function' ? handler : null;
          changed();
        }
        return answer;
      } });
      Object.defineProperty(media, 'metadata', { set: function (metadata) {
        call(data.set, this, [metadata]);
        changed();
      } });
    })();
    """

    /// Run in Search's world: what the page plays, as it is now. From then
    /// on the page's word that it changed is passed on, once for each time
    /// it was read, so a page that sets it many times a second is heard no
    /// oftener than it is looked at.
    static let look = """
    (function () {
      var kept = window.__officeTrack;
      if (!kept) {
        kept = window.__officeTrack = { can: '', told: true };
        window.addEventListener('__searchTrack:say', function (e) {
          kept.can = typeof e.detail === 'string' ? e.detail.slice(0, 40) : '';
          var h = window.webkit && webkit.messageHandlers && webkit.messageHandlers.\(name);
          if (kept.told || !h) return;
          kept.told = true;
          h.postMessage('new');
        });
      }
      kept.told = true;
      window.dispatchEvent(new CustomEvent('__searchTrack:ask'));
      kept.told = false;
      var said = { title: '', artist: '', art: [], can: kept.can };
      try {
        var media = navigator.mediaSession && navigator.mediaSession.metadata;
        if (media) {
          said.title = String(media.title || '').slice(0, 300);
          said.artist = String(media.artist || '').slice(0, 300);
          for (var i = 0; i < media.artwork.length && i < 12; i++) {
            var one = media.artwork[i], src = String(one.src || '');
            if (src.length > (/^data:/i.test(src) ? 300000 : 4000)) continue;
            said.art.push([src, String(one.sizes || '').slice(0, 100), String(one.type || '').slice(0, 100)]);
          }
        }
      } catch (e) {}
      return said;
    })()
    """

    /// The page's own handler, called as the keyboard's keys call it.
    static func go(_ step: Playing.Step) -> String {
        "window.dispatchEvent(new CustomEvent('__searchTrack:go', { detail: '\(step.rawValue)' })); 1"
    }

    /// The page says it changed. In a moment, as a page sets a track in
    /// several steps, and some set the same one over and over.
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let web = message.webView, web === tab?.built else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            MainActor.assumeIsolated { self?.read() }
        }
    }

    // MARK: - the row's side

    func shown() {
        rows += 1
        read()
    }

    func gone() { rows = max(0, rows - 1) }

    /// What the page plays, asked now. Nothing for a tab with no row.
    func read() {
        guard rows > 0, let web = tab?.built else { return }
        guard !reading else { return again = true }
        reading = true
        web.evaluateInSearch(Self.look) { [weak self, weak web] answer in
            guard let self else { return }
            reading = false
            if let web, web === tab?.built { take(Playing(answer)) }
            if again {
                again = false
                read()
            }
        }
    }

    func take(_ playing: Playing) {
        if now != playing { now = playing }
        guard worn != playing.cover else { return }
        worn = playing.cover
        guard let cover = playing.cover, let tab else { return art = nil }
        let route = BrowserProxy.shared.route(of: tab.store), shy = tab.shy
        Task { [weak self] in
            let image = await Covers.image(at: cover, route: route, shy: shy)
            guard let self, worn == cover else { return }
            art = image
        }
    }

    /// The page's own next or previous track, with a gesture of Search's,
    /// as a click on its button would have, and in a tab out of sight in
    /// any space. Paused from the row, the tab is let play first: the page
    /// can start nothing while WebKit holds its media, and what it asked
    /// for then stayed refused. So the next track plays, as one press on
    /// it says.
    func press(_ step: Playing.Step) {
        guard let tab, let web = tab.built, now.takes.contains(step) else { return }
        Store.interacted(with: web)
        keep()
        if tab.stilled { tab.playAgain() }
        web.evaluateInSearch(Self.go(step)) { [weak self] _ in self?.read() }
    }

    private func keep() {
        skipping = true
        skips += 1
        let this = skips
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.gap) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.skips == this, self.skipping else { return }
                self.skipping = false
                // Nothing came: gone as any tab gone quiet.
                if let tab = self.tab { (tab.delegate as? Browser)?.heard(tab, noisy: tab.noisy, stilled: tab.stilled) }
            }
        }
    }

    /// The row's cross.
    func putAway() {
        skipping = false
        tab?.handPause()
    }

    /// Another page in the tab. A site that has a page for each track went
    /// to the next one's: its row stays the moment a press gives it.
    func left() {
        take(Playing(nil))
    }

    /// The tab put down, its page with it.
    func forget() {
        skipping = false
        left()
    }
}

/// The covers, loaded as a site's icons are (SiteIcons.swift): Search's own
/// request, through the proxy of the tab's space, with no cookies sent and
/// none kept, and nothing written down. A few in memory, so going back and
/// forth between two tracks asks for nothing; a private tab's not at all.
enum Covers {
    /// Pixels a side: a row's icon at its largest (Player.swift), on a
    /// Retina screen.
    nonisolated static let side = 34

    @MainActor private static let kept: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 24
        return cache
    }()

    @MainActor static func image(at url: URL, route: String?, shy: Bool) async -> NSImage? {
        let web = url.scheme?.lowercased() != "data"
        if web, !shy, let had = kept.object(forKey: url as NSURL) { return had }
        guard let data = web ? await fetch(url, route: route, shy: shy) : await inline(url),
              let small = await small(data) else { return nil }
        let image = NSImage(cgImage: small, size: NSSize(width: side / 2, height: side / 2))
        if web, !shy { kept.setObject(image, forKey: url as NSURL) }
        return image
    }

    nonisolated private static func fetch(_ url: URL, route: String?, shy: Bool) async -> Data? {
        let session = ProxyNetwork.kept(shy ? "covers-private" : "covers", route: route) {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 8
            config.httpCookieStorage = nil
            config.httpShouldSetCookies = false
            config.urlCache = nil
            ProxyNetwork.stamp(config, route: route)
            return URLSession(configuration: config)
        }
        // Two megabytes at most.
        guard let (data, response) = try? await Favicons.readIcon(url, session: session),
              let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status) else { return nil }
        return data
    }

    /// The bytes in a data: address. In base64, as every picture is.
    nonisolated static func inline(_ url: URL) async -> Data? {
        let text = url.absoluteString
        guard let comma = text.firstIndex(of: ","), text[..<comma].lowercased().hasSuffix(";base64") else { return nil }
        let bytes = String(text[text.index(after: comma)...])
        return Data(base64Encoded: bytes.removingPercentEncoding ?? bytes, options: .ignoreUnknownCharacters)
    }

    /// Cut square from its middle, a video's still being wider than high,
    /// and decoded off the main thread straight to the size drawn. Only the
    /// kinds a site's icon may be, no larger than 4096 pixels a side.
    nonisolated static func small(_ data: Data) async -> CGImage? {
        await Task.detached(priority: .utility) { () -> CGImage? in
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
                  let kind = CGImageSourceGetType(source) as String?, Favicons.kinds.contains(kind),
                  let said = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let wide = said[kCGImagePropertyPixelWidth] as? Int, let high = said[kCGImagePropertyPixelHeight] as? Int,
                  wide > 0, high > 0, wide <= 4096, high <= 4096 else { return nil }
            // The short side at the size drawn; a strip of a picture, less.
            let long = min(side * 8, (side * max(wide, high) + min(wide, high) - 1) / min(wide, high))
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: long,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary) else { return nil }
            let edge = min(image.width, image.height)
            return image.cropping(to: CGRect(x: (image.width - edge) / 2, y: (image.height - edge) / 2, width: edge, height: edge))
        }.value
    }
}
