import AppKit
import ImageIO
import SwiftUI

// History, Bookmarks, Archived Tabs and Downloads list sites by their icons,
// and only an open tab fetches one (Favicons.fetch): a site visited once a
// month ago, or bookmarked on another Mac, wore a globe. A row on screen
// whose site has no icon kept asks the site itself — its page's
// <link rel=icon>, or its /favicon.ico — and never anyone else for it.
//
// Once a session per site, whatever came back: a site with no icon, or one
// that didn't answer, isn't asked again until the next launch. Four at a
// time, and only for rows still on screen when their turn comes. Never from
// a private window, and never for a download made in a private tab.

@MainActor
final class SiteIcons: ObservableObject {
    static let shared = SiteIcons()

    /// The bytes of a site's icon, asked for at its root address; nil for
    /// none. A test hands in its own: a test run never reaches the network.
    typealias Fetcher = (URL) async -> Data?

    var fetcher: Fetcher
    private let icons: Favicons

    /// Asked at once, at most.
    static let most = 4

    /// Each site asked this session, by its icon's name for it
    /// (Favicons.site): asked once, whatever came back.
    private(set) var asked: Set<String> = []
    /// The ones that had nothing usable, or didn't answer.
    private(set) var failed: Set<String> = []
    /// Waiting their turn, oldest first.
    private var waiting: [(site: String, root: URL)] = []
    /// How many rows on screen want each site waiting.
    private var wanting: [String: Int] = [:]
    private(set) var running = 0
    /// Changes when an icon arrives, so the rows showing it are drawn again.
    @Published private(set) var arrivals = 0

    init(icons: Favicons? = nil, fetcher: Fetcher? = nil) {
        self.icons = icons ?? .shared
        if let fetcher {
            self.fetcher = fetcher
        } else if Store.testing {
            self.fetcher = { _ in nil }
        } else {
            self.fetcher = { await SiteIcons.fromSite($0) }
        }
    }

    /// The icon a row shows for an address, from what is kept.
    func icon(for url: URL?) -> NSImage? { icons.cached(for: url) }

    /// The icon a row shows for a site named by its host alone.
    func icon(host: String) -> NSImage? { icons.cached(host) ?? icons.cached("www." + host) }

    /// A row for `url` came on screen: its site is asked for its icon if
    /// none is kept and it hasn't been asked this session.
    func want(_ url: URL?) {
        guard let url, let root = SiteIcons.root(of: url), let site = Favicons.site(url) else { return }
        if waiting.contains(where: { $0.site == site }) {
            wanting[site, default: 0] += 1
            return
        }
        guard !asked.contains(site), icons.cached(for: url) == nil else { return }
        asked.insert(site)
        wanting[site] = 1
        waiting.append((site, root))
        pump()
    }

    /// A row for `url` went off screen: its site, still waiting and wanted
    /// by no other row, isn't asked after all — until a row of it is back.
    func unwant(_ url: URL?) {
        guard let url, let site = Favicons.site(url), let count = wanting[site] else { return }
        guard count <= 1 else {
            wanting[site] = count - 1
            return
        }
        wanting[site] = nil
        guard let index = waiting.firstIndex(where: { $0.site == site }) else { return }
        waiting.remove(at: index)
        asked.remove(site)
    }

    /// Every site may be asked again: for a test drawing the lists afresh.
    func forget() {
        asked.removeAll()
        failed.removeAll()
        waiting.removeAll()
        wanting.removeAll()
    }

    private func pump() {
        while running < SiteIcons.most, !waiting.isEmpty {
            let next = waiting.removeFirst()
            wanting[next.site] = nil
            running += 1
            let fetcher = self.fetcher
            Task { @MainActor in
                let data = await fetcher(next.root)
                var kept = false
                if let data { kept = await self.icons.adopt(data, for: next.site) }
                if kept { self.arrivals += 1 } else { self.failed.insert(next.site) }
                self.running -= 1
                self.pump()
            }
        }
    }

    /// The site's own address and nothing else of the row's: no path, no
    /// query, no name or password. Only the web's two schemes.
    nonisolated static func root(of url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host(), !host.isEmpty
        else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.port = url.port
        parts.path = "/"
        return parts.url
    }

    // MARK: - from the site itself

    /// The page at the site's root read for the icons it declares, best
    /// first as a tab's are ranked (Favicons.rank), then the site's
    /// /favicon.ico; the first that is a picture. Through the proxy pages
    /// take, with no cookies sent and none kept.
    nonisolated static func fromSite(_ root: URL) async -> Data? {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpCookieStorage = nil
        config.urlCache = nil
        ProxyNetwork.stamp(config)
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var page = root
        var declared: [[String: String]] = []
        if let (html, response) = try? await head(of: root, session: session) {
            page = response.url ?? root
            declared = links(in: html)
        }
        // The page may have moved to another site: its icons count, but the
        // root's favicon.ico is the one asked for, as `rank` adds the page's.
        var candidates = await Favicons.rank(declared, page: page, dark: false)
        if let own = URL(string: "/favicon.ico", relativeTo: root)?.absoluteURL, !candidates.contains(own) {
            candidates.append(own)
        }
        for candidate in candidates {
            guard let (data, response) = try? await Favicons.readIcon(candidate, session: session),
                  (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
                  data.count > 60, data.count < 2_000_000
            else { continue }
            if picture(data) { return data }
            if SVGIcons.looksLikeSVG(data, response: response), let png = await SVGIcons.light.png(from: data) {
                return png
            }
        }
        return nil
    }

    /// One of the kinds of picture a site's icon may be (Favicons.kinds).
    nonisolated static func picture(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let kind = CGImageSourceGetType(source) as String?
        else { return false }
        return Favicons.kinds.contains(kind)
    }

    /// The start of a page, as far as its head: where the icons are said.
    private nonisolated static let headLimit = 256 * 1024

    private nonisolated static func head(of url: URL, session: URLSession) async throws -> (String, URLResponse)? {
        var request = URLRequest(url: url)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false,
              response.mimeType?.lowercased().contains("html") ?? true
        else { return nil }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= headLimit { break }
            // The head is over once the body starts.
            if byte == UInt8(ascii: ">"), data.count > 6,
               String(decoding: data.suffix(7), as: UTF8.self).lowercased() == "</head>" { break }
        }
        return (String(decoding: data, as: UTF8.self), response)
    }

    private nonisolated(unsafe) static let tag = try! NSRegularExpression(pattern: "<link\\b[^>]*>", options: [.caseInsensitive])
    private nonisolated(unsafe) static let attribute = try! NSRegularExpression(
        pattern: "([a-zA-Z-]+)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s\"'>]+))", options: [])

    /// What a page's <link> tags say of its icons, as the probe a tab's
    /// page is asked with reads them (Favicons.probe). A mask-icon is one
    /// colour, for Safari to tint, and no picture of the site.
    nonisolated static func links(in html: String) -> [[String: String]] {
        let whole = NSRange(html.startIndex..., in: html)
        var found: [[String: String]] = []
        for match in tag.matches(in: html, range: whole) {
            guard let range = Range(match.range, in: html) else { continue }
            let text = String(html[range])
            var fields: [String: String] = [:]
            for pair in attribute.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let name = Range(pair.range(at: 1), in: text) else { continue }
                let value = (2...4).lazy.compactMap { Range(pair.range(at: $0), in: text) }.first.map { String(text[$0]) } ?? ""
                fields[text[name].lowercased()] = value
            }
            let rel = (fields["rel"] ?? "").lowercased()
            guard rel.contains("icon"), !rel.contains("mask-icon"), let href = fields["href"], !href.isEmpty else { continue }
            found.append([
                "href": unescaped(href),
                "rel": rel,
                "sizes": (fields["sizes"] ?? "").lowercased(),
                "type": (fields["type"] ?? "").lowercased(),
                "media": (fields["media"] ?? "").lowercased(),
            ])
        }
        return found
    }

    /// The entities an address in HTML is likely to be written with.
    private nonisolated static func unescaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#38;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}

extension EnvironmentValues {
    /// Whether a list's rows may ask a site for an icon not yet kept
    /// (SiteIcons): never in a private window.
    @Entry var asksSitesForIcons = true
}

/// A row's site icon, asked for while the row is on screen when none is
/// kept: History's, a bookmark's, an archived tab's, a download's From.
struct RowIcon: View {
    /// Whose icon is shown: a page, or a site by its host.
    private let url: URL?
    private let host: String?
    /// What is asked when there is none; nil asks nothing.
    private let asks: URL?
    private let size: CGFloat

    @ObservedObject private var icons = SiteIcons.shared
    @Environment(\.asksSitesForIcons) private var allowed

    init(url: URL?, size: CGFloat = 16) {
        self.url = url
        host = nil
        asks = url
        self.size = size
    }

    /// A site by its host, asked at `asks` (its scheme and port): the
    /// History sidebar's sites, a download's From.
    init(host: String, asks: URL?, size: CGFloat = 16) {
        url = nil
        self.host = host
        self.asks = asks
        self.size = size
    }

    var body: some View {
        Mark(icon: host.map(icons.icon(host:)) ?? icons.icon(for: url), letter: "", size: size, globe: true)
            .onAppear { if allowed { icons.want(asks) } }
            .onDisappear { if allowed { icons.unwant(asks) } }
    }
}
