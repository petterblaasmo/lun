import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// Everywhere you have been, and everything you have kept. Two lists in the
/// same white-and-hairline panel as the rest, and in both cases the point is
/// as much being able to remove a line as to read one.

enum When {
    /// In English, as the words around it are, with the Mac's region for
    /// how a time and a date are written. The Mac's own language put "-1 t"
    /// beside a download on a Mac in Norwegian: the abbreviated relative
    /// formatter's words for an hour ago, in a list whose every other word
    /// is English.
    static var locale: Locale { Locale(languageCode: .english, languageRegion: Locale.current.region) }

    /// How long ago, in a few words: "Just now", "5 min ago", "3 hr ago",
    /// "Yesterday", "4 days ago", then the date. A date a moment ahead of
    /// the clock (a file's, written by another Mac) is now, never a count
    /// below none.
    static func said(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        if seconds < 60 { return "Just now" }
        if seconds < 3_600 { return "\(Int(seconds / 60)) min ago" }
        if calendar.isDate(date, inSameDayAs: now) || seconds < 6 * 3_600 { return "\(Int(seconds / 3_600)) hr ago" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: min(date, now)), to: calendar.startOfDay(for: now)).day ?? 0
        if days <= 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        return plain(date, now: now, calendar: calendar)
    }

    /// The time of day. Once a list is grouped by day, that is all a row needs.
    static func clock(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: locale))
    }

    static func day(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return plain(date, now: now, calendar: calendar)
    }

    /// "Tuesday 17 November": a day of a list that has the room.
    static func weekday(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let style = english(calendar)
        return date.formatted(style.weekday(.wide).day().month(.wide)) + year(date, now: now, calendar: calendar)
    }

    /// "17 November": the day and the month, in English.
    private static func plain(_ date: Date, now: Date, calendar: Calendar) -> String {
        date.formatted(english(calendar).day().month(.wide)) + year(date, now: now, calendar: calendar)
    }

    private static func english(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(locale: Locale(identifier: "en_GB"), calendar: calendar, timeZone: calendar.timeZone)
    }

    /// " 2025" after a date from another year than this one, nothing after
    /// this year's: history goes back a year, and "17 November" alone was
    /// taken for the one just past. Put after the rest rather than asked
    /// for with it, which sets a comma after the weekday this year's has not.
    private static func year(_ date: Date, now: Date, calendar: Calendar) -> String {
        guard !calendar.isDate(date, equalTo: now, toGranularity: .year) else { return "" }
        return " " + date.formatted(english(calendar).year())
    }
}

struct HistoryPanel: View {
    @ObservedObject var browser: Browser

    @FocusState private var hunting: Bool
    @State private var traces: [History.Trace] = []
    /// The list as drawn: each day's name, then its pages. Worked out when
    /// the history or the search changes, not each time the panel is drawn.
    @State private var lines: [Listed] = []
    /// Which history Clear takes: nil for every space's, as Safari's All
    /// Profiles; shown only when a signed-out space keeps one of its own.
    @State private var clearsIn: UUID?
    /// How far back Clear goes, as Safari asks (HistoryRange.swift).
    @State private var clearsRange: HistoryRange = HistoryClearing.lastChosen
    private var clearing: Bool { browser.recallMode == .clearing }

    /// Which days the list is of.
    private enum Span: CaseIterable, Identifiable {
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

        func holds(_ date: Date) -> Bool {
            let calendar = Calendar.current
            switch self {
            case .all: return true
            case .today: return calendar.isDateInToday(date)
            case .yesterday: return calendar.isDateInYesterday(date)
            case .week: return calendar.isDate(date, equalTo: Date(), toGranularity: .weekOfYear)
            case .earlier: return !calendar.isDate(date, equalTo: Date(), toGranularity: .weekOfYear)
            }
        }
    }
    @State private var span: Span = .all
    /// One site alone.
    @State private var site: String?
    /// How many there are of each, before one is picked.
    @State private var counts: [Span: Int] = [:]
    /// The sites been to most, by how often.
    @State private var most: [(host: String, visits: Int)] = []
    @State private var width: CGFloat = 900

    var body: some View {
        Plate("History", width: 600, tools: AnyView(tools), close: { browser.recalling = false }) {
            HStack(alignment: .top, spacing: 32) {
                if width > 620, !clearing { sides.frame(width: 200) }
                VStack(alignment: .leading, spacing: 14) {
                    if clearing {
                        sweeps
                    } else if lines.isEmpty {
                        Nothing(browser.recallHunt.isEmpty ? "Nothing yet." : "Nothing matches.")
                    } else {
                        list
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        }
        .animation(Motion.settle, value: clearing)
        .onAppear {
            hunting = true
            refresh()
        }
        .onChange(of: browser.recallHunt) { _, _ in refresh() }
        .onChange(of: span) { _, _ in refresh() }
        .onChange(of: site) { _, _ in refresh() }
        // Another space may keep a history of its own (Spaces.history).
        .onChange(of: browser.spaceID) { _, _ in refresh() }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            if clearing {
                Pill("Back") { withAnimation(Motion.settle) { browser.recallMode = .history } }
            } else {
                Hunt(text: $browser.recallHunt, prompt: "Search titles and addresses", focus: $hunting)
                    .frame(width: 300)
                Pill("Export…") { browser.exportHistory() }
                Pill("Clear…") { withAnimation(Motion.settle) { browser.recallMode = .clearing } }
            }
        }
    }

    private var sides: some View {
        VStack(alignment: .leading, spacing: 2) {
            heading("When")
            ForEach(Span.allCases) { choice in
                SideChoice(title: choice.title, count: counts[choice] ?? 0, on: span == choice && site == nil) {
                    span = choice
                    site = nil
                }
            }
            if !most.isEmpty {
                heading("Most visited").padding(.top, 16)
                ForEach(most, id: \.host) { one in
                    SiteChoice(host: one.host, count: one.visits, on: site == one.host) {
                        site = site == one.host ? nil : one.host
                    }
                }
            }
        }
    }

    private func heading(_ words: String) -> some View {
        Text(words)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Palette.muted)
            .padding(.leading, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private var list: some View {
        // Lazy: only the lines in view are made. Two thousand of
        // them, each with its icon, took the panel a third of a
        // second to open, and scrolling redrew them all.
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(lines) { line in
                    switch line.kind {
                    case .day(let day, let date):
                        ListHeading(day, detail: date.isEmpty ? nil : date)
                            .padding(.top, line.id == lines.first?.id ? 0 : 20)
                            .padding(.bottom, 4)
                    case .trace(let trace):
                        Row(
                            trace: trace,
                            go: {
                                // In this tab, as Chrome's
                                // history does: Back returns here.
                                (browser.pageTab(.history) ?? browser.active)?.go(to: trace.url)
                            },
                            forget: {
                                browser.history.forget(trace.key)
                                refresh()
                            }
                        )
                    }
                }
            }
            .padding(.bottom, 2)
        }
        .listHeight(420)
    }

    /// Three separate things, worded so nobody has to guess which one signs
    /// them out of their bank.
    private var sweeps: some View {
        VStack(alignment: .leading, spacing: 10) {
            Card {
                Line("History", historyDetail) {
                    HistoryKeeping(prefs: browser.prefs)
                    let scopes = browser.historyScopes
                    if !scopes.isEmpty {
                        PopUp("Clear history in", shows: scopes.first { $0.space == clearsIn }?.name ?? "All Spaces", selection: $clearsIn) {
                            Text("All Spaces").tag(UUID?.none)
                            ForEach(scopes, id: \.space) { Text($0.name).tag(UUID?.some($0.space)) }
                        }
                    }
                    PopUp("Clear history from", shows: clearsRange.label, selection: $clearsRange) {
                        ForEach(HistoryRange.allCases) { Text($0.label).tag($0) }
                    }
                    Pill("Clear") {
                        HistoryClearing.lastChosen = clearsRange
                        browser.clearHistory(in: scopes.contains { $0.space == clearsIn } ? clearsIn : nil, range: clearsRange)
                        clearsIn = nil
                        refresh()
                        withAnimation(Motion.settle) { browser.recallMode = .history }
                    }
                }
                Rule()
                Line("Cookies and sign-ins", "Signs you out of every site") {
                    Pill("Sign out of everything") { browser.clearSites() }
                }
                Rule()
                Line("Cache", "Only what was fetched to draw pages") {
                    Pill("Clear") { browser.clearCache() }
                }
            }
        }
        .transition(.opacity)
    }

    private var historyDetail: String {
        guard let clearsIn, let scope = browser.historyScopes.first(where: { $0.space == clearsIn }) else {
            return "Everywhere you have been"
        }
        return "Where you have been in \(scope.name)"
    }

    private func refresh() {
        let all = browser.history.everything(matching: browser.recallHunt)
        counts = Dictionary(uniqueKeysWithValues: Span.allCases.map { span in (span, all.lazy.filter { span.holds($0.last) }.count) })
        var visits: [String: Int] = [:]
        for trace in all { if let host = trace.url.host() { visits[host, default: 0] += trace.count } }
        most = visits.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.prefix(6).map { ($0.key, $0.value) }
        traces = all.filter { span.holds($0.last) && (site == nil || $0.url.host() == site) }
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: traces) { calendar.startOfDay(for: $0.last) }
        var made: [Listed] = []
        for day in grouped.keys.sorted(by: >) {
            let rows = grouped[day]!.sorted { $0.last > $1.last }
            let named = calendar.isDateInToday(day) || calendar.isDateInYesterday(day)
            let long = When.weekday(day)
            made.append(Listed(id: "day " + day.description, kind: .day(named ? When.day(day) : long, named ? long : "")))
            for trace in rows {
                made.append(Listed(id: trace.id, kind: .trace(trace)))
            }
        }
        lines = made
    }

    /// One line of the list: a day's name, or a page under it.
    struct Listed: Identifiable {
        enum Kind {
            case day(String, String)
            case trace(History.Trace)
        }
        let id: String
        let kind: Kind
    }

    /// One of the most visited sites, by its icon: asked of the site while
    /// it is on screen when none is kept (SiteIcons). History keeps only
    /// the host here, so the site is asked over https.
    private struct SiteChoice: View {
        let host: String
        let count: Int
        let on: Bool
        let act: () -> Void

        @ObservedObject private var icons = SiteIcons.shared
        @Environment(\.asksSitesForIcons) private var allowed

        private var asks: URL? { URL(string: "https://" + host) }

        var body: some View {
            SideChoice(title: Address.withoutWWW(host), icon: icons.icon(host: host), globe: true, count: count, on: on, act: act)
                .onAppear { if allowed { icons.want(asks) } }
                .onDisappear { if allowed { icons.unwant(asks) } }
        }
    }

    /// One line. A title, where it came from, and when — the three things you
    /// scan for, in the order you scan them.
    private struct Row: View {
        let trace: History.Trace
        let go: () -> Void
        let forget: () -> Void

        @State private var hovering = false

        var body: some View {
            // The row is the button that opens the visit; forgetting it is
            // a cross at its end, beside the count and the time and not in
            // their place: a red Remove stood where they had been as soon
            // as the pointer came.
            RowButton(hovering: $hovering, ground: true, action: go) {
                HStack(spacing: 10) {
                    RowIcon(url: trace.url, size: 16)
                    Text(trace.title.isEmpty ? Address.withoutWWW(trace.address) : trace.title)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Text(Address.withoutWWW(trace.address))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if trace.count > 1 {
                        Text("\(trace.count) visits")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 8)
                            .frame(height: 18)
                            .background(Palette.fill, in: Capsule())
                            .fixedSize()
                    }
                    Text(When.clock(trace.last))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .monospacedDigit()
                        .fixedSize()
                }
                .padding(.leading, 14)
                .frame(height: Metrics.pageRow)
            } trailing: {
                // Its room is kept while it is out of sight, so the time
                // doesn't step aside for it.
                IconButton("xmark", label: "Remove from History", glyph: 9, weight: .semibold, size: 22, action: forget)
                    .opacity(hovering ? 1 : 0)
                    .padding(.leading, 4)
                    .padding(.trailing, 8)
            }
        }
    }
}

struct DownloadsPanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var loot: Loot
    @ObservedObject var fetches: Fetches
    /// Under the downloads button or in the side panel (Settings ›
    /// Downloads › Open Downloads): the same list in a narrower place, with
    /// its own title line and cross instead of the plate's.
    let compact: Bool
    /// Under the downloads button, over the page: drawn as the site card
    /// is (SiteCard.swift) rather than as a page of Settings.
    let floating: Bool
    let close: (() -> Void)?

    init(browser: Browser, loot: Loot, compact: Bool = false, floating: Bool = false, close: (() -> Void)? = nil) {
        self.browser = browser
        self.loot = loot
        self.fetches = browser.fetches
        self.compact = compact
        self.floating = floating
        self.close = close
    }

    var body: some View {
        if floating { card } else if compact { small } else { plate }
    }

    /// The card under the downloads button, a menu of the files: the title
    /// line, then the downloads straight on the card, each with its file's
    /// own icon and a wash under the pointer, and Clear List as the card's
    /// last row. No captions, no card within the card.
    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Downloads")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                Door(icon: "arrow.up.forward.square", help: "Show All in a Tab") {
                    close?()
                    browser.hoarding = true
                }
                Door(icon: "folder", help: "Open the Downloads Folder") {
                    NSWorkspace.shared.open(browser.downloadsFolder)
                }
                if let close { Door(icon: "xmark", help: "Close", act: close) }
            }
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .frame(height: 36)
            if fetches.entries.isEmpty && loot.kept.isEmpty {
                Text("Nothing downloaded yet.")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
            } else {
                FadingScroll {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(fetches.entries) { entry in
                            FetchRow(
                                entry: entry,
                                side: 12,
                                pause: { browser.pauseDownload(entry) },
                                resume: { browser.resumeDownload(entry) },
                                retry: { browser.retryDownload(entry) },
                                cancel: { browser.cancelDownload(entry) }
                            )
                        }
                        if !fetches.entries.isEmpty && !loot.kept.isEmpty { cardRule }
                        ForEach(loot.kept) { keep in
                            KeptRow(
                                keep: keep,
                                onCard: true,
                                open: { loot.open(keep) },
                                reveal: { loot.reveal(keep) },
                                forget: { loot.forget(keep) }
                            )
                        }
                    }
                }
                .listHeight(420)
            }
            if !loot.kept.isEmpty {
                Spacer(minLength: 0)
                cardRule
                SiteCard.Row("Clear List") { loot.forgetAll() }
            }
        }
        .padding(6)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// A rule across the card, in from its sides as the site card's are.
    private var cardRule: some View {
        Rectangle().fill(Palette.rule).frame(height: 1)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Downloads")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                // The whole list, sorted by kind, in a tab: the card is
                // where Downloads opens, so this is the way to the rest.
                Door(icon: "arrow.up.forward.square", help: "Show All in a Tab") {
                    close?()
                    browser.hoarding = true
                }
                Door(icon: "folder", help: "Open the Downloads Folder") {
                    NSWorkspace.shared.open(browser.downloadsFolder)
                }
                if let close { Door(icon: "xmark", help: "Close", act: close) }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            list
                .padding(12)
            if !loot.kept.isEmpty {
                Spacer(minLength: 0)
                Rectangle().fill(Palette.hairline).frame(height: 1)
                HStack {
                    Spacer()
                    Pill("Clear list") { loot.forgetAll() }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// What kind of file the page is of.
    private enum Sort: String, CaseIterable, Identifiable {
        case all = "All", documents = "Documents", images = "Images", apps = "Apps"
        var id: Self { self }

        func holds(_ keep: Keep) -> Bool {
            guard self != .all else { return true }
            guard let type = UTType(filenameExtension: (keep.name as NSString).pathExtension) else { return false }
            switch self {
            case .all: return true
            case .images: return type.conforms(to: .image)
            case .apps: return type.conforms(to: .diskImage) || type.conforms(to: .application) || type.conforms(to: .package)
                || ["pkg", "dmg"].contains(type.preferredFilenameExtension ?? "")
            case .documents: return !Sort.images.holds(keep) && !Sort.apps.holds(keep)
            }
        }
    }
    @State private var sort: Sort = .all
    @State private var hunt = ""
    @FocusState private var hunting: Bool
    /// What the files listed come to together, once they are measured
    /// (off the main thread: a file each to ask about).
    @State private var weight: Int64?

    /// Whether a file came in this week: the pictures shown large are this
    /// week's, as the board has them; older ones are in the list.
    static func thisWeek(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        calendar.isDate(date, equalTo: now, toGranularity: .weekOfYear)
    }

    /// Over the list: how many files it holds and, once known, their size
    /// together.
    static func tally(files: Int, bytes: Int64?) -> String {
        let count = files == 1 ? "1 file" : "\(files.formatted()) files"
        guard let bytes, bytes > 0 else { return count }
        return "\(count), \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    /// What the files at these paths come to. One that has gone counts for
    /// nothing.
    nonisolated static func bytes(of paths: [String]) -> Int64 {
        paths.reduce(0) { sum, path in
            sum + Int64((try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    private var shown: [Keep] {
        let words = hunt.trimmingCharacters(in: .whitespaces).lowercased()
        return loot.kept.filter { keep in
            sort.holds(keep) && (words.isEmpty || keep.name.lowercased().contains(words) || keep.from.lowercased().contains(words))
        }
    }

    private var plate: some View {
        let shown = self.shown
        let pictures = Array(shown.filter { Sort.images.holds($0) && DownloadsPanel.thisWeek($0.date) && $0.stillThere }.prefix(8))
        return Plate("Downloads", width: 560, tools: AnyView(HStack(spacing: 8) {
            Segmented(options: Sort.allCases.map { ($0, $0.rawValue) }, selection: $sort)
            Hunt(text: $hunt, prompt: "Search", focus: $hunting).frame(width: 200)
        }), close: close ?? { browser.hoarding = false }) {
            if fetches.entries.isEmpty && loot.kept.isEmpty {
                Nothing("Nothing downloaded yet.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if !fetches.entries.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                ListHeading("Coming in")
                                ForEach(fetches.entries) { entry in
                                    FetchRow(
                                        entry: entry,
                                        onPage: true,
                                        pause: { browser.pauseDownload(entry) },
                                        resume: { browser.resumeDownload(entry) },
                                        retry: { browser.retryDownload(entry) },
                                        cancel: { browser.cancelDownload(entry) }
                                    )
                                }
                            }
                        }
                        if !pictures.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                ListHeading("Pictures this week")
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(alignment: .top, spacing: 12) {
                                        ForEach(pictures) { keep in Picture(keep: keep) { loot.open(keep) } }
                                    }
                                }
                            }
                        }
                        if shown.isEmpty {
                            Nothing("Nothing matches.")
                        } else {
                            // One file a line, straight on the page as the
                            // column's tabs are: its icon, its name, where
                            // it came from and how large it is under that,
                            // and when, which gives way under the pointer
                            // to what is done with it.
                            VStack(alignment: .leading, spacing: 2) {
                                ListHeading("Completed") {
                                    Text(DownloadsPanel.tally(files: shown.count, bytes: weight))
                                        .font(.system(size: 12))
                                        .foregroundStyle(Palette.muted)
                                        .monospacedDigit()
                                        .padding(.trailing, 14)
                                        .task(id: shown.map(\.path)) {
                                            let paths = shown.map(\.path)
                                            weight = await Task.detached(priority: .utility) { DownloadsPanel.bytes(of: paths) }.value
                                        }
                                }
                                ForEach(shown) { keep in
                                    KeptRow(
                                        keep: keep,
                                        onPage: true,
                                        open: { loot.open(keep) },
                                        reveal: { loot.reveal(keep) },
                                        forget: { loot.forget(keep) }
                                    )
                                }
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
                .listHeight(420)
            }
        } foot: {
            HStack {
                Text(loot.kept.isEmpty ? "Files land in \(browser.downloadsFolder.lastPathComponent)"
                     : "Clearing the list leaves the files where they are")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                Spacer()
                if !loot.kept.isEmpty {
                    Pill("Clear List") { loot.forgetAll() }
                }
            }
        }
    }

    /// A file's icon by its kind, as the Finder draws one, not by its
    /// path: one that has gone has an icon too.
    static func icon(of name: String) -> NSImage {
        NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }

    /// A downloaded picture, small: read off the main thread at the size it
    /// is drawn.
    private struct Picture: View {
        let keep: Keep
        let open: () -> Void
        @State private var image: NSImage?
        /// The file's size, read with its picture.
        @State private var size: String?
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 4) {
                    ZStack {
                        Palette.fill
                        if let image {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo").font(.system(size: 18)).foregroundStyle(Palette.muted)
                        }
                    }
                    .frame(width: 150, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    // Under the pointer the picture gets an edge: nothing
                    // said it was a button.
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(hovering ? Palette.ring : .clear, lineWidth: 1)
                    )
                    FadingLine(text: keep.name).font(.system(size: 12)).foregroundStyle(Palette.ink)
                    Text([size, When.day(keep.date)].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                .frame(width: 150, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(Gives())
            .hovers($hovering)
            .modifier(DragOut(keep: keep))
            .task(id: keep.path) {
                let url = keep.url
                let made: CGImage? = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceThumbnailMaxPixelSize: 400,
                    ] as CFDictionary)
                }.value
                image = made.map { NSImage(cgImage: $0, size: .zero) }
                let bytes = await Task.detached(priority: .utility) { DownloadsPanel.bytes(of: [url.path]) }.value
                size = bytes > 0 ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) : nil
            }
        }
    }

    @ViewBuilder
    private var list: some View {
        if fetches.entries.isEmpty && loot.kept.isEmpty {
            Card { Nothing("Nothing downloaded yet.") }
        } else {
            FadingScroll {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if !fetches.entries.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Caption("Current downloads")
                            Card {
                                ForEach(Array(fetches.entries.enumerated()), id: \.element.id) { index, entry in
                                    if index > 0 { Rule() }
                                    FetchRow(
                                        entry: entry,
                                        pause: { browser.pauseDownload(entry) },
                                        resume: { browser.resumeDownload(entry) },
                                        retry: { browser.retryDownload(entry) },
                                        cancel: { browser.cancelDownload(entry) }
                                    )
                                }
                            }
                        }
                    }

                    if !loot.kept.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Caption("Completed")
                            Card {
                                ForEach(Array(loot.kept.enumerated()), id: \.element.id) { index, keep in
                                    if index > 0 { Rule() }
                                    KeptRow(
                                        keep: keep,
                                        open: { loot.open(keep) },
                                        reveal: { loot.reveal(keep) },
                                        forget: { loot.forget(keep) }
                                    )
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 2)
            }
            // Hairlines from edge to edge, as Settings' are: the cards hold
            // icons, not text, at the inset a rule would start from.
            .environment(\.ruleInset, 0)
            .listHeight(420)
        }
    }

    /// The list's scroll, fading out at its foot while more lies below
    /// rather than cutting a line in half; less as the end comes up, and
    /// not at all once it is in view. Its head does the same once scrolled,
    /// so a caption going under the title line isn't sliced across. A mask,
    /// so it is the same in light and dark and over whatever the list is
    /// drawn on.
    private struct FadingScroll<Content: View>: View {
        @ViewBuilder let content: () -> Content
        /// Where the list ends, and how tall the scroll is: the end lies
        /// below the foot by the difference.
        @State private var end: CGFloat = 0
        /// Where the list starts: above the scroll's top by as much as it
        /// has been scrolled.
        @State private var start: CGFloat = 0
        @State private var height: CGFloat = 0
        private let fade: CGFloat = 24
        private static var space: String { "downloads.list" }

        var body: some View {
            ScrollView {
                content()
                    // Read where it is rather than sent up as a preference:
                    // one from inside the scroll never came out of it here.
                    .background(GeometryReader { list in
                        let frame = list.frame(in: .named(Self.space))
                        Color.clear
                            .onAppear { end = frame.maxY; start = frame.minY }
                            .onChange(of: frame.maxY) { _, new in end = new }
                            .onChange(of: frame.minY) { _, new in start = new }
                    })
            }
            .coordinateSpace(name: Self.space)
            // Measured beside the scroll, not around it, so it sizes itself
            // as it always has.
            .background(GeometryReader { view in
                Color.clear
                    .onAppear { height = view.size.height }
                    .onChange(of: view.size.height) { _, new in height = new }
            })
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(1 - min(1, max(0, -start) / fade)), .black],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: fade)
                    Rectangle()
                    LinearGradient(colors: [.black, .black.opacity(1 - min(1, max(0, end - height) / fade))],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: fade)
                }
            }
        }
    }

    struct FetchRow: View {
        @ObservedObject var entry: FetchEntry
        /// How far in from its sides: less on the downloads card, whose own
        /// padding makes up the rest.
        var side: CGFloat = 14
        /// On the Downloads page: a line of the list, with the file's icon
        /// and its progress as a line under its name.
        var onPage = false
        let pause: () -> Void
        let resume: () -> Void
        let retry: () -> Void
        let cancel: () -> Void

        private var received: String {
            ByteCountFormatter.string(fromByteCount: entry.completedBytes, countStyle: .file)
        }

        private var bytes: String {
            guard entry.totalBytes > 0 else { return received + " downloaded" }
            let total = ByteCountFormatter.string(fromByteCount: entry.totalBytes, countStyle: .file)
            return "\(received) of \(total)"
        }

        private var stateLabel: String {
            switch entry.state {
            case .downloading: return entry.stalled ? "Stalled" : "Downloading"
            case .pausing: return entry.stopping
            case .paused: return "Paused"
            case .resuming: return "Resuming…"
            case .failed: return "Failed"
            }
        }

        private func status(_ text: String) -> some View {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .monospacedDigit()
                .lineLimit(1)
        }

        private var icon: String {
            switch entry.state {
            case .downloading, .pausing, .resuming: return "arrow.down.circle"
            case .paused: return "pause.circle"
            case .failed: return "exclamationmark.circle"
            }
        }

        var body: some View {
            if onPage { line } else { block }
        }

        /// On the page: the file's icon, its name, how far it has come in
        /// words and as a line, and what can be done with it at the end.
        private var line: some View {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: DownloadsPanel.icon(of: entry.name))
                    .resizable()
                    .frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ViewThatFits(in: .horizontal) {
                        status("\(stateLabel) · \(bytes)")
                        status(stateLabel)
                    }
                    Progress(fraction: entry.fraction)
                    if case .failed = entry.state {
                        Text(entry.errorDescription ?? "The download failed.")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                controls
            }
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .padding(.vertical, 8)
            .frame(minHeight: Metrics.pageRowTall)
            .contentShape(Rectangle())
            .contextMenu { if let address = entry.address { CopyAddress(address: address) } }
        }

        /// How far it has come, as a hairline under its name: grey, as the
        /// ring in the chrome is. Nothing where its size isn't known.
        private struct Progress: View {
            let fraction: Double?

            var body: some View {
                Capsule()
                    .fill(Palette.hairline)
                    .overlay(alignment: .leading) {
                        GeometryReader { room in
                            Capsule()
                                .fill(Palette.soft)
                                .frame(width: room.size.width * min(1, max(0, fraction ?? 0)))
                        }
                    }
                    .frame(height: Metrics.loadingLine)
                    .opacity(fraction == nil ? 0 : 1)
                    .accessibilityElement()
                    .accessibilityLabel("Progress")
                    .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded())) percent" } ?? "")
            }
        }

        private var block: some View {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 18)
                    .padding(.top, 1)
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.name)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    HStack(spacing: 7) {
                        if let fraction = entry.fraction {
                            // Grey, as the ring in the chrome is.
                            Capsule()
                                .fill(Palette.hairline)
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(Palette.ink.opacity(0.6))
                                        .frame(width: 68 * min(1, max(0, fraction)))
                                }
                                .frame(width: 68, height: 3)
                        }
                        // A row with three buttons has little room left: say
                        // less rather than cut the amount out of the middle.
                        ViewThatFits(in: .horizontal) {
                            status("\(stateLabel) · \(bytes)")
                            status("\(stateLabel) · \(received)")
                            status(stateLabel)
                        }
                    }
                    if case .failed = entry.state {
                        Text(entry.errorDescription ?? "The download failed.")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    // Beside the text, the buttons left it a few letters
                    // wide; under it, the name and status read whole.
                    controls
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, side)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
            .contextMenu { if let address = entry.address { CopyAddress(address: address) } }
        }

        @ViewBuilder
        private var controls: some View {
            switch entry.state {
            case .downloading:
                HStack(spacing: 4) {
                    if entry.canPause { Quick("Pause", act: pause) }
                    Quick("Cancel", act: cancel)
                }
            case .pausing:
                HStack(spacing: 4) {
                    Quick(entry.stopping, act: {})
                        .disabled(true)
                    Quick("Cancel", act: cancel)
                }
            case .paused:
                HStack(spacing: 4) {
                    if entry.canResume {
                        Quick("Resume", act: resume)
                    } else if entry.canRetry {
                        Quick("Retry", act: retry)
                            .help("Start the download again from the beginning")
                    }
                    Quick("Remove", act: cancel)
                }
            case .resuming:
                HStack(spacing: 4) {
                    Quick("Resuming…", act: {})
                        .disabled(true)
                    Quick("Cancel", act: cancel)
                }
            case .failed:
                HStack(spacing: 4) {
                    if entry.canResume { Quick("Resume", act: resume) }
                    if entry.canRetry {
                        Quick("Retry", act: retry)
                            .help("Start the download again from the beginning")
                    }
                    Quick("Remove", act: cancel)
                }
            }
        }
    }

    private struct KeptRow: View {
        let keep: Keep
        /// On the Downloads page: a line of its list, straight on the page
        /// as a tab in the column is, its site and size under its name.
        var onPage = false
        /// On the downloads card: the file's own icon, and the wash out to
        /// the card's padding with its corner, as the site card's rows have.
        var onCard = false
        let open: () -> Void
        let reveal: () -> Void
        let forget: () -> Void

        @State private var hovering = false

        private var bytes: String {
            guard let size = try? keep.url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return "" }
            return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
        }

        /// Under the name on the page: where it came from and how large it
        /// is, or that it has gone.
        private var about: String {
            let said = keep.stillThere ? bytes : "Moved or deleted"
            return [keep.from, said].filter { !$0.isEmpty }.joined(separator: " · ")
        }

        var body: some View {
            if onPage { line } else { block }
        }

        /// The row is the button that opens the file, where there still is
        /// one; when it came, at its end, gives way under the pointer to
        /// Open, Show in Finder and the cross that takes it off the list.
        /// One whose file has gone can only be taken off, and doesn't light
        /// as if it opened.
        private var line: some View {
            RowButton(hovering: $hovering, works: keep.stillThere, ground: true, action: open) {
                HStack(spacing: 12) {
                    // The Mac's own, as the Finder draws the file (#409).
                    Image(nsImage: keep.icon)
                        .resizable()
                        .frame(width: 28, height: 28)
                        .opacity(keep.stillThere ? 1 : 0.5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(keep.name)
                            .font(.system(size: 13))
                            .foregroundStyle(keep.stillThere ? Palette.ink : Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !about.isEmpty {
                            HStack(spacing: 5) {
                                // The site it came from, by its icon; a
                                // screenshot came from the Mac (Screenshots.swift).
                                if keep.from == Screenshots.from {
                                    Image(systemName: "camera.viewfinder").font(.system(size: 11)).frame(width: 12, height: 12)
                                } else if !keep.from.isEmpty {
                                    RowIcon(host: keep.from, asks: keep.address.flatMap(URL.init(string:)), size: 12)
                                }
                                Text(about)
                                    .font(.system(size: 12))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .foregroundStyle(Palette.muted)
                        }
                    }
                    Spacer(minLength: 8)
                    if !hovering {
                        Text(When.said(keep.date))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, hovering ? 0 : 14)
                .frame(height: Metrics.pageRowTall)
            } trailing: {
                if hovering {
                    HStack(spacing: 6) {
                        if keep.stillThere {
                            Quick("Open", act: open)
                            Quick("Show in Finder", act: reveal)
                        }
                        IconButton("xmark", label: "Remove from List", glyph: 9, weight: .semibold, size: 22, action: forget)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 8)
                }
            }
            .contextMenu { if let address = keep.address { CopyAddress(address: address) } }
            .modifier(DragOut(keep: keep))
        }

        private var block: some View {
            RowButton(hovering: $hovering, works: keep.stillThere,
                      band: onCard ? 0 : RowButton<EmptyView, EmptyView>.inset,
                      corner: onCard ? Radius.card : Radius.row, action: open) {
                HStack(spacing: onCard ? 10 : 12) {
                    if onCard {
                        Image(nsImage: keep.icon)
                            .resizable()
                            .frame(width: 28, height: 28)
                            .opacity(keep.stillThere ? 1 : 0.5)
                    } else {
                        // The Mac's own, as the Finder draws the file, in the
                        // room the row has always given it: a document's icon
                        // is transparent at its sides.
                        Image(nsImage: keep.icon)
                            .resizable()
                            .frame(width: 32, height: 32)
                            .frame(width: 26, height: 32)
                            .opacity(keep.stillThere ? 1 : 0.5)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(keep.name)
                            .font(.system(size: 13))
                            .foregroundStyle(keep.stillThere ? Palette.ink : Palette.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if !keep.stillThere {
                            Text("Moved or deleted").font(.system(size: 12)).foregroundStyle(Palette.muted)
                        } else {
                            Text(keep.from.isEmpty ? When.said(keep.date) : "\(keep.from) · \(When.said(keep.date))")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .padding(.leading, onCard ? 10 : 14)
                .padding(.trailing, hovering ? 0 : (onCard ? 12 : 14))
                .frame(minHeight: onCard ? 44 : 46)
            } trailing: {
                if hovering {
                    HStack(spacing: 12) {
                        if keep.stillThere { Quick("Show in Finder", act: reveal) }
                        Quick("Remove", tint: Palette.danger, act: forget)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, onCard ? 12 : 14)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Palette.muted)
            .contextMenu { if let address = keep.address { CopyAddress(address: address) } }
            .modifier(DragOut(keep: keep))
        }
    }

    /// A finished download dragged out of the list as its file, onto a page
    /// or into another app, with the file's own icon under the pointer. A
    /// row whose file has gone has nothing to drag. The drag starts only
    /// once the pointer moves, so a click still opens the file.
    private struct DragOut: ViewModifier {
        let keep: Keep

        func body(content: Content) -> some View {
            if keep.stillThere {
                content.onDrag {
                    keep.dragged ?? NSItemProvider()
                } preview: {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: keep.path))
                        .resizable()
                        .frame(width: 32, height: 32)
                }
            } else {
                content
            }
        }
    }

    /// A row's right-click, for handing the download to another app.
    private struct CopyAddress: View {
        let address: String

        var body: some View {
            Button("Copy Address") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address, forType: .string)
            }
        }
    }
}
