import Foundation
import SwiftUI

// The tabs that left the column, as Arc's archive keeps them.
//
// ⇧⌘T and Recently Closed hold a dozen closes, and only until Lun quits;
// History has each page among everything else. Here are the tabs you closed
// and the ones Lun closed for you (Settings › Tabs › Close tabs left alone,
// Closing.swift), newest first, for thirty days: in the Library's Archive
// and History › Archive…, with a search, and a click opens one again in the
// space on screen. The groups you archive are listed among them, but not
// kept here: PutAwayGroups has them, for as long as you leave them there.
//
// Only a page you closed yourself is one you closed: not a window's when the
// window goes, nor one that closed itself, or that an extension did
// (Browser.close). Each kind has five hundred places of its own: in one
// list, a day of tabs closed by hand would push out what Lun closed while
// nobody looked, which is what is looked for here. A page is one line, at its
// last close, and none once ⇧⌘T, ⌘Z or Recently Closed has it open again.
//
// Never a private tab, which nothing keeps, nor anything at all while Lun
// keeps no history. Each profile has its own, as it has its own history: a
// window lists only its profile's, and deleting a profile, or clearing its
// history, empties it.

/// One tab that closed, as the archive keeps it.
struct Archived: Codable, Identifiable, Equatable {
    enum Closer { case you, lun }

    var id = UUID()
    let url: URL
    let title: String
    /// When it was closed.
    let closed: Date
    /// Closed by you. Not said of one Lun closed, which is all there was up
    /// to 0.6.14: its files read as they are, and it reads these.
    var yours: Bool? = nil
    /// The signed-out space it was closed in, or nil for one that shares its
    /// profile's history (and for any from 0.6.14 or before): which Clear
    /// History takes it, as Browser.Ghost.space.
    var space: UUID? = nil

    var closer: Closer { yours == true ? .you : .lun }
    var label: String { title.isEmpty ? Address.withoutWWW(Address.editable(url)) : title }
    var site: String { Address.withoutWWW(url.host() ?? Address.editable(url)) }
}

@MainActor
final class Archive: ObservableObject {
    /// Newest first.
    @Published private(set) var tabs: [Archived] = []

    /// Kept at most of each kind, yours and Lun's: far more than anybody
    /// scrolls back through, and a small file.
    nonisolated static let cap = 500
    /// Kept for a month: past that, History has it.
    nonisolated static let lasts: TimeInterval = 30 * 86_400

    let file: URL
    /// Its profile deleted: nothing more is written.
    private var retired = false
    /// Closed as part of one act still going on (see together).
    private var waiting: [Archived] = []
    private var acts = 0

    init(file name: String) {
        file = Store.file(name)
        let saved = Store.read(file) { try? Archive.decoder.decode([Archived].self, from: $0) }
        tabs = Archive.trimmed(saved ?? [], now: Date())
    }

    // MARK: - each profile's

    private static var made: [UUID: Archive] = [:]

    /// archive.json for Personal, one of its own for each other profile, as
    /// history is (see Profiles.history).
    static func fileName(of profile: UUID) -> String {
        profile == Profile.personalID ? "archive.json" : "archive-\(profile.uuidString).json"
    }

    static func of(_ profile: UUID) -> Archive {
        if let archive = made[profile] { return archive }
        let archive = Archive(file: fileName(of: profile))
        made[profile] = archive
        return archive
    }

    /// A profile deleted: its archive emptied and its file gone, opened
    /// this run or not.
    static func forget(profile: UUID) {
        made.removeValue(forKey: profile)?.retired = true
        Disk.remove(Store.file(fileName(of: profile)))
    }

    /// A signed-out space deleted, its history with it (Spaces.erase): what
    /// was closed there goes too. The space is off the lists by then, so
    /// every profile's is looked through.
    static func forget(space: UUID) {
        for profile in Profiles.shared.list {
            of(profile.id).clear(since: .distantPast) { $0.space == space }
        }
    }

    /// A signed-out space gone to another profile (SpaceMove): what was closed
    /// there goes along, in the new list before it leaves the old one. What
    /// there is no room for stays, rather than push anything out.
    static func move(space: UUID, from source: UUID, to target: UUID) {
        let old = of(source), new = of(target)
        guard old !== new, !new.retired else { return }
        var room = Dictionary(grouping: new.tabs, by: \.closer).mapValues { cap - $0.count }
        let going = old.tabs.filter { tab in
            guard tab.space == space, room[tab.closer, default: cap] > 0 else { return false }
            room[tab.closer, default: cap] -= 1
            return true
        }
        guard !going.isEmpty else { return }
        let ids = Set(going.map(\.id))
        new.tabs = trimmed(new.tabs + going, now: Date())
        new.save()
        old.tabs.removeAll { ids.contains($0.id) }
        old.save()
    }

    // MARK: - changing it

    /// A tab just closed, by Lun unless told. A page already here moves to
    /// the top, as whoever closed it last left it.
    /// Whether it is kept.
    @discardableResult
    func add(_ url: URL, title: String, at closed: Date = Date(), by closer: Archived.Closer = .lun, space: UUID? = nil) -> Bool {
        guard !retired, let url = History.kept(url) else { return false }
        waiting.append(Archived(url: url, title: title, closed: closed, yours: closer == .you ? true : nil, space: space))
        guard acts == 0 else { return true }
        takeIn()
        return tabs.contains { $0.url == url }
    }

    /// Tabs closed as one act, Close Other Tabs say: in the list together
    /// once it is over, which is told, and written, once.
    func together(_ act: () -> Void) {
        acts += 1
        act()
        acts -= 1
        if acts == 0 { takeIn() }
    }

    private func takeIn() {
        guard !waiting.isEmpty else { return }
        var pages = Set<URL>()
        let new = waiting.reversed().filter { pages.insert($0.url).inserted }
        waiting = []
        guard !retired else { return }
        tabs = Archive.trimmed(new + tabs.filter { !pages.contains($0.url) }, now: Date())
        save()
    }

    /// What putting some tabs away changed: the ones added, and those that
    /// gave them their place (the same page from before, the oldest).
    struct Step {
        let added: Set<Archived.ID>
        let out: [Archived]
    }

    func step(since before: [Archived]) -> Step {
        let were = Set(before.map(\.id)), are = Set(tabs.map(\.id))
        return Step(added: are.subtracting(were), out: before.filter { !are.contains($0.id) })
    }

    /// Taken back with the tabs (Browser.undoPlan): out of the archive again. What
    /// they pushed out comes back only if nobody has taken any of them out,
    /// or cleared the archive, since.
    func undo(_ step: Step) {
        let whole = step.added.isSubset(of: tabs.map(\.id))
        tabs = Archive.trimmed(tabs.filter { !step.added.contains($0.id) } + (whole ? step.out : []), now: Date())
        save()
    }

    /// Another browser's open tabs past the ones that stay open, the latest
    /// first, put away together as of now. A page here already keeps its
    /// place and its days. Says how many are new, and gives back the ones
    /// there is no room for, rather than push out what is here.
    func take(_ pages: [ArcSidebar.Open], at now: Date = Date()) -> (new: Int, left: [ArcSidebar.Open]) {
        guard !retired else { return (0, pages) }
        let here = Archive.trimmed(tabs, now: now)
        let room = Archive.cap - here.filter { $0.closer == .lun }.count
        var have = Set(here.map(\.url)), new: [Archived] = [], left: [ArcSidebar.Open] = []
        for page in pages {
            guard let url = History.kept(page.item.url) else { left.append(page); continue }
            guard !have.contains(url) else { continue }
            guard room > new.count else { left.append(page); continue }
            have.insert(url)
            // A second apart: the file keeps no less, and their order with it.
            new.append(Archived(url: url, title: page.item.name ?? page.item.title, closed: now.addingTimeInterval(-Double(new.count))))
        }
        guard !new.isEmpty else { return (0, left) }
        tabs = Archive.trimmed(new + here, now: now)
        save()
        return (new.count, left)
    }

    func remove(_ id: Archived.ID) {
        guard tabs.contains(where: { $0.id == id }) else { return }
        tabs.removeAll { $0.id == id }
        save()
    }

    /// Pages open again, by ⇧⌘T or from here: no longer ones that left.
    func remove(pages: [URL]) {
        let back = Set(pages.compactMap(History.kept))
        guard tabs.contains(where: { back.contains($0.url) }) else { return }
        tabs.removeAll { back.contains($0.url) }
        save()
    }

    func clear() {
        guard !tabs.isEmpty else { return }
        tabs = []
        save()
    }

    /// The tabs closed at `since` or after that `going` takes, with the
    /// history of that time (Browser.clearHistory).
    func clear(since: Date, where going: (Archived) -> Bool = { _ in true }) {
        let left = tabs.filter { $0.closed < since || !going($0) }
        guard left.count < tabs.count else { return }
        tabs = left
        save()
    }

    /// What the list shows: past the month, nothing, even before anything
    /// is next added; and, with words typed, what has all of them in its
    /// title or address.
    func listed(matching hunt: String = "", now: Date = Date()) -> [Archived] {
        let words = hunt.lowercased().split(whereSeparator: \.isWhitespace)
        // In order and within the cap already, as every change to the list
        // leaves it: only the month moves on while nothing is changed.
        let since = now.addingTimeInterval(-Archive.lasts)
        let fresh = tabs.prefix { $0.closed >= since }
        if words.isEmpty { return Array(fresh) }
        return fresh.filter { tab in
            let text = (tab.title + " " + tab.url.absoluteString).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
    }

    /// Newest first, a month at most, and no more of either kind than the cap.
    nonisolated static func trimmed(_ list: [Archived], now: Date) -> [Archived] {
        let since = now.addingTimeInterval(-lasts)
        var yours = 0, lun = 0
        return list.filter { $0.closed >= since }.sorted { $0.closed > $1.closed }.filter { tab in
            if tab.closer == .you {
                yours += 1
                return yours <= cap
            }
            lun += 1
            return lun <= cap
        }
    }

    private func save() {
        guard !retired else { return }
        let snapshot = tabs
        Disk.write(file) { try? Archive.encoder.encode(snapshot) }
    }

    nonisolated private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    nonisolated private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

extension Browser {
    /// This window's profile's.
    var archive: Archive { Archive.of(profileID) }

    /// A tab closing, into the archive first: by itself (Closing.swift), in
    /// a plan you said yes to (AgentArrange), or by you (remember). Whether
    /// it is there now.
    @discardableResult
    func archive(_ tab: Tab, by closer: Archived.Closer) -> Bool {
        guard let url = archivable(tab) else { return false }
        return archive.add(url, title: tab.name ?? tab.title, by: closer, space: Spaces.owner(of: tab.store))
    }

    /// The address the archive would keep a tab by, as the tab knows it,
    /// asleep or not; nil when it keeps nothing of it. Lun's own pages are
    /// one click away already. A pop-up's page, a script's or a coding
    /// agent's was never a tab of yours to look for.
    func archivable(_ tab: Tab) -> URL? {
        guard !tab.shy, !tab.bench, !tab.agent, !tab.popup, !isPopup, prefs.keepsHistory,
              let url = tab.address ?? tab.page?.url, InternalPage(url: url) == nil,
              ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return History.kept(url)
    }

    /// From the list: a tab of its own in the space on screen, in front,
    /// and out of the archive and of what ⇧⌘T brings back.
    func reopen(_ archived: Archived) {
        archive.remove(archived.id)
        forgetClosed(pages: [archived.url])
        _ = open(archived.url, foreground: true)
    }

    /// History › Archive…, in a tab.
    var archiving: Bool {
        get { pageTab(.archive) != nil }
        set { if newValue { show(InternalPage(.archive)) } else { putAway(.archive) } }
    }

    // MARK: - the list

    /// What the Archive shows in this window, newest first: its profile's
    /// tabs, and the groups put away from the space it is in.
    func archiveLines(_ archive: Archive, matching hunt: String = "") -> [ArchiveLine] {
        let tabs = archive.listed(matching: hunt).map(ArchiveLine.tab)
        let groups = groupsAway.filter { $0.matches(hunt) }.map(ArchiveLine.group)
        return groups.isEmpty ? tabs : (tabs + groups).sorted { $0.at > $1.at }
    }

    /// Said where there is nothing yet: what will be there.
    var archiveAwaits: String {
        let groups = prefs.usesTabGroups && !isPrivate
        guard prefs.keepsHistory else {
            return groups ? "Groups you archive show here. Closed tabs don't, as Lun keeps no history."
                          : "Lun keeps no history, so the tabs you close don't show here."
        }
        return groups ? "Tabs you close and groups you archive show here." : "Tabs you close show here."
    }

    /// A line clicked: its page in a tab again, or its group in the row.
    func bringBack(_ line: ArchiveLine) {
        switch line {
        case .tab(let tab): reopen(tab)
        case .group(let group): bringBack(group.id)
        }
    }

    /// Reopen All, over a day's lines: its groups in the row again, then its
    /// tabs, the first in front and the rest asleep behind it, as Open All in
    /// New Tabs opens a folder's. A day of tabs closed by hand can be many.
    func bringBack(_ lines: [ArchiveLine]) {
        for line in lines {
            if case .group(let group) = line { bringBack(group.id) }
        }
        let closed = lines.compactMap(\.tab)
        archive.remove(pages: closed.map(\.url))
        forgetClosed(pages: closed.map(\.url))
        for (index, tab) in closed.enumerated() {
            let made = open(tab.url, foreground: index == 0, atEnd: true, mayWait: true)
            if index > 0, made.asleep { made.restore(url: tab.url, title: tab.title) }
        }
    }

    /// A line's Remove. A tab is in History still; a group is nowhere else,
    /// so it is asked about first.
    func letGo(_ line: ArchiveLine, from archive: Archive) {
        switch line {
        case .tab(let tab): archive.remove(tab.id)
        case .group(let group):
            Ask.sure("Remove “\(group.name)”?",
                     detail: group.shape.tabs.count == 1 ? "Its page goes with it, and the group can't be brought back."
                                                         : "Its \(group.counted) go with it, and the group can't be brought back.",
                     confirm: "Remove") { _ = PutAwayGroups.shared.take(group.id) }
        }
    }
}

/// One line of the Archive: a tab that closed, or a group put away, which
/// PutAwayGroups keeps.
enum ArchiveLine: Identifiable {
    case tab(Archived)
    case group(PutAwayGroups.Kept)

    var id: UUID {
        switch self {
        case .tab(let tab): return tab.id
        case .group(let group): return group.id
        }
    }

    /// When it left the column.
    var at: Date {
        switch self {
        case .tab(let tab): return tab.closed
        case .group(let group): return group.at
        }
    }

    var label: String {
        switch self {
        case .tab(let tab): return tab.label
        case .group(let group): return group.name
        }
    }

    /// Under its name: a tab's site, or how much a group holds.
    var about: String {
        switch self {
        case .tab(let tab): return tab.site
        case .group(let group): return group.counted
        }
    }

    var tab: Archived? {
        if case .tab(let tab) = self { return tab }
        return nil
    }

    /// Said only of these: what you closed or put away yourself, you know.
    var byLun: Bool { tab?.closer == .lun }

    /// What a click does, for its menu and its tooltip.
    var back: String { tab == nil ? "Bring Back Group" : "Open Again" }
    var help: String { tab == nil ? "Bring the group back" : "Open again in this space" }

    /// "3 tabs", "1 group", "3 tabs, 1 group".
    static func count(_ lines: [ArchiveLine]) -> String {
        let tabs = lines.compactMap(\.tab).count, groups = lines.count - tabs
        var parts: [String] = []
        if tabs > 0 || groups == 0 { parts.append(tabs == 1 ? "1 tab" : "\(tabs) tabs") }
        if groups > 0 { parts.append(groups == 1 ? "1 group" : "\(groups) groups") }
        return parts.joined(separator: ", ")
    }
}

/// A day of the Archive and what left the column on it, newest first.
struct ArchiveDay: Identifiable {
    let id: Date
    let title: String
    let lines: [ArchiveLine]

    /// The lines come newest first, so a day's are together already.
    static func all(_ lines: [ArchiveLine], now: Date = Date(), calendar: Calendar = .current) -> [ArchiveDay] {
        var days: [(day: Date, lines: [ArchiveLine])] = []
        for line in lines {
            let day = calendar.startOfDay(for: line.at)
            if days.last?.day == day { days[days.count - 1].lines.append(line) } else { days.append((day, [line])) }
        }
        return days.map { ArchiveDay(id: $0.day, title: When.day($0.day, now: now, calendar: calendar), lines: $0.lines) }
    }
}

/// A line's sign: the page's icon, or a stack in the group's colour.
struct ArchiveSign: View {
    let line: ArchiveLine
    var size: CGFloat = 16

    var body: some View {
        switch line {
        case .tab(let tab):
            RowIcon(url: tab.url, size: size)
        case .group(let group):
            Image(systemName: "rectangle.stack.fill")
                .resizable()
                .scaledToFit()
                .foregroundStyle(tint(group.colour))
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }

    private func tint(_ colour: Int?) -> Color {
        guard let colour, colour > 0, Spaces.colours.indices.contains(colour) else { return Palette.muted }
        return Spaces.colours[colour]
    }
}

/// A line's own menu, in the Library and on the page.
struct ArchiveMenu: View {
    let line: ArchiveLine
    let back: () -> Void
    let remove: () -> Void

    var body: some View {
        Button(line.back, action: back)
        Divider()
        Button(line.tab == nil ? "Remove Group…" : "Remove", action: remove)
    }
}

/// History › Archive…: History's look, its days and its rows, for the tabs
/// that closed and the groups put away. The Library's Archive has the same
/// list; with the tabs across the top there is no Library, and this is it.
struct ArchivePanel: View {
    @ObservedObject var browser: Browser
    @ObservedObject var archive: Archive
    @ObservedObject private var away = PutAwayGroups.shared

    @FocusState private var hunting: Bool
    @State private var hunt = ""
    @Environment(\.asTab) private var asTab

    init(browser: Browser, archive: Archive) {
        self.browser = browser
        self.archive = archive
    }

    var body: some View {
        let lines = browser.archiveLines(archive, matching: hunt)
        Plate("Archive", line: "Tabs closed in the last 30 days, and groups you archived.", width: 600,
              tools: AnyView(tools), close: { browser.archiving = false }) {
            if lines.isEmpty {
                Nothing(hunt.isEmpty ? browser.archiveAwaits : "Nothing matches.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        ForEach(ArchiveDay.all(lines)) { day in
                            VStack(alignment: .leading, spacing: 10) {
                                ListHeading(day.title, detail: ArchiveLine.count(day.lines)) {
                                    Pill("Reopen All") { browser.bringBack(day.lines) }
                                }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], alignment: .leading, spacing: 12) {
                                    ForEach(day.lines) { line in
                                        Tile(line: line, go: { browser.bringBack(line) }, remove: { browser.letGo(line, from: archive) })
                                    }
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
                Text(ArchiveLine.count(lines))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                Spacer()
                if !archive.tabs.isEmpty {
                    // The groups stay: each is let go of by itself.
                    Pill(browser.groupsAway.isEmpty ? "Clear" : "Clear Tabs") { archive.clear() }
                }
            }
        }
        .onAppear { hunting = true }
    }

    private var tools: some View {
        HStack(spacing: 8) {
            // What the pop-up chooses, said before it, as the board has it:
            // "After 12 hours" alone didn't say what happens then. In a tab,
            // where there is the room; a card's title row has none to spare.
            if asTab {
                Text("Archive tabs")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityHidden(true)
            }
            PopUp("Archive tabs", shows: browser.prefs.tabLife.title,
                    selection: Binding(get: { browser.prefs.tabLife }, set: { browser.prefs.tabLife = $0 })) {
                ForEach(TabLife.allCases) { Text($0.title).tag($0) }
            }
            Hunt(text: $hunt, prompt: "Search", focus: $hunting).frame(width: 180)
        }
    }

    /// A tab that closed, or a group: its sign, its name, its site or its
    /// size, and for a tab how long it stays.
    struct Tile: View {
        let line: ArchiveLine
        let go: () -> Void
        let remove: () -> Void

        @State private var hovering = false

        static func left(closed: Date, now: Date) -> String {
            let days = max(0, Int((Archive.lasts - now.timeIntervalSince(closed)) / 86_400))
            return days == 1 ? "1 day" : "\(days) days"
        }

        var body: some View {
            // The tile is the button that opens it again; its cross lies
            // over it, not in it, and takes its own click.
            Button(action: go) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .top, spacing: 8) {
                        ArchiveSign(line: line, size: 24)
                        Spacer(minLength: 0)
                        if line.byLun {
                            // Out of the cross's way.
                            Text("Closed by Lun")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                                .opacity(hovering ? 0 : 1)
                        }
                    }
                    FadingLine(text: line.label).font(.system(size: 13)).foregroundStyle(Palette.ink)
                    // The site gives way first, at its end: cut in the
                    // middle with its time, it lost its last letters and
                    // the dot between them.
                    HStack(spacing: 4) {
                        Text(line.about).lineLimit(1).truncationMode(.tail)
                        Text("· \(When.clock(line.at))").fixedSize()
                        Spacer(minLength: 4)
                        // How long it still stays, as the board has it: the
                        // page's own line says what the days are, and "29 days
                        // left" beside a site and a time left the site three
                        // letters at 12 points. A group stays.
                        if let tab = line.tab {
                            let left = Tile.left(closed: tab.closed, now: Date())
                            Text(left).fixedSize()
                                .accessibilityLabel("\(left) left")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                }
                .padding(12)
                .background(hovering ? Palette.fillHover : Palette.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(Gives())
            .accessibilityAction(named: "Remove", remove)
            .overlay(alignment: .topTrailing) {
                if hovering {
                    IconButton("xmark", label: "Remove \(line.label)", glyph: 10, weight: .semibold, size: 22, tip: "Remove", action: remove)
                        .padding(12)
                }
            }
            .hovers($hovering)
            .contextMenu { ArchiveMenu(line: line, back: go, remove: remove) }
            .help(line.help)
        }
    }
}
