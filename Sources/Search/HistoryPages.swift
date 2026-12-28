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
        await ready()
        return await long.ask(HistoryPage()) { pages in
            let found = try pages.pages(query, after: last.map { ($0.key, $0.last) }, limit: limit)
            return HistoryPage(traces: found.pages.compactMap(Trace.init), more: found.more)
        }
    }

    /// How many pages each query holds.
    func counts(_ queries: [HistoryQuery]) async -> [Int] {
        await ready()
        return await long.ask(queries.map { _ in 0 }) { try $0.counts(queries) }
    }

    /// The sites visited most among the pages `query` holds.
    func mostVisited(_ query: HistoryQuery, limit: Int = 6) async -> [VisitedSite] {
        await ready()
        return await long.ask([]) { try $0.mostVisited(query, limit: limit) }
    }

    /// One page, by its address.
    func page(at url: URL) async -> Trace? {
        await ready()
        let key = History.identity(for: url)
        return await long.ask(nil) { try $0.page(key).flatMap(Trace.init) }
    }

    /// Every page of the year, newest first, for a file of them: as they are
    /// kept, since making a line to show of each takes ten times as long.
    func every() async -> [LongHistory.Page] {
        await ready()
        return await long.ask([]) { try $0.pages(HistoryQuery()).pages }
    }
}

private extension History.Trace {
    init?(_ page: LongHistory.Page) {
        guard let url = URL(string: page.url) else { return nil }
        self.init(key: page.key, address: Address.editable(History.shown(url)), title: page.title, url: url, last: page.last, count: page.count)
    }
}
