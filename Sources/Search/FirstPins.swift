import SQLite3
import SwiftUI

// The first pins, offered from the sites used most: on the welcome's page
// where things are brought over, once history has come and no pins with it.
//
// A favourite is somewhere you go again and again, so it is days that count,
// not visits: a news story reloaded forty times on one evening is no pin.
// The history Lun keeps has a count and a last visit for each page and
// can't tell the two apart; the browser it came from has every visit it has
// made, for Chrome the last ninety days of them, so the days are counted
// there, as its history is read. Orion keeps no visits: for it a site's days
// are the days its pages were last opened, which can be fewer than there
// were and never more.
//
// Counted on this Mac, for this row, and forgotten with it. Nothing is
// fetched: the icons are the other browser's own, or a letter.

/// A site worth offering: where its pin would open, and what it is called.
struct FirstPin: Identifiable, Equatable {
    /// Without its www.
    var host: String
    var url: URL
    var name: String
    var days: Int
    var visits: Int

    var id: String { host }
}

@MainActor
final class FirstPins: ObservableObject {
    static let shared = FirstPins()

    /// The most offered, and how many of them are on from the start.
    nonisolated static let most = 8, on = 4
    /// Fewer than two is no row.
    nonisolated static let fewest = 2
    /// How far back is looked, which is as far as Chrome remembers.
    nonisolated static let back = 90
    /// Somewhere gone to about once a week in that time, and not once each.
    nonisolated static let leastDays = 8, leastVisits = 12

    @Published private(set) var sites: [FirstPin] = []
    /// The hosts turned on.
    @Published private(set) var chosen: Set<String> = []

    /// What each browser brought from has said, by its name: two of them are
    /// one person's days.
    private var read: [String: [String: Seen]] = [:]

    // MARK: - looking

    /// A browser's history has just been brought in: its days are counted
    /// off the main thread and the row comes when they are known.
    func look(in source: ImportSource, profile: String?, places: [Chromium.Place], for browser: Browser) {
        guard browser.welcoming else { return }
        let engines = Set((Engine.allCases.map { $0.template(custom: browser.prefs.customEngine) }).compactMap(Engine.bareHost(of:)))
        DispatchQueue.global(qos: .userInitiated).async {
            let seen = FirstPins.seen(FirstPins.days(in: source, profile: profile, places: places))
            DispatchQueue.main.async {
                self.read[source.id] = seen
                let sites = FirstPins.pick(self.read.values.reduce(into: [:]) { FirstPins.add($1, to: &$0) }, engines: engines)
                Task { @MainActor in
                    // Their icons first, so the row comes with them.
                    let icons = await Task.detached { source.icons(profile: profile, for: sites.map(\.url)) }.value
                    for (host, data) in icons { await Favicons.shared.adopt(data, for: host) }
                    self.offer(sites)
                }
            }
        }
    }

    func offer(_ sites: [FirstPin]) {
        guard sites != self.sites else { return }
        withAnimation(Motion.settle) {
            self.sites = sites
            chosen = Set(sites.prefix(FirstPins.on).map(\.host))
        }
    }

    /// Whether there is anything to offer in `browser`: not where it has a
    /// pin already, its own or one every space shows.
    func offers(_ browser: Browser) -> Bool {
        sites.count >= FirstPins.fewest && Pins.defs(browser.spaceID).isEmpty && Pins.shared(browser.profileID).isEmpty
            && !browser.tabs.contains { $0.pin != nil }
    }

    func turn(_ site: FirstPin) {
        withAnimation(Motion.settle) {
            if chosen.remove(site.host) == nil { chosen.insert(site.host) }
        }
    }

    /// The ones left on, pinned in the order they stand, asleep: the way
    /// another browser's favourites come in (Browser.takeArc).
    func pin(in browser: Browser) {
        guard offers(browser) else { return }
        let items = sites.filter { chosen.contains($0.host) }.map { ArcSidebar.Item(title: $0.name, url: $0.url) }
        read = [:]
        guard !items.isEmpty else { return }
        _ = browser.takeArc(ArcSidebar(favorites: items, spaces: []))
    }

    // MARK: - counting

    /// One page on one day.
    struct Visit: Equatable {
        var url: URL
        /// The day where the person was, as "2026-12-28".
        var day: String
        var count: Int
    }

    /// What is known of a host: the days it was gone to and how often, and
    /// the days of each page of it.
    struct Seen: Equatable {
        var days: Set<String> = []
        var visits = 0
        /// By address, with neither ? nor #.
        var pages: [String: Set<String>] = [:]
    }

    /// Every visit of the last ninety days, from the browser's own history,
    /// by page and day. SQLite says which day a time was, in this Mac's time.
    nonisolated static func days(in source: ImportSource, profile: String?, places: [Chromium.Place], now: Date = Date()) -> [Visit] {
        let since = now.timeIntervalSince1970 - Double(back) * 86_400
        var out: [Visit] = []
        switch source {
        case .chromium(let one):
            for folder in one.profiles(only: profile) {
                guard let file = one.file("History", in: folder) else { continue }
                // Only where a chain of redirects ended (0x20000000), never a
                // frame inside a page (3 and 4): a link shortener is on the
                // way to somewhere, and nobody goes to it.
                out += visits(in: file, sql: """
                SELECT u.url, date(v.visit_time / 1000000 - 11644473600, 'unixepoch', 'localtime') AS day, COUNT(*)
                FROM visits v JOIN urls u ON u.id = v.url
                WHERE u.hidden = 0 AND v.visit_time > \(Int64((since + 11_644_473_600) * 1_000_000))
                AND (v.transition & 536870912) != 0 AND (v.transition & 255) NOT IN (3, 4)
                GROUP BY u.id, day ORDER BY day DESC LIMIT \(limit)
                """)
            }
        case .mozilla(let one):
            for file in one.files(only: profile) {
                // 4 and 8 are frames, 7 a download.
                out += visits(in: file, sql: """
                SELECT p.url, date(v.visit_date / 1000000, 'unixepoch', 'localtime') AS day, COUNT(*)
                FROM moz_historyvisits v JOIN moz_places p ON p.id = v.place_id
                WHERE p.hidden = 0 AND v.visit_date > \(Int64(since * 1_000_000)) AND v.visit_type NOT IN (4, 7, 8)
                GROUP BY p.id, day ORDER BY day DESC LIMIT \(limit)
                """)
            }
        case .webkit(let one) where one.kind == .safari:
            out = visits(in: one.root.appendingPathComponent("History.db"), sql: """
            SELECT i.url, date(v.visit_time + \(Int(WebKitBrowser.appleEpoch)), 'unixepoch', 'localtime') AS day, COUNT(*)
            FROM history_visits v JOIN history_items i ON i.id = v.history_item
            WHERE v.redirect_destination IS NULL AND v.visit_time > \(Int(since - WebKitBrowser.appleEpoch))
            GROUP BY i.id, day ORDER BY day DESC LIMIT \(limit)
            """)
        case .webkit:
            break
        }
        guard out.isEmpty else { return out }
        // No visits to read: the one day each page is known to have been
        // open on, its last.
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        return places.filter { $0.last.timeIntervalSince1970 > since && $0.last <= now }
            .map { Visit(url: $0.url, day: day.string(from: $0.last), count: $0.count) }
    }

    /// Far more pages in a day than anyone opens, and still a moment to read.
    private nonisolated static let limit = 60_000

    private nonisolated static func visits(in file: URL, sql: String) -> [Visit] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return WebKitBrowser.rows(in: file, sql: sql) { row in
            guard let raw = sqlite3_column_text(row, 0), let day = sqlite3_column_text(row, 1),
                  let url = Address.link(String(cString: raw)), url.scheme == "http" || url.scheme == "https" else { return nil }
            return Visit(url: url, day: String(cString: day), count: Int(sqlite3_column_int(row, 2)))
        }
    }

    nonisolated static func seen(_ visits: [Visit]) -> [String: Seen] {
        var out: [String: Seen] = [:]
        for visit in visits {
            guard let host = bare(visit.url) else { continue }
            out[host, default: Seen()].days.insert(visit.day)
            out[host]?.visits += visit.count
            var parts = URLComponents(url: visit.url, resolvingAgainstBaseURL: false)
            parts?.query = nil
            parts?.fragment = nil
            // An address may carry who is asking: never into a pin.
            parts?.user = nil
            parts?.password = nil
            if parts?.path == "" { parts?.path = "/" }
            if let page = parts?.string { out[host]?.pages[page, default: []].insert(visit.day) }
        }
        return out
    }

    nonisolated static func add(_ more: [String: Seen], to all: inout [String: Seen]) {
        for (host, seen) in more {
            var now = all[host] ?? Seen()
            now.days.formUnion(seen.days)
            now.visits += seen.visits
            now.pages.merge(seen.pages) { $0.union($1) }
            all[host] = now
        }
    }

    // MARK: - picking

    /// The sites gone to on the most days, the most visited first of two
    /// alike. `engines`: the search engines Lun knows, which the address
    /// field already is.
    static func pick(_ seen: [String: Seen], engines: Set<String>) -> [FirstPin] {
        seen.filter { $1.days.count >= leastDays && $1.visits >= leastVisits && fits($0, engines: engines) }
            .sorted { a, b in
                (a.value.days.count, a.value.visits, b.key) > (b.value.days.count, b.value.visits, a.key)
            }
            .prefix(most)
            .compactMap { host, seen in
                door(host, seen).map { FirstPin(host: host, url: $0, name: name(host), days: seen.days.count, visits: seen.visits) }
            }
    }

    /// Whether a host is somewhere to go: not a search engine, a sign-in, a
    /// till, or something on this Mac or its network.
    static func fits(_ host: String, engines: Set<String>) -> Bool {
        guard let url = URL(string: "https://\(host)/"), !HTTPSFirst.local(url) else { return false }
        let site = Vault.registrable(host)
        let labels = host.split(separator: ".").map(String.init)
        // Google's own search is google.com and google.no; Gmail and the
        // calendar are Google's too, and very much somewhere to go.
        if engines.contains(host) || labels.first == "search" { return false }
        if engines.contains(site), site != "google.com" { return false }
        if site == host, labels.first == "google" { return false }
        // The sign-ins a pin sends to a tab of their own (Browser.leavesPin),
        // wherever in the host they stand, and the houses that do nothing else.
        for at in labels.indices.dropLast() {
            guard let part = URL(string: "https://\(labels[at...].joined(separator: "."))/"), Browser.leavesPin(part, from: nil) else { return false }
        }
        if ["microsoftonline.com", "okta.com", "auth0.com", "onelogin.com", "duosecurity.com"].contains(site) { return false }
        if CardGate.payment(host) || ["paypal.com", "klarna.com", "adyen.com", "vipps.no"].contains(site) { return false }
        return !["pay", "payment", "payments", "checkout"].contains(labels.first ?? "")
    }

    /// Where the pin opens: the site's front door where it has been used, or
    /// where nothing better is known. A site that always goes on from there
    /// (mail.google.com to /mail/u/0/) never has it in its history, and is
    /// opened at the page that was open on at least half of its days, if
    /// that is a plain one: an address with an id in it is a document, not
    /// a site.
    nonisolated static func door(_ host: String, _ seen: Seen) -> URL? {
        let pages = seen.pages.sorted { a, b in (a.value.count, b.key.count, b.key) > (b.value.count, a.key.count, a.key) }
            .compactMap { page in URL(string: page.key).map { (url: $0, days: page.value.count) } }
        if let front = pages.first(where: { $0.url.path == "/" && $0.url.scheme == "https" }) ?? pages.first(where: { $0.url.path == "/" }) {
            return front.url
        }
        guard let used = pages.first else { return nil }
        let parts = used.url.path.split(separator: "/")
        if used.days * 2 >= seen.days.count, parts.count <= 5, parts.allSatisfy({ $0.count <= 12 }) { return used.url }
        var parts2 = URLComponents(url: used.url, resolvingAgainstBaseURL: false)
        parts2?.path = "/"
        return parts2?.url
    }

    /// A site Lun knows by name, else its address: never a page's title,
    /// which in a mailbox is whose it is.
    static func name(_ host: String) -> String {
        History.known.first { $0.0 == host }?.1 ?? parts[host] ?? host
    }

    /// Parts of a bigger site that go by a name of their own, and are pinned
    /// for it: two of them by their address were "google" and "google".
    private static let parts = [
        "docs.google.com": "Google Docs", "meet.google.com": "Google Meet", "chat.google.com": "Google Chat",
        "teams.microsoft.com": "Microsoft Teams", "portal.azure.com": "Azure Portal", "dev.azure.com": "Azure DevOps",
    ]

    /// One line's worth under a tile: "Calendar" of Google Calendar, whose
    /// icon says the rest. An address is its site without the ending, as it
    /// is said aloud, or where it begins when another of `sites` is of the
    /// same one. The tooltip has all of it.
    static func short(_ site: FirstPin, among sites: [FirstPin]) -> String {
        guard site.name == site.host else {
            for house in ["Google ", "Microsoft ", "Azure "] where site.name.hasPrefix(house) { return String(site.name.dropFirst(house.count)) }
            return site.name
        }
        let of = Vault.registrable(site.host)
        let alone = !sites.contains { $0.host != site.host && $0.name == $0.host && Vault.registrable($0.host) == of }
        return (alone ? of : site.host).split(separator: ".").first.map(String.init) ?? site.host
    }

    private nonisolated static func bare(_ url: URL) -> String? {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

// MARK: - the row

/// "Pin the sites you use most": each as the favourite it would be, the ones
/// to be pinned lifted and ticked as what is chosen is on the welcome's other
/// pages.
struct FirstPinsRow: View {
    let browser: Browser
    @ObservedObject private var first = FirstPins.shared

    var body: some View {
        // In a stack, so that there is something for the row to come into:
        // what is known of the days comes a moment after the history.
        VStack(spacing: 0) {
            if first.offers(browser) {
                VStack(spacing: 8) {
                    Text("Pin the sites you use most")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    HStack(alignment: .top, spacing: 4) {
                        ForEach(first.sites) { site in
                            Tile(site: site, short: FirstPins.short(site, among: first.sites), prefs: browser.prefs,
                                 on: first.chosen.contains(site.host)) { first.turn(site) }
                                // Eight side by side in the page's column;
                                // fewer, with more room for their names.
                                .frame(width: first.sites.count > 6 ? 53 : 72)
                        }
                    }
                    .accessibilityElement(children: .contain)
                }
                // A new window is just tall enough for the whole page.
                .padding(.vertical, -4)
                .transition(.row())
            }
        }
    }

    private struct Tile: View {
        let site: FirstPin
        let short: String
        let prefs: Preferences
        let on: Bool
        let turn: () -> Void
        @Environment(\.greys) private var greys
        @State private var hovering = false

        private var icon: NSImage? { prefs.glyph == .icons ? Favicons.shared.cached(for: site.url) : nil }
        /// What its pin wears until it has an icon (Browser.takeArc).
        private var letter: String { site.host.first.map { String($0).uppercased() } ?? "•" }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            Button(action: turn) {
                VStack(spacing: 5) {
                    Group {
                        if let icon {
                            Mark(icon: icon, letter: letter, size: Metrics.favoriteIcon)
                        } else {
                            Text(letter)
                                .font(.system(size: Metrics.favoriteIcon * 12 / 16, weight: .medium))
                                .foregroundStyle(on ? Palette.ink : greys.muted)
                        }
                    }
                    .opacity(on || hovering ? 1 : 0.5)
                    .frame(width: Metrics.favoriteLeast, height: Metrics.favoriteLeast)
                    .background {
                        // The one you're on, and one that rests: Lun's pins
                        // as they are drawn in the column (PinSquare).
                        if on {
                            LiveGround(radius: Radius.card, solid: prefs.pinColours)
                            if prefs.pinColours { PinRim(icon: icon, radius: Radius.card) }
                        } else {
                            shape.fill(hovering ? greys.tileHover : greys.tile)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if on {
                            Image(systemName: "checkmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(Palette.ground)
                                .frame(width: 15, height: 15)
                                .background(Palette.ink, in: Circle())
                                .offset(x: 4, y: -4)
                                .transition(.pop)
                        }
                    }
                    Text(short)
                        .font(.system(size: 12))
                        .foregroundStyle(on ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives())
            .hovers($hovering)
            .contentShape(.focusEffect, shape)
            // Space turns the one that has the keys, with or without Full
            // Keyboard Access, which a Button alone would wait for.
            .focusable()
            .onKeyPress(.space) { turn(); return .handled }
            .help(site.name == site.host ? site.host : "\(site.name), \(site.host)")
            .accessibilityLabel(site.name)
            .accessibilityAddTraits(on ? [.isToggle, .isSelected] : .isToggle)
            .accessibilityValue(on ? "On" : "Off")
        }
    }
}
