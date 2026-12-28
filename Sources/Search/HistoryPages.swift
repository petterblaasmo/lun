import Foundation

// What the History page, Export and extensions ask of the history: a stretch
// of it at a time, newest first, rather than all of it at once. A year of
// pages is far more than a list can hold or a window should wait for.

/// What is looked for: words, a stretch of time, one site.
struct HistoryQuery: Equatable, Sendable {
    /// Every one of them has to be in the title or the address, in any order.
    var words: [String] = []
    /// From `since`, up to but not including `until`.
    var since = Date.distantPast
    var until = Date.distantFuture
    /// A host without its www: that host alone, with or without it.
    var site: String?

    init(_ typed: String = "", since: Date = .distantPast, until: Date = .distantFuture, site: String? = nil) {
        words = HistoryQuery.words(typed)
        self.since = since
        self.until = until
        self.site = site
    }

    static func words(_ typed: String) -> [String] {
        typed.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The host a page is counted under.
    static func site(of url: URL) -> String? {
        url.host()?.lowercased().nonEmpty.map(Address.withoutWWW)
    }

    func holds(_ trace: History.Trace) -> Bool {
        trace.last >= since && trace.last < until && (site == nil || HistoryQuery.site(of: trace.url) == site)
    }
}

/// A stretch of the history, newest first.
struct HistoryPage: Equatable, Sendable {
    var traces: [History.Trace] = []
    /// There are older ones: asked for with the last of these as `after`.
    var more = false
}

/// How often a site was visited.
struct VisitedSite: Equatable, Sendable {
    let host: String
    let visits: Int
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension History {
    /// The pages `query` holds that come after `last`, at most `limit`.
    func page(_ query: HistoryQuery, after last: Trace? = nil, limit: Int = 400) async -> HistoryPage {
        var found = everything(matching: query.words.joined(separator: " ")).filter(query.holds)
        if let last, let at = found.firstIndex(where: { $0.key == last.key }) { found.removeFirst(at + 1) }
        return HistoryPage(traces: Array(found.prefix(limit)), more: found.count > limit)
    }

    /// How many pages each query holds.
    func counts(_ queries: [HistoryQuery]) async -> [Int] {
        queries.map { query in everything(matching: query.words.joined(separator: " ")).filter(query.holds).count }
    }

    /// The sites visited most among the pages `query` holds.
    func mostVisited(_ query: HistoryQuery, limit: Int = 6) async -> [VisitedSite] {
        var visits: [String: Int] = [:]
        for trace in everything(matching: query.words.joined(separator: " ")) where query.holds(trace) {
            if let site = HistoryQuery.site(of: trace.url) { visits[site, default: 0] += trace.count }
        }
        return visits.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit).map { VisitedSite(host: $0.key, visits: $0.value) }
    }

    /// Everything from one site gone.
    func forget(site: String) {
        forget(keys: Set(everything().filter { HistoryQuery.site(of: $0.url) == site }.map(\.key)))
    }
}
