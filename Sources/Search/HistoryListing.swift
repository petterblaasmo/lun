import Foundation
import SwiftUI

// What the History page lists, read a stretch at a time: the newest pages
// when it opens, the next ones as the end of those comes near, and never all
// of a year at once. The history answers off the main thread, so what is on
// screen stays until the answer is in, and an answer to something no longer
// asked is let go of.

/// What the list asks of the history (HistoryPages.swift), apart from it so
/// a test can answer slowly, or with a hundred thousand pages.
@MainActor
protocol HistorySource: AnyObject {
    func page(_ query: HistoryQuery, after last: History.Trace?, limit: Int) async -> HistoryPage
    func counts(_ queries: [HistoryQuery]) async -> [Int]
    func mostVisited(_ query: HistoryQuery, limit: Int) async -> [VisitedSite]
    func forget(keys: Set<String>)
    func forget(site: String)
}

extension History: HistorySource {}

/// Which days the list is of.
enum HistorySpan: CaseIterable, Identifiable {
    case all, today, yesterday, week, earlier
    var id: Self { self }
    var title: String {
        switch self {
        case .all: return "Everything"
        case .today: return "Today"
        case .yesterday: return "Yesterday"
        case .week: return "This Week"
        case .earlier: return "Earlier"
        }
    }

    /// Those days as the history is asked for them. A page's date a moment
    /// ahead of the clock is today's, and this week's.
    func query(_ typed: String, site: String? = nil, now: Date = Date(), calendar: Calendar = .current) -> HistoryQuery {
        let today = calendar.startOfDay(for: now)
        let week = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        switch self {
        case .all: return HistoryQuery(typed, site: site)
        case .today: return HistoryQuery(typed, since: today, site: site)
        case .yesterday:
            return HistoryQuery(typed, since: calendar.date(byAdding: .day, value: -1, to: today) ?? today, until: today, site: site)
        case .week: return HistoryQuery(typed, since: week, site: site)
        case .earlier: return HistoryQuery(typed, until: week, site: site)
        }
    }
}

/// Which pages are chosen, apart from the list: a row ticked redraws the
/// rows in sight, not the list of them.
@MainActor
final class HistoryPicking: ObservableObject {
    @Published var pick = HistoryPick()
    /// The keys are the list's (HistoryKeys), so the row they are on shows.
    @Published var hasKeys = false
}

@MainActor
final class HistoryListing: ObservableObject {
    /// How many pages are read at a time.
    static let stretch = 400
    /// The next are asked for with this many left to scroll through.
    static let near = 60
    /// The counts down the side wait this long for the typing to stop: each
    /// goes through every page there is, and only the last is looked at.
    static let breath = Duration.milliseconds(150)

    /// One line of the list: a day's name, or a page under it.
    struct Listed: Identifiable {
        enum Kind {
            case day(String, String)
            case trace(History.Trace)
        }
        let id: String
        let kind: Kind
    }

    /// Everything the page shows follows from: a change asks again.
    struct Asked: Equatable {
        /// What the list is of.
        var query: HistoryQuery
        /// What the side counts: the same words over every stretch of days,
        /// all of them first, whichever one is picked.
        var spans: [HistoryQuery]
        var source: ObjectIdentifier
        var again: Int

        func countsLike(_ other: Asked?) -> Bool {
            spans == other?.spans && source == other?.source && again == other?.again
        }
    }

    @Published var span: HistorySpan = .all
    /// One site alone.
    @Published var site: String?
    /// The list as drawn.
    @Published private(set) var lines: [Listed] = []
    /// How many there are of each, before one is picked.
    @Published private(set) var counts: [HistorySpan: Int] = [:]
    /// The sites been to most, by how often.
    @Published private(set) var most: [VisitedSite] = []
    /// Another list than the last one: it is shown from its top.
    @Published private(set) var turn = 0
    /// Asked once more, the same thing: the history changed under it.
    @Published private(set) var again = 0
    /// The keys are to go to the search field.
    @Published private(set) var toSearch = 0

    let picking = HistoryPicking()
    /// The pages listed, by key, as they stand down the list.
    private(set) var order: [String] = []
    private(set) var traces: [String: History.Trace] = [:]
    /// What takes the keys for the list, while it is up.
    weak var keys: HistoryKeys.Catch?
    weak var browser: Browser?

    private weak var source: HistorySource?
    /// What the list on screen answers.
    private var shown: Asked?
    /// What is asked for in its place, until it is in.
    private var waited: Asked?
    /// What the side's counts answer.
    private var counted: Asked?
    /// There are older pages than the last one listed.
    private var left = false
    private var asking = false
    /// Goes up when the list is another or has lost pages: a stretch asked
    /// for before that isn't added to it.
    private var epoch = 0
    private var counting = 0
    /// The day the list has come to.
    private var day: Date?
    /// The last pages listed: one of them on screen, the next are asked for.
    private var tail: Set<String> = []
    /// The pages that have been on screen: a row says so once, and may be
    /// among the last only later, when those under it are removed.
    private var came: Set<String> = []

    /// Whether the list is all there is, so an empty one can say so.
    var settled: Bool { shown != nil && !left }
    /// Whether the list on screen was searched for.
    var searched: Bool { shown.map { !$0.query.words.isEmpty } ?? false }

    func asked(_ typed: String, of source: HistorySource, now: Date = Date()) -> Asked {
        Asked(query: span.query(typed, site: site, now: now), spans: HistorySpan.allCases.map { $0.query(typed, now: now) },
              source: ObjectIdentifier(source), again: again)
    }

    // MARK: - reading

    /// The newest pages `asked` holds, in the place of what is listed.
    /// Cancelled as something else is asked (`.task(id:)`), its answer is
    /// dropped.
    func show(_ asked: Asked, of source: HistorySource) async {
        self.source = source
        waited = asked
        // Asked again, the history having changed: as many as were listed,
        // so that what is on screen is still there.
        let same = shown?.query == asked.query && shown?.source == asked.source
        let page = await source.page(asked.query, after: nil, limit: same ? max(Self.stretch, order.count) : Self.stretch)
        guard !Task.isCancelled, waited == asked else { return }
        waited = nil
        replace(with: page, same: same, of: asked)
        guard !asked.countsLike(counted) else { return }
        if counted != nil {
            try? await Task.sleep(for: Self.breath)
            guard !Task.isCancelled else { return }
        }
        await count(asked)
    }

    /// The same once more, for a history changed from outside the list.
    func refresh() { again += 1 }

    /// A page came on screen: near the end, the next are asked for.
    func appeared(_ key: String) {
        came.insert(key)
        if tail.contains(key) { more() }
    }

    private func more() {
        guard left, !asking, let source, let shown else { return }
        asking = true
        let mine = epoch
        let last = order.last.flatMap { traces[$0] }
        Task { [weak self] in
            let page = await source.page(shown.query, after: last, limit: Self.stretch)
            guard let self, mine == self.epoch else { return }
            self.asking = false
            self.add(page)
        }
    }

    private func replace(with page: HistoryPage, same: Bool, of asked: Asked) {
        let old = order
        let elsewhere = shown.map { $0.source != asked.source } ?? false
        shown = asked
        epoch += 1
        asking = false
        order = []
        traces = [:]
        day = nil
        var made: [Listed] = []
        take(page, into: &made)
        lines = made
        came.formIntersection(order)
        if elsewhere {
            // Another space's history: the same page there is another visit.
            picking.pick = HistoryPick()
        } else if same {
            picking.pick.remove(Set(old).subtracting(order), from: old)
        } else {
            picking.pick.keep(order)
        }
        if !same { turn += 1 }
    }

    /// The next pages, under what is listed: nothing above them moves.
    private func add(_ page: HistoryPage) {
        var made = lines
        take(page, into: &made)
        lines = made
    }

    private func take(_ page: HistoryPage, into made: inout [Listed]) {
        // One visited again since is listed where it was.
        let new = page.traces.filter { traces[$0.key] == nil }
        for trace in new {
            order.append(trace.key)
            traces[trace.key] = trace
        }
        made += Self.lines(new, under: &day)
        // Older ones that are all listed already would be asked for forever.
        left = page.more && !new.isEmpty
        markTail()
    }

    private func markTail() {
        tail = left ? Set(order.suffix(Self.near)) : []
        // Too few to scroll through, or on screen already: no page comes
        // on screen to ask.
        if order.count < Self.near || !tail.isDisjoint(with: came) { more() }
    }

    /// The pages, newest first, under their days' names. `day` is the one
    /// the list has come to, whose name it already has.
    static func lines(_ traces: [History.Trace], under day: inout Date?, now: Date = Date(),
                      calendar: Calendar = .current) -> [Listed] {
        var made: [Listed] = []
        made.reserveCapacity(traces.count + 8)
        for trace in traces {
            let its = calendar.startOfDay(for: trace.last)
            if its != day {
                day = its
                let long = When.weekday(its, now: now, calendar: calendar)
                let short = When.day(its, now: now, calendar: calendar)
                let named = short == "Today" || short == "Yesterday"
                made.append(Listed(id: "day " + its.description, kind: .day(named ? short : long, named ? long : "")))
            }
            made.append(Listed(id: trace.id, kind: .trace(trace)))
        }
        return made
    }

    private func count(_ asked: Asked) async {
        guard let source else { return }
        counting += 1
        let mine = counting
        let found = await source.counts(asked.spans)
        guard mine == counting, !Task.isCancelled else { return }
        let most = await source.mostVisited(asked.spans[0], limit: 6)
        guard mine == counting, !Task.isCancelled else { return }
        counts = Dictionary(zip(HistorySpan.allCases, found), uniquingKeysWith: { first, _ in first })
        self.most = most
        counted = asked
    }

    // MARK: - forgetting

    /// Those pages out of the history and off the list, where they stand:
    /// the rest keep their places, with nothing read again.
    func forget(_ keys: Set<String>) {
        guard !keys.isEmpty else { return }
        source?.forget(keys: keys)
        drop(keys)
    }

    /// Every page of one site, those further down than the list has come too.
    func forget(site: String) {
        source?.forget(site: site)
        let its = Set(order.filter { key in traces[key].flatMap { HistoryQuery.site(of: $0.url) } == site })
        if self.site == site {
            // The list was of that site alone: back to all of them, and not
            // an empty one in between.
            shown = nil
            counted = nil
            self.site = nil
        }
        drop(its)
    }

    private func drop(_ keys: Set<String>) {
        let old = order
        order.removeAll { keys.contains($0) }
        for key in keys { traces[key] = nil }
        day = nil
        lines = Self.lines(order.compactMap { traces[$0] }, under: &day)
        picking.pick.remove(keys, from: old)
        // A stretch on its way was asked for while they were there.
        let onItsWay = asking
        epoch += 1
        asking = false
        markTail()
        if onItsWay { more() }
        if waited != nil { again += 1 }
        if order.isEmpty, settled, picking.hasKeys { toSearch += 1 }
        if let shown { Task { [weak self] in await self?.count(shown) } }
    }

    // MARK: - the keys

    /// The keys given to the list, as a row is chosen or ↓ comes down from
    /// the search field.
    func takeKeys() {
        if let keys { keys.window?.makeFirstResponder(keys) }
    }

    /// ↓ in the search field: into the list, at its top or where the keys
    /// were. False with nothing listed.
    func enter() -> Bool {
        guard !order.isEmpty, keys?.window != nil else { return false }
        if picking.pick.cursor == nil { _ = picking.pick.move(1, choosing: false, in: order) }
        takeKeys()
        return true
    }

    /// A key while the list has them. `rows`: how many are in sight, for a
    /// page's step.
    func press(_ key: HistoryKey, rows: Int) {
        switch key {
        case .move(let step, let down, let choosing):
            let by = switch step {
            case .row: 1
            case .page: max(1, rows - 1)
            case .end: max(1, order.count)
            }
            if !picking.pick.move(down ? by : -by, choosing: choosing, in: order) { toSearch += 1 }
        case .open(let how):
            let about = subject
            if about.count == 1 { click(about[0], how) } else { open(about) }
        case .tick:
            if let cursor = picking.pick.cursor { picking.pick.toggle(cursor) }
        case .all:
            picking.pick.chooseAll(order)
        case .remove:
            forget(Set(subject.map(\.key)))
        case .letGo:
            if picking.pick.chosen.isEmpty { toSearch += 1 } else { picking.pick.letGo() }
        }
    }

    /// The pages chosen, down the list.
    var chosen: [History.Trace] {
        let picked = picking.pick.chosen
        return picked.isEmpty ? [] : order.filter(picked.contains).compactMap { traces[$0] }
    }

    /// What a key is about: the pages chosen, or with none the one the
    /// keys are on.
    var subject: [History.Trace] {
        let chosen = self.chosen
        guard chosen.isEmpty else { return chosen }
        return picking.pick.cursor.flatMap { traces[$0] }.map { [$0] } ?? []
    }

    /// What to scroll to for `key` to be in sight: the first page with its
    /// day's name over it.
    func sight(of key: String) -> String {
        key == order.first ? lines.first?.id ?? key : key
    }
}
