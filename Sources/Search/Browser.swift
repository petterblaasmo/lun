import os
import SwiftUI
import WebKit
import Combine
import UniformTypeIdentifiers

// Everything the window knows: which tabs exist, which one is showing, and
// whether the address field is up. Small enough to read in one sitting, which
// is the point of a browser with no features.

/// What every window shares: the settings, History, bookmarks, the
/// downloads list and the downloads under way, hidden elements, and the
/// one floating video. Each window's Browser holds only its own tabs and
/// what is drawn over them.
@MainActor
enum Shared {
    static let prefs = Preferences()
    static let curtain = Curtain()
    static let loot = Loot()
    static let floater = Float()
    static let fetches = Fetches()
}

@MainActor
final class Browser: NSObject, ObservableObject {
    private static var activeFileImports: [UUID: ImportFile.Control] = [:]
    private static var fileImportTerminating = false

    static func cancelAllFileImports() -> Bool {
        fileImportTerminating = true
        for control in activeFileImports.values { control.cancel() }
        return !activeFileImports.isEmpty
    }

    static var hasActiveFileImports: Bool { !activeFileImports.isEmpty }
    /// With groups on, every change to the row ends with it put back in the
    /// order it is shown in (see arrangeGroupedTabs): a tab made by a link,
    /// Peek, the little window or Move to Space lands wherever its own code
    /// puts it, and is then taken to its group or out of the groups' way.
    /// ⌘1–9, ⌃Tab and the extensions' tab indexes read this row, so it and
    /// what is on screen never disagree.
    @Published private(set) var tabs: [Tab] = [] {
        didSet {
            // What was worked out from the row goes with it (see grouped, active).
            groupedRow = nil
            activeHit = nil
            arrangeGroupedTabs()
            if !selectedTabIDs.isEmpty {
                let valid = selectedTabIDs.intersection(Set(tabs.map(\.id)))
                if valid != selectedTabIDs { selectedTabIDs = valid }
            }
            if let selectionAnchor, !tabs.contains(where: { $0.id == selectionAnchor }) {
                self.selectionAnchor = nil
            }
        }
    }
    /// Tabs picked with Command or Shift. The active page remains where it is.
    @Published private(set) var selectedTabIDs: Set<Tab.ID> = []
    private var selectionAnchor: Tab.ID?
    @Published private(set) var splits: [TabSplit] = [] {
        didSet {
            // A pair taken apart can leave a peek's tab off screen.
            if peekTab != nil { followPeek() }
            // Pages say where they are as they scroll only while something
            // wants it: here, Scroll Together (see Tab.scrollsTogether).
            let together = Set(splits.filter(\.scrollsTogether).flatMap(\.tabs))
            for tab in tabs + parkedTabs where tab.scrollsTogether != together.contains(tab.id) {
                tab.scrollsTogether = together.contains(tab.id)
            }
        }
    }
    /// Named tab sections in the current space, in display order: each
    /// group straight after the one holding it (GroupTree.ordered), however
    /// the list was set.
    @Published var tabGroups: [TabGroup] = [] {
        didSet {
            groupedRow = nil
            let ordered = GroupTree.ordered(tabGroups)
            if ordered != tabGroups { tabGroups = ordered }
        }
    }
    @Published var editingGroupID: UUID?
    /// The tab on screen before the last change, and when it changed: a tab
    /// in the column opens as the button goes down (#625), so a tab carried
    /// from there onto the page finds its own page under the hand, and
    /// TabDrag puts this one back to split with.
    private(set) var cameFrom: (id: Tab.ID?, at: TimeInterval)?

    /// An agent's page is watched in this window in place of the tab on
    /// screen (AgentLab): set from there.
    @Published var watchingAgent = false
    /// The tab the column, the strip and the pins mark as the one on screen:
    /// none while an agent's page is watched in its place, so nothing of
    /// yours looks picked, and a press on the tab you were on goes back to
    /// it instead of being taken for a press on the tab already shown.
    var markedID: Tab.ID? { watchingAgent ? nil : activeID }

    /// Counts the picks that put a row in or took one out: a folded group, or
    /// a folded folder of pins, shows the tab in front alone, and a group
    /// opens for the tab picked in it. The rows after it slide for those
    /// (SideBar, TabBar); any other pick moves nothing. A count rather than
    /// what is folded, since folding by the heading has a motion of its own.
    /// Not published: the tab in front is.
    private(set) var rowsTurned = 0

    @Published var activeID: Tab.ID? {
        didSet {
            // The tab just left is the tab just looked at. Whether a tab has
            // gone unwatched long enough to sleep is counted from here, not
            // from when it was first picked.
            // A question the page asked while it was in the background.
            if let id = activeID, id != oldValue, let held = heldDialogs.removeValue(forKey: id) {
                DispatchQueue.main.async { held.forEach { $0.present() } }
            }
            guard oldValue != activeID else { return }
            // A tab of yours brought to the front, however (⌘T, ⌃Tab, ⌘1,
            // a link from another app): an agent's page watched over it is
            // left, or the tab came up behind it with nothing to see.
            if watchingAgent { AgentLab.shared.leave(in: self) }
            // Another tab picked is the space's own from here on, and so is
            // the pin once it is gone back to.
            if let carried, carried.pins != visiblePins { self.carried = nil }
            if foldedAway(oldValue) || foldedAway(activeID) { rowsTurned += 1 }
            // Last, once the tab just left has its words (see below).
            defer { leavePrivateWords() }
            // Another window's card may take the page this one just left
            // (PageHandover.swift): once this change is through.
            if mirrors, twinsJoined {
                DispatchQueue.main.async { [weak self] in
                    NotificationCenter.default.post(name: PageHandover.shown, object: self)
                }
            }
            // In front now: its page, if it was waiting its turn out of
            // sight, loads at once (LoadTurns).
            if let activeID { tabs.first { $0.id == activeID }?.hurry() }
            cameFrom = (oldValue, ProcessInfo.processInfo.systemUptime)
            // The trail Previous and Next Visited Tab walk (see jumpTab).
            if let here = activeSplit?.left ?? activeID { tabJumps[spaceID, default: TabJumps()].visit(here) }
            // A Meet call left gets Meet's own little window, as in Chrome;
            // the one come back to loses it (see MeetPiP.swift).
            MeetPiP.switched(from: oldValue.flatMap { id in tabs.first { $0.id == id } },
                             to: activeID.flatMap { id in tabs.first { $0.id == id } })
            if let line = activeID.flatMap({ id in tabs.first { $0.id == id } })?.pausedLine() { announce(line, stay: 4) }
            // A tab with a peek waiting on it comes back with it.
            if let activeID { switchPeeks(to: activeID) }
            followPeek()
            // A tab picked, from the column or from the keys, puts away the
            // column its key brought out (peekColumn); the pointer's own
            // stays while the pointer is on it, as it always did.
            putPeekAway()
            // Going to another tab ends a page's run of links (see
            // placeForLink) — but with links opened in front beside their
            // page, not going between the page and the tabs it opened: each
            // of them is in front as it opens, and you go back to the page
            // for the next.
            if !(frontLinksBeside && linkRun.map({ run in
                [oldValue, activeID].allSatisfy { $0 == run.opener || $0.map(run.opened.contains) == true }
            }) == true) {
                linkRun = nil
            }
            if veiling { stopHiding() }
            if snapping { stopSnapping() }
            if AgentNotes.shared.pointing == oldValue, oldValue != nil { AgentNotes.shared.done() }
            if BeforeAfter.shared.comparing == oldValue, oldValue != nil { BeforeAfter.shared.done() }
            if boosting != nil { boosting = nil }
            if displayTab?.id == oldValue { cancelDisplay() }
            if decideTab?.id == oldValue { settleCapture() }
            clearTabSelection()
            // What was found belongs to the page just left; the words typed
            // go on to be looked for on this one.
            followFind()
            guard let old = oldValue else { return }
            linkStatus.dismiss()
            let left = tabs.first { $0.id == old }
            left?.touch()
            // An empty new tab left with nothing typed in it goes, once
            // whatever moved off it is through (see dropLeftBlank). Words
            // typed in it stay with it, as select() keeps them.
            if let left, left.isBlank {
                if left.draft.isEmpty, !typed.isEmpty { left.draft = typed }
                DispatchQueue.main.async { [weak self] in self?.dropLeftBlank(old) }
            }
            if prefs.splitView, let pair = splits.first(where: { $0.contains(old) }),
               activeID.map({ !pair.contains($0) }) ?? true {
                for other in tabs where pair.others(than: old).contains(other.id) { other.touch() }
            }
            // The page to come back to, when the pair is chosen again.
            if prefs.splitView, let id = activeID,
               let index = splits.firstIndex(where: { $0.contains(id) }), splits[index].focused != id {
                splits[index].focused = id
            }
            // The switcher's order and pictures, most recently used first.
            // Focus moving within a pair isn't leaving it; a pair left is
            // one entry, under its first page.
            let departed: Tab?
            if prefs.splitView, let pair = splits.first(where: { $0.contains(old) }) {
                if let id = activeID, pair.contains(id) { return }
                departed = tabs.first { $0.id == pair.left }
            } else {
                departed = left
            }
            tabSwitcher.cancel()
            if let departed {
                tabSwitcher.left(departed, alive: Set((tabs + parkedTabs).map(\.id)), current: activeSplit?.left ?? activeID)
            }
        }
    }

    var activeSplit: TabSplit? {
        guard prefs.splitView, let activeID else { return nil }
        return splits.first { $0.contains(activeID) }
    }

    /// The pair a tab is in, while Split View is on. Turned off, pairs are
    /// kept, as groups are, and nothing acts on them until it is back on.
    func split(for tab: Tab) -> TabSplit? {
        guard prefs.splitView else { return nil }
        return splits.first { $0.contains(tab.id) }
    }

    /// Whether a tab has a place of its own in the row: any tab but a
    /// pair's later pages, which share the first one's.
    func standsInRow(_ tab: Tab) -> Bool {
        split(for: tab).map { $0.left == tab.id } ?? true
    }

    /// The pairs' later pages, which stand in no place of their own: the
    /// tabs `standsInRow` turns away, all at once, for walks of the whole row
    /// that would otherwise look every tab up in every pair.
    var pairedOff: Set<Tab.ID> {
        guard prefs.splitView else { return [] }
        var ids = Set<Tab.ID>()
        for pair in splits { for id in pair.tabs where id != pair.left { ids.insert(id) } }
        return ids
    }

    var displayedTabs: [Tab] {
        guard prefs.splitView, !splits.isEmpty else { return tabs }
        let off = pairedOff
        return tabs.filter { !off.contains($0.id) }
    }

    var visibleTabIDs: Set<Tab.ID> {
        guard let activeID else { return [] }
        guard let pair = activeSplit else { return [activeID] }
        return Set(pair.tabs)
    }

    /// Whether a pair can stand as it is in a row: all its tabs there, next
    /// to each other in its order, of one kind and one group, and either
    /// none pinned or all pinned together in one shape (see pin).
    /// A pair kept while Split View was off may have come apart since.
    static func holds(_ pair: TabSplit, in row: [Tab]) -> Bool {
        let places = pair.tabs.compactMap { id in row.firstIndex { $0.id == id } }
        guard pair.tabs.count >= 2, places.count == pair.tabs.count, let first = places.first,
              places == Array(first..<first + places.count) else { return false }
        let members = places.map { row[$0] }
        let lead = members[0]
        return members.allSatisfy { tab in
            let pinnedAlike = tab.pin == nil
                ? lead.pin == nil
                : lead.pin != nil && tab.listed == lead.listed && tab.everywhere == lead.everywhere
            return pinnedAlike && !tab.bench && tab.shy == lead.shy && tab.groupID == lead.groupID
        }
    }

    let tabSwitcher = TabSwitcher()
    /// The tabs you were on, space by space, for Previous and Next Visited
    /// Tab: going to another space and back finds the trail where it was.
    var tabJumps: [UUID: TabJumps] = [:]
    /// Fingers together on the page, and it goes to its card among them.
    lazy var pinch = PinchToTabs(browser: self)

    /// The tab whose page is currently out in the little window. Nothing
    /// floating means no window: the two are checked against each other rather
    /// than trusted to stay in step.
    @Published private(set) var floating: Tab.ID? {
        didSet {
            guard floating == nil, floater.showing else { return }
            floater.drop()
        }
    }

    /// The tabs making sound, or paused from the player at the foot of the
    /// sidebar, the newest to start last (see Player.swift). Kept with the
    /// player off too, so that turning it on shows what already plays, but
    /// only redrawing the window while it is on: a tab starting or stopping
    /// a sound is otherwise nothing the window shows beyond its own row.
    var sounding: [Tab.ID] = [] {
        willSet { if prefs.showsPlayer { objectWillChange.send() } }
    }
    /// The rows that wait to hear whether their video floats (Player.swift).
    var playerHolds = PlayerHolds()

    /// Everything there is to set. Held here so the whole window redraws when
    /// one of them changes.
    let prefs = Shared.prefs
    let linkStatus = LinkStatus()
    /// Settings, in its own tab (see InternalPages.swift). True while the
    /// window has one; set, it is shown or closed.
    var tuning: Bool {
        get { pageTab(.settings) != nil }
        set {
            guard newValue else { return putAway(.settings) }
            show(InternalPage(.settings, settingsPage.rawValue))
            // Already open: its Find a setting takes the keys again, as it
            // does as Settings first opens (SettingsPanel).
            settingsFind += 1
        }
    }
    /// Settings opened at one of its rows, lit for a moment, as a row
    /// found by Find a setting is gone to (SettingsPanel.go).
    func showSetting(_ id: String) {
        settingsRow = id
        tuning = true
    }
    /// The row showSetting asked for, until Settings has gone to it.
    @Published var settingsRow: String?
    /// Extensions, in a tab of their own as History and Downloads are
    /// (search://extensions): the menu's Extensions…, and the puzzle's
    /// Manage Extensions…. They were a page inside Settings, which nobody
    /// looking for their extensions thought to open.
    func showExtensions() {
        show(InternalPage(.extensions))
    }
    /// The first-launch walk-through, over everything. Also from the menu.
    /// It has the keyboard to itself (see `sole`): coming up, it puts away
    /// what was up, and while it is up nothing else of that kind comes over
    /// it. It is left by its own button, as Escape leaves it to be.
    @Published var welcoming = false {
        didSet { if welcoming, !oldValue { sole(.welcome) } }
    }

    /// What comes up over the page when asked for and holds the keyboard
    /// while it is up: Welcome, a site's Boost (with what is hidden on it), the
    /// bookmarks' list off its button, ⌘K's field, the pointer picking
    /// things to hide, the card for a new space, and a tab's own field
    /// (its address or its name).
    enum Overlay { case welcome, boost, bookmarks, switcher, picker, newSpace, tabField }

    /// `overlay` is coming up: whichever of the others is up goes, as its
    /// own key would put it away. Each was a flag of its own, so two could
    /// be up together — the hidden list drawn over Welcome, ⌘K's field left
    /// under the bookmarks' list — one holding the keyboard under the
    /// other, and ⌃Tab's switcher refused until both had been put away.
    /// The last three stacked the same way: with ⌘K's field over the picker
    /// or the card, Escape put away the one underneath and left the field,
    /// and ⌘Z in any field over the picker brought back what was hidden
    /// instead of what was typed (OverlayOwnerTests). A peek is not one of
    /// them: it is a page, and ⌘K is a way to leave it where it is.
    /// False while Welcome is up, which nothing comes over.
    @discardableResult
    private func sole(_ overlay: Overlay) -> Bool {
        if overlay != .welcome, welcoming { return false }
        if overlay != .boost, boosting != nil { boosting = nil }
        if overlay != .bookmarks, bookmarksOpen { bookmarksOpen = false }
        if overlay != .switcher, summoning { putAway() }
        if overlay != .picker, veiling { stopHiding() }
        if overlay != .newSpace, makingSpace {
            cancelSpaceCreation()
            makingSpace = false
        }
        if overlay != .tabField, editingTab != nil { cancelTabEdit() }
        return true
    }
    /// The tab left asleep that would have been in front (LaunchMark.swift).
    var heldBack: Tab.ID?

    // MARK: - bookmarks

    /// This window's profile's (see Profiles.swift).
    let bookmarks: Bookmarks
    /// The full list, for taking things out, in a tab.
    var bookmarking: Bool {
        get { pageTab(.bookmarks) != nil }
        set { if newValue { show(InternalPage(.bookmarks)) } else { putAway(.bookmarks) } }
    }
    /// The dropdown off the button. One overlay at a time (see `sole`).
    @Published var bookmarksOpen = false {
        didSet {
            guard bookmarksOpen, !oldValue else { return }
            guard sole(.bookmarks) else { bookmarksOpen = false; return }
            // In the column of icons both hang off the Library's door.
            if librarySlide.hangs { librarySlide.hangs = false }
        }
    }
    /// What hangs off the button instead of the list: the card for one
    /// bookmark, its name and folder, as ⇧⌘B opens it.
    @Published var bookmarkCard: Bookmark.ID?

    /// The Library, the page before the column's first space (Library.swift).
    let librarySlide = LibrarySlide()
    /// The Library's place shown in this window, where the next window's
    /// and the next launch's opens too.
    @Published var libraryPlace = LibraryPlace.kept {
        didSet { if libraryPlace != oldValue { LibraryPlace.kept = libraryPlace } }
    }

    /// The page you are on is kept, wherever it is filed.
    var pageKept: Bool {
        active?.address.map(bookmarks.contains) ?? false
    }

    /// ⌘D, or ⇧⌘B. The page you are on, at the end of the list, and the card off
    /// the button to name it and file it — or the card for it, if it was
    /// kept already. Without the button on screen (the tabs folded away,
    /// or the button taken out in Settings › Buttons under the column)
    /// there is nothing to hang the card from, and a word says what
    /// happened instead (#1496).
    ///
    /// With ⌘T's field up over a page and an address in it, typed or
    /// finished with Tab, that address is the one kept, not the page under
    /// the field (upstream Search #2210).
    ///
    /// `little`: a small window's page instead, said there: it has no
    /// button to hang the card from either.
    func bookmarkCurrent(_ little: Tab? = nil) {
        if let little {
            if let url = little.address { bookmark(url, title: little.title, little: little) }
            return
        }
        if launching, let url = walkedRow.map({ $0.kind.isPlace ? $0.url : nil }) ?? Address.url(from: typed),
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host()?.isEmpty == false {
            dismiss()
            launchDraft = ""
            bookmark(url, title: url.host() ?? url.absoluteString)
            return
        }
        if let tab = active { bookmark(tab) }
    }

    /// A tab's right-click menu: its page, the tab left where it is.
    func bookmark(_ tab: Tab) {
        guard let url = tab.address else { return }
        bookmark(url, title: tab.title)
    }

    private func bookmark(_ url: URL, title: String, little: Tab? = nil) {
        let kept = bookmarks.bookmark(for: url)
        guard let id = (kept ?? bookmarks.add(url, title: title))?.id else { return }
        // A new one goes into the folder picked last on the card, not the
        // top level every time. One kept before stays where it is.
        let folder = kept == nil ? bookmarks.lastFolder : nil
        if let folder { bookmarks.move(id, into: folder) }
        guard little == nil, !folded, !prefs.hidesBookmarksDoor else {
            let name = folder.flatMap { bookmarks.bookmark($0)?.title }
            say(kept == nil ? name.map { "Bookmarked in \($0)" } ?? "Bookmarked" : "Already a bookmark", of: little)
            return
        }
        bookmarkCard = id
        bookmarksOpen = true
    }

    /// Bookmark All Tabs… has pages to save: not private ones, nor a
    /// script's through the bench, as Clear leaves those out.
    var canBookmarkAllTabs: Bool {
        tabs.contains { $0.isWeb && !$0.shy && !$0.bench }
    }

    /// Bookmark All Tabs… (#1260, upstream Search #2226): the window's
    /// pages, in the column's order, as a new folder. The pages and the
    /// profile's bookmarks are taken before asking, so the folder holds what
    /// was there when it was asked for, whatever changes while the sheet is up.
    func bookmarkAllTabs(asking: (Int, [Bookmark], Bookmark.ID?, @escaping (String, Bookmark.ID?) -> Void) -> Void = Ask.bookmarkTabs) {
        let pages = tabs.compactMap { tab -> Bookmark? in
            guard !tab.shy, !tab.bench, let url = tab.address else { return nil }
            return .site(tab.title, url)
        }
        guard !pages.isEmpty else { return }
        let bookmarks = bookmarks
        asking(pages.count, bookmarks.roots, bookmarks.lastFolder) { name, folder in
            bookmarks.insert(.folder(name, pages), into: folder)
        }
    }

    /// The button: the list, never a card left from before.
    func toggleBookmarks() {
        if !bookmarksOpen { bookmarkCard = nil }
        bookmarksOpen.toggle()
    }

    /// Another browser's bookmarks, folders and all — one profile's, or
    /// every profile's when nil — and, behind them, the icons it had for
    /// those sites, so the menu wears them from the start instead of a
    /// letter each. Returns how many pages came over, and how many were
    /// here already. `replacing`: what came from this browser before —
    /// as recorded, nothing guessed — is taken out first, and these come
    /// fresh in its place.
    ///
    /// Only when every profile read cleanly: a file that didn't read is not
    /// an empty browser, and taking out what came before for it lost
    /// bookmarks for good (#375). Then what came before stays, what could be
    /// read is added as usual, and `kept` says so.
    ///
    /// `read`: what was read from it already, off the main thread, since
    /// reading Brave's waits for macOS to ask about its key.
    @discardableResult
    func takeBookmarks(from source: ImportSource, profile: String? = nil, replacing: Bool = false,
                       read: ImportSource.BookmarkRead? = nil) -> (added: Int, already: Int, kept: Bool) {
        let read = read ?? source.bookmarkRead(profile: profile)
        let found = read.nodes
        var kept = false
        if replacing, let earlier = ImportRecords.of(source.name), !earlier.bookmarkIDs.isEmpty {
            if read.complete {
                bookmarks.withdraw(earlier.bookmarkIDs)
                ImportRecords.forgetBookmarks(source.name)
            } else {
                kept = true
            }
        }
        let (count, already, ids) = bookmarks.takeNoting(found, from: source.name)
        ImportRecords.note(source.name, bookmarks: ids, bookmarks: count)
        announce(
            kept ? "Couldn't read all of \(source.name)'s bookmarks: what came from it before was kept"
                : read.locked ? "Couldn't read all of \(source.name)'s bookmarks: allow macOS to hand over its key and try again"
                : Bookmarks.count(found) == 0 ? "No bookmarks in \(source.name)"
                : count == 0 ? "The bookmarks from \(source.name) were all here already"
                : already == 0 ? "\(count) bookmarks from \(source.name)"
                : "\(count) new bookmarks from \(source.name), \(already) already here"
        )
        let urls = Bookmarks.urls(found)
        DispatchQueue.global(qos: .utility).async {
            let icons = source.icons(profile: profile, for: urls)
            Task { @MainActor in
                for (host, data) in icons { await Favicons.shared.adopt(data, for: host) }
                self.objectWillChange.send()
            }
        }
        return (count, already, kept)
    }

    /// Bring Things Over, in a tab, open while set: the browser it starts
    /// on by name, or "" for the first one found.
    var bringingIn: String? {
        get { pageTab(.importing).map { $0.page?.detail ?? "" } }
        set {
            if let newValue { show(InternalPage(.importing, newValue)) } else { putAway(.importing) }
        }
    }
    struct FileImportJob: Identifiable {
        let id: UUID
        let filename: String
        var message: String
        var completed = 0
        var total: Int?
        var cancelling = false
    }
    @Published private(set) var fileImport: FileImportJob?
    private var fileImportControl: ImportFile.Control?

    func cancelFileImport() {
        guard fileImport != nil else { return }
        fileImport?.cancelling = true
        fileImport?.message = "Cancelling…"
        fileImportControl?.cancel()
    }
    /// The sheet opened from Settings › Extensions: only the extensions
    /// ticked, on a browser that has some. Read once as it opens.
    var bringingExtensions = false

    /// ⇧⌘S. The same tabs, down the left or across the top, in this window
    /// alone (#502): Settings is where every window changes at once.
    func toggleSidebar() {
        withAnimation(Motion.glide) { sidebar.toggle() }
        Browsers.lastSidebar = sidebar
        Browsers.saveSoon()
    }

    func searchURL(for text: String) -> URL? {
        Engine.url(for: text, template: prefs.engine.template(custom: prefs.customEngine))
    }

    /// Where words in the address field go: the site Tab put there, if any.
    /// That site is this field's alone: a tab's own address, Paste and Go and
    /// the field from any app ask destination(for:).
    func fieldDestination(for typed: String) -> URL? {
        if let site = siteChip { return site.url(for: typed) }
        return destination(for: typed)
    }

    func destination(for typed: String) -> URL? {
        if let url = Address.file(from: typed) ?? Address.url(from: typed) { return url }
        if let (keyword, rest) = Keyword.match(typed, in: prefs.keywords),
           let url = Engine.url(for: rest, template: keyword.template) {
            return url
        }
        return searchURL(for: typed)
    }

    /// ⌘S: the column folded away, and slid out over the page for a look
    /// while it is, or beside it (see Fold.swift and tabsAway). Written down
    /// with the window, so it is still folded at the next launch (idea 738).
    @Published var folded = false {
        didSet { if folded != oldValue, !isPopup { Browsers.saveSoon() } }
    }
    @Published var peeking = false {
        // Going back in, the column still lies over the page while it
        // slides, and the page under it hears nothing until it has gone
        // (see covers).
        // Gone in however it went, it no longer waits for its key: docked
        // by ⌘S, or put back by a change of layout, a key-held peek is over.
        didSet {
            if oldValue, !peeking {
                columnGoneAt = ProcessInfo.processInfo.systemUptime + Motion.columnAway
                peekHeld = false
            }
        }
    }
    /// The folded column brought out by its key rather than by the pointer
    /// (Browser.peekColumn): out until a click on the page, a tab picked,
    /// Esc or the key again, wherever the pointer goes meanwhile.
    @Published var peekHeld = false
    /// When the folded column last put back in is off the page: the end of
    /// its slide, on the system's uptime clock.
    var columnGoneAt: TimeInterval = 0
    /// Back, forward and the address down from the top edge while the
    /// column is folded away (EdgeBar.swift).
    let edgeBar = EdgeBarState()
    /// ⌘S on its way to folding the column under Reduce animations, where
    /// it goes at once: the page already has the room, the column has not
    /// moved yet (see Browser.toggleFold). Fading, it is `fadeWaits`.
    @Published var foldingAway = false
    /// ⌘S sliding the column: the window's stage held at the larger of its
    /// two sizes, its pages going with the card in it (Browser.holdPage).
    /// Its own object, watched by the window's stage alone: the rest of
    /// the window has nothing to do when it starts or ends.
    let foldHold = FoldHold()
    /// What just landed out of sight or behind the page, for its place to
    /// glow once (Landings.swift).
    let landings = Landings()
    var holdTicket = 0
    /// ⌘S folding the column away on glass: the column keeps the glass it
    /// sat on until it has gone (see Browser.columnGlass, idea 1317).
    @Published var leavingOnGlass = false
    var leaveTicket = 0
    /// ⌘S taking the column to icons only or back (Preferences.shrinks):
    /// its width glides, and the other spaces' rows kept out of sight for a
    /// swipe (SideBar.others) are left out meanwhile (idea 927).
    @Published var columnTurning = false
    var turnTicket = 0
    var foldTicket = 0
    /// The column kept in its place while it fades out or in (see
    /// Browser.moveColumn and Motion.fadesColumn).
    @Published var fadeHeld = false
    /// It fades beside the page, as ⌘S puts it away or brings it back,
    /// rather than over it as a card (Browser.columnFloats).
    @Published var fadesDocked = false
    /// Folded already, the page having the room, and standing there whole
    /// until WebKit has drawn the page under it: it fades then.
    @Published var fadeWaits = false
    /// The other way: out already, for everything that asks, and still clear
    /// for the turn it is put in its place in, before it fades in.
    @Published var fadeComes = false
    var fadeTicket = 0
    /// The window's buttons are laid out for the start of the row above the
    /// page now, not for the column (see LightsRide, which turns it half way
    /// from the one to the other).
    var lightsAtRow = false

    /// The address field, raised over a page by ⌘L. A blank tab shows it
    /// without being asked — there is nothing else for that tab to show.
    @Published var editing = false {
        didSet {
            if !editing { fieldPutAway() }
            // Where to go next is asked of your tab, not of an agent's page
            // watched over it: the page watched is left (AgentLab).
            if editing, watchingAgent { AgentLab.shared.leave(in: self) }
        }
    }

    /// What goes with the field when it is put away.
    private func fieldPutAway() {
        // The field put away takes its chip with it.
        if siteChip != nil { siteChip = nil }
        if launching { launching = false }
        // The field put away is no longer the address line's: left set,
        // the next ⌘T or ⌘K came up in the line instead of over the
        // page, and with the line turned off, nowhere at all (#1374).
        if inlineEdit { inlineEdit = false }
        // ⌘K is that field: whatever puts the field away ends the
        // switcher too. A link from another app, a bookmark, Paste and
        // Go or a page opening a tab took the field and left this set
        // behind it: ⌃Tab's switcher stayed refused with nothing on
        // screen, and the next field raised still offered only open tabs.
        if summoning { summoning = false }
        editingPeek = false
    }

    /// The field put away as another tab comes to the front. Setting
    /// `editing` tells the whole window even when it was off already, as it
    /// is for nearly every tab picked. What goes with the field goes all the
    /// same: a blank tab shows it, with a site in it perhaps, without
    /// `editing` ever being set.
    private func putFieldAway() {
        if editing { editing = false } else { fieldPutAway() }
    }

    /// The field was raised by ⌘L over a peek: it shows the peek's address,
    /// and Return takes the peek there, not the tab underneath (idea 691).
    private(set) var editingPeek = false
    /// True while the field is up over a page for a tab that doesn't exist
    /// yet (Settings › General › New tab in a floating field): Return opens
    /// what was typed in a new tab, and putting the field away leaves the
    /// page you were on as it was.
    @Published private(set) var launching = false {
        didSet { if !launching { launchGroup = nil } }
    }
    /// The group the floating field was raised for, by New Tab in Group
    /// (newTab(inGroup:)): the tab Return makes goes to its end. Gone with
    /// the field.
    private var launchGroup: UUID?
    /// The page links were last opened behind from, and the last of them:
    /// the next one from that page goes after it (see placeForLink).
    private struct LinkRun {
        let opener: Tab.ID
        let last: Tab.ID
        /// Every tab of the run, for going between them and the page
        /// without ending it (see frontLinksBeside).
        var opened: Set<Tab.ID> = []
    }
    private var linkRun: LinkRun?
    /// The run as it was when a page's script opened a tab in front, for the
    /// ⌘-click that tab turns out to be (see openClicked).
    private var runBeforeScript: (tab: Tab.ID, run: LinkRun)?
    /// The site the list offers to search, for what has been typed so far
    /// (Settings › General › Search a site from the address field).
    private(set) var siteOffer: SearchSite? {
        get { typing.siteOffer }
        set { if typing.siteOffer != newValue { typing.siteOffer = newValue } }
    }
    /// The site Tab put in the field: what is typed next searches it.
    @Published var siteChip: SearchSite? {
        didSet {
            guard siteChip != oldValue else { return }
            // What one place suggested, or was searched for, is no answer
            // for another.
            suggester.stop()
            engineWords = ("", [])
            pastSearches = nil
            guess()
        }
    }
    /// What is in the field. Every change re-reads the history, because the
    /// list under the field and the grey ending inside it are both just
    /// answers to this string.
    ///
    /// It and what answers it live apart, in `typing`, watched by the field
    /// and its list alone: published here, every key typed drew the whole
    /// window again — every row, every pin — and the menu bar with it.
    var typed: String {
        get { typing.typed }
        set { typing.typed = newValue; guess(); warmBlank() }
    }
    let typing = FieldState()

    /// The space on screen's: its profile's (see Profiles.swift), or its own
    /// when it is signed out of the others (see Spaces.history).
    var history: History { Spaces.history(for: spaceID) }

    /// Where a tab's visits go: the history of the space whose store it
    /// uses, wherever the tab is now, a parked space's or a pin's included.
    func history(of tab: Tab) -> History {
        Spaces.owner(of: tab.store).map(Spaces.history(for:)) ?? Profiles.history(profileID)
    }
    /// What the field is offering, best first.
    private(set) var offers: [Suggestion] {
        get { typing.offers }
        set { if typing.offers != newValue { typing.offers = newValue } }
    }
    /// The rest of the best match, drawn grey after the caret. Tab takes it.
    private(set) var ending: String? {
        get { typing.ending }
        set { if typing.ending != newValue { typing.ending = newValue } }
    }
    /// The address of the row the ending comes from, which is where Return
    /// goes while there is one (History.finish). Nothing draws it.
    private var endingPlace: URL?
    /// Which row the arrow keys have walked to, if any.
    var picked: Int? {
        get { typing.picked }
        set {
            // Walked to, or let go of: the field shows the row again.
            if typing.pickedByTyping { typing.pickedByTyping = false }
            if typing.picked != newValue { typing.picked = newValue }
        }
    }
    /// Bumped when what was typed isn't an address and can't be searched for.
    @Published private(set) var refusals = 0
    /// Bumped whenever the cursor should go back into the field.
    @Published private(set) var focusRequest = 0 {
        didSet { focusAsked = CACurrentMediaTime() }
    }
    /// When the field was last asked for the keys and hasn't taken them yet.
    private var focusAsked: CFTimeInterval?
    /// What was typed in that moment, for the field once it has the keys.
    private var heldKeys: [NSEvent] = []

    /// True while the field is a switcher rather than an address bar. ⌘K asks
    /// one question — which of the pages I already have open — and answering it
    /// with somewhere you went last week would be answering a different one.
    @Published private(set) var summoning = false {
        // The walk is down that list: with ⌘T pressed after it, letting go
        // of ⌘ took the first row of ⌘T's instead.
        didSet { if !summoning, cycling { cycling = false } }
    }
    /// True between the first ⌘K and letting go of ⌘.
    var cycling = false

    /// Asked for many times in each pass of the column (every row, the
    /// stage, the field): the last answer is kept until the row or the
    /// tab in front changes, rather than the row walked each time.
    var active: Tab? {
        if let activeHit, activeHit.id == activeID { return activeHit }
        let found = tabs.first { $0.id == activeID }
        activeHit = found
        return found
    }
    /// See active. Let go of whenever the row changes.
    private var activeHit: Tab?
    var fieldShowing: Bool { editing || active?.isBlank ?? true }
    /// The field is up over a page, and over the whole window (Settings ›
    /// The field in the middle of the window, idea 753): drawn by the
    /// window rather than by the page's pane.
    var fieldOnWindow: Bool {
        prefs.fieldOnWindow && editing && !editingInline && active.map { !$0.isBlank } ?? false
    }
    /// An empty tab's field where that one stands too (#919). An empty side
    /// of a pair keeps its own, so it is clear where typing opens a page.
    var blankFieldOnWindow: Bool {
        prefs.fieldOnWindow && active?.isBlank == true && activeSplit == nil && pageAhead == nil
    }
    /// The editing was started in the address line (AddressLine.swift), not
    /// by ⌘L: the field is that line's, and its suggestions hang under it.
    @Published var inlineEdit = false
    var editingInline: Bool { editing && inlineEdit }

    /// What Return in the field will do, which the field says with its
    /// placeholder and a mark before the words: ⌘T, ⌘L and ⌘K raise one field
    /// that looked the same for all three.
    enum FieldMode: Equatable {
        /// A blank tab's own field: there is no other page to keep.
        case blank
        /// ⌘T's floating field: a tab that doesn't exist yet.
        case newTab
        /// ⌘L over a page: that page goes somewhere else.
        case thisTab
        /// ⌘K: a page already open.
        case switcher
    }

    var fieldMode: FieldMode {
        if summoning { return .switcher }
        if launching { return .newTab }
        if editing, active?.isBlank == false { return .thisTab }
        return .blank
    }

    /// Typed plus whatever the field is quietly finishing for you.
    var completed: String {
        if let picked, offers.indices.contains(picked), !typing.pickedByTyping { return offers[picked].key }
        return typed + (ending ?? "")
    }

    // MARK: - looking for something on the page

    @Published var finding = false
    /// The side panel, beside the page (see SidePanel.swift): up or
    /// not, and what is in it.
    @Published var sidePanelShown = false
    @Published var sidePanel: SidePanelContent? {
        // Every way the panel comes and goes passes here: an extension that
        // listens is told its panel has opened or closed (ExtensionWatch).
        didSet {
            guard #available(macOS 15.4, *) else { return }
            ExtensionWatch.panel.changed(from: oldValue, to: sidePanel, scoped: Extensions.of(profileID).scoped) { id, url, tab in
                ExtensionShims.panelInfo(id, url: url, tab: tab, in: self)
            }
        }
    }
    /// What Find a setting held in each Settings tab, for the tab to have
    /// it again when it is gone back to (SettingsPanel.tabID). Not
    /// published: only the panel reads it, as it appears.
    var settingsQueries: [UUID: String] = [:]
    /// How far down each Settings tab was read, by section ("found" for
    /// Find a setting's results), for the tab to open there again when it
    /// is gone back to (#488). Not published, as settingsQueries.
    var settingsScrolls: [UUID: [String: CGFloat]] = [:]
    /// The Settings page it opens on next.
    var settingsPage: SettingsPanel.Page {
        get {
            SettingsPanel.Page.named( Store.settings.string(forKey: "settings.page") ?? "") ?? .general
        }
        set { Store.settings.set(newValue.rawValue, forKey: "settings.page") }
    }
    /// What is looked for and what the page answered, kept apart in
    /// `seeking` for the find bar alone to watch: published here, every
    /// letter typed into Find drew the whole window again, every row and pin.
    /// A new one each time Find is closed (resetFindState).
    private(set) var seeking = FindState()
    // The same words written back (the field does, as it appears) aren't
    // a Next: Return and the buttons ask for that themselves.
    var needle: String {
        get { seeking.needle }
        set {
            let old = seeking.needle
            seeking.needle = newValue
            if old != newValue { look(forward: true) }
        }
    }
    var matchCase: Bool {
        get { seeking.matchCase }
        set {
            let old = seeking.matchCase
            seeking.matchCase = newValue
            if old != newValue { look(forward: true) }
        }
    }
    var wholeWords: Bool {
        get { seeking.wholeWords }
        set {
            let old = seeking.wholeWords
            seeking.wholeWords = newValue
            if old != newValue { look(forward: true) }
        }
    }
    /// Set when the page doesn't hold what was asked for.
    private(set) var missed: Bool {
        get { seeking.missed }
        set { seeking.missed = newValue }
    }
    private(set) var findFocus: Int {
        get { seeking.focus }
        set { seeking.focus = newValue }
    }
    /// The count and which match is current, as the page last answered.
    private(set) var findResult: PageFind.Result? {
        get { seeking.result }
        set { seeking.result = newValue }
    }

    private let pageFind = PageFind()
    private struct FindSpec: Equatable {
        let tab: Tab.ID
        let query: String
        let matchCase: Bool
        let wholeWords: Bool
    }
    private var findSpec: FindSpec?
    /// Goes up whenever what is looked for, or the page it is looked for on,
    /// changes: an answer for an older one is dropped.
    private var findGeneration: UInt64 = 0
    /// One question to the page at a time. Letters typed while it answers
    /// wait here, and only the last of them is asked next: on a long page
    /// every letter would otherwise queue a whole search of its own.
    private var findAsking: UInt64?
    private var findAsked: UInt64 = 0
    /// A new search not yet asked, and Next / Previous presses not yet sent.
    private var findFresh = false
    private var findSteps = 0
    private weak var findWeb: WKWebView?

    /// A question to the page not answered yet, or one waiting to be asked.
    var findBusy: Bool { findAsking != nil || findFresh || findSteps != 0 }

    var findStatus: String? { seeking.status }

    /// ⌘F on the Settings tab: its Find a setting field takes the keys.
    @Published var settingsFind = 0

    func openFind() {
        if tabInFront?.page?.kind == .settings {
            settingsFind += 1
            return
        }
        guard tabInFront?.isWeb == true else { return }
        finding = true
        findFocus += 1
    }

    func closeFind() {
        guard finding || !needle.isEmpty || findResult != nil else { return }
        // The page's own selection back, and the match's highlight gone.
        resetFindState()
        // The keyboard back to the page, as in Safari. Left with the window,
        // the Mac's keyboard navigation handed it to the first button next.
        if let web = tabInFront?.built, let window = web.window,
           window.firstResponder === window || window.firstResponder is NSText {
            window.makeFirstResponder(web)
        }
    }

    func look(forward: Bool) {
        // The page being read: a peek, while it is over the tab's.
        guard let tab = tabInFront else {
            missed = false
            findResult = nil
            return
        }

        guard !needle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            missed = false
            findResult = nil
            guard findSpec != nil || findWeb != nil else { return }
            let web = findWeb ?? tab.built
            forgetFind()
            if let web { clearFind(on: web) }
            return
        }

        let web = tab.web
        let spec = FindSpec(tab: tab.id, query: needle, matchCase: matchCase, wholeWords: wholeWords)
        if findSpec != spec || findWeb !== web {
            findGeneration &+= 1
            findSpec = spec
            findWeb = web
            findFresh = true
            findSteps = 0
        } else {
            findSteps += forward ? 1 : -1
        }
        askFind()
    }

    /// Sends what is waiting to the page, unless a question is still out:
    /// its answer sends the next one.
    private func askFind() {
        guard findAsking == nil, let spec = findSpec, let web = findWeb,
              findFresh || findSteps != 0 else { return }
        findAsked &+= 1
        let asking = findAsked
        let generation = findGeneration
        let steps = findSteps
        findAsking = asking
        findFresh = false
        findSteps = 0
        Task { [weak self, weak web] in
            guard let self else { return }
            guard let web, self.tabInFront?.id == spec.tab, self.tabInFront?.built === web else {
                if self.findAsking == asking { self.findAsking = nil }
                return
            }
            let result = await self.pageFind.update(
                on: web,
                query: spec.query,
                matchCase: spec.matchCase,
                wholeWords: spec.wholeWords,
                steps: steps,
                generation: generation
            )
            // Something newer took over while the page was answering.
            guard self.findAsking == asking else { return }
            self.findAsking = nil
            if !result.stale, self.findGeneration == generation, self.findSpec == spec,
               self.tabInFront?.id == spec.tab, self.tabInFront?.built === web {
                self.findResult = result
                self.missed = result.available && !result.found
                    && (!result.nativeFallback || !spec.wholeWords || result.wholeWordsAvailable)
            }
            self.askFind()
        }
    }

    /// Nothing asked or waiting any more; whatever answer is out is dropped.
    private func forgetFind() {
        findGeneration &+= 1
        findSpec = nil
        findWeb = nil
        findAsking = nil
        findFresh = false
        findSteps = 0
    }

    private func clearFind(on web: WKWebView) {
        let generation = findGeneration
        Task { [pageFind] in _ = await pageFind.clear(on: web, generation: generation) }
    }

    private func resetFindState() {
        let web = findWeb
        forgetFind()
        // The bar keeps the words it has while it fades (PaneStage).
        seeking = FindState(focus: seeking.focus)
        finding = false
        if let web { clearFind(on: web) }
    }

    /// A tab or document changed under an open find bar. Keep what was typed,
    /// but retire every result and callback tied to the page that just left.
    private func invalidateFindPage(retryOnActiveTab: Bool) {
        let web = findWeb
        forgetFind()
        findResult = nil
        missed = false
        if let web { clearFind(on: web) }
        guard retryOnActiveTab, finding,
              !needle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let tab = tabInFront, !tab.loading, tab.isWeb else { return }
        look(forward: true)
    }

    /// Another page came in front, a peek over it or away from it: an open
    /// find bar goes with it, and what was found is the page's just left. A
    /// peek kept is the same page as before, with its count and its match.
    /// `another`: over a peek it is another bar than over the tab's page, and
    /// takes the keys if this one has them.
    func followFind(another: Bool = false) {
        if another, finding { seeking.takesKeys = seeking.hasKeys }
        guard finding || findSpec != nil, findSpec?.tab != tabInFront?.id else { return }
        invalidateFindPage(retryOnActiveTab: true)
    }

    /// ⌘⇧M. Whatever is making noise in this tab stops making noise.
    func pauseMedia(_ tab: Tab? = nil) {
        guard let tab = tab ?? active else { return }
        // An empty handler, not nil: see Tab.discard (#1031).
        tab.web.pauseAllMediaPlayback {}
        Store.interacted(with: tab.web)
        say("Paused", of: tab)
    }

    // MARK: - taking things off pages

    let curtain = Shared.curtain
    let loot = Shared.loot
    let floater = Shared.floater
    /// True while the pointer is picking things to hide.
    @Published private(set) var veiling = false
    /// The tab doing the picking, which is not always the one in front.
    private weak var picking: Tab?
    /// True while Capture…'s layer is over a page (see Snap.swift).
    @Published var snapping = false
    /// The tab it is over.
    weak var snapTab: Tab?
    /// The site whose Boost is up, while it is (see BoostPanel.swift).
    @Published var boosting: String? {
        didSet {
            // One overlay at a time (see `sole`).
            if boosting != nil, oldValue == nil, !sole(.boost) { boosting = nil }
            if boosting == nil { stopPeeking() }
        }
    }
    /// The page of Boost in front: the panel itself, or one of the pages
    /// it opens (advanced colour, Zap, Code, Share).
    @Published var boostSection: BoostPanel.Section = .main

    /// Whether Boost is up at its list of what is hidden here: ⇧⌘U, and
    /// the bench's name for it from when the list was a panel of its own.
    var reviewing: Bool {
        get { boosting != nil && boostSection == .zap }
        set { if newValue { openBoost(.zap) } else if boosting != nil { boosting = nil } }
    }

    /// Where Boost was dragged to in this window, kept while it is open;
    /// nil, a top corner (see BoostPlace).
    var boostSpot: BoostPlace.Spot?

    /// A colour being dragged in Boost (BoostPad, BoostFiner): only they
    /// read it, so a move draws them and nothing else.
    let boostDraft = BoostDraft()

    /// Pages a dragged colour is on its way to, and the move waiting for
    /// each (see `preview`).
    private var previewing: Set<ObjectIdentifier> = []
    private var previewNext: [ObjectIdentifier: [String: Any]] = [:]

    var hereHost: String? { curtain.host(of: active?.address) }
    var hereVeils: [Veil] { curtain.veils(on: hereHost) }

    /// Boost for the site in front, at `section`. Not in a private tab,
    /// which keeps nothing: a Boost made elsewhere is still worn there, as
    /// hidden elements are, but none is made or changed from one.
    func openBoost(_ section: BoostPanel.Section? = nil) {
        guard let tab = active, tab.isWeb else { return }
        guard !tab.shy else { return announce("Not in a private tab") }
        guard let host = BoostDoor.host(for: tab) else { return }
        if veiling { stopHiding() }
        boostSection = section ?? .main
        boosting = host
        FirstWeek.shared.used(.boost)
    }

    /// View › Boost › Boost This Site…, ⌥⌘B: up, or put away.
    func toggleBoost(_ section: BoostPanel.Section? = nil) {
        guard boosting == nil else { boosting = nil; return }
        openBoost(section)
    }

    /// A Boost file opened, waiting for a yes (BoostReceiveCard).
    @Published var receiving: BoostFile?

    /// A Boost file from the Finder or Boost's menu: asked about first.
    func receiveBoost(from url: URL) {
        guard let file = BoostFile.read(at: url) else { return announce("Couldn't open this boost") }
        boosting = nil
        receiving = file
    }

    /// Yes: the Boost is the site's, what it hides is hidden there, and the
    /// site opens in a new tab to show it.
    func addReceived() {
        guard let file = receiving else { return }
        receiving = nil
        wear(file)
        if let url = URL(string: "https://\(file.site)/") { _ = open(url, foreground: true) }
        announce("Boost added")
    }

    /// A Boost made elsewhere put on its site. How it looks first: one that
    /// is off keeps what it hides from being hidden.
    func wear(_ file: BoostFile, note: String? = nil) {
        SiteStyles.shared.set(file.boost, on: file.site)
        for hidden in file.hidden {
            curtain.hide(Veil(selector: hidden.selector, label: hidden.label, note: note, date: Date()), on: file.site)
        }
        reveil(file.site)
    }

    /// ⇧⌘U: Boost at what is hidden here; put away from there.
    func toggleHidden() {
        if reviewing { boosting = nil } else { openBoost(.zap) }
    }

    /// A site's Boost as it now stands, into the next page and the page up
    /// now of every tab on that site; `host` nil, every tab.
    private func restyle(_ host: String?) {
        for tab in dressed {
            let here = SiteStyles.host(of: tab.pageAddress)
            guard host == nil || here == host else { continue }
            tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
            guard let web = tab.built else { continue }
            web.callInSearch(SiteStyles.live, arguments: ["css": SiteStyles.shared.css(on: here) ?? ""])
            web.callInSearch(BoostColours.live, arguments: ["config": BoostColours.config(SiteStyles.shared.tint(on: here))])
            // Dark by the Boost, or back to what Darken This Site says.
            redusk(tab, on: here)
            // What is hidden, back or gone again with the switch.
            tab.applyVeils(curtain.css(on: here) + tab.passingCSS)
        }
        // The website in the side panel wears the site's Boost too (#1649).
        SidePanelPages.shared.restyleSite(host, in: self)
    }

    /// A colour being dragged on Boost's pad, on the site's open pages. One
    /// call in flight per page at a time: a move made while one is on its
    /// way waits, and only the last such move is sent after it, so a page
    /// that is slow to restyle is never sent a queue of colours.
    private func preview(_ tint: Tint?, on host: String) {
        for tab in tabs + parkedTabs + allPeekPages where SiteStyles.host(of: tab.pageAddress) == host {
            guard let web = tab.built else { continue }
            let config = BoostColours.config(tint)
            if previewing.contains(ObjectIdentifier(web)) {
                previewNext[ObjectIdentifier(web)] = config
                continue
            }
            send(config, to: web)
        }
        // The website in the side panel, on the same site, as well (#1649).
        if let web = SidePanelPages.shared.site(in: self), SiteStyles.host(of: web.url) == host {
            let config = BoostColours.config(tint)
            if previewing.contains(ObjectIdentifier(web)) { previewNext[ObjectIdentifier(web)] = config } else { send(config, to: web) }
        }
    }

    private func send(_ config: [String: Any], to web: WKWebView) {
        let id = ObjectIdentifier(web)
        previewing.insert(id)
        web.callInSearch(BoostColours.live, arguments: ["config": config]) { [weak self, weak web] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.previewing.remove(id)
                if let web, let next = self.previewNext.removeValue(forKey: id) { self.send(next, to: web) }
            }
        }
    }

    /// ⌘⇧H. Point at anything on the page and it goes, for good, on this site.
    func toggleHiding() {
        if veiling { return stopHiding() }
        AgentNotes.shared.done()
        guard let tab = active, tab.isWeb else { return }
        if snapping { stopSnapping() }
        // One overlay at a time (see `sole`).
        guard sole(.picker) else { return }
        veiling = true
        picking = tab
        tab.startPicking(shaping: prefs.hidingShapes)
        // The keyboard to the page, for ↑ and ↓ (see Veiling.picker): left
        // in the address field or the column, they would never reach it.
        if let web = tab.built, let window = web.window, window.firstResponder !== web {
            window.makeFirstResponder(web)
        }
    }

    /// Notes for an agent, on the page in front; again, and you are done.
    func toggleNotes() {
        guard let tab = active, AgentNotes.can(tab) else { return }
        AgentNotes.shared.toggle(tab)
    }

    /// The page as it was before an agent changed it, or away again.
    func toggleBefore() {
        guard let tab = active else { return }
        BeforeAfter.shared.toggle(tab)
    }

    /// The pointer is about to be the notes' (AgentNotes.start).
    func pointsAtNotes() {
        sole(.picker)
        if veiling { stopHiding() }
        if snapping { stopSnapping() }
    }

    private func stopHiding() {
        veiling = false
        picking?.stopPicking()
        picking = nil
    }

    /// Said when the page keeps what you picked on screen whatever its
    /// stylesheet says. ↑ is usually the way past it: the thing around it.
    static let keptOnScreen = "The page keeps that on screen — try ↑ for what's around it"

    /// ⌘Z, while pointing: the last thing you took off comes back.
    func undoHiding() {
        if let tab = active, tab.shy {
            guard tab.passingVeils.popLast() != nil else { return }
            tab.applyVeils(curtain.css(on: hereHost) + tab.passingCSS)
            announce("It's back", about: "hiding")
            return
        }
        guard let host = hereHost, let back = curtain.undo(on: host) else { return }
        redress()
        announce("\(back.label) is back", about: "hiding")
    }

    /// The pointer resting on a row in the list brings that one thing back,
    /// outlined, and scrolls the page to it.
    func peek(_ veil: Veil) {
        guard let tab = active else { return }
        tab.peek(veil.target, keeping: curtain.css(on: hereHost, without: veil.selector))
    }

    func stopPeeking() {
        active?.unpeek(curtain.css(on: hereHost))
    }

    func restore(_ veil: Veil) {
        guard let host = hereHost else { return }
        curtain.restore(veil, on: host)
        redress()
    }

    func restoreAll() {
        guard let host = hereHost else { return }
        curtain.restoreAll(on: host)
        redress()
        announce("Everything is back", about: "hiding")
    }

    /// Both the page in front of you and the one that loads next time.
    private func redress() {
        guard let host = hereHost else { return }
        reveil(host)
    }

    /// A site's hidden things as they now stand, into every open page of
    /// it and the next page each loads: this window's tabs, other windows',
    /// a site's sized pop-up window, a small window's, a peek's. Only the
    /// page they were picked on took them, and the same site in a pop-up
    /// window kept showing them until it was reloaded (idea 1142). A private
    /// tab keeps what it took off for itself as well.
    private func reveil(_ host: String) {
        let css = curtain.css(on: host)
        func dress(_ tab: Tab) {
            guard curtain.host(of: tab.address) == host else { return }
            tab.arm(hiding: css)
            guard tab.built != nil else { return }
            tab.applyVeils(css + tab.passingCSS)
        }
        for browser in Browsers.all {
            for tab in browser.tabs + browser.parkedTabs + browser.allPeekPages { dress(tab) }
        }
        for little in LittleWindow.all { dress(little.tab) }
    }

    // MARK: - passwords

    /// A name and password a page has just sent, waiting to be offered a place
    /// in the keychain. Held only until you answer.
    @Published private(set) var offering: Offer? {
        didSet {
            // A made-up password still waiting for its answer comes next.
            guard offering == nil, oldValue != nil else { return }
            let made = madePasswords
            DispatchQueue.main.async { MainActor.assumeIsolated { made.askNext() } }
        }
    }
    /// The made-up passwords not answered about yet; a test's own.
    var madePasswords = MadePasswords.shared

    struct Offer: Equatable {
        let login: Login
        /// The same account is already kept, with a different password.
        let changed: Bool
        /// Set for a password made up here that goes to Apple Passwords:
        /// where it was sent from. Nil: Lun's own keychain.
        var apple: AppleSave?
        /// A password made up here (MadePasswords), held until this is
        /// answered; `unsure`: whether the site took it can't be told.
        var made: UUID?
        var unsure = false
    }

    struct AppleSave: Equatable {
        let origin: String
        let tab: Tab.ID
    }

    /// The accounts kept for the site whose sign-in box has the caret, and
    /// where that box is — a list hangs from it, and a click fills the form.
    /// Nothing is put into a page until you have pointed at it.
    @Published private(set) var suggesting: Suggesting? {
        didSet {
            // Rows joining the list while one is lit (Apple Passwords answers
            // after it is up): the light stays on the same row, not the same
            // place, which is now another account's.
            if let old = oldValue, let at = old.lit, var list = suggesting, list.tab == old.tab, list.lit == at,
               old.choices.indices.contains(at), list.choices != old.choices {
                list.lit = list.choices.firstIndex(of: old.choices[at])
                suggesting = list
            }
            // The offer to use Apple Passwords went without a click on it
            // or its ✕: counted, and after twice it isn't made again.
            guard let site = oldValue?.appleOffer, suggesting?.appleOffer != site else { return }
            if offerAnswered { offerAnswered = false } else { applePasswordsOffer.unanswered() }
        }
    }
    /// The offer's row or its ✕ was clicked: not counted as unanswered.
    private var offerAnswered = false
    /// Where "Use your Apple passwords?" was offered and answered
    /// (ApplePasswordsOffer). A test gives its own.
    var applePasswordsOffer = ApplePasswordsOffer(store: Store.settings)

    struct Suggesting: Equatable {
        let tab: Tab.ID
        var spot: CGRect
        /// Without secrets: one is read only for the account picked.
        let logins: [Kept]
        /// The Mac's passkeys for a page waiting for one under its field.
        var passkeys: [Passkeys.Offered] = []
        /// The page the list was made for: its site, and whether it came in
        /// the clear. A click fills only a page that still is that one.
        let host: String
        let clear: Bool
        /// Hung from a first step's name box: a pick puts in the name alone.
        var nameOnly = false
        /// Accounts from the Mac's Passwords app (ApplePasswords.swift),
        /// names only, and the page host they were asked for. Set when the
        /// helper answers, after the list is up.
        var apple: [AppleLogin] = []
        /// Under a box for a verification code: the accounts the Mac's
        /// Passwords app keeps a code for, without the codes.
        var codes: [AppleCode] = []
        var appleHost: String?
        /// Hung from a box for a new password: the one row that makes one up.
        var generation: NewPasswordBox?
        /// Apple Passwords is on but not paired: a row to connect.
        var appleConnect = false
        /// Apple Passwords is off and Search keeps nothing for this site: a
        /// quiet row at the bottom offers it, once (ApplePasswordsOffer). The
        /// site it is counted against.
        var appleOffer: String?
        /// When it came up. A page can put the caret in a sign-in box
        /// itself, an invisible one under the pointer included: a click that
        /// was already on its way is not a choice, so the list takes none for
        /// its first half second, as Chrome's does.
        var shown = Date()
        /// Hung from a box that is clearly a sign-in's, with the site's
        /// other hosts' accounts; false: this host's alone.
        var wide = true
        /// Hung from a box for your name, email, phone or address: your
        /// card in Contacts (MeCard), a row per address, email or number.
        var contacts: [MeCard.Offer] = []
        /// Hung from a payment card's box: the cards saved in Lun,
        /// without a number (Cards.swift).
        var cards: [SavedCard] = []
        /// The frame that box is in (nil: the page), the only one a pick fills.
        var frame: WKFrameInfo?
        /// For those: the page's number for the box, and the page they were
        /// offered on, which a pick has to find still up, origin and all.
        var box: Int?
        var page: URL?
        /// The row ↓ and ↑ have come to (`choices`, counted from 0), which
        /// Return takes as a click on it. None until an arrow is pressed:
        /// Return is the page's until then.
        var lit: Int?
        /// What is typed in the name box so far: only the accounts whose
        /// name starts with it are rows (`choices`), as in Safari.
        var typed = ""

        /// Typed on, or taken back. Other rows under the pointer: the half
        /// second starts again.
        mutating func narrow(to typed: String) {
            guard typed != self.typed else { return }
            let before = choices
            self.typed = typed
            if choices != before { shown = Date() }
        }
    }

    /// The list as it is drawn: none while what is typed leaves it no row,
    /// and back as a letter is taken away.
    var suggestionShown: Suggesting? {
        suggesting.flatMap { $0.choices.isEmpty ? nil : $0 }
    }
    /// Set once you have picked, so the list doesn't come straight back for
    /// the box you are still in. Cleared when the caret leaves the boxes.
    private var pickedInto: Tab.ID?
    /// The list is taken down a beat after the caret leaves, not the same
    /// instant: clicking a row can take the caret out of the page first, and
    /// a list that vanished on the way down would never be clicked.
    private var lowering: DispatchWorkItem?
    /// The page whose accounts were last looked up for the box the caret is
    /// in. The box reports where it is on every frame of a scroll so the
    /// list can follow it; the keychain is asked once per box, not per frame.
    private var looked: (tab: Tab.ID, host: String, clear: Bool, name: Bool, wide: Bool, code: Bool, fill: Tab.Fill?)?
    /// The frame `looked` was for, as CardGate names it ("page" for the
    /// page itself): a card box in a payment frame numbers its boxes from 1
    /// as the page does, and must not be taken for the page's.
    private var lookedFrame = "page"
    /// The sign-in box the caret is in, for a list that changes while it is
    /// there: the page's passkeys arrive when they arrive.
    private var field: (tab: Tab.ID, spot: CGRect, passwords: Bool, name: Bool, code: Bool)?
    /// Counts the boxes Apple Passwords was asked about: an answer for a box
    /// the caret has left since is dropped.
    private var appleAsk = 0

    func keepOffer() {
        guard let offer = offering else { return }
        offering = nil
        if let place = offer.apple {
            keepInApple(offer.login, place, updating: offer.changed, made: offer.made)
            return
        }
        let login = offer.login
        guard Vault.save(host: login.host, user: login.user, password: login.password, used: Date(), clear: login.clear) else {
            announce("The keychain refused it")
            // One nobody has seen is asked about again rather than lost.
            if offer.made != nil { offering = offer }
            return
        }
        if let made = offer.made { madePasswords.answered(made, saved: true) }
        relist()
        announce(offer.changed ? "Password updated for \(login.host)" : "Password saved for \(login.host)")
    }

    func dropOffer() {
        if let made = offering?.made { madePasswords.answered(made) }
        offering = nil
    }

    /// Lun's own keychain, asked: unless it has that very password already.
    /// `made`: the password is one made up here, held until it is answered.
    private func offerOwn(_ login: Login, made: HeldPassword.Kept? = nil) {
        let known = Vault.kept(for: login.host)
        // Nothing to ask about one that is already known. Only that
        // account's secret is read, not every one kept for the site.
        if let same = known.first(where: { $0.user == login.user }), Vault.secret(of: same) == login.password {
            // Where it was last used is where it is offered from now on.
            Vault.touch(same, clear: login.clear)
            if let made { madePasswords.answered(made.id, saved: true) }
            return
        }
        let offer = Offer(login: login, changed: known.contains { $0.user == login.user },
                          made: made?.id, unsure: made?.taken == false)
        guard offering != offer else { return }
        offering = offer
    }

    /// A password made up here, taken by its page or not known to be: asked
    /// about for Apple Passwords, as a new account or as the new password of
    /// the one it keeps. Where that can't be done (not connected any more, no
    /// name to keep it under, several accounts it could be) Lun's own keychain
    /// is asked for instead. Another question up is answered first; this one
    /// comes back then (MadePasswords.askNext).
    func offerMade(_ held: HeldPassword) {
        guard offering == nil || offering?.made == held.kept.id else { return }
        var login = Login(host: held.kept.host, user: held.kept.user, password: held.kept.password, used: nil, clear: false)
        // A change of password seldom says whose: the account just filled in
        // here from Apple Passwords is the one, and the question names it.
        if login.user.isEmpty, let filled = held.tab?.appleFill, ApplePasswords.belongs([login.host], to: filled.host) { login.user = filled.user }
        let made = held.kept, apple = applePasswords, place = AppleSave(origin: made.origin, tab: held.tabID)
        guard apple.entitled, prefs.applePasswords, apple.state == .paired, !login.user.isEmpty else { return offerOwn(login, made: made) }
        Task { [weak self, login] in
            let found = await apple.place(for: login.user, origin: place.origin, tab: place.tab)
            guard let self else { return }
            // Closed, or another question came up while Apple's helper was
            // asked; or the page sent it again, or took it, which asks anew.
            guard !retired else { return madePasswords.askNext() }
            guard let now = madePasswords.held(made.id), now.step == .asking,
                  offering == nil || offering?.made == made.id else { return }
            // Its name learnt or its page's answer heard meanwhile.
            guard now.kept == made else { return offerMade(now) }
            guard let found else { return offerOwn(login, made: made) }
            offering = Offer(login: login, changed: found == .update, apple: place, made: made.id, unsure: !made.taken)
        }
    }

    /// The page sent it again: the question about the try before comes down.
    func withdrawMade(_ id: UUID) {
        if offering?.made == id { offering = nil }
    }

    /// "Copy" on the question about one: to try it at the site first.
    func copyMade() {
        guard let offer = offering, offer.made != nil else { return }
        Vault.prove("copy the password for \(offer.login.host)") { [weak self] ok in
            guard ok, let self else { return }
            self.copySecret(offer.login.password)
        }
    }

    private func keepInApple(_ login: Login, _ place: AppleSave, updating: Bool, made: UUID?) {
        let apple = applePasswords, held = madePasswords
        if let made { held.saving(made, true) }
        Task { [weak self] in
            var trouble = "Apple Passwords didn't take it"
            do {
                let result = try await apple.saveLogin(user: login.user, password: login.password, origin: place.origin,
                                                       tab: place.tab, updating: updating) { [weak self] in
                    self?.prefs.applePasswords == true
                }
                if result == .saved {
                    if let made { held.answered(made, saved: true, inApple: login.user) }
                    self?.announce(updating ? "Password updated in Apple Passwords" : "Password saved in Apple Passwords")
                    return
                }
                if result == .unconfirmed { trouble = "Apple Passwords didn't say whether it was saved" }
            } catch {}
            // Not lost: asked about for Lun's own keychain, in another window
            // if this one is gone, or once the question up now is answered.
            if let made { held.saving(made, false) }
            guard let self, !retired else { return held.askNext() }
            announce(trouble)
            if offering == nil { offerOwn(login, made: made.flatMap { held.held($0)?.kept }) }
        }
    }

    /// Whether a password may be made up for a box on this page: only where
    /// it could be saved afterwards.
    private func makesPasswords(for tab: Tab, host: String) -> Bool {
        guard applePasswords.entitled, prefs.applePasswords, applePasswords.state == .paired,
              prefs.fillsPasswords, prefs.savesPasswords, !tab.agent, !Vault.isNever(Self.bare(host)),
              ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) != nil
        else { return false }
        if #available(macOS 15.4, *), Extensions.of(profileID).passwordSavingTakenBy != nil { return false }
        return true
    }

    /// As Tab.sentSignIn names a site to the Vault.
    private static func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }

    /// "Use Strong Password" picked: made now, and put in the boxes it was
    /// offered for if the page and its boxes are still the same. Not kept
    /// anywhere: the page sending it, and moving on, brings up the question.
    func useStrongPassword() {
        lowering?.cancel()
        guard let list = suggesting, let box = list.generation, let page = list.page,
              let tab = tabs.first(where: { $0.id == list.tab }), Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        guard inFront(tab), let origin = Tab.origin(of: page), Tab.origin(of: tab.pageAddress) == origin,
              makesPasswords(for: tab, host: list.host) else { return }
        // The form came back: the password it had before goes in again, so
        // there is one to keep, whichever of the tries the site took.
        let held = madePasswords, before = held.again(for: box, in: tab, origin: origin)
        tab.fillMade([before].compactMap { $0 } + StrongPassword.candidates(for: box), box: box.id, onlyOn: page) { [weak self] made, user in
            MainActor.assumeIsolated {
                guard let made else {
                    self?.announce("This page wants a password of its own kind: type one")
                    return
                }
                tab.madePassword = MadePassword(origin: origin, password: made)
                held.hold(made, user: user, origin: origin, host: Self.bare(list.host), tab: tab, browser: self, box: box)
                tab.madeFilled()
                // Closed before this side heard: nothing else would ask.
                if tab.built == nil { held.left(tab) }
            }
        }
    }

    // MARK: - cards (Cards.swift)

    /// A card typed into a page and sent, waiting to be offered a place in
    /// the keychain: held in memory only until you answer, or two minutes.
    @Published private(set) var cardOffering: CardOffer?

    struct CardOffer: Equatable {
        let secret: CardSecret
        /// The site it was sent from (registrable domain).
        let site: String
        let at: Date
        var title: String { secret.brand.name + " " + CardNumber.masked(secret.last4) }
    }

    /// The card offer's Save.
    func keepCardOffer() {
        guard let offer = cardOffering else { return }
        cardOffering = nil
        guard CardKeeper.macHasPassword else { announce(CardKeeper.needsPassword); return }
        guard CardKeeper.shelf.keep(offer.secret, nickname: "", replacing: nil) != nil else {
            announce(CardKeeper.macHasPassword ? "The keychain refused it" : CardKeeper.needsPassword)
            return
        }
        cardsChanged &+= 1
        announce("\(offer.title) saved in Lun")
    }

    func dropCardOffer() { cardOffering = nil }

    /// Never offered again for this site.
    func neverCardOffer() {
        guard let offer = cardOffering else { return }
        CardKeeper.never.insert(offer.site)
        cardOffering = nil
        announce("Never for \(offer.site)")
    }

    /// Bumped when Settings' list of cards or addresses should read again.
    @Published var cardsChanged = 0

    /// A page sent a form with a card in it: offered a place in the
    /// keychain if it is a real number (Luhn and length), with an expiry,
    /// and not already kept. Never silently, never in a private tab (Tab
    /// says nothing there), never from a site told never.
    private func cardSent(from tab: Tab, site host: String, _ fields: [String: String]) {
        guard prefs.fillsCards, CardKeeper.usable, !tab.shy, !tab.agent,
              tab.address.flatMap(Browser.extensionHost(of:)) == nil,
              CardGate.secure(scheme: tab.pageAddress?.scheme, host: tab.pageAddress?.host()),
              !CardKeeper.isNever(host),
              let number = fields["number"].flatMap(CardNumber.clean), CardNumber.valid(number)
        else { return }
        let expiry = fields["cc-exp"].flatMap(CardExpiry.parse)
            ?? fields["cc-exp-month"].flatMap(Int.init).flatMap { month in
                fields["cc-exp-year"].flatMap(Int.init).flatMap { CardExpiry(month: month, year: $0) }
            }
        guard let expiry, !expiry.expired() else { return }
        let holder = fields["cc-name"]
            ?? [fields["cc-given-name"], fields["cc-family-name"]].compactMap { $0 }.joined(separator: " ")
        let secret = CardSecret(number: number, holder: String(holder.prefix(80)), expiry: expiry)
        guard !CardKeeper.known(secret) else { return }
        let offer = CardOffer(secret: secret, site: Vault.registrable(host), at: Date())
        cardOffering = offer
        // Not left in memory for ever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            guard let self, self.cardOffering == offer else { return }
            self.cardOffering = nil
        }
    }

    /// Never for this site. Some sites you sign into on purpose with nothing
    /// you want remembered.
    func neverOffer() {
        guard let offer = offering else { return }
        Vault.never(offer.login.host)
        offering = nil
        announce("Never for \(offer.login.host)")
    }

    /// A tab sign-in offers may hang from and fill: one of this window's,
    /// or an agent's live page you have taken over (AgentRules.offersLogins),
    /// whose agent is refused everything on it meanwhile.
    private func fillable(_ id: Tab.ID) -> Tab? {
        if let tab = tabs.first(where: { $0.id == id }) { return tab }
        return agentPages.first {
            $0.id == id && AgentRules.offersLogins(agent: true, asYou: $0.asYou, heldByYou: AgentWatch.shared.held(id))
        }
    }

    /// In front of you: the tab you are on, or a page you took over, on
    /// this window's stage.
    private func inFront(_ tab: Tab) -> Bool {
        guard tab.agent else { return tab.id == activeID }
        return watchingAgent && AgentLab.shared.hosted === tab && fillable(tab.id) === tab
    }

    /// Whether the list hanging from `id`'s page is the keys': the tab you
    /// are on, by its id alone as before, or a page you took over in front.
    private func listInFront(_ id: Tab.ID) -> Bool {
        id == activeID || agentPages.contains { $0.id == id && inFront($0) }
    }

    /// The caret in a sign-in box: the accounts kept for this site, and the
    /// Mac's passkeys for a page waiting for one, hang from the box, and go
    /// when the caret does. Nothing is filled on its own — the way Safari
    /// does it, and what a person expects.
    private func hang(from tab: Tab, _ spot: CGRect?, passwords: Bool, name: Bool = false, wide: Bool = true, code: Bool = false,
                      fill: Tab.Fill? = nil) {
        guard let spot else {
            if field?.tab == tab.id { field = nil; appleAsk += 1 }
            if looked?.tab == tab.id { looked = nil }
            if pickedInto == tab.id { pickedInto = nil }
            guard suggesting?.tab == tab.id else { return }
            lowering?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self, suggesting?.tab == tab.id else { return }
                suggesting = nil
            }
            lowering = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
            return
        }
        lowering?.cancel()
        field = (tab.id, spot, passwords, name, code)
        // The current password just picked: the new one's box is another
        // question, not the same list coming back.
        if case .generate = fill, pickedInto == tab.id { pickedInto = nil }
        guard inFront(tab), pickedInto != tab.id,
              let host = curtain.host(of: tab.pageAddress)
        else { return }
        // A page that came over plain http can have been written by
        // anyone on the way here — a café's network, a hotel's. It is
        // offered only what was kept from plain http too, never an
        // account kept from the https site of the same name.
        let inTheClear = tab.pageAddress?.scheme?.lowercased() == "http"
        // The same box, moved by a scroll: the list up follows it, keeping
        // its accounts and the moment it came up (a click is refused for
        // its first half second, which every frame used to start again);
        // a box with no accounts stays without, and the keychain isn't
        // asked again until the caret leaves.
        let frameKey = Self.gateFrame(tab.fieldFrame)?.origin ?? "page"
        if let looked, looked.tab == tab.id, looked.host == host, looked.clear == inTheClear, looked.name == name,
           looked.wide == wide, looked.code == code, looked.fill == fill, lookedFrame == frameKey {
            // A keystroke in it: the same accounts, narrowed.
            if var up = suggesting, up.tab == tab.id, up.spot != spot || up.typed != tab.fieldTyped {
                up.spot = spot
                up.narrow(to: tab.fieldTyped)
                suggesting = up
            }
            return
        }
        looked = (tab.id, host, inTheClear, name, wide, code, fill)
        lookedFrame = frameKey
        if case .generate(let box) = fill {
            appleAsk += 1
            guard makesPasswords(for: tab, host: host), !StrongPassword.candidates(for: box).isEmpty,
                  Suggesting.raised(own: false, invites: true, manager: passwordManagerOn(tab)) else {
                suggesting = nil
                return
            }
            suggesting = Suggesting(tab: tab.id, spot: spot, logins: [], host: host, clear: false,
                                    generation: box, page: tab.pageAddress)
            return
        }
        if code {
            hangCodes(from: tab, spot, host: host, wide: wide)
            return
        }
        // Passwords only for a box that goes with one: a box for passkeys
        // alone has no password to put anywhere. A box that only might be a
        // sign-in's gets this host's own accounts, never the rest of the
        // site's: console.cloud.google.com's project name is not Gmail's.
        var kept = prefs.fillsPasswords && passwords
            ? Vault.kept(matching: host, wide: wide).filter { !inTheClear || $0.clear } : []
        // The account whose name the step before was sent with comes first:
        // the password page of a sign-in that asks for the name first.
        if let given = tab.givenName(),
           let at = kept.firstIndex(where: { $0.user.caseInsensitiveCompare(given) == .orderedSame }) {
            kept.insert(kept.remove(at: at), at: 0)
        }
        // All of them: a long list scrolls (#1215), and a cap left the
        // sixth account out of reach (#1525).
        let known = kept
        // A page waiting for a passkey has it under its sign-in's boxes, not
        // under a box for your address.
        let passkeys = fill == nil ? Passkeys.shared.offered(in: tab.built) : []
        // The Mac's Passwords app, when turned on: an https page of an
        // ordinary tab only, asked about by its own host. Paired, its names
        // join the list when the helper answers; not yet, a row offers to
        // connect. Not in a copy of Lun the helper never runs for.
        let appleHost = applePasswords.entitled && prefs.applePasswords && prefs.fillsPasswords && passwords
            ? ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) : nil
        let apple = applePasswords
        let connect = appleHost != nil && apple.state == .idle && applePairing?.tab != tab.id
        // Off, and nothing of Search's own for this site: the offer, once.
        // The row already up under this box stays up while it is there.
        let offer: String? = {
            if let up = suggesting, up.tab == tab.id, let site = up.appleOffer, site == Vault.registrable(host) { return site }
            return applePasswordsOffer.site(
                for: .init(page: tab.pageAddress, privateTab: tab.shy, frameHost: tab.fieldFrameHost,
                           passwords: passwords, kept: known.count),
                .init(appleOn: prefs.applePasswords, fills: prefs.fillsPasswords,
                      helper: apple.entitled && (ApplePasswordsOffer.benchHelper ?? ApplePasswordsOffer.helperHere),
                      testRun: Store.testing, benchAsks: ApplePasswordsOffer.benchAsks))
        }()
        appleAsk += 1
        // Asked only for the tab in front of you, in the window you are in.
        if let appleHost, apple.state == .paired, tab.built?.window?.isKeyWindow == true {
            lookUpApple(appleHost, in: tab, host: host, name: name, wide: wide)
        }
        // A box for a detail of yours: your card in Contacts, if turned on
        // and allowed.
        let box: Int? = switch fill {
        case .contact(_, let box), .card(_, let box): box
        case .generate, nil: nil
        }
        let contacts: [MeCard.Offer] = {
            guard case .contact(let kind, _) = fill else { return [] }
            // Logins only in an agent's page you took over, not your details.
            guard !tab.agent else { return [] }
            let mine = prefs.fillsContacts && MeCard.allowed ? MeCard.shared.offers(for: kind) : []
            // Addresses saved in Lun, never in a private tab.
            let saved = prefs.fillsCards && !tab.shy ? SavedAddress.offers(CardKeeper.shelf.addresses(), for: kind) : []
            return Array((mine + saved).prefix(6))
        }()
        // A card's box: the cards saved in Lun, where CardGate allows
        // (never a private tab, an agent's, plain http, or a frame of
        // another site that is no known payment service's).
        let frame = tab.fieldFrame
        let cards: [SavedCard] = {
            guard case .card = fill, prefs.fillsCards, CardKeeper.usable,
                  CardGate.offers(page: tab.pageAddress, privateTab: tab.shy, agent: tab.agent,
                                  frame: Self.gateFrame(frame), extra: Store.testing ? CardGate.testPaymentOrigins : [],
                                  site: Vault.registrable)
            else { return [] }
            return CardKeeper.shelf.cards().filter { !$0.expiry.expired() }
        }()
        // Nothing of your own for this box, only a row that asks: not over
        // a password manager extension's own menu (Suggesting.raised).
        guard Suggesting.raised(own: !known.isEmpty || !passkeys.isEmpty || !contacts.isEmpty || !cards.isEmpty,
                                invites: connect || offer != nil, manager: passwordManagerOn(tab)) else {
            suggesting = nil
            return
        }
        // What is under the pointer changed: the half second starts again.
        if let up = suggesting, up.tab == tab.id, up.logins == known, up.passkeys == passkeys, up.nameOnly == name,
           up.appleConnect == connect, up.apple.isEmpty, up.wide == wide, up.appleOffer == offer,
           up.contacts == contacts, up.box == box, up.cards == cards, up.frame == frame,
           up.page == (contacts.isEmpty && cards.isEmpty ? nil : tab.pageAddress) {
            var moved = up
            moved.spot = spot
            moved.narrow(to: tab.fieldTyped)
            suggesting = moved
            return
        }
        suggesting = Suggesting(tab: tab.id, spot: spot, logins: known, passkeys: passkeys, host: host, clear: inTheClear,
                                nameOnly: name, appleHost: appleHost, appleConnect: connect, appleOffer: offer, wide: wide,
                                contacts: contacts, cards: cards, frame: cards.isEmpty ? nil : frame, box: box,
                                page: contacts.isEmpty && cards.isEmpty ? nil : tab.pageAddress, typed: tab.fieldTyped)
        if let offer { applePasswordsOffer.shown(on: offer) }
    }

    /// The caret in a box for a verification code: the accounts the Mac's
    /// Passwords app keeps a code for hang from it, when it is turned on.
    /// Nothing of Search's own goes in such a box, and the offer to turn it
    /// on stays with sign-in boxes. `wide`: the box says it takes a code, so
    /// the site's other hosts' codes may come, and not paired yet a row offers
    /// to connect. Otherwise it is a guess: this host's codes alone, and no
    /// row of its own for a box that may be something else.
    private func hangCodes(from tab: Tab, _ spot: CGRect, host: String, wide: Bool) {
        appleAsk += 1
        guard applePasswords.entitled, prefs.applePasswords, prefs.fillsPasswords,
              let appleHost = ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy)
        else {
            suggesting = nil
            return
        }
        let apple = applePasswords
        // Asked only for the tab in front of you, in the window you are in.
        // A test run has no such window, and no real helper to ask.
        if apple.state == .paired, tab.built?.window?.isKeyWindow == true || Store.testing {
            lookUpCodes(appleHost, in: tab, host: host, wide: wide)
        }
        // The row to connect is all this list would hold: not over a
        // password manager extension's own menu.
        guard wide, apple.state == .idle, applePairing?.tab != tab.id,
              Suggesting.raised(own: false, invites: true, manager: passwordManagerOn(tab))
        else {
            suggesting = nil
            return
        }
        suggesting = Suggesting(tab: tab.id, spot: spot, logins: [], host: host, clear: false,
                                appleHost: appleHost, appleConnect: true)
    }

    /// Asks Apple's helper whose codes it keeps for the page, and hangs them
    /// from the box if the caret is still in it, on the same page.
    private func lookUpCodes(_ appleHost: String, in tab: Tab, host: String, wide: Bool) {
        let ask = appleAsk
        Task { [weak self] in
            guard let keeper = self?.applePasswords else { return }
            let found = await keeper.codes(for: appleHost, tab: tab.id) { [weak self] in
                self?.appleAsk == ask
            }
            guard let self, ask == appleAsk, let field, field.tab == tab.id, field.code, inFront(tab),
                  ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) == appleHost
            else { return }
            let codes = found.filter { ApplePasswords.belongs([$0.domain], to: appleHost, wide: wide) }
            guard !codes.isEmpty else { return }
            suggesting = Suggesting(tab: tab.id, spot: field.spot, logins: [], host: host, clear: false,
                                    codes: codes, appleHost: appleHost, wide: wide)
        }
    }

    /// Asks Apple's helper for the names it keeps for the page, and adds
    /// them under the box if the caret is still in it, on the same page.
    private func lookUpApple(_ appleHost: String, in tab: Tab, host: String, name: Bool, wide: Bool) {
        let ask = appleAsk
        Task { [weak self] in
            // A page that moves the caret from box to box queues no backlog:
            // a question the caret has already left is never sent.
            guard let keeper = self?.applePasswords else { return }
            let found = await keeper.logins(for: appleHost, tab: tab.id) { [weak self] in
                self?.appleAsk == ask
            }
            guard let self, ask == appleAsk, let field, field.tab == tab.id, inFront(tab),
                  ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) == appleHost
            else { return }
            let mine = suggesting?.tab == tab.id ? suggesting?.logins ?? [] : []
            let apple = ApplePasswords.offered(found, to: appleHost, wide: wide, besides: mine)
            if mine.isEmpty { ApplePasswords.noteNoneOffered(found, offered: apple.count, wide: wide) }
            guard !apple.isEmpty else { return }
            if var up = suggesting, up.tab == tab.id {
                up.apple = apple
                up.appleHost = appleHost
                up.appleConnect = false
                // New rows under the pointer: the half second starts again.
                up.shown = Date()
                suggesting = up
            } else {
                suggesting = Suggesting(tab: tab.id, spot: field.spot, logins: [], host: host, clear: false,
                                        nameOnly: name, apple: apple, appleHost: appleHost, typed: tab.fieldTyped)
            }
        }
    }

    /// One of the rows from your card in Contacts: its details into the
    /// boxes of the form, if the page is still the one it was offered on.
    /// `alone` (shift held as it was clicked): into the box with the caret
    /// only.
    func choose(_ contact: MeCard.Offer, alone: Bool = false) {
        lowering?.cancel()
        guard let list = suggesting, let tab = tabs.first(where: { $0.id == list.tab }) else { return }
        guard Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        guard let page = list.page, let origin = Tab.origin(of: page), Tab.origin(of: tab.pageAddress) == origin else { return }
        pickedInto = tab.id
        tab.fillContact(contact.fields, alone: alone, box: list.box, onlyOn: page, flash: !Motion.reduced) { [weak self] worked in
            if !worked { self?.announce("Couldn't find the form's boxes anymore") }
        }
    }

    /// A frame as CardGate weighs it; nil for the page itself.
    static func gateFrame(_ frame: WKFrameInfo?) -> CardGate.Frame? {
        guard let frame, !frame.isMainFrame else { return nil }
        let origin = frame.securityOrigin
        return CardGate.Frame(scheme: origin.protocol, host: origin.host, port: origin.port)
    }

    /// One of the cards saved in Lun, picked under a card box: the Mac's
    /// owner is asked (Touch ID or the Mac's password; a yes holds a minute
    /// for the site), the card read from the keychain, and only the details
    /// the box's form has boxes for go into the frame the list hung from,
    /// if it is still on the origin it was offered on. Never the security
    /// code. The number is let go of as soon as it is handed over.
    func choose(_ card: SavedCard) {
        lowering?.cancel()
        guard let list = suggesting, let tab = tabs.first(where: { $0.id == list.tab }) else { return }
        guard Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        let frame = list.frame
        guard prefs.fillsCards, let page = list.page, let pageOrigin = Tab.origin(of: page),
              Tab.origin(of: tab.pageAddress) == pageOrigin, let host = page.host()?.lowercased(),
              CardGate.offers(page: page, privateTab: tab.shy, agent: tab.agent, frame: Self.gateFrame(frame),
                              extra: Store.testing ? CardGate.testPaymentOrigins : [], site: Vault.registrable)
        else { return }
        let origin = Self.gateFrame(frame)?.origin ?? pageOrigin
        pickedInto = tab.id
        CardProof.ask(Vault.registrable(host), reason: "fill your \(card.title)") { [weak self] context in
            guard let self, let context else { return }
            // Touch ID can take a while: still the same page, in front.
            guard tabs.contains(where: { $0 === tab }), tab.id == activeID, Tab.origin(of: tab.pageAddress) == pageOrigin else { return }
            tab.cardKinds(box: list.box, frame: frame, origin: origin) { [weak self] kinds in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    guard !kinds.isEmpty else { self.announce("Couldn't find the card's boxes anymore"); return }
                    guard let secret = CardKeeper.shelf.secret(of: card.id, context: context) else {
                        self.announce("The keychain didn't hand the card over")
                        return
                    }
                    tab.fillCard(secret.fields(for: Set(kinds)), box: list.box, frame: frame, origin: origin,
                                 flash: !Motion.reduced) { [weak self] filled in
                        MainActor.assumeIsolated {
                            if filled <= 0 { self?.announce("Couldn't find the card's boxes anymore") }
                        }
                    }
                }
            }
        }
    }

    /// One of the Passwords app's accounts, picked by name. Its password is
    /// asked for now (macOS may want Touch ID), put into the page if it is
    /// still the page it was asked for, and not kept.
    func choose(_ apple: AppleLogin) {
        lowering?.cancel()
        guard let list = suggesting, let tab = fillable(list.tab), let appleHost = list.appleHost else { return }
        guard Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        guard ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) == appleHost,
              ApplePasswords.belongs(apple.sites, to: appleHost)
        else { return }
        pickedInto = tab.id
        if list.nameOnly {
            tab.fillName(apple.user) { [weak self] worked in
                if !worked { self?.announce("Couldn't find the sign-in fields anymore") }
            }
            return
        }
        Task { [weak self] in
            guard let keeper = self?.applePasswords else { return }
            let found = await keeper.password(for: apple.user, host: appleHost, tab: tab.id)
            guard let self else { return }
            guard let found else {
                announce("Apple Passwords didn't hand that password over")
                return
            }
            // Touch ID can take a while: the page must still be the one
            // asked for, in front, and the account still this site's.
            guard fillable(tab.id) === tab, inFront(tab),
                  ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) == appleHost,
                  ApplePasswords.belongs(found.sites, to: appleHost)
            else { return }
            tab.appleFill = AppleFill(host: appleHost, user: apple.user, password: found.password)
            // Over https only, on that host (just checked), and in the page
            // that very origin, port and all (Tab.fill).
            tab.fill(user: apple.user, password: found.password, onlyOn: tab.pageAddress) { [weak self] worked in
                if !worked { self?.announce("Couldn't find the sign-in fields anymore") }
            }
        }
    }

    /// One of the Passwords app's verification codes, picked by its account.
    /// It is asked for now (macOS may want Touch ID), put into the page if it
    /// is still the page it was asked for, and not kept.
    func choose(_ code: AppleCode) {
        lowering?.cancel()
        guard let list = suggesting, let tab = fillable(list.tab), let appleHost = list.appleHost else { return }
        guard Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        guard ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) == appleHost,
              ApplePasswords.belongs([code.domain], to: appleHost, wide: list.wide)
        else { return }
        pickedInto = tab.id
        Task { [weak self] in
            guard let keeper = self?.applePasswords else { return }
            let value = await keeper.code(of: code, host: appleHost, tab: tab.id)
            guard let self else { return }
            guard let value else {
                announce("Apple Passwords didn't hand that code over")
                return
            }
            // Touch ID can take a while: the page must still be the one
            // asked for, and in front.
            guard fillable(tab.id) === tab, inFront(tab),
                  ApplePasswords.offers(on: tab.pageAddress, privateTab: tab.shy) == appleHost,
                  let page = tab.pageAddress
            else { return }
            tab.fillCode(value, onlyOn: page) { [weak self] worked in
                if !worked { self?.announce("Couldn't find the box for the code anymore") }
            }
        }
    }

    /// The row that connects Apple Passwords: the pairing starts, and the
    /// code is typed into a small card of Search's own where the list was,
    /// not in Settings. Once paired, the caret goes back to the box and the
    /// accounts come up under it.
    func connectApplePasswords() {
        lowering?.cancel()
        // The same half second as any row: a click already on its way when
        // a page put the caret in a box isn't a choice.
        guard let list = suggesting, Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        beginApplePairing(on: list.tab, at: list.spot)
    }

    /// "Use your Apple passwords?" clicked: the switch turned on, as in
    /// Settings › Passwords, and the pairing card where the list was. Once
    /// paired, the caret goes back to the box and the accounts come up.
    func useApplePasswords() {
        lowering?.cancel()
        guard let list = suggesting, list.appleOffer != nil, Date().timeIntervalSince(list.shown) > 0.5 else { return }
        offerAnswered = true
        suggesting = nil
        prefs.applePasswords = true
        beginApplePairing(on: list.tab, at: list.spot)
    }

    /// The offer's ✕: "don't offer again", anywhere. The rest of the list
    /// stays.
    func neverOfferApplePasswords() {
        lowering?.cancel()
        guard var list = suggesting, list.appleOffer != nil, Date().timeIntervalSince(list.shown) > 0.5 else { return }
        applePasswordsOffer.dismissed()
        offerAnswered = true
        list.appleOffer = nil
        let empty = list.logins.isEmpty && list.passkeys.isEmpty && list.apple.isEmpty && !list.appleConnect
            && list.contacts.isEmpty && list.cards.isEmpty
        suggesting = empty ? nil : list
    }

    /// For a test run only: the offer under a box of `tab`, as `hang` puts
    /// it up, `age` seconds ago; or (nil) the list taken down as the caret
    /// leaving takes it.
    func testOffer(on tab: Tab.ID?, site: String = "example.com", age: TimeInterval = 1) {
        guard Store.testing else { return }
        guard let tab else { suggesting = nil; return }
        var list = Suggesting(tab: tab, spot: CGRect(x: 40, y: 120, width: 280, height: 30), logins: [], host: site,
                              clear: false, appleOffer: site)
        list.shown = Date().addingTimeInterval(-age)
        suggesting = list
        applePasswordsOffer.shown(on: site)
    }

    /// For a test run only: `list` hung up as `hang` puts one up.
    func testSuggest(_ list: Suggesting) {
        guard Store.testing else { return }
        suggesting = list
    }

    /// For a test run only: the question about a password made up on `tab`.
    func testOfferMade(_ login: Login, updating: Bool, unsure: Bool = false, on tab: Tab) {
        guard Store.testing else { return }
        offering = Offer(login: login, changed: updating, apple: AppleSave(origin: "https://" + login.host, tab: tab.id),
                         made: UUID(), unsure: unsure)
    }

    /// Pairing with Apple Passwords from under a sign-in box: the card that
    /// takes the code, over the page it was asked from. Native, never in the
    /// page; the page learns nothing of it.
    @Published private(set) var applePairing: ApplePairing?

    struct ApplePairing: Equatable {
        let tab: Tab.ID
        let spot: CGRect
    }

    /// The Passwords app's connection. One for the whole app; a test gives
    /// its own, with a made-up helper.
    var applePasswords = ApplePasswords.shared
    /// Whether a password manager extension runs on the page of a tab. A
    /// test gives its own answer.
    var passwordManagerOn: (Tab) -> Bool = { tab in
        guard #available(macOS 15.4, *) else { return false }
        return tab.extensionOwner.passwordManager(on: tab.pageAddress, privateTab: tab.shy) != nil
    }
    private var pairingWatch: AnyCancellable?

    func beginApplePairing(on tab: Tab.ID, at spot: CGRect) {
        let apple = applePasswords
        applePairing = ApplePairing(tab: tab, spot: spot)
        pairingWatch = apple.$state
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                MainActor.assumeIsolated {
                    if state == .paired { self?.endApplePairing(paired: true) }
                }
            }
        if apple.state == .idle { Task { await apple.connect() } }
    }

    /// The card goes. Paired: the caret back in the page's box, which says
    /// so again (focusin), and its accounts are asked for. Cancelled: the
    /// helper is stopped and its window with it.
    func endApplePairing(paired: Bool) {
        guard let pairing = applePairing else { return }
        applePairing = nil
        pairingWatch = nil
        if !paired, applePasswords.state != .paired { applePasswords.disconnect() }
        // Only the page it was asked from, still in front: never another.
        guard pairing.tab == activeID, let tab = tabs.first(where: { $0.id == pairing.tab }),
              let web = tab.built, let window = web.window
        else { return }
        looked = nil
        pickedInto = nil
        window.makeFirstResponder(web)
    }

    /// One of the accounts in the list, picked by name.
    func choose(_ login: Kept) {
        lowering?.cancel()
        guard let list = suggesting, let tab = fillable(list.tab) else { return }
        guard Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        // The tab may have gone somewhere else while the list was up: a
        // redirect, a script. What was offered for one site is never put
        // into another's page.
        guard curtain.host(of: tab.pageAddress) == list.host,
              (tab.pageAddress?.scheme?.lowercased() == "http") == list.clear
        else { return }
        pickedInto = tab.id
        // A first step: the name alone, the password waits for its page.
        if list.nameOnly {
            tab.fillName(login.user) { [weak self] worked in
                if !worked { self?.announce("Couldn't find the sign-in fields anymore") }
            }
            return
        }
        // Asked for Touch ID first, when Settings says so (idea 993): the
        // secret is not even read until the owner has said yes, and a
        // cancel fills nothing.
        guard prefs.asksBeforeFilling else {
            fill(login, into: tab, host: list.host, clear: list.clear)
            return
        }
        Vault.FillProof.ask(list.host, shy: tab.shy) { [weak self, weak tab] ok in
            guard ok, let self, let tab else { return }
            self.fill(login, into: tab, host: list.host, clear: list.clear)
        }
    }

    /// A kept account's password into the page it was picked for: read from
    /// the keychain now, once it is picked (see `Vault.kept(for:)`). Asked
    /// again whether the tab is still on that site, since the Touch ID
    /// question may have stood a while; a page that moved on gets nothing.
    private func fill(_ kept: Kept, into tab: Tab, host: String, clear: Bool) {
        guard fillable(tab.id) === tab, curtain.host(of: tab.pageAddress) == host,
              (tab.pageAddress?.scheme?.lowercased() == "http") == clear
        else { return }
        guard let login = Vault.login(kept) else {
            announce("The keychain refused it")
            return
        }
        tab.fill(user: login.user, password: login.password, onlyOn: tab.pageAddress) { [weak self] worked in
            guard worked else {
                self?.announce("Couldn't find the sign-in fields anymore")
                return
            }
            // First in the list from now on, once it really went in.
            Vault.touch(kept)
        }
    }

    /// One of the passkeys in the list: the Mac's sheet for it, and the
    /// page's request answered with it.
    func choose(_ passkey: Passkeys.Offered) {
        lowering?.cancel()
        guard let list = suggesting, let tab = fillable(list.tab), let web = tab.built else { return }
        guard Date().timeIntervalSince(list.shown) > 0.5 else { return }
        suggesting = nil
        guard curtain.host(of: tab.pageAddress) == list.host,
              (tab.pageAddress?.scheme?.lowercased() == "http") == list.clear
        else { return }
        pickedInto = tab.id
        Passkeys.shared.sign(in: web, with: passkey.id)
    }

    func dropChoice() { suggesting = nil }

    /// The list down if it hangs from `id`'s page: an agent's page handed
    /// back is the agent's again, and nothing of yours stays offered there.
    func dropChoice(for id: Tab.ID) {
        if suggesting?.tab == id { suggesting = nil }
    }

    /// ↓ or ↑ while the list hangs from the box the caret is in: the row lit
    /// moves, as in Safari. ↓ from the box lights the first; ↑ from the first
    /// goes back to the box, nothing lit; ↓ on the last stays there. False
    /// when the key isn't the list's: no list, or ↑ with nothing lit, which
    /// stays the page's.
    func moveChoice(by step: Int) -> Bool {
        guard var list = suggesting, listInFront(list.tab) else { return false }
        let count = list.choices.count
        guard count > 0 else { return false }
        switch (list.lit, step > 0) {
        case (nil, true): list.lit = 0
        case (nil, false): return false
        case (let at?, true): list.lit = min(at + 1, count - 1)
        case (let at?, false): list.lit = at > 0 ? at - 1 : nil
        }
        suggesting = list
        return true
    }

    /// Return on the row lit: as a click on it. `alone` (⇧ held) puts one of
    /// your card's rows into the box alone, as a shift-click does. False with
    /// nothing lit: Return is the page's, and sends its form.
    func takeLitChoice(alone: Bool = false) -> Bool {
        guard var list = suggesting, listInFront(list.tab), let at = list.lit, list.choices.indices.contains(at) else { return false }
        // Come to with the arrows: chosen, not a click already on its way
        // when the list came up, which the half second is there to refuse.
        list.shown = .distantPast
        suggesting = list
        switch list.choices[at] {
        case .passkey(let passkey): choose(passkey)
        case .login(let login): choose(login)
        case .apple(let login): choose(login)
        case .code(let code): choose(code)
        case .connect: connectApplePasswords()
        case .generate: useStrongPassword()
        case .offer: useApplePasswords()
        case .contact(let contact): choose(contact, alone: alone)
        case .card(let card): choose(card)
        }
        return true
    }

    // The list of what is kept.

    /// Passwords, in a tab. The list is read again each time it is asked for.
    var managing: Bool {
        get { pageTab(.passwords) != nil }
        set { if newValue { show(InternalPage(.passwords)) } else { putAway(.passwords) } }
    }
    /// The list, without secrets: see `Kept` and `Vault.all()`.
    @Published private(set) var saved: [Kept] = []
    @Published var hunting = ""
    /// A Remove All… under way, off the main thread (see `forgetShown`).
    @Published private(set) var forgetting = false

    struct SiteRow {
        let host: String
        let logins: [Kept]
    }

    /// Grouped by site, filtered by what has been typed.
    var shownSites: [SiteRow] {
        let needle = hunting.trimmingCharacters(in: .whitespaces).lowercased()
        let rows = needle.isEmpty ? saved : saved.filter {
            $0.host.contains(needle) || $0.user.lowercased().contains(needle)
        }
        let groups = Dictionary(grouping: rows, by: \.host)
        return groups.keys.sorted().map { host in
            SiteRow(host: host, logins: groups[host]!.sorted { $0.user < $1.user })
        }
    }

    func relist() { saved = Vault.all() }

    func keep(host: String, user: String, password: String) {
        guard Vault.save(host: host, user: user, password: password) else {
            announce("The keychain refused it")
            return
        }
        relist()
        announce("Kept for \(host)")
    }

    func forget(_ login: Kept) {
        Vault.forget(login)
        relist()
    }

    /// The panel's Remove All…, or Remove N… while its search narrows the
    /// list: every account the list shows, out of the keychain, once asked.
    /// Only what is shown, so a search for one site never takes the rest
    /// with it. For moving what is kept to a manager of one's own: all at
    /// once, rather than one Remove at a time (#469). Asked, then proved the
    /// way showing one is, since it can't be undone; Return is Cancel's.
    func forgetShown() {
        let shown = shownSites.flatMap(\.logins)
        guard !shown.isEmpty, !forgetting else { return }
        let count = shown.count
        let many = count == 1 ? "1 password" : "\(count) passwords"
        Ask.sure(
            count == 1 ? "Remove 1 Password?" : "Remove \(count) Passwords?",
            detail: "They're taken out of your keychain. Only the passwords Lun keeps are removed: password managers, other apps and other browsers keep theirs. This can't be undone.",
            confirm: "Remove",
            returnCancels: true
        ) { [weak self] in
            Vault.prove("remove \(many)") { ok in
                guard ok, let self, !self.forgetting else { return }
                // A keychain delete is a few milliseconds, a few hundred of
                // them a second: off the main thread, as imports are (#380).
                self.forgetting = true
                DispatchQueue.global(qos: .userInitiated).async {
                    // Counted as the keychain answers, not as asked: one
                    // it kept is not reported gone.
                    let gone = shown.filter { Vault.forget($0) }.count
                    DispatchQueue.main.async {
                        self.forgetting = false
                        self.relist()
                        let removed = gone == 1 ? "1 password" : "\(gone) passwords"
                        self.announce(gone == count ? "Removed \(removed)"
                            : gone == 0 ? "The keychain refused them"
                            : "Removed \(gone) of \(many)")
                    }
                }
            }
        }
    }

    /// A password copied is asked for the way one shown is. It goes on this
    /// Mac's clipboard only, not to your other devices', marked concealed
    /// and transient, which is what clipboard managers go by to keep it out
    /// of their history, and it is taken off again after a minute and a
    /// half unless something else has been copied since.
    func copy(_ login: Kept) {
        Vault.prove("copy the password for \(login.host)") { [weak self] ok in
            guard ok, let self else { return }
            // Read here, once the Mac has said who this is: what the panel
            // drew its list from holds no secrets.
            guard let password = Vault.secret(of: login) else {
                self.announce("The keychain refused it")
                return
            }
            copySecret(password)
        }
    }

    private func copySecret(_ password: String) {
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        board.setString(password, forType: .string)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        let copied = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            if board.changeCount == copied { board.clearContents() }
        }
        announce("Password copied")
    }

    /// What came back from another browser's store, put in the keychain,
    /// with the sites it was told never to ask about. Saving one already
    /// kept updates it, so bringing the same in again adds nothing twice.
    /// Returns how many were kept.
    func keep(_ found: Chromium.Found) -> Int {
        var kept = 0
        for login in found.logins
        where Vault.save(host: login.host, user: login.user, password: login.password, used: login.used, clear: login.clear) {
            kept += 1
        }
        var never = Vault.never
        found.never.forEach { never.insert($0) }
        Vault.never = never
        relist()
        return kept
    }

    /// The same, said as it lands.
    func took(_ outcome: Result<Chromium.Found, Error>, from name: String) {
        switch outcome {
        case .success(let found):
            let kept = keep(found)
            ImportRecords.note(name, passwords: kept)
            let locked = found.undecrypted > 0 ? " (\(found.undecrypted) couldn't be decrypted)" : ""
            announce((kept == 0 ? "Nothing new in \(name)" : "\(kept) passwords from \(name)") + locked)
        case .failure(Chromium.Trouble.noPassphrase):
            announce("\(name) didn't give up its keychain key")
        case .failure(Mozilla.Trouble.primaryPassword):
            announce("\(name) has a primary password — export your passwords from it (Settings › Passwords › ⋯ › Export) and bring in the CSV file")
        case .failure:
            announce("Nothing readable in \(name)")
        }
    }

    /// The other browser's history, into this one's: a year of it, read and
    /// put in off the main thread.
    func takePlaces(from source: ImportSource, profile: String? = nil, then done: @escaping (Int) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let places = source.places(profile: profile)
            DispatchQueue.main.async {
                // The profile's history, the one its first space shares,
                // whichever space is on screen: not a signed-out space's own.
                let history = Profiles.history(self.profileID)
                Task {
                    let count = await history.take(places)
                    ImportRecords.note(source.name, places: count)
                    FirstPins.shared.look(in: source, profile: profile, places: places, for: self)
                    done(count)
                }
            }
        }
    }

    /// The other browser's cookies, into the store this window's space
    /// signs in to: its profile's, or its own for a space signed out of the
    /// others. Not the profile's whichever space is on screen, as history
    /// is: a sign-in belongs where its pages will open.
    func takeSignIns(_ found: Chromium.SignIns, then done: @escaping () -> Void) {
        Store.network()
        let jar = Spaces.store(for: spaceID).httpCookieStore
        let group = DispatchGroup()
        for cookie in found.cookies {
            group.enter()
            jar.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main, execute: done)
    }

    /// Something another browser exported: a bookmarks page, a passwords
    /// file, or Safari's own export (see ImportFile). Read once, never copied.
    func importFile() {
        guard fileImport == nil else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html, .commaSeparatedText, .plainText, .zip, .json] + MarkdownFile.types
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Bring In"
        panel.message = "A file another browser exported: bookmarks (.html), passwords (.csv), Arc's or Dia's Export Data or any list of links (.md), Safari's File › Export Browsing Data (.zip), or a Lun spaces file (.json)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Lun's own spaces file (File › Export › Spaces…): its spaces.
        if let said = takeSpacesFile(url) { announce(said); return }
        Task { announce((await takeFile(url)).said) }
    }

    /// The file's bookmarks, history and passwords, taken in as a browser's
    /// are: bookmarks merged without doubles, history counted once. Says
    /// what came in, and after Safari's export, that the file holds your
    /// passwords in the clear.
    struct FileTake {
        let said: String
        let bookmarks: Int
        let already: Int
        let places: Int
        let kept: Int
        let skipped: Int
        let cancelled: Bool
    }

    /// `answer`: what to make of a list of spaces, asked when nil.
    @discardableResult
    func takeFile(_ url: URL, as answer: MarkdownFile.Answer? = nil) async -> FileTake {
        guard !Browser.fileImportTerminating, fileImport == nil else { return FileTake(said: "An import is already running", bookmarks: 0, already: 0, places: 0, kept: 0, skipped: 0, cancelled: false) }
        let id = UUID()
        fileImport = FileImportJob(id: id, filename: url.lastPathComponent, message: "Reading…")
        let control = ImportFile.Control { [weak self] progress in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.fileImport?.id == id, self.fileImport?.cancelling == false else { return }
                self.fileImport?.message = progress.message
                self.fileImport?.completed = progress.completed
                self.fileImport?.total = progress.total
            }
        }
        fileImportControl = control
        Browser.activeFileImports[id] = control
        defer {
            Browser.activeFileImports[id] = nil
            if fileImport?.id == id { fileImport = nil; fileImportControl = nil }
        }
        var added = 0, already = 0, places = 0, kept = 0, skipped = 0
        var safari = false
        var failed = false
        var mergedBookmarks = false
        var spacesSaid: String?
        do {
            var found: ImportFile.Found = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do { continuation.resume(returning: try ImportFile.read(url, control: control)) }
                    catch { continuation.resume(throwing: error) }
                }
            }
            safari = found.fromSafari
            try control.checkCancellation()
            let name = found.fromSafari ? "Safari" : url.deletingPathExtension().lastPathComponent
            if !found.spaces.isEmpty {
                // Asked before anything is taken: Cancel changes nothing. The
                // import isn't running meanwhile, so no card stands behind
                // the question and a quit doesn't wait for its answer.
                fileImport = nil
                Browser.activeFileImports[id] = nil
                let take = if let answer { answer } else { await askAboutSpaces(found.spaces) }
                guard take != .nothing, !Browser.fileImportTerminating, fileImport == nil else {
                    control.cancel()
                    throw CancellationError()
                }
                fileImport = FileImportJob(id: id, filename: url.lastPathComponent, message: "Bringing in…")
                fileImportControl = control
                Browser.activeFileImports[id] = control
                if take == .spaces {
                    // Of very many open tabs the older go to the Archive,
                    // as from Arc itself.
                    var sidebar = ArcSidebar(favorites: [], spaces: found.spaces)
                    sidebar.settleOpen()
                    spacesSaid = takeSpaces(sidebar)
                } else {
                    found.bookmarks += found.spacesAsBookmarks
                }
            }
            if !found.bookmarks.isEmpty {
                fileImport?.message = "Merging bookmarks…"
                fileImport?.completed = 0
                fileImport?.total = nil
                let result = try await bookmarks.takeFile(found.bookmarks, from: name, control: control)
                mergedBookmarks = true
                added = result.added
                already = result.already
            }
            if !found.places.isEmpty {
                fileImport?.message = "Adding history…"
                // The profile's, as takePlaces: not a signed-out space's own.
                fileImport?.completed = 0
                fileImport?.total = nil
                try control.checkCancellation()
                places = await Profiles.history(profileID).take(found.places)
            }
            if !found.passwords.isEmpty && !control.isCancelled {
                fileImport?.message = "Saving passwords…"
                fileImport?.completed = 0
                fileImport?.total = nil
                for text in found.passwords {
                    guard !control.isCancelled else { break }
                    let result = await withCheckedContinuation { continuation in
                        DispatchQueue.global(qos: .userInitiated).async {
                            continuation.resume(returning: Vault.take(csv: text, control: control))
                        }
                    }
                    kept += result.kept
                    skipped += result.skipped
                }
            }
        } catch {
            failed = !control.isCancelled
        }
        if kept > 0 || skipped > 0 {
            saved = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: Vault.all())
                }
            }
        }
        func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        var parts = [spacesSaid].compactMap { $0 }
        if added > 0 || already > 0 {
            parts.append(already == 0 ? count(added, "bookmark", "bookmarks") : "\(count(added, "new bookmark", "new bookmarks")), \(already) already here")
        }
        if places > 0 { parts.append(count(places, "place", "places")) }
        if kept > 0 || skipped > 0 {
            parts.append(skipped == 0 ? count(kept, "password", "passwords") : "\(count(kept, "password", "passwords")), \(skipped) skipped")
        }
        var said = parts.joined(separator: " · ")
        if control.isCancelled {
            said = said.isEmpty ? (mergedBookmarks ? "Import cancelled after merging bookmarks" : "Import cancelled; nothing was changed") : "Import cancelled after " + said
        }
        else if failed { said = said.isEmpty ? "That file couldn't be read" : "Import stopped after " + said }
        else if said.isEmpty {
            said = mergedBookmarks ? "Bookmark folders imported"
                : MarkdownFile.reads(url) ? "No links in that file" : "Nothing to bring in from that file"
        }
        if safari, kept > 0 {
            said += " — the exported file holds your passwords in the clear: delete it now"
        }
        return FileTake(said: said, bookmarks: added, already: already, places: places, kept: kept, skipped: skipped, cancelled: control.isCancelled)
    }

    // MARK: - what is kept, and getting rid of it

    enum RecallMode {
        case history, clearing
    }

    // One state keeps closing History from leaving its clearing controls open.
    @Published var recallMode: RecallMode?
    /// History, in a tab.
    var recalling: Bool {
        get { pageTab(.history) != nil }
        set { if newValue { show(InternalPage(.history)) } else { putAway(.history) } }
    }
    /// Downloads, in a tab.
    var hoarding: Bool {
        get { pageTab(.downloads) != nil }
        set { if newValue { show(InternalPage(.downloads)) } else { putAway(.downloads) } }
    }
    /// Downloads as a card floating by its button (see DownloadsFloat).
    @Published var downloadsHanging = false {
        // Put away by anything: one the pointer brought in is forgotten,
        // so a card opened later by a click or ⇧⌘J isn't taken for it.
        didSet { if !downloadsHanging { downloadsHover.closed() } }
    }
    /// The card brought in by resting the pointer on its button.
    lazy var downloadsHover = DownloadsHover(self)

    /// Downloads, wherever Settings › Downloads › Open Downloads says.
    /// `toggles`: the button, which closes the list or the panel it opened,
    /// as a second press on an extension's button does. `keyed`: ⇧⌘J and
    /// the menu, which close the side panel they opened too, as the button
    /// does (#999), but only ever show the tab and the card by the button.
    func showDownloads(toggles: Bool = false, keyed: Bool = false) {
        switch prefs.downloadsOpening {
        case .tab:
            hoarding = true
        case .popover:
            downloadsHanging = toggles ? !downloadsHanging : true
        case .panel:
            toggleDownloadsPanel(closes: toggles || keyed)
        }
    }
    @Published var recallHunt = ""

    /// History › Clear Browsing Data…, from the menu, its shortcut, or
    /// ⇧⌘Delete with a page editor focused. The clearing controls are part
    /// of History, so the page comes out first; History opening afresh puts
    /// the mode back to its list (see show), so the mode is set after it is
    /// out, not before (#749).
    func clearBrowsingData() {
        recalling = true
        recallMode = .clearing
    }

    /// Cookies, caches, local storage — everything a site left on this Mac,
    /// in every space. Clearing it signs you out of everything, which is
    /// the point.
    func clearSites(then done: @escaping () -> Void = {}) {
        SidePanelPages.shared.forgetKept()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let cleared = DispatchGroup()
        // This profile's: another profile is another browser.
        for store in Spaces.stores(of: profileID) {
            // The session cookies kept for the next launch go with the rest.
            SessionCookies.forget(store)
            cleared.enter()
            store.removeData(ofTypes: types, modifiedSince: .distantPast) {
                SessionCookies.forgotten(store)
                cleared.leave()
            }
        }
        Backups.signedOut()
        // Pictures of pages as you were signed in to them.
        KeptPicture.clear()
        cleared.notify(queue: .main, execute: done)
        announce("Signed out of everything")
    }

    /// Only what was fetched to draw pages, not what identifies you: the
    /// HTTP caches, and the copies sites' service workers keep in Cache
    /// Storage. Without those a worker answering from its own copy kept
    /// serving a site's old version through every clear (idea 793). The
    /// workers themselves stay, with the push subscriptions and offline data
    /// they hold: one that finds its copy gone fetches the page again, and
    /// Cookies and sign-ins removes them as it removes everything.
    func clearCache(then done: @escaping () -> Void = {}) {
        let types: Set<String> = [
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
            WKWebsiteDataTypeOfflineWebApplicationCache,
            WKWebsiteDataTypeFetchCache,
        ]
        let cleared = DispatchGroup()
        for store in Spaces.stores(of: profileID) {
            cleared.enter()
            store.removeData(ofTypes: types, modifiedSince: .distantPast) { cleared.leave() }
        }
        // Sleeping tabs' pictures are only for drawing pages, too.
        KeptPicture.clear()
        cleared.notify(queue: .main, execute: done)
        announce("Cache cleared")
    }

    /// One site's cookies, storage and caches, from Site Settings (#455):
    /// a sign-in gone wrong or a site stuck in a bad state needs a fresh
    /// start without signing out of every other site, as Clear Browsing
    /// Data does. Only the store the tab loads from, as another space keeps
    /// a sign-in of its own. The page then loads again, from nothing: asked
    /// first, before anything is cleared, when it has unsaved form entries.
    func clearSiteData(of tab: Tab) {
        guard let url = tab.pageAddress, let host = url.host() else { return }
        let store = tab.store
        let site = SiteCard.site(url)
        askUnsaved(
            reloading: tab, "Clear Site Data?",
            detail: "This page has unsaved form entries. It will reload without \(site)’s cookies and data, so the entries may be lost.",
            confirm: "Clear"
        ) { [weak self, weak tab] in
            Task { @MainActor in
                await Self.clearSite(host, in: store)
                tab?.reload()
                self?.say("Cookies and data cleared for \(site)", of: tab)
            }
        }
    }

    /// The tab View › Clear Site Data and Reload acts on (#1302): the page
    /// in front, a peek's while one is, as Reload Page. Only a web site:
    /// a blank tab, Settings or a file has no site's data to clear.
    var siteDataTab: Tab? {
        guard let tab = peekInFront ? peekTab : active, Self.hasSiteData(tab.pageAddress) else { return nil }
        return tab
    }
    var canClearSiteData: Bool { siteDataTab != nil }
    /// As Site Settings' Clear Cookies and Site Data, from a key.
    func clearSiteData() {
        guard let tab = siteDataTab else { return }
        clearSiteData(of: tab)
    }

    /// An address whose site keeps cookies and storage of its own, as Site
    /// Information offers them to clear: http or https, with a host.
    nonisolated static func hasSiteData(_ url: URL?) -> Bool {
        guard let url, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host(), !host.isEmpty else { return false }
        return true
    }

    /// Every kind of data WebKit keeps for the host's site, gone from the
    /// store. WebKit files it by site (example.com), not by host.
    static func clearSite(_ host: String, in store: WKWebsiteDataStore) async {
        SidePanelPages.shared.forgetKept(on: [host], in: store)
        // With the copy of its session cookies kept for the next launch,
        // which would otherwise bring the sign-in back.
        await SessionCookies.clearing(Vault.registrable(host), in: store) {
            let types = WKWebsiteDataStore.allWebsiteDataTypes()
            let records = await store.dataRecords(ofTypes: types)
            let hits = records.filter { siteOwns($0.displayName, host: host) }
            guard !hits.isEmpty else { return }
            await store.removeData(ofTypes: types, for: hits)
        }
    }

    /// Whether the record WebKit names `record` belongs to the host: the
    /// host's own site, or a host under it. Never a name that only ends
    /// the same (notexample.com is not example.com).
    nonisolated static func siteOwns(_ record: String, host: String) -> Bool {
        let record = record.lowercased(), host = host.lowercased()
        guard !record.isEmpty, !host.isEmpty else { return false }
        return record == host || host.hasSuffix("." + record) || record.hasSuffix("." + host)
    }

    /// `space`: nil for everywhere you have been, as the History menu and
    /// Settings clear it; a space for the history it keeps alone, as Safari
    /// clears one profile's, chosen in History's Clear… (see historyScopes).
    /// `range`: how far back (HistoryRange.swift); what keeps no time of its
    /// own goes only with all of it.
    func clearHistory(in space: UUID? = nil, range: HistoryRange = .all, now: Date = Date()) {
        guard range == .all else { return clearHistory(in: space, since: range.since(now: now)) }
        let all = Spaces.read(profile: profileID).map(\.id)
        let forgotten: [UUID]
        if let space {
            Spaces.history(for: space).forget()
            // The spaces that write to that history: it alone, or the ones signed in together.
            forgotten = Spaces.ownsStore(space) ? [space] : all.filter { !Spaces.ownsStore($0) }
        } else {
            forgotten = all
            // Everywhere you have been: the signed-out spaces' own histories too.
            for history in Spaces.histories(of: profileID) { history.forget() }
        }
        forgetClosed(with: space, since: .distantPast)
        // Where links went is a list of where you have been, too.
        let choices = LinkChooser.cleared(prefs.linkChoices, spaces: Set(forgotten))
        if choices != prefs.linkChoices { prefs.linkChoices = choices }
        // The sites' icons are a list of where you have been, too, and so
        // are the searches learned from sites visited (SiteSearch.swift) and
        // the sites last put in the side panel (PanelSites). Every space
        // shares them, so they go whichever history does.
        Favicons.shared.forgetAll()
        SiteSearch.forget()
        prefs.forgetPanelSites()
        Shared.forgetDownloadAddresses()
        Backups.wipe(of: profileID, deleted: space.map { !Spaces.ownsStore($0) } ?? true)
        // Sleeping tabs' pictures show where you have been, and so does the
        // website kept since the side panel closed.
        KeptPicture.clear()
        SidePanelPages.shared.forgetKept()
        announce("History cleared")
    }

    /// The part of the history from `since` on. Each place's icon goes with
    /// it (History.forget(since:)); the link choices, the learned searches
    /// and the side panel's sites say nothing of when, so they stay for the
    /// whole clear.
    private func clearHistory(in space: UUID?, since: Date) {
        if let space {
            Spaces.history(for: space).forget(since: since)
        } else {
            for history in Spaces.histories(of: profileID) { history.forget(since: since) }
        }
        forgetClosed(with: space, since: since)
        Shared.forgetDownloadAddresses(since: since)
        Backups.wipe(of: profileID, since: since, deleted: space.map { !Spaces.ownsStore($0) } ?? true)
        // All of them, though some may be older: a tab wakes as well without.
        KeptPicture.clear()
        SidePanelPages.shared.forgetKept()
        announce("History cleared")
    }

    /// What was closed at `since` or after is where you have been, too: gone
    /// from the Archive, and from History › Recently Closed, ⇧⌘T and ⌘Z, in
    /// every window of the profile and from its closed windows (#1391).
    /// `space` as clearHistory has it: only what its history had, its own or
    /// the shared one.
    private func forgetClosed(with space: UUID?, since: Date) {
        let shared = space.map { !Spaces.ownsStore($0) } ?? true
        let spaces = space.map { space in
            shared ? Set(Spaces.read(profile: profileID).map(\.id).filter { !Spaces.ownsStore($0) }) : [space]
        }
        archive.clear(since: since) { tab in
            guard let spaces else { return true }
            return tab.space.map(spaces.contains) ?? shared
        }
        for browser in Browsers.all where browser.profileID == profileID {
            browser.forgetGhosts(since: since) { ghost in
                guard let spaces else { return true }
                return ghost.space.map(spaces.contains) ?? shared
            }
        }
        Browsers.forgetClosed(of: profileID, in: spaces, since: since)
    }

    /// The histories this window's spaces keep, for Clear…'s choice: the one
    /// the first space shares with the spaces signed in with it, named for
    /// them all, then each signed-out space's own. None while there is only
    /// the one history, so nothing is shown to choose from.
    var historyScopes: [(space: UUID, name: String)] {
        guard prefs.usesSpaces else { return [] }
        let apart = spaces.filter { Spaces.ownsStore($0.id) }
        guard !apart.isEmpty else { return [] }
        let shared = spaces.filter { !Spaces.ownsStore($0.id) }
        let first = shared.first.map { [(space: $0.id, name: shared.map(\.name).joined(separator: ", "))] } ?? []
        return first + apart.map { (space: $0.id, name: $0.name) }
    }

    /// The last few places, for the History menu.
    var recentlyVisited: [History.Trace] {
        history.recent()
    }

    /// Said when the History menu's last few places change. The menu alone
    /// watches it (RecentlyVisited, in App.swift): passed on as the window's
    /// own change, as it was, every page that finished loading drew the
    /// whole window again, the menu bar and every row of the column with it
    /// — on the main thread, while the new page's frames waited for it to
    /// let them in (idea 1327, `python3 Tests/nav_click.py --tabs 150 --cost 10`).
    let recentMenu = RecentMenu()

    // MARK: - the camera and the microphone

    /// A page asking to see or hear you, waiting for an answer. WebKit hands
    /// over a decision handler and holds the page until it is called — so this
    /// keeps the handler and the question together, and never drops either.
    struct CaptureAsk: Equatable, Identifiable {
        let host: String
        let wants: String
        /// Location is also given for this once, and kept only when you say
        /// always; in a private tab it is never kept.
        var once = false
        var keeps = true
        var screen = false
        /// The page also asks for the Mac's own sound with the screen.
        var sound = false
        /// For a frame asking for its cookies: the site of the page it is in.
        var under = ""
        /// When it came up. A page can time a click to land where Allow is
        /// about to be: the card takes none in its first half second.
        var shown = Date()
        var id: String { host + wants }
    }

    @Published private(set) var asking: CaptureAsk?
    private var decide: ((WKPermissionDecision) -> Void)?
    /// The tab whose card `decide` answers. Leaving it, or it going away,
    /// refuses the card, as the screen's does: Allow must never reach a page
    /// you are no longer looking at.
    private weak var decideTab: Tab?
    /// WebKit's screen-sharing answers: deny (0), screen (1), window (2).
    private var decideDisplay: ((Int) -> Void)?
    private weak var displayTab: Tab?
    private var displayHeld: HeldQuestion?
    private var displayRequest: UUID?
    /// A card on screen. A screen question held for a tab behind has no card
    /// yet, so it keeps out only another screen question, not the camera,
    /// location or notifications on the tab you are on.
    private var permissionBusy: Bool { decide != nil || asking?.screen == true }
    private(set) static var displayAnswered: Int?
    private var askedAbout = ""
    private var askedRevision: UInt?

    func allowCapture() { answerCapture(.grant) }
    func allowCaptureOnce() { answerCapture(.grant, keep: false) }
    func denyCapture() { answerCapture(.deny) }

    func shareScreen() { answerDisplay(1) }
    func shareWindow() { answerDisplay(2) }
    func denyShare() { answerDisplay(0) }

    private func answerDisplay(_ decision: Int) {
        guard decideDisplay != nil, let asking, asking.screen,
              Date().timeIntervalSince(asking.shown) > 0.5 else { return }
        finishDisplay(decision)
    }

    /// A page going away, or going elsewhere: its screen question is refused,
    /// and so is its camera, location or notifications card.
    func cancelDisplay(for webView: WKWebView? = nil) {
        if let webView, decideTab?.built === webView { settleCapture() }
        guard webView == nil || displayTab?.built === webView else { return }
        finishDisplay(0)
    }

    /// Whether a page has a question up in this window: the screen, the
    /// camera, a place or notifications (PageHandover.swift leaves it here).
    func asks(_ tab: Tab) -> Bool { decideTab === tab || displayTab === tab }

    /// The question up is a small window's page's, asked over that page
    /// (LittleQuestions) and not here, in a window maybe behind another app.
    var asksInLittle: Bool {
        (decideTab ?? displayTab).map { LittleWindow.holding($0.id) != nil } ?? false
    }

    private func finishDisplay(_ decision: Int) {
        guard let reply = decideDisplay else { return }
        decideDisplay = nil
        displayRequest = nil
        if let tab = displayTab, let held = displayHeld {
            heldDialogs[tab.id]?.removeAll { $0 === held }
        }
        displayHeld = nil
        displayTab = nil
        if asking?.screen == true { asking = nil }
        // A test records the choice without ever opening the system picker.
        if Store.testing { Browser.displayAnswered = decision }
        reply(Store.testing ? 0 : decision)
    }

    /// A page or popup going away must settle its permission callback too,
    /// the screen's included.
    func cancelCapture() {
        cancelDisplay()
        settleCapture()
    }

    /// A camera or microphone question up for this page alone, answered no:
    /// a peek gone out of sight, whose question would pass for another tab's.
    func settleCapture(for tab: Tab) {
        if decideTab?.id == tab.id { settleCapture() }
    }

    private func settleCapture() {
        let pending = decide
        decide = nil
        decideTab = nil
        askedAbout = ""
        askedRevision = nil
        asking = nil
        pending?(.deny)
    }

    /// A setting changed while another window was showing this question.
    static func cancelSiteQuestions(keys: Set<String>, including source: Browser) {
        let browsers = Browsers.all + (Browsers.all.contains { $0 === source } ? [] : [source])
        for browser in browsers where !browser.askedAbout.isEmpty && keys.contains("capture." + browser.askedAbout) {
            browser.cancelCapture()
        }
    }

    /// Change a site's saved answer and end matching tabs' active capture.
    func setSitePermission(_ value: Bool?, kind: CaptureChoices.Kind, origin: String) {
        let keys = CaptureChoices.set(value, for: kind, origin: origin)
        Browser.cancelSiteQuestions(keys: keys, including: self)
        if kind == .notifications, value == true { SiteNotifications.shared.authorize() }
        SiteNotifications.shared.objectWillChange.send()
        guard value == false, kind.media else { return }

        let browsers = Browsers.all + (Browsers.all.contains { $0 === self } ? [] : [self])
        let tabs = browsers.flatMap { $0.tabs + $0.parkedTabs + $0.allPeekPages }
            + LittleWindow.all.map(\.tab)
        var visited: Set<ObjectIdentifier> = []
        for tab in tabs where !tab.shy {
            guard let web = tab.built, web.configuration.websiteDataStore.isPersistent,
                  visited.insert(ObjectIdentifier(web)).inserted,
                  let url = web.url, let scheme = url.scheme, let host = url.host(),
                  Browser.origin(scheme, host, url.port ?? 0) == origin else { continue }
            if kind == .camera || kind == .cameraAndMicrophone {
                web.setCameraCaptureState(.none) {}
            }
            if kind == .microphone || kind == .cameraAndMicrophone {
                web.setMicrophoneCaptureState(.none) {}
            }
        }
    }

    private func answerCapture(_ decision: WKPermissionDecision, keep: Bool = true) {
        guard let decide, let asking, Date().timeIntervalSince(asking.shown) > 0.5 else { return }
        if let revision = askedRevision, revision != CaptureChoices.revision(for: "capture." + askedAbout) {
            return cancelCapture()
        }
        var invalidated: Set<String> = []
        // Remembered per site, so a call you take every week asks once.
        if keep, !askedAbout.isEmpty {
            if let split = askedAbout.lastIndex(of: "|"),
               let kind = [CaptureChoices.Kind.camera, .microphone, .cameraAndMicrophone, .location, .notifications]
                   .first(where: { $0.suffix == String(askedAbout[askedAbout.index(after: split)...]) }) {
                let origin = String(askedAbout[..<split])
                if kind == .cameraAndMicrophone, decision == .deny {
                    // A combined request can include a device already allowed.
                    // Refuse only the devices for which this prompt asked.
                    for device: CaptureChoices.Kind in [.camera, .microphone]
                    where CaptureChoices.mediaDecision(device, origin: origin) == nil {
                        invalidated.formUnion(CaptureChoices.set(false, for: device, origin: origin))
                    }
                } else {
                    invalidated.formUnion(CaptureChoices.set(decision == .grant, for: kind, origin: origin))
                }
            } else {
                Store.settings.set(decision == .grant, forKey: "capture." + askedAbout)
            }
        }
        self.decide = nil
        decideTab = nil
        askedAbout = ""
        askedRevision = nil
        self.asking = nil
        Browser.cancelSiteQuestions(keys: invalidated, including: self)
        if !invalidated.isEmpty { SiteNotifications.shared.objectWillChange.send() }
        decide(decision)
    }

    /// Everything a site has been allowed or refused, for the day you want to
    /// change your mind.
    func forgetCaptureChoices() {
        for key in Store.settings.dictionaryRepresentation().keys
        where key.hasPrefix("capture.") || key.hasPrefix(Grounded.prefix) || key.hasPrefix(ScrolledPast.prefix) {
            Store.settings.removeObject(forKey: key)
        }
        SiteNotifications.shared.objectWillChange.send()
        announce("Camera, microphone, location and notification choices forgotten")
    }

    /// What was last answered to a page asking where you are, in a test run
    /// — which never goes on to ask the Mac: that would put macOS's own
    /// question on the screen of whoever is working beside it.
    private(set) static var locationAnswered: String?

    // MARK: - pinning

    /// The pinned tab whose letter is being typed over, in place. There is no
    /// dialog: pinning happens at once, with a letter guessed from the address,
    /// and that letter arrives selected so the next keystroke replaces it.
    @Published var editingPin: Tab.ID?
    /// The pin folder whose name is being typed (see PinFolders.swift).
    @Published var editingPinFolder: UUID?
    /// Pin folders folding shut: still open, their lines closing up under
    /// their headings, folded once that is over (PinFolderHeading.fold).
    @Published var foldingPinFolders: Set<UUID> = []

    var pinnedCount: Int { tabs.filter { $0.pin != nil }.count }

    /// The pins drawn as squares: those not kept as rows, and every pin
    /// while the rows are off. They come first among the pins, so a
    /// square's place in the grid is its place in the row.
    var squarePins: [Tab] { tabs.filter { $0.pin != nil && !($0.listed && layout.showsPinRows) } }
    /// The pins kept as rows, under the squares (see Tab.listed). None
    /// while the rows are off: they are drawn as squares then.
    var listedPins: [Tab] { layout.showsPinRows ? tabs.filter { $0.pin != nil && $0.listed } : [] }

    /// `listed`: as a row under the squares rather than as a square.
    /// A page in Split View brings the rest of its split along, pinned
    /// together and always as rows, which draw a split as one (a square
    /// has room for one page), when every page of it can be a pin;
    /// otherwise it leaves the split and is pinned alone.
    /// The pin is this space's alone, as Arc's Pin Tab: with Favorites on
    /// and the rows showing, a row, as the squares are the favourites,
    /// which only Add to Favorites or a drag into them makes (see
    /// addToFavorites, pinDropped).
    /// `listed` nil: the kind the space already keeps (see pinMakesRow).
    func pin(_ tab: Tab, listed: Bool? = nil) {
        if tab.pin == nil, let members = pinnableSplit(tab) {
            for member in members { pin(member, listed: true, keepingSplit: true) }
            return
        }
        pin(tab, listed: (listed ?? pinMakesRow) || pinsAsRows, keepingSplit: false)
    }

    /// Favorites on with the rows showing: the squares are the favourites,
    /// so a pin made by Pin goes among the space's rows, as in Arc.
    var pinsAsRows: Bool { prefs.sharesSquares && layout.showsPinRows }

    /// Whether Pin makes a row: with the rows showing, once the space keeps
    /// one, a square until then. One Pin, doing what the space already
    /// does, instead of a second item for rows in the tab's menu (#714).
    /// A split pinned whole is rows whatever was asked, so it says nothing.
    /// Show as Row and Show as Square change a pin afterwards.
    var pinMakesRow: Bool {
        layout.showsPinRows && listedPins.contains { pinnedPair(of: $0) == nil }
    }

    /// `keepingSplit`: still in its Split View, for a split pinned whole.
    private func pin(_ tab: Tab, listed: Bool, keepingSplit: Bool) {
        // Drawn again even when the tab stays where it is (see unpin).
        objectWillChange.send()
        // Pins are the space's, kept on disk and shown in every window: a
        // private tab can't be one, or its page would outlive it there.
        // An already-pinned tab stays as it is: pinned with its pair, it
        // stays in the pair.
        guard !tab.shy, tab.page == nil, tab.pin == nil else { return }
        if !keepingSplit { leaveSplit(tab) }
        let previousGroup = tab.groupID
        tab.groupID = nil
        removeEmptyGroup(previousGroup)
        tab.pin = tab.monogram
        // A pin's back from its first page goes nowhere.
        armSwipeClose(tab)
        tab.home = tab.pending ?? tab.address
        // Pinned tabs live at the head of the row, in the order they were
        // pinned, so their letters never move under your hand: a square after
        // the squares, a row after the rows.
        tab.listed = listed
        settlePin(tab)
        // No dialog and no waiting cursor: the letter is taken from the
        // address and applied. Changing it is a separate act, for the day it
        // matters — which is why it is not folded into this one.
        writeSession(now: true)
    }

    /// Whether Add to Favorites is offered for the tab: Favorites on, and a
    /// page that can be a square here — not a private tab, not one already
    /// in every space, not a page in Split View (a square has room for one).
    func favourable(_ tab: Tab) -> Bool {
        guard prefs.sharesSquares, !tab.shy, !tab.everywhere, tab.page == nil else { return false }
        if tab.pin == nil { return tab.isWeb && split(for: tab) == nil }
        return pinnedPair(of: tab) == nil
    }

    /// Tab menu › Add to Favorites, as in Arc: a square in every space from
    /// now on, at the end of the favourites (see Preferences.favorites). A
    /// tab is pinned as one first, a row of this space made one. The only
    /// ways a pin is shared with Favorites on, with a drag into the squares
    /// (pinDropped): Pin keeps it in this space.
    func addToFavorites(_ tab: Tab) {
        guard favourable(tab) else { return }
        if tab.pin == nil {
            pin(tab, listed: false, keepingSplit: false)
        } else if tab.listed {
            setListed(tab, false)
        }
        favour(tab)
    }

    /// A square of this space's shared with every space, as one of the
    /// favourites. Written as the space's own first, so the other windows
    /// never find it in neither list and close their tab for it (see
    /// shareEverywhere).
    func favour(_ tab: Tab) {
        guard prefs.sharesSquares, tab.pin != nil, !tab.listed else { return }
        shareEverywhere(tab)
    }

    /// Favorites turned on, or Spaces with it on: the squares every space
    /// of this profile already has become favourites (Pins.gather), and
    /// every row, in every window, follows. Run by each window; the first
    /// does it, and the others find nothing left to gather.
    func gatherFavourites() {
        guard prefs.sharesSquares, !isPopup, !retired else { return }
        // This window's rows as they are, so the gathering starts from them.
        writeSession(now: true)
        let ids = spaces.map(\.id)
        var own: [UUID: [PinDef]] = [:]
        for id in ids { own[id] = Pins.defs(id) }
        let gathered = Pins.gather(own, spaces: ids, shared: Pins.shared(profileID))
        Pins.adopt(gathered.bySpace, in: ids, shared: gathered.shared, profile: profileID)
    }

    /// The pages of the tab's Split View, when every one of them could be a
    /// pin: web pages, none private, none pinned yet.
    func pinnableSplit(_ tab: Tab) -> [Tab]? {
        guard let pair = split(for: tab) else { return nil }
        let members = pair.tabs.compactMap { id in tabs.first { $0.id == id } }
        guard members.count == pair.tabs.count,
              members.allSatisfy({ $0.pin == nil && $0.isWeb && !$0.shy && !$0.bench && $0.page == nil })
        else { return nil }
        return members
    }

    /// The Split View a pin is in with other pins alone (see pin),
    /// whether Split View is on or not: off, the pair waits, as other
    /// pairs do.
    func pinnedPair(of tab: Tab) -> TabSplit? {
        guard tab.pin != nil, let pair = splits.first(where: { $0.contains(tab.id) }) else { return nil }
        let members = pair.tabs.compactMap { id in tabs.first { $0.id == id } }
        return members.count == pair.tabs.count && members.allSatisfy({ $0.pin != nil }) ? pair : nil
    }

    /// A square made a row, or a row a square: it keeps its letter, its
    /// page and its home, and moves to the nearer end of its new kind (the
    /// top of the rows, or the end of the squares), so it travels no
    /// further than the line between them.
    func setListed(_ tab: Tab, _ listed: Bool) {
        // A split pinned whole stays rows (see pin).
        guard tab.pin != nil, tab.listed != listed, pinnedPair(of: tab) == nil else { return }
        objectWillChange.send()
        if editingPin == tab.id { editingPin = nil }
        tab.listed = listed
        // A square is in no folder (see PinFolders.swift).
        if !listed { tab.pinFolder = nil }
        settlePin(tab, first: listed)
        writeSession(now: true)
    }

    /// A pin put in its place: the squares, then the rows, then everything
    /// else. `first`: at the head of its kind rather than the end.
    private func settlePin(_ tab: Tab, first: Bool = false) {
        guard let here = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        var row = tabs
        row.remove(at: here)
        let squares = row.filter { $0.pin != nil && !$0.listed }.count
        let pins = row.filter { $0.pin != nil }.count
        row.insert(tab, at: tab.listed ? (first ? squares : pins) : squares)
        if !row.elementsEqual(tabs, by: { $0.id == $1.id }) { tabs = row }
    }

    /// The same tabs in another order, for the pin folders
    /// (BrowserPinFolders.swift); anything else is turned away.
    func rearrangeTabs(_ row: [Tab]) {
        guard row.count == tabs.count, Set(row.map(\.id)) == Set(tabs.map(\.id)),
              !row.elementsEqual(tabs, by: { $0.id == $1.id }) else { return }
        tabs = row
    }

    /// The squares ahead of the rows, each kind in its own order. Pins
    /// only; everything else is left as it is.
    static func tiered(_ pins: [Tab]) -> [Tab] {
        pins.filter { !$0.listed } + pins.filter(\.listed)
    }

    /// A pin's page, from the session: the one it was pinned at, or — for a
    /// pin from before pins kept theirs — where it was when it came back.
    static func home(of entry: Session.Entry, at url: URL) -> URL? {
        guard entry.pin != nil else { return nil }
        return entry.home.flatMap(URL.init(string:)) ?? url
    }

    /// A double-click on the pin you are on: back to the page it was pinned
    /// at, as a pin in Arc goes home (#141). Already there, the double-click
    /// changes its letter, as it always did.
    func goHome(_ tab: Tab) {
        guard tab.pin != nil else { return }
        guard let home = tab.home, !Browser.samePage(home, tab.address) else { return editLetter(tab) }
        tab.go(to: home)
        rememberSession()
    }

    /// ⌘-click on a pin: if it has wandered from its home address, moves that
    /// tab into the loose tabs and opens a fresh tab for the pin at its home,
    /// or opens a new tab with the pin's address if it is already at home.
    func commandClickPin(_ tab: Tab) {
        guard tab.pin != nil else { return }
        clearTabSelection()
        if editingPin == tab.id { editingPin = nil }

        let home = tab.home ?? tab.address
        let wandered = tab.home != nil && tab.address != nil && !Browser.samePage(tab.home!, tab.address)

        if wandered, let home {
            let wasActive = activeID == tab.id
            guard let newPin = handOverPin(tab, home: home) else { return }
            newPin.go(to: home)

            if wasActive {
                leaving()
                activeID = newPin.id
                editing = false
                typed = ""
            }
            writeSession(now: true)
            rememberSession()
        } else if let url = home {
            open(url, foreground: false, from: tab)
        }
    }

    /// A fresh tab for the pin, in its place, with everything that makes it
    /// that pin (its id, letter, home, folder, name and every-space mark),
    /// and `tab` let go of as a loose tab at `slot` — the first after the
    /// pins unless given — still holding its page, which nothing loads
    /// again. ⌘-click on a pin that has wandered, and a pin's page going
    /// into Split View (see splittable). The fresh tab goes nowhere yet:
    /// the caller sends it home or lets it sleep there.
    private func handOverPin(_ tab: Tab, home: URL, at slot: Int? = nil) -> Tab? {
        guard tab.pin != nil, let pinIndex = tabs.firstIndex(where: { $0.id == tab.id }) else { return nil }
        objectWillChange.send()
        if editingPin == tab.id { editingPin = nil }
        let newPin = Tab(configuration: Web.configuration(space: spaceID))
        prepare(newPin)
        newPin.pin = tab.pin
        newPin.home = home
        newPin.pinID = tab.pinID
        newPin.listed = tab.listed
        newPin.everywhere = tab.everywhere
        newPin.pinFolder = tab.pinFolder
        newPin.name = tab.name
        newPin.pinTitle = tab.pinTitle

        tab.pin = nil
        tab.listed = false
        tab.pinFolder = nil
        tab.home = nil
        tab.pinID = nil
        tab.everywhere = false
        tab.name = nil
        tab.pinTitle = nil

        var row = tabs
        row[pinIndex] = newPin
        let loose = slot ?? row.filter { $0.pin != nil }.count
        row.insert(tab, at: min(loose, row.count))
        tabs = row
        return newPin
    }

    /// ⌘Z's way back from a split (undoMove): the pins as they were before
    /// it. One whose page went into the split (splittable) is that page
    /// again, and the fresh tab that stood in for it goes; one made a row
    /// to be paired is a square again.
    func takeBackPins(_ pins: [Tab.ID: PinMarks], standIns: Set<Tab.ID>) {
        for tab in tabs {
            guard let marks = pins[tab.id] else { continue }
            if tab.pin == nil { marks.put(on: tab) } else if tab.listed != marks.listed { tab.listed = marks.listed }
        }
        let going = tabs.filter { standIns.contains($0.id) }
        guard !going.isEmpty else { return }
        tabs.removeAll { standIns.contains($0.id) }
        for tab in going { tab.close() }
    }

    /// The splits as they were, without what has closed since: a split left
    /// with one page is none.
    func restoreSplits(_ saved: [TabSplit]) {
        splits = saved.compactMap { pair in
            var pair = pair
            for id in pair.tabs where !tabs.contains(where: { $0.id == id }) { pair.remove(id) }
            return pair.tabs.count >= 2 ? pair : nil
        }
    }

    /// Pin menu › Replace Pinned Page with Current URL: where the pin has
    /// wandered becomes the page it goes home to, as Arc's pins can. The
    /// other windows follow through pins.json (see writeSession).
    func rehome(_ tab: Tab) {
        guard tab.pin != nil, let here = tab.address, tab.isWeb,
              !(tab.home.map { Browser.samePage($0, here) } ?? false) else { return }
        objectWillChange.send()
        tab.home = here
        // Its own title now the new page's, as when it was pinned.
        if !tab.title.isEmpty { tab.pinTitle = tab.title }
        writeSession(now: true)
    }

    /// The same page, give or take a trailing slash.
    static func samePage(_ one: URL, _ other: URL?) -> Bool {
        guard let other else { return false }
        func bare(_ url: URL) -> String {
            var text = url.absoluteString
            while text.hasSuffix("/") { text.removeLast() }
            return text
        }
        return bare(one) == bare(other)
    }

    /// Change Letter, or a double-click on the square itself.
    func editLetter(_ tab: Tab) {
        guard tab.pin != nil else { return }
        editingPin = tab.id
    }

    /// Typed into the square. Empty leaves the letter as it was — a pinned tab
    /// with nothing on it would be a blank square you could never identify.
    func letter(_ typed: String, for tab: Tab) {
        guard let first = typed.trimmingCharacters(in: .whitespacesAndNewlines).first else {
            return
        }
        tab.pin = String(first).uppercased()
    }

    func endPinEdit() {
        guard editingPin != nil else { return }
        editingPin = nil
        writeSession(now: true)
    }

    /// Delete on a pin: unpinned and closed, so ⇧⌘T brings it back as a
    /// tab. A pinned pair goes together (see unpin).
    func deletePin(_ tab: Tab) {
        let members = pinnedPair(of: tab)
            .map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } }
            ?? [tab]
        unpin(tab)
        for member in members where tabs.contains(where: { $0.id == member.id }) {
            close(member)
        }
    }

    /// `keepingSplit`: still in its Split View, for a pinned split carried
    /// out among the tabs whole (see unpinDropped), and for this function
    /// on its way through a pair's other members.
    func unpin(_ tab: Tab, keepingSplit: Bool = false) {
        // The row is drawn again whether or not the tab moves. Unpinning the
        // only tab, or the last pin, leaves it where it is; `tabs` didn't
        // change, only the tab did, and the column went on drawing it as a
        // pinned square — with no letter left, an empty tile — and never as
        // a row (from X).
        objectWillChange.send()
        // Pinned with a pair: both pages come out of the pins, still a
        // Split View among the tabs (the pair acts as a group).
        if !keepingSplit, let pair = pinnedPair(of: tab) {
            let members = pair.tabs.compactMap { id in tabs.first { $0.id == id } }
            for member in members { clearPin(member) }
            // The pair stays side by side where the pins were; move it as
            // one to the head of the loose tabs, in its order.
            let idSet = Set(members.map(\.id))
            var row = tabs.filter { !idSet.contains($0.id) }
            let at = row.firstIndex { $0.pin == nil } ?? row.count
            row.insert(contentsOf: members, at: at)
            if !row.elementsEqual(tabs, by: { $0.id == $1.id }) { tabs = row }
            rememberSession()
            writeSession(now: true)
            return
        }
        clearPin(tab)
        defer { writeSession(now: true) }
        // Back out of the pinned block, to the head of the loose tabs.
        if let here = tabs.firstIndex(where: { $0.id == tab.id }) {
            let home = pinnedCount
            if here != home {
                tabs.move(fromOffsets: IndexSet(integer: here), toOffset: home > here ? home + 1 : home)
            }
        }
        rememberSession()
    }

    /// A tab's pin bits dropped; it stays where it is in the row, so a pair
    /// taken out together keeps its order (see unpin, undoMove).
    func clearPin(_ tab: Tab) {
        if editingPin == tab.id { editingPin = nil }
        if tab.everywhere, let id = tab.pinID {
            // One every space shows: out of them all, as unpinning in one
            // window is out of every window.
            tab.everywhere = false
            Pins.setShared(Pins.shared(profileID).filter { $0.id != id }, from: self)
            for space in Array(parked.keys) { pinsChanged(in: space) }
        }
        tab.pin = nil
        tab.listed = false
        tab.pinFolder = nil
        tab.home = nil
        tab.pinID = nil
        tab.pinTitle = nil
    }

    // MARK: - carried onto the pins, and off them

    /// Whether a tab carried onto the pins may become one there. Not a
    /// private tab (see pin). A page in Split View only when the whole
    /// split can go, pinned together: one half pinned would undo the pair
    /// under the hand.
    func pinsByDrag(_ tab: Tab) -> Bool {
        tab.pin == nil && !tab.shy && (split(for: tab) == nil || pinnableSplit(tab) != nil)
            && tabs.contains { $0.id == tab.id }
    }

    /// The place a tab let go at `proposed` among the squares (or, with
    /// `listed`, the pinned rows) would really take: past the pins every
    /// space shows, which keep the head of the block (see keepBlocks) — and
    /// a shared pin among them — and never past the end. With Favorites on,
    /// one from outside the squares is among the shared ones (pinDropped).
    func pinSlot(_ tab: Tab, listed: Bool, proposed: Int) -> Int {
        let tier = tabs.filter { $0.pin != nil && $0.listed == listed && $0.id != tab.id }
        let shared = prefs.showsSharedPins ? tier.prefix(while: \.everywhere).count : 0
        let joins = tab.everywhere || (!listed && prefs.sharesSquares && (tab.pin == nil || tab.listed))
        let low = joins ? 0 : shared
        let high = joins ? shared : tier.count
        return min(max(proposed, low), high)
    }

    /// A tab carried onto the pins and let go there (Arc's drag): pinned as
    /// Pin Tab pins it — its page, its web view and its place in history
    /// kept — then put at `slot` among the squares, or with `listed` among
    /// the pinned rows. A pin of the other kind carried there changes kind,
    /// as Show as Row does. The pin is this space's own, as Pin Tab makes
    /// it; with pins in every space on, it lands after the shared ones.
    /// With Favorites on, one carried into the squares from outside them is
    /// a favourite, as in Arc: in every space, where it was let go. A row
    /// of this space's made one that way is its own row again with ⌘Z.
    @discardableResult
    func pinDropped(_ tab: Tab, listed: Bool, at slot: Int) -> Bool {
        guard tab.pin != nil, tab.listed, !listed, prefs.sharesSquares else { return dropped(tab, listed: listed, at: slot) }
        var taken = false
        undoableMove { taken = dropped(tab, listed: listed, at: slot) }
        return taken
    }

    private func dropped(_ tab: Tab, listed: Bool, at slot: Int) -> Bool {
        // A split goes among the rows, whole, never into the squares.
        if !listed, split(for: tab) != nil { return false }
        var arrived = false
        if tab.pin == nil {
            guard pinsByDrag(tab) else { return false }
            // The squares as asked: Pin's rows with Favorites on are for Pin.
            if listed { pin(tab, listed: true) } else { pin(tab, listed: false, keepingSplit: false) }
            guard tab.pin != nil else { return false }
            arrived = true
        } else if tab.listed != listed {
            setListed(tab, listed)
            arrived = true
        }
        if arrived, !listed { favour(tab) }
        let at = pinSlot(tab, listed: listed, proposed: slot)
        // A split pinned whole lands as one, its pages in their order.
        let moving = pinnedPair(of: tab).map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } } ?? [tab]
        let carried = Set(moving.map(\.id))
        let pins = tabs.filter { $0.pin != nil }
        var tier = pins.filter { $0.listed == listed && !carried.contains($0.id) }
        tier.insert(contentsOf: moving, at: min(at, tier.count))
        let squares = listed ? pins.filter { !$0.listed } : tier
        let rows = listed ? tier : pins.filter(\.listed)
        let row = squares + rows + tabs.filter { $0.pin == nil }
        if !row.elementsEqual(tabs, by: { $0.id == $1.id }) { tabs = row }
        writeSession(now: true)
        return true
    }

    /// A pin carried out among the tabs and let go there: unpinned as Unpin
    /// unpins it — a pin every space shows leaves them all, as it does from
    /// the menu — and put at `slot` among the tabs in no group, or into
    /// `group`. The page stays as it is.
    @discardableResult
    func unpinDropped(_ tab: Tab, at slot: Int, group: UUID? = nil) -> Bool {
        guard tab.pin != nil, tabs.contains(where: { $0.id == tab.id }) else { return false }
        // A split pinned whole comes out whole, still a split: the last page
        // first, as each goes to the head of the tabs.
        let together = pinnedPair(of: tab).map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } }
        if let together {
            for member in together.reversed() { unpin(member, keepingSplit: true) }
        } else {
            unpin(tab)
        }
        let lead = together?.first ?? tab
        if let group, prefs.usesTabGroups, tabGroups.contains(where: { $0.id == group }) {
            move(lead, toGroup: group)
        } else if prefs.usesTabGroups {
            let peers = tabs(in: nil).filter(standsInRow)
            move(lead, within: nil, to: min(max(0, slot), peers.count - 1))
        } else {
            moveDisplayedTab(lead, to: min(pinnedCount + max(0, slot), displayedTabs.count - 1))
        }
        writeSession(now: true)
        return true
    }

    // MARK: - the address, in the tab itself

    /// Clicking the tab you are already on turns it into the address, short
    /// form, ready to be changed.
    @Published private(set) var editingTab: Tab.ID?
    @Published var tabDraft = ""
    /// Set while that field is being used to name the tab rather than to go
    /// somewhere: the same field, the same keys, a different thing at the end.
    @Published private(set) var renamingTab = false
    /// And while it names the tab's split (beginSplitRename).
    private(set) var renamingSplit = false
    /// What the field in the tab offers as you type, as ⌘L's does (#534),
    /// and the row the arrow keys are on.
    @Published private(set) var tabOffers: [Suggestion] = []
    @Published private(set) var tabPicked: Int?
    /// The address the edit began with: nothing is offered for that.
    private var tabOriginal = ""
    /// What is typed there with its ending, and the row's own address, where
    /// Return goes while the field still says exactly that (see endingPlace).
    private var tabFinished: (text: String, place: URL)?
    /// Whether this edit brings the site card under the field: not for a
    /// click with Settings › "Clicking the tab you're on edits its address
    /// only" on; always for Site Settings… (SiteCardPanel.follow).
    private(set) var tabEditCard = true

    /// A click on the tab you're on does nothing: Settings' switch is on and
    /// the address bar it needs is in sight. Not in the column of icons,
    /// which has no address bar (Side.swift draws it with the titles).
    var clickKeepsTabName: Bool { prefs.tabClickKeepsName && prefs.addressLine && !layout.iconColumn }

    /// A click on the tab you're on renames it (Settings › Tabs › Double
    /// click to rename). Ahead of keeping the name: the two can't both answer
    /// the click.
    var clickRenamesTab: Bool { prefs.tabClickRenames && !layout.iconColumn }

    /// `card`: nil for a click on the tab, which follows the setting.
    func beginTabEdit(_ tab: Tab, card: Bool? = nil) {
        if card == nil, clickRenamesTab, renamesInPlace(tab) {
            beginTabRename(tab)
            return
        }
        // A click, with the address already in sight in its bar: the tab
        // keeps its name (Settings › Tabs › Clicking the tab you're on keeps
        // its name). Site Settings… and ⌘L still open it.
        if card == nil, clickKeepsTabName { return }
        // The column of icons has no row to type in: the field over the
        // page, with the address in it, as ⌘L brings it.
        guard let url = tab.shownURL, !layout.iconColumn else {
            edit()
            return
        }
        // One overlay at a time (see `sole`).
        guard sole(.tabField) else { return }
        renamingTab = false
        renamingSplit = false
        tabDraft = Address.editable(url)
        tabOriginal = tabDraft
        tabFinished = nil
        tabOffers = []
        tabPicked = nil
        tabEditCard = card ?? !prefs.tabClickAddressOnly
        editingTab = tab.id
    }

    /// Typed into the field in the tab: its list, and the rest of the
    /// address the field completes to, if any.
    func tabTyped(_ text: String) -> String? {
        tabPicked = nil
        tabFinished = nil
        let words = text.trimmingCharacters(in: .whitespaces)
        guard editingTab != nil, !renamingTab, !words.isEmpty, text != tabOriginal else {
            tabOffers = []
            return nil
        }
        let (offers, ending, place) = placeOffers(for: text)
        tabOffers = offers
        if let ending, let place { tabFinished = (text + ending, place) }
        return ending
    }

    /// ↓ and ↑ in the tab's field, off either end and back to what was typed.
    func walkTab(_ step: Int) {
        guard !tabOffers.isEmpty else { return }
        switch tabPicked {
        case nil: tabPicked = step > 0 ? 0 : tabOffers.count - 1
        case let here?:
            let next = here + step
            tabPicked = (next < 0 || next >= tabOffers.count) ? nil : next
        }
    }

    /// A row of the tab's list, clicked or walked to and Return pressed.
    func takeTabOffer(_ offer: Suggestion) {
        guard let id = editingTab, let tab = tabs.first(where: { $0.id == id }) else { return }
        cancelTabEdit()
        if case .command(let command) = offer.kind, command.address == nil {
            command.run(on: self)
        } else if let open = offer.tab, let other = tabs.first(where: { $0.id == open }) {
            select(other)
        } else {
            tab.go(to: offer.url)
        }
    }

    /// Rename. The name the tab is wearing arrives selected, so typing
    /// replaces it; emptying the field gives the page its own title back.
    func beginTabRename(_ tab: Tab) {
        // Its row shows the split's name, not its own.
        if split(for: tab)?.name != nil { return beginSplitRename(tab) }
        // A pinned square or the column of icons has no title to type
        // over: the field never came, and the edit stayed open, unseen,
        // until Escape (#1354). The name is asked for in a small sheet, as
        // a bookmark's is.
        guard renamesInPlace(tab) else {
            cancelTabEdit()
            let shown = tab.label
            Ask.name("Rename Tab", detail: "Without a name, the tab shows its page's title.",
                     placeholder: tab.title, initial: shown, confirm: "Rename", empty: true) { [weak self, weak tab] typed in
                guard let self, let tab else { return }
                // Rename pressed on the title as it came: still no name (see commitTabEdit).
                if tab.name == nil, typed == shown.trimmingCharacters(in: .whitespacesAndNewlines) { return }
                tab.name = typed.isEmpty ? nil : typed
                self.writeSession(now: true)
            }
            return
        }
        guard sole(.tabField) else { return }
        renamingTab = true
        renamingSplit = false
        tabDraft = tab.label
        tabOriginal = tab.label
        editingTab = tab.id
    }

    /// Pinned split › Rename Split…: the name its row wears in place of its
    /// pages' titles, in the field Rename has, on the split's first line.
    /// Emptied, the titles are back.
    func beginSplitRename(_ tab: Tab) {
        guard let pair = split(for: tab), let first = tabs.first(where: { $0.id == pair.left }) else { return }
        guard renamesInPlace(first) else {
            cancelTabEdit()
            Ask.name("Rename Split", detail: "Without a name, it shows its pages' titles.",
                     placeholder: "Name", initial: pair.name ?? "", confirm: "Rename", empty: true) { [weak self] typed in
                self?.rename(split: pair.id, to: typed)
            }
            return
        }
        guard sole(.tabField) else { return }
        renamingSplit = true
        renamingTab = true
        tabDraft = pair.name ?? ""
        tabOriginal = tabDraft
        editingTab = first.id
    }

    /// Kept at once, for its pins in the other windows and on other Macs.
    func rename(split id: TabSplit.ID, to typed: String) {
        guard let at = splits.firstIndex(where: { $0.id == id }) else { return }
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        splits[at].name = name.isEmpty ? nil : name
        writeSession(now: true)
    }

    /// Whether the tab is drawn with its title, where Rename can be typed:
    /// a row of the column, or a tab across the top. Not a pinned square,
    /// nor any tab in the column of icons.
    func renamesInPlace(_ tab: Tab) -> Bool {
        guard sidebar else { return true }
        if layout.iconColumn { return false }
        return tab.pin == nil || (tab.listed && layout.showsPinRows)
    }

    /// `aside`: ⌘Return, as in ⌘L's field: the place opens in a new tab and
    /// the tab being edited keeps its page, behind unless `front` (⇧⌘Return)
    /// (#1100).
    func commitTabEdit(address: URL? = nil, aside: Bool = false, front: Bool = false) {
        guard let id = editingTab, let tab = tabs.first(where: { $0.id == id }) else { return }
        if renamingTab {
            guard address == nil else { return }
            let typed = tabDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if renamingSplit {
                let pair = split(for: tab)?.id
                cancelTabEdit()
                if let pair { rename(split: pair, to: typed) }
                return
            }
            // A tab with no name of its own, its page's title left as it
            // was: still no name, so it goes on following its page (#1354 —
            // an edit ended before anything was typed kept the title it was
            // showing as the tab's name for good).
            if tab.name == nil, typed == tabOriginal.trimmingCharacters(in: .whitespacesAndNewlines) {
                cancelTabEdit()
                return
            }
            tab.name = typed.isEmpty ? nil : typed
            cancelTabEdit()
            writeSession(now: true)
            return
        }
        if address == nil, tabPicked == nil, tabOffers.first?.links != nil { tabPicked = 0; return }
        if address == nil, let picked = tabPicked, tabOffers.indices.contains(picked) {
            let offer = tabOffers[picked]
            if aside, offer.tab == nil, !offer.kind.isCommand || offer.newDocument != nil {
                cancelTabEdit()
                open(offer.url, foreground: front, from: tab, mayWait: true)
                return
            }
            takeTabOffer(offer)
            return
        }
        let finished = tabFinished.flatMap { $0.text == tabDraft ? $0.place : nil }
        guard let url = address ?? finished ?? destination(for: tabDraft) else {
            // Stay put and say so, rather than quietly throwing the edit away.
            refusals += 1
            return
        }
        editingTab = nil
        tabOffers = []
        tabPicked = nil
        if aside {
            tabDraft = ""
            open(url, foreground: front, from: tab, mayWait: true)
            return
        }
        tab.go(to: url)
    }

    func cancelTabEdit() {
        editingTab = nil
        renamingTab = false
        renamingSplit = false
        tabDraft = ""
        tabOffers = []
        tabPicked = nil
    }

    /// A click somewhere else — the page, the column below, the rest of the
    /// strip — while a tab's address or name is being edited in the tab: what
    /// was typed is kept, as Return keeps it. An address left as it was loads
    /// nothing again, and a field left empty is let go.
    /// The same, from the field made for `tab`'s edit: nothing once
    /// another tab's edit has begun.
    func finishTabEdit(of tab: Tab.ID?) {
        guard editingTab == tab else { return }
        finishTabEdit()
    }

    func finishTabEdit() {
        guard let id = editingTab, let tab = tabs.first(where: { $0.id == id }) else { return }
        if renamingTab {
            commitTabEdit()
            return
        }
        let draft = tabDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if draft.isEmpty || tab.address.map({ Address.editable($0) == draft }) == true
            || destination(for: draft) == nil || tabOffers.first?.links != nil {
            cancelTabEdit()
            return
        }
        commitTabEdit()
    }

    // MARK: - saying so

    /// A line that rises from the bottom, says one thing, and leaves.
    @Published private(set) var said: SaidLines.Line?
    /// That one and the ones waiting for it (SaidLines.swift).
    private var lines = SaidLines()
    var announcement: String? { said?.text }
    /// The file a "Saved …" line is about: clicked, the line shows it in
    /// the Finder, and it stays long enough to be clicked.
    var announcedFile: URL? { said?.file }
    /// The tab an "Opened in a new tab" line is about: clicked, the line
    /// goes to it, as Arc's does, and it stays long enough to be clicked.
    var announcedTab: Tab.ID? { said?.tab }
    /// The window a "Pop-up blocked" line is about, and the tab that asked:
    /// clicked, the line opens it as the tab's sign would (PopUnders.swift).
    var announcedPopup: (tab: Tab.ID, popup: BlockedPopup)? { said?.popup }
    /// The plan of a coding agent's a line says was carried out, or a space
    /// moved to this profile: Undo on the line takes it back (PlanUndo,
    /// SpaceMove).
    var announcedPlan: UUID? { said?.plan }
    /// "Always open notion.so in Work?", after a tab was moved there (see
    /// SpaceRoutes.offer).
    @Published var ruleOffer: RuleOffer?
    /// Downloads while they happen (see Fetching.swift).
    let fetches = Shared.fetches
    /// Where and when the pointer last went down in this window, in the
    /// top-left points SwiftUI's frames are in (ContentView.watchKeys): where
    /// a download's flight sets off from (DownloadFlight.swift), and a peek
    /// comes out of (PeekOrigin).
    var lastPress: (at: CGPoint, time: CFTimeInterval)?
    /// A new download's file on its way to the downloads button.
    @Published var flight: DownloadTrip?
    /// The tab at the window's edge a flight lands in, the column folded away.
    @Published var downloadsEdge = false
    /// The downloads button's pulse: as a download begins, or, after a
    /// flight, as it lands.
    @Published var doorBeat = 0
    /// The downloads button this window shows, for a flight to aim at.
    let doorSpot = DoorSpot()

    /// The page the copy keys are about: a peek, while it is over the page
    /// (#2062), else the tab in front.
    var tabInFront: Tab? { (peekInFront ? peekTab : nil) ?? active }

    /// Where addresses are copied to: the Mac's clipboard, or a pasteboard
    /// of the bench's own once a probe asks for it (`copyaddress`), so the
    /// ⇧⌘C it presses never touches what the person copied. Only ever used on the main
    /// thread; not isolated to it so it can be a parameter's default.
    nonisolated(unsafe) static var addressBoard: NSPasteboard = .general

    /// ⇧⌘C and Tabs › Copy Address. With several tabs picked in the column
    /// (⌘- or ⇧-click), each one's address, as their right-click menu's Copy
    /// Addresses: the tab you're on only if it is one of them, and a peek in
    /// front first, as Reload Page has it (#1386). Otherwise the page in
    /// front's.
    func copyAddressOrPicked(to board: NSPasteboard = Browser.addressBoard) {
        if copiesPicked { copySelectedTabLinks(to: board) } else { copyAddress(to: board) }
    }

    /// Whether ⇧⌘C has anything to copy: the menu's item is off otherwise.
    var canCopyAddress: Bool {
        copiesPicked ? selectedTabLinkCount > 0 : active?.isWeb ?? false
    }

    private var copiesPicked: Bool {
        !(peekInFront && peekTab != nil) && visibleSelectedTabCount > 1
    }

    /// The address, in the clipboard, and a line that says as much. From a
    /// tab's right-click menu, that tab's, which stays where it is (#2061).
    func copyAddress(of tab: Tab? = nil, to board: NSPasteboard = Browser.addressBoard) {
        guard let url = (tab ?? tabInFront)?.address else { return }
        board.clearContents()
        board.setString(url.absoluteString, forType: .string)
        announce("Address copied")
    }

    /// Edit › Paste and Match Style: the clipboard as plain text, in the
    /// field or page being typed in (idea 814), as ⇧⌘V there already does.
    static func pasteMatchingStyle() {
        NSApp.sendAction(#selector(NSTextView.pasteAsPlainText(_:)), to: nil, from: nil)
    }

    /// ⌥⇧⌘C. The address without its tracking parameters (CleanLink).
    func copyCleanLink(of tab: Tab? = nil) {
        guard let url = (tab ?? tabInFront)?.address else { return }
        CleanLink.copy(url)
        say("Clean link copied", of: tab)
    }

    /// For pasting into notes and messages that read Markdown: a title that
    /// links, not a bare address to explain in your own words.
    func copyMarkdownLink(of tab: Tab? = nil) {
        guard let tab = tab ?? tabInFront, let url = tab.address else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Browser.markdownLink(tab.label, url), forType: .string)
        announce("Link copied")
    }

    /// A page as a Markdown link, its title the text. A backslash first, so
    /// the ones added next aren't doubled; then both brackets, either of
    /// which would end or break the link's text.
    static func markdownLink(_ title: String, _ url: URL) -> String {
        let text = title
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
        return "[\(text)](\(url.absoluteString))"
    }

    /// `announce`, where the page is: a small window's says it at its own
    /// foot, since this window is behind it or on no screen.
    private func say(_ text: String, of tab: Tab?, about: String? = nil) {
        if let little = tab.flatMap({ LittleWindow.holding($0.id) }) { little.say(text) } else { announce(text, about: about) }
    }

    /// Up at once, or after the line that is up has been read (SaidLines).
    /// `about`: what it says something of, for a line that says how a thing
    /// stands now to take the place of the one that said how it stood.
    /// `undo`: something ⌘Z brings back whole, said with its key while the
    /// key does that. `stay`: longer than it would be, for a line to be read
    /// rather than glanced at.
    /// `going`: what the words that go to `tab` say.
    func announce(_ text: String, file: URL? = nil, tab: Tab.ID? = nil, going: String = "Go to tab",
                  popup: (tab: Tab.ID, popup: BlockedPopup)? = nil, plan: UUID? = nil,
                  about: String? = nil, undo: Bool = false, stay: TimeInterval? = nil) {
        let undo = undo && prefs.undoReopensTab && canUndoClose
        // A line that can be clicked, or names a key to press, stays long
        // enough to reach: a file's longest, as its name is read first.
        // Longer still for one that undoes what you just said yes to: the row
        // it changed is looked over first.
        let stay = stay ?? (plan != nil ? 8 : file != nil ? 4 : tab != nil || popup != nil || undo ? 3 : 1.7)
        let line = SaidLines.Line(text: undo ? SaidLines.naming(Browser.undoKey, after: text) : text,
                                  about: undo ? Browser.undoing : about,
                                  file: file, tab: tab, going: going, popup: popup, plan: plan, stay: stay)
        tell { $0.say(line, at: $1) }
    }

    /// A change to the lines, and the clock set for the next one.
    private func tell(_ change: (inout SaidLines, TimeInterval) -> Void) {
        change(&lines, CACurrentMediaTime())
        // One that only joins the wait draws nothing again.
        if said?.id != lines.up?.id { said = lines.up }
        hush?.cancel()
        hush = nil
        guard let next = lines.next else { return }
        let work = DispatchWorkItem { [weak self] in self?.tell { $0.turn(at: $1) } }
        hush = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, next - CACurrentMediaTime()), execute: work)
    }

    /// Undo on the line that says a plan was carried out: what ⌘Z does.
    func undoAnnounced() {
        guard announcesPlan else { return }
        let moved = announcedPlan == SpaceMove.last?.id
        letGoSaid()
        if moved { SpaceMove.undo(in: self) } else { undoPlan() }
    }

    /// Whether that line has an Undo.
    var announcesPlan: Bool {
        guard let id = announcedPlan else { return false }
        return id == lastPlan?.id && canUndoPlan || id == SpaceMove.last?.id && SpaceMove.canUndo(in: self)
    }

    /// A line no longer true, taken down if it is still up or waiting.
    func takeBack(_ text: String) {
        tell { $0.takeBack(at: $1) { $0.text == text } }
    }

    /// The same for whatever was last said of something (`about`).
    func takeBack(about: String) {
        tell { $0.takeBack(at: $1) { $0.about == about } }
    }

    /// The line up now has been clicked, its job done.
    private func letGoSaid() {
        guard let id = said?.id else { return }
        tell { $0.takeBack(at: $1) { $0.id == id } }
    }

    /// The "Opened in a new tab" line, clicked: the tab it is about, in
    /// front, and the line gone, its job done. A tab closed or moved to
    /// another window since is left alone.
    func goToAnnounced() {
        guard let id = announcedTab, let tab = tabs.first(where: { $0.id == id }) else { return }
        letGoSaid()
        select(tab)
    }

    /// The "Pop-up blocked" line, clicked: the window opened as from the
    /// tab's sign, and the line gone. One the sign already opened, or a tab
    /// gone since, is left alone.
    func openAnnouncedPopup() {
        guard let announced = announcedPopup, let tab = tabs.first(where: { $0.id == announced.tab }),
              tab.blockedPopups.contains(where: { $0.id == announced.popup.id }) else { return }
        letGoSaid()
        openBlocked(announced.popup, from: tab)
    }

    /// The names extensions asked their downloads to be saved under.
    var namedDownloads: [URL: String] = [:]
    /// The page each view last loaded again after WebKit handed it an empty
    /// answer (see decidePolicyFor response), so it is asked for only once.
    private var emptyAnswerRetried: [ObjectIdentifier: URL] = [:]

    /// Tabs you closed, newest last, so ⌘⇧T can put them back where they were
    /// and the History menu can offer them by name.
    @Published private(set) var ghosts: [Ghost] = []

    /// The close ⌘Z may undo (Settings › Tabs › ⌘Z reopens a closed tab):
    /// one only, and only while it is still the last thing done. Any key or
    /// click after it lets it go (ContentView.take, watchKeys); so does the
    /// row or the tab in front changing some other way, a swipe or a page
    /// opening a tab of its own, which `scene` catches. One for the whole
    /// app: a close in one window, then something done in another, isn't
    /// the last thing done any more.
    struct LastClose {
        weak var browser: Browser?
        let ghost: Ghost.ID
        /// The row and the tab in front just after the close, read once it
        /// has settled.
        var scene: [Tab.ID]?
    }
    static var lastClose: LastClose? {
        // Undone, or something else done since: a line that offers ⌘Z for
        // it is no longer true.
        didSet {
            guard let was = oldValue, was.ghost != lastClose?.ghost else { return }
            was.browser?.takeBack(about: undoing)
        }
    }
    /// The coding agent's plan carried out last in this window (PlanUndo),
    /// and whether nothing has been pressed or clicked since.
    var lastPlan: PlanUndo?
    static var planJustDone = false

    /// What `LastClose.scene` compares: the tab in front, then the row.
    private var closeScene: [Tab.ID] { [activeID].compactMap { $0 } + tabs.map(\.id) }

    /// Whether ⌘Z brings back a close: the one made last here, with nothing
    /// done since, not even a window closed.
    var canUndoClose: Bool {
        guard let last = Browser.lastClose, last.browser === self, let ghost = ghosts.last, ghost.id == last.ghost,
              (Browsers.lastClosedAt ?? .distantPast) <= ghost.at else { return false }
        return last.scene == nil || last.scene == closeScene
    }

    /// ⌘Z, just after a close: what ⇧⌘T would bring back, once.
    func undoClose() {
        Browser.lastClose = nil
        // A pin its row's cross took away comes back a pin, asleep where it
        // stood, not a tab in front (RemovePin.swift).
        if let removed = Browser.removedPin, let ghost = ghosts.last, ghost.id == removed.ghost {
            Browser.removedPin = nil
            ghosts.removeAll { $0.id == ghost.id }
            archive.remove(pages: [ghost.url])
            putBack(removed, ghost: ghost)
            return
        }
        reopen()
    }

    /// Groups gone with their last tab, or with Close Group, kept while a
    /// tab they held can still come back with ⌘⇧T: the first one back brings
    /// its group back too, named as it was and where it was among the others.
    private var closedGroups: [UUID: (group: TabGroup, at: Int)] = [:]

    enum CloseKind {
        case clear, group, tabs
    }

    struct Ghost: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        let title: String
        let index: Int
        let groupID: UUID?
        /// The signed-out space whose history its visits went to, or nil for
        /// its profile's (see history(of:)): which Clear History takes it.
        let space: UUID?
        /// When it was closed, to weigh against a window closed since.
        var at = Date()
        /// The other page of the pair it was in, and the edge of that page
        /// it was at: ⇧⌘T puts it back beside it, while that page is alone.
        var partner: Tab.ID? = nil
        var edge = TabSplit.Edge.right
        /// The tab it was, so a pair closed together finds its other half
        /// again when both come back (see reopen(batch:)).
        var was: Tab.ID? = nil
        /// The bulk close it went with: one ⇧⌘T brings back the whole of it.
        var batch: UUID? = nil
        var kind: CloseKind = .clear
        /// The tab you were on, which comes back in front.
        var front = false
        /// Silenced by hand when it closed, so it comes back the same way.
        var muted = false
        /// The page's own history when it closed (Tab.keepsake): ⇧⌘T puts
        /// it back with Back, Forward and where it was scrolled to, as Safari
        /// and Chrome do. Held only here, gone with the ghost.
        var keepsake: Keepsake? = nil
        /// The name you gave the tab: ⇧⌘T brings it back named, and the
        /// closed list calls it what its tab did.
        var name: String? = nil
        /// It closed by itself, its link handed to another app: back, it
        /// doesn't hand it over again (LeftoverTabs.swift).
        var left = false

        var label: String { name ?? (title.isEmpty ? Address.pretty(url) : title) }
    }

    /// WebKit's interactionState is opaque; boxed so a Ghost still compares.
    struct Keepsake: Equatable {
        let state: Any
        static func == (a: Keepsake, b: Keepsake) -> Bool { (a.state as AnyObject) === (b.state as AnyObject) }
    }

    /// The bulk close under way, whose tabs are remembered
    /// together (see closingTogether).
    private var batching: (id: UUID, kind: CloseKind)?
    /// The last Clear, and the empty tab it left in front: an undo takes
    /// that tab away again while it is still empty.
    private var lastClear: (batch: UUID, blank: Tab.ID?)?

    private var bag = Set<AnyCancellable>()
    /// How many things the window itself listens to: the same however many
    /// tabs have come and gone (see listen(to:)).
    var listeningCount: Int { bag.count }
    /// The minute-by-minute look for tabs to put to sleep, and the ear for
    /// macOS saying memory is short. See Sleep.swift.
    var dozing: Timer?
    var pressure: DispatchSourceMemoryPressure?
    /// The tabs waiting their turn to sleep, each with whether it still
    /// should, and whether one is on its way there now (sleepInTurn).
    var sleepLine: [(tab: Tab, wanted: (Tab) -> Bool)] = []
    var sleepLineMoves = false
    /// Downloads still under way. See `keep(_:)`.
    var downloading: [WKDownload] = []
    /// alert(), confirm() and prompt() from tabs that weren't in front,
    /// waiting for them to be (see Dialogs.swift).
    var heldDialogs: [Tab.ID: [HeldQuestion]] = [:]
    /// Questions asked by a page of the pair on screen, each drawn over its
    /// own page, oldest first (see Dialogs.swift).
    @Published var paneQuestions: [PaneQuestion] = []
    /// Sites asking a tab for a client certificate, and the tabs whose page
    /// you refused one (see ClientCertificates.swift).
    var certificateAsks: [CertificateAsk] = []
    var certificateDeclined: Set<Tab.ID> = []
    /// What handOff decided, in a test run, for the bench.
    static var handedOff: [String] = []
    /// Downloads from private tabs, which the Downloads list never shows.
    var unlisted: Set<ObjectIdentifier> = []
    /// The Chrome Web Store's pages, told when installs come and go. See StoreRelay.swift.
    var storeWatch: AnyCancellable?
    private var hush: DispatchWorkItem?
    private var zoomShown = 100
    private var remembering = false
    /// Spaces (see Spaces.swift): every one, the one on screen, and the
    /// rows of tabs of the others.
    /// The window's profile's spaces only: another profile's never show
    /// here (see Profiles.swift).
    @Published var spaces: [Space] {
        didSet {
            lookDraft.listChanged(spaces)
            wearSpaceAppearance()
        }
    }
    /// A drag on a space's colour picker, step by step (LookDraft).
    let lookDraft = LookDraft()
    /// The profile this window is in, for its whole life: its spaces, its
    /// sign-ins, its history and bookmarks.
    let profileID: UUID
    @Published var spaceID = Space.firstID {
        didSet { wearSpaceAppearance() }
    }
    /// The space on its way in while its rows slide into place, before the
    /// column takes it (SpaceSwipe.bring): drawn in the place beside this one.
    var spaceComing: UUID? {
        didSet { if let spaceComing, spaceComing != oldValue { blankAhead(spaceComing) } }
    }
    /// The space a click or ⌃1–⌃9 is on its way to (goToSpace), from the
    /// moment it is asked for: the wash and the space buttons follow it at
    /// once, where spaceID comes only once the rows stand still, up to most
    /// of a second later. Published, unlike spaceComing, which a swipe sets
    /// at every step; this changes once a switch.
    @Published var spaceHeading: UUID? {
        didSet { wearSpaceAppearance() }
    }
    /// The appearance the window was last given for its space (see
    /// wearSpaceAppearance): Auto until a space asks for another.
    var woreAppearance = SpaceAppearance.auto
    /// The space this window was just brought to from another profile's
    /// window (OneWindow.join), and when: arriving there is a change of
    /// profile, not of space, so its name isn't put up as a switch's is —
    /// the profile's badge says whose it is (idea 1114).
    var quietArrival: (space: UUID, at: Date)?
    func arrivedQuietly(at space: UUID) -> Bool {
        guard let quiet = quietArrival, quiet.space == space else { return false }
        return Date().timeIntervalSince(quiet.at) < 1
    }
    /// Where it lies in the map, in pages from this space: next to the
    /// space it came from, wherever it is among the spaces (mapSlot).
    var comingSlot = 0
    /// Its page, or its pair, in front already in place of this space's
    /// (SplitStage). Kept apart, for the stage alone: unpublished, the stage
    /// was drawn again only when something else changed, and Search's own
    /// pages, an empty tab and a pair, which SwiftUI draws there, came with
    /// the space, most of a second after its rows (#358). Published by the
    /// browser, it would draw the whole window again halfway through every
    /// slide.
    let ahead = PageAhead()
    /// The page in front of the space on its way in: the one focused, for a pair.
    var pageAhead: Tab? {
        get { ahead.shown?.front }
        set { ahead.show(newValue.map { PageAhead.Shown(front: $0, tabs: [$0], split: nil) }) }
    }
    /// The key each loose row of the column is drawn under (see rowKey).
    var rowKeys: [Tab.ID: Int] = [:]
    var lastRowKey = 0
    var parked: [UUID: Parked] = [:]
    /// The space whose row has the pages of the pins every space shows (see
    /// pinPages): the one on screen, or, while that is a space with its own
    /// sign-ins, the last that wasn't. In memory only: a launch starts from
    /// what each space's row had.
    var sharedPinOwner: UUID?
    /// The pin in front here only because it was in the space you came from:
    /// the space keeps its own tab beside it, and is left on that one.
    var carried: CarriedPins?
    /// How far the column's rows have followed two fingers sideways, and
    /// whether the card for a new space stands in for them (see SpaceSwipe).
    /// The distance changes with every event of the swipe, so it is kept
    /// apart, for the views that move with it alone (SwipeShift): published
    /// here, each event drew the whole window again, every row and the menu
    /// bar with it. Which way it goes, which decides whether a neighbour's
    /// rows are drawn, is kept apart too (SwipeSide).
    let spaceSwipeOffset = SwipeOffset()
    let swipeSide = SwipeSide()
    /// The two pages the swipe has in sight (SwipeBlend), and how far it is
    /// from the one to the other (SwipeToward): the window's colour and the
    /// mark on the space buttons go with the rows.
    let swipeBlend = SwipeBlend()
    let swipeToward = SwipeToward()
    /// Whether the swipe under way carries the colour with it (swipeShown);
    /// nil while the rows stand still.
    var swipeColours: Bool?
    /// How far a stroke past the last space has come toward the card for
    /// a new one, for its disc alone (CardDisc).
    let cardPull = CardPull()
    /// Told when a space is drawn out of its order in the map (comingSlot).
    let mapDrawn = SwipeSide()
    /// Told as the window comes on screen, for the other profiles' spaces
    /// drawn beside its first and last (neighbour) to be drawn again as
    /// their windows have them now.
    let besideDrawn = SwipeSide()
    /// How far the column's rows are scrolled, in which space, and how far
    /// down the map draws each space's, its tab in front in the middle
    /// (SideBar.mapPage).
    var columnScrolled: (space: UUID, y: CGFloat)?
    var mapScrolled: [UUID: CGFloat] = [:]
    /// What the map was last told of the column's scroll (mapScroll).
    var mapDrew: (fits: Bool, scrolled: CGFloat?) = (true, nil)

    /// Where the map draws this space's rows scrolled to: as the column is,
    /// unless that is where it would draw them anyway, its tab in front in
    /// the middle, as it is once the space has come. Told every time, its
    /// rows in sight were all made again as a swipe set off.
    func mapScroll(fits: Bool) -> CGFloat? {
        let scrolled = fits ? 0 : columnScrolled.flatMap { $0.space == spaceID ? $0.y : nil }
        guard let scrolled, abs(scrolled - (mapScrolled[spaceID] ?? scrolled)) >= 0.5 else { return nil }
        return scrolled
    }
    var spaceSwipe: CGFloat {
        get { spaceSwipeOffset.value }
        set {
            spaceSwipeOffset.value = newValue
            // The rows back in their place, or past it: no sight of it left.
            if newValue <= 0, librarySlide.place == .moving { placeLibrary(.away) }
            let side = newValue > 0 ? 1 : newValue < 0 ? -1 : 0
            if side != swipeSide.value { swipeSide.value = side }
            swipeShown()
        }
    }
    /// The card for a new space. One overlay at a time (see `sole`); under
    /// Welcome it comes as it did, the swipe that brings it being over.
    @Published var makingSpace = false {
        didSet {
            if makingSpace, !oldValue { sole(.newSpace) }
            wearSpaceAppearance()
        }
    }
    /// A tab being sent into the Space being made from its context menu.
    var afterSpaceCreated: ((Space) -> Void)?
    /// A link's page, peeked at over this one (see Peek.swift).
    @Published var peekTab: Tab?
    /// Where the peek was asked for, which it comes out of and goes back to.
    var peekOrigin = PeekOrigin()
    /// How far two fingers spreading on the peek are towards opening it as a
    /// tab, 0 to 1 (see PageView.magnify): the panel grows with it.
    @Published var peekPinch: CGFloat = 0
    /// The peek kept and on its way to being the tab: the place it grows to
    /// (see keepPeek). None while it is only looked at.
    @Published var peekGrowth: PeekGrowth?
    /// The tab the peek was opened from, which wears the peek's icon while
    /// it is up (see PeekBadge).
    @Published var peekFrom: UUID?
    /// The peeks waiting on tabs of their own while another tab's is the one
    /// above, by the tab each was opened from (see Browser.switchPeeks).
    /// Never the tab in `peekFrom`.
    @Published var parkedPeeks: [Tab.ID: ParkedPeek] = [:]
    /// The peek last seen in front: once it isn't, it counts as left from
    /// then, as a tab does, for the sleep timer (see followPeek).
    var peekSeen: Tab.ID?
    /// Which way the last change of space went: 1 to the next, -1 back.
    /// Read by the space's icon as the space changes (SpaceDot), which draws
    /// it again then anyway. Published, it drew the whole window again as a
    /// slide began, the page and the toolbar too, before anything moved.
    var spaceStep = 1

    // MARK: - beginning and ending

    /// In SwiftUI's own window rather than one made for it (see Windows.swift).
    var inScene = false
    /// Its window, once it has one.
    weak var window: NSWindow? {
        didSet {
            if window != nil { shut = false }
            applyWindowLevel()
            // A window of its own: it has no appearance of its own yet, nor
            // anything left watching the one before (appLeft).
            if window !== oldValue {
                woreAppearance = .auto
                stopAwayWatch()
                windowWasParked = window.map(Self.parked) ?? false
            }
            wearSpaceAppearance()
        }
    }
    /// Its window closed and kept: the last one, closed with the app running.
    /// Its tabs sleep meanwhile (see sleepShut); back, the ones it shows wake.
    var shut = false {
        didSet { if oldValue, !shut { wakeShown() } }
    }
    /// Out of sight behind another profile's window that has taken its
    /// place, with profiles in one window (see OneWindow.swift): kept as it
    /// is, its pages loaded, until a space of its profile is chosen again.
    var tucked = false
    /// The merged window it is one of, with profiles in one window: the
    /// windows of different profiles that take turns in one place.
    var mergeID: UUID?
    /// Its window closed for good, with others open (see closeAll): it
    /// writes nothing from here on. A write still waiting (rememberSession)
    /// found its row empty, and told every other window it had no pins.
    private(set) var retired = false
    /// Its window is there to be seen — on screen, or behind a hidden app.
    /// Not one tucked behind another profile's.
    var isOpen: Bool { window != nil && !shut && !tucked }
    /// Its window fills the screen. macOS takes the window's buttons away
    /// then, so the room kept for them at the top goes too (idea 184).
    @Published var fullScreen = false {
        didSet { applyWindowLevel() }
    }
    /// Window › Keep Window on Top (#1974): over other apps' windows as
    /// well as Lun's own, and still a window like any other to work in.
    /// This window's alone, and only while it is a window: full screen has
    /// a desktop of its own, where a floating level has nothing to be over.
    @Published var alwaysOnTop = false {
        didSet { applyWindowLevel() }
    }

    func toggleAlwaysOnTop() {
        alwaysOnTop.toggle()
    }

    func applyWindowLevel() {
        guard let window else { return }
        window.level = alwaysOnTop && !fullScreen ? .floating : .normal
    }
    /// How far down the top bars sit in full screen while macOS has its menu
    /// bar and the bar with the window's buttons brought down over the top:
    /// they move down with it instead of lying under it (see
    /// FullScreenReveal). Zero when nothing is revealed.
    @Published var revealInset: CGFloat = 0
    /// How far the bars come down with it: the whole reveal, or not at
    /// all with Settings' menu bar over the page on (#2112), when it lies
    /// over them as over the page.
    var revealPush: CGFloat { prefs.menuBarOverPage ? 0 : revealInset }
    /// The page as a card on the window's ground, the one switch for it
    /// (see CardEdge): with the tabs down the side, unless Settings › Tabs ›
    /// The page as a card is off, and never with the window filling the
    /// screen, where the page goes edge to edge (#607). A page's own video
    /// filling the screen is the window's to add (see ContentView.cards).
    /// Settings › Appearance › Window › Keep the card in full screen, off
    /// unless turned on, keeps it there too, as Arc and Zen do (#1152).
    var asCards: Bool { sidebar && prefs.cards && (!fullScreen || prefs.cardsInFullScreen) }
    /// The page as a card with the tabs across the top: they stand on it, and
    /// its first row is the address (AddressRow).
    var standsOnCard: Bool { !sidebar && prefs.cards && !fullScreen && !folded }
    /// The address in a row of its own under the tabs across the top.
    var showsAddressRow: Bool { !sidebar && prefs.addressLine && !folded }
    /// This window's tabs down a side rather than across the top (#502):
    /// as the window it was opened from had them, kept with its session, and
    /// turned over with ⇧⌘S for it alone. Settings sets every window's.
    @Published var sidebar: Bool
    /// Everything that follows from where this window's tabs are.
    var layout: TabLayout { TabLayout(sidebar: sidebar, prefs: prefs) }
    /// The extension a popup window was opened for (windows.create with
    /// type "popup"), or nil for a browser window. Such a window is small,
    /// the page under a thin line with its site; it is never saved, never
    /// brought back, and never the window menus act on (see Windows.swift).
    var extensionPopup: String?
    /// A sized website pop-up, kept separately from an extension's identity.
    let websitePopup: Bool
    var isPopup: Bool { websitePopup || extensionPopup != nil }
    /// A private window, ⇧⌘N's (#352): every tab in it private, no space's
    /// rows or pins, and nothing of it written down — not its tabs, not its
    /// place in windows.json, not a line for ⇧⌘T. Closed, it is gone.
    let isPrivate: Bool
    /// Its saved state, for a window other than the oldest (see Windows.swift).
    var record = WindowRecord()
    /// Whether its rows are the session files' — the oldest window's — or
    /// its own line in windows.json.
    private(set) var usesFiles = false
    /// Whether it has taken in the open tabs every window lists, and says
    /// its own to the others (see Twins.swift); and whether it is about to.
    var twinsJoined = false
    var twinsDue = false
    /// The first browser does what is done once for the app.
    private static var booted = false

    /// The first window: yesterday's tabs, from the session files.
    override convenience init() { self.init(record: nil) }

    /// `record`: another window's, from windows.json or ⇧⌘T, or a new
    /// window's, empty.
    init(record: WindowRecord?, websitePopup: Bool = false, privately: Bool = false) {
        self.websitePopup = websitePopup
        isPrivate = privately
        // As this window had them when it was last open; the first window
        // as the first line of windows.json says; a new one as the window
        // it is opened from (#502).
        sidebar = record?.sidebar ?? (record == nil ? Browsers.read().first?.sidebar : nil) ?? Browsers.startingSidebar
        // The profile of the space the window shows: the one it was in, or
        // the space the app was last in, for the first window — or the last
        // space of the profile named on the command line.
        let launched = LaunchProfile.profileID.map { Browsers.lastSpace(profile: $0) }
        let shown = record?.space ?? launched ?? Store.settings.string(forKey: "space.current").flatMap(UUID.init) ?? Space.firstID
        let profile = Spaces.profile(of: shown)
        profileID = profile
        let loaded = Spaces.read(profile: profile)
        spaces = loaded
        bookmarks = Profiles.bookmarks(profile)
        // With spaces off, the window is the profile's home: the session and
        // the store that were there before spaces, wherever its dot has been
        // moved to. With them on, the last space is chosen below.
        spaceID = prefs.usesSpaces
            ? loaded.first?.id ?? Space.firstID
            : { let home = Profiles.shared.profile(profile).home
                return loaded.contains { $0.id == home } ? home : loaded.first?.id ?? home }()
        super.init()
        let first = !Browser.booted
        Browser.booted = true
        // The session files of a profile are its oldest window's: the first
        // window's, and a window of a profile no open window is in.
        // A pop-up window never holds a profile's session files.
        usesFiles = !websitePopup && !privately
            && (record == nil || !Browsers.all.contains { $0.profileID == profile && $0.usesFiles && !$0.isPopup })
        if first {
            Spaces.seedHistories()
            Shield.shared.enabled = prefs.shielded
            Shield.shared.compile()
            if #available(macOS 15.4, *) { Extensions.of(profileID).start(for: self) }
            #if BENCH
            if prefs.bench { Bench.shared.start(for: self) }
            #endif
            // Off and never turned off, it listens all the same, only for an
            // agent to ask, which turns it on if you allow it (dormant).
            if prefs.agents || !prefs.agentsTurnedOff { AgentControl.shared.start() }
            if !prefs.agents, prefs.agentsRefused {
                announce("“Let coding agents use Lun” was turned on outside Settings, and stays off")
            }
            welcoming = !prefs.welcomed
            // The changelog, once after an update.
            WhatsNew.openIfDue(in: self)
            // Once a day, quietly: is there a newer one?
            Updater.shared.checkIfDue { [weak self] line in self?.announce(line) }
            // Before sync: which spaces have been in one.
            SpaceTrail.settle()
            // With iCloud, if that is on (see ICloudSync.swift).
            ICloudSync.shared.start()
            // An icon that arrives is looked for again by every tab showing
            // that site, in every window, not only the one that asked for it:
            // each puts on its own page's, or its nearest neighbour's.
            Favicons.shared.arrived = { site in
                let lower = site.lowercased()
                for browser in Browsers.all {
                    for tab in browser.tabs + browser.parkedTabs {
                        guard let tabHost = tab.address.flatMap(Favicons.site) else { continue }
                        if tabHost == lower || tabHost == "www." + lower || lower == "www." + tabHost {
                            tab.adoptIcon()
                        }
                    }
                }
            }
            // What a deleted space left behind, if WebKit wouldn't let it go then.
            Spaces.sweep()
            Backups.tidy()
        }
        // Asked to stay out of the way: it starts that way (see Fold.swift).
        folded = sidebar && prefs.sideHides
        // Otherwise as it was left: folded with ⌘S when the window was last
        // open, it is folded again (idea 738). The first window's line is
        // the first in windows.json; another's, or a new one's, is its record.
        if !folded, !websitePopup, !privately {
            folded = (record ?? Browsers.read().first)?.folded == true
        }
        // Lived with already: nobody to tell what ⌘S does (sayFolded).
        if folded { Store.settings.set(true, forKey: Browser.foldTold) }

        // The History menu lists the last few places: a change to those is
        // passed on to the menu, from the history of whichever space is on
        // screen (see recentMenu).
        $spaceID
            .removeDuplicates()
            .map { Spaces.history(for: $0).recentChanges }
            .switchToLatest()
            .sink { [weak self] in self?.recentMenu.objectWillChange.send() }
            .store(in: &bag)

        // A page's passkeys for under its field, arriving while the caret
        // is already there, or going with the page's request.
        NotificationCenter.default.publisher(for: Passkeys.offeredChanged)
            .sink { [weak self] note in
                guard let self, let web = note.object as? WKWebView, let field, let tab = tab(for: web),
                      tab.id == field.tab
                else { return }
                looked = nil
                hang(from: tab, field.spot, passwords: field.passwords, name: field.name, code: field.code)
            }
            .store(in: &bag)

        // So are the pins.
        NotificationCenter.default.publisher(for: Pins.changed)
            .sink { [weak self] note in
                guard let self, !isPopup, !isPrivate, (note.object as? Browser) !== self else { return }
                if note.userInfo?["shared"] as? Bool == true {
                    // Another profile's are nothing to this window.
                    guard (note.userInfo?["profile"] as? UUID) == profileID else { return }
                    return sharedPinsChanged()
                }
                guard let space = note.userInfo?["space"] as? UUID else { return }
                pinsChanged(in: space)
            }
            .store(in: &bag)

        // And, with Same tabs in every window, the open tabs (Twins.swift).
        NotificationCenter.default.publisher(for: Twins.changed)
            .sink { [weak self] note in
                guard let self, (note.object as? Browser) !== self,
                      let space = note.userInfo?["space"] as? UUID else { return }
                twinsChanged(in: space)
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: PageHandover.shown)
            .sink { [weak self] note in
                guard let self, (note.object as? Browser) !== self else { return }
                elsewhereChanged()
            }
            .store(in: &bag)

        // Settings (or the welcome) choosing where tabs go chooses it for
        // every window, as it did before each window had its own.
        prefs.$defaultSidebar
            .dropFirst()
            .sink { [weak self] on in
                self?.sidebar = on
                Browsers.lastSidebar = on
            }
            .store(in: &bag)

        // The spaces are every window's: one renamed, added or taken away in
        // another window is so here too.
        NotificationCenter.default.publisher(for: Spaces.changed)
            .sink { [weak self] note in
                guard let self, let all = note.object as? [Space] else { return }
                if websitePopup {
                    if !all.contains(where: { $0.id == self.spaceID }) { window?.close() }
                    return
                }
                guard !isPopup else { return }
                // This profile's alone, in the order the user arranged them.
                let list = Spaces.read(profile: profileID)
                guard list != spaces, !list.isEmpty, all.contains(where: { $0.id == list[0].id }) else { return }
                spaces = list
                // A private window shows no space: entering one would park
                // its private tabs and bring that space's rows in.
                if isPrivate {
                    if !list.contains(where: { $0.id == self.spaceID }) { spaceID = list[0].id }
                    return
                }
                if !list.contains(where: { $0.id == self.spaceID }) { enter(list[0].id) }
            }
            .store(in: &bag)

        // Yesterday's tabs, or one empty one. Either way a web view is built
        // now, which starts a content process while the window is still being
        // drawn — so the first address you type navigates instead of waiting
        // for WebKit to get up.
        defer {
            follow()
            if !isPopup { watchForSleep() }
            // Before the first frame: tabs whose time ran out while Search
            // was quit are gone, rather than drawn and taken away a minute on.
            if !isPopup { closeLeftAlone() }
        }

        if let record {
            // Another window: the space it showed, and its own rows.
            self.record = record
            if prefs.usesSpaces || websitePopup, spaces.contains(where: { $0.id == record.space }) { spaceID = record.space }
            // The first window of its profile this run: its rows, if it
            // brought any (⇧⌘T, last launch's windows.json), are the
            // profile's session files from now on; a new one reads them.
            if usesFiles {
                for (key, row) in record.rows {
                    guard let space = UUID(uuidString: key), spaces.contains(where: { $0.id == space }) else { continue }
                    Session.write(now: true, space: space, row)
                }
                self.record.rows = [:]
                ClosedWindows.shared.filesTaken(of: profile, showing: record.rows.isEmpty)
            }
        } else if prefs.usesSpaces, spaces.contains(where: { $0.id == shown }) {
            // The space you were in, when there are spaces (see Spaces.swift).
            spaceID = shown
        }
        if record == nil { Spaces.current = spaceID }
        // A private window starts with one private tab and nothing else:
        // no space's rows, no pins, no tabs of other windows.
        if privately {
            frontBlank()
            return
        }
        if sharesPinPages(in: spaceID) { sharedPinOwner = spaceID }
        // A website pop-up holds only the page WebKit hands over: no pins,
        // restored tabs or warm pages from other spaces.
        guard !websitePopup else { return }
        restoreSession()
        // The open tabs every window lists, a turn from now: by then a
        // window made for an extension's pop-up is known to be one, and has
        // none of them (see joinTwins).
        if prefs.mirrorsTabs { DispatchQueue.main.async { [weak self] in self?.joinTwins() } }
        // After the first frame, a space a turn: the other spaces' rows are
        // only for a swipe to show beside this one, and made here, every tab
        // of every space was made before the window could draw (see
        // preloadSpaces).
        if prefs.usesSpaces { Links.onceShown { [weak self] in self?.preloadSpaces(gradually: true) } }
    }

    /// The window the floating video's return button last brought forward,
    /// for the bench.
    static weak var returnedTo: Browser?

    /// The floating video's buttons answer the window whose video it is:
    /// set as it comes out of one (see lift).
    private func ownFloater() {
        floater.onReturn = { [weak self, weak floater] in
            // The window it came out of is gone: the little one closes, and
            // nothing else comes up.
            guard let self else { floater?.drop(); return }
            // The window closes first, and unconditionally. Hanging that on
            // finding the tab again is how a little window survives the button
            // meant to dismiss it.
            let came = self.floating
            self.land()
            Self.returnedTo = nil
            guard let came else { return }
            if let space = self.parked.first(where: { $0.value.tabs.contains { $0.id == came } })?.key {
                self.switchSpace(to: space)
            }
            // Its tab gone (closed, or put to sleep with its window): the
            // little window was all there was to close.
            guard let tab = self.tabs.first(where: { $0.id == came }) else { return }
            self.select(tab)
            // This window to the front, wherever it is (another desktop, behind
            // another profile's, minimized), and no other. The first of the
            // app's windows was brought forward before: often another browser
            // window, a profile's tucked one or a closed one, or the launcher —
            // "a random new window" (idea 1177).
            guard self.isOpen || self.tucked, !self.retired else { return }
            Self.returnedTo = self
            // Never a test run's: a probe started hidden stays off every screen.
            guard !Store.testing else { return }
            Browsers.show(self)
        }
        floater.onSkip = { [weak self] seconds in
            guard let self, let id = self.floating,
                  let tab = (self.tabs + self.parkedTabs).first(where: { $0.id == id })
            else { return }
            tab.web.evaluateInSearch(Isolate.skip(seconds))
            Store.interacted(with: tab.web)
        }
        floater.onSeek = { [weak self] seconds, held, heard in
            guard let self, let id = self.floating,
                  let tab = (self.tabs + self.parkedTabs).first(where: { $0.id == id })
            else { return heard() }
            tab.web.evaluateInSearch(Isolate.seek(to: seconds, held: held)) { _ in
                MainActor.assumeIsolated { heard() }
            }
            if !held { Store.interacted(with: tab.web) }
        }
        floater.onProgress = { [weak self] answer in
            guard let self, let id = self.floating,
                  let tab = (self.tabs + self.parkedTabs).first(where: { $0.id == id })
            else { return }
            tab.web.evaluateInSearch(Isolate.where_) { found in
                MainActor.assumeIsolated {
                    guard let state = found as? [Any], state.count == 3,
                          let through = state[0] as? Double,
                          let playing = state[1] as? Bool,
                          let length = state[2] as? Double
                    else { return }
                    answer(through, playing, length)
                }
            }
        }
        floater.onPlayPause = { [weak self] answer in
            guard let self, let id = self.floating,
                  let tab = (self.tabs + self.parkedTabs).first(where: { $0.id == id })
            else { return }
            tab.web.evaluateInSearch(Isolate.toggle) { playing in
                MainActor.assumeIsolated { answer((playing as? Bool) ?? true) }
            }
            Store.interacted(with: tab.web)
        }
        floater.onGone = { [weak self] answer in
            guard let self, let id = self.floating,
                  let tab = (self.tabs + self.parkedTabs).first(where: { $0.id == id })
            else { return }
            let over = self.callOver(tab)
            tab.web.evaluateInSearch(Isolate.gone) { gone in
                MainActor.assumeIsolated { answer(over || (gone as? Bool) == true) }
            }
        }
        floater.onDevice = { [weak self] device in
            guard let self, let id = self.floating,
                  let tab = (self.tabs + self.parkedTabs).first(where: { $0.id == id })
            else { return }
            switch device {
            case .microphone: tab.pauseMicrophone(tab.devices.microphone == .active)
            case .camera: tab.pauseCamera(tab.devices.camera == .active)
            }
            tab.pausedAway = true
        }
        floater.onClose = { [weak self] in self?.land() }
    }

    /// The row of tabs the space on screen had last time, or one empty tab.
    /// The pins are every window's (see Pins.swift): a window new to this
    /// space has them too, before an empty tab.
    /// `entering`: as the space is gone to, not as the window opens.
    func restoreSession(entering: Bool = false) {
        PerfLog.mark("restoreStart")
        defer { PerfLog.mark("restored") }
        let saved = twinned(readRow(spaceID), space: spaceID)
        // A group around a group is kept while what it holds is.
        tabGroups = GroupTree.holding(saved.groups ?? [], named: Set(saved.tabs.compactMap(\.groupID)))
        let restored = restoreRow(saved, space: spaceID, groups: tabGroups)
        splits = restored.splits
        tabs += restored.tabs
        twinsSoon()
        // No tab in front (a fresh start, see Session.startFresh): an empty
        // one beside the pins.
        let front = saved.tabs.isEmpty || saved.active < 0 ? nil
            : (entering ? restored.own ?? restored.active : restored.active).flatMap { id in tabs.first { $0.id == id } } ?? tabs.first { $0.pin == nil } ?? tabs.first
        guard let first = front else {
            frontBlank()
            return
        }
        // After two launches that died as they opened, no page is loaded by
        // itself: this one waits asleep in the row with the others, and an
        // empty tab is in front (LaunchMark.swift).
        if Launch.careful {
            heldBack = first.id
            frontBlank()
            return
        }
        activeID = first.id
        // Quit on a pin that had come along: the space's own tab with it.
        if let own = restored.own, own != first.id, first.everywhere { carried = CarriedPins(pins: visiblePins, own: own) }
        // Its page loads at once: WebKit's network process is started now,
        // as early as it always was, rather than with the page (Store.network).
        if first.isWeb { Store.network() }
        // Only the one you were looking at actually loads. Started hidden,
        // it waits for the extensions, which load at once then, so that
        // their scripts meant to run before the page's do (#199); a
        // visible launch keeps loading it alongside the first frame.
        if #available(macOS 15.4, *), NSApp.isHidden, Extensions.of(profileID).starting {
            Extensions.of(profileID).whenStarted(within: 1.5) { [weak self] in
                guard let self else { return }
                for tab in self.tabs where self.visibleTabIDs.contains(tab.id) { _ = tab.wake() }
            }
        } else {
            for tab in tabs where visibleTabIDs.contains(tab.id) { _ = tab.wake() }
        }
    }

    /// An empty tab at the end of the row, in front: a row with nothing in
    /// front (a fresh start, see Session.startFresh) opens on one, beside its
    /// pins, rather than on the first of them.
    func frontBlank() {
        // A blank tab costs nothing until it is asked for its page: its web
        // view is made at the first key typed into its field (warmBlank),
        // not a moment after launch. Made then, it started WebKit's GPU
        // process at once, 4.5 MB and a process more for a browser at rest
        // that may never be given an address.
        let tab = isPrivate ? Tab(shy: true) : Tab(configuration: Web.configuration(space: spaceID))
        adopt(tab)
        activeID = tab.id
    }

    /// The empty tab a space with nothing in front opens on (frontBlank),
    /// put in its row as the space comes into sight rather than as it is
    /// taken: until then its rows were drawn on the way in with the pins
    /// alone, and the New Tab row popped in a second after they stopped
    /// (#1245); with no pins either, no page came ahead, and the old one
    /// stayed up until the space landed (#1394). Taken, the space finds it
    /// in front and makes no other; a swipe brought back short leaves it
    /// there for next time. Not under a pin that stays in front (arrivingRow).
    func blankAhead(_ id: UUID) {
        guard id != spaceID, !isPrivate, var row = parked[id], row.active == nil,
              arrivingRow(id).active == nil else { return }
        let tab = Tab(configuration: Web.configuration(space: id))
        prepare(tab)
        row.tabs.append(tab)
        row.active = tab.id
        parked[id] = row
    }

    /// `blankAhead` for the spaces either side of this one, which a swipe
    /// draws from its first move, before any is on its way in.
    func blankBeside() {
        guard let here = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        for at in [here - 1, here + 1] where spaces.indices.contains(at) { blankAhead(spaces[at].id) }
    }

    /// The blank tab in front, its page made as soon as something is typed
    /// for it, so that the address finds WebKit's helpers started by the
    /// time Return is pressed, as it did when the page was made a second
    /// after launch. Once: a tab's page is never made twice.
    private func warmBlank() {
        serverAhead.stop()
        guard !typed.isEmpty, let tab = active, tab.isBlank else { return }
        if tab.built == nil { _ = tab.web }
        serverAhead.typed(in: tab, of: self)
    }
    let serverAhead = ServerAhead()

    /// The address Return would go to as the field stands: the row picked,
    /// the one finished in grey, or the one typed out. Nil for words to
    /// search for, a command and a page already open.
    var returnPlace: URL? {
        guard !summoning, siteChip == nil else { return nil }
        if let picked, offers.indices.contains(picked) {
            let row = offers[picked]
            return row.tab == nil && row.kind.isPlace ? row.url : nil
        }
        return ending != nil ? endingPlace : Address.url(from: typed)
    }

    /// The few settings that something else has to be told about. The rest are
    /// read where they are used.
    private func follow() {
        followStore()
        // Spaces turned off: back to the first, whose tabs are the ones there
        // were before (see Spaces.swift).
        prefs.$usesSpaces
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                if websitePopup {
                    if !on, spaceID != homeSpaceID { window?.close() }
                    return
                }
                guard !isPopup, !isPrivate else { return }
                if on { preloadSpaces() } else { leaveSpaces() }
            }
            .store(in: &bag)
        // Swipe back closes a tab a link opened, switched: the tabs already
        // open follow it, not only those opened from now on.
        prefs.$swipeBackCloses
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.armSwipeCloseEverywhere() }
            .store(in: &bag)
        // Same tabs in every window, switched: on, every window's open tabs
        // come together, nothing lost; off, each window keeps what it has.
        // Received on the next turn, once the setting has changed.
        prefs.$mirrorsTabs
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in
                guard let self, !isPopup, !retired else { return }
                if on { joinTwins() } else { leaveTwins() }
            }
            .store(in: &bag)
        // Pins in every space, or Spaces, switched: every row takes the
        // shared pins or lets them go. Received on the next turn of the run
        // loop, once the setting has changed, so the rows are built from
        // what it is now.
        prefs.$sharesPins.dropFirst().map { _ in () }
            .merge(with: prefs.$usesSpaces.dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in
                self?.sharedPinsChanged()
                // Spaces on with Favorites on: the squares are gathered
                // now, as turning Favorites on gathers them.
                self?.gatherFavourites()
            }
            .store(in: &bag)
        // Favorites switched: turned on, the squares every space has become
        // favourites; either way the column draws its squares again, as
        // tiles or as squares.
        prefs.$favorites.dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] on in
                guard let self, !isPopup, !retired else { return }
                if on { gatherFavourites() }
                objectWillChange.send()
            }
            .store(in: &bag)
        // Peek stays with its tab turned off: a peek hidden behind another
        // tab goes at once, as that tab would have put it away, and so do
        // those waiting on tabs of their own. Left, one would come back over
        // whatever tab is in front.
        prefs.$peekStays
            .dropFirst()
            .sink { [weak self] on in
                guard let self, !on else { return }
                closeParkedPeeks()
                if let from = peekFrom, !visibleTabIDs.contains(from) { closePeek() }
            }
            .store(in: &bag)
        // What is on screen, read once the setting has changed: a peek
        // hidden or shown by it plays or waits (see followPeek).
        prefs.$peekStays.dropFirst().map { _ in () }
            .merge(with: prefs.$splitView.dropFirst().map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.followPeek() }
            .store(in: &bag)
        prefs.$usesTabGroups
            .dropFirst()
            .sink { [weak self] on in
                guard let self, on else { return }
                // Sent before the setting changes, so it is passed on.
                arrangeGroupedTabs(on)
                writeSession(now: true)
            }
            .store(in: &bag)
        prefs.$splitView
            .dropFirst()
            .sink { [weak self] on in
                // Off, the pairs stay, as groups do; back on, the ones that
                // came apart meanwhile go. The others' files are looked at
                // when their spaces come back (see restoreRow).
                guard let self else { return }
                // Off, no page is drawn over on its own: what a page asked
                // is answered as dismissed rather than left unanswered.
                guard on else { return dropPaneQuestions() }
                splits = splits.filter { Browser.holds($0, in: self.tabs) }
                for key in parked.keys {
                    if let row = parked[key] { parked[key]?.splits = row.splits.filter { Browser.holds($0, in: row.tabs) } }
                }
                writeSession(now: true)
            }
            .store(in: &bag)
        prefs.$shielded
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                Shield.shared.enabled = on
                // The website in the side panel too, which is no tab (#1686).
                let panel = SidePanelPages.shared.sites(in: self).map { $0.configuration.userContentController }
                Shield.shared.apply(to: tabs.compactMap { $0.built?.configuration.userContentController } + panel)
                announce(on ? "Ads and trackers blocked" : "Blocking off — reload to see the difference", about: "shield")
            }
            .store(in: &bag)

        // The look changes — from Settings, or from the Mac while set to
        // System — and the icons a site keeps for each scheme change with it.
        // A beat after, so the appearance has actually turned over.
        prefs.$look
            .dropFirst()
            .sink { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.relook() }
            }
            .store(in: &bag)
        DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard self?.prefs.look == .system else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.relook() }
            }
            .store(in: &bag)

        prefs.$agents
            .dropFirst()
            .removeDuplicates()
            .sink { on in
                if on { AgentControl.shared.start() } else { AgentControl.shared.stop() }
            }
            .store(in: &bag)

        // Every tab's next page, and the page each is showing now: the form
        // script looks at boxes for your card only with this on.
        prefs.$fillsContacts
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] on in
                guard let self else { return }
                for tab in tabs + parkedTabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                    tab.built?.evaluateInSearch(FormRelay.contacts(on || prefs.fillsCards))
                }
                if on { Task { await MeCard.shared.reload() } }
            }
            .store(in: &bag)
        // Your card read ahead, so the first box you click has it.
        if prefs.fillsContacts { Task { await MeCard.shared.reload() } }
        // Cards and addresses saved in Lun: every tab's next page, and
        // the flags of the pages up now (a page loaded before it was on
        // finds card boxes once reloaded).
        prefs.$fillsCards
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] on in
                guard let self else { return }
                for tab in tabs + parkedTabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                    tab.built?.evaluateInSearch(FormRelay.contacts(on || prefs.fillsContacts) + CardRelay.cards(on))
                }
                if !on { cardOffering = nil }
            }
            .store(in: &bag)

        // Every tab's next page, and the page each is showing now (see AutoScroll.swift).
        prefs.$autoScroll
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                for tab in tabs + parkedTabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                    tab.built?.evaluateInSearch(on ? AutoScroll.script : AutoScroll.off)
                }
            }
            .store(in: &bag)

        // Google Meet's own little window: its scripts from the next page
        // on, as the switch now says (MeetPiP.on is set after this runs);
        // off, the windows open now close.
        prefs.$meetPiP
            .dropFirst()
            .sink { [weak self] on in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if !on { MeetPiPWindow.all.forEach { $0.close() } }
                    for tab in self.tabs + self.parkedTabs {
                        tab.arm(hiding: self.curtain.css(on: self.curtain.host(of: tab.address)))
                    }
                }
            }
            .store(in: &bag)

        // The same for the keys on a video's controls (see VideoKeys.swift).
        prefs.$videoKeys
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                for tab in tabs + parkedTabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                    tab.built?.evaluateInSearch(on ? VideoKeys.script : VideoKeys.off)
                }
            }
            .store(in: &bag)

        // Your own page scripts (UserScripts.swift): toggled or reloaded.
        UserScripts.shared.changed
            .sink { [weak self] in
                guard let self else { return }
                for tab in tabs + parkedTabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                }
            }
            .store(in: &bag)

        // A site's own style (see SiteStyles.swift), written or switched off.
        SiteStyles.shared.changed
            .sink { [weak self] host in self?.restyle(host) }
            .store(in: &bag)
        SiteStyles.shared.previewed
            .sink { [weak self] change in self?.preview(change.tint, on: change.host) }
            .store(in: &bag)

        // Dark pages (see Dusk.swift), turned on or off, paused, or switched
        // for a site: every tab's next page, and the page each is showing now.
        Dusk.shared.$revision
            .dropFirst()
            .sink { [weak self] _ in
                // Published before it is set; the pages read the set one.
                DispatchQueue.main.async { self?.redusk() }
            }
            .store(in: &bag)
        // A page darkened or let go: the View menu's line says which.
        Dusk.shared.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &bag)

        // Every tab's next page, and the page each is showing now.
        prefs.$showsLinks
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                if !on { linkStatus.dismiss() }
                for tab in tabs + parkedTabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                    tab.built?.evaluateJavaScript(on ? HoveredLink.script : HoveredLink.off, in: nil, in: .defaultClient)
                }
            }
            .store(in: &bag)

        // Every open page that hasn't a size of its own takes the new one.
        // Asleep, a tab has no page to resize; it takes it on waking.
        prefs.$pageZoom
            .dropFirst()
            .sink { [weak self] _ in
                // Published before it is stored; the tabs read the stored one.
                DispatchQueue.main.async {
                    guard let self else { return }
                    for tab in self.tabs + self.parkedTabs where tab.built != nil { tab.applyRememberedZoom() }
                }
            }
            .store(in: &bag)

        prefs.$passkeys
            .dropFirst()
            .sink { [weak self] on in
                guard let self else { return }
                FormRelay.passkeysOffered = on
                // Each tab keeps whatever is hidden on the site it is showing:
                // re-arming with nothing would quietly restore every element
                // this person had taken off, everywhere.
                for tab in tabs {
                    tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
                }
                announce(on ? "Passkeys offered again — reload the page" : "Sites will ask for a password instead", about: "passkeys")
            }
            .store(in: &bag)

        // The window and the menus are drawn from this object; a setting that
        // changes what they show has to be heard here.
        prefs.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &bag)

        // Settings › Auto-play: every tab's next page view follows.
        prefs.$waitsForPlay.dropFirst().map { _ in () }
            .merge(with: prefs.$playsSound.dropFirst().map { _ in () })
            .sink { [weak self] _ in
                guard let self else { return }
                DispatchQueue.main.async { for tab in self.tabs + self.parkedTabs { tab.playbackChanged() } }
            }
            .store(in: &bag)

        // Autocorrect reaches WebKit from Preferences (switchWebKit), for
        // every page at once; each window only says so.
        prefs.$autocorrect
            .dropFirst()
            .sink { [weak self] on in
                self?.announce(on ? "Autocorrect on" : "Autocorrect off", about: "autocorrect")
            }
            .store(in: &bag)
    }

    /// Edit › Substitutions: whether one is on in pages. WebKit keeps a
    /// single answer for every page, so the tab in front's view speaks for
    /// all of them.
    func substitutes(_ kind: Substitution) -> Bool {
        kind.isOn(in: active?.built)
    }

    /// Edit › Substitutions: one switched for every page. Sent to the page's
    /// view rather than to whatever has the keyboard, so the address field
    /// having the caret doesn't make it switch only that field.
    func toggleSubstitution(_ kind: Substitution, in web: WKWebView? = nil) {
        kind.toggle(in: web ?? active?.built ?? (tabs + parkedTabs).lazy.compactMap(\.built).first)
        objectWillChange.send()
    }

    private func relook() {
        Favicons.shared.relook(tabs.filter { !$0.asleep })
        // Dark pages are only ever put into a page while Search is dark: a
        // change of look takes them in, or lets them go.
        redusk()
    }

    /// `held`: on the calling thread, for the way out (see writeRow).
    /// `leaving`: for another space, with this one's own tab in front.
    func writeSession(now: Bool = false, held: Bool = false, leaving: Bool = false) {
        guard !isPopup, !isPrivate, !retired else { return }
        // The pins as they are here, for the other windows (see Pins.swift):
        // the space's own, and the ones every space shows (only from a row
        // that holds them: see Pins.sharedToWrite).
        if prefs.showsSharedPins { keepBlocks() }
        let defs = pinDefs(tabs)
        let everywhere = Set(tabs.filter(\.everywhere).compactMap(\.pinID))
        let parts = Pins.split(defs, shared: everywhere)
        Pins.set(spaceID, parts.own, from: self)
        if let shared = Pins.sharedToWrite(parts.shared, showing: prefs.showsSharedPins),
           Pins.setShared(shared, from: self) {
            for space in Array(parked.keys) { pinsChanged(in: space) }
        }
        writeRow(spaceID, session(tabs, active: leaving ? ownID : activeID, own: ownID, groups: tabGroups, splits: splits,
                                  aside: lifted(from: spaceID, besides: tabs)), now: now, held: held)
        twinsSoon()
    }

    /// Tabs lifted from a space into small windows, not back in its row.
    /// A quit would otherwise forget them: they come back in the row.
    private func lifted(from space: UUID, besides row: [Tab]) -> [Tab] {
        LittleWindow.parked(beside: self, space: space).filter { tab in !row.contains { $0.id == tab.id } }
    }

    // MARK: - pins, the same in every window

    /// What makes this row's pinned tabs pins, in their order.
    private func pinDefs(_ row: [Tab]) -> [PinDef] {
        row.compactMap { tab -> PinDef? in
            guard let letter = tab.pin, !tab.shy else { return nil }
            if tab.pinID == nil { tab.pinID = UUID() }
            Browser.settlePinTitle(tab)
            let pair = pinnedPair(of: tab)
            // A pair every space shows carries its shares too (see PinDef.size).
            let shared = tab.everywhere ? pair : nil
            return PinDef(id: tab.pinID ?? UUID(), letter: letter,
                          home: (tab.home ?? tab.pending ?? tab.address)?.absoluteString ?? "",
                          title: tab.pinTitle ?? tab.title, name: tab.name, listed: tab.listed ? true : nil,
                          folder: tab.listed && !tab.everywhere ? tab.pinFolder : nil,
                          pair: pair?.id,
                          size: shared.flatMap { pair in pair.tabs.firstIndex(of: tab.id).map { pair.sizes[$0] } },
                          stacked: pair?.axis == .vertical ? true : nil,
                          titled: tab.pinTitle == nil ? nil : true,
                          pairName: pair?.name)
        }
    }

    /// A pin's own title (Tab.pinTitle), taken from its page only while it
    /// has none worth keeping: none yet, or the host that stood in for the
    /// page's title, and the pin is showing the page it was pinned at.
    /// Anything else it has — a name brought in from Arc or Zen, the
    /// page's title when pinned — stays, wherever the pin goes.
    static func settlePinTitle(_ tab: Tab) {
        let had = tab.pinTitle ?? ""
        guard had.isEmpty || had == tab.home?.host || had == tab.home?.absoluteString else { return }
        guard !tab.asleep, !tab.title.isEmpty, let home = tab.home, let here = tab.address,
              Browser.samePage(home, here) else { return }
        tab.pinTitle = tab.title
    }

    /// The pairs pinned together (see pin) as pins.json has them, for
    /// a row whose pins were just matched to it: one for each set of pins
    /// sharing a pair that don't already stand together, and still hold.
    /// So a pair pinned in one window is a pair in the others too.
    func pinnedPairs(in row: [Tab], space: UUID, besides kept: [TabSplit]) -> [TabSplit] {
        let showing = prefs.showsSharedPins
        let defs = Pins.row(own: Pins.defs(space), shared: showing ? Pins.shared(profileID) : [], showing: showing)
        let taken = Set(kept.flatMap(\.tabs))
        var made: [TabSplit] = []
        var seen = Set<UUID>()
        for def in defs {
            guard let id = def.pair, seen.insert(id).inserted else { continue }
            let members = defs.filter { $0.pair == id }.compactMap { member in row.first { $0.pinID == member.id } }
            let pair = Browser.shaped(TabSplit(id: id, tabs: members.map(\.id)), in: row, by: defs)
            guard members.count >= 2, members.count <= TabSplit.most,
                  !members.contains(where: { taken.contains($0.id) }),
                  Browser.holds(pair, in: row) else { continue }
            made.append(pair)
        }
        return made
    }

    /// A pinned pair under the name its pins carry (PinDef.pairName), and
    /// side by side or one above the other as they say (PinDef.stacked):
    /// given, changed or taken away in another window or on another Mac. And
    /// one every space shows, with the shares they carry (see PinDef.size):
    /// as it was in the space it was shared from, and resized in one space,
    /// so in the others. Any other pair as it is.
    static func shaped(_ pair: TabSplit, in row: [Tab], by defs: [PinDef]) -> TabSplit {
        // By the pins, not the pair's id: a split read back from a session
        // is given a new one.
        let members = pair.tabs.compactMap { id in
            row.first { $0.id == id }?.pinID.flatMap { pin in defs.first { $0.id == pin } }
        }
        guard members.count == pair.tabs.count,
              let first = members.first?.pair, members.allSatisfy({ $0.pair == first }) else { return pair }
        var out = pair
        out.name = PinDef.splitName(members)
        out.axis = members.contains { $0.stacked == true } ? .vertical : .horizontal
        let sizes = members.compactMap(\.size)
        guard sizes.count == members.count else { return out }
        out.sizes = TabSplit.clamp(sizes)
        return out
    }

    /// A row with the space's pins as they are now: this window's own tab
    /// for each, relettered and in order, one made asleep at its page for a
    /// pin new to this window, and the tab of a pin taken away closed. A
    /// pinned tab from before pins had ids is matched by letter and page,
    /// then by place. One whose pin gave way to another of the space's own
    /// for the same page (pinned on two Macs, ICloudMerge.merge(pins:)) is
    /// that pin's now, with the page as it stands.
    func reconcilePins(_ row: [Tab], space: UUID) -> [Tab] {
        let showing = prefs.showsSharedPins
        let shared = showing ? Pins.shared(profileID) : []
        let sharedIDs = Set(shared.map(\.id))
        let defs = Pins.row(own: Pins.defs(space), shared: shared, showing: showing)
        var pinned = row.filter { $0.pin != nil && !$0.shy }
        let loose = row.filter { $0.pin == nil || $0.shy }
        var out: [Tab] = []
        for def in defs {
            let found = pinned.first { $0.pinID == def.id }
                ?? pinned.first { tab in
                    !sharedIDs.contains(def.id) && tab.home?.absoluteString == def.home
                        && tab.pinID.map { id in !defs.contains { $0.id == id } } ?? false
                }
                ?? pinned.first { $0.pinID == nil && $0.pin == def.letter && ($0.home?.absoluteString ?? "") == def.home }
                ?? pinned.first { $0.pinID == nil }
            let tab: Tab
            if let found {
                pinned.removeAll { $0 === found }
                tab = found
            } else {
                tab = Tab(configuration: Web.configuration(space: space))
                prepare(tab)
                tab.restore(url: URL(string: def.home) ?? URL(string: "about:blank")!, title: def.title, name: def.name)
            }
            tab.pinID = def.id
            tab.everywhere = sharedIDs.contains(def.id)
            if tab.pin != def.letter { tab.pin = def.letter }
            if tab.name != def.name { tab.name = def.name }
            if def.titled == true { tab.pinTitle = def.title }
            if tab.listed != (def.listed == true) { tab.listed = def.listed == true }
            tab.pinFolder = def.folder
            tab.home = URL(string: def.home)
            out.append(tab)
        }
        for gone in pinned { gone.close() }
        // In the order they were written, which already holds it; a file
        // put together by hand, or an import, may not. With pin folders on,
        // the rows in the order their folders draw them.
        let tiered = Browser.tiered(out) + loose
        return prefs.pinFolders ? Browser.arrangedPins(tiered, folders: PinFolders.folders(space)) : tiered
    }

    /// Another window changed a space's pins: this window's row there follows.
    func pinsChanged(in space: UUID) {
        guard !isPopup, !isPrivate, !retired else { return }
        // A pinned pair takes the name it has there now and the way it lies,
        // and one every space shows its shares.
        let defs = Pins.defs(space) + (prefs.showsSharedPins ? Pins.shared(profileID) : [])
        if space == spaceID {
            // Drawn again even when only a pin's letter or name changed.
            objectWillChange.send()
            let row = reconcilePins(tabs, space: space)
            if row.map(\.id) != tabs.map(\.id) { tabs = row }
            if !tabs.contains(where: { $0.id == activeID }) {
                activeID = tabs.first { $0.pin == nil }?.id ?? tabs.first?.id
                if activeID == nil { newTab() }
            }
            splits.removeAll { pair in
                !pair.tabs.allSatisfy { id in tabs.contains { $0.id == id } }
            }
            let shaped = splits.map { Browser.shaped($0, in: tabs, by: defs) }
            if shaped != splits { splits = shaped }
            splits += pinnedPairs(in: tabs, space: space, besides: splits)
            writeRow(spaceID, session(tabs, active: activeID, own: ownID, groups: tabGroups, splits: splits), now: false)
        } else if var row = parked[space] {
            row.tabs = reconcilePins(row.tabs, space: space)
            row.splits.removeAll { pair in
                !pair.tabs.allSatisfy { id in row.tabs.contains { $0.id == id } }
            }
            row.splits = row.splits.map { Browser.shaped($0, in: row.tabs, by: defs) }
            row.splits += pinnedPairs(in: row.tabs, space: space, besides: row.splits)
            if let active = row.active, !row.tabs.contains(where: { $0.id == active }) {
                row.active = row.tabs.first { $0.pin == nil }?.id ?? row.tabs.first?.id
            }
            parked[space] = row
        }
    }

    /// The shared pins ahead of the space's own, squares ahead of rows (see
    /// Browser.tiered): a drag or a Show as Row that crossed the line goes
    /// back to its side of it, where pins.json, every other space and the
    /// next launch have it.
    private func keepBlocks() {
        let pinned = tabs.filter { $0.pin != nil && !$0.shy }
        let loose = tabs.filter { $0.pin == nil || $0.shy }
        let blocked = Browser.tiered(pinned.filter(\.everywhere) + pinned.filter { !$0.everywhere })
        if !blocked.elementsEqual(pinned, by: { $0.id == $1.id }) { tabs = blocked + loose }
    }

    /// The shared pins changed, here or in another window: every row this
    /// window holds follows, the one on screen and every space parked.
    func sharedPinsChanged() {
        for space in Array(parked.keys) { pinsChanged(in: space) }
        pinsChanged(in: spaceID)
    }

    /// Pin menu › Keep in Every Space: this space's pin, shown by every
    /// space from now on, after the shared ones. This tab stays as it is;
    /// the other spaces make theirs, asleep at the pin's page. A pinned
    /// pair goes whole, in its order, and every space draws it as a split
    /// of the same shape (see PinDef.size). Not with Favorites on: those
    /// are squares, and a pair is rows (see pin).
    func shareEverywhere(_ tab: Tab) {
        guard prefs.showsSharedPins, tab.pin != nil, !tab.everywhere, !tab.shy else { return }
        let pair = pinnedPair(of: tab)
        guard pair == nil || !prefs.sharesSquares else { return }
        writeSession(now: true)
        let ids = (pair?.tabs ?? [tab.id]).compactMap { id in tabs.first { $0.id == id }?.pinID }
        guard !ids.isEmpty, ids.count == (pair?.tabs.count ?? 1) else { return }
        let moved = Pins.share(ids, own: Pins.defs(spaceID), shared: Pins.shared(profileID))
        // The shared list first: in between, the pin is in both lists, which
        // Pins.row counts once, so every other window keeps its tab for it.
        // The other way round it was in neither, and they closed theirs.
        Pins.setShared(moved.shared, from: self)
        Pins.set(spaceID, moved.own, from: self)
        sharedPinsChanged()
        writeSession(now: true)
    }

    /// Pin menu › Only in This Space: a shared pin kept by this space alone,
    /// first among its own. The other spaces close theirs. A pinned pair
    /// comes back whole, in its order.
    func keepHere(_ tab: Tab) {
        guard tab.everywhere, tab.pinID != nil else { return }
        let ids = (pinnedPair(of: tab)?.tabs ?? [tab.id]).compactMap { id in tabs.first { $0.id == id }?.pinID }
        let moved = Pins.unshare(ids, own: Pins.defs(spaceID), shared: Pins.shared(profileID))
        Pins.set(spaceID, moved.own, from: self)
        Pins.setShared(moved.shared, from: self)
        sharedPinsChanged()
        writeSession(now: true)
    }

    /// Tab menu › Remove from Favorites: the favourite kept by this space
    /// alone, as Only in This Space keeps it, and among its rows when Pin
    /// makes rows (see pinsAsRows), so the squares stay the favourites.
    func removeFromFavorites(_ tab: Tab) {
        guard tab.everywhere else { return }
        keepHere(tab)
        if pinsAsRows, !tab.everywhere { setListed(tab, true) }
    }

    /// Arc's sidebar brought over (see ImportArc.swift), or Zen's spaces read
    /// into its shape (see ImportZen.swift). Each of its spaces
    /// becomes a space here — the one of the same name if there is one,
    /// signed in with the others when Arc's used its first profile — its
    /// pinned list the space's tabs, asleep until gone to, folders opened
    /// out in their order; the favourites, the icons above every space of
    /// a profile in Arc, become the pins of that profile's spaces; its open
    /// tabs come asleep under them, the older of very many into Archived
    /// Tabs (ImportOpenTabs.swift). A lone space, with spaces off, comes
    /// into the one there is; more than one turns spaces on. Nothing twice:
    /// a page already in the row, or a pin already there, isn't added again.
    /// `main`: the other browser's profile that is this window's own, when
    /// it isn't its first (see `own` below).
    @discardableResult
    func takeArc(_ sidebar: ArcSidebar, from source: ImportSource? = nil, profile: String? = nil, main: String? = nil) -> SidebarTook {
        var took = SidebarTook()
        // This profile's home as it was before: replaced by the spaces that
        // come in, below, if nothing was ever put in it.
        let home = homeSpaceID
        // Every address this brings in, for its icon below.
        var brought: [URL] = []
        var targets: [(id: UUID, space: ArcSidebar.Space?, profile: UUID)] = []
        // Arc's profiles become Search's (see Profiles.swift): its first,
        // "Default", is this window's; each other one a profile of the same
        // name, made if there is none, with its spaces in it, signed in
        // with that profile's own cookies. The welcome brings the one picked
        // there into the window it stands over (`main`), and Dia's first is
        // "Profile 1": taken for another, its spaces came where nobody was
        // looking. Where each went is kept, so bringing it over again, from
        // anywhere, finds its spaces there and not a second set.
        let folders = Set(sidebar.spaces.map(\.profile))
        let before = source.flatMap { ImportRecords.of($0.name)?.profiles } ?? [:]
        let own = before.first { $0.value == profileID }?.key
            ?? [main, "Default", source?.firstProfile].compactMap { $0 }.first(where: folders.contains) ?? "Default"
        let others = folders.subtracting([own])
        let named = others.isEmpty ? [:] : (sidebar.profileNames ?? Arc.profileNames())
        var profileFor: [String: UUID] = [own: profileID]
        for folder in others.sorted() {
            let name = named[folder] ?? folder
            if let went = before[folder], went != profileID, Profiles.shared.list.contains(where: { $0.id == went }) {
                profileFor[folder] = went
            } else if let same = Profiles.shared.list.first(where: { $0.id != profileID && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                profileFor[folder] = same.id
            } else {
                let home = sidebar.spaces.first { $0.profile == folder }
                    .map { Space(id: UUID(), name: $0.name, colour: 0, icon: $0.symbol, sharesSignIns: true) }
                profileFor[folder] = Profiles.shared.add(named: name, home: home).id
                // Its first space, made with it, is a space this brought in.
                if home != nil { took.spaces += 1 }
            }
        }
        if let source { ImportRecords.went(source.name, profiles: profileFor.filter { folders.contains($0.key) }) }
        if sidebar.spaces.count > 1 || (prefs.usesSpaces && !sidebar.spaces.isEmpty) {
            if !prefs.usesSpaces { prefs.usesSpaces = true }
            var all = Spaces.read()
            for arc in sidebar.spaces {
                let profile = profileFor[arc.profile] ?? profileID
                let mine = all.filter { $0.profileID == profile }
                if let same = mine.first(where: { $0.name.localizedCaseInsensitiveCompare(arc.name) == .orderedSame }) {
                    targets.append((same.id, arc, profile))
                } else {
                    var space = Space(id: UUID(), name: arc.name, colour: arc.colour, icon: arc.symbol, sharesSignIns: true,
                                      profile: profile == Profile.personalID ? nil : profile, gradient: arc.gradient,
                                      ownColour: arc.ownColour, appearance: arc.appearance)
                    space.wear(arc.strength)
                    if let grain = arc.grain { space.wearGrain(grain.amount) }
                    all.append(space)
                    targets.append((space.id, arc, profile))
                    took.spaces += 1
                }
            }
            if all.count != Spaces.read().count {
                Spaces.write(all)
                spaces = Spaces.read(profile: profileID)
            }
        } else if let arc = sidebar.spaces.first, let profile = profileFor[arc.profile], profile != profileID {
            // A lone space of another Arc profile: that profile's first space.
            targets = [(Profiles.shared.profile(profile).home, arc, profile)]
        } else {
            targets = [(spaceID, sidebar.spaces.first, profileID)]
            // The one space there is takes the Arc space's name and look,
            // while it still has the ones it started with: turned on later,
            // Spaces shows the space you brought, not a "Personal" beside it.
            if let arc = sidebar.spaces.first, let at = spaces.firstIndex(where: { $0.id == spaceID }),
               spaces[at].isFirst, spaces[at].name == Space.first().name, spaces[at].icon == nil, spaces[at].colour == 0 {
                spaces[at].name = arc.name
                spaces[at].icon = arc.symbol
                spaces[at].colour = arc.colour
                spaces[at].gradient = arc.gradient
                spaces[at].ownColour = arc.ownColour
                spaces[at].wear(arc.strength)
                if let grain = arc.grain { spaces[at].wearGrain(grain.amount) }
                spaces[at].appearance = arc.appearance
                Spaces.write(spaces, profile: profileID)
            }
        }
        // The pins every space showed, from a Search spaces file: shared
        // again where shared pins show (below, once the home is settled),
        // else each space's own.
        let sharesEverySpace = !sidebar.everySpace.isEmpty && prefs.showsSharedPins
        let everySpace = sharesEverySpace ? [] : sidebar.everySpace
        // A favourite every space of a profile gets is one, not one a space:
        // the count is what Arc showed.
        var favoured: [UUID: Set<URL>] = [:]
        for target in targets {
            var defs = Pins.defs(target.id)
            // The pins every space here shows already: with Favorites on,
            // Arc's favourites are among them from the last time.
            let shared = prefs.showsSharedPins ? Pins.shared(target.profile) : []
            // The pins this space had before any of this, for telling a
            // favourite that is already here from one this import is adding.
            let had = defs
            // The space's own pins, for a browser that keeps them by space;
            // else its profile's favourites, as Arc shows them above it.
            let favourites = (target.profile == profileID ? everySpace : [])
                + (target.space?.favorites ?? target.space.flatMap { sidebar.favoritesByProfile[$0.profile] } ?? sidebar.favorites)
            // A favourite whose site is already pinned is the pin you have,
            // however far it has gone from the address it was pinned at: Gmail
            // pinned at mail.google.com answers at mail.google.com/mail/u/0/,
            // and comparing the two as strings brought it in a second time.
            // Only against the pins that were already here: two favourites of
            // Arc's own on one site are two favourites, and stay two.
            for favourite in favourites where !(had + shared).contains(where: { Browser.samePin($0, favourite.url) })
                && !defs.contains(where: { $0.home == favourite.url.absoluteString }) {
                let host = favourite.url.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
                defs.append(PinDef(id: UUID(), letter: host.first.map { String($0).uppercased() } ?? "•",
                                   home: favourite.url.absoluteString, title: favourite.title, name: favourite.name, titled: true))
                if favoured[target.profile, default: []].insert(favourite.url).inserted { took.pins += 1 }
                brought.append(favourite.url)
            }
            let pinned = ArcSidebar.flat(target.space?.pinned ?? [])
            brought += pinned.map(\.item.url)
            // Arc's pinned list, split the way Arc itself holds it. A page it
            // keeps loose is a page you keep, which is what a row is for, so
            // it comes in as one. A page it filed in a folder stays a tab in a
            // group of that name, because a pin is never in a group and the
            // folder is the thing that would be lost (see #478). With rows off
            // nothing is split: the whole list comes in as tabs, as before.
            // With Pin folders on as well, the folders come too, nested as
            // Arc nests them (see PinTree.fromArc), and every page is a row:
            // nothing is left over for a tab group.
            let folded = prefs.listsPins && prefs.pinFolders
            let filed = folded ? PinTree.fromArc(target.space?.pinned ?? [], into: PinFolders.folders(target.id),
                                                 pins: defs.filter { $0.listed == true }.map { ($0.id, $0.folder) }) : nil
            let rows: [(id: UUID, item: ArcSidebar.Item, folder: UUID?)] = filed?.pages
                ?? (prefs.listsPins ? pinned.filter { $0.folder == nil }.map { (UUID(), $0.item, nil) } : [])
            for page in rows where !had.contains(where: { Browser.samePin($0, page.item.url) })
                && !(defs + shared).contains(where: { $0.home == page.item.url.absoluteString }) {
                let host = page.item.url.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
                defs.append(PinDef(id: page.id, letter: host.first.map { String($0).uppercased() } ?? "•",
                                   home: page.item.url.absoluteString, title: page.item.title,
                                   name: page.item.name, listed: true, folder: page.folder, titled: true))
                took.pins += 1
            }
            if let filed {
                // Each folder stands under the pins above it that were made:
                // a page already pinned here made none.
                let made = Set(defs.map(\.id))
                let folders = filed.folders.map { folder -> PinFolder in
                    var folder = folder
                    folder.pinsAbove = folder.pinsAbove?.filter(made.contains)
                    if folder.pinsAbove?.isEmpty == true { folder.pinsAbove = nil }
                    return folder
                }
                // Before the pins, so the row rebuilt for them finds their folders.
                let before = Set(PinFolders.folders(target.id).map(\.id))
                PinFolders.set(target.id, PinTree.withoutEmpty(folders, keeping: before, pins: defs), from: self)
            }
            Pins.set(target.id, defs, from: self)
            // Another profile's window holds that space's row; with none
            // open, it goes straight into the profile's files.
            let holder = target.profile == profileID ? self
                : Browsers.all.first { $0.profileID == target.profile && $0.usesFiles }
            holder?.pinsChanged(in: target.id)
            let row = holder ?? self, files = holder == nil
            took.tabs += row.takeAsleep(folded ? [] : rows.isEmpty ? pinned : pinned.filter { $0.folder != nil },
                                        into: target.id, files: files)
            // Then its open tabs, under them. One whose page is a pin here,
            // from this import or before it, is that pin.
            let homes = Set((defs + shared).map(\.home))
            func loose(_ pages: [ArcSidebar.Open]?) -> [ArcSidebar.Open] {
                (pages ?? []).filter { !homes.contains($0.item.url.absoluteString) }
            }
            // The older ones into the profile's Archive, unless they
            // are open here. With no history kept, or no room, they stay
            // tabs: nothing goes without a word.
            let there = row.addresses(in: target.id, files: files)
            let older = loose(target.space?.older).filter { !there.contains($0.item.url.absoluteString) }
            let put = prefs.keepsHistory && !older.isEmpty ? Archive.of(target.profile).take(older) : (new: 0, left: older)
            took.archived += put.new
            let open = loose(target.space?.open) + put.left
            if !open.isEmpty {
                took.open += row.takeAsleep(open.map { ($0.item, $0.group) }, into: target.id, files: files, resting: true)
            }
            brought += (open + older).map(\.item.url)
        }
        // The home there was before, untouched — no pins and no tab but an
        // empty one — is replaced by the spaces that came, as in Arc, rather
        // than left beside them as a "Personal" nobody uses.
        if targets.contains(where: { $0.profile == profileID && $0.id != home }), !targets.contains(where: { $0.id == home }),
           isUntouched(home) {
            deleteSpace(home)
        }
        // The spaces that came, made ahead of time as at launch, so a swipe
        // or the map shows their rows at once (idea 1109). Spaces turned on
        // above told the window while the list was still the old one, and
        // with Spaces already on (Set Up Like Arc first) nothing told it at
        // all: they stood empty beside this one until Spaces went off and on.
        if sharesEverySpace {
            var shared = Pins.shared(profileID)
            let had = shared
            for item in sidebar.everySpace where !had.contains(where: { Browser.samePin($0, item.url) })
                && !shared.contains(where: { $0.home == item.url.absoluteString }) {
                let host = item.url.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
                shared.append(PinDef(id: UUID(), letter: host.first.map { String($0).uppercased() } ?? "•",
                                     home: item.url.absoluteString, title: item.title, name: item.name, titled: true))
                took.pins += 1
                brought.append(item.url)
            }
            if Pins.setShared(shared, from: self) { sharedPinsChanged() }
        }
        // With Favorites on, Arc's favourites, just given to every space,
        // are favourites here too.
        gatherFavourites()
        if prefs.usesSpaces { preloadSpaces() }
        // Set Up Like Arc pressed before this turned Spaces on, and its Undo
        // would turn them off under the ones that just came.
        if !targets.isEmpty { LikeArc.shared.spacesCame() }
        adoptIcons(for: brought, from: source, profile: profile)
        return took
    }

    /// A space nothing was put in: no pins, and no tab but an empty one.
    func isUntouched(_ id: UUID) -> Bool {
        guard Pins.defs(id).isEmpty, PinFolders.folders(id).isEmpty else { return false }
        if let row = id == spaceID ? tabs : parked[id]?.tabs {
            return row.allSatisfy { $0.pin == nil && $0.isBlank && $0.pending == nil }
        }
        return Session.read(space: id).tabs.allSatisfy { $0.pin == nil && ($0.url.isEmpty || $0.url == "about:blank") }
    }

    /// Another browser's open tabs (see ImportSession.swift, and
    /// MozillaSession for Firefox and Zen), from
    /// the snapshot read when the sheet counted them, into this space (a
    /// Zen tab into the space of its space's name, when there is one): its
    /// pinned tabs as pins, the rest asleep at the end of the row, a grouped
    /// tab in the group of that name, made if missing and folded as it was.
    /// Kept whether or not tab groups are turned on, as takeAsleep keeps
    /// Arc's folders. Nothing twice: a page already in the row, or a pin
    /// already there, isn't added again.
    @discardableResult
    func takeSession(_ snapshot: SessionImport.Snapshot, from source: ImportSource? = nil, profile: String? = nil)
        -> (pins: Int, tabs: Int, groups: Int) {
        let all = snapshot.capped().windows.joined()
        var brought: [URL] = []
        var defs = Pins.defs(spaceID)
        let had = defs
        for page in all where page.pinned && !had.contains(where: { Browser.samePin($0, page.url) })
            && !defs.contains(where: { $0.home == page.url.absoluteString }) {
            let host = page.url.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
            defs.append(PinDef(id: UUID(), letter: host.first.map { String($0).uppercased() } ?? "•",
                               home: page.url.absoluteString, title: page.title, name: nil, titled: true))
            brought.append(page.url)
        }
        let pins = defs.count - had.count
        if pins > 0 {
            Pins.set(spaceID, defs, from: self)
            pinsChanged(in: spaceID)
        }
        // A tab open in one of Zen's spaces goes to the space here of that
        // name — the one its spaces import made, or one you already had —
        // asleep at the end of its row; the rest come into this one
        // (idea 1116).
        var elsewhere: [UUID: [SessionImport.Tab]] = [:]
        var order: [UUID] = []
        var here: [SessionImport.Tab] = []
        for page in all where !page.pinned {
            let name = page.space.flatMap { snapshot.spaceNames[$0] }
            let target = name.flatMap { name in spaces.first { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }?.id }
            if let target, target != spaceID {
                if elsewhere[target] == nil { order.append(target) }
                elsewhere[target, default: []].append(page)
            } else {
                here.append(page)
            }
        }
        var placed = 0
        for target in order {
            let pages = elsewhere[target] ?? []
            placed += takeAsleep(pages.map { page in
                (ArcSidebar.Item(title: page.title, url: page.url), page.group.flatMap { snapshot.groups[$0]?.title })
            }, into: target)
            brought += pages.map(\.url)
        }
        var seen = Set(tabs.compactMap { ($0.pending ?? $0.address)?.absoluteString })
        let new = here.filter { seen.insert($0.url.absoluteString).inserted }
        var groups = tabGroups
        var made: [SessionImport.Token: UUID] = [:]
        func group(_ token: SessionImport.Token?) -> UUID? {
            guard let token, let found = snapshot.groups[token] else { return nil }
            if let id = made[token] { return id }
            let id = groups.first(where: { $0.name == found.title })?.id ?? {
                let fresh = TabGroup(id: UUID(), name: found.title, collapsed: found.collapsed)
                groups.append(fresh)
                return fresh.id
            }()
            made[token] = id
            return id
        }
        tabs += new.map { page in
            let tab = Tab(configuration: Web.configuration(space: spaceID))
            prepare(tab)
            tab.restore(url: page.url, title: page.title)
            tab.groupID = group(page.group)
            return tab
        }
        let newGroups = groups.count - tabGroups.count
        if groups != tabGroups {
            tabGroups = groups
            arrangeGroupedTabs()
        }
        if !new.isEmpty || pins > 0 {
            writeRow(spaceID, session(tabs, active: activeID, groups: tabGroups, splits: splits), now: true)
        }
        brought += new.map(\.url)
        adoptIcons(for: brought, from: source, profile: profile)
        return (pins, new.count + placed, newGroups)
    }

    /// The icons for what Arc's side of the import brought in, from Arc's own
    /// cache, as the bookmarks take theirs (see takeBookmarks). A pin and a
    /// tab read the icon cache as they are made, and these were made a moment
    /// ago, when nothing had been put there for them yet: without this every
    /// one of them wears a letter until its page is opened, which is the only
    /// other way an icon arrives (see Favicons.fetch).
    private func adoptIcons(for urls: [URL], from source: ImportSource?, profile: String?) {
        guard let source, !urls.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            let icons = source.icons(profile: profile, for: urls)
            guard !icons.isEmpty else { return }
            Task { @MainActor in
                for (host, data) in icons { await Favicons.shared.adopt(data, for: host) }
                // The ones made before the icons arrived, now that they are here.
                for tab in self.tabs + self.parkedTabs where tab.icon == nil { tab.adoptIcon() }
                self.objectWillChange.send()
            }
        }
    }

    /// Whether a pin is the one a favourite would make: the same site, and
    /// one address inside the other (mail.google.com and
    /// mail.google.com/mail/u/0/), or failing a site to compare (a file, an
    /// about: page), the same address. github.com/me and github.com/work are
    /// two pins, and stay two. A site is its host without the www. that is
    /// not part of who it is, as a pin's letter already reads it, and its
    /// port: localhost:3000 and localhost:5173 are two sites.
    static func samePin(_ pin: PinDef, _ url: URL) -> Bool {
        guard let home = URL(string: pin.home), let mine = site(of: url), let theirs = site(of: home) else {
            return pin.home == url.absoluteString
        }
        guard mine == theirs else { return false }
        let a = folder(of: url), b = folder(of: home)
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    private static func site(of url: URL) -> String? {
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return url.port.map { "\(name):\($0)" } ?? name
    }

    /// The path, ending in a slash, so that /me is never taken for the start of /media.
    private static func folder(of url: URL) -> String {
        let path = url.path().lowercased()
        return path.hasSuffix("/") ? path : path + "/"
    }

    /// What is open in a space already, in the row takeAsleep adds to.
    private func addresses(in space: UUID, files: Bool) -> Set<String> {
        if !files, let row = space == spaceID ? tabs : parked[space]?.tabs {
            return Set(row.compactMap { ($0.pending ?? $0.address)?.absoluteString })
        }
        return Set((files ? Session.read(space: space) : readRow(space)).tabs.map(\.url))
    }

    /// Pages as tabs at the end of a space's row, asleep: the row on
    /// screen, a parked one, or the one saved for a space not brought up.
    /// With tab groups on, a page from one of Arc's folders goes into the
    /// group of that name in the space, made if there is none; with them
    /// off, the folders stay opened out. Groups are never turned on here.
    /// `files`: a space of another profile no window is in, its row written
    /// straight into the profile's session file. `resting`: a space with
    /// nothing open yet opens on an empty tab beside them, not on the first,
    /// whose page would load as the space is gone to.
    private func takeAsleep(_ items: [(item: ArcSidebar.Item, folder: String?)], into space: UUID, files: Bool = false,
                            resting: Bool = false) -> Int {
        func asleep(_ item: ArcSidebar.Item) -> Tab {
            let tab = Tab(configuration: Web.configuration(space: space))
            prepare(tab)
            tab.restore(url: item.url, title: item.title, name: item.name)
            return tab
        }
        var seen = addresses(in: space, files: files)
        let new = items.filter { seen.insert($0.item.url.absoluteString).inserted }
        /// The group a folder's pages go into, by name, made if missing.
        /// Kept whether or not tab groups are turned on, as the session keeps
        /// them (see Session.Shape.groups): a folder Arc had is a name this
        /// import is the only chance to learn, and turning groups on later
        /// finds it waiting rather than gone.
        func group(_ folder: String?, in groups: inout [TabGroup]) -> UUID? {
            guard let folder else { return nil }
            if let same = groups.first(where: { $0.name == folder }) { return same.id }
            let made = TabGroup(id: UUID(), name: folder, collapsed: false)
            groups.append(made)
            return made.id
        }
        if files {
            var saved = Session.read(space: space)
            var groups = saved.groups ?? []
            if resting, saved.tabs.isEmpty { saved.active = -1 }
            saved.tabs += new.map { page in
                Session.Entry(url: page.item.url.absoluteString, title: page.item.title,
                              name: page.item.name, groupID: group(page.folder, in: &groups))
            }
            saved.groups = groups
            Session.write(now: true, space: space, saved)
            return new.count
        }
        if space == spaceID {
            var groups = tabGroups
            tabs += new.map { page in
                let tab = asleep(page.item)
                tab.groupID = group(page.folder, in: &groups)
                return tab
            }
            if groups != tabGroups {
                tabGroups = groups
                arrangeGroupedTabs()
            }
            writeRow(spaceID, session(tabs, active: activeID, groups: tabGroups, splits: splits), now: true)
            return new.count
        }
        // A parked row's groups are the ones saved for it (see allRows).
        var saved = readRow(space)
        var groups = parked[space]?.groups ?? saved.groups ?? []
        if var row = parked[space] {
            row.tabs += new.map { page in
                let tab = asleep(page.item)
                tab.groupID = group(page.folder, in: &groups)
                return tab
            }
            row.groups = groups
            parked[space] = row
            if groups != (saved.groups ?? []) {
                saved.groups = groups
                writeRow(space, saved, now: true)
            }
            return new.count
        }
        if resting, saved.tabs.isEmpty { saved.active = -1 }
        saved.tabs += new.map { page in
            Session.Entry(url: page.item.url.absoluteString, title: page.item.title,
                          name: page.item.name, groupID: group(page.folder, in: &groups))
        }
        saved.groups = groups
        writeRow(space, saved, now: true)
        return new.count
    }

    // MARK: - this window's rows, wherever they are kept

    /// A space's row as saved: the session files' for the oldest window,
    /// this window's own record for any other.
    func readRow(_ space: UUID) -> Session.Shape {
        usesFiles ? Session.read(space: space) : (record.rows[space.uuidString] ?? Session.Shape(tabs: [], active: 0))
    }

    /// `now`: handed over at once, not a moment from now with whatever else
    /// changes meanwhile (Browsers.saveSoon). Either way the row is encoded
    /// and written off the main thread (see Disk), where a save at every tab
    /// closed, moved or pinned used to hold the window until the file was
    /// on disk. `held` is for the way out, when no queue may be left to
    /// finish it: on the calling thread, on disk when this returns.
    func writeRow(_ space: UUID, _ shape: Session.Shape, now: Bool, held: Bool = false) {
        if usesFiles {
            Session.write(now: held, space: space, shape)
        } else {
            record.rows[space.uuidString] = shape
            if now || held { Browsers.save(now: held) } else { Browsers.saveSoon() }
        }
    }

    /// Every row this window has, by space: the one on screen, the parked
    /// ones, and those saved but not brought up this time. `keeping`, for
    /// a window going away (Windows.retire): each open tab's history too, so
    /// ⇧⌘T brings the window back with Back and Forward where they were.
    func allRows(keeping: Bool = false) -> [String: Session.Shape] {
        var rows: [String: Session.Shape] = [:]
        for space in spaces {
            let saved = readRow(space.id)
            if !saved.tabs.isEmpty { rows[space.id.uuidString] = saved }
        }
        // Tabs lifted into small windows, as writeSession writes them: in a
        // window after the first, its rows are its record (Windows.save).
        // Not for a window going away (`keeping`): ⇧⌘T bringing it back
        // would bring them twice.
        func aside(_ space: UUID, _ row: [Tab]) -> [Tab] { keeping ? [] : lifted(from: space, besides: row) }
        rows[spaceID.uuidString] = session(tabs, active: activeID, own: ownID, groups: tabGroups, splits: splits,
                                           keeping: keeping, aside: aside(spaceID, tabs))
        for (space, row) in parked {
            rows[space.uuidString] = session(row.tabs, active: row.active, groups: row.groups ?? readRow(space).groups,
                                             splits: row.splits, keeping: keeping, aside: aside(space, row.tabs))
        }
        return rows
    }

    /// The oldest window closed: this one is the oldest now, and its rows go
    /// into the session files, every space's — an empty row where it has
    /// none, or the closed window's would come back there.
    func becomePrimary() {
        takeFiles()
        // A launch into a named profile doesn't move where the next one opens.
        if LaunchProfile.profileID == nil { Store.settings.set(spaceID.uuidString, forKey: "space.current") }
        // SwiftUI's window, opened next launch, comes back where this one is.
        window?.saveFrame(usingName: Browsers.sceneID)
    }

    /// The oldest window of its profile closed: this one's rows go into the
    /// profile's session files, every space's — an empty row where it has
    /// none, or the closed window's would come back there.
    func takeFiles() {
        guard !usesFiles else { return }
        let rows = allRows()
        usesFiles = true
        for space in spaces {
            Session.write(now: true, space: space.id, rows[space.id.uuidString] ?? Session.Shape(tabs: [], active: 0))
        }
        record.rows = [:]
    }

    /// The last window of its profile closing, others open: its rows stay
    /// in the profile's files, written now, and nothing it does from here on
    /// touches them — the next window of the profile opens with its tabs.
    func leaveFiles() {
        guard usesFiles else { return }
        flushSession()
        record.rows = allRows()
        usesFiles = false
    }

    /// Its profile has gone with its space (SpaceMove): it writes nothing
    /// more, over a row that is another window's by now.
    func standDown() { retired = true }

    /// Its window closed for good, with others open: every page let go.
    func closeAll() {
        retired = true
        stopAwayWatch()
        dozing?.invalidate()
        dozing = nil
        pressure?.cancel()
        pressure = nil
        cancelDisplay()
        cancelCapture()
        for questions in heldDialogs.values { questions.forEach { $0.dismiss() } }
        heldDialogs = [:]
        dropPaneQuestions()
        if floating != nil { land(covering: false) }
        if pictured != nil { unpicture() }
        closeAllPeeks()
        closeSidePanel(keeping: false)
        SidePanelPages.shared.forget(in: self)
        for tab in tabs + parkedTabs { tab.close() }
        parked = [:]
        splits = []
        tabs = []
    }

    /// `aside`: tabs lifted into small windows, written after the row and
    /// marked as theirs (see dropLifted). `own`: the tab the space comes
    /// back to when it isn't the one in front (see carried), marked too.
    func session(_ tabs: [Tab], active id: Tab.ID?, own: Tab.ID? = nil, groups: [TabGroup]? = nil, splits: [TabSplit] = [],
                         keeping: Bool = false, aside: [Tab] = []) -> Session.Shape {
        var entries: [Session.Entry] = []
        // A row with nothing in front — a space not yet gone to since a fresh
        // start — stays that way in its file, rather than its first tab (a
        // pin) coming to the front next time.
        var active = id == nil ? -1 : 0
        var indices: [Tab.ID: Int] = [:]
        let liftedIDs = Set(aside.map(\.id))
        // Asked once, not for every tab: the pages on screen were worked
        // out again, and the setting read again, three hundred times a save.
        let visible = visibleTabIDs
        let mirrors = prefs.mirrorsTabs
        for tab in tabs + aside {
            guard kept(tab), let url = tab.pending ?? tab.address ?? tab.page?.url else { continue }
            if tab.id == id { active = entries.count }
            indices[tab.id] = entries.count
            entries.append(Session.Entry(
                url: url.absoluteString, title: tab.title, pin: tab.pin, name: tab.name,
                home: tab.pin == nil ? nil : tab.home?.absoluteString, groupID: tab.groupID,
                pinID: tab.pin == nil ? nil : tab.pinID,
                // A page on screen is being looked at now, not when it was
                // arrived at: quitting on it is leaving it.
                touched: visible.contains(tab.id) ? Date() : tab.touched,
                letGo: tab.pin == nil ? tab.letGo : nil,
                listed: tab.pin != nil && tab.listed ? true : nil,
                muted: tab.mutedByHand,
                // Asked for only when the window goes: reading it for every
                // tab at every save would be work for nothing.
                keepsake: keeping ? tab.keepsake.map(Keepsake.init) : nil,
                // Only with Same tabs in every window on: off, the file is
                // what it always was.
                twinID: mirrors && twinnable(tab) ? tab.twinID : nil,
                lifted: liftedIDs.contains(tab.id) ? tab.id : nil,
                unseen: tab.pin != nil && !tab.looked && !visible.contains(tab.id) ? true : nil,
                left: LeftoverTabs.holds(tab) ? true : nil,
                own: own != id && tab.id == own ? true : nil
            ))
        }
        // The tab you were on isn't kept — a private one: the one kept just
        // before it comes back in front, not the first of the row. An empty
        // one stays an empty one, beside the pins (see frontBlank): the tab
        // just before it is the last of the row, often the last page of a
        // folded group, which then came out of its folder in front.
        if let id, let at = tabs.firstIndex(where: { $0.id == id }), indices[id] == nil {
            active = tabs[at].isBlank && !tabs[at].shy ? -1 : max(0, tabs[..<at].filter(kept).count - 1)
        }
        // Only a page written keeps its group, and the groups around that
        // one: those can hold nothing but groups, and were gone after a
        // relaunch, with their names.
        let named = Set(entries.compactMap(\.groupID))
        let keptGroups = groups.map { GroupTree.holding($0, named: named) }
        // The pages of a split that are in the file: an empty page, or a
        // private one, isn't written. Two or more left stay a split, their
        // shares made up between them; one alone comes back as a tab.
        let savedSplits = splits.compactMap { pair -> Session.Split? in
            let written = pair.tabs.indices.filter { indices[pair.tabs[$0]] != nil }
            let places = written.compactMap { indices[pair.tabs[$0]] }
            guard places.count >= 2,
                  places == Array(places[0]..<places[0] + places.count) else { return nil }
            let sizes = written.count == pair.tabs.count || pair.sizes.count != pair.tabs.count
                ? pair.sizes : TabSplit.clamp(written.map { pair.sizes[$0] })
            return Session.Split(tabs: places, axis: pair.axis, sizes: sizes,
                                 focused: pair.focused.flatMap { indices[$0] },
                                 together: pair.scrollsTogether ? true : nil, name: pair.name)
        }
        return .init(tabs: entries, active: active, groups: keptGroups, splits: savedSplits)
    }

    /// Whether a tab goes into the session: not a private one or the
    /// bench's, and only a web page, local file or one of Search's own pages.
    /// A sleeping view is blank, so `pending` must win or its page disappears.
    func kept(_ tab: Tab) -> Bool {
        // A tab holding an extension's sign-in answer (Tab.hold) carries its
        // code in the address: that is never written down.
        let url = tab.pending ?? tab.address
        return !tab.shy && !tab.bench && tab.held == nil
            && (url?.scheme?.hasPrefix("http") == true || url?.isFileURL == true || tab.page != nil)
    }

    /// Another space's row. Its groups are the ones in its own file, the
    /// only place a space off screen keeps them: written without them, the
    /// space would lose every group it had.
    func writeSession(now: Bool, space: UUID, row: Parked) {
        guard !isPrivate else { return }
        let groups = row.groups ?? readRow(space).groups
        writeRow(space, session(row.tabs, active: row.active, groups: groups, splits: row.splits,
                                aside: lifted(from: space, besides: row.tabs)), now: now)
        twinsSoon()
    }

    /// The session written a moment from now, for other files.
    func writeSessionSoon() { rememberSession() }

    func rememberSession() {
        // The other windows hear at once; the file waits a moment.
        twinsSoon()
        guard !remembering else { return }
        remembering = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self else { return }
            remembering = false
            writeSession()
        }
    }

    /// The app is quitting. Whatever the debounce above was waiting out, it
    /// stops waiting: this writes straight to disk, on the thread asking to
    /// quit, before there is a process left to finish the wait on its behalf.
    func flushSession() {
        writeSession(now: true, held: true)
    }

    // MARK: - tabs

    /// A pin can be split with: its page goes into the pair as a tab of its
    /// own, and the pin stays where it is (see splittable).
    func canSplit(_ first: Tab, with second: Tab) -> Bool {
        prefs.splitView && first.id != second.id && !first.bench && !second.bench
            && first.shy == second.shy
            && tabs.contains(where: { $0.id == first.id })
            && tabs.contains(where: { $0.id == second.id })
    }

    /// Whether `tab` can go beside `target` on screen: into the split
    /// `target` is in, while it has room, or as a pair with it. Moving
    /// within its own split is always room enough.
    func canJoin(_ tab: Tab, beside target: Tab) -> Bool {
        guard canSplit(tab, with: target) else { return false }
        guard let there = split(for: target) else { return true }
        return there.contains(tab.id) || !there.isFull
    }

    /// The edges of `target`'s page `tab` may be let go at. Any of them on a
    /// page alone, or on the other page of its own pair, which turns it. A
    /// split of more lies one way, all its pages in a row or a column, and
    /// takes another along it only: at the other two edges, as in the
    /// middle, letting go splits nothing (TabDrag). Above or below only
    /// where the window has room for them so.
    func edges(for tab: Tab, beside target: Tab) -> Set<TabSplit.Edge> {
        guard canJoin(tab, beside: target) else { return [] }
        if let there = split(for: target), there.others(than: tab.id).count > 1 { return Set(there.axis.edges) }
        return hasRoom(for: 2, lying: .vertical) ? Set(TabSplit.Edge.allCases) : Set(TabSplit.Axis.horizontal.edges)
    }

    /// Whether this window's pages have room for `count` of them that way.
    private func hasRoom(for count: Int, lying axis: TabSplit.Axis) -> Bool {
        window.flatMap { PaneStage.stages.object(forKey: $0) }?.fits(count, lying: axis) ?? true
    }

    /// Zen's rule for pins: a pin never goes into a pair — it keeps its
    /// place among the pins, in every window (Pins.swift) — but its page
    /// does, as a tab of its own beside the other page. Anything else is
    /// itself. The page that goes is the one the pin had, as it is: a copy
    /// loaded from its address lost what was typed into it, how far it
    /// was scrolled and whatever a web app keeps only in the page (#1573).
    /// The pin gets a fresh tab, asleep at the page it was pinned at, as
    /// ⌘-click on a pin that has wandered gives it one (handOverPin); a
    /// pin of a pinned split keeps its place in that split with it.
    /// `bothPins`: the pair is of two pins, which stay pins as one pinned
    /// split (see pair).
    private func splittable(_ tab: Tab, bothPins: Bool = false) -> Tab {
        guard !bothPins, tab.pin != nil, let home = tab.home ?? tab.address,
              let fresh = handOverPin(tab, home: home, at: tabs.count) else { return tab }
        fresh.restore(url: home, title: fresh.pinTitle ?? (Browser.samePage(home, tab.address) ? tab.title : ""),
                      name: fresh.name)
        replaceSplitMember(tab.id, with: fresh.id)
        return tab
    }

    /// `dragged` beside `target`, at that edge of its page. With `target`
    /// already in a split that has room, `dragged` joins it there, before
    /// `target` or after it the way that split lies, and the pages are made
    /// even; alone, the two make a pair. `joining` false takes `target` out
    /// of its split first, for a pair of exactly these two (see
    /// pairPickedTabs). `dragged` leaves any split it was in. One step for
    /// ⌘Z (see undoableMove).
    func pair(_ dragged: Tab, with target: Tab, at edge: TabSplit.Edge, joining: Bool = true) {
        undoableMove(.split) { join(dragged, with: target, at: edge, joining: joining) }
    }

    /// On its left or its right; in a split one above the other, above it
    /// or below.
    func pair(_ dragged: Tab, with target: Tab, onLeft: Bool, joining: Bool = true) {
        let axis = joining ? split(for: target)?.axis ?? .horizontal : .horizontal
        pair(dragged, with: target, at: axis.edges[onLeft ? 0 : 1], joining: joining)
    }

    /// `pair`, with nothing for ⌘Z: also a closed tab back in its split,
    /// which is an undo itself.
    private func join(_ dragged: Tab, with target: Tab, at edge: TabSplit.Edge, joining: Bool = true) {
        guard joining ? canJoin(dragged, beside: target) : canSplit(dragged, with: target) else { return }
        if floating == dragged.id || floating == target.id { land() }
        // One page of a pair at another edge of the other: the same split,
        // the other way round or turned, with its name and its pins.
        if joining, let at = splits.firstIndex(where: { $0.contains(target.id) }), splits[at].others(than: dragged.id) == [target.id] {
            if splits[at].isBefore(dragged.id, target.id) != edge.before { reverseSplit(at) }
            splits[at].axis = edge.axis
            splits[at].sizes = TabSplit.even(2)
            focusPane(dragged)
            return keepShape(of: dragged)
        }
        // Two unshared pins paired together stay pins, as one pinned split
        // (always rows, since a square has room for one page). A pin paired
        // with anything else sends its page into the pair as a tab of its
        // own, and starts again at home (see splittable).
        let bothPins = dragged.pin != nil && target.pin != nil
            && !dragged.everywhere && !target.everywhere
        let dragged = splittable(dragged, bothPins: bothPins)
        let target = splittable(target, bothPins: bothPins)
        if bothPins {
            if !dragged.listed { setListed(dragged, true) }
            if !target.listed { setListed(target, true) }
        }
        leaveSplit(dragged)
        if !joining { leaveSplit(target, inRow: true) }
        let oldGroup = dragged.groupID
        dragged.groupID = target.groupID
        var row = tabs.filter { $0.id != dragged.id }
        guard let index = row.firstIndex(where: { $0.id == target.id }) else { return }
        row.insert(dragged, at: edge.before ? index : index + 1)
        let members: [Tab.ID]
        if let at = splits.firstIndex(where: { $0.contains(target.id) }) {
            splits[at].insert(dragged.id, beside: target.id, before: edge.before)
            splits[at].focused = dragged.id
            members = splits[at].tabs
        } else {
            members = edge.before ? [dragged.id, target.id] : [target.id, dragged.id]
            splits.append(TabSplit(tabs: members, axis: edge.axis, focused: dragged.id))
        }
        tabs = row
        removeEmptyGroup(oldGroup)
        focusPane(dragged)
        for pane in tabs where members.contains(pane.id) && !pane.isBlank {
            if !pane.wake() { pane.revive() }
        }
        rememberSession()
    }

    /// ⌥⌘N, and Tabs › Split Current Page: on one page, an empty page
    /// beside it (or the two tabs picked, side by side); on a pair, the
    /// pair taken apart, both pages staying as tabs. The key that made the
    /// split puts it away, as ⌘T, ⌘L and ⌘K each put away what they raised
    /// (#912). It used to go to the right-hand page, which ⌃⌘→ already does.
    func splitKey() {
        if pickedSplit == nil, activeSplit != nil, let tab = active { return detachSplit(tab) }
        startSplit()
    }

    func startSplit() {
        // Two to four tabs picked in the column: those side by side.
        if pickedSplit != nil { return pairPickedTabs() }
        guard prefs.splitView, let shown = active, !shown.bench else { return }
        if let pair = activeSplit {
            if let right = tabs.first(where: { $0.id == pair.right }) { focusPane(right) }
            return
        }
        undoableMove(.split) { splitWithEmptyPage(shown) }
    }

    private func splitWithEmptyPage(_ shown: Tab) {
        if floating == shown.id { land() }
        let current = splittable(shown)
        let right = Tab(shy: current.shy,
                        configuration: current.shy ? Web.configuration(shy: true, space: spaceID, store: current.store)
                            : Web.configuration(space: spaceID))
        prepare(right)
        right.groupID = current.groupID
        guard let index = tabs.firstIndex(where: { $0.id == current.id }) else { return }
        splits.append(TabSplit(tabs: [current.id, right.id], focused: right.id))
        tabs.insert(right, at: index + 1)
        focusPane(right)
        editing = true
        typed = ""
        focusRequest += 1
        rememberSession()
    }

    /// Tabs › Split View › Add Page: with a split on screen that has
    /// room, an empty page beside the one with the keys, to its right, as
    /// ⌥⌘N puts one beside a page alone.
    func addPaneToSplit() {
        guard prefs.splitView, let pair = activeSplit, !pair.isFull, let shown = active, !shown.bench else { return }
        undoableMove(.split) { addEmptyPage(to: pair, beside: shown) }
    }

    private func addEmptyPage(to pair: TabSplit, beside shown: Tab) {
        let right = Tab(shy: shown.shy,
                        configuration: shown.shy ? Web.configuration(shy: true, space: spaceID, store: shown.store)
                            : Web.configuration(space: spaceID))
        prepare(right)
        right.groupID = shown.groupID
        guard let index = tabs.firstIndex(where: { $0.id == shown.id }),
              let at = splits.firstIndex(where: { $0.id == pair.id }) else { return }
        splits[at].insert(right.id, beside: shown.id)
        splits[at].focused = right.id
        tabs.insert(right, at: index + 1)
        focusPane(right)
        editing = true
        typed = ""
        focusRequest += 1
        rememberSession()
    }

    /// Add Page to Split View's key, when given one (#1188): on a split
    /// with room, a page more; on a page alone, or tabs picked, a split as
    /// ⌥⌘N starts one. A full split, or a split of the picked tabs' own,
    /// is left as it is: never taken apart.
    func addPaneKey() {
        if pickedSplit == nil, activeSplit != nil { return addPaneToSplit() }
        startSplit()
    }

    /// Whether Add Page to Split View has somewhere to add one.
    var canAddPane: Bool {
        guard let pair = activeSplit, let shown = active else { return false }
        return !pair.isFull && !shown.bench
    }

    /// The whole split taken apart: every page stays, as a tab of its own.
    func detachSplit(_ tab: Tab) {
        guard let index = splits.firstIndex(where: { $0.contains(tab.id) }) else { return }
        splits.remove(at: index)
        rememberSession()
    }

    /// One page out of its split, the others staying together; a split
    /// left with one page is no split, and that page is a tab again. Of a
    /// pair, the same as taking it apart.
    ///
    /// `inRow`: the page stays in the row, where it stood (Remove from Split
    /// View, ⌥-click). One from between the others then goes after
    /// the last of them: a split is written only while its pages stand next
    /// to each other (see holds), and with this one left between them it
    /// was on screen and gone after a relaunch, from pins.json too. The
    /// first page out, or the last, moves nothing. Every other caller takes
    /// the page out of the row, or puts it somewhere, itself.
    func leaveSplit(_ tab: Tab, inRow: Bool = false) {
        guard let index = splits.firstIndex(where: { $0.contains(tab.id) }) else { return }
        var rest = splits[index]
        // Not with Split View off, where the splits only wait and each page
        // has a row of its own: nothing there moves for one put away.
        let stood = inRow && prefs.splitView && Browser.holds(rest, in: tabs)
        if rest.remove(tab.id) {
            if rest.focused == nil, let id = activeID, rest.contains(id) { rest.focused = id }
            splits[index] = rest
            if stood, !Browser.holds(rest, in: tabs) {
                var row = tabs.filter { $0.id != tab.id }
                if let last = row.lastIndex(where: { rest.contains($0.id) }) {
                    row.insert(tab, at: last + 1)
                    rearrangeTabs(row)
                }
            }
        } else {
            splits.remove(at: index)
        }
        rememberSession()
    }

    /// Once a drag of the divider is over, or once an arrow key moved it:
    /// the drag itself is followed by the stage alone (see PaneStage).
    func setSplitFraction(_ id: UUID, fraction: Double) {
        guard fraction.isFinite else { return }
        setSplitSizes(id, [fraction, 1 - fraction])
    }

    /// Each page's share at once, for three or four (two as a fraction).
    /// One step for ⌘Z: the sizes it had.
    func setSplitSizes(_ id: UUID, _ sizes: [Double]) {
        guard let index = splits.firstIndex(where: { $0.id == id }),
              sizes.count == splits[index].tabs.count, sizes.allSatisfy(\.isFinite) else { return }
        let sizes = TabSplit.clamp(sizes)
        guard splits[index].sizes != sizes else { return }
        undoableMove(.resize) { splits[index].sizes = sizes }
        rememberSession()
    }

    func focusPane(_ tab: Tab) {
        guard tabs.contains(where: { $0.id == tab.id }) else { return }
        if let pair = split(for: tab), activeSplit?.id == pair.id {
            guard activeID != tab.id else { return }
            // Both pages of the pair are on screen: a peek that stays with
            // its tab stays over either.
            if peekTab != nil, !prefs.peekStays { closePeek() }
            // Find stays open with what it was looking for, and looks in
            // this page instead (see activeID).
            // The empty page of the pair keeps its words, as select() has it.
            // Before ⌘K is put away: its words are no draft.
            keepDraft()
            clearForPick()
            putFieldAway()
            typed = ""
            activeID = tab.id
            if tab.isBlank { typed = tab.draft }
            tab.touch()
            rememberSession()
        } else {
            select(tab)
        }
    }

    /// An extension asking for a tab to be the one in front. A page of the
    /// pair on screen is in view already: the keys stay where they are, so
    /// an extension can't move typing from one page to the other.
    func activateForExtension(_ tab: Tab) {
        if let pair = activeSplit, pair.contains(tab.id) { return }
        select(tab)
    }

    /// ⌃⌘← and ⌃⌘→: the page next to it on that side, none past the ends.
    /// Of two, the page on that side. ⌃⌘↑ and ⌃⌘↓ the same in a split whose
    /// pages lie one above the other, where the arrows to the sides go on
    /// working: up is left there, as in the column.
    func focusPane(onLeft: Bool) {
        guard let pair = activeSplit, let id = activeID, let at = pair.tabs.firstIndex(of: id) else { return }
        let next = min(max(0, at + (onLeft ? -1 : 1)), pair.tabs.count - 1)
        guard let tab = tabs.first(where: { $0.id == pair.tabs[next] }) else { return }
        focusPane(tab)
    }

    /// ⌥-click on a tab, in the column, across the top or on a pin (#939):
    /// that tab beside the page on screen, as its menu's Open in Split View
    /// does, with no setting, since nothing else answers a modifier click
    /// on a tab. On the page on screen alone, an empty page beside it, as
    /// ⌥⌘N. On a half of the pair on screen, that half out of the pair and
    /// the other page left on screen, as Zen's Alt-click takes a tab out.
    /// A tab that can't go beside it (a private tab beside one that isn't,
    /// the bench's) is chosen as a plain click chooses it.
    func optionClick(_ tab: Tab) {
        clearTabSelection()
        guard prefs.splitView, let current = active, tabs.contains(where: { $0.id == tab.id }) else { return select(tab) }
        if let pair = activeSplit, pair.contains(tab.id) {
            let other = pair.partner(of: tab.id).flatMap { id in tabs.first { $0.id == id } }
            leaveSplit(tab, inRow: true)
            if let other { select(other) }
            return
        }
        guard tab.id == current.id || canJoin(tab, beside: current) else { return select(tab) }
        openInSplit(tab)
    }

    /// A tab's menu › Open in Split View: that tab beside the page on
    /// screen. Asked of the page on screen itself, an empty page beside it.
    func openInSplit(_ tab: Tab) {
        guard prefs.splitView, let current = active else { return }
        if tab.id == current.id { return startSplit() }
        guard split(for: tab)?.contains(current.id) != true else { return focusPane(tab) }
        guard canJoin(tab, beside: current) else { return }
        pair(tab, with: current, onLeft: false)
    }

    /// The tabs picked in the column (⌘- or ⇧-click) that are shown, in the
    /// column's order.
    var pickedTabs: [Tab] {
        selectableTabs.filter { selectedTabIDs.contains($0.id) }
    }

    /// What Tab › Pin Tab and Pin Tab as Row, and their keys, pin: the tab
    /// in front, or every picked tab when it is one of several that can all
    /// be pinned, as their right-click menu does. They pinned the tab in
    /// front alone (#510).
    func pinTargets() -> [Tab] {
        guard let tab = active else { return [] }
        guard tab.pin == nil, isPickedAmongOthers(tab) else { return [tab] }
        let picked = pickedTabs
        return picked.allSatisfy({ $0.pin == nil && $0.isWeb && !$0.shy }) ? picked : [tab]
    }

    /// One of several picked: a press on it waits for the release, as a
    /// click, rather than bringing it forward as the button goes down (see
    /// TabPress), which would drop the others before the drag could take them.
    func isPickedAmongOthers(_ tab: Tab) -> Bool {
        selectedTabIDs.contains(tab.id) && visibleSelectedTabCount > 1
    }

    /// What a drag carries: the tab and its pair, or, when it is one of
    /// several picked, every picked tab of its kind with their pairs, in the
    /// row's order. A pin carried leaves the picked tabs where they are, and
    /// a tab leaves the pins; the picked pins of the other shape (square or
    /// row) stay too, as the shapes don't mix (see joins).
    func carried(with tab: Tab) -> [Tab] {
        let picked = pickedTabs
        guard picked.count > 1, picked.contains(where: { $0.id == tab.id }) else {
            return split(for: tab).map { pair in tabs.filter { pair.contains($0.id) } } ?? [tab]
        }
        let ids = Set(picked.filter { $0.pin == nil ? tab.pin == nil : tab.pin != nil && $0.listed == tab.listed }
            .flatMap { split(for: $0)?.tabs ?? [$0.id] })
        return tabs.filter { ids.contains($0.id) }
    }

    /// The tabs picked are already the pages of one split, all of them.
    var pickedTabsArePaired: Bool {
        let picked = pickedTabs
        guard picked.count >= 2, let pair = split(for: picked[0]) else { return false }
        return picked.allSatisfy { pair.contains($0.id) }
    }

    /// Two to four tabs picked that can go side by side: what Open 2 Tabs
    /// (3, 4) in Split View and ⌥⌘N put together. More than a split holds
    /// can't be, so the menu's item is off then and ⌥⌘N does what it does
    /// without a selection.
    var pickedSplit: [Tab]? {
        let picked = pickedTabs
        guard prefs.splitView, (2...TabSplit.most).contains(picked.count), !pickedTabsArePaired,
              picked.dropFirst().allSatisfy({ canSplit($0, with: picked[0]) }) else { return nil }
        return picked
    }

    /// Exactly two picked, of `pickedSplit`.
    var pickedPair: (left: Tab, right: Tab)? {
        guard let picked = pickedSplit, picked.count == 2 else { return nil }
        return (picked[0], picked[1])
    }

    /// The two picked tabs side by side, the first in the column on the
    /// left. Both keep their pages (nothing loads again); either one in
    /// another pair leaves it first, as a drag onto a page's edge does; a
    /// pin stays a pin and its page goes in as a tab (see splittable). The
    /// pair lands where the left one was — where the right one was when the
    /// left is a pin — and the tab asked from has the keys. The selection
    /// is done with.
    func pairPickedTabs(focus asked: Tab? = nil) {
        guard let picked = pickedSplit else { return }
        undoableMove(.split) { pair(picked, focus: asked) }
    }

    private func pair(_ picked: [Tab], focus asked: Tab?) {
        let (left, right) = (picked[0], picked[1])
        clearTabSelection()
        if left.pin != nil && right.pin == nil {
            pair(left, with: right, onLeft: true, joining: false)
        } else {
            pair(right, with: left, onLeft: false, joining: false)
        }
        // The third and fourth after them, in the column's order, each
        // beside the last page of the split (a pin as its page, let go of).
        for tab in picked.dropFirst(2) {
            guard let made = split(for: right) ?? split(for: left),
                  let last = tabs.first(where: { $0.id == made.right }) else { break }
            pair(tab, with: last, onLeft: false)
        }
        if let asked, let made = split(for: asked), activeSplit?.id == made.id {
            focusPane(asked)
        }
    }

    /// The divider's menu › Swap Pages.
    /// Of three or four, the order turned round.
    func swapSplit() {
        guard let pair = activeSplit, let index = splits.firstIndex(where: { $0.id == pair.id }) else { return }
        reverseSplit(index)
        rememberSession()
    }

    private func reverseSplit(_ index: Int) {
        let pair = splits[index]
        let members = pair.tabs.compactMap { id in tabs.first { $0.id == id } }
        guard members.count == pair.tabs.count, let start = tabs.firstIndex(where: { $0.id == pair.left }) else { return }
        splits[index].tabs.reverse()
        splits[index].sizes.reverse()
        var row = tabs.filter { !pair.contains($0.id) }
        row.insert(contentsOf: members.reversed(), at: min(start, row.count))
        tabs = row
    }

    /// The divider's menu › Rotate: side by side to one above the other, and
    /// back, the pages in the order they had, each with its share. Only
    /// where the window has room for them that way: turned without it, all
    /// but one would be gone.
    func rotateSplit() {
        guard let pair = activeSplit, let index = splits.firstIndex(where: { $0.id == pair.id }) else { return }
        guard hasRoom(for: pair.tabs.count, lying: pair.axis.turned) else { return announce("Not enough room to rotate") }
        splits[index].axis = pair.axis.turned
        if let tab = active { keepShape(of: tab) }
    }

    /// The way `tab`'s split lies, changed: a pinned one's at once, as its
    /// name is, for its pins say it in the other windows and on other Macs
    /// (PinDef.stacked), and would say what it was until the session is next
    /// written.
    private func keepShape(of tab: Tab) {
        if pinnedPair(of: tab) != nil { writeSession(now: true) } else { rememberSession() }
    }

    /// A page one place left or right in its split (or up or down), its share
    /// going with it (SplitControls.swift). Of a pair, the same as Swap Pages; of three
    /// or four, only it and its neighbour change places. The column follows,
    /// as it does a swap.
    func moveInSplit(_ tab: Tab, by step: Int) {
        guard let index = splits.firstIndex(where: { $0.contains(tab.id) }) else { return }
        var pair = splits[index]
        guard let at = pair.tabs.firstIndex(of: tab.id), pair.tabs.indices.contains(at + step) else { return }
        let members = pair.tabs.compactMap { id in tabs.first { $0.id == id } }
        guard members.count == pair.tabs.count, let start = tabs.firstIndex(where: { pair.contains($0.id) }) else { return }
        pair.tabs.swapAt(at, at + step)
        if pair.sizes.indices.contains(at), pair.sizes.indices.contains(at + step) { pair.sizes.swapAt(at, at + step) }
        splits[index] = pair
        let moved = pair.tabs.compactMap { id in members.first { $0.id == id } }
        var row = tabs.filter { !pair.contains($0.id) }
        row.insert(contentsOf: moved, at: min(start, row.count))
        tabs = row
        rememberSession()
    }

    /// The divider's menu › Even Out, or a double-click on it.
    func evenSplit() {
        guard let pair = activeSplit else { return }
        setSplitSizes(pair.id, TabSplit.even(pair.tabs.count))
    }

    /// The divider's menu › Scroll Together, and the same line in a split
    /// tab's own menu: on, a page of this split scrolled takes the others
    /// with it (see scrollTogether). Decided per split and off until asked
    /// for, not a setting: it is for two versions of one page side by side,
    /// and wrong for any other two.
    func toggleScrollTogether() {
        guard let pair = activeSplit, let index = splits.firstIndex(where: { $0.id == pair.id }) else { return }
        splits[index].scrollsTogether.toggle()
        rememberSession()
    }

    /// One page of a split with Scroll Together on went down (or up) by
    /// `dy` under your hand: the others go by as much, each as far as it
    /// can, so pages lined up before it was turned on stay lined up. Each
    /// marks where it was put, and its own word of that scroll is then known
    /// as an echo and goes no further (see ScrollRelay.script): the pages
    /// never push one another back and forth.
    func scrollTogether(from tab: Tab, by dy: Double) {
        guard prefs.splitView, dy.isFinite, dy != 0,
              let pair = split(for: tab), pair.scrollsTogether else { return }
        let script = ScrollRelay.follow(by: dy)
        for id in pair.others(than: tab.id) {
            guard let web = tabs.first(where: { $0.id == id })?.built else { continue }
            web.evaluateInSearch(script)
        }
    }

    /// The divider's menu › Close Both. Remembered as one, as Close Tabs
    /// Below is, so one ⇧⌘T brings both back as the pair they were (see
    /// reopen(batch:)); closed one by one, ⇧⌘T brought back one page alone,
    /// and a second the other, apart.
    func closeSplit() {
        guard let pair = activeSplit else { return }
        let members = pair.tabs.compactMap { id in tabs.first { $0.id == id } }
        sayingHowMany("closed", of: members) {
            closingTogether(.tabs) { _ in
                for tab in members { close(tab) }
            }
        }
    }

    /// An empty page of a pair given an open tab: the tab takes its place,
    /// and the empty one goes. Chosen from the list the empty page shows.
    func fill(_ blank: Tab, with tab: Tab) {
        guard let pair = split(for: blank), blank.isBlank, tab.id != blank.id, !pair.contains(tab.id),
              !tab.bench, tab.shy == blank.shy,
              let at = tabs.firstIndex(where: { $0.id == blank.id }) else { return }
        undoableMove(.split) { put(tab, inPlaceOf: blank, at: at) }
    }

    private func put(_ tab: Tab, inPlaceOf blank: Tab, at: Int) {
        let tab = splittable(tab)
        leaveSplit(tab)
        let oldGroup = tab.groupID
        tab.groupID = blank.groupID
        var row = tabs.filter { $0.id != tab.id }
        let place = row.firstIndex(where: { $0.id == blank.id }) ?? min(at, row.count)
        row[place] = tab
        replaceSplitMember(blank.id, with: tab.id)
        tabs = row
        removeEmptyGroup(oldGroup)
        blank.close()
        activeID = tab.id
        editing = false
        typed = ""
        if !tab.wake() { tab.revive() }
        rememberSession()
    }

    /// The next page, round from the last to the first: of two, the other.
    func focusOtherPane() {
        guard let pair = activeSplit, let id = activeID, let at = pair.tabs.firstIndex(of: id),
              let other = tabs.first(where: { $0.id == pair.tabs[(at + 1) % pair.tabs.count] }) else { return }
        focusPane(other)
    }

    /// `byHand`: a drag let go there, for a pin one step for ⌘Z.
    func moveDisplayedTab(_ tab: Tab, to index: Int, byHand: Bool = false) {
        // A pin goes only where it stays (PinCarry.swift).
        if tab.pin != nil { return movePin(tab, along: index, byHand: byHand) }
        let shown = displayedTabs
        guard shown.indices.contains(index),
              let representative = split(for: tab)?.left ?? (tabs.contains(where: { $0.id == tab.id }) ? tab.id : nil),
              let from = shown.firstIndex(where: { $0.id == representative }), from != index else { return }
        let moving = carried(with: tab)
        let ids = Set(moving.map(\.id))
        // The block lands beside the tab nearest the drop that stays put:
        // with several picked, the place dropped on may be one of their own.
        let passed = from < index ? Array(shown[(from + 1)...index].reversed()) : Array(shown[index..<from])
        guard let anchor = passed.first(where: { !ids.contains($0.id) }), anchor.pin == nil,
              moving.allSatisfy({ $0.pin == nil }) else { return }
        var row = tabs.filter { !ids.contains($0.id) }
        guard let target = row.firstIndex(where: { $0.id == anchor.id }) else { return }
        let targetSize = split(for: anchor)?.tabs.count ?? 1
        row.insert(contentsOf: moving, at: from < index ? target + targetSize : target)
        // Picked tabs from other groups join the carried tab's, or setting
        // the row would put each back in its own (see arrangeGroupedTabs).
        let regrouped = prefs.usesTabGroups
        let previous = regrouped ? Set(moving.compactMap(\.groupID)) : []
        if regrouped { for member in moving { member.groupID = tab.groupID } }
        tabs = row
        for id in previous where id != tab.groupID { removeEmptyGroup(id) }
        rememberSession()
    }

    func dropTabIntoStrip(_ tab: Tab, before target: Tab?) {
        if tab.pin != nil { return dropPinIntoStrip(tab, before: target) }
        guard let sourceIndex = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        if let target {
            guard target.id != tab.id,
                  let targetIndex = tabs.firstIndex(where: { $0.id == target.id }),
                  split(for: tab)?.contains(target.id) != true,
                  target.pin == nil else { return }
            let targetStart = split(for: target).flatMap { pair in tabs.firstIndex { $0.id == pair.left } } ?? targetIndex
            leaveSplit(tab)
            let previousGroup = tab.groupID
            tab.groupID = target.groupID
            var row = tabs.filter { $0.id != tab.id }
            row.insert(tab, at: sourceIndex < targetStart ? targetStart - 1 : targetStart)
            tabs = row
            removeEmptyGroup(previousGroup)
        } else {
            leaveSplit(tab)
            var row = tabs
            row.remove(at: sourceIndex)
            row.append(tab)
            tabs = row
        }
        rememberSession()
    }

    /// A page of a split pinned whole, carried out of it onto another pin or
    /// past the last: out of the split, and where it stays there.
    private func dropPinIntoStrip(_ tab: Tab, before target: Tab?) {
        guard target?.id != tab.id, target.map({ $0.pin != nil && split(for: tab)?.contains($0.id) != true }) ?? true else { return }
        undoableMove {
            leaveSplit(tab)
            let shown = displayedTabs
            guard let from = shown.firstIndex(where: { $0.id == tab.id }) else { return }
            let end = shown.filter { $0.pin != nil }.count
            let before = target.map { split(for: $0)?.left ?? $0.id }.flatMap { id in shown.firstIndex { $0.id == id } } ?? end
            moveDisplayedTab(tab, to: before > from ? before - 1 : before)
        }
    }

    /// ⌘T, the + button and the menu. With the floating field turned on and
    /// a page in front, the field comes up over that page instead of a blank
    /// tab: the tab is made by Return, not by asking for one. Anywhere else
    /// — a blank tab already in front, an extension's new tab page you
    /// chose, or one still to be asked about, whose page needs the tab to
    /// show in — it is an ordinary new tab. From a private tab the field
    /// still comes up for one to be asked about: a private new tab never
    /// asks.
    func launch() {
        comeBackIfShut()
        // Again while it is up: put away, as the key that raised it, the way
        // Spotlight's does. What was typed waits for the next ⌘T (see
        // dismiss()). It used to stay up with what was typed cleared.
        if launching { putAway(); return }
        guard prefs.floatingNewTab, let tab = active, !tab.isBlank, !peekInFront else {
            newTab()
            return
        }
        if #available(macOS 15.4, *), Extensions.of(profileID).newTabPage != nil || (!tab.shy && Extensions.of(profileID).newTabUnaskedAsker != nil) {
            newTab()
            return
        }
        // From ⌘K or ⌘L the words already typed come along, only where they
        // go changes; or else the words a ⌘T put away was left with, selected
        // whole when the field takes the keys, so typing over them costs nothing.
        // Never words from over a private page to a regular one: they would
        // be on screen there, and asked of the search engine for suggestions
        // (upstream Search #2771).
        let words = wordsToCarry ?? (launchDraftIsPrivate && !tab.shy ? "" : launchDraft)
        launchDraft = ""
        // Over the page, even from the address line's field (#1374).
        inlineEdit = false
        reviewing = false
        cancelTabEdit()
        summoning = false
        siteChip = nil
        editing = true
        launching = true
        // After launching, so the list it works out is ⌘T's (see guess()).
        typed = words
        focusRequest += 1
    }

    /// What was typed into ⌘T's field when it was put away without opening
    /// anything: Escape, a click outside, ⌘W or ⌘T again.
    private var launchDraft = ""
    /// Typed over a private page: only another private page gets it back.
    private var launchDraftIsPrivate = false

    /// The tab last in front is private, and so is what is in the field.
    /// Kept, as that tab may be out of the row by the time another is in
    /// front: nothing is, for a moment, when a window's only tab moves away.
    private var wordsArePrivate = false

    /// Another tab is in front, however it came there: words typed over a
    /// private page, or in a private new tab, don't stay in the field over a
    /// regular one. Picking a tab always let go of them, but not a page
    /// opening a window in front, nor the only tab moved to another window
    /// or space, which leaves an empty one with the field still up (upstream
    /// Search #2771).
    private func leavePrivateWords() {
        guard let front = active else { return }
        let crossed = wordsArePrivate && !front.shy
        wordsArePrivate = front.shy
        if crossed, !typed.isEmpty { typed = "" }
    }

    /// The words in the field now up, for another of its keys to carry on
    /// with: ⌘T, ⌘L and ⌘K change where Return goes, not what was typed.
    /// Never the page's own address, which ⌘L put there and nobody typed.
    private var wordsToCarry: String? {
        guard fieldShowing, !typed.trimmingCharacters(in: .whitespaces).isEmpty,
              summoning || launching || typed != shownAddress
        else { return nil }
        return typed
    }

    /// The address ⌘L brings up, its host in its own letters where that is
    /// safe (Address.displayed).
    private var shownAddress: String { fieldPage.map(Address.displayed) ?? "" }

    /// The page ⌘L's field is about. Never a name and password written into
    /// its address: they would be on screen, and in whatever you copy from
    /// there.
    private var fieldPage: URL? {
        guard let url = active?.shownURL,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), parts.user != nil || parts.password != nil
        else { return active?.shownURL }
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    /// The real address, for the whole of one the field shows in another
    /// spelling: copied, cut or dragged out, xn--… goes where every app can
    /// open it. Nil for part of it or for words typed, which go as they are.
    func copiedFieldAddress(_ text: String, selection: NSRange) -> String? {
        guard editing, !launching, !summoning, selection.location == 0, selection.length == (text as NSString).length,
              let page = editingPeek ? peekTab?.shownURL : fieldPage,
              text != page.absoluteString, text == Address.displayed(page)
        else { return nil }
        return page.absoluteString
    }

    /// The field raised over a page put away whole, whichever key raised
    /// it, by that key pressed again. A blank tab's field is the tab, and
    /// stays.
    private func putAway() {
        if launching { dismiss(); return }
        summoning = false
        cycling = false
        guard active?.isBlank == false else { return }
        editing = false
        typed = ""
    }

    func newTab() {
        if websitePopup {
            if active?.shy == true { Browsers.newPrivateWindow() } else { tabDestination.newTab() }
            return
        }
        // The New Tab row of a floating field New Tab in Group raised: the
        // blank tab goes to that group, as Return with a place does.
        if launching, let group = launchGroup {
            editing = false
            newTab(inGroup: group, floating: false)
            return
        }
        // On a private tab, a new one is private too: ⌘T from a page that
        // keeps nothing and landing on one that keeps everything is how a
        // private search ends up in the history. In a private window, always.
        if isPrivate || active?.shy == true {
            newShyTab()
            return
        }
        // Pressed on a pin: its tab closed goes back there (see close).
        let pin = active.flatMap { $0.pin != nil ? $0.id : nil }
        // An extension's new tab page, if one asked and you said yes. One
        // added since that also asks is still asked, over the page it would
        // take the place of: which one has new tabs stays yours to say.
        if #available(macOS 15.4, *), let page = Extensions.of(profileID).newTabPage {
            let tab = open(page, foreground: true)
            tab.overPin = pin
            summoning = false
            // The keys go to the address field, empty, over the extension's
            // page, as Chrome and Safari give a new tab's to theirs (#1627).
            typed = ""
            editing = true
            focusRequest += 1
            ownBoxWatch = tab.id
            rememberSession()
            Extensions.of(profileID).offerNewTabPage(into: tab)
            return
        }
        // Reuse an empty tab at the chosen position: repeated ⌘T must not
        // leave a row of identical empty tabs. Never one in a group: ⌘T's
        // tab is in none, and an empty tab left in a group took the page
        // typed next into it (#1151). Never one with words typed in it
        // either: ⌘T there cleared them and opened nothing (#743). They
        // stay in it, and the new tab is another. With ⌘T always opens
        // another tab (find it in Settings), none is reused, as in Safari.
        if !prefs.newTabEveryTime,
           let blank = tabs.last(where: { $0.isBlank && !$0.bench && !$0.shy && split(for: $0) == nil
                                          && !(prefs.usesTabGroups && group(of: $0) != nil) && !holdsWords($0) }) {
            placeBlank(blank)
            if activeID != blank.id {
                keepDraft()
                leaving()
                blank.overPin = pin
            }
            activeID = blank.id
            summoning = false
            typed = ""
            blank.draft = ""
            editing = false
            focusRequest += 1
            rememberSession()
            // Asked here too: the blank a window opens with is the one the
            // first ⌘T after adding an extension lands on.
            if #available(macOS 15.4, *) { Extensions.of(profileID).offerNewTabPage(into: blank) }
            return
        }
        keepDraft()
        let tab = Tab(configuration: Web.configuration(space: spaceID))
        tab.overPin = pin
        prepare(tab)
        tabs.insert(tab, at: placeForFront())
        leaving()
        activeID = tab.id
        summoning = false
        typed = ""
        editing = false
        focusRequest += 1
        rememberSession()
        if #available(macOS 15.4, *) { Extensions.of(profileID).offerNewTabPage(into: tab) }
    }

    /// The blank in front keeps what was typed in it for when it is gone
    /// back to, as select() keeps it. Not ⌘K's words, which were for
    /// finding a tab.
    private func keepDraft() {
        if !summoning, let here = active, here.isBlank { here.draft = typed }
    }

    /// A new tab with words typed in it: the field's for the one in front
    /// (not ⌘K's), its draft for the others.
    func holdsWords(_ tab: Tab) -> Bool {
        guard tab.id == activeID else { return !tab.draft.isEmpty }
        return !summoning && !typed.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The extension's new tab page ⌘T just opened under the field, until
    /// it has loaded: if it puts the caret in a box of its own as it does,
    /// the field goes away and the keys are the page's (#1714).
    private var ownBoxWatch: Tab.ID?

    /// An extension's new tab page with a search box of its own, focused as
    /// it loads (`autofocus`, or `focus()` from its script): the field over
    /// it is put away, so what you type goes into the page's box, as before
    /// 1.0.22. A page that focuses nothing keeps the field (#1627). Only
    /// while the field is still up, empty, over that same tab: a key already
    /// typed into the field, or another tab, and nothing changes. Asked as
    /// it finishes loading and twice more within a second, for a page whose
    /// script focuses its box a moment later.
    private func watchOwnBox(_ tab: Tab, tries: Int = 3) {
        guard ownBoxWatch == tab.id, activeID == tab.id, editing, typed.isEmpty,
              let web = tab.built
        else { ownBoxWatch = nil; return }
        web.evaluateInSearch(Browser.ownBox) { [weak self, weak tab] value in
            MainActor.assumeIsolated {
                guard let self, let tab else { return }
                guard self.ownBoxWatch == tab.id, self.activeID == tab.id, self.editing, self.typed.isEmpty
                else { return }
                if value as? Bool == true {
                    self.ownBoxWatch = nil
                    self.editing = false
                } else if tries > 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak tab] in
                        guard let self, let tab else { return }
                        self.watchOwnBox(tab, tries: tries - 1)
                    }
                } else {
                    self.ownBoxWatch = nil
                }
            }
        }
    }

    /// Whether the page's focus is in a box you type into: a text field,
    /// a text area or an editable element, looked for through shadow roots.
    static let ownBox = """
    (function () {
      var el = document.activeElement;
      for (var i = 0; el && el.shadowRoot && el.shadowRoot.activeElement && i < 32; i++) el = el.shadowRoot.activeElement;
      if (!el || el === document.body || el === document.documentElement) return false;
      if (el.disabled || el.readOnly) return false;
      if (el.isContentEditable || el.tagName === 'TEXTAREA') return true;
      if (el.tagName !== 'INPUT') return false;
      return ['', 'text', 'search', 'url', 'email', 'tel', 'number'].indexOf((el.getAttribute('type') || '').toLowerCase()) >= 0;
    })()
    """

    /// New Tab in Group, from a group's heading, as Chrome's: a new tab at
    /// the group's end, in front. With the floating field on, over a page,
    /// the field comes up instead and the tab Return makes goes there (see
    /// open's `loose`). Never private: a private tab is in no group.
    /// `floating`: false for a blank tab whatever the setting, as the field's
    /// own New Tab row asks for.
    func newTab(inGroup id: UUID, floating: Bool = true) {
        guard prefs.usesTabGroups, !websitePopup, !isPrivate, tabGroups.contains(where: { $0.id == id }) else { return }
        if floating, let here = active, !here.shy, prefs.floatingNewTab, !here.isBlank, !peekInFront {
            var extensionPage = false
            if #available(macOS 15.4, *) {
                extensionPage = Extensions.of(profileID).newTabPage != nil || Extensions.of(profileID).newTabUnaskedAsker != nil
            }
            if !extensionPage {
                if !launching { launch() }
                if launching {
                    launchGroup = id
                    return
                }
            }
        }
        unfoldGroup(id)
        let tab: Tab
        if #available(macOS 15.4, *), let page = Extensions.of(profileID).newTabPage {
            tab = open(page, foreground: true)
            tab.groupID = id
            let row = tabs.filter { $0.id != tab.id }
            var placed = row
            placed.insert(tab, at: endOfGroup(id, in: row))
            tabs = placed
            // The field over the extension's page takes the keys (#1627).
            editing = true
            ownBoxWatch = tab.id
        } else {
            tab = Tab(configuration: Web.configuration(space: spaceID))
            prepare(tab)
            tab.groupID = id
            tabs.insert(tab, at: endOfGroup(id, in: tabs))
            leaving()
            activeID = tab.id
            editing = false
        }
        summoning = false
        typed = ""
        focusRequest += 1
        writeSession(now: true)
        if #available(macOS 15.4, *) { Extensions.of(profileID).offerNewTabPage(into: tab) }
    }

    /// Just after a group's last tab in `row`, a pair's later page included.
    private func endOfGroup(_ id: UUID, in row: [Tab]) -> Int {
        row.lastIndex { $0.pin == nil && $0.groupID == id }.map { $0 + 1 }
            ?? row.firstIndex { $0.pin == nil } ?? row.count
    }

    /// A new tab given an extension's new tab page, whether blank or showing
    /// another extension's: the page needs a view built from that
    /// extension's configuration, so it is a new tab in the old one's place.
    func replaceNewTab(_ tab: Tab, with url: URL) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let url = Browser.page(url)
        let page = Tab(configuration: Browser.extensionConfiguration(for: url, profileID: profileID) ?? Web.configuration(space: spaceID))
        prepare(page)
        page.groupID = tab.groupID
        replaceSplitMember(tab.id, with: page.id)
        tabs[index] = page
        page.go(to: url)
        if activeID == tab.id { activeID = page.id; editing = false }
    }

    func select(_ tab: Tab, floatPrevious: Bool = true, unfoldGroup: Bool = true) {
        // Watching an agent's page here: back to your tab (AgentLab).
        AgentLab.shared.leave(in: self)
        // Paused from the player and gone to: the pause is the page's now,
        // to play from its own button (Player.swift).
        if tab.stilled { tab.handPause() }
        if let pair = split(for: tab), activeSplit?.id == pair.id, activeID != tab.id {
            focusPane(tab)
            return
        }
        // A folded group opens for the tab you go to in it. With groups off,
        // they are kept as they were and nothing about them is saved.
        if unfoldGroup, prefs.usesTabGroups, let id = tab.groupID, self.unfoldGroup(id) {
            rowsTurned += 1
            writeSession(now: true)
        }
        // A peek is over the tab it was opened from; another tab puts it
        // away, or, with Peek stays with its tab on, hides it until that tab
        // is back (see peekInFront).
        if peekTab != nil, tab.id != activeID, !prefs.peekStays { closePeek() }
        // Before ⌘K is put away below: its words were for finding a tab, not
        // a draft for the blank one it was pressed on.
        if tab.id != activeID, let here = active, here.isBlank {
            if summoning { typed = "" } else { here.draft = typed }
        }
        clearForPick()
        guard tab.id != activeID else { return }
        // With Same tabs in every window, the page itself when another
        // window has it live, rather than a copy; or a card while that
        // window keeps it (PageHandover.swift).
        let (tab, waits) = handOver(tab)
        // An extension's panel opened for one tab goes and comes with it.
        sidePanelFollows(tab)
        // Coming back to the tab whose video is out brings it home first, so
        // it is never lifted and landed in the same breath.
        if floating == tab.id { land() }
        // Not one scrolled past: back in the page, it would play out of sight.
        if pictured == tab.id, !scrolledOut { unpicture() }
        if floatPrevious { leaving() }
        // Asleep here and read in another window since: it wakes where that
        // window is (see Twins.swift).
        if !waits { catchUp(tab) }
        activeID = tab.id
        tab.touch()
        // A tab brought back from last time, or waking from ⌘W while pinned,
        // opens the moment you look at it — and only if there was nothing to
        // wake is this the other case, one whose page quietly died while you
        // were elsewhere, which revive() checks for on its own.
        if !waits, !tab.wake() { tab.revive() }
        // Show the page now rather than after SwiftUI's update (see PaneStage.show(now:)).
        if activeSplit == nil, let window { PaneStage.stages.object(forKey: window)?.show(now: tab) }
        if let pair = activeSplit {
            for other in tabs where pair.contains(other.id) && other.id != tab.id {
                guard !other.isBlank else { continue }
                let (pane, waits) = handOver(other)
                if !waits, !pane.wake() { pane.revive() }
            }
        }
        rememberSession()
        putFieldAway()
        typed = tab.isBlank ? tab.draft : ""
    }

    /// A tab's edit, ⌘K and the sign-in list put away as a tab is picked.
    /// Only what is out: each tells the whole window it changed, even set to
    /// what it was, so a plain pick told it nine times over, and a click on
    /// the tab already in front seven, for nothing.
    private func clearForPick() {
        if editingTab != nil { cancelTabEdit() }
        if summoning { summoning = false }
        if suggesting != nil { suggesting = nil }
        // Back on a tab with the caret still in a box, the list may come again.
        looked = nil
    }

    /// ⌘W closes what is in front: a peek, then the tabs picked in the
    /// column, or else the tab. Settings, History and the rest are tabs of
    /// their own, as in Chrome, and ⌘W on one closes it. Escape puts things
    /// away in the same order, so the two keys agree on what is in front.
    func closeFront() {
        // The floating new tab is the thing in front: ⌘W takes it away and
        // leaves the page under it.
        if launching { dismiss(); return }
        // An agent's page watched is in front: ⌘W leaves it. It closed the
        // tab of yours under it, out of sight.
        if watchingAgent { AgentLab.shared.leave(in: self); return }
        // So is the field ⌘L or ⌘K raised over a page. It looks the same
        // whichever key raised it, and ⌘W closed the page under it unless
        // ⌘T had: a hand that learned ⌘W on one lost a tab to the other two.
        // A blank tab's field is the tab itself, and goes with it as before.
        // Asked for, ⌘W goes on to close the page, as in Safari and Chrome,
        // the field put away with it (#355).
        if editing, let tab = active, !tab.isBlank {
            summoning = false
            cycling = false
            editing = false
            typed = ""
            guard prefs.closesTabUnderField else { return }
        }
        if peekInFront { closePeek() }
        else if !pickedTabs.isEmpty { closePickedTabs() }
        else if let tab = active { closeTab(tab) }
    }

    /// Close Tab as a hand asks for it: ⌘W, the cross or a middle click on
    /// the row, the tab's menu. A tab in a group closes as any other does,
    /// and ⇧⌘T brings it back into its group: a group is for now, a pin or
    /// a pin folder for keeping. It was only put away at first, its row left
    /// dimmed, and closed when asked again (idea 398, #1360), which read as
    /// a close that failed.
    func closeTab(_ tab: Tab) { close(tab) }

    /// ⌘T or ⇧⌘N with every window closed. The menus then act on the window
    /// closed last, which is kept while the app runs, and the new tab was
    /// made there unseen until a click on the Dock icon brought the window
    /// back. The window comes back first, as ⌘N brings it. Minimised, it
    /// comes out of the Dock for the same reason (#1527).
    private func comeBackIfShut() {
        guard !isPopup, !tucked else { return }
        if shut {
            Browsers.show(self)
        } else if let window, window.isMiniaturized {
            window.deminiaturize(nil)
        }
    }

    /// Whether Close Tab from a tab's menu would do anything. A loose or
    /// grouped tab always closes; a pin is only put down (see `close(_:)`),
    /// so once it, and its pinned split partner, is asleep at its resting
    /// address and not on screen, the item did nothing at all (#716).
    func canClose(_ tab: Tab) -> Bool {
        guard tab.pin != nil else { return true }
        let members = pinnedPair(of: tab)
            .map { pair in tabs.filter { pair.contains($0.id) } }
            ?? [tab]
        return members.contains { each in
            if !each.asleep || each.id == activeID { return true }
            guard prefs.pinsGoHome || prefs.pinsPeek, let home = each.home else { return false }
            return !Browser.samePage(home, each.address)
        }
    }

    /// Off a pin just put down, onto the tab looked at last.
    /// Ordinary tabs first. Falling back to the most recent tab of any kind
    /// meant closing one pin landed you on another pin, and ⌘W bounced
    /// between the two instead of getting you out of them. With Settings ›
    /// Tabs › Closing a tab goes back to the one before, the tab viewed
    /// before this one, pin or not, as closing any other tab goes back: two
    /// pins open, closing one landed on a new tab rather than the other pin
    /// (idea 1063). Never one put down: that is the bounce.
    private func leave(_ tab: Tab) {
        let others = tabs.filter { $0.id != tab.id && !$0.asleep }
        if prefs.closeGoesBack,
           let id = tabSwitcher.lastLeft(among: Set(others.filter(standsInRow).map(\.id)), other: tab.id),
           let back = others.first(where: { $0.id == id }) {
            select(back)
            return
        }
        let loose = others.filter { $0.pin == nil }
        if let back = (loose.isEmpty ? others : loose).max(by: { $0.touched < $1.touched }) {
            select(back)
        } else {
            newTab()
        }
    }

    /// ⇧⌘W: the whole window, its tabs with it, as the red button closes it.
    func closeWindow() {
        window?.performClose(nil)
    }

    /// ⌘W, or the cross on the tab. Closing the last one leaves a blank tab
    /// behind; closing that blank tab closes the window.
    /// Settings › Tabs › Swipe back closes a tab a link opened: on a tab a
    /// page opened (a target="_blank" link, window.open), back from the page
    /// it opened on is back to before it existed, so a swipe there closes it
    /// and lands on the tab viewed before, as a small window's swipe closes
    /// the window (see PageView.leave). Not on a pin, a sized pop-up, a
    /// coding agent's tab, or a page in another kind of window, whose own
    /// leave, if any, is set by that window. Set each time the tab is
    /// prepared, so a tab moved to another window closes in that one.
    func armSwipeClose(_ tab: Tab) {
        // A small window's page: the window sets its own (Little.swift).
        guard LittleWindow.holding(tab.id) == nil else { return }
        guard prefs.swipeBackCloses, !websitePopup, !isPopup,
              tab.opener != nil, tab.pin == nil, !tab.popup, !tab.agent, !tab.bench else {
            tab.leave = nil
            return
        }
        tab.leave = { [weak self, weak tab] in
            guard let self, let tab, tab.pin == nil, tabs.contains(where: { $0 === tab }) else { return }
            close(tab, goingBack: true)
        }
    }

    /// The switch flipped: every tab already open follows it.
    private func armSwipeCloseEverywhere() {
        for tab in tabs { armSwipeClose(tab) }
        for state in parked.values { for tab in state.tabs { armSwipeClose(tab) } }
    }

    /// Where Escape on a new tab never sent anywhere goes back to: the tab
    /// touched last, of those still open. Not a pin holding no page: put
    /// down with ⌘W, or not opened since launch, it is closed as far as you
    /// can tell, and Escape woke it (#1099). Nil keeps the new tab.
    static func escapeBack(from blank: Tab, among tabs: [Tab]) -> Tab? {
        tabs.filter { $0.id != blank.id && !($0.pin != nil && $0.asleep) }
            .max { $0.touched < $1.touched }
    }

    /// `goingBack`: lands on the tab viewed before this one whatever Settings
    /// says, as a swipe back that closes a link's tab means to.
    ///
    /// `closer`: who the Archive says closed it (Archive.swift). Nil keeps it
    /// out of there: a page that closed itself, or that an extension did, or
    /// one going somewhere it is kept already, isn't one you closed.
    func close(_ tab: Tab, goingBack: Bool = false, by closer: Archived.Closer? = .you) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        // Its peek, hidden or not, goes with it.
        closePeek(of: tab)
        let pair = split(for: tab)
        let partner = pair.flatMap { pair in tabs.first { $0.id == pair.partner(of: tab.id) } }
        // A pin pinned with its pair stays in it (see pin): the pair is
        // put down whole, below.
        let together = pinnedPair(of: tab)
        if together == nil { leaveSplit(tab) }
        heldDialogs.removeValue(forKey: tab.id)?.forEach { $0.dismiss() }
        dropQuestions(for: tab.id)
        dropCertificateAsks(for: tab.id)
        forgetCertificates(for: tab.id)
        AgentAsk.shared.dropForm(in: tab.id)

        // A tab whose page is out in the little window takes the window with
        // it. Left alone, the window would go on holding a page belonging to a
        // tab that no longer exists. Picture in picture goes with the page.
        if floating == tab.id { land(covering: false) }
        if pictured == tab.id { pictured = nil }

        // A pinned tab is not closed by ⌘W — it is put down. The letter keeps
        // its place and the page is let go; if it was the one on screen, you
        // land on whatever you were looking at before. One put down from the
        // row while another tab is on screen leaves you on that tab. Only
        // Unpin takes it out of the row.
        if tab.pin != nil {
            // Put down is also gone home with Settings › Tabs › Pins stay on
            // their site, as Arc's pins are: the pin wakes on the page it was
            // pinned at, not wherever its links had taken it.
            let going = together.map { pair in tabs.filter { pair.contains($0.id) } } ?? [tab]
            let onScreen = going.first { $0.id == activeID }
            for each in going {
                let home = prefs.pinsGoHome || prefs.pinsPeek ? each.home : nil
                // A pin on an extension's page has that extension's
                // configuration, and a website stays blank in a web view
                // created with it. If the pin goes back to a website, give it
                // the normal configuration for its next web view.
                // (The opposite case is Tab.useExtensionConfiguration.)
                let here = each.built?.url ?? each.address
                let leavesExtension = here.flatMap(Browser.extensionHost(of:)) != nil
                    && home.map { Browser.extensionHost(of: $0) == nil } == true
                each.rest(at: home, websiteConfiguration: leavesExtension ? websiteConfiguration(for: each) : nil)
            }
            if let onScreen { leave(onScreen) }
            writeSession(now: true)
            return
        }

        // A panel of its own goes with it, kept behind or up (idea 643).
        if case .page(_, _, let bound?) = sidePanel, bound == tab.id { closeSidePanel(sliding: false) }
        else { SidePanelPages.shared.unbind(tab.id, in: self) }

        if tabs.count == 1 {
            if tab.isBlank {
                closeEmptyWindow(tab)
            } else if prefs.closesWindowWithLast {
                // The window goes with its page still in it, so ⇧⌘T brings
                // both back (Browsers.reopenWindow), as for a window closed
                // after its last, empty tab.
                closeWindow()
            } else {
                let fresh = Tab(configuration: Web.configuration(space: spaceID))
                remember(tab, at: 0, by: closer)
                tab.close()
                adopt(fresh)
                tabs = [fresh]
                activeID = fresh.id
                typed = ""
                removeEmptyGroup(tab.groupID)
            }
            return
        }

        // ⌘T's tab, closed while the pin ⌘T was pressed on is still the tab
        // viewed before it and still open, goes back to that pin, empty or
        // not, whatever else is in the row: the pin is where you were, and
        // the tab's neighbour, a new tab or another pin, woken for it, is
        // not (#286). Never a pin put down since, which closing must not
        // wake (see tabBefore), nor once another tab was looked at between.
        let itsPin = activeID == tab.id
            ? tabBefore(tab, awake: true).flatMap { $0.pin != nil && $0.id == tab.overPin ? $0 : nil } : nil

        // The last tab that isn't a pin, on screen, with only pins left
        // beside it: with Settings › Tabs › Leave a new tab when the last
        // tab closes, the same as the only tab. Landing on its neighbour
        // takes you into a pin you had not asked for, and wakes it if it was
        // asleep. The pins stay where they are; a new tab takes this one's
        // place. Off, the neighbour is picked as before (#537).
        //
        // Tabs in groups are kept as pins are, as Arc keeps its folders: the
        // last loose tab closed beside them leaves a new tab too, switch or
        // no switch. Its neighbour was a page out of a folder, the folder
        // opened for it, and ⌘T then floated its field over that page
        // rather than giving a new tab. An empty tab closed
        // there stays: it is already the new tab closing it would leave, and
        // the window, holding the groups, stays open.
        let kept: (Tab) -> Bool = { $0.pin != nil || self.group(of: $0) != nil }
        let besideGroups = tabs.contains { $0.id != tab.id && $0.pin == nil && self.group(of: $0) != nil }
        // An empty tab closed beside a pin still open (⌘T over the pin, then
        // ⌘W) goes back to that pin, as before, rather than closing the window:
        // it isn't a page, and the pin is where you were (#1577). Closing the
        // last real page still leaves a new tab, and with only pins put down
        // beside it, it closes the window below (#1480).
        let onlyPinsBeside = !tabs.contains { $0.id != tab.id && $0.pin == nil }
        let backToPin = tab.isBlank && !besideGroups && onlyPinsBeside
            && tabs.contains { $0.id != tab.id && $0.pin != nil && !$0.asleep }
        let onlyPins = prefs.newTabAfterLast && !backToPin && onlyPinsBeside
        let onlyKept = besideGroups && !kept(tab) && !tabs.contains { $0.id != tab.id && !kept($0) }
        if activeID == tab.id, itsPin == nil, onlyPins || onlyKept {
            if tab.isBlank {
                if besideGroups {
                    keepEmpty(tab)
                } else {
                    closeEmptyWindow(tab)
                }
                return
            }
            let fresh = Tab(configuration: Web.configuration(space: spaceID))
            prepare(fresh)
            remember(tab, at: index, partner: partner?.id, edge: pair?.edge(of: tab.id, beside: partner?.id), by: closer)
            tab.close()
            tabs[index] = fresh
            activeID = fresh.id
            typed = ""
            removeEmptyGroup(tab.groupID)
            rememberSession()
            return
        }

        // The new tab left by putting the last pin down (see leave), closed
        // with nothing beside it but pins already put down: landing on one
        // woke the pin just put down, and ⌘W went pin, new tab, pin, new tab
        // for ever (#1480). It closes the window, as the only tab does.
        // A pin still open is gone back to, as before: ⌘T then ⌘W over it.
        if activeID == tab.id, tab.isBlank, !besideGroups,
           !tabs.contains(where: { $0.id != tab.id && ($0.pin == nil || !$0.asleep) }) {
            closeEmptyWindow(tab)
            return
        }

        remember(tab, at: index, partner: partner?.id, edge: pair?.edge(of: tab.id, beside: partner?.id), by: closer)
        tab.close()
        tabs.remove(at: index)
        removeEmptyGroup(tab.groupID)
        if activeID == tab.id {
            // The neighbour on the right, or the last one if there is no
            // right — through select(), same as everywhere else you land on
            // a tab, so one that was never built yet actually wakes up
            // instead of sitting there blank until a manual reload. Asked
            // for, the tab viewed before this one comes first, as ⌃Tab
            // would take you there. Search's own pages go back whatever the
            // switch says: History or Settings is called up over what you
            // were doing, as their cards were before 1.0.7. Closing one
            // shouldn't leave you on its neighbour, or on the last tab when
            // ⌘Y brought forward a History tab kept at the end of the row.
            // A page a link just opened in front goes back to the page it
            // came from too, while that is still the tab you were on before
            // it: it was opened at the end of the row, and its neighbour
            // there is a tab you weren't reading.
            let back = tabBefore(tab, awake: true)
            let before = goingBack || prefs.closeGoesBack || tab.page != nil ? back
                : back.flatMap { $0.id == tab.opener ? $0 : nil }
            // The empty tab closed beside a pin still open: that pin, the one
            // viewed last if it is one, never a pin put down (see backToPin).
            let openPin = backToPin
                ? (back.flatMap { $0.pin != nil && !$0.asleep ? $0 : nil } ?? tabs.first { $0.pin != nil && !$0.asleep })
                : nil
            // The last of a group goes to the one before it there rather than
            // out of the group, or into the next one, unfolded for it.
            let right = tabs[min(index, tabs.count - 1)]
            let left = index > 0 ? tabs[index - 1] : right
            let its = group(of: tab)
            let neighbour = its != nil && group(of: right) != its && group(of: left) == its ? left : right
            select(partner ?? itsPin ?? openPin ?? before ?? neighbour)
        }
        rememberSession()
    }

    /// Whether an empty new tab goes when it is left, as in Arc and Safari:
    /// another tab picked, another space, a link landing in a tab of its
    /// own. Not with words typed in it, nor pinned, in a split, a script's
    /// or an agent's; and never the row's only tab, which would leave the
    /// window (a private one too) empty. Another space is the exception:
    /// the row's only tab goes then too, as coming back to an empty row
    /// makes a fresh one (restoreSession), so passing through spaces with
    /// nothing in them leaves no empty tab behind in each (#901).
    func goesWhenLeft(_ tab: Tab, forAnotherSpace: Bool = false) -> Bool {
        tab.isBlank && tab.draft.isEmpty && tab.pin == nil && !tab.bench && !tab.agent
            && split(for: tab) == nil && (tabs.count > 1 || forAnotherSpace && !isPrivate)
            && tabs.contains { $0 === tab }
    }

    /// Whether an empty tab is only the floating field, with Settings ›
    /// New tab in a floating field on: the column draws no row for it. The
    /// window needs a tab under the field when nothing else is open, after
    /// the last tab is closed or the last pin put down, and its "New Tab"
    /// row stood beside the field as a tile of its own (#1659). Left, it
    /// goes (see goesWhenLeft). Not with words kept in it, nor in a group,
    /// a split, a script's or an agent's: those are tabs asked for.
    func floatsAlone(_ tab: Tab) -> Bool {
        prefs.floatingNewTab && tab.isBlank && tab.draft.isEmpty && tab.pin == nil && !tab.bench && !tab.agent
            && split(for: tab) == nil && (!prefs.usesTabGroups || group(of: tab) == nil)
    }

    /// The empty tab just left, if it is still out of sight and still
    /// empty: closed. It has no page, so nothing is kept for ⇧⌘T or ⌘Z
    /// (see remember). It lingered before, a second "New Tab" above the
    /// "+ New Tab" row, from ⌘T and then another tab clicked.
    private func dropLeftBlank(_ id: Tab.ID) {
        guard id != activeID, !visibleTabIDs.contains(id),
              let blank = tabs.first(where: { $0.id == id }), goesWhenLeft(blank) else { return }
        close(blank)
    }

    /// The space on screen being left, with an empty new tab in front: with
    /// words typed in it, it keeps them for when you come back; with none,
    /// it goes (see goesWhenLeft), and the space comes back on the tab you
    /// were on before it. Taken out of the row as the row is parked, not
    /// closed through close(), which would wake that tab here. The tab the
    /// row is parked with in front.
    func leaveBlankForSpace() -> Tab.ID? {
        guard let blank = active, blank.isBlank else { return activeID }
        // As they are now: come back to and typed on, or cleared, it still
        // held those of the last time it was left. Not ⌘K's words.
        keepDraft()
        guard goesWhenLeft(blank, forAnotherSpace: true) else { return activeID }
        let back = tabBefore(blank)?.id
        tabs.removeAll { $0.id == blank.id }
        blank.close()
        removeEmptyGroup(blank.groupID)
        return back ?? (tabs.first { $0.pin == nil } ?? tabs.first)?.id
    }

    /// The empty tab left where closing it would close the window: its
    /// field emptied and given the keyboard, as a new tab's.
    private func keepEmpty(_ tab: Tab) {
        typed = ""
        tab.draft = ""
        editing = false
        focusRequest += 1
    }

    /// Closing the window's last tab, an empty one, closes the window, unless
    /// Settings › Tabs › Keep the window when its last tab closes is on: then
    /// the tab stays, as in Arc, and ⇧⌘W is how the window goes (idea 1102).
    private func closeEmptyWindow(_ tab: Tab) {
        if keepsEmptyTab { keepEmpty(tab) } else { NSApp.keyWindow?.performClose(nil) }
    }

    /// Whether the window's last tab, an empty one, stays when it is closed:
    /// also in a window with other spaces, which all went with the window
    /// when the empty tab of one was closed (#1548).
    var keepsEmptyTab: Bool {
        prefs.keepWindowAfterLast || (showsSpaces && !isPopup && spaces.count > 1)
    }

    /// Everything but this one. Pinned tabs are put down rather than removed —
    /// they are not open pages so much as places kept.
    func closeOthers(but keep: Tab) { closeOthers(but: [keep]) }

    /// Everything but the tabs picked in the column, and the pages paired
    /// with them, as Close Other Tabs leaves one. Remembered as one, as
    /// Close Tabs Below is: one ⇧⌘T brings every tab back, in its group.
    func closeOthers(but keep: [Tab]) {
        guard let first = keep.first else { return }
        let kept = Set(keep.flatMap { split(for: $0)?.tabs ?? [$0.id] })
        let front = keep.first { $0.id == activeID } ?? first
        let going = tabs.filter { !kept.contains($0.id) }
        sayingHowMany("closed", of: going) {
            closingTogether(.tabs) { _ in
                // In here, so the tab you were on, if it goes, comes back in front.
                select(front)
                // The list is read once: closing walks the row and can add to
                // it. From the bottom, as Close Tabs Below, for the way back.
                for tab in going.reversed() { close(tab) }
            }
        }
        select(front)
    }

    /// The row already follows the groups' order, including folded members.
    /// Both pages of the clicked split stay; pins keep their places too.
    func tabsBelow(_ tab: Tab) -> [Tab] {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return [] }
        let members = split(for: tab)?.tabs ?? []
        let end = members.compactMap { id in tabs.firstIndex { $0.id == id } }.max().map { max(index, $0) } ?? index
        return tabs.dropFirst(end + 1).filter { $0.pin == nil }
    }

    func closeTabsBelow(_ tab: Tab) {
        let going = tabsBelow(tab)
        guard !going.isEmpty else { return }
        sayingHowMany("closed", of: going) {
            closingTogether(.tabs) { _ in
                // Move off a page being closed before walking the row, so its
                // neighbours do not wake only to be closed in turn.
                if going.contains(where: { $0.id == activeID }) { select(tab) }
                // Undo inserts in reverse closing order. Closing from the bottom
                // brings them back in order even if tabs above have since gone.
                for page in going.reversed() { close(page) }
            }
        }
    }

    /// ⌘W, or the tab menu's Close Tabs, with tabs picked in the column (⌘-
    /// or ⇧-click): each one closed as ⌘W closes it, a pin put down, and all
    /// remembered as one, so one ⇧⌘T brings them back. The pages on screen
    /// go last: closed first, a neighbour would wake only to be closed.
    func closePickedTabs() {
        let going = pickedTabs, onScreen = visibleTabIDs
        guard !going.isEmpty else { return }
        clearTabSelection()
        sayingHowMany("closed", of: going) {
            closingTogether(.tabs) { _ in
                for tab in going where !onScreen.contains(tab.id) { closeTab(tab) }
                for tab in going where onScreen.contains(tab.id) { closeTab(tab) }
            }
        }
    }

    /// Arc's Clear, on the line above the tabs that come and go: each of
    /// them closed as ⌘W closes it, and all of it remembered as one, so a
    /// single ⇧⌘T puts every tab back. Pins stay, and so does a tab group:
    /// a section you named is one you are keeping. The page on screen goes
    /// last, once an empty tab has taken its place: closed first, a
    /// neighbour would wake only to be closed. With Clear keeps the tab
    /// you're on (off unless turned on), a first click leaves the loose tab
    /// on screen, both halves of a split, and any tabs picked in the column
    /// (⌘- or ⇧-click), and a second click takes them (#1976, #1246).
    func clearTabs() {
        let loose = tabs.filter { $0.pin == nil && !$0.bench && group(of: $0) == nil }
        guard !loose.isEmpty else { return }
        let kept = visibleTabIDs.union(selectedTabIDs)
        let behind = loose.filter { !kept.contains($0.id) }
        let going = prefs.clearKeepsFront && !behind.isEmpty ? behind : loose
        sayingHowMany("cleared", of: going) {
            closingTogether { batch in clear(going, batch: batch) }
        }
    }

    /// The window brought back by the Dock icon, ⌘N or a link after the
    /// last one was closed, with Settings › General › Start with a fresh
    /// window: fresh, as a launch leaves it (see Session.fresh). Pins,
    /// groups and named tabs stay; the others go together, so one ⇧⌘T
    /// brings them back, and a New Tab is in front (#1060). Not in the
    /// Archive, as those a launch leaves out aren't: you closed the window,
    /// not each of them.
    func startFreshAgain() {
        let going = tabs.filter { $0.pin == nil && $0.name == nil && !$0.bench && group(of: $0) == nil }
        if !going.isEmpty { closingTogether { batch in clear(going, batch: batch, by: nil) } }
        if active?.isBlank != true { newTab() }
    }

    /// Tabs closed as one act: remembered together, so
    /// that one ⇧⌘T brings every one of them back (see reopen(batch:)), and
    /// the one you were on, if it went too, in front. Answers with what they
    /// are remembered under.
    @discardableResult
    func closingTogether(_ kind: CloseKind = .clear, _ close: (UUID) -> Void) -> UUID {
        let batch = UUID(), was = activeID
        batching = (batch, kind)
        defer {
            batching = nil
            if let at = ghosts.lastIndex(where: { $0.batch == batch && $0.was == was }) { ghosts[at].front = true }
        }
        archive.together { close(batch) }
        return batch
    }

    private func clear(_ going: [Tab], batch: UUID, by closer: Archived.Closer? = .you) {
        lastClear = (batch, nil)
        for tab in going where !visibleTabIDs.contains(tab.id) { close(tab, by: closer) }
        let onScreen = going.filter { visibleTabIDs.contains($0.id) }
        // Already an empty tab in front: that is where Clear leaves you.
        guard !onScreen.isEmpty, !(onScreen.count == 1 && onScreen[0].isBlank) else { return }
        // After the others went, so it can't reuse an empty one among them.
        // It may still reuse one of yours, in a group: that one is yours to
        // keep, and only a tab Clear made is taken away again by the undo.
        let had = Set(tabs.map(\.id))
        newTab()
        lastClear = (batch, activeID.flatMap { had.contains($0) ? nil : $0 })
        for tab in onScreen where tab.id != activeID { close(tab, by: closer) }
    }

    /// A link let go of over the tabs becomes a tab among them, `unless` it
    /// is this one; at the end of `group`, let go in one.
    func take(_ providers: [NSItemProvider], unless own: String? = nil, inGroup group: UUID? = nil) -> Bool {
        var took = false
        func opened(_ url: URL) {
            let tab = open(url, foreground: true)
            if let group { move(tab, toGroup: group) }
        }
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                took = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    // Words load as a URL too: a group's heading let go here
                    // opened "search-group:…" as a tab (see opens).
                    guard let url, url.absoluteString != own, Self.opens(url) else { return }
                    DispatchQueue.main.async { opened(url) }
                }
            } else if provider.canLoadObject(ofClass: String.self) {
                took = true
                _ = provider.loadObject(ofClass: String.self) { text, _ in
                    guard let text, !Self.ownDrag(text), let url = Address.url(from: text), Self.opens(url) else { return }
                    DispatchQueue.main.async { opened(url) }
                }
            }
        }
        return took
    }

    /// A link let go over the tabs that may open: never script, nor an
    /// extension's page, which would open with that extension's own powers
    /// (a page decides what a link dragged out of it carries), nor what
    /// Lun's own rows carry (ownDrag).
    nonisolated static func opens(_ url: URL) -> Bool {
        !["javascript", "chrome-extension", "webkit-extension"].contains(url.scheme?.lowercased() ?? "")
            && !ownDrag(url.absoluteString)
    }

    /// What Lun's own rows put on the pasteboard as they are dragged, to be
    /// sorted among their own: a bare id (a bookmark, a tile, a space), or
    /// one after a word and a colon (a group's heading, "search-group:").
    nonisolated static func ownDrag(_ text: String) -> Bool {
        let id = text.split(separator: ":", maxSplits: 1).last.map(String.init) ?? text
        guard UUID(uuidString: id) != nil else { return false }
        return id == text || text.dropLast(id.count + 1).allSatisfy { $0.isLetter || $0 == "-" }
    }

    /// ⌘⇧T. Back into the row at the place it left.
    func reopen() {
        // A window closed after the last tab was: the window comes back, as
        // in Safari and Chrome (see Windows.swift). With no tab closed since
        // the launch, that is one closed in a run before.
        let closed = ClosedWindows.shared
        if ghosts.isEmpty { closed.load() }
        if let window = closed.newest(for: profileID), window.at > (ghosts.last?.at ?? .distantPast),
           Browsers.reopenWindow(window.id) { return }
        guard let ghost = ghosts.last else { return }
        reopen(ghost)
    }

    /// Each bulk close has one place in History, however many tabs it held.
    var recentlyClosed: [Ghost] {
        var batches = Set<UUID>()
        return ghosts.reversed().filter { ghost in
            guard let batch = ghost.batch else { return true }
            return batches.insert(batch).inserted
        }
    }

    func closedTitle(for ghost: Ghost) -> String {
        guard let batch = ghost.batch else { return ghost.label }
        let count = ghosts.filter { $0.batch == batch }.count
        switch ghost.kind {
        case .group: return "Closed Group"
        case .clear: return count == 1 ? "Cleared Tab" : "\(count) Cleared Tabs"
        case .tabs: return count == 1 ? "Closed Tab" : "\(count) Closed Tabs"
        }
    }

    /// What ⇧⌘T brings back: one bulk close, or the last tab or window.
    var reopenTitle: String {
        if let window = ClosedWindows.shared.newest(for: profileID), window.at > (ghosts.last?.at ?? .distantPast) {
            return "Reopen Closed Window"
        }
        guard let last = ghosts.last, last.batch != nil else { return "Reopen Closed Tab" }
        return "Reopen \(closedTitle(for: last))"
    }

    /// Everything one bulk close closed, back as it was: each tab
    /// at its place, the newest closed first, so each goes into the row as
    /// it stood just before that tab left it; a closed group comes back
    /// with its first tab, named as it was. They come back asleep, as last
    /// session's tabs do, but for the one you were on, which comes back in
    /// front; the empty tab Clear left there goes, if nothing has been
    /// typed into it. Closed from somewhere else, a pin say, you stay there.
    /// The tabs made, by the ones they were.
    /// `kept`: what a plan's undo holds of them itself (PlanUndo).
    @discardableResult
    func reopen(batch: UUID, kept: [Ghost]? = nil) -> [Tab.ID: Tab] {
        let members = kept ?? ghosts.filter { $0.batch == batch }
        ghosts.removeAll { $0.batch == batch }
        archive.remove(pages: members.map(\.url))
        var back: [Tab.ID: Tab] = [:]
        var front: Tab?
        var regrouped = false
        for ghost in members.reversed() {
            // One of Search's own pages opened again since: it stays the one.
            if let own = InternalPage(url: ghost.url), pageTab(own.kind) != nil { continue }
            let tab = Tab(configuration: Web.configuration(space: spaceID))
            prepare(tab)
            let group = regroup(ghost)
            tab.groupID = group.id
            regrouped = regrouped || group.back
            tab.mutedByHand = ghost.muted
            tab.errand.left = ghost.left
            tab.restore(url: ghost.url, title: ghost.title, name: ghost.name, state: ghost.keepsake?.state)
            tabs.insert(tab, at: safeInsertionIndex(ghost.index))
            if let was = ghost.was { back[was] = tab }
            if ghost.front { front = tab }
            // A pair cleared together: its other half came back just before,
            // beside it already. Made a pair again as it stands, not through
            // pair(), which would take the focus and wake both pages.
            if let id = ghost.partner, let partner = back[id], canSplit(tab, with: partner) {
                if let at = splits.firstIndex(where: { $0.contains(partner.id) }) {
                    // Three or four closed together: into the split the
                    // pages after it already made again.
                    var grown = splits[at]
                    if grown.insert(tab.id, beside: partner.id, before: ghost.edge.before),
                       Browser.holds(grown, in: tabs) { splits[at] = grown }
                } else {
                    let pair = TabSplit(tabs: ghost.edge.before ? [tab.id, partner.id] : [partner.id, tab.id],
                                        axis: ghost.edge.axis, focused: tab.id)
                    if Browser.holds(pair, in: tabs) { splits.append(pair) }
                }
            }
        }
        if regrouped { arrangeGroupedTabs() }
        if let front { select(front) }
        if let clear = lastClear, clear.batch == batch, let id = clear.blank,
           let blank = tabs.first(where: { $0.id == id }), blank.isBlank, blank.draft.isEmpty, activeID != id {
            close(blank)
        }
        // Only this Clear's own undo lets its empty tab go: a Close Group
        // made after it, undone first, leaves the Clear's still to undo.
        if lastClear?.batch == batch { lastClear = nil }
        lastPlan?.follow(back.mapValues(\.id))
        rememberSession()
        return back
    }

    /// One tab or bulk close, from the History menu.
    func reopen(_ ghost: Ghost) {
        // The last thing done is this now, whatever brought it here.
        Browser.lastClose = nil
        if let batch = ghost.batch {
            reopen(batch: batch)
            return
        }
        ghosts.removeAll { $0.id == ghost.id }
        archive.remove(pages: [ghost.url])
        // One of Search's own pages: through show(_:), as ⌘, or ⌘Y opens it,
        // which keeps it one tab of its kind and readies what it lists.
        if let own = InternalPage(url: ghost.url) {
            show(own)
            return
        }
        let tab = Tab(configuration: Web.configuration(space: spaceID))
        prepare(tab)
        let group = regroup(ghost)
        tab.groupID = group.id
        tab.mutedByHand = ghost.muted
        tab.errand.left = ghost.left
        // Named, with or without its history (restore names it as well).
        tab.name = ghost.name
        leaving()
        tabs.insert(tab, at: safeInsertionIndex(ghost.index))
        if group.back { arrangeGroupedTabs() }
        if let was = ghost.was { lastPlan?.follow([was: tab.id]) }
        activeID = tab.id
        editing = false
        typed = ""
        // With its history, the tab wakes as one that slept: the page it
        // was on, Back and Forward, its place on the page. Without (a page
        // still arriving when it closed), from its address.
        if let keepsake = ghost.keepsake {
            tab.restore(url: ghost.url, title: ghost.title, name: ghost.name, state: keepsake.state)
        } else {
            tab.go(to: ghost.url)
        }
        // Back into its split beside the page it was beside, while that page
        // is alone or its split has room. Paired while it still sleeps: the
        // pair wakes it with its history, where a tab already woken was
        // revived from its bare address, Back gone.
        if let id = ghost.partner, let partner = tabs.first(where: { $0.id == id }),
           canJoin(tab, beside: partner) {
            join(tab, with: partner, at: ghost.edge)
        }
        _ = tab.wake()
    }

    /// The group a tab coming back goes into: its own, while groups are on
    /// and it is there to go into. A group closed since comes back first
    /// (closedGroups), named as it was and where it was, opened; `back` says
    /// so, for the row to be arranged around it.
    private func regroup(_ ghost: Ghost) -> (id: UUID?, back: Bool) {
        var back = false
        if prefs.usesTabGroups, let id = ghost.groupID, !tabGroups.contains(where: { $0.id == id }),
           closedGroups[id] != nil {
            // The groups around it that went with it come back too, the
            // outermost first, so each comes back inside the one it was in.
            var chain: [UUID] = []
            var next: UUID? = id
            while let current = next, !tabGroups.contains(where: { $0.id == current }), !chain.contains(current),
                  let closed = closedGroups[current] {
                chain.append(current)
                next = closed.group.parent
            }
            for current in chain.reversed() {
                guard let closed = closedGroups.removeValue(forKey: current) else { continue }
                var group = closed.group
                group.collapsed = false
                tabGroups.insert(group, at: min(closed.at, tabGroups.count))
            }
            back = true
        }
        let id = prefs.usesTabGroups && tabGroups.contains(where: { $0.id == ghost.groupID }) ? ghost.groupID : nil
        return (id, back)
    }

    /// A tab about to close, for ⇧⌘T, and for the Archive when `closer` says
    /// who closed it (see close).
    private func remember(_ tab: Tab, at index: Int, partner: Tab.ID? = nil, edge: TabSplit.Edge? = nil, by closer: Archived.Closer?) {
        // Closed with others, whichever command closes them, a group left
        // with nothing goes too: remembered as its last tab leaves, an empty
        // one as well, at its place among the groups still here.
        if batching != nil { rememberGroupsEmptied(by: tab) }
        // Search's own pages have no address, only their search:// one: kept
        // by that, so ⇧⌘T after closing History brings History back rather
        // than the tab closed before it.
        guard !tab.shy else { return }
        // Before what has no address is left out: an empty tab can be the
        // last of a group whose pages were closed before it.
        rememberGroupsEmptied(by: tab)
        guard let url = tab.address ?? tab.page?.url else { return }
        if let closer { archive(tab, by: closer) }
        ghosts.append(Ghost(url: url, title: tab.title, index: index, groupID: tab.groupID,
                            space: Spaces.owner(of: tab.store), partner: partner, edge: edge ?? .right, was: tab.id, batch: batching?.id,
                            kind: batching?.kind ?? .clear, muted: tab.mutedByHand,
                            keepsake: tab.keepsake.map(Keepsake.init), name: tab.name, left: tab.errand.left))
        // ⌘Z's to undo, while it stays the last thing done. The row is read
        // once the close is through: a tab in front still to be chosen, a
        // bulk close's other tabs still to go.
        if let id = ghosts.last?.id {
            Browser.lastClose = LastClose(browser: self, ghost: id)
            Browser.lastMove = nil
            DispatchQueue.main.async { [weak self] in
                guard let self, Browser.lastClose?.ghost == id else { return }
                Browser.lastClose?.scene = self.closeScene
            }
        }
        // Twelve steps back, a Clear counting as one: its tabs come back
        // together or not at all, however many there were.
        var steps = Set<UUID>()
        let count = ghosts.reduce(0) { total, ghost in
            guard let batch = ghost.batch else { return total + 1 }
            return steps.insert(batch).inserted ? total + 1 : total
        }
        if count > 12, let oldest = ghosts.first {
            if let batch = oldest.batch { ghosts.removeAll { $0.batch == batch } } else { ghosts.removeFirst() }
        }
        dropClosedGroups()
    }

    /// The tabs closed at `since` or after that `going` takes, forgotten
    /// with their history. A bulk close is one act: closed across `since`,
    /// it counts as after it.
    private func forgetGhosts(since: Date, where going: (Ghost) -> Bool) {
        if let plan = lastPlan, plan.at >= since, plan.away.contains(where: going) { lastPlan = nil }
        let batches = Set(ghosts.filter { $0.at >= since }.compactMap(\.batch))
        drop(ghosts: Set(ghosts.filter { going($0) && ($0.at >= since || $0.batch.map(batches.contains) == true) }.map(\.id)))
    }

    /// Pages opened again from the Archive: gone from ⇧⌘T, ⌘Z and Recently
    /// Closed in every window of the profile, which would each bring a
    /// second one.
    func forgetClosed(pages: [URL]) {
        let back = Set(pages.compactMap(History.kept))
        for browser in Browsers.all.filter({ $0 !== self && $0.profileID == profileID }) + [self] {
            browser.drop(ghosts: Set(browser.ghosts.filter { History.kept($0.url).map(back.contains) == true }.map(\.id)))
        }
    }

    /// Closed in a space that goes to another profile (SpaceMove): out of
    /// here, and given to the window it goes to.
    func giveUp(closedIn space: UUID) -> [Ghost] {
        let going = ghosts.filter { $0.space == space }
        drop(ghosts: Set(going.map(\.id)))
        if lastPlan?.space == space { lastPlan = nil }
        return going
    }

    func take(closed: [Ghost]) {
        guard !closed.isEmpty else { return }
        ghosts = (ghosts + closed).sorted { $0.at < $1.at }
    }

    private func drop(ghosts gone: Set<Ghost.ID>) {
        guard !gone.isEmpty else { return }
        ghosts.removeAll { gone.contains($0.id) }
        if let last = Browser.lastClose, gone.contains(last.ghost) { Browser.lastClose = nil }
        if let removed = Browser.removedPin, gone.contains(removed.ghost) { Browser.removedPin = nil }
        dropClosedGroups()
    }

    /// A closed group is kept while a tab that can come back names it or
    /// a group inside it, or while it is still here: Close Group keeps
    /// the groups inside before their tabs have closed.
    private func dropClosedGroups() {
        var named = Set(ghosts.compactMap(\.groupID))
        var next = Array(named)
        while let id = next.popLast() {
            if let parent = closedGroups[id]?.group.parent, named.insert(parent).inserted { next.append(parent) }
        }
        closedGroups = closedGroups.filter { id, _ in named.contains(id) || tabGroups.contains { $0.id == id } }
    }

    /// Dragged from one place in the row to another.
    func move(_ tab: Tab, to index: Int) {
        guard tabs.indices.contains(index) else { return }
        let target = tabs[index]
        let representative = split(for: target)?.left ?? target.id
        guard let destination = displayedTabs.firstIndex(where: { $0.id == representative }) else { return }
        moveDisplayedTab(tab, to: destination)
    }

    /// Put a tab in another space. If its store changes, ask only when the
    /// page has unsaved form entries; the new view then opens in that space.
    func move(_ tab: Tab, toSpace id: UUID, then: (() -> Void)? = nil) {
        guard prefs.usesSpaces, id != spaceID,
              spaces.contains(where: { $0.id == id }),
              tabs.contains(where: { $0.id == tab.id }), !tab.bench,
              tab.address.flatMap({ Browser.extensionHost(of: $0) }) == nil
        else { return }

        let complete: () -> Void = { [weak self, weak tab] in
            guard let self, let tab, self.finishMove(tab, toSpace: id) else { return }
            then?()
            self.offerRule(after: [tab], to: id)
        }
        guard !tab.shy, tab.store !== Spaces.store(for: id) else {
            complete()
            return
        }
        let from = spaceID
        tab.unsaved(onPage: true) { [weak self, weak tab] unsaved in
            guard let self, let tab, self.spaceID == from,
                  self.tabs.contains(where: { $0.id == tab.id }),
                  let destination = self.spaces.first(where: { $0.id == id })
            else { return }
            if unsaved {
                Ask.sure(
                    "Move Tab?",
                    detail: "This page has unsaved form entries. It will reopen in “\(destination.name)” with that Space’s sign-ins, so the entries may be lost.",
                    confirm: "Move",
                    then: complete
                )
            } else {
                complete()
            }
        }
    }

    /// Group menu › Move Group to Space: every tab of a group, in its order,
    /// into another space, where it is the same group — its name, folded or
    /// not — after that space's own groups, at the top there. The groups
    /// inside it go with it, still inside it. As Move to Space for one tab: a
    /// space with other sign-ins asks first only when a page has unsaved
    /// form entries, once for the group.
    func move(group id: UUID, toSpace target: UUID) {
        guard prefs.usesSpaces, target != spaceID,
              let destination = spaces.first(where: { $0.id == target }),
              let group = tabGroups.first(where: { $0.id == id })
        else { return }
        let inside = Set(GroupTree.subtree(of: id, in: tabGroups))
        let members = tabs.filter { $0.groupID.map(inside.contains) == true && $0.pin == nil && !$0.bench
            && $0.address.flatMap({ Browser.extensionHost(of: $0) }) == nil }
        guard !members.isEmpty else { return }
        // Each tab goes in its own group there; the outer one at the top.
        var going: [UUID: TabGroup] = [:]
        for inner in tabGroups where inside.contains(inner.id) { going[inner.id] = inner }
        going[id]?.parent = nil
        let from = spaceID
        let complete: () -> Void = { [weak self] in
            guard let self, self.spaceID == from else { return }
            self.finishGroupMove(group, members.filter { tab in self.tabs.contains { $0.id == tab.id } },
                                 groups: going, to: destination)
        }
        askUnsaved(
            members, goingTo: target, "Move Group?",
            detail: "A page in this group has unsaved form entries. The group will reopen in “\(destination.name)” with that Space’s sign-ins, so the entries may be lost.",
            then: complete
        )
    }

    private func finishGroupMove(_ group: TabGroup, _ members: [Tab], groups: [UUID: TabGroup], to destination: Space) {
        guard !members.isEmpty else { return }
        // The tab on screen goes with the group: the one after the group
        // comes to the front instead, or the one before it, not each of the
        // group's tabs in turn on the way out.
        if let activeID, members.contains(where: { $0.id == activeID }) {
            let ids = Set(members.map(\.id))
            let at = tabs.firstIndex { $0.id == activeID } ?? 0
            let after = tabs[at...].first { !ids.contains($0.id) && standsInRow($0) }
            let before = tabs[..<at].last { !ids.contains($0.id) && standsInRow($0) }
            if let next = after ?? before { select(next, floatPrevious: false) }
        }
        for tab in members {
            finishMove(tab, toSpace: destination.id, group: tab.groupID.flatMap { groups[$0] } ?? group, quietly: true)
        }
        writeSession(now: true)
        if let row = parked[destination.id] { writeSession(now: true, space: destination.id, row: row) }
        announce("Moved \(group.name) to \(destination.name)")
        offerRule(after: members, to: destination.id)
    }

    /// Folder menu › Move Folder to Space (#1471): a pinned folder, the
    /// folders inside it and their pins, in their order, into another
    /// space, where it is the same folder — its name, folded or not, a live
    /// folder's feed — at the top of the rows there, after that space's own
    /// folders. As Move Group to Space: a space with other sign-ins asks
    /// first only when a page has unsaved form entries, once for the folder.
    /// A pin that can't change space (an extension's page, one out in the
    /// little window) stays, at the top of the rows here.
    func move(pinFolder id: UUID, toSpace target: UUID, then: (() -> Void)? = nil) {
        guard takesPinFolderToSpace(id, target), let destination = spaces.first(where: { $0.id == target }) else { return }
        let inside = pinFolderSubtree(id)
        let members = tabs.filter { $0.pin != nil && $0.listed && !$0.everywhere && !$0.bench
            && $0.pinFolder.map(inside.contains) == true
            && $0.address.flatMap({ Browser.extensionHost(of: $0) }) == nil }
        let from = spaceID
        let complete: () -> Void = { [weak self] in
            guard let self, self.spaceID == from, self.pinFolders.contains(where: { $0.id == id }) else { return }
            self.finishPinFolderMove(id, inside, members.filter { tab in self.tabs.contains { $0.id == tab.id } },
                                     to: destination)
            then?()
        }
        askUnsaved(
            members, goingTo: target, "Move Folder?",
            detail: "A page in this folder has unsaved form entries. The folder will reopen in “\(destination.name)” with that Space’s sign-ins, so the entries may be lost.",
            then: complete
        )
    }

    /// Whether Move Folder to Space would take folder `id` to space
    /// `target`: also whether its heading let go on that space's button
    /// at the foot of the column moves it there.
    func takesPinFolderToSpace(_ id: UUID, _ target: UUID) -> Bool {
        showsSpaces && prefs.pinFolders && target != spaceID && spaces.contains { $0.id == target }
            && pinFolders.contains { $0.id == id }
    }

    private func finishPinFolderMove(_ id: UUID, _ inside: Set<UUID>, _ members: [Tab], to destination: Space) {
        let folders = pinFolders
        guard let folder = folders.first(where: { $0.id == id }) else { return }
        // Its folders there before its pins, so each pin arriving finds its
        // own. The outer one at the top, keeping no pins above it: under
        // that space's last folder there (PinTree.interleaved). The ones
        // inside keep theirs, the same pins, which go with them.
        var going = folders.filter { inside.contains($0.id) }
        if let outer = going.firstIndex(where: { $0.id == id }) {
            going[outer].parent = nil
            going[outer].pinsAbove = nil
        }
        PinFolders.set(destination.id, PinFolders.folders(destination.id).filter { !inside.contains($0.id) } + going, from: self)
        if let editing = editingPinFolder, inside.contains(editing) { editingPinFolder = nil }
        // The page on screen goes with the folder: the nearest one staying
        // comes to the front, as for a group.
        if let activeID, members.contains(where: { $0.id == activeID }) {
            let ids = Set(members.map(\.id))
            let at = tabs.firstIndex { $0.id == activeID } ?? 0
            let after = tabs[at...].first { !ids.contains($0.id) && standsInRow($0) }
            let before = tabs[..<at].last { !ids.contains($0.id) && standsInRow($0) }
            if let next = after ?? before { select(next, floatPrevious: false) }
        }
        for tab in members { finishMove(tab, toSpace: destination.id, pinFolder: tab.pinFolder, quietly: true) }
        // What stays is at the top of the rows, as when a folder is deleted.
        for tab in tabs + LittleWindow.parked(beside: self, space: spaceID)
        where tab.pinFolder.map(inside.contains) == true {
            tab.pinFolder = nil
        }
        objectWillChange.send()
        PinFolders.set(spaceID, folders.filter { !inside.contains($0.id) }, from: self)
        arrangePinFolders()
        writeSession(now: true)
        if let row = parked[destination.id] { writeSession(now: true, space: destination.id, row: row) }
        announce("Moved \(folder.name) to \(destination.name)")
        if !members.isEmpty { offerRule(after: members, to: destination.id) }
    }

    /// Move to Space with several tabs picked: each goes as Move to Space
    /// takes one, and a space with other sign-ins asks first only when a
    /// page has unsaved form entries, once for all of them.
    func move(_ moving: [Tab], toSpace id: UUID, then: (() -> Void)? = nil) {
        guard prefs.usesSpaces, id != spaceID,
              let destination = spaces.first(where: { $0.id == id })
        else { return }
        let members = moving.filter { tab in
            tabs.contains { $0.id == tab.id } && !tab.bench && !tab.everywhere
                && tab.address.flatMap({ Browser.extensionHost(of: $0) }) == nil
        }
        guard !members.isEmpty else { return }
        let from = spaceID
        let complete: () -> Void = { [weak self] in
            guard let self, self.spaceID == from else { return }
            let going = members.filter { tab in self.tabs.contains { $0.id == tab.id } }
            guard !going.isEmpty else { return }
            // The tab on screen goes too: the nearest one staying comes to
            // the front, not each of the moving tabs in turn on the way out.
            if let activeID = self.activeID, going.contains(where: { $0.id == activeID }) {
                let ids = Set(going.map(\.id))
                let at = self.tabs.firstIndex { $0.id == activeID } ?? 0
                let after = self.tabs[at...].first { !ids.contains($0.id) && self.standsInRow($0) }
                let before = self.tabs[..<at].last { !ids.contains($0.id) && self.standsInRow($0) }
                if let next = after ?? before { self.select(next, floatPrevious: false) }
            }
            for tab in going { self.finishMove(tab, toSpace: id, quietly: true) }
            self.writeSession(now: true)
            if let row = self.parked[id] { self.writeSession(now: true, space: id, row: row) }
            self.announce("Moved \(going.count) tabs to \(destination.name)")
            then?()
            self.offerRule(after: going, to: id)
        }
        askUnsaved(
            members, goingTo: id, "Move Tabs?",
            detail: "A page among these tabs has unsaved form entries. They will reopen in “\(destination.name)” with that Space’s sign-ins, so the entries may be lost.",
            then: complete
        )
    }

    /// `move`, for tabs going to space `id` together: at once unless one that
    /// reopens there, with other sign-ins, has unsaved form entries. Then
    /// asked first, once for them all, and Cancel moves none.
    private func askUnsaved(_ moving: [Tab], goingTo id: UUID, _ title: String, detail: String, then move: @escaping () -> Void) {
        let store = Spaces.store(for: id)
        let reopening = moving.filter { !$0.shy && $0.store !== store }
        guard !reopening.isEmpty else { return move() }
        var unsaved = false
        var waiting = reopening.count
        for tab in reopening {
            tab.unsaved(onPage: true) { typed in
                if typed { unsaved = true }
                waiting -= 1
                guard waiting == 0 else { return }
                guard unsaved else { return move() }
                Ask.sure(title, detail: detail, confirm: "Move", then: move)
            }
        }
    }

    /// Whether a tab carried down the column can be let go on space `id`'s
    /// button at its foot (#684): another of this window's spaces, and a
    /// tab its menu's Move to Space would take there.
    func takesToSpace(_ tab: Tab, _ id: UUID) -> Bool {
        showsSpaces && id != spaceID && spaces.contains { $0.id == id }
            && tabs.contains { $0.id == tab.id } && !tab.bench && !tab.everywhere
            && tab.address.flatMap({ Browser.extensionHost(of: $0) }) == nil
    }

    /// A tab let go on another space's button: Move to Space, for it, or,
    /// picked with others, for every one picked, as the menu does then.
    func drop(_ tab: Tab, onSpace id: UUID) {
        guard takesToSpace(tab, id) else { return }
        if isPickedAmongOthers(tab) {
            move(pickedTabs, toSpace: id)
        } else {
            move(tab, toSpace: id)
        }
    }

    @discardableResult
    private func finishMove(_ tab: Tab, toSpace id: UUID, group: TabGroup? = nil, pinFolder: UUID? = nil,
                            quietly: Bool = false) -> Bool {
        guard prefs.usesSpaces, id != spaceID,
              let destination = spaces.first(where: { $0.id == id }),
              let index = tabs.firstIndex(where: { $0.id == tab.id })
        else { return false }
        if let web = tab.built { cancelDisplay(for: web) }
        // Its peek, hidden or not, doesn't follow it to another space.
        closePeek(of: tab)
        let partner = split(for: tab).flatMap { pair in tabs.first { $0.id == pair.partner(of: tab.id) } }
        leaveSplit(tab)

        if floating == tab.id { land() }
        if editingTab == tab.id { cancelTabEdit() }
        if activeID == tab.id {
            if let partner {
                select(partner, floatPrevious: false)
            } else if tabs.count > 1 {
                select(tabs[index == tabs.count - 1 ? index - 1 : index + 1], floatPrevious: false)
            } else {
                activeID = nil
            }
        }
        tabs.remove(at: index)
        removeEmptyGroup(tab.groupID)
        if tabs.isEmpty { adopt(Tab(configuration: Web.configuration(space: spaceID))) }

        tab.rehome(in: id)
        tab.errand.used = true
        // Its group stays behind: the space it goes to has groups of its own
        // — unless the whole group is going (Move Group to Space).
        tab.groupID = group?.id
        var row = parked[id] ?? loadRow(id)
        if let group {
            var groups = row.groups ?? readRow(id).groups ?? []
            if !groups.contains(where: { $0.id == group.id }) { groups.append(group) }
            row.groups = groups
        }
        // A pin is that space's pin from now on, in pins.json too: kept only
        // in its row, the next look at the space's pins (another window's
        // change, a change to the shared pins, or a relaunch before the space
        // was opened) found it in no list and closed it.
        // Squares ahead of rows there too (see Browser.tiered).
        // Its folder stays behind, as its group does: at the top of the rows
        // there — unless the whole folder is going (Move Folder to Space).
        tab.pinFolder = pinFolder
        if tab.pin != nil, !tab.everywhere, let pin = pinDefs([tab]).first {
            let defs = Pins.defs(id).filter { $0.id != pin.id } + [pin]
            Pins.set(id, defs.filter { $0.listed != true } + defs.filter { $0.listed == true }, from: self)
        }
        // An empty tab waiting in front there (blankAhead) makes way, as it
        // would for a tab picked: the space opens on the one moved to it.
        if let waiting = row.emptyInFront {
            row.tabs.removeAll { $0 === waiting }
            row.active = nil
            waiting.close()
        }
        let squares = row.tabs.filter { $0.pin != nil && !$0.listed }.count
        let pins = row.tabs.firstIndex { $0.pin == nil } ?? row.tabs.count
        let place = tab.pin == nil ? row.tabs.count : (tab.listed ? pins : squares)
        row.tabs.insert(tab, at: place)
        if row.active == nil { row.active = tab.id }
        parked[id] = row
        landings.land(on: id)

        guard !quietly else { return true }
        writeSession(now: true)
        writeSession(now: true, space: id, row: row)
        announce("Moved to \(destination.name)")
        return true
    }

    // MARK: - a tab to another window

    /// The tab's menu: Move to New Window, or to another window. The tab
    /// goes as it is, page and all, into the other window's row after the
    /// tab it's on, in front there; into a space with other sign-ins it
    /// reopens with those, asking first when a page has unsaved form
    /// entries, as Move to Space does. Not a pin: pins are already in
    /// every window.
    func moveToWindow(_ tab: Tab, _ target: Browser?, at point: NSPoint? = nil) {
        moveToWindow([tab], target, at: point)
    }

    /// Several tabs carried together: all received before the new window
    /// opens, so one drag makes one destination and keeps their order. One
    /// question for them all, and none leaves until it is answered.
    func moveToWindow(_ moving: [Tab], _ target: Browser?, at point: NSPoint? = nil) {
        guard canMove(moving, to: target) else { return }
        // A new window opens in this space: every page is kept.
        guard let target else { return finishWindowMove(moving, nil, at: point) }
        let from = spaceID, to = target.spaceID
        // One every window lists stays here as it is (showTwin).
        askUnsaved(
            moving.filter { !sharesTwin($0, with: target) }, goingTo: to, moving.count == 1 ? "Move Tab?" : "Move Tabs?",
            detail: moving.count == 1
                ? "This page has unsaved form entries. It will reopen in “\(target.space.name)” with that Space’s sign-ins, so the entries may be lost."
                : "A page among these tabs has unsaved form entries. They will reopen in “\(target.space.name)” with that Space’s sign-ins, so the entries may be lost."
        ) { [weak self, weak target] in
            // Either window may have gone to another space, or closed, and a
            // tab with it, while the question was up.
            guard let self, let target, self.spaceID == from, target.spaceID == to, !target.shut, !target.retired else { return }
            let going = moving.filter { tab in self.tabs.contains { $0 === tab } }
            guard self.canMove(going, to: target) else { return }
            self.finishWindowMove(going, target, at: point)
        }
    }

    private func canMove(_ moving: [Tab], to target: Browser?) -> Bool {
        guard !moving.isEmpty, target?.isPopup != true else { return false }
        return moving.allSatisfy { tab in tab.pin == nil && !tab.bench && tabs.contains(where: { $0.id == tab.id }) }
            && target !== self
            && (target != nil || tabs.count > 1 || moving.contains { !$0.isBlank })
            // A window of another profile is another browser: never there.
            && target.map { $0.profileID == profileID } ?? true
            // A private tab only ever into a private window, and the
            // other way round (#352).
            && target.map { $0.isPrivate == isPrivate } ?? true
    }

    private func finishWindowMove(_ moving: [Tab], _ target: Browser?, at point: NSPoint?) {
        let destination = target ?? Browser(record: WindowRecord(space: spaceID), privately: isPrivate)
        for tab in moving {
            // With Same tabs in every window, it is there already: that window
            // goes to it, and this one keeps it (see Twins.swift).
            if !showTwin(tab, in: destination) {
                detach(tab)
                destination.receive(tab)
            }
        }
        if target == nil {
            // Dragged out: the new window where the tab was let go, its row
            // under the hand.
            let frame = point.map { p -> NSRect in
                let size = window?.frame.size ?? NSSize(width: 1180, height: 780)
                let placed = NSRect(x: p.x - 120, y: p.y - size.height + 20, width: size.width, height: size.height)
                // Inside the screen it lands on: let go over a page near the
                // bottom of the screen, a window this size hung off it.
                guard let screen = (NSScreen.screens.first { $0.frame.contains(p) } ?? window?.screen)?.visibleFrame
                else { return placed }
                return Browser.keep(placed, in: screen)
            }
            Browsers.open(destination, frame: frame)
        } else {
            destination.window?.makeKeyAndOrderFront(nil)
        }
    }

    /// A tab dragged out of the row and let go outside this window: into
    /// the window it was let go over, or a new one there, as in Chrome and
    /// Safari. False when it was let go over this window, where the drag
    /// keeps its meaning, or can't leave (a pin).
    ///
    /// `tearing`: pulled down out of the row across the top, or out to the
    /// side of the column, and let go over this window's own page: a window
    /// of its own there too, as Chrome and Safari do (#734). A window that
    /// fills the screen has no outside to let go in, so before, a tab
    /// couldn't leave it by dragging at all.
    /// Another Lun window in front of the page there takes it instead.
    func dragOut(_ tab: Tab, at point: NSPoint = NSEvent.mouseLocation, tearing: Bool = false) -> Bool {
        guard tab.pin == nil, !tab.bench else { return false }
        let past = isPastEdge(point)
        guard past || tearing else { return false }
        // The tabs picked with it go along (#2042); a tab alone goes alone,
        // its split's other page staying here as before (carried would bring it).
        let picked = pickedTabs
        let moving = picked.count > 1 && picked.contains(where: { $0.id == tab.id })
            ? carried(with: tab).filter { $0.pin == nil && !$0.bench } : [tab]
        guard !moving.isEmpty else { return false }
        // Over this window, only a window in front of it at that point counts.
        let over: Browser?
        if past {
            over = movesTo.first { $0.window?.frame.contains(point) == true }
        } else {
            let others = movesTo
            over = Browser.front(at: point, among: Browsers.all.filter { $0.isOpen && $0.window?.frame.contains(point) == true })
                .flatMap { front in others.contains { $0 === front } ? front : nil }
        }
        guard canTearOff(moving, to: over) else { return false }
        // After the drag has let go, not inside it.
        DispatchQueue.main.async { [weak self] in self?.moveToWindow(moving, over, at: point) }
        return true
    }

    /// Whether `moving`, dragged out, can leave this window for `over`, or
    /// for a new window when nil. Into a new window, a real page can go even
    /// as the last tab, a blank tab taking its place here, as Move to New
    /// Window does (#2036); a lone blank tab stays put.
    func canTearOff(_ moving: [Tab], to over: Browser?) -> Bool {
        over != nil || tabs.count > moving.count || moving.contains { !$0.isBlank }
    }

    /// Of the windows at a point, the one in front.
    static func front(at point: NSPoint, among browsers: [Browser]) -> Browser? {
        let order = NSApp.orderedWindows
        return browsers.min { a, b in
            (a.window.flatMap { order.firstIndex(of: $0) } ?? .max) < (b.window.flatMap { order.firstIndex(of: $0) } ?? .max)
        }
    }

    /// A window's frame moved as little as it takes to sit inside `screen`;
    /// one larger than the screen keeps its top left corner on it.
    nonisolated static func keep(_ frame: NSRect, in screen: NSRect) -> NSRect {
        var kept = frame
        kept.origin.x = min(max(frame.minX, screen.minX), max(screen.minX, screen.maxX - frame.width))
        kept.origin.y = max(min(frame.minY, screen.maxY - frame.height), screen.minY)
        if kept.maxY > screen.maxY { kept.origin.y = screen.maxY - frame.height }
        return kept
    }

    /// The other windows a tab of this one can move to: open, of its
    /// profile, and private as this one is or isn't.
    var movesTo: [Browser] {
        Browsers.all.filter { $0 !== self && $0.isOpen && !$0.isPopup && $0.profileID == profileID && $0.isPrivate == isPrivate }
    }

    /// A rect of this window's content, y going down from its top, on the
    /// screen.
    func onScreen(_ rect: CGRect) -> CGRect? {
        guard let frame = window?.frame else { return nil }
        return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Out of this window, with a little slack: a tab let go there leaves it.
    func isPastEdge(_ point: NSPoint) -> Bool {
        guard let window else { return false }
        return !window.frame.insetBy(dx: -12, dy: -12).contains(point)
    }

    /// A lifted tab's small window was closed, or the tab was kept: the
    /// space it came from forgets it. The space on screen and a parked one
    /// are written again without it. One only on disk loses the entry
    /// written for this tab, found by its mark (Session.Entry.lifted): two
    /// tabs can have the same address, and only one of them was lifted.
    func dropLifted(_ tab: Tab, from space: UUID) {
        if space == spaceID {
            writeSession(now: true)
        } else if let row = parked[space] {
            writeSession(now: true, space: space, row: row)
        } else {
            var saved = readRow(space)
            let count = saved.tabs.count
            saved.tabs.removeAll { $0.lifted == tab.id }
            // Not there, as in a space deleted since: nothing to write.
            if saved.tabs.count < count { writeRow(space, saved, now: true) }
        }
    }

    /// Whether Open in Small Window can take this tab: a page of the row,
    /// not a pin (the row's), not a private tab, and a bench tab only on a
    /// test run. The menus ask this too, so they agree with what it does.
    func liftable(_ tab: Tab) -> Bool {
        !isPopup && tab.pin == nil && !tab.shy && tab.isWeb && (!tab.bench || Store.testing)
            && tabs.contains { $0.id == tab.id }
    }

    /// A lifted tab's small window closed: ⇧⌘T brings it back, at the end
    /// of the row, as it would a tab closed there. The Archive is the
    /// column's, and has no small window's page.
    func rememberLifted(_ tab: Tab) { remember(tab, at: tabs.count, by: nil) }

    /// Into the small window a link from another app uses (see Little.swift):
    /// the page as it is, beside this window. Open in Search puts it back.
    /// A pin stays: it is the row's. A bench tab only on a test run.
    func openInLittleWindow(_ tab: Tab) {
        guard liftable(tab) else { return }
        // A tab asleep, or not yet woken since launch, has only its address:
        // the small window draws the page, so the page is loaded first.
        if !tab.wake() { tab.revive() }
        // Its video, in macOS's picture in picture, comes back into the page
        // first: once out of the row, nothing here could bring it back.
        if pictured == tab.id { unpicture() }
        detach(tab)
        LittleWindow.show(tab, for: self, front: !Store.testing, lifted: true)
        writeSession(now: true)
    }

    /// Out of this row, not closed: it is on its way to another window.
    private func detach(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        // Its peek, hidden or not, doesn't follow it to another window.
        closePeek(of: tab)
        if let web = tab.built { cancelDisplay(for: web) }
        let partner = split(for: tab).flatMap { pair in tabs.first { $0.id == pair.partner(of: tab.id) } }
        leaveSplit(tab)
        if floating == tab.id { land() }
        // Out of the row, nothing here could bring it home.
        if pictured == tab.id { unpicture() }
        if editingTab == tab.id { cancelTabEdit() }
        if activeID == tab.id {
            if let partner {
                select(partner, floatPrevious: false)
            } else if tabs.count > 1 {
                select(tabs[index == tabs.count - 1 ? index - 1 : index + 1], floatPrevious: false)
            } else {
                activeID = nil
            }
        }
        tabs.remove(at: index)
        removeEmptyGroup(tab.groupID)
        tab.groupID = nil
        if tabs.isEmpty { adopt(Tab(configuration: Web.configuration(space: spaceID))) }
        writeSession(now: true)
    }

    /// A tab from another window, in front here. The empty tab a new window
    /// starts with makes way for it.
    func receive(_ tab: Tab) {
        prepare(tab)
        tab.errand.used = true
        if !tab.shy { tab.rehome(in: spaceID) }
        // Playing as it came: this window heard nothing start.
        if tab.noisy || tab.stilled { heard(tab, noisy: tab.noisy, stilled: tab.stilled) }
        let blanks = tabs.filter { $0.isBlank && !$0.bench && split(for: $0) == nil }
        tabs.insert(tab, at: placeForNew())
        select(tab, floatPrevious: false)
        if tabs.count - blanks.count == 1 + pinnedCount {
            for blank in blanks { tabs.removeAll { $0 === blank }; blank.close() }
        }
        if let active, active.id == tab.id, tab.asleep { _ = tab.wake() }
        writeSession(now: true)
    }

    /// A section can be made empty, then filled from a tab's menu.
    @discardableResult
    func addTabGroup(containing tab: Tab) -> UUID {
        let id = UUID()
        tabGroups.append(TabGroup(id: id, name: "Group \(tabGroups.count + 1)", collapsed: false))
        editingGroupID = id
        move(tab, toGroup: id)
        // A tab that can't be in a group (a pin, a private one) leaves none behind.
        removeEmptyGroup(id)
        FirstWeek.shared.used(.groups)
        writeSession(now: true)
        return id
    }

    func renameTabGroup(_ id: UUID, to name: String) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        tabGroups[index].name = trimmed
        writeSession(now: true)
    }

    func toggleTabGroup(_ id: UUID) {
        guard let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        tabGroups[index].collapsed.toggle()
        writeSession(now: true)
    }

    func setTabGroupColour(_ id: UUID, to colour: Int) {
        guard Spaces.colours.indices.contains(colour),
              let index = tabGroups.firstIndex(where: { $0.id == id }) else { return }
        let choice: Int? = colour == 0 ? nil : colour
        guard tabGroups[index].colour != choice else { return }
        tabGroups[index].colour = choice
        writeSession(now: true)
    }

    /// Fold All Groups / Unfold All Groups, in the space's menu and the View
    /// menu, as in Arc: every group of the space on screen at once, each
    /// keeping its tabs and its place. A folded group still shows the tab in
    /// front if that is one of its own, as one folded by hand does.
    func foldAllGroups(_ fold: Bool) {
        guard tabGroups.contains(where: { $0.collapsed != fold }) else { return }
        for index in tabGroups.indices where tabGroups[index].collapsed != fold {
            tabGroups[index].collapsed = fold
        }
        writeSession(now: true)
    }

    /// Whether Fold All Groups or Unfold All Groups has anything to do.
    var canFoldAllGroups: Bool { prefs.usesTabGroups && tabGroups.contains { !$0.collapsed } }
    var canUnfoldAllGroups: Bool { prefs.usesTabGroups && tabGroups.contains { $0.collapsed } }

    /// Ungroup Tabs: its tabs, and the groups inside it, go up into the
    /// group that held it (none at the top), where it was.
    func removeTabGroup(_ id: UUID) {
        guard let gone = tabGroups.first(where: { $0.id == id }) else { return }
        for tab in tabs where tab.groupID == id { tab.groupID = gone.parent }
        tabGroups = GroupTree.removing(id, from: tabGroups)
        arrangeGroupedTabs()
        if editingGroupID == id { editingGroupID = nil }
        writeSession(now: true)
    }

    /// Close Group, in a group's menu: the group and every tab in it, each
    /// closed as ⌘W closes it and remembered together, so one ⌘⇧T brings
    /// the group back whole (see closedGroups, reopen(batch:)). The page on screen goes last, as
    /// with Clear, so no neighbour wakes only to be closed.
    /// The groups inside it close with it, and come back with it.
    func closeTabGroup(_ id: UUID) {
        guard let parent = tabGroups.first(where: { $0.id == id }).map(\.parent) else { return }
        let inside = GroupTree.subtree(of: id, in: tabGroups)
        for member in inside {
            if let at = tabGroups.firstIndex(where: { $0.id == member }) { closedGroups[member] = (tabGroups[at], at) }
        }
        let closing = Set(inside)
        let going = tabs.filter { $0.groupID.map(closing.contains) == true }
        let name = closedGroups[id]?.group.name ?? ""
        sayingHowMany("closed", of: going, group: name.isEmpty ? "Group" : name) {
            closingTogether(.group) { _ in
                for tab in going where !visibleTabIDs.contains(tab.id) { close(tab) }
                for tab in going where visibleTabIDs.contains(tab.id) { close(tab) }
            }
        }
        // The groups go with their last tabs; any left go here, the
        // innermost first, and the group that held it if it is now empty.
        for member in inside.reversed() where tabGroups.contains(where: { $0.id == member }) { removeTabGroup(member) }
        removeEmptyGroup(parent)
        writeSession(now: true)
    }

    /// Archive Group, in a group's menu (#1407): the group, the groups
    /// inside it and their tabs out of the row, every page let go, kept in
    /// PutAwayGroups until brought back from the Archive. Not a close: nothing
    /// for ⇧⌘T, which would bring back a second copy of what the list still
    /// holds, and no line there but the group's own.
    func putGroupAway(_ id: UUID) {
        guard prefs.usesTabGroups, !isPrivate, let group = tabGroups.first(where: { $0.id == id }) else { return }
        let inside = GroupTree.subtree(of: id, in: tabGroups)
        let closing = Set(inside)
        let going = tabs.filter { $0.pin == nil && $0.groupID.map(closing.contains) == true }
        var groups = tabGroups.filter { closing.contains($0.id) }
        if let at = groups.firstIndex(where: { $0.id == id }) { groups[at].parent = nil }
        var shape = session(going, active: nil, groups: groups, splits: splits)
        // A group holding only a group is kept, as a fresh start keeps it.
        shape.groups = GroupTree.holding(groups, named: Set(shape.tabs.compactMap(\.groupID)))
        // Only empty or private pages: nothing to bring back.
        guard !shape.tabs.isEmpty else { return }
        PutAwayGroups.shared.add(.init(id: id, name: group.name, space: spaceID, at: Date(), shape: shape))
        // The window stays, on a new tab, when these were its only tabs.
        if !tabs.contains(where: { tab in tab.pin == nil && !going.contains { $0 === tab } }) { newTab() }
        var batch: UUID?
        // Not for ⇧⌘T either: the groups are in the list's keeping, and a
        // tab of one closed before it would bring that one back beside them.
        let closed = closedGroups
        closingTogether(.group) { closing in
            batch = closing
            for tab in going where !visibleTabIDs.contains(tab.id) { close(tab, by: nil) }
            for tab in going where visibleTabIDs.contains(tab.id) { close(tab, by: nil) }
        }
        if let batch { ghosts.removeAll { $0.batch == batch } }
        // Nor its groups, which a tab closed out of one earlier would make
        // again beside the ones the list holds.
        for member in inside { closedGroups[member] = nil }
        if let last = Browser.lastClose, !ghosts.contains(where: { $0.id == last.ghost }) { Browser.lastClose = nil }
        for member in inside.reversed() where tabGroups.contains(where: { $0.id == member }) { removeTabGroup(member) }
        removeEmptyGroup(group.parent)
        closedGroups = closed
        dropClosedGroups()
        writeSession(now: true)
        announce("Archived \(group.name)")
    }

    /// A group put away, back at the end of the row as it was, open, its
    /// tabs asleep as last session's are, and you on its first.
    func bringBack(_ id: UUID) {
        guard prefs.usesTabGroups, !isPrivate,
              PutAwayGroups.shared.all.contains(where: { $0.id == id && $0.space == spaceID }),
              let kept = PutAwayGroups.shared.take(id) else { return }
        var shape = kept.shape
        // A group of the same identity still in the row (one twinned from
        // another window, say) keeps it: these come back as groups of their own.
        var ids: [UUID: UUID] = [:]
        for group in shape.groups ?? [] { ids[group.id] = tabGroups.contains { $0.id == group.id } ? UUID() : group.id }
        let groups = (shape.groups ?? []).map { group -> TabGroup in
            var group = group
            group.id = ids[group.id] ?? group.id
            group.parent = group.parent.flatMap { ids[$0] }
            if group.id == ids[kept.id] { group.collapsed = false }
            return group
        }
        shape.tabs = shape.tabs.map { entry in
            var entry = entry
            entry.groupID = entry.groupID.flatMap { ids[$0] }
            return entry
        }
        let row = restoreRow(shape, space: spaceID, groups: groups)
        guard !row.tabs.isEmpty else { return }
        tabGroups = GroupTree.ordered(tabGroups + groups)
        tabs += row.tabs
        splits += row.splits.filter { Browser.holds($0, in: tabs) }
        arrangeGroupedTabs()
        if let first = row.tabs.first { select(first) }
        writeSession(now: true)
    }

    /// Before a tab closes with others: its group, if this is its last tab,
    /// and each group around that one left holding nothing, remembered for
    /// ⇧⌘T at their places (closedGroups).
    func rememberGroupsEmptied(by page: Tab) {
        var current = group(of: page)
        while let id = current, let at = tabGroups.firstIndex(where: { $0.id == id }) {
            let inside = Set(GroupTree.subtree(of: id, in: tabGroups))
            guard !tabs.contains(where: { $0.id != page.id && $0.pin == nil && $0.groupID.map(inside.contains) == true })
            else { break }
            closedGroups[id] = (tabGroups[at], at)
            current = tabGroups[at].parent
        }
    }

    /// A group opened, and every group around it, so a tab in it is in
    /// sight. Whether anything changed.
    @discardableResult
    func unfoldGroup(_ id: UUID) -> Bool {
        let opening = Set([id] + GroupTree.ancestors(of: id, in: tabGroups))
        guard tabGroups.contains(where: { opening.contains($0.id) && $0.collapsed }) else { return false }
        tabGroups = tabGroups.map { group in
            var group = group
            if opening.contains(group.id) { group.collapsed = false }
            return group
        }
        return true
    }

    /// The groups drawn: every one but those inside a folded group.
    var shownTabGroups: [TabGroup] {
        let groups = tabGroups
        guard groups.contains(where: { $0.parent != nil }) else { return groups }
        return groups.filter { !GroupTree.hidden($0.id, in: groups) }
    }

    /// How far in a group is: 0 at the top.
    func groupDepth(_ id: UUID) -> Int { GroupTree.depth(of: id, in: tabGroups) }

    /// Move Group Into, Move Out of Group, or a group's heading let go on
    /// another's: into `parent` (nil: the top), before the group `before`
    /// there or after its other groups. Never into itself or a group
    /// inside it. The group it goes into opens, as a group a tab goes
    /// into does.
    func nestTabGroup(_ id: UUID, into parent: UUID?, before: UUID? = nil) {
        guard prefs.usesTabGroups, GroupTree.canNest(id, into: parent, in: tabGroups) else { return }
        let moved = GroupTree.nesting(id, into: parent, before: before, in: tabGroups)
        guard moved != tabGroups else { return }
        tabGroups = moved
        if let parent { unfoldGroup(parent) }
        arrangeGroupedTabs()
        writeSession(now: true)
    }

    func move(_ tab: Tab, toGroup id: UUID?) {
        guard tabs.contains(where: { $0.id == tab.id }), tab.pin == nil, !tab.shy, !tab.bench,
              id == nil || tabGroups.contains(where: { $0.id == id }) else { return }
        let previousGroup = tab.groupID
        guard previousGroup != id else { return }
        // A pair is one place in the row: moved into a group or out of one,
        // both halves go, and stay a pair. Dragged apart in the row, one
        // half leaves on its own (see dropTabIntoStrip).
        let partners = split(for: tab).map { pair in tabs.filter { pair.contains($0.id) && $0.id != tab.id } } ?? []
        tab.groupID = id
        for partner in partners { partner.groupID = id }
        removeEmptyGroup(previousGroup)
        arrangeGroupedTabs()
        if let id { unfoldGroup(id) }
        writeSession(now: true)
    }

    /// Insert relative to a visible member, after removing the carried item.
    /// Assign the completed row once: tabs' normalization must not see a half move.
    /// One step for ⌘Z, the tabs picked with it and all (see undoableMove).
    func move(_ tab: Tab, toGroup target: GroupDropTarget, detaching: Bool = false) {
        undoableMove { carry(tab, toGroup: target, detaching: detaching) }
    }

    private func carry(_ tab: Tab, toGroup target: GroupDropTarget, detaching: Bool) {
        guard tabs.contains(where: { $0 === tab }),
              tabGroups.contains(where: { $0.id == target.group }) else { return }
        let moving = detaching ? [tab] : carried(with: tab)
        guard moving.allSatisfy({ $0.pin == nil && !$0.shy && !$0.bench }) else { return }
        let ids = Set(moving.map(\.id))
        var anchor: Tab?
        if let member = target.member {
            guard let found = tabs.first(where: { $0.id == member }),
                  found.groupID == target.group, found.pin == nil, !found.shy, !found.bench else { return }
            if ids.contains(member) { return }
            let pair = split(for: found).flatMap { pair in
                detaching && pair.contains(tab.id) ? nil : pair
            }
            let anchorID = target.after ? pair?.right : pair?.left
            anchor = anchorID.flatMap { id in tabs.first { $0.id == id } } ?? found
        }
        var row = tabs.filter { !ids.contains($0.id) }
        let insertion: Int
        if let anchor, let index = row.firstIndex(where: { $0 === anchor }) {
            insertion = index + (target.after ? 1 : 0)
        } else {
            insertion = row.lastIndex(where: { $0.groupID == target.group }).map { $0 + 1 }
                ?? row.firstIndex(where: { $0.pin == nil }) ?? row.count
        }
        let previous = Set(moving.compactMap(\.groupID))
        if detaching { leaveSplit(tab) }
        for member in moving { member.groupID = target.group }
        row.insert(contentsOf: moving, at: insertion)
        unfoldGroup(target.group)
        tabs = row
        for id in previous where id != target.group { removeEmptyGroup(id) }
        writeSession(now: true)
    }

    /// Carried out of its group and let go among the tabs in none (#1009):
    /// in front of `loose`, or after the last of them. What goes with it
    /// goes too, as into a group: the tabs picked with it, a pair whole. A
    /// group left empty goes, as with Remove from Group.
    func move(_ tab: Tab, outOfGroupBefore loose: Tab.ID?) {
        undoableMove { carry(tab, outOfGroupBefore: loose) }
    }

    private func carry(_ tab: Tab, outOfGroupBefore loose: Tab.ID?) {
        guard prefs.usesTabGroups, tabs.contains(where: { $0 === tab }) else { return }
        let moving = carried(with: tab)
        guard moving.allSatisfy({ $0.pin == nil && !$0.shy && !$0.bench }),
              moving.contains(where: { group(of: $0) != nil }) else { return }
        let ids = Set(moving.map(\.id))
        var row = tabs.filter { !ids.contains($0.id) }
        let insertion = loose.flatMap { id in row.firstIndex { $0.id == id && $0.pin == nil && group(of: $0) == nil } }
            ?? row.count
        let previous = Set(moving.compactMap(\.groupID))
        for member in moving { member.groupID = nil }
        row.insert(contentsOf: moving, at: insertion)
        tabs = row
        for id in previous { removeEmptyGroup(id) }
        writeSession(now: true)
    }

    /// The tab in front, one place up or down among the tabs beside it:
    /// its group's, or the loose ones, and a pin among the pins (nudgePin).
    /// The keys' way to reorder, where there was only dragging. The first
    /// and last stay where they are rather than going round.
    func nudgeTab(_ direction: Int) {
        guard let tab = active else { return }
        guard tab.pin == nil else { return nudgePin(tab, direction) }
        let peers = tabs(in: tab.groupID).filter(standsInRow)
        guard let from = peers.firstIndex(where: { $0.id == tab.id }) else { return }
        move(tab, within: tab.groupID, to: from + direction)
    }

    /// Reorder only among peers in the displayed section. The underlying
    /// tab row remains flat for keyboard shortcuts and the top strip.
    func move(_ tab: Tab, within group: UUID?, to index: Int) {
        let peers = tabs(in: group).filter(standsInRow)
        guard let from = peers.firstIndex(where: { $0.id == tab.id }),
              peers.indices.contains(index), from != index,
              let destination = tabs.firstIndex(where: { $0.id == peers[index].id }) else { return }
        move(tab, to: destination)
    }

    /// Move Out of Group: a group inside another into the group around
    /// that one (none at the top), just after the one it was in.
    func moveTabGroupOut(_ id: UUID) {
        guard let parent = tabGroups.first(where: { $0.id == id })?.parent,
              let outer = tabGroups.first(where: { $0.id == parent }) else { return }
        let siblings = tabGroups.filter { $0.parent == outer.parent && $0.id != id }
        let next = siblings.firstIndex { $0.id == outer.id }.flatMap { siblings.indices.contains($0 + 1) ? siblings[$0 + 1].id : nil }
        nestTabGroup(id, into: outer.parent, before: next)
    }

    /// A group's heading let go on another's, across the top: it takes
    /// that one's place, beside it in the group holding it. Moved down
    /// past it, it goes after it.
    func moveTabGroup(_ id: UUID, to index: Int) {
        guard let from = tabGroups.firstIndex(where: { $0.id == id }),
              tabGroups.indices.contains(index), from != index else { return }
        let target = tabGroups[index]
        guard !GroupTree.subtree(of: id, in: tabGroups).contains(target.id) else { return }
        let siblings = tabGroups.filter { $0.parent == target.parent && $0.id != id }
        let before = index > from
            ? siblings.firstIndex(where: { $0.id == target.id }).flatMap { siblings.indices.contains($0 + 1) ? siblings[$0 + 1].id : nil }
            : target.id
        nestTabGroup(id, into: target.parent, before: before)
    }

    /// The row in the order it is shown: the pins, each group's tabs in the
    /// groups' order, then the tabs in none. The one place that order is
    /// made, run after every change to the row (see `tabs`) and to a group.
    /// Nothing while groups are off: the row stays as you left it.
    func arrangeGroupedTabs(_ on: Bool? = nil) {
        guard on ?? prefs.usesTabGroups else { return }
        let representatives = displayedTabs
        let pins = representatives.filter { $0.pin != nil }
        let buckets = grouping(representatives)
        let grouped = tabGroups.flatMap { buckets[$0.id] ?? [] }
        let ungrouped = buckets[nil] ?? []
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let pairs = prefs.splitView ? Dictionary(splits.map { ($0.left, $0) }, uniquingKeysWith: { first, _ in first }) : [:]
        let order = (pins + grouped + ungrouped).flatMap { tab -> [Tab] in
            guard let pair = pairs[tab.id] else { return [tab] }
            return pair.tabs.compactMap { byID[$0] }
        }
        // Setting the row runs this again, which then finds nothing to do.
        guard !order.elementsEqual(tabs, by: { $0.id == $1.id }) else { return }
        tabs = order
    }

    /// The group a tab is shown in: none for a pin, or for a group this space
    /// doesn't have, which is shown with the loose tabs rather than lost.
    func group(of tab: Tab) -> UUID? {
        guard tab.pin == nil, let id = tab.groupID, tabGroups.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    func tabs(in group: UUID?) -> [Tab] {
        grouped()[group] ?? []
    }

    /// The row by group, worked out once for as long as the row, its groups
    /// and every tab's group and pin stay as they are (Tab.membership): the
    /// column asks for each group's tabs, and with a few hundred tabs in a
    /// dozen groups each asking walked the whole row again.
    private var groupedRow: (membership: UInt64, buckets: [UUID?: [Tab]])?
    private func grouped() -> [UUID?: [Tab]] {
        if let groupedRow, groupedRow.membership == Tab.membership { return groupedRow.buckets }
        let buckets = grouping(tabs)
        groupedRow = (Tab.membership, buckets)
        return buckets
    }

    /// The loose tabs among `row`, by the group each is shown in (nil for
    /// none), in one walk of it: `group(of:)` looks through every group.
    private func grouping(_ row: [Tab]) -> [UUID?: [Tab]] {
        let known = Set(tabGroups.map(\.id))
        var buckets: [UUID?: [Tab]] = [:]
        for tab in row where tab.pin == nil {
            let id = tab.groupID.flatMap { known.contains($0) ? $0 : nil }
            buckets[id, default: []].append(tab)
        }
        return buckets
    }

    /// A folded group shows its name alone — and the tab you are on, if it
    /// is in there, so the page on screen always has its place in the row.
    func visibleTabs(in group: TabGroup) -> [Tab] {
        visible(group, among: tabs(in: group.id), off: pairedOff)
    }

    /// Whether only being in front shows a tab: inside a folded group, or a
    /// folded folder of pins.
    private func foldedAway(_ id: Tab.ID?) -> Bool {
        guard let id, let page = tabs.first(where: { $0.id == id }) else { return false }
        // A split stands where its first page is.
        let first = split(for: page)?.left
        let tab = first.flatMap { first in tabs.first { $0.id == first } } ?? page
        if tab.pin != nil {
            guard let folder = tab.pinFolder else { return false }
            let folders = pinFolders
            let around = Set([folder] + PinTree.ancestors(of: folder, in: folders))
            return folders.contains { $0.collapsed && around.contains($0.id) }
        }
        guard prefs.usesTabGroups, let id = group(of: tab) else { return false }
        let groups = tabGroups
        return groups.contains { $0.id == id && $0.collapsed } || GroupTree.hidden(id, in: groups)
    }

    /// Inside a folded group: nothing. A folded group shows the tab in
    /// front if it is its own or in a group inside it.
    private func visible(_ group: TabGroup, among members: [Tab], off: Set<Tab.ID>) -> [Tab] {
        let nested = tabGroups.contains { $0.parent != nil }
        if nested, GroupTree.hidden(group.id, in: tabGroups) { return [] }
        let shown = members.filter { !off.contains($0.id) }
        guard group.collapsed else { return shown }
        let front = activeSplit?.left ?? activeID
        if let own = shown.first(where: { $0.id == front }) { return [own] }
        guard nested, let front, !off.contains(front), let tab = tabs.first(where: { $0.id == front }),
              let its = self.group(of: tab), GroupTree.ancestors(of: its, in: tabGroups).contains(group.id)
        else { return [] }
        return [tab]
    }

    /// A group lasts as long as its tabs, or a group inside it has some:
    /// the last one gone, it goes too, and so may the group around it.
    func removeEmptyGroup(_ id: UUID?) {
        guard let id, tabGroups.contains(where: { $0.id == id }) else { return }
        let inside = Set(GroupTree.subtree(of: id, in: tabGroups))
        guard !tabs.contains(where: { $0.groupID.map(inside.contains) == true }) else { return }
        let parent = tabGroups.first { $0.id == id }?.parent
        tabGroups.removeAll { inside.contains($0.id) }
        if let editing = editingGroupID, inside.contains(editing) { editingGroupID = nil }
        removeEmptyGroup(parent)
    }

    /// The tabs as they are on screen: with groups on, the ones folded away
    /// in a group are not among them. Tab cycling and selection ranges count
    /// these; number shortcuts also give folded groups a place of their own.
    var shownTabs: [Tab] {
        guard prefs.usesTabGroups else { return displayedTabs }
        let off = pairedOff
        let buckets = grouping(tabs)
        return tabs.filter { $0.pin != nil && !off.contains($0.id) }
            + tabGroups.flatMap { visible($0, among: buckets[$0.id] ?? [], off: off) }
            + (buckets[nil] ?? []).filter { !off.contains($0.id) }
    }

    /// Number shortcuts count a folded group once, even while its active tab
    /// is shown below its heading. Other tab navigation keeps using shownTabs.
    /// Number shortcuts and cycling count the same kinds of pins
    /// (`tabs.keysPins`): all, the squares only, or none, when ⌘1 is the
    /// first regular tab (#348, #1963).
    var tabShortcutTargets: [(id: UUID, tab: Tab)] {
        let row = prefs.tabKeyPins == .all ? displayedTabs : displayedTabs.filter(countsForTabKeys)
        guard prefs.usesTabGroups else { return row.map { ($0.id, $0) } }
        let off = pairedOff
        let buckets = grouping(tabs)
        // In an open group, a tab holding no page — put away, asleep, or not
        // opened since launch — is drawn dimmed as closed, so ⌘1–9 counts
        // past it, as ⌃Tab does (#1092): ⌘1 went to a group's closed tabs
        // before the open ones under them (#1159). The tab you're on still
        // counts. A folded group is one place while it holds a page, and
        // passed over like those tabs when none of its tabs does (#1186).
        let here = activeID
        // Inside a folded group, a group is part of that one place: its
        // tabs count with the folded group's own.
        let groups = shownTabGroups.flatMap { group -> [(id: UUID, tab: Tab)] in
            let members = (buckets[group.id] ?? []).filter { !off.contains($0.id) }
            guard group.collapsed else {
                return members.filter { !$0.asleep || $0.id == here }.map { ($0.id, $0) }
            }
            let inside = Set(GroupTree.subtree(of: group.id, in: tabGroups))
            let held = inside.count == 1 ? members
                : tabGroups.filter { inside.contains($0.id) }.flatMap { buckets[$0.id] ?? [] }.filter { !off.contains($0.id) }
            let current = active.flatMap { self.group(of: $0).map(inside.contains) == true ? $0 : nil }
            guard current != nil || held.contains(where: { !$0.asleep }),
                  let tab = current ?? held.max(by: { $0.touched < $1.touched }) else { return [] }
            return [(group.id, tab)]
        }
        return row.filter { $0.pin != nil }.map { ($0.id, $0) }
            + groups
            + (buckets[nil] ?? []).filter { !off.contains($0.id) }.map { ($0.id, $0) }
    }

    private func countsForTabKeys(_ tab: Tab) -> Bool {
        prefs.tabKeyPins.includes(isPin: tab.pin != nil, shownAsRow: tab.listed && layout.showsPinRows)
    }

    /// ⌘ held, and the numbers it brings to the tabs: an object of its own,
    /// so holding it is no change of the window's.
    private(set) lazy var tabNumbers = TabNumbers(of: self)

    /// Only nine hints, worked out once for the window rather than by each
    /// tab: none until ⌘ has been held (TabNumbers, which the tabs' numbers
    /// watch; reading them here draws nothing again).
    var tabShortcutNumbers: [UUID: Int] {
        guard prefs.showsTabShortcuts, tabNumbers.up else { return [:] }
        let shown = tabShortcutTargets
        var numbers = Dictionary(uniqueKeysWithValues: shown.prefix(8).enumerated().map { ($0.element.id, $0.offset + 1) })
        if shown.count > 8, let last = shown.last { numbers[last.id] = 9 }
        return numbers
    }

    func clearTabSelection() {
        if !selectedTabIDs.isEmpty { selectedTabIDs.removeAll() }
        selectionAnchor = nil
    }

    /// Command toggles one tab; Shift picks the visible run from the last
    /// clicked tab (or the active tab when a selection begins). With the
    /// setting on, a pin clicked with ⌘ (and no ⇧) opens a new tab or moves
    /// a wandered tab instead.
    func extendTabSelection(to tab: Tab, modifiers: NSEvent.ModifierFlags) {
        if prefs.pinCommandOpensTab, tab.pin != nil, modifiers.contains(.command), !modifiers.contains(.shift) {
            commandClickPin(tab)
            return
        }
        let shown = selectableTabs.map(\.id)
        guard let end = shown.firstIndex(of: tab.id) else { return }
        if modifiers.contains(.shift) {
            let startID = selectionAnchor ?? activeID ?? tab.id
            let start = shown.firstIndex(of: startID) ?? end
            let range = Set(shown[min(start, end)...max(start, end)])
            selectedTabIDs = modifiers.contains(.command) ? selectedTabIDs.union(range) : range
            selectionAnchor = shown[start]
        } else if modifiers.contains(.command) {
            if selectedTabIDs.isEmpty, let active = activeID,
               shown.contains(active) {
                selectedTabIDs.insert(active)
            }
            if !selectedTabIDs.insert(tab.id).inserted { selectedTabIDs.remove(tab.id) }
            selectionAnchor = tab.id
        }
    }

    private var selectableTabs: [Tab] {
        shownTabs.flatMap { tab in
            split(for: tab).map { pair in pair.tabs.compactMap { id in tabs.first { $0.id == id } } } ?? [tab]
        }
    }

    var visibleSelectedTabCount: Int {
        selectableTabs.filter { selectedTabIDs.contains($0.id) }.count
    }

    var selectedTabLinkCount: Int {
        selectedTabLinks.count
    }

    var selectedTabLinks: [String] {
        selectableTabs.compactMap { tab in
            selectedTabIDs.contains(tab.id) ? tab.address?.absoluteString : nil
        }
    }

    func copySelectedTabLinks(to board: NSPasteboard = Browser.addressBoard) {
        let links = selectedTabLinks
        guard !links.isEmpty else { return }
        board.clearContents()
        board.setString(links.joined(separator: "\n"), forType: .string)
        announce(links.count == 1 ? "1 address copied" : "\(links.count) addresses copied")
    }

    /// ⌃Tab, ⌃⇧Tab: the next tab on screen, round to the first again. It
    /// walks the whole row from the tab you are on, so it finds its way out
    /// even when that tab is one the row doesn't show. Pins left out by
    /// `tabs.keysPins` are passed over, even when starting from one of
    /// those pins: from a pin first in the row, Next goes to the first tab
    /// counted and Previous round to the last (#348, #1963).
    func step(_ direction: Int) {
        let shown = Set(shownTabs.filter(countsForTabKeys).map(\.id))
        guard let anchor = activeSplit?.left ?? activeID,
              shown.count > 1 || (shown.count == 1 && !shown.contains(anchor)),
              let here = tabs.firstIndex(where: { $0.id == anchor }) else { return }
        for n in 1..<tabs.count {
            let next = tabs[((here + direction * n) % tabs.count + tabs.count) % tabs.count]
            if shown.contains(next.id) { select(entry(next)); return }
        }
    }

    /// Where a key that picks a place in the row lands: a pair's page that
    /// had the keys last, not always its first.
    private func entry(_ tab: Tab) -> Tab {
        guard let pair = split(for: tab), pair.left == tab.id, let id = pair.focused,
              let focused = tabs.first(where: { $0.id == id }) else { return tab }
        return focused
    }

    /// ⌘1–8: a tab or folded group in that place, without unfolding it.
    /// With Settings › Tabs › A pin's number again goes back, the number of
    /// the pin you're on takes you back to the tab you were on before it.
    func select(index: Int) {
        let targets = tabShortcutTargets
        guard targets.indices.contains(index) else { return }
        let tab = entry(targets[index].tab)
        if prefs.pinNumberGoesBack, tab.pin != nil, activeID == tab.id, let back = tabBefore(tab) {
            select(back)
            return
        }
        select(tab, unfoldGroup: false)
    }

    /// The tab last left that is still in the row, other than `tab`.
    /// `awake`: never a pin put down, which closing a tab must not wake
    /// (see leave): ⌘W on a new tab went back to the pin put down before
    /// it, and ⌘W on that pin left a new tab again, for ever (#1656).
    func tabBefore(_ tab: Tab, awake: Bool = false) -> Tab? {
        let row = tabs.filter { standsInRow($0) && !(awake && $0.pin != nil && $0.asleep) }
        guard let id = tabSwitcher.lastLeft(among: Set(row.map(\.id)), other: tab.id) else { return nil }
        return row.first { $0.id == id }
    }

    /// ⌃Tab: the space's tabs, the most recently used first, and the small
    /// windows beside them. Nothing changes until ⌃ is let go of
    /// (`commitTabSwitch`).
    func switchTabs(backwards: Bool) {
        guard let activeID else { return }
        tabSwitcher.partners = switcherPartners
        tabSwitcher.step(row: switcherRow, current: activeSplit?.left ?? activeID,
                         backwards: backwards, moons: LittleWindow.stacked, behindFirst: prefs.switcherBehindFirst)
    }

    /// Show All Tabs (#513): the switcher's grid with every open tab in the
    /// row's order, pins too, up until a card is taken. Again, put away.
    func showAllTabs() {
        if tabSwitcher.overview { return tabSwitcher.cancel() }
        guard let current = activeSplit?.left ?? activeID else { return }
        tabSwitcher.partners = switcherPartners
        tabSwitcher.showAll(row: openRow(leavingOutPins: false), current: current)
    }

    /// Where Previous or Next Visited Tab goes: the next tab of this space's
    /// trail still in the row, and the trail walked there. A split is one
    /// place, under its first page. Walked from the tab on screen, which a
    /// split taken apart may have moved off the trail.
    private func jump(back: Bool) -> (tab: Tab, trail: TabJumps)? {
        guard let here = activeSplit?.left ?? activeID else { return nil }
        var trail = tabJumps[spaceID] ?? TabJumps()
        trail.visit(here)
        func standing(_ id: Tab.ID) -> Tab? { tabs.first { $0.id == id && standsInRow($0) && !putDown($0) } }
        return trail.step(back: back) { standing($0) != nil }.flatMap(standing).map { ($0, trail) }
    }

    /// A pin or a grouped tab ⌘W put down: closed, as far as you can tell.
    /// One that fell asleep by itself still has its page's history to wake to.
    private func putDown(_ tab: Tab) -> Bool {
        tab.asleep && tab.keepsake == nil && (tab.pin != nil || prefs.usesTabGroups && group(of: tab) != nil)
    }

    func canJumpTab(back: Bool) -> Bool { jump(back: back) != nil }

    /// Previous or Next Visited Tab: one step along the tabs you were on, at
    /// once and with no switcher. The tab wakes as a click on it wakes it.
    func jumpTab(back: Bool) {
        guard let (tab, trail) = jump(back: back) else { return }
        tabJumps[spaceID] = trail
        select(entry(tab))
    }

    /// The row's tabs the switcher offers: not a pin put down, nor a grouped
    /// tab put away, which hold no page and are drawn dimmed in the column as
    /// closed (#1092). With `tabs.switcherLeavesOutPins` on, pinned tabs are
    /// left out (#1110). The tab you're on stays, whatever it is.
    private var switcherRow: [Tab.ID] { openRow(leavingOutPins: prefs.switcherLeavesOutPins) }

    private func openRow(leavingOutPins leavesOutPins: Bool) -> [Tab.ID] {
        let current = activeSplit?.left ?? activeID
        return tabs.filter { tab in
            standsInRow(tab) && (!leavesOutPins || tab.pin == nil || tab.id == current)
                && (tab.id == current || !tab.asleep
                    || (tab.pin == nil && !(prefs.usesTabGroups && group(of: tab) != nil)))
        }.map(\.id)
    }

    /// A pair once, under its first page, pictured with its other one.
    var switcherPartners: [Tab.ID: Tab.ID] {
        prefs.splitView ? Dictionary(splits.map { ($0.left, $0.right) }, uniquingKeysWith: { first, _ in first }) : [:]
    }

    /// The row as the switcher's grid shows it, for a small window's
    /// switcher to show as its planet (see TabSwitcher.ordered).
    var switcherPlanet: [Tab.ID] {
        tabSwitcher.ordered(row: switcherRow, current: activeSplit?.left ?? activeID,
                            behindFirst: prefs.switcherBehindFirst)
    }

    /// A letter pressed on a card while a switcher is up (see
    /// TabSwitcher.Action): the card's tab, or its small window, as its ⌘
    /// key would have it. `switcher` is the one the card is in, this
    /// window's or a small window's.
    func act(_ action: TabSwitcher.Action, onCard id: Tab.ID, in switcher: TabSwitcher) {
        if let little = LittleWindow.holding(id) { return little.act(action, in: switcher) }
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        // A pair is one card: what's done to it is done to both its pages.
        let partner = switcher.partners[id].flatMap { other in tabs.first { $0.id == other } }
        switch action {
        case .close:
            // A pin not on screen is put down where it is and keeps its
            // card, as ⌘W puts one down, without taking you anywhere.
            if tab.pin != nil, id != activeID, partner == nil {
                tab.rest()
                writeSession(now: true)
                return switcher.redraw()
            }
            switcher.remove(id)
            close(tab)
            if let partner { close(partner) }
        case .reload:
            tab.reload()
            partner?.reload()
        case .mute:
            tab.toggleMute()
            partner?.toggleMute()
            switcher.redraw()
        case .keep:
            break
        }
    }

    /// A tab picked in a small window's switcher: that tab, in this window,
    /// in front. A test run goes to the tab and puts nothing on a screen.
    func bringForward(_ id: Tab.ID) {
        guard showTab(id), Links.live, let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    /// A tab in front in this window, with nothing brought forward: a
    /// link's, again (Links.check). False when the tab is gone.
    @discardableResult
    func showTab(_ id: Tab.ID) -> Bool {
        guard let tab = tabs.first(where: { $0.id == id }) else { return false }
        select(entry(tab))
        return true
    }

    /// The button going down while the switcher is up, at a point in the
    /// window's own top-left coordinates: on a card, that card gives under
    /// it; outside the panel, the switcher goes. True when the press was the
    /// switcher's. Taken before any view sees it, because ⌃ is held for as
    /// long as the switcher is up, and a ⌃-click is a right-click to AppKit,
    /// not a click the card's button can be counted on to take. From #358,
    /// by oddharsh.
    func pressTabSwitcher(at point: CGPoint) -> Bool {
        tabSwitcher.press(at: point)
    }

    /// The button coming up again: over the card it went down on, that
    /// card's tab. True when it ended a press of the switcher's.
    func liftTabSwitcher(at point: CGPoint) -> Bool {
        tabSwitcher.lift(at: point) { commitTabSwitch(picking: $0) }
    }

    func commitTabSwitch(picking id: Tab.ID? = nil) {
        guard let target = tabSwitcher.finish(picking: id) else { return }
        if let tab = tabs.first(where: { $0.id == target }) {
            select(entry(tab))
        } else {
            // A moon: its small window comes forward, and the row stays as
            // it was. Open in Search is still what moves it in.
            LittleWindow.holding(target)?.front()
        }
    }

    /// A popup has one page; links that need tabs return to its Space.
    private var tabDestination: Browser {
        // A private window's pages that can't be private (Settings, an
        // extension's page): the window behind's, brought forward, as
        // Chrome's settings never open in an incognito window.
        if isPrivate {
            let destination = Browsers.ensureWindow()
            Browsers.show(destination)
            return destination
        }
        guard websitePopup else { return self }
        let destination = Browsers.ensureWindow()
        destination.switchSpace(to: spaceID)
        return destination
    }

    /// A link opened from a page lands next to the page it came from, not at
    /// the far end of the row — unless it is one of a batch, which keeps the
    /// order it came in.
    ///
    /// `link`: opened out of a page by a click (⌘-click, the middle button):
    /// after the ones that page already opened (see placeForLink).
    ///
    /// `from`: the tab it was opened out of. A private one's opens private,
    /// in the same store, as a link that asks for a new window already does.
    ///
    /// `mayWait`: opened behind the page by hand, or one of a batch of links
    /// from another app. With Settings › Tabs › Load background tabs when
    /// you go to them, such a tab keeps its address and loads nothing until
    /// it is gone to, as a tab brought back from the last session does. A
    /// tab in front always loads, and so does one an extension opens, which
    /// may be waiting on its page.
    ///
    /// `keepingHistory`: a duplicate's in-memory state, only within the
    /// same browsing store and privacy mode as the source.
    ///
    /// `inGroup`: the group it goes into in place of the source's. Told here
    /// rather than changed once it is open: setting the row arranges it by
    /// group, so a tab in the source's group for that one moment is put
    /// among the source's tabs, ahead of those already in the other group.
    ///
    /// `resting`: a copy of a tab asleep, asleep too until it is gone to.
    @discardableResult
    func open(_ url: URL, foreground: Bool, atEnd: Bool = false, from source: Tab? = nil, mayWait: Bool = false,
              link: Bool = false, loose: Bool = false, keepingHistory: Keepsake? = nil,
              inGroup chosen: UUID? = nil, resting: Bool = false) -> Tab {
        if websitePopup {
            return tabDestination.open(url, foreground: foreground, atEnd: atEnd, from: source ?? active, mayWait: mayWait, link: link,
                                       loose: loose, keepingHistory: keepingHistory)
        }
        // A private tab's link, asked of a window that isn't private (a
        // pop-up's, a script's): into a private window, as every private
        // tab is (#352).
        if let source, source.shy, !isPrivate, !source.bench {
            return Browsers.privateWindow(holding: source).open(url, foreground: foreground, atEnd: atEnd, from: source,
                                                                mayWait: mayWait, link: link, loose: loose,
                                                                keepingHistory: keepingHistory)
        }
        // One of Search's own pages, from a link, a script or another app:
        // its own tab, one of each (see InternalPages.swift).
        if let own = InternalPage(url: url) { return show(own) }
        // An extension's own page is served only to a view built from that
        // extension's configuration.
        let url = Browser.page(url)
        let page = Browser.extensionConfiguration(for: url, profileID: profileID)
        // Not private, and so never in a private window: the window behind's.
        if isPrivate, page != nil {
            return tabDestination.open(url, foreground: foreground, atEnd: atEnd, mayWait: mayWait, loose: loose)
        }
        // A new tab is in this window's space, with its sign-ins — not the
        // space of whichever window is in front, when this one is behind it.
        // In a private window, private: with the store of the tab it came
        // from, as a link from a private tab always has, or one of its own.
        let tab = if let source, source.shy, page == nil {
            Tab(shy: true, configuration: Web.configuration(shy: true, store: source.store))
        } else if isPrivate {
            Tab(shy: true)
        } else {
            Tab(configuration: page ?? Web.configuration(space: spaceID))
        }
        prepare(tab)
        tab.errand.link = link
        // The floating field's tab is ⌘T's: raised over a pin, closed it
        // goes back there, as an empty ⌘T's tab does (see close).
        if loose, let source, source.pin != nil { tab.overPin = source.id }
        // A link opened from a grouped tab joins its group, only while groups
        // are on: turned off, they sleep, and nothing new goes into one.
        // `loose`: the floating new tab or ⌘K's, which is ⌘T's tab and came
        // from no page. Raised over a grouped tab it went into that group,
        // where a blank ⌘T's tab never did; it goes where that one goes.
        let joins = prefs.usesTabGroups && !loose && !tab.shy && !tab.bench
        if joins, let source { tab.groupID = chosen ?? source.groupID }
        // Raised by New Tab in Group: the end of that group (newTab(inGroup:)).
        let into = loose && launching && prefs.usesTabGroups && !tab.shy && !tab.bench
            ? launchGroup.flatMap { id in tabGroups.firstIndex { $0.id == id } } : nil
        if let into {
            tab.groupID = tabGroups[into].id
            tabGroups[into].collapsed = false
        }
        let apart = loose && prefs.usesTabGroups && source.map { group(of: $0) != nil } == true
        tabs.insert(tab, at: into.map { endOfGroup(tabGroups[$0].id, in: tabs) }
                    ?? (atEnd ? tabs.count : link ? placeForLink(from: source) : apart ? placeForFront() : placeForNew()))
        if link, !atEnd, !foreground || frontLinksBeside { noteLink(tab, from: source) }
        if let keepingHistory, page == nil, let source, source.address == url,
           tab.shy == source.shy, tab.store === source.store {
            tab.restore(url: url, title: source.title, state: keepingHistory.state)
            if !resting { tab.wake() }
        } else if resting, page == nil {
            tab.restore(url: url, title: source?.title ?? "")
        } else if mayWait, !foreground, prefs.lazyTabs, page == nil {
            tab.restore(url: url, title: "")
        } else {
            // One of many (`mayWait`) lets a link opened on its own go first.
            tab.go(to: url, batch: mayWait)
        }
        if foreground {
            leaving()
            activeID = tab.id
            editing = false
            typed = ""
        }
        return tab
    }

    /// An extension's page sending its own tab to a website — 1Password's
    /// "Sign in" does, when its Mac app isn't connected. The page's view was
    /// built from the extension's configuration, which WebKit keeps to that
    /// extension's own pages, so the load went nowhere and the button did
    /// nothing. The tab is swapped where it stands for an ordinary one on
    /// the site: to the eye, the page went there. The other way round too:
    /// an extension sending a website's tab to one of its own pages.
    func replace(_ tab: Tab, going url: URL) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let page = Browser.extensionConfiguration(for: url, profileID: profileID)
        let fresh = Tab(shy: tab.shy, bench: tab.bench, configuration: page ?? websiteConfiguration(for: tab))
        // Preserve the sign-in popup's link to the page that opened it —
        // and, since a website can now start the swap, what you made of the
        // tab: a pinned one stays pinned, a named one keeps its name.
        fresh.opener = tab.opener
        fresh.errand = tab.errand
        fresh.overPin = tab.overPin
        fresh.popup = tab.popup
        fresh.pin = tab.pin
        fresh.listed = tab.listed
        // And it stays the same pin. With no id of its own it would be given
        // a new one, and every other window would close its tab for the old
        // pin and make a sleeping one for the new, losing the page it had
        // there; with no home, the page it was pinned at would become
        // wherever this swap went; and a pin every space shows would be
        // written back as this space's own (see writeSession).
        fresh.pinID = tab.pinID
        fresh.home = tab.home
        fresh.everywhere = tab.everywhere
        fresh.name = tab.name
        fresh.pinTitle = tab.pinTitle
        prepare(fresh)
        fresh.groupID = tab.groupID
        let wasActive = activeID == tab.id
        replaceSplitMember(tab.id, with: fresh.id)
        tabs[index] = fresh
        fresh.go(to: url)
        if wasActive { activeID = fresh.id }
        tab.close()
        rememberSession()
    }

    /// The normal configuration for `tab` to show a website in this window.
    /// A private tab stays private, and keeps its own sign-ins when it
    /// had them; an extension's page it showed was in that extension's
    /// store, so going back to the web takes a new private one.
    private func websiteConfiguration(for tab: Tab) -> WKWebViewConfiguration {
        tab.shy ? Web.configuration(shy: true, space: spaceID, store: tab.store.isPersistent ? nil : tab.store)
            : Web.configuration(space: spaceID)
    }

    /// An address from before extensions moved to chrome-extension://, as
    /// it is now; any other, as it is.
    static func page(_ url: URL) -> URL {
        if #available(macOS 15.4, *) { return Extensions.current(url) }
        return url
    }

    /// The extension an address belongs to, or nil for the web.
    static func extensionHost(of url: URL) -> String? {
        guard #available(macOS 15.4, *) else { return nil }
        let url = Extensions.current(url)
        return url.scheme == Extensions.scheme ? url.host : nil
    }

    /// The configuration for an extension's page, or nil for anything else.
    static func extensionConfiguration(for url: URL, profileID: UUID) -> WKWebViewConfiguration? {
        guard #available(macOS 15.4, *) else { return nil }
        let url = Extensions.current(url)
        guard url.scheme == Extensions.scheme else { return nil }
        guard let context = Extensions.of(profileID).controller.extensionContext(for: url),
              let configuration = context.webViewConfiguration else { return nil }
        ExtensionSandbox.attach(configuration, for: context)
        return configuration
    }

    /// A page for the bench: at the end of the row, behind whatever you are
    /// looking at, and marked as not yours. `shy`: a private one, for a test run.
    /// `agent`: a coding agent's (AgentControl), marked as such.
    @discardableResult
    func benchOpen(_ url: URL, shy: Bool = false, agent: Bool = false) -> Tab {
        let url = Browser.page(url)
        // In this window's space, with its sign-ins: the bench opens into a
        // window it names, which needn't be the one last in front (#1307).
        let tab = Tab(shy: shy, bench: true,
                      configuration: shy ? Web.configuration(shy: true, space: spaceID) : Browser.extensionConfiguration(for: url, profileID: profileID) ?? Web.configuration(space: spaceID))
        tab.agent = agent
        prepare(tab)
        tabs.append(tab)
        tab.go(to: url)
        return tab
    }

    /// A coding agent's headless pages (AgentControl): in none of this
    /// window's rows, its session, its history or its menus, but answered
    /// for by it as its own tabs are — what they may load, download or ask
    /// for (tab(for:) finds them) — so every rule for an agent's tab holds.
    private(set) var agentPages: [Tab] = []

    /// A headless page for an agent: `store`, its connection's own, never
    /// yours; none of your extensions; and never slowed for being out of
    /// sight, as a page in a window nobody sees otherwise is. Not loaded
    /// yet unless `load`: its inspector can go in first (AgentInspector).
    func openAgentPage(_ url: URL, store: WKWebsiteDataStore, load: Bool = true, extensions: Bool = false) -> Tab {
        let configuration = Web.configuration(store: store, extensions: extensions)
        ApplePay.withhold(from: configuration)
        configuration.preferences.inactiveSchedulingPolicy = .none
        // With them it is a live tab's, signed in as you.
        if !extensions { AgentHardening.begin(configuration, at: url) }
        let tab = Tab(bench: true, configuration: configuration)
        tab.agent = true
        prepare(tab)
        agentPages.append(tab)
        // In no row, so its extensions are told of it here, as of a peek;
        // a content script on a page WebKit was never told of gets nothing
        // from its extension (see openedAside).
        // Of its own profile's extensions, whose controller it carries.
        if extensions, #available(macOS 15.4, *) { tab.extensionOwner.openedAside(tab) }
        if load { tab.go(to: Browser.page(url)) }
        return tab
    }

    /// One of them closed: its page, and anything it had asked.
    func closeAgentPage(_ tab: Tab) {
        guard let index = agentPages.firstIndex(where: { $0 === tab }) else { return }
        heldDialogs.removeValue(forKey: tab.id)?.forEach { $0.dismiss() }
        dropQuestions(for: tab.id)
        dropCertificateAsks(for: tab.id)
        forgetCertificates(for: tab.id)
        AgentWatch.shared.forgetFrames(of: tab.id)
        AgentAsk.shared.dropForm(in: tab.id)
        tab.close()
        agentPages.remove(at: index)
    }

    /// A link from another app. A blank tab with nothing typed in it takes
    /// the page rather than staying behind as an empty one; otherwise the
    /// page gets a tab of its own, in front. `typed`: an address typed over
    /// that app instead, in the field that comes up there (Launcher).
    func arrive(_ url: URL, typed byHand: Bool = false) {
        if let active, active.isBlank, typed.isEmpty, !active.floating {
            active.errand = Errand(link: !byHand)
            active.go(to: url)
            editing = false
        } else {
            open(url, foreground: true).errand.link = !byHand
        }
    }

    /// A bookmark, or a page from a list of them: into the tab you are on,
    /// the way every bookmarks bar has ever worked — into a new one with ⌘
    /// held, or when the one you are on is busy playing in the float.
    func visit(_ url: URL) {
        let apart = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false
        if let active, !apart, !active.floating {
            active.go(to: url)
            editing = false
            typed = ""
        } else {
            open(url, foreground: true, from: active)
        }
    }

    /// A bookmark clicked in the column, or in a folder's menu opened from
    /// it: the tab already on its address in this space, and a new one only
    /// when there is none (#1746). The bookmark has its row there already,
    /// and each click added another for its page under it. Nothing ties the
    /// two together: a tab that has gone on to another page isn't the
    /// bookmark's any more. ⌘-click still opens another.
    func openSideBookmark(_ url: URL, behind: Bool = NSApp.currentEvent?.modifierFlags.contains(.command) ?? false) {
        guard !behind, let tab = openTab(at: url) else { return openBookmark(url, behind: behind) }
        // Its own half of a pair, not the one that had the keys last.
        select(tab)
        // After it, so that words in an empty tab left behind are kept as
        // its draft; and for the tab already in front, which select leaves
        // with the field still over it.
        editing = false
        typed = ""
    }

    /// The tab of this window's space that is on `url`: the one in front if
    /// it is, else a pin, else the first in the row. Never a script's or an
    /// agent's, nor a private one from a window that isn't, or the reverse.
    func openTab(at url: URL) -> Tab? {
        let open = tabs.filter { $0.shy == isPrivate && !$0.bench && Browser.samePage(url, $0.address) }
        return open.first { $0.id == activeID } ?? open.first { $0.pin != nil } ?? open.first
    }

    /// A bookmark, from the bar, the Bookmarks menu or a list of them: in a
    /// tab of its own, never in place of the one you are on (Drice: opened
    /// from a pin, it took the pin's place). An empty new tab is the one
    /// exception, since nothing is lost by using it. With ⌘ it opens behind.
    func openBookmark(_ url: URL) {
        openBookmark(url, behind: NSApp.currentEvent?.modifierFlags.contains(.command) ?? false)
    }

    func openBookmark(_ url: URL, behind: Bool) {
        if !behind, let active, active.isBlank || active.page?.kind == .bookmarks, active.pin == nil, !active.floating {
            active.go(to: url)
            editing = false
            typed = ""
        } else {
            let tab = open(url, foreground: !behind, from: active, mayWait: behind)
            if behind { landed(tab) }
        }
    }

    /// A folder's bookmarks, not those of the folders in it, each in a new
    /// tab behind this one, at the end: Open All in New Tabs, and a
    /// middle-click on a folder of the bookmarks bar (idea 959).
    func openAll(_ folder: Bookmark) {
        for url in (folder.children ?? []).compactMap({ $0.url.flatMap(URL.init(string:)) }) {
            landed(open(url, foreground: false, atEnd: true, from: active, mayWait: true))
        }
    }

    /// A bookmark picked from the button's list or the full one. Either
    /// goes as the page starts: the list off the button used to stay open
    /// over the page it had just sent you to. A middle-click opens it in a
    /// new tab behind this one and leaves the list open for the next; with
    /// ⇧ it goes to the new tab, and the list closes.
    func pickBookmark(_ url: URL, inNewTab: Bool = false) {
        let foreground = !inNewTab || NSApp.currentEvent?.modifierFlags.contains(.shift) == true
        if foreground {
            // From the Bookmarks tab, the bookmark opens in it, as Chrome's
            // manager does; Back comes back to the list.
            bookmarksOpen = false
        }
        if inNewTab {
            let tab = open(url, foreground: foreground, from: active, mayWait: true)
            if !foreground { landed(tab) }
        } else {
            openBookmark(url)
        }
    }

    /// Pages in a window of their own, in this window's space, the first in
    /// front. The empty tab a new window starts with goes once they are in,
    /// as it does for a window an extension opens. Used, for one, by the
    /// bookmarks bar's Open in New Window and Open All in New Window.
    func openInNewWindow(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let fresh = Browser(record: WindowRecord(space: spaceID))
        for (index, url) in urls.enumerated() {
            fresh.open(url, foreground: index == 0, atEnd: true, mayWait: true)
        }
        for blank in fresh.tabs where blank.isBlank && !blank.bench { fresh.close(blank) }
        Browsers.open(fresh, frame: nil)
    }

    /// A page in a new tab, paired with the one on screen as a tab's Open in
    /// Split View pairs it. Used, for one, by the bookmarks bar's Open in
    /// Split View.
    func openInSplit(_ url: URL) {
        guard prefs.splitView else { return }
        openInSplit(open(url, foreground: false, from: active))
    }

    /// A link ⌥-clicked: in a tab of its own beside the page it came from,
    /// the two as a pair, with the keys, as the link's Open Link in Split
    /// View makes it. A pair that can't be made leaves it behind, as there.
    func openLinkBeside(_ url: URL, from opener: Tab) {
        guard tabs.contains(where: { $0.id == opener.id }) else { return }
        let tab = open(url, foreground: false, from: opener, link: true)
        pair(tab, with: opener, onLeft: false)
    }

    /// A page in a tab that keeps nothing, in this window, already on its
    /// way there. Not `open(_:foreground:)`, whose tab is private only when
    /// the one it comes from is. What a private window's own ⌘T and links
    /// make; the bookmarks bar and a link's menu go through
    /// Browsers.newPrivateWindow(opening:), into a window of their own.
    func openShy(_ url: URL) {
        let tab = Tab(shy: true)
        adopt(tab)
        tab.go(to: url)
        leaving()
        activeID = tab.id
        typed = ""
        editing = false
    }

    /// Pages in a tab group of their own, under `name`. A group made from a
    /// tab's menu opens with its name ready to be typed; this one is named
    /// already, so it doesn't. Used, for one, by the bookmarks bar's Open All
    /// in Tab Group.
    @discardableResult
    func openInTabGroup(_ urls: [URL], named name: String) -> UUID? {
        guard prefs.usesTabGroups, !urls.isEmpty else { return nil }
        let opened = urls.enumerated().map { index, url in
            open(url, foreground: index == 0, atEnd: true, mayWait: true)
        }
        let id = addTabGroup(containing: opened[0])
        renameTabGroup(id, to: name)
        editingGroupID = nil
        for tab in opened.dropFirst() { move(tab, toGroup: id) }
        return id
    }

    /// A tab that keeps nothing — its own cookies, its own sign-ins, no
    /// history, and no place in tomorrow's session — in this window: a
    /// private window's ⌘T. ⇧⌘N opens a private window instead
    /// (Browsers.newPrivateWindow).
    func newShyTab() {
        // From a pop-up, ⇧⌘N's: in a private window, never the window behind.
        if websitePopup { Browsers.newPrivateWindow(); return }
        comeBackIfShut()
        // Never two empty private tabs, as ⌘T never makes two empty ones:
        // one already open is moved to the chosen position. Not one with
        // words typed in it, nor any with ⌘T always opens another tab on
        // (see newTab()).
        if !prefs.newTabEveryTime,
           let blank = tabs.last(where: { $0.isBlank && $0.shy && !$0.bench && split(for: $0) == nil && !holdsWords($0) }) {
            placeBlank(blank)
            if activeID != blank.id {
                keepDraft()
                leaving()
            }
            activeID = blank.id
            summoning = false
            typed = ""
            blank.draft = ""
            editing = false
            focusRequest += 1
            return
        }
        keepDraft()
        let tab = Tab(shy: true, configuration: Web.configuration(shy: true, space: spaceID))
        prepare(tab)
        tabs.insert(tab, at: placeForFront())
        leaving()
        activeID = tab.id
        summoning = false
        typed = ""
        editing = false
        focusRequest += 1
        announce("A tab that keeps nothing")
    }

    /// Duplicate Tab, or Duplicate in a tab's menu. The same page and its Back and Forward.
    func duplicate(_ original: Tab? = nil) {
        guard let source = original ?? active, let url = source.address else { return }
        let store = source.store
        let hasHistory = source.built.map { $0.url == url && ($0.canGoBack || $0.canGoForward) } ?? true
        // Selecting a sleeping tab can wake it or catch it up to another
        // window. Read its history first and keep it only for the same page.
        let history = hasHistory && !url.isFileURL ? source.keepsake.map(Keepsake.init) : nil
        if original != nil { select(source) }
        guard let current = source.address else { return }
        open(current, foreground: true, from: source,
             keepingHistory: current == url && source.store === store ? history : nil)
    }

    /// Where a tab stood as it was picked up with ⌥ held (Carried): let go
    /// somewhere else in the row, a copy lands there and the tab stays
    /// (#1487), as ⌥ copies a file Finder drags.
    struct DragCopy {
        let tab: Tab.ID
        let index: Int
        /// The tab after it, which it goes back in front of.
        let before: Tab.ID?
        let group: UUID?
        /// The groups as they were: one it was the only tab of goes as it
        /// is carried out, and comes back with it.
        let groups: [TabGroup]
    }

    /// Nil without ⌥ as the button came up, or for a tab that isn't copied: a pin, a half of a
    /// pair, one of several picked, a page with no address.
    func dragCopy(of tab: Tab) -> DragCopy? {
        guard TabClick.flags.contains(.option), tab.pin == nil, !tab.bench, tab.address != nil,
              split(for: tab) == nil, !(selectedTabIDs.count > 1 && selectedTabIDs.contains(tab.id)),
              let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return nil }
        return DragCopy(tab: tab.id, index: index, before: tabs.indices.contains(index + 1) ? tabs[index + 1].id : nil,
                        group: tab.groupID, groups: tabGroups)
    }

    /// Let go: moved in the row or into another group, the copy takes the
    /// place it landed and the tab goes back where it was. Let go where it
    /// was, pinned, put beside a page, or taken to another space or window:
    /// nothing is copied.
    func letGo(_ copy: DragCopy) {
        guard let tab = tabs.first(where: { $0.id == copy.tab }), tab.pin == nil, split(for: tab) == nil,
              let landed = tabs.firstIndex(where: { $0.id == tab.id }),
              landed != copy.index || tab.groupID != copy.group,
              let made = copyPage(of: tab) else { return }
        var row = tabs.filter { $0.id != made.id }
        guard let at = row.firstIndex(where: { $0.id == tab.id }) else { return }
        made.groupID = tab.groupID
        if let group = copy.group, !tabGroups.contains(where: { $0.id == group }) {
            let now = Dictionary(tabGroups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let were = Set(copy.groups.map(\.id))
            tabGroups = GroupTree.ordered(copy.groups.map { now[$0.id] ?? $0 } + tabGroups.filter { !were.contains($0.id) })
        }
        tab.groupID = copy.group
        row[at] = made
        let back = copy.before.map { id in row.firstIndex { $0.id == id } ?? min(copy.index, row.count) } ?? row.count
        row.insert(tab, at: back)
        tabs = row
        writeSession(now: true)
    }

    /// A group's heading let go with ⌥ held: a copy of the group, the
    /// groups inside it and their tabs, at `parent`/`before` as moving it
    /// there would put it (nestTabGroup), the group itself left as it is:
    /// so never into itself.
    func copyTabGroup(_ id: UUID, into parent: UUID?, before: UUID?) {
        guard prefs.usesTabGroups, tabGroups.contains(where: { $0.id == id }),
              GroupTree.canNest(id, into: parent, in: tabGroups) else { return }
        let tree = GroupTree.subtree(of: id, in: tabGroups)
        var copies: [UUID: UUID] = [:]
        for old in tabGroups where tree.contains(old.id) {
            copies[old.id] = UUID()
        }
        tabGroups += tabGroups.filter { tree.contains($0.id) }.map { old in
            var group = old
            group.id = copies[old.id] ?? UUID()
            group.parent = old.id == id ? nil : old.parent.flatMap { copies[$0] }
            return group
        }
        var made: [Tab.ID: Tab.ID] = [:]
        for tab in tabs where tab.pin == nil {
            guard let group = tab.groupID, let new = copies[group] else { continue }
            made[tab.id] = copyPage(of: tab, inGroup: new)?.id
        }
        // A pair in it is a pair in the copy, with every page copied.
        for pair in splits where pair.tabs.allSatisfy({ made[$0] != nil }) {
            let copy = TabSplit(tabs: pair.tabs.compactMap { made[$0] }, axis: pair.axis, sizes: pair.sizes,
                                focused: pair.focused.flatMap { made[$0] }, scrollsTogether: pair.scrollsTogether, name: pair.name)
            if Browser.holds(copy, in: tabs) { splits.append(copy) }
        }
        if let copy = copies[id] {
            nestTabGroup(copy, into: parent, before: before)
            for new in copies.values { removeEmptyGroup(new) }
        }
        writeSession(now: true)
    }

    /// The same page in a tab of its own, its Back and Forward too, as
    /// Duplicate makes it, behind the one in front; asleep if it is. With
    /// `group`, last in that group, whatever the new tab position.
    private func copyPage(of source: Tab, inGroup group: UUID? = nil) -> Tab? {
        guard let url = source.address else { return nil }
        let hasHistory = source.built.map { $0.url == url && ($0.canGoBack || $0.canGoForward) } ?? true
        let history = hasHistory && !url.isFileURL ? source.keepsake.map(Keepsake.init) : nil
        return open(url, foreground: false, atEnd: group != nil, from: source, keepingHistory: history,
                    inGroup: group, resting: source.asleep)
    }

    /// ⌘⇧V, when nothing is being typed. What is in the clipboard, if it is a
    /// place — or a search — in the tab you're on, or in `little`, a small
    /// window's page.
    func pasteAndGo(in little: Tab? = nil) {
        guard let text = NSPasteboard.general.string(forType: .string),
              let url = destination(for: text.trimmingCharacters(in: .whitespacesAndNewlines))
        else {
            if little == nil { refusals += 1 }
            return
        }
        if let little { return little.go(to: url) }
        (active ?? tabs.first)?.go(to: url)
        editing = false
        typed = ""
    }

    /// The page File's Share, Save Page As, Export as PDF and Print are
    /// about: a small window's own while that window has the keys, and the
    /// tab in front otherwise. Always the tab in front, ⌘P in a small
    /// window printed a page in the window behind it.
    func filed(in key: NSWindow? = NSApp.keyWindow) -> Tab? {
        LittleWindow.owning(key)?.tab ?? active
    }

    /// File › Export as PDF…. Unlike Print, this keeps the page's screen
    /// layout and takes its whole current length. WebKit splits only a page
    /// taller than a PDF page can be (200 inches). A PDF open in the tab is
    /// saved as it came.
    func exportPDF(in key: NSWindow? = NSApp.keyWindow) {
        let tab = filed(in: key)
        // Said before a name is asked for.
        if let missing = tab.flatMap(Browser.missing(ofPDFIn:)) { return announce(missing, about: "page file") }
        askWhereToSave(tab, as: .pdf, ending: "pdf") { [weak self] tab, file in
            self?.exportPDF(tab, to: file)
        }
    }

    /// File › Save Page As…: the page with its pictures and styles in one
    /// web archive, as Safari's Save As makes it. It opens again in Search
    /// or Safari, offline too. A PDF open in the tab is saved as a PDF, as
    /// Export as PDF… does: its archive held only the viewer (#1414). A
    /// feed, XML or JSON is saved as the file it is.
    func savePage(in key: NSWindow? = NSApp.keyWindow) {
        let tab = filed(in: key)
        guard tab?.showsPDF != true else { return exportPDF(in: key) }
        let data = tab?.showsData
        askWhereToSave(tab, as: data?.type ?? .webArchive, ending: data?.ending ?? "webarchive",
                       named: data.map { DataPages.name(of: tab?.pageAddress, $0) }) { [weak self] tab, file in
            self?.savePage(tab, to: file)
        }
    }

    /// File › Open File…, as Safari's: a page, a PDF, a picture or a text
    /// file on this Mac, each in a tab of its own, as if its file:// address
    /// had been typed (idea 755). No SVG: a file: page is not given one
    /// (see Open With).
    func openFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = Browser.openableFiles
        let take: (NSApplication.ModalResponse) -> Void = { [weak self] answer in
            guard answer == .OK, let self else { return }
            for url in panel.urls { open(url, foreground: true) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: take) } else { take(panel.runModal()) }
    }

    /// What Open File… offers.
    static let openableFiles: [UTType] =
        [.html, .webArchive, .pdf, .png, .jpeg, .gif, .webP, .heic, .tiff, .bmp, .plainText]
        + [UTType("public.xhtml")].compactMap { $0 }

    /// The save panel for a page, named after its title (or its site), in
    /// Downloads.
    private func askWhereToSave(_ tab: Tab?, as type: UTType, ending: String, named: String? = nil,
                                then save: @escaping (Tab, URL) -> Void) {
        guard let tab, tab.isWeb, let window = tab.web.window ?? self.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        let title = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = (title.isEmpty ? tab.pageAddress?.host() ?? "Page" : title)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = DownloadNames.clean(named ?? (stem.lowercased().hasSuffix(".\(ending)") ? stem : stem + ".\(ending)"))
        panel.directoryURL = downloadsFolder
        panel.beginSheetModal(for: window) { answer in
            guard answer == .OK, let file = panel.url else { return }
            save(tab, file)
        }
    }

    /// Keep the tab the save panel was opened for, even if another is active
    /// when it finishes. The bench passes the current tab without a panel.
    func exportPDF(_ tab: Tab, to file: URL, finished: ((Bool) -> Void)? = nil) {
        guard tab.isWeb else {
            finished?(false)
            return
        }
        guard !tab.showsPDF else { return exportShownPDF(tab, to: file, finished: finished) }
        PDFUnclip.pdf(of: tab.web) { [weak self] result in
            guard let self else { finished?(false); return }
            keep(result, at: file, failed: "Couldn't export page", finished: finished)
        }
    }

    /// The PDF open in a tab, saved as itself: drawn again by WebKit it was
    /// one page, the part of the viewer on screen (#1392). The bytes are the
    /// ones the viewer holds, so nothing is asked of the site again, and a
    /// PDF answered to a form, behind a sign-in or gone since is saved too.
    /// One without all its bytes is said so, and no file is made.
    private func exportShownPDF(_ tab: Tab, to file: URL, finished: ((Bool) -> Void)?) {
        if let missing = Browser.missing(ofPDFIn: tab) {
            announce(missing, about: "page file")
            finished?(false)
            return
        }
        // Marked as the PDF bar's own save marks it, unless it was on this
        // Mac already.
        let page = tab.web.url
        let kept = !tab.shy && tab.web.configuration.websiteDataStore.isPersistent
        Browser.shownPDF(in: tab) { [weak self] data in
            guard let self else { finished?(false); return }
            keep(data.map { .success($0) } ?? .failure(CocoaError(.fileReadUnknown)), at: file,
                 failed: "Couldn't export this PDF", marked: page?.isFileURL != true, from: kept ? page : nil,
                 finished: finished)
        }
    }

    /// Why the PDF a tab shows can't be saved yet, in words; nil when it all
    /// came, and for a web page.
    static func missing(ofPDFIn tab: Tab) -> String? {
        guard tab.showsPDF else { return nil }
        if tab.web.isLoading { return "This PDF is still loading" }
        return tab.brokeOff ? "This PDF didn't all arrive — reload it first" : nil
    }

    /// The bytes of the PDF a tab shows, as they came, or with what was
    /// filled in it. WebKit gives them outside its public framework, so it is
    /// asked first; nil from one that doesn't, or for what isn't a PDF.
    static func shownPDF(in tab: Tab, then give: @escaping (Data?) -> Void) {
        sent(in: tab) { give($0?.prefix(1024).range(of: Data("%PDF".utf8)) == nil ? nil : $0) }
    }

    /// The bytes of the document a tab shows, as they came.
    private static func sent(in tab: Tab, then give: @escaping (Data?) -> Void) {
        let web = tab.web
        let ask = NSSelectorFromString("_getMainResourceDataWithCompletionHandler:")
        guard web.responds(to: ask) else { return give(nil) }
        typealias Ask = @convention(c) (AnyObject, Selector, @escaping @convention(block) (NSData?, NSError?) -> Void) -> Void
        unsafeBitCast(web.method(for: ask), to: Ask.self)(web, ask) { data, _ in
            give(data as Data?)
        }
    }

    /// What WebKit made of a page, written where it was asked for. Off the
    /// main thread: a long page's PDF runs to tens of megabytes, and a folder
    /// on a network or in iCloud can take its time.
    private func keep(_ result: Result<Data, Error>, at file: URL, failed: String, marked: Bool = false,
                      from page: URL? = nil, finished: ((Bool) -> Void)?) {
        guard case .success(let data) = result else {
            announce(failed, about: "page file")
            finished?(false)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let wrote = (try? data.write(to: file, options: .atomic)) != nil
            if wrote, marked { Browser.markDownloaded(file, from: page) }
            DispatchQueue.main.async {
                self?.announce(wrote ? "Saved \(file.lastPathComponent)" : failed, file: wrote ? file : nil, about: "page file")
                finished?(wrote)
            }
        }
    }

    /// As exportPDF(_:to:finished:), for Save Page As….
    func savePage(_ tab: Tab, to file: URL, finished: ((Bool) -> Void)? = nil) {
        guard tab.isWeb else {
            finished?(false)
            return
        }
        // The page went on to a PDF while its name was being chosen.
        if tab.showsPDF {
            let name = file.deletingPathExtension().lastPathComponent + ".pdf"
            return exportShownPDF(tab, to: DownloadNames.free(name, in: file.deletingLastPathComponent()), finished: finished)
        }
        // Where it was saved from goes with the file, but not a private tab's.
        let page = tab.shy || !tab.web.configuration.websiteDataStore.isPersistent ? nil : tab.web.url
        // An archive of a feed or JSON held Lun's drawing of it.
        if let data = tab.showsData {
            let file = file.pathExtension.lowercased() != "webarchive" ? file
                : DownloadNames.free(DataPages.name(of: tab.web.url, data), in: file.deletingLastPathComponent())
            return Browser.sent(in: tab) { [weak self] bytes in
                guard let self else { finished?(false); return }
                keep(bytes.map { .success($0) } ?? .failure(CocoaError(.fileReadUnknown)), at: file,
                     failed: "Couldn't save page", marked: true, from: page, finished: finished)
            }
        }
        tab.web.createWebArchiveData { [weak self] result in
            guard let self else { finished?(false); return }
            keep(result, at: file, failed: "Couldn't save page", marked: true, from: page, finished: finished)
        }
    }

    /// ⌘P. The system's print sheet, where a paginated PDF can also be saved.
    func printPage(in key: NSWindow? = NSApp.keyWindow) {
        guard let tab = filed(in: key), tab.isWeb, let window = key else { return }
        Browser.printing(tab.web).runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    /// The print job for a page, or for one frame of it when WebKit names
    /// one: a page's own print() in a frame prints that frame, as in Safari.
    /// The frame's printing is outside the public framework, so it is asked
    /// for first, and a WebKit without it prints the whole page.
    ///
    /// A copy of the shared settings, with nothing forced on it, as Safari
    /// hands WebKit: it lays out, sizes and places the pages itself. Fitting
    /// the width and aligning left on top of that could cut off the left
    /// side on macOS 27 (#1558).
    static func printing(_ web: WKWebView, frame: AnyObject? = nil) -> NSPrintOperation {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        let forFrame = NSSelectorFromString("_printOperationWithPrintInfo:forFrame:")
        let job: NSPrintOperation
        if let frame, web.responds(to: forFrame) {
            typealias Make = @convention(c) (AnyObject, Selector, NSPrintInfo, AnyObject) -> NSPrintOperation
            job = unsafeBitCast(web.method(for: forFrame), to: Make.self)(web, forFrame, info, frame)
        } else {
            job = web.printOperation(with: info)
        }
        return job
    }

    /// A space's row as its session left it, made without touching the one
    /// on screen: tabs with an address and no page yet, which cost next to
    /// nothing until one is looked at (see Spaces.swift).
    /// `entering`: read as the space is gone to, in place of restoreSession:
    /// with no tabs of its own it opens on an empty one, as it does there.
    func loadRow(_ space: UUID, entering: Bool = false) -> Parked {
        let saved = twinned(readRow(space), space: space)
        var restored = restoreRow(saved, space: space, groups: saved.groups ?? [])
        // As restoreSession has it: nothing in front after a fresh start, so
        // the space opens on an empty tab beside its pins (see enter); and a
        // tab whose place no longer reads falls to the first that isn't a pin.
        if saved.active < 0 || (entering && saved.tabs.isEmpty) {
            restored.active = nil
        } else if let own = restored.own {
            restored.active = own
        } else if restored.active == nil {
            restored.active = restored.tabs.first { $0.pin == nil }?.id ?? restored.tabs.first?.id
        }
        restored.own = nil
        restored.groups = saved.groups
        twinsSoon()
        return restored
    }

    private func restoreRow(_ saved: Session.Shape, space: UUID, groups: [TabGroup]) -> Parked {
        var row: [Tab] = []
        var bySavedIndex: [Int: Tab] = [:]
        for (savedIndex, entry) in saved.tabs.enumerated() {
            // An empty page is never written; the first builds of Split View
            // on main wrote one for an empty half.
            guard let saved = URL(string: entry.url), entry.url != "about:blank" else { continue }
            // A tab still in its small window: written so a quit keeps it,
            // not made a second time while it is open.
            if let lifted = entry.lifted, LittleWindow.holding(lifted) != nil { continue }
            // A row read from disk is a browser or window opened afresh: with
            // pins going home, a pin comes back at the page it was pinned at,
            // wherever it had been taken since.
            let home = Browser.home(of: entry, at: saved)
            let url = prefs.pinsGoHome ? home ?? saved : saved
            let tab = Tab(space: space)
            prepare(tab)
            tab.restore(url: url, title: url == saved ? entry.title : url.host ?? "", name: entry.name,
                        state: url == saved ? entry.keepsake?.state : nil)
            // Never later than now: a clock set wrong once would keep the tab forever.
            if let touched = entry.touched { tab.touch(at: min(touched, Date()), looked: entry.unseen != true) }
            tab.letGo = entry.letGo.map { min($0, Date()) }
            tab.mutedByHand = entry.muted
            tab.errand.left = entry.left == true
            tab.pin = entry.pin
            tab.pinID = entry.pin == nil ? nil : entry.pinID
            tab.twinID = entry.pin == nil ? entry.twinID : nil
            tab.listed = entry.pin != nil && entry.listed == true
            tab.home = home
            tab.groupID = entry.pin == nil && groups.contains(where: { $0.id == entry.groupID })
                ? entry.groupID : nil
            row.append(tab)
            bySavedIndex[savedIndex] = tab
        }
        let said = bySavedIndex[saved.active]?.id
        let own = saved.tabs.firstIndex { $0.own == true }.flatMap { bySavedIndex[$0]?.id }
        row = reconcilePins(row, space: space)
        // Pairs, whether Split View is on or not: off, they wait, as groups
        // do. Each tab in one pair at most, and only a pair that still holds.
        var restoredSplits: [TabSplit] = []
        var taken = Set<Tab.ID>()
        for saved in saved.splits {
            let members = saved.tabs.compactMap { bySavedIndex[$0] }
            guard members.count == saved.tabs.count, members.count <= TabSplit.most,
                  !members.contains(where: { taken.contains($0.id) }) else { continue }
            let pair = TabSplit(tabs: members.map(\.id), axis: saved.axis, sizes: saved.sizes,
                                focused: saved.focused.flatMap { bySavedIndex[$0]?.id },
                                scrollsTogether: saved.together ?? false, name: saved.name)
            guard Browser.holds(pair, in: row) else { continue }
            restoredSplits.append(pair)
            taken.formUnion(pair.tabs)
        }
        let defs = Pins.defs(space) + (prefs.showsSharedPins ? Pins.shared(profileID) : [])
        restoredSplits = restoredSplits.map { Browser.shaped($0, in: row, by: defs) }
        restoredSplits += pinnedPairs(in: row, space: space, besides: restoredSplits)
        let active = said.flatMap { id in row.contains { $0.id == id } ? id : nil }
        return Parked(tabs: row, active: active, splits: restoredSplits,
                      own: own.flatMap { id in row.contains { $0.id == id } ? id : nil })
    }

    /// Another space's row put on screen in place of this one (see
    /// Spaces.swift) — empty, for one that restores its own.
    /// `blank`: with nothing in front, an empty tab is, rather than the
    /// first of the row (see frontBlank).
    func showRow(_ row: [Tab], active: Tab.ID?, splits restored: [TabSplit] = [], blank: Bool = false) {
        splits = restored
        tabs = row
        if active == nil, blank { return frontBlank() }
        activeID = active ?? row.first?.id
    }

    /// One tab of the row traded for another, in its place and its pair:
    /// a page handed between windows (PageHandover.swift).
    func trade(_ old: Tab, for new: Tab) {
        guard let index = tabs.firstIndex(where: { $0 === old }) else { return }
        tabs[index] = new
        replaceSplitMember(old.id, with: new.id)
        tabJumps[spaceID]?.replace(old.id, with: new.id)
        if carried?.own == old.id { carried?.own = new.id }
    }

    private func replaceSplitMember(_ old: Tab.ID, with new: Tab.ID) {
        guard let index = splits.firstIndex(where: { $0.contains(old) }) else { return }
        splits[index].replace(old, with: new)
    }

    /// Where a new tab goes: beside the tab you are on — but never among the
    /// pins, which a new tab isn't one of: from a pin, it comes first after
    /// them. A link from another app, with a pin in front, landed between two
    /// (#219).
    func placeForNew() -> Int {
        if prefs.newTabPlace == .top { return pinnedCount }
        if prefs.newTabPlace == .end { return tabs.count }
        guard let here = tabs.firstIndex(where: { $0.id == activeID }) else { return tabs.count }
        let after = activeSplit.flatMap { pair in tabs.firstIndex { $0.id == pair.right } } ?? here
        return max(after + 1, pinnedCount)
    }

    /// Where ⌘T's tab goes, a private one, and a page a link opens in front
    /// of you: the end of the row, as always, unless the top was chosen.
    /// After current is for links opened from the tab you are on.
    func placeForFront() -> Int {
        prefs.newTabPlace == .top ? pinnedCount : tabs.count
    }

    /// Where a link opened behind its page goes — ⌘-click, the middle button,
    /// Open Link in New Tab — with After current: right after that page, and
    /// after the links it already opened, so a row of them reads in the order
    /// they were clicked, as in Safari, Chrome and Arc. Each went straight
    /// after the page, the last clicked first. The run ends when you go to
    /// another tab or the page goes somewhere else. Whatever the new tab
    /// position: Top and Bottom (#621) are for ⌘T and pages opened in front,
    /// and with Top a ⌘-click went to the top too, away from the page it
    /// came from — Arc keeps new tabs on top and links under their page.
    /// In a group, the run stays in it; a pair is one place.
    func placeForLink(from source: Tab?) -> Int {
        guard let source = source.flatMap({ source in tabs.first { $0.id == source.id } }) ?? active,
              let here = tabs.firstIndex(where: { $0.id == source.id }) else { return placeForNew() }
        var anchor = here
        // With links opened in front beside their page, the last of the run
        // still in the row: one of them closed on the way back to the page
        // shouldn't send the next one in front of the others.
        let lastOfRun = linkRun.flatMap { run in
            frontLinksBeside ? tabs.lastIndex { run.opened.contains($0.id) } : tabs.firstIndex { $0.id == run.last }
        }
        if let run = linkRun, run.opener == source.id,
           let last = lastOfRun, last > here,
           tabs[last].groupID == source.groupID {
            anchor = last
        }
        let after = split(for: tabs[anchor]).flatMap { pair in tabs.firstIndex { $0.id == pair.right } } ?? anchor
        return max(after + 1, pinnedCount)
    }

    /// A link just opened behind `source`: the next one goes after it.
    private func noteLink(_ tab: Tab, from source: Tab?) {
        // Every link opened behind passes here — ⌘-click, the middle button,
        // Open Link in New Tab — so ⌃Tab finds it here too. One opened in
        // front is on screen, and takes its place when it is left.
        tabSwitcher.openedBehind(tab.id)
        guard let source, tabs.contains(where: { $0.id == source.id }) else { return }
        let earlier = linkRun.flatMap { $0.opener == source.id ? $0.opened : nil } ?? []
        linkRun = LinkRun(opener: source.id, last: tab.id, opened: earlier.union([tab.id]))
    }

    /// What is said when a link opens behind with the tabs out of sight.
    static let openedBehind = "Opened in a new tab"

    /// A link opened in a tab behind the page — ⌘-click, the middle button,
    /// Open Link in New Tab — while the tabs are folded away: with no row
    /// to see it land in, nothing showed the click had done anything, so a
    /// line says so. With the tabs in sight the new tab is the sign, and a
    /// tab that went beside its page as a pair is on screen already. Its
    /// row glows either way (landed).
    func sayOpenedBehind(_ tab: Tab) {
        landed(tab)
        guard folded, !peeking, tabs.contains(where: { $0.id == tab.id }), !visibleTabIDs.contains(tab.id) else { return }
        announce(Browser.openedBehind, tab: tab.id)
    }

    /// Settings › Tabs › Links opened in front go beside their page, which
    /// counts only with After current: Top and Bottom are for pages opened
    /// in front (see placeForLink).
    var frontLinksBeside: Bool { prefs.frontLinksBeside && prefs.newTabPlace == .next }

    private func placeBlank(_ tab: Tab) {
        guard let from = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let to = placeForFront()
        // Moving an existing tab removes its old slot before inserting it.
        move(tab, to: from < to ? to - 1 : to)
    }

    /// A tab made outside the row — a peek being kept — put in it at `index`.
    func insert(_ tab: Tab, at index: Int) {
        tabs.insert(tab, at: safeInsertionIndex(index))
        rememberSession()
    }

    private func safeInsertionIndex(_ proposed: Int) -> Int {
        let index = min(max(0, proposed), tabs.count)
        guard index < tabs.count, let pair = split(for: tabs[index]), pair.left != tabs[index].id else { return index }
        // Inside a split: after its last page.
        return (tabs.firstIndex { $0.id == pair.right }).map { $0 + 1 } ?? index + 1
    }

    private func adopt(_ tab: Tab) {
        prepare(tab)
        tabs.append(tab)
        if activeID == nil { activeID = tab.id }
    }

    /// Stepping away from a tab. A video you were watching does not stop
    /// existing because you went to look something up.
    private func leaving(spaceRequest: UUID? = nil) {
        guard prefs.floatsOnLeave, spaceFloat.pending == nil || spaceFloat.pending == spaceRequest else { return }
        // A Meet call gets Meet's own window instead (MeetPiP.switched).
        if let active, active.meetPiPArmed, MeetPiP.applies(active.built?.url) { return }
        lift(active, quietly: true, otherwise: otherPane, spaceRequest: spaceRequest)
    }

    /// A space changes its whole row at once, so remember the asynchronous
    /// request until WebKit answers, even if the row has since come back.
    var spaceFloat = SpaceFloatRequest()

    func leavingSpace() {
        guard prefs.floatsOnLeave, !floater.showing, pictured == nil,
              let request = spaceFloat.begin() else { return }
        leaving(spaceRequest: request)
    }

    func returnSpaceVideo() {
        if let id = floating, visibleTabIDs.contains(id) { land() }
        if let id = pictured, visibleTabIDs.contains(id), !scrolledOut { unpicture() }
    }

    private func finishSpaceFloat(_ request: UUID?, tab: Tab, system: Bool) -> Bool {
        guard let request else { return true }
        let current = spaceFloat.finish(request)
        guard current, (tabs + parkedTabs).contains(where: { $0 === tab }),
              !visibleTabIDs.contains(tab.id), !floater.showing, pictured == nil else {
            if system { tab.pictureOff() } else { tab.built?.evaluateInSearch(Isolate.off) }
            return false
        }
        return true
    }

    /// With a split on screen, the page beside the focused one: what floats
    /// when the focused one has nothing playing.
    private var otherPane: Tab? {
        guard let pair = activeSplit, let id = activeID else { return nil }
        return tabs.first { $0.id == pair.partner(of: id) }
    }

    /// Another app in front: the video comes along, as in Arc (Settings ›
    /// General). Only one lifted this way goes home on its own when Search
    /// comes back.
    private(set) var liftedAway = false
    /// Lifted as its window was parked off every screen (windowMoved):
    /// home only once the window is in sight again, not as soon as Lun is.
    private var liftedOffscreen = false
    /// Whether the window was parked at its last move (windowMoved).
    private var windowWasParked = false
    /// Left with the window still in view (appLeft): a window manager
    /// parking it off screen after that lifts the video (windowMoved).
    private var watchingAwayMove = false
    /// Watching the window's occlusion while the app is left with the
    /// window still in view (appLeft).
    private var awayWatch: NSObjectProtocol?

    /// Shown, and off every screen but for a strip at most a point wide,
    /// where a window manager parks a window of a workspace not in view:
    /// AeroSpace leaves a one-point strip at the edge of a display, and
    /// macOS can still say the window is in sight on the desktop in view
    /// (#1640).
    static func parked(_ window: NSWindow) -> Bool {
        if let told = BenchSeams.parking(of: window) { return told }
        // A window never ordered in has no place on a screen worth asking.
        guard window.isVisible, !window.isMiniaturized else { return false }
        let screens = NSScreen.screens
        let frame = window.frame
        return !screens.isEmpty && !screens.contains { screen in
            let shown = screen.frame.intersection(frame)
            return !shown.isNull && shown.width > 1 && shown.height > 1
        }
    }

    func appLeft() {
        // A watch from a leave not yet come back from goes: kept, a second
        // leave left it on for good, to lift the video at any later
        // occlusion change while Search was in the background.
        stopAwayWatch()
        guard prefs.floatsAway, spaceFloat.pending == nil, Browsers.front == nil || Browsers.front === self else { return }
        // Still in view and not parked off screen: the video stays in its
        // page. A window manager may still park it once Lun has lost focus,
        // which floats it then (windowMoved).
        if let window, window.occlusionState.contains(.visible), !Self.parked(window) {
            watchingAwayMove = true
            // In view on another screen — a TV, a second display — while
            // you work on the one under the pointer: nothing to get out of
            // the way of, and the video stays where you put it.
            if let shown = window.screen, let here = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }), shown != here { return }
            // In view on this screen, beside the app you went to: the video
            // stays in its page until the window is out of sight, covered,
            // minimised or on another Space, as macOS says by its occlusion
            // (idea 470). Before, it floated at the first click in another app.
            awayWatch = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.outOfSight() }
            }
            return
        }
        liftAway(offscreen: window.map(Self.parked) ?? false)
    }

    /// Another of Lun's windows made the main one in this one's place: its
    /// video comes along, as from a tab left behind (Settings › Float the
    /// video on its own), once this window is out of sight under the other
    /// or on another desktop, as for another app (appLeft). Before, only a
    /// tab or the whole app left floated it, and going to a second window
    /// left the video behind (#1193). Home as this one is the main window
    /// again (appBack).
    func windowLeft(for other: NSWindow?) {
        guard prefs.floatsOnLeave, spaceFloat.pending == nil, !floater.showing, pictured == nil,
              let other, other !== window, Browsers.all.contains(where: { $0.window === other }) else { return }
        stopAwayWatch()
        if let window, window.occlusionState.contains(.visible) {
            awayWatch = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.outOfSight() }
            }
            return
        }
        liftAway(offscreen: window.map(Self.parked) ?? false)
    }

    /// The window, left in view when the app or the window was left, has
    /// gone out of sight.
    private func outOfSight() {
        guard !NSApp.isActive || NSApp.mainWindow !== window, let window,
              !window.occlusionState.contains(.visible) else { return }
        stopAwayWatch()
        liftAway(offscreen: Self.parked(window))
    }

    /// The window moved. Parked off screen by a window manager, AeroSpace
    /// say, after Lun was left with it in view, or as another of Lun's
    /// windows took the focus with a workspace: its video floats, with no
    /// change in occlusion to say so (#1640). Back on a screen and in sight
    /// with Lun in front: home (windowShown).
    func windowMoved(active: Bool = NSApp.isActive, front: NSWindow? = NSApp.mainWindow ?? NSApp.keyWindow) {
        guard let window else { return }
        let parked = Self.parked(window)
        let wasParked = windowWasParked
        windowWasParked = parked
        if !parked {
            windowShown(active: active, front: front)
        } else if !wasParked, prefs.floatsAway, spaceFloat.pending == nil,
                  active || watchingAwayMove || liftedAway {
            stopAwayWatch()
            liftAway(offscreen: true)
        }
    }

    /// The window's occlusion changed, or it moved back onto a screen: one
    /// whose video was lifted while it was parked goes home once it is in
    /// sight, as appBack would have sent it (a window can come back onto
    /// the display still covered).
    func windowShown(active: Bool = NSApp.isActive, front: NSWindow? = NSApp.mainWindow ?? NSApp.keyWindow) {
        guard liftedAway, window?.occlusionState.contains(.visible) == true else { return }
        desktopChanged(active: active, front: front)
    }

    private func liftAway(offscreen: Bool) {
        // Out already, and its window parked since: home only once it is
        // in sight again (appBack).
        if offscreen, liftedAway {
            liftedOffscreen = true
            return
        }
        // One still out from a leave it has not come back from yet (appBack,
        // on another desktop) is still to go home.
        if !liftedAway, !floater.showing, pictured == nil {
            liftedAway = true
            liftedOffscreen = offscreen
        }
        lift(active, quietly: true, otherwise: otherPane, away: true)
    }

    private func stopAwayWatch() {
        watchingAwayMove = false
        if let awayWatch { NotificationCenter.default.removeObserver(awayWatch) }
        awayWatch = nil
    }

    /// Back, and still on the tab it came from: into the tab again.
    ///
    /// Not while this window is on another desktop than the one in view.
    /// The little window is on every desktop, and Lun can be made the app
    /// in front on one where that is all there is of it. The video went
    /// home then, to a window on a desktop nobody was looking at, and you
    /// were taken back to that desktop after it. It stays out until its
    /// window's desktop is the one in view (desktopChanged).
    ///
    /// Nor while another of Lun's windows is the one come back to. `front`
    /// is that one, the app's main window: coming back to a link's small
    /// window, to Settings or to another browser window brings Lun in front
    /// too, and the video went home to a window nobody had come back to. It
    /// stays out until this window is the main one, which is asked again as
    /// it becomes that (ContentView). The main window and not the one with
    /// the keys: the little window takes the keys when it is clicked or
    /// moved, and has them still when Lun comes back.
    ///
    /// Nor while this window is parked off screen by a window manager, or
    /// was when its video went and is still covered: Lun made the app in
    /// front through another window, or a workspace come back to before
    /// its windows are moved back. It goes home once the window is in
    /// sight (windowMoved, windowShown).
    func appBack(in front: NSWindow?) {
        stopAwayWatch()
        guard window?.isOnActiveSpace ?? true, front === window else { return }
        if liftedAway, let window, Self.parked(window)
            || liftedOffscreen && !window.occlusionState.contains(.visible) { return }
        defer { liftedAway = false }
        if liftedAway, let id = floating, id == activeID { land() }
        if liftedAway, let id = pictured, id == activeID, !scrolledOut { unpicture() }
    }

    /// Another desktop has come into view. Back on this window's own, with
    /// Lun in front, a video that left with the app goes home, as appBack
    /// would have sent it had the window been in view then.
    func desktopChanged(active: Bool = NSApp.isActive, front: NSWindow? = NSApp.mainWindow ?? NSApp.keyWindow) {
        guard liftedAway, active else { return }
        appBack(in: front)
    }

    /// ⌘⇧P, for lifting one out by hand.
    func toggleFloat() {
        guard spaceFloat.pending == nil else { return }
        // Out or home by hand from here on: not one to send home on its own.
        liftedAway = false
        if floater.showing {
            land()
            return
        }
        // One scrolled past is in picture in picture whichever is the choice.
        if scrolledOut {
            let tab = (tabs + parkedTabs).first { $0.id == pictured }
            unpicture()
            tab?.built?.evaluateInSearch(ScrolledPast.toVideo)
            return
        }
        if prefs.floatStyle == .system {
            picture(active, quietly: false, toggle: true, otherwise: otherPane)
            return
        }
        lift(active, quietly: false, otherwise: otherPane)
    }

    /// The tab whose video Search last sent to macOS's picture in picture
    /// (Settings › General › The floating video), to bring back when you
    /// return to it, as Search's own window lands.
    private(set) var pictured: Tab.ID? {
        didSet { if pictured != oldValue { scrolledOut = false } }
    }
    /// `pictured` went there because its page was scrolled past it: it is home
    /// once it is in sight there again, not as soon as its tab is.
    private(set) var scrolledOut = false

    /// The page in `tab` was scrolled past its video, or is back at it
    /// (ScrolledPast). Out only of a page somebody looks at, and only with
    /// nothing else out: one already floating, from whatever tab, stays the
    /// one. Refused, it stays in its page, and nobody is told.
    func scrolled(_ tab: Tab, past: Bool) {
        guard past else {
            guard pictured == tab.id, scrolledOut else { return }
            // Its tab left in the same moment: it comes home with that.
            if visibleTabIDs.contains(tab.id) { unpicture() } else { scrolledOut = false }
            return
        }
        guard ScrolledPast.applies(to: tab), visibleTabIDs.contains(tab.id), !watchingAgent, spaceFloat.pending == nil,
              let window, window.occlusionState.contains(.visible), !Self.parked(window),
              !floater.showing, pictured == nil, NativePiP.out.allObjects.isEmpty,
              !Browsers.all.contains(where: { $0.pictured != nil }),
              let page = tab.built, page.fullscreenState == .notInFullscreen else { return }
        NativePiP.allow(page.configuration.preferences, on: true)
        // Before the page has answered: its tab left in that moment would
        // lift the same video into Lun's window.
        pictured = tab.id
        scrolledOut = true
        page.evaluateInSearch(ScrolledPast.out()) { [weak self, id = tab.id] answer in
            MainActor.assumeIsolated {
                guard let self, answer as? String != "in", self.pictured == id, self.scrolledOut else { return }
                self.pictured = nil
            }
        }
    }

    /// The page's picture in picture is over, or went with its document, or
    /// with its tab, closed or asleep.
    func pictureEnded(_ webView: WKWebView) {
        NativePiP.out.remove(webView)
        guard let id = pictured else { return }
        let page = (tabs + parkedTabs).first { $0.id == id }?.built
        if page == nil || page === webView { pictured = nil }
    }

    /// The video playing in `tab` into picture in picture (NativePiP).
    /// `toggle`: ⇧⌘P, which also brings one back. `borrowed`: Lun's own
    /// window is the choice, and found no video it can take (lifted): one
    /// in another site's frame, or in a shadow root. Such a page is let into
    /// picture in picture for it, and one refused there has nowhere else
    /// to go.
    private func picture(_ tab: Tab?, quietly: Bool, toggle: Bool = false, otherwise: Tab? = nil, spaceRequest: UUID? = nil, borrowed: Bool = false) {
        guard let tab, !tab.isBlank, !tab.asleep, tab.web.fullscreenState == .notInFullscreen else {
            if let otherwise { picture(otherwise, quietly: quietly, toggle: toggle, spaceRequest: spaceRequest) }
            else if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            return
        }
        if quietly, tab.pageAddress?.host().map(Grounded.holds) == true {
            if let otherwise { picture(otherwise, quietly: quietly, toggle: toggle, spaceRequest: spaceRequest) }
            else if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            return
        }
        if borrowed { NativePiP.allow(tab.web.configuration.preferences, on: true) }
        let script = NativePiP.script(toggle: toggle, playingOnly: borrowed, onCall: tab.capture.any)
        let held = quietly ? holdPlayers([tab, otherwise]) : nil
        askPicture(tab, script: script) { [weak self, weak tab] answer in
            guard let self else { return }
            // After what is asked next, below, whose own hold has begun by
            // then. On its way in, its row waits on until WebKit says the
            // video is there (hasVideoInPictureInPictureDidChange), or its
            // time is up, should it never get there.
            defer { if answer != "in" { self.releasePlayers(held) } }
            guard let tab else {
                if let spaceRequest { _ = self.spaceFloat.finish(spaceRequest) }
                return
            }
            switch answer {
            case "in":
                if self.finishSpaceFloat(spaceRequest, tab: tab, system: true) { self.pictured = tab.id }
            case "out":
                if let spaceRequest { _ = self.spaceFloat.finish(spaceRequest) }
                if self.pictured == tab.id { self.pictured = nil }
            case "refused" where !borrowed:
                // A page that keeps its video out of picture in picture
                // (disablePictureInPicture, a player that blocks it) floats
                // in Lun's own window instead (#1193). It had only said so.
                self.lift(tab, quietly: quietly, spaceRequest: spaceRequest, own: true)
            case "refused":
                if let spaceRequest { _ = self.spaceFloat.finish(spaceRequest) }
                if !quietly { self.announce("This page keeps its video to itself") }
            default:
                if let otherwise { return self.picture(otherwise, quietly: quietly, toggle: toggle, spaceRequest: spaceRequest) }
                if let spaceRequest { _ = self.spaceFloat.finish(spaceRequest) }
                if !quietly { self.announce("Nothing is playing here") }
            }
        }
    }

    /// `script` in the page and, finding no video there, in the frames below
    /// it that played, the latest first: an embedded player from another
    /// site (YouTube's or Vimeo's on a blog, a course's) is a frame of its
    /// own, out of reach of the page's script, and nothing floated (#1193).
    private func askPicture(_ tab: Tab, script: String, then: @escaping @MainActor (String?) -> Void) {
        let web = tab.web
        func next(_ answer: String?, _ frames: ArraySlice<WKFrameInfo>) {
            guard answer == nil || answer == "none", let frame = frames.first else { return then(answer) }
            web.evaluateJavaScript(script, in: frame, in: Web.world) { result in
                MainActor.assumeIsolated { next(try? result.get() as? String, frames.dropFirst()) }
            }
        }
        web.evaluateInSearch(script) { answer in
            MainActor.assumeIsolated { next(answer as? String, ArraySlice(tab.playedFrames.reversed())) }
        }
    }

    /// Back into its tab, from macOS's picture in picture.
    func unpicture() {
        guard let id = pictured else { return }
        pictured = nil
        (tabs + parkedTabs).first { $0.id == id }?.pictureOff()
    }

    /// WebKit's word that a video of a page's went into macOS's picture in
    /// picture or came out of it, sent there by Lun or by the page's own
    /// button. Out again, by its window's cross too, there is nothing left
    /// to bring home: `pictured` stayed set until its tab was gone back to.
    @objc(_webView:hasVideoInPictureInPictureDidChange:)
    func webView(_ webView: WKWebView, hasVideoInPictureInPictureDidChange there: Bool) {
        // Not there, for one that never was, ends nothing.
        if there { NativePiP.out.add(webView) } else if NativePiP.out.contains(webView) { pictureEnded(webView) }
        guard let tab = anyTab(for: webView), tab.inPictureInPicture != there else { return }
        if prefs.showsPlayer { objectWillChange.send() }
        tab.inPictureInPicture = there
    }

    /// The button at the top right of macOS's picture in picture, back to the
    /// video. WebKit puts it back into its page only once that page is seen,
    /// and the page is most often a tab behind another one, or behind another
    /// app: until someone shows it, the button did nothing. Its tab comes to
    /// the front, in its window, with Search, and the tab you were on keeps
    /// its own video where it is rather than taking the window's place.
    @objc(_webViewFullscreenMayReturnToInline:)
    func webViewFullscreenMayReturnToInline(_ webView: WKWebView) {
        guard let tab = anyTab(for: webView) else { return }
        if let space = parked.first(where: { $0.value.tabs.contains { $0 === tab } })?.key {
            switchSpace(to: space)
        }
        guard tabs.contains(where: { $0 === tab }) else { return }
        let scrolled = pictured == tab.id && scrolledOut
        if pictured == tab.id { pictured = nil }
        select(tab, floatPrevious: false)
        if scrolled { tab.built?.evaluateInSearch(ScrolledPast.toVideo) }
        Browsers.show(self)
        // The system PiP button can be clicked while another app is active.
        // Bring Search forward the same way as the floating window's button.
        guard !Store.testing else { return }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Back to tab in Meet's mini window (MeetPiPWindow.returnToTab): the
    /// call's tab in front, in its space, and Lun forward, as from macOS's
    /// picture in picture above.
    func showCall(_ id: Tab.ID) {
        guard let tab = (tabs + parkedTabs).first(where: { $0.id == id }) else { return }
        if let space = parked.first(where: { $0.value.tabs.contains { $0 === tab } })?.key {
            switchSpace(to: space)
        }
        guard tabs.contains(where: { $0 === tab }) else { return }
        select(tab, floatPrevious: false)
        Browsers.show(self)
        guard !Store.testing else { return }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Everything but the video goes out of the way, and the page it lives in
    /// moves house — into a small window that stays above everything.
    /// `otherwise`: the other page of a pair, tried when this one has
    /// nothing playing.
    /// `own`: Lun's window whatever the choice, for a video picture in
    /// picture was refused (picture).
    /// `away`: another app or window in front, not another tab.
    private func lift(_ tab: Tab?, quietly: Bool, otherwise: Tab? = nil, spaceRequest: UUID? = nil, own: Bool = false, away: Bool = false) {
        // One scrolled past is out already, and stays the one.
        if quietly, scrolledOut {
            if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            return
        }
        // One floating video at a time: one still in Search's window from
        // before picture in picture was chosen stays the only one out.
        if prefs.floatStyle == .system, !own {
            guard !floater.showing else { return }
            return picture(tab, quietly: quietly, otherwise: otherwise, spaceRequest: spaceRequest)
        }
        // A tab just put down with ⌘W has no page to lift a video out of, and
        // asking it would only build an empty view to ask.
        guard let tab, tab.isWeb, !tab.asleep, !floater.showing else {
            if let otherwise { lift(otherwise, quietly: quietly, spaceRequest: spaceRequest, away: away) }
            else if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            return
        }
        // A video filling the screen stays in its own space, as in Safari.
        // Its page is lent to WebKit's full-screen window, and moving it out
        // into the floating one left that window up, empty and black, to
        // come back to.
        guard tab.web.fullscreenState == .notInFullscreen else {
            if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            return
        }
        // On its own, only a video somebody watches (Isolate.real: heard,
        // big enough, longer than a loop, not a preview), from any site: a
        // hero background on a studio's home page plays muted, and stays.
        // Only streaming sites' did before, and players elsewhere (Video.js,
        // Plyr, a broadcaster's own) stayed behind (idea 1248). Nor from a
        // site you grounded in its site card. ⌘⇧P still lifts from anywhere.
        // And only with a video playing there, as the page says (see
        // MediaKeys.watch): leaving a paused one on YouTube took a picture
        // of the page and a look through it, 20 to 30 ms, for nothing.
        if quietly, tab.pageAddress?.host().map(Grounded.holds) == true
            || !(tab.playingVideo || tab.noisy) {
            if let otherwise { lift(otherwise, quietly: quietly, spaceRequest: spaceRequest, away: away) }
            else if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            return
        }
        // A picture of the page as it is, asked for in the same breath as the
        // isolation and before it: the page's process answers in the order
        // it is asked, so the picture is of the page before anything moved.
        // Isolating only once the picture is back would be a tenth of a
        // second late, and a muted video, which WebKit stops when nobody can
        // see it, might no longer be playing. The whole of the picture
        // covers the tab when the video lands, until the page has settled
        // there.
        //
        // At no more than a million and a bit pixels, the size of the page in
        // points or less: WebKit paints a picture of a page on the processor,
        // and one of the whole page at a Retina screen's size took half a
        // second (YouTube, 1412×728 points: 480 ms; 110 ms at one pixel a
        // point). The video's frame is cut from it at about the little
        // window's size anyway, and the tab's picture is up for a moment.
        let shape = tab.web.bounds.size
        let fine = tab.web.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let most = (1_200_000 * shape.width / max(shape.height, 1)).squareRoot()
        let picture = WKSnapshotConfiguration()
        picture.afterScreenUpdates = false
        picture.snapshotWidth = NSNumber(value: Double(min(shape.width, most) / fine))
        var shot: NSImage??
        var found: Any??
        var alone: NSImage??
        // Going to another tab, the stage holds on to this page, unseen,
        // until it is in the little window or has nothing to float.
        let stage = tab.web.superview as? StageView
        stage?.keep(tab.web)
        let held = quietly ? holdPlayers([tab, otherwise]) : nil
        var went = false
        func all() {
            guard !went, let shot, let found else { return }
            // A page that keeps its size out there (Float.kept) has no still
            // over it, and no picture of the video alone to wait for.
            let picture = Float.kept(found, in: tab.web)
            guard picture != nil || alone != nil else { return }
            went = true
            // After it floats, or what is asked next has a hold of its own.
            defer { releasePlayers(held) }
            lifted(tab, shot: shot, alone: alone ?? nil, picture: picture, found: found, quietly: quietly, otherwise: otherwise, spaceRequest: spaceRequest, own: own, away: away)
            if floating == tab.id { leftStage = stage }
            stage?.letGo(tab.web)
        }
        tab.web.takeSnapshot(with: picture) { image, _ in
            MainActor.assumeIsolated {
                shot = .some(image)
                all()
            }
        }
        // Google Meet has a window of its own for its calls (MeetPiP).
        let meet = tab.web.url?.host().map { MeetPiP.hosts.contains($0.lowercased()) } == true
        let call: Isolate.Call? = !tab.capture.any ? nil : quietly && !away && !meet ? .leaving : .other
        tab.web.evaluateInSearch(Isolate.asking(call) + (quietly ? Isolate.quietly : Isolate.on)) { answer in
            MainActor.assumeIsolated {
                found = .some(answer)
                all()
            }
        }
        // And one of the video alone, asked for in the same breath after the
        // isolation, for the little window's still. Cut from the first, the
        // still carried whatever the page draws over the video, which the
        // little window never shows: the player's controls and gradients,
        // its watermark, captions, a dialog. The window opened on them, and
        // they vanished as the still came off (#543). Painted with the rest
        // of the page hidden, this one costs little.
        tab.web.takeSnapshot(with: picture) { image, _ in
            MainActor.assumeIsolated {
                alone = .some(image)
                all()
            }
        }
    }

    /// The page isolated, or not, and pictured as it was before: into the
    /// little window, or on to the other page of a pair.
    private func lifted(_ tab: Tab, shot: NSImage?, alone: NSImage?, picture: NSRect?, found answer: Any?, quietly: Bool, otherwise: Tab?, spaceRequest: UUID? = nil, own: Bool = false, away: Bool = false) {
        guard let found = answer as? [String: Any], found["floating"] as? Bool == true else {
            if let otherwise { return lift(otherwise, quietly: quietly, spaceRequest: spaceRequest, away: away) }
            // None in the page itself that Lun's window can take: one in
            // another site's frame, or in a shadow root, goes into macOS's
            // picture in picture instead (#1193). Lun's window shows the
            // page's own document, and a frame from elsewhere is out of its
            // reach. Not for one sent here because it refused that.
            if !own { return self.picture(tab, quietly: quietly, toggle: !quietly, spaceRequest: spaceRequest, borrowed: true) }
            if let spaceRequest { _ = spaceFloat.finish(spaceRequest) }
            if !quietly { announce("Nothing is playing here") }
            return
        }
        guard finishSpaceFloat(spaceRequest, tab: tab, system: false) else { return }
        // Out again before it had settled in its tab: the page isn't as it
        // was left yet, and the picture from the first time still is.
        var left = shot
        if landed?.tab == tab.id {
            left = landed?.picture
            landing.end()
        }
        leftAs = left.map { (tab.id, $0) }
        floating = tab.id
        tab.floating = true
        ownFloater()
        // The still is for a page laid out at the little window's size: one
        // that keeps its own shows the live video from the first.
        let still = picture != nil ? nil : alone.flatMap { alone in
            Float.still(
                of: alone,
                picture: (found["alone"] as? [NSNumber] ?? []).map(\.doubleValue),
                page: (found["page"] as? [NSNumber] ?? []).map(\.doubleValue)
            )
        }
        let call = found["call"] as? Bool == true && tab.capture.any
        floater.lift(tab.web, still: still, picture: picture, devices: call ? tab.devices : nil)
        guard call else { return }
        // Its buttons change as WebKit says a device has.
        devicesWatch = CallWatch(tab.web) { [weak self, weak tab] in
            guard let self, let tab, self.floating == tab.id, self.devicesWatch != nil else { return }
            self.floater.devices = tab.devices
        }
    }

    /// The devices of the call floating now, and since when it has had none.
    private var devicesWatch: CallWatch?
    private var devicesGone: Date?
    /// Where the page floating now was shown, for a call to go back to.
    private weak var leftStage: StageView?

    /// Whether the call floating from `tab` is over: neither camera nor
    /// microphone in use, for longer than it takes a page to change from one
    /// microphone to another.
    private func callOver(_ tab: Tab) -> Bool {
        guard devicesWatch != nil, !tab.capture.any else {
            devicesGone = nil
            return false
        }
        let since = devicesGone ?? Date()
        devicesGone = since
        return Date().timeIntervalSince(since) >= 2
    }

    /// The page as it was when its video went out, for covering the tab with
    /// while it lands.
    private var leftAs: (tab: Tab.ID, picture: NSImage)?
    /// The tab covered now, and with what, until its page has settled.
    private var landed: (tab: Tab.ID, picture: NSImage)?
    private let landing = Settling()

    /// Back into its tab. The stage takes the page again on its next layout,
    /// which is what the self-healing there is for.
    ///
    /// The tab shows the page as it was left until the page is that again
    /// (see Isolate.off). Put back as it comes, it showed the video alone at
    /// the little window's size, then the page around it, then the video
    /// growing into its place. `covering`: false for a tab on its way out,
    /// with nobody to see it land.
    func land(covering: Bool = true) {
        // Another window's video: that window takes it back.
        if floating == nil, let owner = Browsers.all.first(where: { $0 !== self && $0.floating != nil }) {
            return owner.land(covering: covering)
        }
        // The window closes whatever else is true. Tying that to the bookkeeping
        // is how a little window outlives the thing that opened it.
        if floater.showing { floater.drop() }
        let left = leftAs
        leftAs = nil
        guard let id = floating, let tab = (tabs + parkedTabs).first(where: { $0.id == id }) else { return }
        floating = nil
        // One landing at a time: one still settling elsewhere is uncovered now.
        landing.end()
        if covering, let left, left.tab == id {
            tab.cover(with: left.picture)
            landed = left
        }
        tab.floating = false
        devicesWatch?.stop()
        devicesWatch = nil
        devicesGone = nil
        if covering { leftStage?.takeBack(tab.web) }
        leftStage = nil
        tab.web.evaluateInSearch(Isolate.off)
        guard landed != nil else { return }
        landing.watch(tab.web, within: 1.5) { [weak self, weak tab] in
            guard let self, let landed = self.landed else { return }
            self.landed = nil
            tab?.uncover(landed.picture)
        }
    }

    /// What this window kept by a tab's id, gone as the tab leaves it: closed
    /// (Tab.close), or another window's now (prepare). It is not heard here
    /// again to put any of it right.
    func dropTraces(of tab: Tab) {
        rowKeys[tab.id] = nil
        // Only when it is there: the window is drawn again for a change.
        if sounding.contains(tab.id) { sounding.removeAll { $0 == tab.id } }
    }

    func prepare(_ tab: Tab) {
        if let before = tab.delegate as? Browser, before !== self { before.dropTraces(of: tab) }
        tab.delegate = self
        armSwipeClose(tab)
        // With two pages up, the keys going to the other one — Tab walked
        // past the last field of this one — make it the focused page, so the
        // outline, ⌘L and the site card follow what is being typed into.
        tab.onKeys = { [weak self] tab in
            guard let self, let pair = activeSplit, pair.contains(tab.id), activeID != tab.id else { return }
            focusPane(tab)
        }
        tab.onLink = { [weak self] tab, address in
            guard let self, prefs.showsLinks, visibleTabIDs.contains(tab.id) else { return }
            linkStatus.show(address, over: tab.built)
        }
        tab.onPick = { [weak self] tab, veil in
            guard let self, let host = curtain.host(of: tab.address) else { return }
            let selector = veil.selector
            // A private tab writes nothing down, hidden.json included: taken
            // off this page only.
            if tab.shy {
                tab.passingVeils.append(veil)
                tab.applyVeils(curtain.css(on: host) + tab.passingCSS)
                tab.stillShows(veil.target) { [weak self, weak tab] shows in
                    // Its page may be gone by now, and the pick with it.
                    guard let self, let tab, tab.passingVeils.contains(veil) else { return }
                    guard shows else { return announce("Hidden on this page — ⌘Z puts it back", about: "hiding") }
                    tab.passingVeils.removeAll { $0.selector == selector }
                    tab.applyVeils(curtain.css(on: host) + tab.passingCSS)
                    announce(Self.keptOnScreen, about: "hiding")
                }
                return
            }
            curtain.hide(veil, on: host)
            reveil(host)
            // Said once the page shows it gone, not before: a rule the page
            // outranks was announced as hidden, and listed, while the thing
            // stayed in front of you (#1270). One that didn't take is
            // neither kept nor listed.
            tab.stillShows(veil.target) { [weak self, weak tab] shows in
                guard let self, let tab else { return }
                guard shows else { return announce("Hidden — ⌘Z puts it back", about: "hiding") }
                if let veil = curtain.veils(on: host).first(where: { $0.selector == selector }) {
                    curtain.restore(veil, on: host)
                }
                reveil(host)
                announce(Self.keptOnScreen, about: "hiding")
            }
        }
        tab.onShape = { [weak self] tab, veil in
            guard let self, let host = curtain.host(of: tab.address) else { return }
            let done = veil.shape?.resized == true ? "Resized" : "Moved"
            // A private tab writes nothing down: changed on this page only.
            if tab.shy {
                guard let list = Curtain.reshaped(veil, in: tab.passingVeils) else { return }
                tab.passingVeils = list
                tab.applyVeils(curtain.css(on: host) + tab.passingCSS)
                return announce(done + " on this page only. ⌘Z puts it back", about: "hiding")
            }
            curtain.shape(veil, on: host)
            reveil(host)
            announce(done + ", kept for this site. ⌘Z puts it back", about: "hiding")
        }
        tab.onPickEnd = { [weak self] tab in
            guard let self, picking === tab else { return }
            veiling = false
            picking = nil
        }
        tab.onImageMenu = { [weak self] tab, url in self?.showImageMenu(for: tab, at: url) }
        tab.onPictureItems = { [weak self] tab, url in self?.pictureItems(for: tab, at: url) ?? [] }
        tab.onImageItem = { [weak self] tab, url, action in
            guard let self, let web = tab.built else { return }
            switch action {
            case .copy: copyImage(at: url, in: tab)
            case .download: downloadImage(at: url, from: web)
            case .photos: addImageToPhotos(at: url, in: tab)
            }
        }
        tab.searchName = { [weak self] in self.map { $0.prefs.engine.name(custom: $0.prefs.customEngine) } }
        tab.onSearch = { [weak self] tab, text in
            guard let self, let url = self.searchURL(for: text) else { return }
            // From a private tab, the search is private too (see open(_:foreground:atEnd:from:)).
            self.open(url, foreground: true, from: tab)
        }
        // A selected address, the same way: private from a private tab.
        tab.onGoTo = { [weak self] tab, url in self?.open(url, foreground: true, from: tab) }
        tab.onStoreAdd = { [weak self] tab in self?.addFromStore(tab) }
        // The middle button on a link opens it beside the tab you are on, as
        // it does in every other browser (see MiddleRelay).
        // From a private tab, the new one is private too, as for ⌘-click.
        tab.onMiddleClick = { [weak self] tab, url, front in self?.openClicked(url, foreground: front, from: tab, view: tab.built) }
        tab.onOpenStep = { [weak self] tab, url, front in self?.openFromHistory(url, from: tab, foreground: front) }
        tab.onCross = { [weak self] tab, url in self?.replace(tab, going: url) }
        tab.onFileLink = { [weak self] tab, url, blank in
            if blank { self?.open(url, foreground: true, from: tab) } else { tab.go(to: url) }
        }

        // The caret in a sign-in box: the accounts kept for this site hang
        // from the box, and go when the caret does. Nothing is filled on
        // its own — the way Safari does it, and what a person expects.
        tab.onField = { [weak self] tab, spot, passwords, name, wide, code, fill in
            self?.hang(from: tab, spot, passwords: passwords, name: name, wide: wide, code: code, fill: fill)
        }

        tab.onCredentials = { [weak self] tab, host, user, password, clear in
            // an extension's own page isn't a site: Bitwarden's unlock pin was offered as its password.
            // Nor a sign-in a coding agent sent: it is not yours to keep.
            guard let self, prefs.savesPasswords, !password.isEmpty, !tab.shy, !tab.agent,
                  !Vault.isNever(host), tab.address.flatMap(Browser.extensionHost(of:)) == nil
            else { return }
            // A password manager extension that asked Chrome's way to do the
            // saving itself.
            if #available(macOS 15.4, *), Extensions.of(profileID).passwordSavingTakenBy != nil { return }
            let login = Login(host: host, user: user, password: password, used: nil, clear: clear)
            // Made up here (useStrongPassword), and the page has taken it.
            if tab.madePassword?.matches(origin: tab.sentOrigin, password: password) == true {
                _ = madePasswords.took(password, user: user, origin: tab.sentOrigin, tab: tab)
                return
            }
            // Just filled from the Passwords app: it is kept there already.
            if tab.appleFill?.matches(host: host, user: user, password: password) == true { return }
            offerOwn(login)
        }
        tab.onCardSent = { [weak self] tab, host, fields in
            self?.cardSent(from: tab, site: host, fields)
        }
        tab.onPickTrouble = { [weak self] _, reason in
            self?.announce("Couldn't hide that — \(reason)", about: "hiding")
        }

        tab.onScrollBy = { [weak self] tab, dy in self?.scrollTogether(from: tab, by: dy) }

        // The line at the bottom doubles as the zoom read-out: it keeps being
        // rewritten while you pinch and fades a moment after you stop.
        tab.onZoom = { [weak self] _, value in
            guard let self else { return }
            let percent = Int((value * 100).rounded())
            guard percent != zoomShown else { return }
            zoomShown = percent
            announce("\(percent)%", about: "zoom")
        }
        listen(to: tab)
    }

    /// What this window listens to in a tab, kept with the tab and not with
    /// the window. In the window's own set, every tab closed over a week of
    /// use left its five behind, and a tab moved to another window went on
    /// being heard by the first. A tab prepared again is listened to once,
    /// and one taken from another window is heard here before that window
    /// lets go of it: its listeners are the ones these take the place of.
    func listen(to tab: Tab) {
        var listeners = Set<AnyCancellable>()
        defer { tab.listeners = listeners }

        // What plays, and what the player paused, for the player at the foot
        // of the sidebar (Player.swift).
        Publishers.CombineLatest(tab.$noisy.removeDuplicates(), tab.$stilled.removeDuplicates())
            .dropFirst()
            .sink { [weak self, weak tab] noisy, stilled in
                guard let self, let tab else { return }
                heard(tab, noisy: noisy, stilled: stilled)
            }
            .store(in: &listeners)

        // A page's title lands a beat after the page itself, and a history
        // entry that only ever holds an address is half a memory.
        // Anywhere a tab lands is worth remembering for next launch.
        tab.$address
            .dropFirst()
            .sink { [weak self, weak tab] going in
                guard let self else { return }
                rememberSession()
                // Said before it is there. A pin leaving its page, or home
                // again: Tabs › Back to Pinned Page is greyed or not by it,
                // and the menus only hear the browser.
                if let tab, tab.pin != nil, let home = tab.home,
                   PinDouble.wandered(tab) == Browser.samePage(home, going) { objectWillChange.send() }
            }
            .store(in: &listeners)

        tab.$sound.map(\.byHand).removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.rememberSession() }
            .store(in: &listeners)

        // Named or grouped here: so in the other windows, with Same tabs in
        // every window on (Twins.swift). Nothing otherwise.
        tab.$name.dropFirst().map { _ in () }
            .merge(with: tab.$groupID.dropFirst().map { _ in () })
            .sink { [weak self] in self?.twinsSoon() }
            .store(in: &listeners)

        tab.$title
            .dropFirst()
            .sink { [weak self, weak tab] title in
                // A translated title is the page's in your words, not its own:
                // history keeps the page's (Translate.swift).
                guard let tab, !tab.shy, tab.translator == nil, let url = tab.address else { return }
                self?.history(of: tab).retitle(url, title)
            }
            .store(in: &listeners)
    }

    /// Put the cursor back in the field, from wherever asked.
    func askFocus() { focusRequest += 1 }

    /// A key typed between ⌘T and the field taking the keys, kept for it.
    ///
    /// The field comes a turn or two of the run loop after it is asked for —
    /// later still with Split View, where it waits for the stage to say where
    /// the page is — and a hand already typing got there first: the first
    /// letter or two went to the page being left, or nowhere. Held for half
    /// a second at most, and only typing: a key with ⌘ or ⌃ is a shortcut.
    func holdKey(_ event: NSEvent) -> Bool {
        guard let asked = focusAsked, CACurrentMediaTime() - asked < 0.5,
              fieldShowing, editingTab == nil,
              event.modifierFlags.intersection([.command, .control]).isEmpty
        else { return false }
        if heldKeys.isEmpty {
            // The field never came: what was typed goes where it would have.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, !self.heldKeys.isEmpty else { return }
                self.focusAsked = nil
                self.letGo(in: event.window)
            }
        }
        heldKeys.append(event)
        return true
    }

    /// The field has the keys: what was held goes to it, in order.
    func fieldFocused(in window: NSWindow) {
        focusAsked = nil
        letGo(in: window)
    }

    private func letGo(in window: NSWindow?) {
        let held = heldKeys
        heldKeys = []
        // Straight to the window, which hands a key to whatever has the
        // keys: not back through the app, whose monitor would hold it again.
        for event in held { window?.sendEvent(event) }
    }

    // MARK: - guessing

    /// ⌘K again, with ⌘ still down: one step further down the list.
    func stepSummon() {
        cycling = true
        walk(1)
    }

    /// ⌘ let go of: take whatever the walk landed on.
    func landSummon() {
        summonHeld = false
        guard cycling else { return }
        cycling = false
        guard picked != nil else { return }
        submit()
    }

    /// ⌘K. Only what is open, nothing else.
    func summon() {
        guard sole(.switcher) else { return }
        let words = wordsToCarry ?? ""
        reviewing = false
        cancelTabEdit()
        launching = false
        inlineEdit = false
        summoning = true
        // Search Tabs… clicked in the menu raises it with ⌘ up, and no
        // release would come to say so: the next ⌘K walked the list.
        summonHeld = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        typed = words
        editing = true
        focusRequest += 1
    }

    /// True from ⌘K raising the switcher until ⌘ is let go of; false when it
    /// was raised with ⌘ up.
    private var summonHeld = false

    /// ⌘K pressed, by its key or its menu item. With ⌘ still down from the
    /// press that raised the switcher, a step down its list, as ⌘Tab walks;
    /// pressed afresh while it is up, it is put away, as ⌘T and ⌘L put theirs.
    /// It used to walk on a fresh press too, so ⌘K, let go, ⌘K switched to
    /// the second page in the list with no list left to say so.
    func searchTabsKey() {
        if summoning, editing, summonHeld, !offers.isEmpty {
            stepSummon()
        } else if summoning, editing {
            // Back to the blank tab's own field, or the page as it was.
            if active?.isBlank == false { putAway() } else { dismiss() }
        } else {
            summon()
        }
    }

    /// ⌘T's floating field, nothing typed, on the New Tab row it picks by
    /// itself (guess): no row you went to.
    var onRowItCameUpOn: Bool {
        launching && typing.pickedByTyping && typed.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func guess() {
        // Only ever under an empty field's places (see weekTip).
        var tip: FirstWeek.Tip?
        defer { if typing.tip != tip { typing.tip = tip } }
        // ⌘K asks nobody (see askEngine, at the end).
        if summoning || typed.trimmingCharacters(in: .whitespaces).isEmpty {
            suggester.stop()
            engineWords = ("", [])
            // A field emptied starts again from the history as it is now.
            if siteChip == nil { pastSearches = nil }
        }
        guard !summoning else {
            offers = openPages(matching: typed)
            // What Return does with words no open page answers to, as a row of
            // its own after the pages that do: a new tab, so the page ⌘K was
            // pressed over stays as it was (⌘L is the key for changing it).
            // Unsaid, Return took the address to that page.
            if let row = switcherFallback() { offers.append(row) }
            ending = nil
            // The most recent page is already chosen, so ⌘K then Return is the
            // whole gesture.
            picked = offers.isEmpty ? nil : 0
            return
        }

        // A site in the field: its search for what is typed after it, what
        // you searched it for before, and your engine's suggestions when the
        // site is your engine (see engineQuestion).
        if let site = siteChip {
            siteOffer = nil
            ending = nil
            picked = nil
            let words = typed.trimmingCharacters(in: .whitespaces)
            let search = site.url(for: words).map { [Suggestion(key: words, title: site.name, url: $0, kind: .search)] } ?? []
            offers = search + searchedOffers(for: words, on: site)
            if !words.isEmpty { askEngine() }
            return
        }

        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else {
            offers = listsRecent ? recentPlaces() : []
            ending = nil
            picked = nil
            siteOffer = nil
            // ⌘T's floating field, nothing typed: an ordinary new tab on top,
            // already picked, so ⌘T then Return is the new tab ⌘T makes
            // without the field. The empty field listed nothing, and Return
            // left it up (#1315). ↓ goes on to the rows under it. Picked as
            // pickTop() picks, so the field stays empty rather than saying
            // the row's name.
            if launching {
                offers.insert(.command(.newTab), at: 0)
                picked = 0
                typing.pickedByTyping = true
            }
            tip = weekTip()
            return
        }
        // "red": Reddit's search, a Tab away.
        let site = prefs.searchesSites && !summoning
            ? SiteSearch.match(typed, learnedToo: profileID == Profile.personalID, keywords: prefs.keywords) { [history] in history.visits(to: $0.map(\.host)) }
            : nil
        if siteOffer != site { siteOffer = site }

        (offers, ending, endingPlace) = placeOffers(for: typed)
        // The empty page of a pair is there to bring a page in, and its list
        // of open tabs goes once typing starts (SplitView's OpenTabs): the
        // open tabs that answer to what is typed come first, as in ⌘K, so
        // one past that list's six is a ↓ away rather than loaded again.
        // Only here: anywhere else ⌘K is the key for open pages.
        if let blank = active, blank.isBlank, let pair = split(for: blank) {
            // Three, as before ⌘K listed them all: they go above the places.
            let open = openPages(matching: typed).prefix(3).filter { offer in
                guard let id = offer.tab, let tab = tabs.first(where: { $0.id == id }) else { return false }
                return !pair.contains(id) && !tab.bench && tab.shy == blank.shy
            }
            // A page offered as open isn't offered again as a place to load,
            // which looks the same and would open it a second time.
            let shown = Set(open.map(\.url))
            offers = open + offers.filter { $0.tab != nil || !shown.contains($0.url) }
        }
        // A row that was picked stops being the right row the moment the
        // question changes.
        picked = nil
        if launching, prefs.arcTabPopup { offerTabs() }
        if prefs.returnTakesTop, picked == nil { pickTop() }
        askEngine()
    }

    /// Settings › Browsing › Return takes the top suggestion (#1556): the
    /// place on top of the list is picked as you type, as in Arc's command
    /// bar, so Return goes to the page you can see rather than searching
    /// for the words. The field keeps what was typed, and ↑ lets go of the
    /// row, as with ⌘T's open tabs. Only a place: a search on top is what
    /// Return does already, and a command on top keeps Return as it does
    /// everywhere. An address typed out goes where it says, and one the grey
    /// ending finishes goes where the field shows.
    private func pickTop() {
        guard offers.first?.canBePickedWhileTyping(typed, ending: ending) == true else { return }
        picked = 0
        typing.pickedByTyping = true
    }

    /// ⌘T's field with Arc-style tab popup on: the open tabs, then the pins,
    /// that answer to what is typed join the places a new tab would go
    /// (Browser.arrange), and one whose name or address starts with what
    /// was typed goes on top, picked as you type, so Return goes to the page
    /// you have rather than opening it again. Any other tab is only listed:
    /// one with the words somewhere in its name took Return from nearly
    /// every search. The field keeps what was typed; the rest of the tab's
    /// address follows it in grey when what was typed starts it. A command
    /// on top keeps Return, as it does everywhere else.
    private func offerTabs() {
        let found = tabOffers(for: typed)
        guard !found.isEmpty else { return }
        let shown = Set(found.map { History.identity(for: $0.url) })
        let rest = offers.filter { $0.kind.isCommand || !shown.contains(History.identity(for: $0.url)) }
        offers = Browser.arrange(open: found, among: rest, typed: typed, ending: ending)
        guard let first = offers.first, first.tab != nil, Browser.strong(first, typed: typed, ending: ending) else { return }
        picked = 0
        typing.pickedByTyping = true
        // Grey after the caret only what Return now goes to: the rest of the
        // tab's address, never history's.
        let words = typed.trimmingCharacters(in: .whitespaces)
        let address = Address.pretty(first.url)
        ending = !words.isEmpty && words == typed && address.lowercased().hasPrefix(words.lowercased()) && address.count > words.count
            ? String(address.dropFirst(words.count)) : nil
        endingPlace = first.url
    }

    /// Open tabs among the places for what is typed, as Firefox and Zen rank
    /// them: never in Return's place unless their name or address starts
    /// with the words (`strong`), when they go on top, as Arc's ⌘T has them;
    /// otherwise under the places and above the search, where they are a
    /// look away but take nothing. A command on top stays on top.
    static func arrange(open: [Suggestion], among places: [Suggestion], typed: String, ending: String?) -> [Suggestion] {
        let top = open.filter { strong($0, typed: typed, ending: ending) }
        let under = open.filter { offer in !top.contains(offer) }
        var rest = places
        let command = rest.first?.kind.isCommand == true ? [rest.removeFirst()] : []
        let words = rest.firstIndex { !$0.kind.isPlace || !$0.holds(typed) } ?? rest.endIndex
        return command + top + rest[..<words] + under + rest[words...]
    }

    /// Whether an open tab is what Return should go to: its address starts
    /// with what was typed, or is it, pasted whole; or its name starts with
    /// it, unless the field is finishing the words towards another address,
    /// which in Firefox would win.
    static func strong(_ offer: Suggestion, typed: String, ending: String?) -> Bool {
        let whole = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !whole.isEmpty else { return false }
        if Suggestion.address(of: offer.url, startsWith: whole) { return true }
        if let page = Address.url(from: typed),
           History.identity(for: CleanLink.clean(page)) == History.identity(for: CleanLink.clean(offer.url)) {
            return true
        }
        return ending == nil && offer.key.lowercased().hasPrefix(whole)
    }

    /// The open tabs, then the pins, that answer to what is typed, the best
    /// answer first and, between equals, the one looked at last: at most
    /// three of the one and two of the other, so the list stays short. Not
    /// the tab the field was raised over, which is already in front.
    func tabOffers(for typed: String) -> [Suggestion] {
        let whole = typed.trimmingCharacters(in: .whitespaces).lowercased()
        let words = whole.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        let front = activeID
        let candidates: [Tab] = tabs.filter { $0.id != front && !$0.isBlank && !$0.bench }
        // A whole address names its tab as well as the start of one does.
        let isPage = Browser.pageTyped(typed)
        let scored: [(tab: Tab, score: Int)] = candidates.map { tab in
            (tab: tab, score: isPage(tab) ? 3 : Browser.relevance(of: tab, to: words, whole: whole))
        }
        let ranked = scored.filter { $0.score > 0 }.sorted { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.tab.touched > b.tab.touched
        }
        let matching: [Tab] = ranked.map(\.tab)
        let open = matching.filter { $0.pin == nil }.prefix(3)
        let pins = matching.filter { $0.pin != nil }.prefix(2)
        return (open + pins).compactMap { tab in
            guard let url = tab.address else { return nil }
            return Suggestion(key: tab.label, title: Address.pretty(url), url: url, kind: .open, tab: tab.id, pinned: tab.pin != nil)
        }
    }

    /// How well what is typed names a tab: 3 when its name or address starts
    /// with it, 2 when every word typed starts a word of the name or a part
    /// of the address, 1 when every word is somewhere in them, 0 not at all.
    /// One letter counts only at the start of a word, or "e" would name
    /// every tab there is.
    static func relevance(of tab: Tab, to words: [String], whole: String) -> Int {
        let name = tab.label.lowercased()
        let address = tab.address.map { Address.pretty($0).lowercased() } ?? ""
        if name.hasPrefix(whole) || address.hasPrefix(whole) { return 3 }
        let text = name + " " + address
        let parts = text.split { !$0.isLetter && !$0.isNumber }
        if words.allSatisfy({ word in parts.contains { $0.hasPrefix(word) } }) { return 2 }
        if whole.count >= 2, words.allSatisfy({ text.contains($0) }) { return 1 }
        return 0
    }

    // MARK: - the engine's suggestions

    /// Asks the engine for the words it would suggest, when Settings ›
    /// General › Suggestions from your search engine is on and these words
    /// may leave the Mac (EngineSuggest.sendable). What it said for the
    /// words before stays, those that still fit, until it answers these:
    /// rows that came and went with every key would be a list nobody could
    /// read.
    let suggester = EngineSuggester()
    /// The engine's last words, and what they answered.
    private var engineWords: (asked: String, words: [String]) = ("", [])

    /// The question this field may ask the engine, or nil when it may not:
    /// the switch off, a private tab, ⌘K, a site or a shortcut in charge,
    /// or words that look like anything but a search.
    func engineQuestion(for typed: String) -> URL? {
        guard prefs.engineSuggests, !summoning, active?.shy != true,
              EngineSuggest.sendable(typed)
        else { return nil }
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let site = siteChip {
            // A site in the field is asked only when it is your engine: the
            // switch says your engine, so words typed to Reddit never go to
            // Google, nor words typed to Google when DuckDuckGo is yours.
            guard Engine.bareHost(of: prefs.engine.template(custom: prefs.customEngine)) == site.host else { return nil }
        } else if Keyword.match(typed, in: prefs.keywords) != nil {
            return nil
        }
        return EngineSuggest.url(for: words, engine: prefs.engine, custom: prefs.customSuggest,
                                 test: EngineSuggest.testEndpoint)
    }

    /// Where a suggestion taken from the list goes: the site in the field,
    /// or the engine.
    private func suggestionURL(for words: String) -> URL? {
        if let site = siteChip { return site.url(for: words) }
        return searchURL(for: words)
    }

    /// Rows for what a site was searched for before: the last few before a
    /// word is typed, then those the words begin. `typedBefore` is what
    /// stands before the words in the field ("yt " for a shortcut), so a row
    /// walked to puts back the whole of what would be typed.
    private func searchedOffers(for words: String, on site: SearchSite, typedBefore: String = "") -> [Suggestion] {
        let needle = words.lowercased()
        let past = searchedBefore(on: site).filter { $0.lowercased().hasPrefix(needle) && $0.lowercased() != needle }
        return past.prefix(words.isEmpty ? 5 : 3).compactMap { word in
            site.url(for: word).map { Suggestion(key: typedBefore + word, title: "", url: $0, kind: .searched) }
        }
    }

    /// What the site in the field was searched for before, newest first:
    /// read from the history once when the site goes in, not at every key.
    /// Never in a private tab, whose field says nothing of where you have been.
    private func searchedBefore(on site: SearchSite) -> [String] {
        guard active?.shy != true else { return [] }
        // By template, not host: two shortcuts on one host, on two ports
        // say, have searches of their own.
        if let pastSearches, pastSearches.template == site.template { return pastSearches.words }
        let host = site.host.split(separator: "/").first.map(String.init) ?? site.host
        let words = SiteSearch.pastSearches(on: site, in: history.everything(matching: host))
        pastSearches = (site.template, words)
        return words
    }
    private var pastSearches: (template: String, words: [String])?

    private func askEngine() {
        guard offers.first?.links == nil, let question = engineQuestion(for: typed) else {
            suggester.stop()
            engineWords = ("", [])
            return
        }
        let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // Until the answer: last time's words that still begin with these.
        let lower = words.lowercased()
        let places = Set(offers.map { $0.key.lowercased() })
        let still = engineWords.words.filter {
            $0.lowercased().hasPrefix(lower) && $0.lowercased() != lower && !places.contains($0.lowercased())
        }
        if !still.isEmpty { offers += engineOffers(still) }
        suggester.ask(question, words: words, route: SpaceProxy.key(for: spaceID)) { [weak self] answer in
            guard let self else { return }
            // Typed on since, or the field gone: nothing to answer.
            guard self.typed.trimmingCharacters(in: .whitespacesAndNewlines) == words,
                  self.fieldShowing, self.engineQuestion(for: self.typed) != nil
            else { return }
            let mine = self.offers.filter { $0.kind != .suggested }
            // A row of the engine's that the arrow keys are on stays put.
            if let picked = self.picked, picked >= mine.count { return }
            self.engineWords = (words, answer)
            let places = Set(mine.map { $0.key.lowercased() })
            self.offers = mine + self.engineOffers(answer.filter { !places.contains($0.lowercased()) })
        }
    }

    private func engineOffers(_ words: [String]) -> [Suggestion] {
        words.prefix(EngineSuggest.most).compactMap { word in
            suggestionURL(for: word).map { Suggestion(key: word, title: "", url: $0, kind: .suggested) }
        }
    }

    /// What an address field offers for what is typed in it, and the rest of
    /// the address it would complete to, with the address of the row that
    /// comes from: ⌘L's field and the one in the tab ask the same question
    /// (#534).
    func placeOffers(for typed: String) -> (offers: [Suggestion], ending: String?, place: URL?) {
        if let links = linkOffers(for: typed) { return (links, nil, nil) }
        // Three places and, if it can't be a place, a search. No open pages:
        // ⌘K exists for those, and mixing them in here made the list long
        // enough that reading it cost more than typing the address would have.
        //
        // Your bookmarks first, by name or address, then where you have been
        // (idea 417): a bookmark is a place you chose to keep. One place of
        // history stays if it has one, the front door the field completes
        // towards, and a page that is both is one row, the bookmark's.
        let visited = history.suggestions(for: typed, limit: 3)
        var list: [Suggestion] = []
        var seen = Set<String>()
        func add(_ place: Suggestion) {
            if list.count < 3, seen.insert(History.identity(for: place.url)).inserted { list.append(place) }
        }
        let front = visited.first.map { History.identity(for: $0.url) }
        let kept = bookmarks.places(for: typed, limit: 3)
        for place in kept.found {
            if list.count == 2, let front, !seen.contains(front), History.identity(for: place.url) != front { break }
            add(place)
        }
        visited.forEach(add)
        // A bookmark found only through a typo: under where you have been.
        kept.slips.forEach(add)
        // Tabs open on your other devices (Sync with iCloud), as Safari
        // shows iCloud Tabs: under your own places, a page here already
        // being the same row.
        var elsewhere = 0
        for page in ICloudSync.shared.offers(for: typed) where seen.insert(History.identity(for: page.url)).inserted {
            list.append(page)
            elsewhere += 1
        }
        // Then where your other devices have been, in the two rows those
        // tabs leave: only in a space with the Personal profile's history,
        // the one that syncs, so a signed-out space's or another profile's
        // field never offers it.
        if history === Profiles.history(Profile.personalID) {
            for place in ICloudSync.shared.historyOffers(for: typed, limit: 2 - elsewhere)
            where seen.insert(History.identity(for: place.url)).inserted {
                list.append(place)
            }
        }
        // Last in the list, and only when what was typed cannot be a place.
        if !typed.isEmpty, Address.url(from: typed) == nil {
            if let (keyword, rest) = Keyword.match(typed, in: prefs.keywords),
               let asked = Engine.url(for: rest, template: keyword.template) {
                list.append(Suggestion(key: typed, title: keyword.name, url: asked, kind: .search))
                // A shortcut is a site put in the field, typed out: what you
                // searched it for before, as under the site's chip.
                let site = SearchSite(name: keyword.name, host: keyword.name, template: keyword.template)
                let before = String(typed.prefix(while: { !$0.isWhitespace })) + " "
                list += searchedOffers(for: rest, on: site, typedBefore: before)
            } else if let asked = searchURL(for: typed) {
                list.append(
                    Suggestion(key: typed, title: prefs.engine.name(custom: prefs.customEngine), url: asked, kind: .search)
                )
            }
        }
        // A place found only by forgiving a typo goes under the search: the
        // words as typed are likelier what was meant ("smootify" is a site
        // of its own, not Spotify), and Firefox doesn't offer it at all.
        let slips = list.filter { $0.kind.isPlace && !$0.holds(typed) }
        if !slips.isEmpty { list = list.filter { !slips.contains($0) } + slips }
        // First, not last: typing "settings" to reach Settings is the whole
        // point, and it would otherwise sit under a search for the word.
        let command = prefs.commandBar ? AddressCommand.matching(typed, in: self) : nil
        if let command { list.insert(.command(command), at: 0) }
        // A partial command goes last, so Return still does what it did.
        if prefs.commandBar, let near = AddressCommand.near(typed, in: self) { list.append(.command(near)) }
        // The menus' commands and Settings' pages, as Arc's Command Bar has
        // them: under the rest, never the row Return takes.
        if prefs.commandBar, !list.isEmpty { list += AddressCommand.listed(typed, in: self).map(Suggestion.command) }
        // Neither a page already open nor a command has an address to
        // complete towards. And with a command on top, Return runs it: a
        // grey ending in the field ("history" finishing as history.com)
        // would promise a place Return doesn't go to.
        // Towards where you have been first, as before bookmarks were here,
        // then towards a bookmark.
        let places = list.filter { $0.kind != .open && $0.kind != .elsewhere && !$0.kind.isCommand }
        let finish = command != nil ? nil
            : history.finish(typed, among: places.filter { $0.kind != .bookmark } + places.filter { $0.kind == .bookmark })
        // Worked out from the addresses, before a search page's row is read
        // as the words it searched: the grey ending still finishes an address.
        return (readAsSearches(list, typed: typed), finish?.rest, finish?.place)
    }

    /// A page from history that is a search's results reads as the search
    /// it was, "naruto vs one piece" on Reddit, instead of its address
    /// (reddit.com/search/?q=naruto%20vs%20one%20piece): the words, the
    /// site's name, and the mark of a past search. It still goes to that
    /// page. One that is the search the field is already offering, your
    /// engine for exactly what was typed, isn't shown twice.
    private func readAsSearches(_ list: [Suggestion], typed: String) -> [Suggestion] {
        guard list.contains(where: { $0.kind == .visited }) else { return list }
        let engine = prefs.engine.template(custom: prefs.customEngine)
        let sites = [SearchSite(name: prefs.engine.name(custom: prefs.customEngine),
                                host: Engine.bareHost(of: engine) ?? "", template: engine)]
            + prefs.keywords.filter { Keyword.accepts($0.template) }.map {
                SearchSite(name: $0.name, host: $0.name, template: $0.template)
            }
            + SiteSearch.builtIn
            + (profileID == Profile.personalID ? SiteSearch.learned : [])
        let asked = typed.trimmingCharacters(in: .whitespaces).lowercased()
        var seen = Set<String>()
        return list.compactMap { place in
            guard place.kind == .visited,
                  let (site, words) = sites.lazy.compactMap({ site in
                      SiteSearch.words(in: place.url, searchedOn: site).map { (site, $0) }
                  }).first
            else { return place }
            if site.template == engine, words.lowercased() == asked { return nil }
            // "naruto+vs" and "naruto%20vs" are two pages but one search.
            guard seen.insert(site.template + " " + words.lowercased()).inserted else { return nil }
            return Suggestion(key: words, title: site.name, url: place.url, kind: .searched)
        }
    }

    /// ⌘K's last row: where what was typed goes when it isn't an open page.
    /// On a blank tab that tab takes it, as before; over a page, a new tab.
    private func switcherFallback() -> Suggestion? {
        let words = typed.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty, let url = fieldDestination(for: words) else { return nil }
        let isAddress = Address.file(from: words) ?? Address.url(from: words) != nil
        let here = active?.isBlank ?? true
        let title = isAddress
            ? (here ? "Open in this tab" : "Open in a new tab")
            : (here ? "Search in this tab" : "Search in a new tab")
        return Suggestion(key: words, title: title, url: url, kind: isAddress ? .known : .search)
    }

    /// A quiet line in ⌘K's list when it has no page to offer, so an empty
    /// switcher reads as an answer rather than as one still working.
    var switcherNote: String? {
        guard summoning, offers.isEmpty else { return nil }
        return typed.trimmingCharacters(in: .whitespaces).isEmpty ? "No other tabs open" : "No open tab matches"
    }

    /// Whether the empty field lists where you went last: a new tab's, ⌘T's
    /// floating one or an empty tab's own, never ⌘L's over a page. Not where
    /// something else already stands under the field: the open tabs an
    /// empty side of a pair offers.
    private var listsRecent: Bool {
        guard prefs.recentInNewTab else { return false }
        if launching { return true }
        guard let blank = active, blank.isBlank else { return false }
        return split(for: blank) == nil
    }

    /// A new tab's field before anything is typed, with Recent places in
    /// the new tab on in Settings: the last few places you went that aren't
    /// open in this window (⌘K is for those), so the likeliest new tab is an
    /// arrow key away. Only from this Mac's history, nothing asked of
    /// anybody, and nothing from a private tab, which keeps no history to
    /// offer. Nothing is chosen until an arrow key chooses it: Return on an
    /// empty field still opens nothing, or in ⌘T's floating field the New
    /// Tab row above them (see guess()).
    private func recentPlaces() -> [Suggestion] {
        guard active?.shy != true else { return [] }
        let open = Set(tabs.compactMap { $0.address.map(History.identity(for:)) })
        return history.recent()
            .filter { !open.contains($0.key) }
            .prefix(5)
            .map { Suggestion(key: $0.address, title: $0.title, url: $0.url, kind: .visited) }
    }

    /// What is open, most recently looked at first, filtered by what has been
    /// typed. On an empty field this is the whole point of the summon: it is
    /// the tab strip, except you read it only when you ask for it. Not the
    /// tab in front, which ⌘K is pressed over — unless `front`: the address
    /// field raised from another app (Launcher.swift) is pressed over none.
    /// Every one, so ⌘K reaches any tab as ⌃Tab does (#533): it stopped at
    /// six, and at three once typing began, and a tab past them could not
    /// be found from it at all. The list scrolls (Omnibox.switcherRows).
    func openPages(matching typed: String, front: Bool = false) -> [Suggestion] {
        let needle = typed.trimmingCharacters(in: .whitespaces).lowercased()
        let isPage = Browser.pageTyped(typed)
        return tabs
            .filter { (front || $0.id != activeID) && !$0.isBlank }
            .filter { tab in
                guard !needle.isEmpty else { return true }
                if isPage(tab) { return true }
                let address = tab.address.map { Address.pretty($0) } ?? ""
                return tab.label.lowercased().contains(needle) || address.contains(needle)
            }
            .sorted { $0.touched > $1.touched }
            .compactMap { tab in
                guard let url = tab.address else { return nil }
                return Suggestion(
                    key: tab.label,
                    title: Address.pretty(url),
                    url: url,
                    kind: .open,
                    tab: tab.id
                )
            }
    }

    /// Which tabs have the page whose address was typed or pasted whole.
    /// The name and the pretty address that words are matched against have
    /// no scheme and no query, so a pasted link found nothing and its page
    /// was opened a second time. Compared without what only says where a
    /// click came from (CleanLink), on both sides: a link pasted with its
    /// utm_ tags is the page open without them. A link to a part of the
    /// page (#section) is that page only in a tab at the same part, since
    /// switching to the tab wouldn't go there.
    static func pageTyped(_ typed: String) -> (Tab) -> Bool {
        guard let url = Address.url(from: typed) else { return { _ in false } }
        let page = History.identity(for: CleanLink.clean(url))
        return { tab in
            guard let open = tab.address, History.identity(for: CleanLink.clean(open)) == page else { return false }
            return url.fragment == nil || url.fragment == open.fragment
        }
    }

    /// A row clicked in the list, taken directly rather than through the
    /// keyboard's selection. The pointer and the arrow keys are answering the
    /// same question but must not share an answer: a list that appears under a
    /// resting cursor would otherwise rewrite the field before you had moved.
    func take(_ offer: Suggestion) {
        // ⌘K's own last row, chosen with the pointer: a new tab, as Return.
        let aside = summoning && active?.isBlank == false
        let finding = summoning
        summoning = false
        if case .command(let command) = offer.kind, command.address == nil {
            // As in submit(): what named it is no tab's words.
            typed = ""
            command.run(on: self)
        } else if let id = offer.tab, let tab = tabs.first(where: { $0.id == id }) {
            // From the empty page of a pair, as Return takes it (submit):
            // that tab comes into the pair.
            if let blank = active, blank.isBlank, split(for: blank) != nil,
               tab.shy == blank.shy, split(for: tab)?.contains(blank.id) != true {
                fill(blank, with: tab)
            } else {
                // Found: the words were for that, not the empty tab's own.
                if finding { typed = "" }
                select(tab)
            }
        } else if let page = InternalPage(url: offer.url) {
            // search://settings and the rest: the page's own tab, as Return.
            show(page)
        } else {
            goFromField(to: offer.url, fromSwitcher: aside, aside: false, front: false,
                        typedAddress: false, guessed: false)
        }
        editing = false
        typed = ""
        picked = nil
    }

    /// A backspace means the ending was not wanted. Recomputing it on the very
    /// next keystroke is right; putting it back on this one is what makes a
    /// field impossible to shorten.
    func stopCompleting() { ending = nil }

    /// Tab with a site offered: the site goes into the field as a chip, and
    /// what was typed to name it is let go. True when it did.
    func lockSiteOffer() -> Bool {
        guard prefs.searchesSites, siteChip == nil, let site = siteOffer else { return false }
        siteOffer = nil
        typed = ""
        siteChip = site
        return true
    }

    /// The arrow keys walk the list, and walking off the top lets go of it.
    func walk(_ step: Int) {
        guard !offers.isEmpty else { return }
        // A tab picked by what was typed, let go of: its address goes from
        // the grey ending too, so Return opens what was typed.
        if typing.pickedByTyping, picked == 0, step < 0 { ending = nil }
        switch picked {
        case nil:
            picked = step > 0 ? 0 : offers.count - 1
        case let here?:
            let next = here + step
            picked = (next < 0 || next >= offers.count) ? nil : next
        }
    }

    // MARK: - the address field

    /// ⌘L. The current address comes up selected, so typing over it replaces it
    /// and Escape puts it back.
    func edit() {
        inlineEdit = false
        // Again while it is up over the page: put away, as Escape would.
        if editing, !summoning, !launching, active?.isBlank == false {
            putAway()
            return
        }
        // From ⌘T or ⌘K, what was typed stays, for this page now.
        let words = wordsToCarry
        summoning = false
        launching = false
        // A peek in front is the page being read: its address, not the
        // one of the tab underneath (idea 691).
        let peek = words == nil && peekInFront ? peekTab?.shownURL : nil
        typed = words ?? peek.map(Address.displayed) ?? shownAddress
        editing = true
        editingPeek = peek != nil
        // Where the address is in sight, it is changed there.
        inlineEdit = peek == nil && editsInLine
        focusRequest += 1
    }

    /// The address bar is on screen for the page in front, for ⌘L to open:
    /// above the page (Toolbar) it is there with the column in icons or
    /// folded away too, until a page fills the screen.
    private var editsInLine: Bool {
        guard prefs.addressLine, active.map({ !$0.isBlank }) ?? false else { return false }
        return layout.toolbar ? !frontFillsHere : !(sidebar && layout.iconColumn) && !folded
    }

    func dismiss() {
        summoning = false
        cycling = false
        // The floating new tab was never a tab: nothing is left behind but
        // what was typed, for the next ⌘T to carry on with.
        if launching {
            launchDraft = typed
            launchDraftIsPrivate = active?.shy == true
            launching = false
            siteChip = nil
            editing = false
            typed = ""
            return
        }
        // Esc with a site in the field: the site goes, the field stays.
        if siteChip != nil {
            siteChip = nil
            return
        }
        // Esc on the empty page of a pair: the page isn't wanted after all.
        if let tab = active, tab.isBlank, split(for: tab) != nil {
            editing = false
            typed = ""
            close(tab)
            return
        }
        // A blank tab has nothing behind the field to go back to.
        guard active?.isBlank == false else { return }
        editing = false
        typed = ""
    }

    /// Shift-Return, once Settings › Browsing › Shift-Return searches with
    /// has an engine (#848): exactly what was typed, searched there. The
    /// row picked, the ending offered, a site in the field and a site
    /// shortcut are all passed over — the words go as they are, the way a
    /// search for an address someone typed would. False, with none chosen,
    /// leaves the key to Return.
    @discardableResult
    func submitToShiftEngine() -> Bool {
        guard let engine = prefs.shiftEngine else { return false }
        guard let url = Engine.url(for: typed, template: engine.template(custom: prefs.shiftCustom)) else {
            refusals += 1
            return true
        }
        summoning = false
        siteChip = nil
        picked = nil
        if launching {
            // The floating new tab, as Return: a tab of its own.
            open(url, foreground: true, from: active, loose: true)
        } else {
            (active ?? tabs.first)?.go(to: url)
        }
        editing = false
        typed = ""
        return true
    }

    /// Return. A row picked from the list wins; otherwise what the field was
    /// finishing for you wins, at the address of the row it comes from;
    /// otherwise what you actually typed. If none of those is a place,
    /// nothing happens and the field says so.
    ///
    /// `aside`: ⌘Return, as in Safari. The place opens in a new tab and the
    /// tab you were on is left as it was, behind it unless `front` (⇧⌘Return)
    /// asks to go there. In ⌘T's floating field, whose Return opens a new tab
    /// already, it takes the field as it is instead (see submitAsShown).
    /// `taken`: → has put the ending in the text, which only the editor knows.
    func submit(aside: Bool = false, front: Bool = false, taken: Bool = false) {
        if takesLinks() { return }
        if aside, launching, !summoning, siteChip == nil, submitAsShown(taken: taken) { return }
        // With a site in that field, its search in front too, as Return opens it.
        let aside = aside && !(launching && siteChip != nil)
        // Words given to ⌘K over a page go to a new tab (see switcherFallback).
        let fromSwitcher = summoning && active?.isBlank == false
        // A page already open is switched to, not opened again.
        if let picked, offers.indices.contains(picked),
           let id = offers[picked].tab,
           let tab = tabs.first(where: { $0.id == id }) {
            let finding = summoning
            summoning = false
            // From the empty page of a pair: that tab comes into the pair.
            if let blank = active, blank.isBlank, split(for: blank) != nil, !aside,
               tab.shy == blank.shy, split(for: tab)?.contains(blank.id) != true {
                fill(blank, with: tab)
                return
            }
            // Found: the words were for that, not the empty tab's own.
            if finding { typed = "" }
            select(tab)
            editing = false
            typed = ""
            return
        }

        // The switcher proposes nothing but pages you have open. It still has
        // to accept an address typed into it, though — the two fields look
        // alike, and a Return that quietly does nothing is the worst answer
        // either of them could give.
        if summoning {
            summoning = false
            guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else {
                editing = false
                return
            }
        }

        // The row the arrow keys chose, or else the top one: a command is
        // only ever on top, and there it is what Return does. Walked past,
        // Return goes where it always went.
        let chosen = (picked.flatMap { offers.indices.contains($0) ? offers[$0] : nil }) ?? offers.first
        if let new = chosen?.newDocument {
            return goFromField(to: new.url, fromSwitcher: fromSwitcher, aside: aside, front: front, typedAddress: false, guessed: false)
        }
        if case .command(let command) = chosen?.kind {
            // Cleared first: the command opens tabs, and "new tab" stayed in
            // the empty tab it was typed in, or came back at the next ⌘T.
            typed = ""
            command.run(on: self)
            editing = false
            typed = ""
            picked = nil
            return
        }

        // vnc://, ssh://, an app's own link: typed for the app that opens
        // it, as Safari does (#1473), not searched for.
        if picked == nil, ending == nil, siteChip == nil, let url = Address.otherApp(from: typed) {
            if Store.testing { Browser.handedOff.append("\(url.scheme ?? ""): typed") } else { NSWorkspace.shared.open(url) }
            editing = false
            typed = ""
            return
        }

        let target: URL?
        if let picked, offers.indices.contains(picked) {
            target = offers[picked].url
        } else if ending != nil {
            target = endingPlace ?? Address.url(from: completed)
        } else {
            target = fieldDestination(for: typed)
        }

        guard let url = target else {
            refusals += 1
            return
        }
        // search://settings and the rest: the page's own tab, one of each.
        if let page = InternalPage(url: url) {
            show(page)
            picked = nil
            return
        }
        // An address typed (or finished from what was typed), not a search:
        // kept under the name it was typed by if the site sends you elsewhere.
        let typedAddress = picked == nil && (ending != nil || Address.url(from: typed) != nil)
        // Typed as it is, with no scheme, and nothing picked or finished
        // from the list: the field's guess at an address, not one you
        // confirmed. If it can't be found, it isn't tried again by itself
        // unless you have been there before (DNSRetry).
        let guessed = picked == nil && ending == nil && siteChip == nil
            && !typed.contains("://") && Address.url(from: typed) != nil
        goFromField(to: url, fromSwitcher: fromSwitcher, aside: aside, front: front,
                    typedAddress: typedAddress, guessed: guessed)
    }

    /// The row Tab or the arrows walked to, whose address or words the field
    /// shows in place of what was typed. Never one picked by the typing
    /// itself, which the field says nothing of.
    private var walkedRow: Suggestion? {
        guard !typing.pickedByTyping, let picked, offers.indices.contains(picked) else { return nil }
        return offers[picked]
    }

    /// ⌘Return in ⌘T's floating field (#1355, upstream Search #2308): exactly
    /// what the field shows, in a new tab in front, as Return opens one. An
    /// address as typed or as Tab finished it, never the open tab it belongs
    /// to; anything else searched for with the default engine. The row picked
    /// by the typing, the grey ending and a site shortcut are passed over; an
    /// ending `taken` with → is the field's, and goes where Return takes it.
    /// False leaves the key to Return: nothing typed, where the New Tab row is
    /// what there is to take (#1353), a command walked to, or another app's
    /// link.
    private func submitAsShown(taken: Bool) -> Bool {
        let row = walkedRow
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if let row {
            if row.kind.isCommand { return false }
        } else if text.isEmpty {
            return false
        } else if Address.otherApp(from: text) != nil {
            picked = nil
            ending = nil
            return false
        }
        let finished = taken && row == nil && ending != nil ? endingPlace : nil
        let address = row == nil ? finished ?? Address.url(from: text) : nil
        guard let url = row?.url ?? finished ?? Address.file(from: text) ?? address ?? searchURL(for: text) else {
            refusals += 1
            return true
        }
        if let page = InternalPage(url: url) {
            show(page)
            picked = nil
            return true
        }
        goFromField(to: url, fromSwitcher: false, aside: false, front: true, typedAddress: address != nil,
                    guessed: address != nil && finished == nil && !text.contains("://"))
        return true
    }

    /// An explicit address skips draft completion, commands and site searches,
    /// but goes where Return would send an address from this field.
    func submit(address: URL) {
        let fromSwitcher = summoning && active?.isBlank == false
        summoning = false
        goFromField(to: address, fromSwitcher: fromSwitcher, aside: false, front: false,
                    typedAddress: false, guessed: false)
    }

    private func goFromField(to url: URL, fromSwitcher: Bool, aside: Bool, front: Bool,
                             typedAddress: Bool, guessed: Bool) {
        var going: Tab?
        if launching || fromSwitcher, !aside {
            // The floating new tab: what was typed gets a tab of its own, and
            // the page the field was raised over stays as it was. The same for
            // ⌘K, whose field looks no different.
            going = open(url, foreground: true, from: active, loose: true)
        } else if aside {
            // Opened behind the page by hand, as a ⌘-clicked link is: it may
            // wait to load (Settings › Tabs › Load background tabs…).
            going = open(url, foreground: front, from: active, mayWait: true)
        } else if editingPeek, peekInFront, let peek = peekTab {
            peek.go(to: url)
        } else {
            going = active ?? tabs.first
            going?.go(to: url)
        }
        going?.typedVisit = typedAddress ? TypedVisit(url) : nil
        if guessed, let going { going.dnsRetry.typedGuess(url) }
        going?.httpsGuess = guessed && url.scheme == "https" ? url : nil
        editing = false
        typed = ""
    }

    // MARK: - the page

    func zoom(by factor: CGFloat) { active?.magnify(by: factor) }
    func resetZoom() { active?.resetZoom() }

    /// ⌘⇧R. The article, and nothing that was arranged around it.
    // MARK: - dark pages

    /// Whether ⇧⌘D has anything to do: on, not paused, and the frame dark,
    /// since a light frame darkens nothing.
    var canDusk: Bool { canDusk(active) }

    /// The same for a given tab: the site card's, which in Split View can be
    /// the page beside the one with the keys.
    func canDusk(_ tab: Tab?) -> Bool {
        prefs.darkensPages && !Dusk.shared.paused && Dusk.frameIsDark
            && Dusk.host(of: tab?.pageAddress) != nil
    }

    /// ⇧⌘D: the site you're on, darkened or left as it is, the other way
    /// from now. Kept for the site; in a private tab, for this page alone.
    func toggleDusk(_ tab: Tab? = nil) {
        let tab = tab ?? active
        guard prefs.darkensPages else { return darkenByBoost(tab) }
        guard canDusk(tab), let tab else { return }
        dusk(!tab.dusked, tab)
    }

    /// With dark pages off, as Lun has them until someone turns them on
    /// (DuskOffer), ⇧⌘D did nothing at all (#524). A site is darkened by its
    /// Boost then, so the key turns the Boost's Dark on and off, whatever
    /// look Lun has.
    private func darkenByBoost(_ tab: Tab?) {
        guard let host = BoostDoor.host(for: tab) else { return }
        say(SiteStyles.shared.toggleDark(on: host) ? "\(host) dark" : "\(host) as it is", of: tab, about: "dark")
    }

    func dusk(_ on: Bool, _ tab: Tab) {
        guard let host = Dusk.host(of: tab.pageAddress) else { return }
        if tab.shy {
            tab.built?.evaluateInSearch(Dusk.shared.forced(for: host, on))
        } else {
            Dusk.shared.choose(on, for: host, native: tab.duskNative)
        }
    }

    /// ⌥⇧⌘D: every page as its site made it, until pressed again or Search
    /// quits. For showing someone a site the way they see it.
    func pauseDusk() {
        guard prefs.darkensPages else { return }
        Dusk.shared.pause(!Dusk.shared.paused)
        announce(Dusk.shared.paused ? "Pages as their sites made them, until ⌥⇧⌘D" : "Light pages darkened again",
                 about: "dark")
    }

    /// The darkening as it now stands, into every tab's next page and the
    /// page each is showing: taken over, let go, or, for a site not known
    /// yet, looked at.
    private func redusk() {
        for tab in dressed {
            tab.arm(hiding: curtain.css(on: curtain.host(of: tab.address)))
            redusk(tab, on: Dusk.host(of: tab.pageAddress))
        }
    }

    /// The darkening as it now stands, into the page a tab is showing. A
    /// site not known yet is looked at, except a page darkened on a site
    /// measured dark by itself: ⇧⌘D or the Boost's Dark taken back there
    /// leaves the site unknown again, and the look passes a darkened page
    /// by, so it stayed dark (#1652, Search#2617). That one is let go.
    private func redusk(_ tab: Tab, on host: String?) {
        guard let web = tab.built else { return }
        if !Dusk.shared.unsure(host) {
            web.evaluateInSearch(Dusk.shared.update(for: host))
        } else if Dusk.letsGoUnsure(dusked: tab.dusked, shy: tab.shy, native: tab.duskNative) {
            web.evaluateInSearch(Dusk.letGo)
        } else {
            duskLook(tab)
        }
        SidePanelPages.shared.restyleSite(nil, in: self)
    }

    /// A page on a site not known to be light, looked at from outside as it
    /// is drawn (see Dusk.look). Light, and it is darkened now, and every
    /// page of the site after it from its first frame; dark, and it is left
    /// with nothing in it.
    func duskLook(_ tab: Tab) {
        guard let web = tab.built, let url = web.url, let host = Dusk.host(of: url),
              Dusk.shared.unsure(host), !tab.dusked, tab.showsData == nil else { return }
        Dusk.look(at: web) { [weak self, weak tab] dark in
            MainActor.assumeIsolated {
                guard let self, let tab, let dark, tab.built === web, web.url == url, tab.showsData == nil,
                      Dusk.shared.unsure(host) else { return }
                tab.duskNative = dark
                // A private tab remembers nothing, not even this.
                if !tab.shy { Dusk.shared.saw(host, dark: dark) }
                guard !dark, let script = Dusk.shared.script(for: host, light: true) else { return }
                web.evaluateInSearch(script)
                tab.arm(hiding: self.curtain.css(on: self.curtain.host(of: tab.address)))
            }
        }
    }

    func toggleReader(_ tab: Tab? = nil) {
        guard let tab = tab ?? active else { return }
        tab.toggleReader { [weak self, weak tab] worked in
            guard !worked else { return }
            self?.say("Nothing to read on this page", of: tab)
        }
    }

    func reload(fromOrigin: Bool = false) { reloadTargets(fromOrigin: fromOrigin).forEach { $0.reload(fromOrigin: fromOrigin) } }

    /// What Reload Page reloads. A peek has the page in front; the tab
    /// underneath stays where it was. With tabs picked in the column (⌘- or
    /// ⇧-click), each of them once, in place: nothing comes forward and the
    /// pick stays, and the tab you're on only if it is one of them (#1313).
    /// A picked tab asleep stays asleep: it loads when it's shown, as it
    /// would have, rather than every one waking at once. From Origin keeps
    /// to the page in front.
    func reloadTargets(fromOrigin: Bool = false) -> [Tab] {
        if peekInFront, let peekTab { return [peekTab] }
        guard let active else { return [] }
        let picked = pickedTabs
        guard !fromOrigin, !picked.isEmpty, picked.map(\.id) != [active.id] else { return [active] }
        return picked.filter { !$0.asleep }
    }
    func back() { active?.back() }
    func forward() { active?.forward() }

    /// Back or Forward clicked: with ⌘ that page opens in a new tab and this
    /// one stays where it is, as in Safari and Chrome (#722). Behind, or in
    /// front with ⇧⌘, as a ⌘-clicked link.
    func stepClicked(back: Bool, from tab: Tab, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            openStep(back: back, from: tab, foreground: modifiers.contains(.shift))
        } else if back {
            self.back()
        } else {
            forward()
        }
    }

    /// One step back or forward from `tab`, in a new tab.
    @discardableResult
    func openStep(back: Bool, from tab: Tab, foreground: Bool) -> Tab? {
        guard let url = tab.stepURL(back: back) else { return nil }
        return openFromHistory(url, from: tab, foreground: foreground)
    }

    /// A page from a tab's history, in a new tab beside it, as a ⌘-clicked
    /// link's.
    @discardableResult
    func openFromHistory(_ url: URL, from tab: Tab, foreground: Bool) -> Tab {
        let opened = open(url, foreground: foreground, from: tab, mayWait: !foreground, link: true)
        if !foreground { sayOpenedBehind(opened) }
        return opened
    }
}

// MARK: - WebKit

extension Browser: WKNavigationDelegate, WKUIDelegate {
    /// Every navigation is decided in `decide` below; this form of the
    /// question also hands over the page's preferences, the only place a
    /// site allowed to play sound by itself can say so (see Autoplay). Only
    /// a page that is allowed to load, in the tab's own frame, is touched.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        decide(webView, action) { [weak self] policy in
            // Whether a swipe back would stop it (PageView.pendingPage).
            if policy == .allow, action.targetFrame?.isMainFrame == true {
                (webView as? PageView)?.startsNewPage = action.navigationType != .backForward && action.navigationType != .reload
            }
            // To a muted site: silent before its page can begin (MutedSites).
            if policy == .allow, action.targetFrame?.isMainFrame == true {
                self?.popupTab(for: webView)?.heading(to: action.request.url)
            }
            // Revoke before WebKit can run the old document's unload handlers.
            // A nil target is a new window, not this tab leaving its document,
            // and a jump to a #fragment of the same page keeps it: the click
            // is still the page's (see PopupGesture.leavesDocument).
            if policy == .allow, action.targetFrame?.isMainFrame == true,
               PopupGesture.leavesDocument(to: action.request.url, from: webView.url,
                                           reload: action.navigationType == .reload, method: action.request.httpMethod) {
                self?.popupTab(for: webView)?.popupGesture.clear()
            }
            // Going somewhere: a Go Back on a bad certificate was for the
            // load before this one (TrustAnswers).
            if action.targetFrame?.isMainFrame == true, let tab = self?.ownTab(for: webView) {
                TrustAnswers.shared.forget(tab: tab.id)
            }
            // Where the tab's own frame is going, and how: a site that
            // can't be found is tried again only for a plain GET (DNSRetry).
            if policy == .allow, action.targetFrame?.isMainFrame == true, let url = action.request.url,
               let tab = self?.tab(for: webView) ?? self?.littleTab(for: webView) {
                tab.dnsRetry.going(to: url, method: action.request.httpMethod,
                                   form: [.formSubmitted, .formResubmitted].contains(action.navigationType))
                tab.devWait.going(to: url, method: action.request.httpMethod,
                                  form: [.formSubmitted, .formResubmitted].contains(action.navigationType))
                if let guess = tab.httpsGuess,
                   !HTTPSGuess.still(guess, going: url, typed: action.navigationType == .other,
                                     method: action.request.httpMethod) {
                    tab.httpsGuess = nil
                }
                if DNSRetry.failsForTest(url) {
                    decisionHandler(.cancel, preferences)
                    self?.failForTest(webView, url)
                    return
                }
            }
            if policy == .allow, action.targetFrame?.isMainFrame ?? true, let url = action.request.url {
                let shy = self?.tab(for: webView)?.shy == true || !webView.configuration.websiteDataStore.isPersistent
                Autoplay.apply(to: preferences, for: url, shy: shy,
                               made: webView.configuration.mediaTypesRequiringUserActionForPlayback)
                PrivacySignal.apply(to: preferences, shy: shy)
                HTTPSFirst.apply(to: preferences, for: url)
                AgentHardening.apply(to: preferences, for: action, in: self?.tab(for: webView), of: self)
            }
            // A dev server's tab of yours recorded from before the request
            // leaves, the first time held until its inspector answers; any
            // other site's not at all (DevTabRecorder).
            if policy == .allow, action.targetFrame?.isMainFrame == true, let tab = self?.tab(for: webView) {
                DevTabRecorder.shared.going(tab, webView, to: action.request.url) {
                    decisionHandler(Browser.staying(policy, to: action.request.url), preferences)
                }
                return
            }
            decisionHandler(Browser.staying(policy, to: action.request.url), preferences)
        }
    }

    /// WebKit's answer for a web page allowed here: loaded without first
    /// being tried as an app link. A Safari "Add to Dock" web app claims its
    /// site's addresses, and told only `.allow`, WebKit handed a link or a
    /// redirect to that site over to the web app, which opened in place of
    /// the page (#1140). Arc never did. Allow + 2 is WebKit's
    /// `_WKNavigationActionPolicyAllowWithoutTryingAppLink`, with no public
    /// name. Links to another app's own scheme never get here: they are
    /// cancelled and handed over in `decide` as before.
    static let allowHere = WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow

    /// The answer WebKit is given for a navigation decided here: a web
    /// address allowed stays in Search; anything else as it was.
    static func staying(_ policy: WKNavigationActionPolicy, to url: URL?) -> WKNavigationActionPolicy {
        guard policy == .allow, let scheme = url?.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return policy }
        return allowHere
    }

    /// Links the window has no business showing — mail, calls, an app's own
    /// scheme — are handed to whoever does own them.
    private func decide(
        _ webView: WKWebView,
        _ action: WKNavigationAction,
        asked: Bool = false,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        // A coding agent's tab stays on the web: no file to download unless
        // you gave it a folder (AgentFiles), none of Search's own pages, no
        // file:// and no link handed to another app, whoever asked — the
        // agent, the page, or a link it clicked.
        if let tab = tab(for: webView), tab.agent, tab.asYou, let frame = action.targetFrame, !frame.isMainFrame,
           let url = action.request.url, Browser.extensionScheme(url.scheme ?? "") {
            AgentWatch.shared.framed(frame, url, in: tab)
        }
        if let tab = tab(for: webView), tab.agent,
           (action.shouldPerformDownload && !AgentControl.shared.savesDownloads(in: tab))
            || !(action.request.url.map {
                AgentRules.mayLoad($0, subframe: action.targetFrame?.isMainFrame == false,
                                   yours: tab.asYou && AgentWatch.shared.takesFrames(tab.id))
            } ?? true) {
            AgentControl.log.notice("a page in an agent's tab was kept from going somewhere")
            decisionHandler(.cancel)
            return
        }
        // "Download Image" from the page's own context menu and a link with
        // the `download` attribute arrive as an ordinary-looking action with
        // this one flag set. ("Download Linked File" doesn't come this way:
        // see contextMenuDidCreateDownload below.) Answered
        // with `.allow`, as anything else here was, WebKit tries to load it
        // as if it were the next page — nowhere for that to go, so nothing
        // happens and nothing says why. `.download` is what turns it into
        // the `WKDownload` that `didBecome download:` below already knows
        // what to do with.
        guard !action.shouldPerformDownload else {
            decisionHandler(.download)
            return
        }
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow)
            return
        }

        // A framed player sending the page away for a press on it.
        if stopsPlayer(webView, action, to: url) {
            decisionHandler(.cancel)
            return
        }

        // A form leaving an agent's page, on a site you chose to be asked
        // about: nothing of it is sent until you say so (AgentAsk). Decided
        // afresh then, as the page may have changed meanwhile.
        if !asked, let tab = tab(for: webView), tab.agent,
           AgentControl.shared.holds(action, in: tab, { [weak self, weak webView] goes in
               guard goes, let self, let webView else { return decisionHandler(.cancel) }
               self.decide(webView, action, asked: true, decisionHandler: decisionHandler)
           }) { return }

        // A sign-in sent by the page's own script, which the page's side of
        // Forms.swift never hears about: no submit event, no button. The
        // policy question still comes, while the boxes are still filled.
        if action.navigationType == .formSubmitted, action.sourceFrame.isMainFrame,
           action.targetFrame?.isMainFrame == true {
            tab(for: webView)?.formSent()
        }

        // An extension's OAuth sign-in coming back: the address is the
        // answer, handed to the extension, and never loaded.
        if ExtensionAuth.intercept(url, browser: self, from: webView)
            || ExtensionAuth.handOver(url, mainFrame: action.targetFrame?.isMainFrame == true, browser: self, from: webView) {
            decisionHandler(.cancel)
            return
        }

        // 0.0.0.0, as a dev server prints it: this Mac, as localhost (see
        // Address.reachable). Only the page itself; a frame goes nowhere.
        if action.targetFrame?.isMainFrame == true, let local = Address.reachable(url) {
            decisionHandler(.cancel)
            webView.load(URLRequest(url: local))
            return
        }

        // An extension's rule sending a site to one of its pages (Norma's
        // block page): that page needs another view too.
        if #available(macOS 15.4, *), routeRuleRedirect(action, from: webView) {
            decisionHandler(.cancel)
            return
        }

        // A website returning to a public extension page needs another view.
        if #available(macOS 15.4, *), routeExtensionReturn(action, from: webView) {
            decisionHandler(.cancel)
            return
        }

        // An extension's page sending its own tab to a website (see
        // replace(_:going:)).
        if #available(macOS 15.4, *), ["http", "https"].contains(scheme),
           action.targetFrame?.isMainFrame ?? true,
           webView.url?.scheme == Extensions.scheme,
           let tab = tab(for: webView) {
            decisionHandler(.cancel)
            DispatchQueue.main.async { [weak self] in self?.replace(tab, going: url) }
            return
        }

        // ⌘-click opens beside this tab and leaves you where you are; ⌘⇧-click
        // takes you with it.
        //
        // The middle button is not judged here. WebKit hands the browser a
        // navigation action for a ⌘-click and none at all for a middle one,
        // and where it does report a button it answers with a mask — 1 left,
        // 2 right, 4 middle — so a check for 2 here would have meant the right
        // button, not the middle (see MiddleRelay, which is where the middle
        // button is answered).
        //
        // Should a WebKit ever hand one over for the middle button after all,
        // it is cancelled: MiddleRelay has already opened the link in a tab of
        // its own, and letting this one through would take the page there too.
        if action.navigationType == .linkActivated, action.buttonNumber == 4 {
            decisionHandler(.cancel)
            return
        }
        // The chosen modified click: a peek at the link, over this
        // page (see Peek.swift). Only from a tab in the row — within a peek,
        // a link just goes.
        if action.navigationType == .linkActivated,
           ["http", "https"].contains(scheme),
           action.modifierFlags.intersection([.shift, .command, .option, .control]) == prefs.peekClick.flags,
           let from = peekOpener(for: webView) {
            decisionHandler(.cancel)
            DispatchQueue.main.async { [weak self] in self?.peek(url, from: from) }
            FirstWeek.shared.used(.peek)
            return
        }
        // ⌥ alone on a link, with Settings › Keyboard & Mouse saying so: the
        // link beside this page, as its menu's Open Link in Split View puts
        // it. Off, it goes on as a plain click, as before (Safari downloads
        // it). ⌥ with ⇧ or ⌘ is a peek's or a ⌘-click's, never this. Only
        // from a tab in the row, as a peek is.
        if prefs.optionClickSplits, prefs.splitView, action.navigationType == .linkActivated,
           ["http", "https"].contains(scheme),
           action.modifierFlags.intersection([.shift, .command, .option, .control]) == .option,
           let from = tab(for: webView), !peekInFront {
            decisionHandler(.cancel)
            DispatchQueue.main.async { [weak self] in self?.openLinkBeside(url, from: from) }
            return
        }
        // A plain click in a pin, with Settings › Spaces & Pins › Links from
        // pinned tabs open in a new tab on: the page in a tab of its own
        // among the loose ones, and the pin stays where it is (idea 1039).
        // Before the peek: asked for, it takes links elsewhere too.
        if prefs.pinLinksOpenTabs, action.navigationType == .linkActivated,
           action.targetFrame?.isMainFrame == true,
           action.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
           let from = tab(for: webView), from.pin != nil,
           Browser.leavesPin(url, from: webView.url) {
            decisionHandler(.cancel)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.sendToSpace(url, from: from) else { return }
                self.open(url, foreground: true, from: from, mayWait: true, link: true)
            }
            return
        }
        // A plain click in a pin, on a link to another site: a peek too, when
        // Settings says so (see peeksFromPin). Links into the page's frames
        // are the page's own business. A link the site sends out by way of
        // itself, as Google's results go by google.com/goto, is asked about
        // again at the redirect, still as a click — by then webView.url is
        // already where it is going, so the page it was on is the one in the
        // history.
        if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame == true,
           action.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
           let from = tab(for: webView), peeksFromPin(url, in: from, on: webView.backForwardList.currentItem?.url) {
            decisionHandler(.cancel)
            DispatchQueue.main.async { [weak self] in self?.peek(url, from: from) }
            return
        }
        if action.navigationType == .other, action.targetFrame?.isMainFrame == true,
           let from = tab(for: webView), followsPeek(url, in: from) {
            decisionHandler(.cancel)
            return
        }
        // From popupTab, not tab(for:): a peek or a small window is not in
        // the row, and a link from a private one must open private too.
        if action.navigationType == .linkActivated,
           ["http", "https"].contains(scheme),
           action.modifierFlags.contains(.command) {
            openClicked(url, foreground: action.modifierFlags.contains(.shift), from: popupTab(for: webView), view: webView)
            decisionHandler(.cancel)
            return
        }

        // The next document gets this site's stylesheet of hidden things,
        // decided here because here is the last moment before it loads.
        // A peek's or a small window's page as well, which is in no row:
        // tab(for:) left it without them, and without the blocker's say
        // for the site, until something else re-armed it (idea 1142).
        if action.targetFrame?.isMainFrame ?? true, let tab = popupTab(for: webView) {
            let host = curtain.host(of: url)
            tab.drawsData = nil
            tab.arm(hiding: curtain.css(on: host), to: url)
            // And the blocker, on or off for where it is going.
            Shield.shared.tune(tab.contentController ?? webView.configuration.userContentController, for: host)
            // The frames that were told about the last page's darkening go
            // with it.
            tab.duskFrames.removeAll()
            // And the frames that played, and the count to the media keys.
            tab.leaving()
        }

        // chrome-extension: an extension's own pages — options, a side
        // panel, a tab it opened. WebKit serves them; nothing else here does.
        if Web.shows(scheme: scheme) {
            decisionHandler(.allow)
        } else if #available(macOS 15.4, *), scheme == ExtensionSandbox.scheme, action.targetFrame?.isMainFrame == false {
            // An extension page's frame on one of its sandbox pages: served
            // by ExtensionSandbox, which only extension pages' views carry.
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
            handOff(url, scheme: scheme, action: action, from: webView)
        }
    }

    /// Unlike tabs.update(), a website's navigation must be checked against
    /// web_accessible_resources before using an extension view.
    @available(macOS 15.4, *)
    private func routeExtensionReturn(_ action: WKNavigationAction, from webView: WKWebView) -> Bool {
        guard let tab = tab(for: webView) else { return false }
        let source = tab.extensionReturn.source(for: action)
        guard let requested = action.request.url else { return false }
        let target = Extensions.current(requested)
        guard target.scheme == Extensions.scheme, let source else { return false }
        return handOverExtensionReturn(target, source: source, from: webView, tab: tab)
    }

    /// WebKit marks the navigation it starts for a content rule's redirect
    /// (`_isContentExtensionRedirect`); a page can't. What a page could reach
    /// is still all it gets: the file must be one the extension exposes to
    /// the site the tab was going to, as Chrome requires of a redirect to an
    /// extension's file.
    @available(macOS 15.4, *)
    private func routeRuleRedirect(_ action: WKNavigationAction, from webView: WKWebView) -> Bool {
        guard action.targetFrame?.isMainFrame == true,
              action.responds(to: NSSelectorFromString("_isContentExtensionRedirect")),
              (action.value(forKey: "_isContentExtensionRedirect") as? Bool) == true,
              let tab = tab(for: webView), let requested = action.request.url
        else { return false }
        let source = tab.extensionReturn.ruleSource(for: action)
        let target = Extensions.current(ExtensionRedirectPolicy.ruleTarget(requested))
        guard target.scheme == Extensions.scheme, let source else { return false }
        return handOverExtensionReturn(target, source: source, from: webView, tab: tab, fromRule: true)
    }

    @available(macOS 15.4, *)
    private func handOverExtensionReturn(_ target: URL, source: URL, from webView: WKWebView, tab: Tab, fromRule: Bool = false) -> Bool {
        guard !tab.shy,
              let context = Extensions.of(profileID).controller.extensionContext(for: target),
              context.isLoaded, context.webViewConfiguration != nil,
              ExtensionRedirectPolicy.allows(target: target, sourceOrigin: source, manifest: context.webExtension.manifest, fromRule: fromRule)
        else { return false }
        let revision = tab.extensionReturn.revision
        DispatchQueue.main.async { [weak self, weak tab, weak webView] in
            guard let self, let tab, let webView,
                  self.tab(for: webView)?.id == tab.id,
                  tab.extensionReturn.revision == revision else { return }
            self.replace(tab, going: target)
        }
        return true
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let page = webView as? PageView { page.pendingPage = page.startsNewPage ? navigation : nil }
        (webView as? PageView)?.arrive { $0.started() }
        popupTab(for: webView)?.loadBegan()
        cancelDisplay(for: webView)
        // What the page behind asked and is still waiting to ask goes with
        // the page: shown later, it would pass for the next page's question.
        if let tab = anyTab(for: webView) ?? peekPage(of: webView),
           let held = heldDialogs.removeValue(forKey: tab.id) {
            held.forEach { $0.dismiss() }
        }
        guard let navigation else { return }
        if let tab = anyTab(for: webView), tab.typedVisit?.began(navigation, to: webView.url) == false { tab.typedVisit = nil }
        tab(for: webView)?.extensionReturn.started(navigation, at: webView.url)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        SessionCookies.activity(in: webView.configuration.websiteDataStore)
        guard let navigation, let tab = tab(for: webView) else { return }
        let redirect = tab.extensionReturn.redirected(navigation, to: webView.url)
        guard let redirect, #available(macOS 15.4, *),
              handOverExtensionReturn(Extensions.current(redirect.target), source: redirect.source, from: webView, tab: tab)
        else { return }
        webView.stopLoading()
    }

    /// An address for another app — mail, a call, a meeting. The page itself
    /// may ask, or a frame of the page's own site — Zoom's, Teams' and
    /// Slack's "open the app" pages load it into a frame of their own from a
    /// script — or a click inside any frame. A frame from another site that
    /// asks on its own (an advertisement, say) is ignored. And the other app
    /// opens only once you have said so, as in Safari — except a mail or
    /// phone link you just clicked on, which is exactly what it says.
    private func handOff(_ url: URL, scheme: String, action: WKNavigationAction, from webView: WKWebView) {
        let clicked = action.navigationType == .linkActivated
        let source: WKFrameInfo? = action.sourceFrame
        let top = webView.url?.host()?.lowercased() ?? ""
        let asker = source?.securityOrigin.host.lowercased() ?? ""
        let ownSite = source?.isMainFrame == true
            || (!top.isEmpty && !asker.isEmpty && Vault.registrable(asker) == Vault.registrable(top))
        // No target frame is a new window asked for: the frame asking is
        // judged, as for any other frame. A frame of another site that was
        // just clicked in is asking for you: SharePoint's Excel and Word, in
        // a frame of officeapps.live.com, hand "Open in Desktop App" over
        // from a script a moment after the click, and it was dropped without
        // a word (idea 1215). Safari asks; so does Search now.
        let clickedIn = source.map { frame in
            popupTab(for: webView)?.popupGesture.takeHandOff(origin: PopupGesture.origin(frame)) ?? false
        } ?? false
        guard action.targetFrame?.isMainFrame ?? false || clicked || ownSite || clickedIn else {
            if Store.testing { Browser.handedOff.append("\(scheme): ignored") }
            return
        }
        let page = popupTab(for: webView)
        if let page, LeftoverTabs.leaves(scheme: scheme) {
            // Closed by itself once and brought back: not for this again.
            guard !LeftoverTabs.holds(page) else {
                if Store.testing { Browser.handedOff.append("\(scheme): held") }
                // All its address was: said, or it stays white.
                if webView.backForwardList.currentItem == nil { page.failure = "This link opens another app." }
                return
            }
            page.errand.asked += 1
        }
        // An email link, with a webmail chosen (Settings › General): its
        // compose page beside the page, clicked, or once you've said so when
        // the page's script asked (see Webmail.swift).
        if scheme == "mailto", let compose = Mail.compose(for: url) {
            let source = tab(for: webView)
            if clicked {
                openCompose(compose, beside: source)
                LittleWindow.handedOff(webView)
            } else if Store.testing {
                Browser.handedOff.append("\(scheme): asked")
            } else {
                let name = Mail.webmail.title
                ask(from: webView, show: {
                    let question = Question("Write an email in \u{201C}\(name)\u{201D}?",
                                            detail: "\(webView.url?.host() ?? "This page") wants to start an email.", confirm: "Write")
                    Dialogs.show(question, over: webView) { [weak self, weak source] ok in
                        defer { LittleWindow.handedOff(webView) }
                        guard ok else { return }
                        self?.openCompose(compose, beside: source)
                    }
                }, drop: {})
            }
            return
        }
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            if Store.testing { Browser.handedOff.append("\(scheme): no app") }
            // All a small window's link was: said, or it stays white.
            LittleWindow.empty(webView)?.tab.failure = "No app on this Mac opens this link."
            return
        }
        // The site and the app, for Always allow (AppSites.swift): a web
        // page's registrable domain, and the app's bundle id. Either missing,
        // the question is asked as before, with no box.
        let site = BlockedPopups.site(of: webView.url)
        let appID = AppSites.id(of: app)
        let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        if appAllowed(appID, site: site, in: page) {
            if Store.testing { Browser.handedOff.append("\(scheme): allowed") }
            openApp(url, name: name, from: webView)
            LittleWindow.handedOff(webView)
            return
        }
        // A test run can't show the question (see Dialogs): it says it would.
        if Store.testing {
            Browser.handedOff.append("\(scheme): asked")
            if LeftoverTabs.saysYesInTest { openApp(url, name: name, from: webView) }
            LittleWindow.handedOff(webView)
            return
        }
        if clicked, ["mailto", "tel"].contains(scheme) {
            // Never back to Search, made the Mac's email app with no webmail
            // chosen: the next app that takes email links.
            if scheme == "mailto" { Mail.handToSystem(url) } else { NSWorkspace.shared.open(url) }
            LittleWindow.handedOff(webView)
            return
        }
        // Over its own tab only, as a page's own questions are (see ask).
        // The box, only where there is a pair to keep. Unticked each time:
        // a yes for this link is not a yes for every one after.
        let offered = site.flatMap { site in appID.map { (site: site, app: $0) } }
        ask(from: webView, show: {
            let question = Question("Open \u{201C}\(name)\u{201D}?",
                                    detail: "\(webView.url?.host() ?? "This page") wants to open \(name).", confirm: "Open",
                                    check: offered.map { AppSites.offer(site: $0.site, app: name, shy: page?.shy ?? false) })
            Dialogs.show(question, over: webView) { [weak self] ok in
                defer { LittleWindow.handedOff(webView) }
                guard ok else { return }
                if let offered, question.checked {
                    self?.allowApp(offered.app, site: offered.site, in: page)
                }
                self?.openApp(url, name: name, from: webView)
            }
        }, drop: {})
    }

    /// A link that asks for a new window gets a new tab. The configuration
    /// WebKit hands over has to be the one the new view is built with, or the
    /// opener and the opened can't talk to each other.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let opener = popupTab(for: webView) else { return nil }
        // Google Meet's own little window, which its page asked for just
        // now, on a click or Search's tab switch: a floating panel, not a
        // tab (see MeetPiP.swift).
        if let pip = MeetPiP.take(for: opener, from: webView, action: action, features: windowFeatures,
                                  configuration: configuration, browser: self) {
            return pip
        }
        let clicked = opener.popupGesture.take(origin: PopupGesture.origin(action.sourceFrame), mainFrame: action.sourceFrame.isMainFrame)
        if !clicked {
            // A second window for a click that already had its one: the
            // duplicate one click must not make, said nowhere.
            if opener.popupGesture.spent() { return nil }
            // No click just before: refused, and the tab says so (see
            // BlockedPopups.swift), unless you allowed pop-ups from this site
            // and it is the site's own page or frame asking.
            guard popupsAllowed(opener, from: action.sourceFrame, top: opener.committed ?? webView.url) else {
                opener.noteBlocked(action.request.url)
                return nil
            }
        }
        let from = opener.id
        // The link menu's Open Link in New Tab, asked for in the last second.
        // Read once: reading it takes it.
        let fromMenu = (webView as? PageView)?.takeBehind() == true
        // A window the page opens for a press of the middle button, as Google
        // Drive's folders do, goes behind too, as a middle-clicked link's tab
        // does and as Chrome puts it; ⇧ as well brings it forward (#1243).
        // So does one for a press with ⌘ held — a palette's ⌘↵, a row's
        // ⌘-click — as a ⌘-clicked link's does and as in Safari (#392).
        // WebKit hands these over with no modifier flags; the press said.
        let behind = fromMenu
            || (clicked && opener.popupGesture.behind && !action.modifierFlags.contains(.shift))
        // Its Open Link in Split View, the same way.
        let beside = (webView as? PageView)?.takeBeside() == true
        // Its Open Link in Private Tab: not this configuration, which holds
        // the opener's store, but a private tab of its own, as the bookmarks
        // bar's Open in Private Tab makes one. No opener: nothing of this
        // page's reaches it.
        if (webView as? PageView)?.takePrivate() == true {
            if let url = action.request.url {
                DispatchQueue.main.async { Browsers.newPrivateWindow(opening: url) }
            }
            return nil
        }
        let popup = windowFeatures.width != nil || windowFeatures.height != nil
            || windowFeatures.toolbarsVisibility?.boolValue == false
        // A tab for another site, for a press that wasn't on a link to it:
        // a pop-under, refused where the blocker is at work, and the tab
        // says so as for any refused pop-up (see PopUnders.swift). Not the
        // link menu's own items, which are yours.
        let page = opener.committed ?? webView.url
        var trip: PlayerTrip?
        if clicked, !fromMenu, !beside, stopsPopUnders(on: page) {
            let frame = BlockedPopups.site(scheme: action.sourceFrame.securityOrigin.protocol,
                                           host: action.sourceFrame.securityOrigin.host)
            let press = opener.popupGesture.press
            if PopUnders.refuses(action.request.url, page: page, frame: frame, press: press, sized: popup) {
                refusePopUnder(action.request.url, from: opener)
                return nil
            }
            if case .watch(var on) = PopUnders.player(action.request.url, page: page, frame: frame, press: press, sized: popup) {
                on.opener = opener
                trip = on
            }
        }
        // A link clicked open in a new tab, to a site Settings sends to
        // another space: there instead, without its opener, which is in
        // another space's store anyway (see SpaceRoutes.swift). A window
        // the page opens from a script, or sizes, keeps its opener here.
        if clicked, !beside, !popup, action.navigationType == .linkActivated,
           (action.request.httpMethod ?? "GET").uppercased() == "GET",
           let url = action.request.url, sendToSpace(url, from: opener) {
            return nil
        }
        // The link menu's Open Link in New Tab or Split View on a small
        // window's page: a tab in the space chosen for that window, as a
        // ⌘-click's (see openClicked). Its other new windows are small
        // windows, below.
        if behind || beside, let url = action.request.url, sendToChosenSpace(url, from: opener) {
            return nil
        }
        // WebKit's copy of the opener's configuration still holds the
        // opener's user content controller — its scripts and its message
        // handlers. Shared, the new tab claimed the opener's handlers as its
        // own, and closing or sleeping it took them off the opener's page:
        // right-click on a picture on X, after following a link out of it,
        // did nothing at all. Each tab gets a controller of its own.
        configuration.userContentController = WKUserContentController()
        // The opener's copy is what its view was made with, maybe before
        // Settings › Videos wait for a click last moved.
        configuration.mediaTypesRequiringUserActionForPlayback = Web.playback
        // A coding agent's page opening another: a tab of the agent's own,
        // at the end of the row and behind, never one of yours or a window
        // in front of what you are looking at.
        if opener.agent {
            let tab = Tab(bench: true, configuration: configuration)
            tab.agent = true
            // In its opener's store: signed in as you if that is.
            tab.asYou = opener.asYou
            tab.opener = from
            if clicked { opener.popupGesture.opened(tab.id) }
            prepare(tab)
            // A headless page's: headless too, with its store (WebKit's
            // copy of the opener's configuration) and out of the row.
            let headless = agentPages.contains { $0 === opener }
            if headless { agentPages.append(tab) } else { tabs.append(tab) }
            if let url = action.request.url { tab.setAddressOptimistically(url) }
            AgentControl.shared.adopted(tab, from: opener)
            if headless { PageRoom.headless.house(tab) }
            return tab.web
        }
        // A new window a pin's page asked for on a click — a target="_blank"
        // link, or window.open from the click, as Gmail's links and many
        // sites' do, often by way of a redirect on their own site — opens in
        // the peek rather than the row (see peekWindow). Only on a click:
        // a window the page opens by itself, even from a site allowed
        // pop-ups, takes the tab path as before. A window sized by the page,
        // "Sign in with…", is left alone, as is a modified click, and so is
        // anything that isn't a web page (about:blank, data:, blob:).
        if clicked, !behind, !beside, !popup, prefs.pinsPeek, !peekInFront, opener.pin != nil,
           [.linkActivated, .other].contains(action.navigationType),
           action.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
           !opener.popupGesture.held, // a ⌘ or ⇧ press, whose flags WebKit drops (#392)
           let url = action.request.url, Browser.peekable(url) {
            let page = peekWindow(configuration, from: opener, going: url)
            page.playerTrip = trip
            opener.popupGesture.opened(page.id)
            return page.web
        }
        // A plain click on a target="_blank" link in a small window's page:
        // on in the same small window, as its own links go, not another
        // small window a step down from it — a few clicks made a stack of
        // them (#1971). Back returns to the page it came from. A window the
        // page opens from a script, or sizes, or a modified click, still
        // gets one of its own below: it may need its opener, as a sign-in does.
        if clicked, !behind, !beside, !popup, action.navigationType == .linkActivated,
           action.modifierFlags.intersection([.shift, .command, .option, .control]).isEmpty,
           !opener.popupGesture.held,
           (action.request.httpMethod ?? "GET").uppercased() == "GET",
           let url = action.request.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           LittleWindow.holding(opener.id) != nil {
            // The page's own request, not its address alone: without the
            // page it came from (Referer), a site's way out or a file kept
            // for its own pages answered with an error.
            let request = action.request
            DispatchQueue.main.async { [weak webView] in webView?.load(request) }
            return nil
        }
        let tab = Tab(shy: opener.shy, configuration: configuration)
        tab.popup = popup
        tab.opener = from
        tab.openerSite = MutedSites.site(of: page)
        tab.playerTrip = trip
        if clicked { opener.popupGesture.opened(tab.id) }
        // A small window's page opening another (X's links out, by way of
        // t.co): a small window of its own, a step down from this one, not a
        // tab in the browser's window, which came forward over it (#1041).
        // A window the page sizes still opens as Settings says below.
        if !behind, !beside, !(prefs.popupWindows && (windowFeatures.width != nil || windowFeatures.height != nil)),
           let little = LittleWindow.holding(opener.id) {
            prepare(tab)
            if let url = action.request.url { tab.setAddressOptimistically(url) }
            // With the opener's sign-ins, so kept in the opener's space, and
            // over the app the opener is over.
            LittleWindow.show(tab, for: self, space: little.chosenSpace, over: little.over)
            return tab.web
        }
        if prefs.popupWindows, windowFeatures.width != nil || windowFeatures.height != nil {
            let sourceSpace = parked.first { $0.value.tabs.contains { $0 === opener } }?.key ?? spaceID
            let popup = Browser(record: WindowRecord(space: sourceSpace), websitePopup: true)
            popup.prepare(tab)
            popup.tabs = [tab]
            popup.activeID = tab.id
            if let url = action.request.url { tab.setAddressOptimistically(url) }
            let screen = (webView.window?.screen ?? NSScreen.main)?.visibleFrame
            let frame = screen.map { Browsers.popupFrame(width: windowFeatures.width?.doubleValue,
                                                        height: windowFeatures.height?.doubleValue, on: $0) }
            // Asked for in a small window over another app ("Sign in with…"):
            // a window of the browser's, so Lun comes forward with it.
            let little = LittleWindow.holding(opener.id).flatMap { $0.needsFront ? $0 : nil }
            Browsers.open(popup, frame: frame)
            little?.takeFront(for: popup.window)
            return tab.web
        }
        // The link menu's Open Link in New Tab: behind this tab, where a
        // ⌘-click's goes (see open(_:foreground:)).
        let destination = tabDestination
        destination.prepare(tab)
        if behind || beside {
            if prefs.usesTabGroups, !tab.shy, !tab.bench { tab.groupID = opener.groupID }
            destination.tabs.insert(tab, at: destination.placeForLink(from: opener))
            destination.noteLink(tab, from: opener)
            // Open Link in Split View: beside the page it came from, the two
            // as a pair, with the keys, as a peek kept beside is. Paired while
            // it is still blank, so the pair wakes nothing WebKit is about to
            // load into it. A pair that can't be made, or a link out of a
            // site's own pop-up window, whose tab opens in another window,
            // leaves it behind.
            if beside, destination === self { pair(tab, with: opener, onLeft: false) }
            destination.sayOpenedBehind(tab)
        } else if clicked, destination === self, frontLinksBeside {
            // Settings › Tabs › Links opened in front go beside their page:
            // where a ⌘-click's goes, after the ones the page already opened,
            // in click order, its group and its pair kept. A window the page
            // opens with no click goes to the end, as before.
            if let run = linkRun { runBeforeScript = (tab.id, run) }
            if prefs.usesTabGroups, !tab.shy, !tab.bench { tab.groupID = opener.groupID }
            tabs.insert(tab, at: placeForLink(from: opener))
            noteLink(tab, from: opener)
            activeID = tab.id
            editing = false
        } else {
            // From a grouped tab it joins the group, as a link opened behind
            // does: Settings says a link from a group stays in it, and it
            // landed outside, at the end of the row. Still where a page
            // opened in front goes, only inside the group — arrangeGroupedTabs
            // keeps the row in group order, so the end of the row is the end
            // of the group.
            if prefs.usesTabGroups, !tab.shy, !tab.bench, destination === self, let group = group(of: opener) {
                tab.groupID = group
                if let index = tabGroups.firstIndex(where: { $0.id == group }), tabGroups[index].collapsed {
                    tabGroups[index].collapsed = false
                }
            }
            destination.tabs.insert(tab, at: destination.placeForFront())
            if clicked, let run = destination.linkRun { destination.runBeforeScript = (tab.id, run) }
            destination.activeID = tab.id
            destination.editing = false
        }
        // Returning the view is what makes it the target. WebKit loads the
        // request into it itself when the action carries one.
        if let url = action.request.url { tab.setAddressOptimistically(url) }
        return tab.web
    }

    /// Whether pop-unders are refused on this page: where the blocker works.
    private func stopsPopUnders(on page: URL?) -> Bool {
        Shield.shared.enabled && !Shield.shared.isPaused(on: curtain.host(of: page))
    }

    /// The tab says what it was refused, and so does the window's foot: this
    /// one follows your own press, once for it, and the row's sign may not be
    /// on screen at all (PopUnders.swift). A small window has the sign beside
    /// its address, where you are looking.
    private func refusePopUnder(_ url: URL?, from tab: Tab) {
        tab.noteBlocked(url)
        if LittleWindow.holding(tab.id) == nil, let refused = tab.blockedPopups.last(where: { $0.url == url }) {
            announce("Pop-up blocked", popup: (tab.id, refused))
        }
    }

    /// Whether a page is kept from going to `url` because a press on a framed
    /// player sends it there: the frame sending the page around it away, or a
    /// page let through for the press going on to a third site.
    private func stopsPlayer(_ webView: WKWebView, _ action: WKNavigationAction, to url: URL) -> Bool {
        guard action.targetFrame?.isMainFrame == true, action.navigationType != .backForward, action.navigationType != .reload,
              let tab = popupTab(for: webView) else { return false }
        if let trip = tab.playerTrip {
            // A press or a key of yours on the page since: it goes where you say.
            if tab.popupGesture.recent() || ProcessInfo.processInfo.systemUptime > trip.until {
                tab.playerTrip = nil
            } else if trip.refuses(url) {
                tab.playerTrip = nil
                // Said in the opener's window: this one may be a sized one, closing.
                let from = trip.opener ?? tab
                (Browsers.all.first { $0.tabs.contains { $0 === from } } ?? self).refusePopUnder(url, from: from)
                // Its tab was only for this: gone, and back to the player.
                if trip.opener != nil {
                    DispatchQueue.main.async { [weak self, weak webView] in
                        guard let self, let webView else { return }
                        if self.peekTab === tab { self.closePeek() } else { self.webViewDidClose(webView) }
                    }
                }
                return true
            } else if trip.once, BlockedPopups.site(of: url) != nil {
                tab.playerTrip = nil
            }
        }
        let page = tab.committed ?? webView.url
        let source: WKFrameInfo? = action.sourceFrame
        guard tab.popupGesture.press?.player != nil, let source, !source.isMainFrame, stopsPopUnders(on: page),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return false }
        // A form posted from something on the player: maybe a payment, and
        // Open would load the address without what it held.
        if action.navigationType == .formSubmitted, action.request.httpMethod?.uppercased() == "POST",
           tab.popupGesture.press?.player == .shown { return false }
        let origin = source.securityOrigin
        switch PopUnders.player(url, page: page, frame: BlockedPopups.site(scheme: origin.protocol, host: origin.host),
                                press: tab.popupGesture.press, sized: false) {
        case .refuse:
            refusePopUnder(url, from: tab)
            return true
        case .watch(let trip): tab.playerTrip = trip
        case .open, nil: break
        }
        return false
    }

    /// A link clicked open in a tab by Search itself (⌘-click, the middle
    /// button): one click, one tab. When the page's own script already
    /// opened a window for that click, it is the tab — put where the click
    /// asked, behind unless ⇧ was held — and no second one opens. Otherwise
    /// the click is spent, and a window.open after it gets nothing.
    private func openClicked(_ url: URL, foreground: Bool, from source: Tab?, view: WKWebView?) {
        let opener = view.flatMap { popupTab(for: $0) }
        if let made = opener?.popupGesture.claim(),
           let tab = Browsers.all.lazy.flatMap(\.tabs).first(where: { $0.id == made }) {
            let run = runBeforeScript?.tab == made ? runBeforeScript?.run : nil
            runBeforeScript = nil
            if !foreground, activeID == tab.id, let source, tabs.contains(where: { $0.id == source.id }) {
                activeID = source.id
            }
            // The script's tab went where a page opened in front goes; it is
            // the ⌘-click's, so it goes where the ⌘-click's would have.
            if let source, tabs.contains(where: { $0.id == source.id }), source.id != tab.id,
               split(for: tab) == nil, let at = tabs.firstIndex(where: { $0.id == tab.id }) {
                if frontLinksBeside {
                    // It already went beside the page as a click's, and
                    // counted in the run: the run as it was before it.
                    linkRun = run?.opener == source.id ? run : nil
                } else if !foreground, run?.opener == source.id {
                    linkRun = run
                }
                tabs.remove(at: at)
                if prefs.usesTabGroups, !tab.shy, !tab.bench { tab.groupID = source.groupID }
                tabs.insert(tab, at: placeForLink(from: source))
                if !foreground || frontLinksBeside { noteLink(tab, from: source) }
            }
            if !foreground { sayOpenedBehind(tab) }
            return
        }
        // To a site Settings sends to another space: there, in front.
        if sendToSpace(url, from: source) { return }
        // From a small window's page, to the space chosen for it.
        if sendToChosenSpace(url, from: source) { return }
        let tab = open(url, foreground: foreground, from: source, mayWait: true, link: true)
        // In whichever window it went to: a link out of a site's own pop-up
        // window opens in a window of tabs.
        if !foreground { (Browsers.all.first { $0.tabs.contains { $0 === tab } } ?? self).sayOpenedBehind(tab) }
    }

    /// Anything the window can't show is something to keep instead.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if response.isForMainFrame { DevToolsPackages.heard(response.response, for: webView) }
        // An answer with nothing in it and no type, which nobody asked to
        // keep, is no file (EmptyAnswer). The tab's own page is asked for
        // again, which brings it when WebKit was the one that lost it; only
        // once, so one that keeps answering like this is stopped, and says
        // so, rather than loaded for ever.
        switch EmptyAnswer.verdict(response.response, mainFrame: response.isForMainFrame, showable: response.canShowMIMEType) {
        case .keep:
            break
        case .ignore:
            decisionHandler(.cancel)
            return
        case .askAgain:
            decisionHandler(.cancel)
            let id = ObjectIdentifier(webView)
            guard let url = response.response.url ?? webView.url else { return }
            let tab = popupTab(for: webView)
            // What a form sent is never sent again, nor asked for without it.
            if emptyAnswerRetried[id] != url, tab?.dnsRetry.askedByForm(url) != true {
                emptyAnswerRetried[id] = url
                webView.load(URLRequest(url: url))
            } else {
                tab?.failed(at: url)
                tab?.failure = EmptyAnswer.nothing
            }
            return
        }
        // A redirect (3xx) has nowhere to be shown and carries no content of
        // its own, but must be followed rather than downloaded — even if its
        // headers say `application/binary` or `application/octet-stream`, as
        // youtube.com and some servers do on their redirects.
        if let http = response.response as? HTTPURLResponse, (300...399).contains(http.statusCode) {
            decisionHandler(.allow)
            return
        }
        // A server that says "attachment" means a file to keep, even one
        // WebKit could show. Gmail's download button loads the attachment
        // into a hidden frame and counts on exactly that: a PDF shown there
        // instead was the button doing nothing at all.
        if let http = response.response as? HTTPURLResponse,
           let disposition = http.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment") {
            decisionHandler(.download)
            return
        }
        // A text file already on this Mac that WebKit has no type for — a
        // hosts file, a .yaml, a Dockerfile — is shown as text, as in Safari
        // and Chrome, rather than copied into Downloads (#525). And one it
        // does show as text is read as UTF-8: WebKit took a file's text for
        // Windows-1252, and every accent in it came out as two letters.
        // Read off the main thread, a file on a slow share included; the
        // decision waits for it, and the window doesn't.
        let plain = response.response.mimeType?.lowercased() == "text/plain"
        if !response.canShowMIMEType || plain, response.isForMainFrame,
           let url = response.response.url, url.isFileURL {
            let showable = response.canShowMIMEType
            Task.detached(priority: .userInitiated) {
                let text = LocalText.contents(of: url)
                await MainActor.run {
                    guard let text else {
                        decisionHandler(showable ? .allow : .download)
                        return
                    }
                    decisionHandler(.cancel)
                    webView.load(text, mimeType: "text/plain", characterEncodingName: "utf-8", baseURL: url)
                }
            }
            return
        }
        // A feed, XML or JSON gets the script that draws it, here where its
        // type is known and it is still to come (see DataPages.swift).
        if response.canShowMIMEType, response.isForMainFrame, let tab = popupTab(for: webView),
           let start = DataPages.start(for: response.response, shy: tab.shy, agent: tab.agent) {
            tab.drawsData = start
            tab.arm(hiding: curtain.css(on: curtain.host(of: response.response.url)), to: response.response.url)
        }
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(
        _ webView: WKWebView,
        navigationAction: WKNavigationAction,
        didBecome download: WKDownload
    ) {
        if let tab = tab(for: webView), tab.agent {
            if !AgentControl.shared.keep(download, in: tab) { refuseAgentDownload(download) }
            return
        }
        keep(download, from: webView, byHand: true)
        if !LittleWindow.becameFile(webView, download) { dropEmpty(webView) }
    }

    func webView(
        _ webView: WKWebView,
        navigationResponse: WKNavigationResponse,
        didBecome download: WKDownload
    ) {
        if let tab = tab(for: webView), tab.agent {
            if !AgentControl.shared.keep(download, in: tab) { refuseAgentDownload(download) }
            return
        }
        keep(download, from: webView, byHand: true)
        if !LittleWindow.becameFile(webView, download) { dropEmpty(webView) }
    }

    /// A coding agent with no folder of its own (AgentFiles) downloads
    /// nothing: what its page sends is dropped before a byte of it is kept
    /// anywhere.
    private func refuseAgentDownload(_ download: WKDownload) {
        AgentControl.log.notice("a download in an agent's tab was refused")
        download.cancel { _ in }
    }

    /// WebKit's right-click menu about to come up, and what is under the
    /// pointer, asked of a delegate that answers this name, outside the
    /// public framework. The menu is given back as it came; the page keeps
    /// the link's address, which nothing says once the menu is its own to
    /// fill (PageView.willOpenMenu): Peek at Link needs it.
    @objc(_webView:contextMenu:forElement:)
    func webView(_ webView: WKWebView, contextMenu menu: NSMenu, forElement element: NSObject) -> NSMenu {
        (webView as? PageView)?.menuLink = PageView.link(of: element)
        return menu
    }

    /// Download Linked File in the right-click menu. WebKit starts the
    /// download and hands it to a delegate that answers this name, outside
    /// the public framework; unanswered, the file was fetched and went nowhere.
    @objc(_webView:contextMenuDidCreateDownload:)
    func webView(_ webView: WKWebView, contextMenuDidCreateDownload download: WKDownload) {
        keep(download, from: webView, byHand: true)
    }

    /// A tab that has shown nothing, and whose first page turned out to be a
    /// file: a download link that opens in a new tab, as a course site's
    /// attachments do. The file goes on arriving without it. Kept, the tab
    /// held the file's address, came back with the session, and downloaded
    /// the file again each time it was opened. It forgets the address; and
    /// when a page's link opened it, it closes, as in Safari and Chrome, and
    /// you are back on that page. A tab you opened yourself stays, as a new
    /// tab, and so does a window's only tab: closing it would close the
    /// window.
    func dropEmpty(_ webView: WKWebView) {
        // Judged by WebKit's own list as well as the tab's word: a tab with
        // a page behind it, however its address was kept, was never opened
        // for a file, and closing it takes that page from you.
        guard let tab = tab(for: webView), tab.committed == nil, tab.pin == nil,
              webView.backForwardList.currentItem == nil else { return }
        // Without its address, it is not offered back by ⇧⌘T either.
        tab.forget()
        guard let opener = tab.opener, tabs.count > 1 else { return }
        if tab.id == activeID, let home = tabs.first(where: { $0.id == opener }) {
            select(home)
        }
        close(tab)
    }

    /// Every download this window has going, heard from until it ends — and
    /// counted, so a tab still sending one to disk is never put to sleep.
    /// `byHand`: a page asked for it, or you did in its menu, and not an
    /// extension, or Lun again: a file on its way or here already isn't
    /// fetched twice without a word (SameDownload.swift).
    func keep(
        _ download: WKDownload,
        from suppliedWebView: WKWebView? = nil,
        continuing entry: FetchEntry? = nil,
        operationID: UUID? = nil,
        helper: WKWebView? = nil,
        byHand: Bool = false
    ) {
        let webView = suppliedWebView ?? download.webView
        // Find privacy before publishing the entry. A private transfer is
        // still tracked internally so its delegate and Finder progress clean
        // up correctly, but it never enters the shared Downloads panel. Asked
        // for again, it is what it was the first time.
        let isPrivate = entry.map { !$0.listed } ?? webView.map {
            !$0.configuration.websiteDataStore.isPersistent || anyTab(for: $0)?.shy == true
        } ?? false
        // Not a page a coding agent is working in, nor a small window that
        // opened for this very file and waits for it.
        let mayAsk = byHand && !isPrivate && webView.map {
            popupTab(for: $0)?.agentWorking != true && LittleWindow.empty($0) == nil
        } == true
        if mayAsk, let webView, showComingIn(insteadOf: download, from: webView) { return }
        download.delegate = self
        if !downloading.contains(where: { $0 === download }) { downloading.append(download) }
        if isPrivate { unlisted.insert(ObjectIdentifier(download)) }
        else { unlisted.remove(ObjectIdentifier(download)) }
        guard fetches.start(
            download,
            owner: self,
            webView: webView,
            listed: !isPrivate,
            entry: entry,
            operationID: operationID,
            helper: helper
        ) else {
            relinquish(download)
            download.cancel { _ in }
            return
        }
        if let made = fetches.entry(for: download) {
            made.byHand = mayAsk
            made.waitsToFly = mayAsk && SameDownload.isListed(made.request, in: loot.kept)
        }
        if entry == nil, fetches.entry(for: download)?.waitsToFly != true { launchFlight(for: download) }
        // A true resume may continue the preserved target without asking its
        // delegate for a destination again. Publish Finder progress as soon
        // as the resumed WKDownload is attached; `going` coalesces a later
        // destination callback for the same URL.
        if entry != nil, let destination = entry?.destination {
            fetches.going(download, to: destination, cancel: finderCancellation(for: download))
        }
    }

    /// Pause an active download. WebKit's cancellation callback is the
    /// authoritative source of resume data and also owns cleanup if no
    /// delegate failure callback arrives.
    func pauseDownload(_ entry: FetchEntry) {
        guard entry.canPause, let operation = fetches.beginStop(entry, action: .pause) else { return }
        stopDownload(operation)
    }

    func resumeDownload(_ entry: FetchEntry) {
        guard let operation = fetches.beginResume(entry), let data = operation.resumeData else { return }
        operation.webView.resumeDownload(fromResumeData: data) { download in
            self.continueDownload(download, operation)
        }
    }

    /// From the start, to the folder it went to, under the name it was asked
    /// for: numbered afresh, " 2" and on, past whatever is there now, the
    /// last attempt's half-written file let go first. `ended`: the attempt
    /// it follows by itself, whose small window goes on with this one.
    func retryDownload(_ entry: FetchEntry, after ended: WKDownload? = nil) {
        let folder = entry.destination?.deletingLastPathComponent() ?? downloadsFolder
        guard let operation = fetches.beginRetry(entry, destination: { DownloadNames.free(entry.retryName, in: folder) }),
              let request = operation.request else { return }
        operation.webView.startDownload(using: request) { download in
            if let ended { LittleWindow.fileAskedAgain(ended, as: download) }
            self.continueDownload(download, operation)
        }
    }

    private func continueDownload(_ download: WKDownload, _ operation: Fetches.StartOperation) {
        guard fetches.accepts(operation) else {
            download.cancel { _ in }
            return
        }
        keep(
            download, from: operation.webView, continuing: operation.entry, operationID: operation.operationID,
            helper: operation.helper ? operation.webView : nil
        )
    }

    /// Active rows stop; paused and failed rows are removed and release their
    /// in-memory resume data and the store they were asked with.
    func cancelDownload(_ entry: FetchEntry) {
        forgetAsked(entry.request?.url)
        switch entry.state {
        case .downloading:
            guard let operation = fetches.beginStop(entry, action: .cancel) else { return }
            stopDownload(operation)
        case .pausing:
            _ = fetches.upgradeStopToCancel(entry)
        case .resuming:
            fetches.removeStarting(entry)
        case .paused, .failed:
            fetches.removeStopped(entry)
        }
    }

    /// A space deleted: its downloads go with it, whatever they were doing,
    /// as Cancel or Remove would take them, and with them the store they
    /// kept and any view made to ask with it. Its cookies can then be
    /// erased, and nothing is asked with them again.
    func forgetDownloads(of store: WKWebsiteDataStore) {
        for entry in fetches.entries where entry.store === store { cancelDownload(entry) }
    }

    private func stopDownload(_ operation: Fetches.StopOperation) {
        let fetches = self.fetches
        operation.download.cancel { resumeData in
            DispatchQueue.main.async {
                guard let ended = fetches.stopped(operation, resumeData: resumeData) else { return }
                ended.owner.forgetName(operation.download)
                ended.owner.relinquish(operation.download)
            }
        }
    }

    /// Called for both delegate completion and WKDownload.cancel completion;
    /// idempotence handles WebKit choosing either callback order.
    func relinquish(_ download: WKDownload) {
        downloading.removeAll { $0 === download }
        unlisted.remove(ObjectIdentifier(download))
    }

    /// Stopped or failed before it had anywhere to go, a download never took
    /// the name an extension gave it. Its row can still be tried again, under
    /// a name of its own, and is the extension's until it goes.
    private func forgetName(_ download: WKDownload) {
        guard let asked = download.originalRequest?.url else { return }
        namedDownloads[asked] = nil
    }

    private func finderCancelled(_ download: WKDownload) {
        forgetAsked(download.originalRequest?.url)
        guard let operation = fetches.beginFinderStop(download) else { return }
        stopDownload(operation)
    }

    private func finderCancellation(for download: WKDownload) -> @Sendable () -> Void {
        { [weak self, weak download] in
            DispatchQueue.main.async {
                guard let self, let download else { return }
                self.finderCancelled(download)
            }
        }
    }

    /// Without this WebKit refuses every request out of hand, and a page that
    /// asks for the camera simply never gets an answer.
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        askedForCapture(webView, origin: origin, frame: frame, type: type, decisionHandler: decisionHandler)
    }

    /// The camera or microphone, for a tab's page or an extension's popup.
    ///
    /// Remembered for the origin that asked — http://site and https://site,
    /// or another port, are other sites — and never for a private tab, which
    /// leaves nothing behind. An extension's page asking — its popup, or a
    /// frame of its own inside a website (a recorder's camera bubble) — is
    /// named as the extension and remembered for it, never for the site it
    /// sits in: allowing the bubble must not give the site the camera.
    func askedForCapture(_ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo, type: WKMediaCaptureType,
                         decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // A coding agent's tab never sees or hears you, whatever a site was
        // allowed before: a grant you gave the site was given to you.
        if tab(for: webView)?.agent == true { return decisionHandler(.deny) }
        // Asked while the tab has the camera or the microphone paused: it
        // waits until they are resumed there, then is asked as now.
        if let tab = tab(for: webView), tab.holdWhilePaused(again: { [weak self, weak webView] in
            guard let self, let webView else { return decisionHandler(.deny) }
            self.askedForCapture(webView, origin: origin, frame: frame, type: type, decisionHandler: decisionHandler)
        }, drop: { decisionHandler(.deny) }) {
            // Or a call begun again on that page would wait for no reason
            // anybody can see: the call it was paused on may be long over.
            tab.pausedAway = true
            if tab.id == activeID, let line = tab.pausedLine() { announce(line, stay: 4) }
            return
        }
        // An extension capturing, however it went about it: the pill says so.
        if #available(macOS 15.4, *) { ExtensionCapture.shared.watchCapture(webView, frame: frame) }
        let asker = frame.securityOrigin
        let host: String
        let site: String
        if Browser.extensionScheme(asker.protocol) {
            host = Browser.extensionName(asker.host)
            site = "\(asker.protocol.lowercased())://\(asker.host.lowercased())"
        } else {
            host = origin.host.isEmpty ? (tab(for: webView)?.address?.host() ?? "This page") : origin.host
            site = origin.host.isEmpty ? host : "\(origin.protocol)://\(origin.host)" + (origin.port == 0 ? "" : ":\(origin.port)")
        }
        let key = "\(site)|\(type.rawValue)"
        let shy = !webView.configuration.websiteDataStore.isPersistent || (popupTab(for: webView)?.shy ?? false)

        if !shy, type == .cameraAndMicrophone {
            if CaptureChoices.combinedBlocked(origin: site) { return decisionHandler(.deny) }
            if CaptureChoices.combinedAllowed(origin: site) { return decisionHandler(.grant) }
        } else if !shy, let kind = type == .camera ? CaptureChoices.Kind.camera : type == .microphone ? .microphone : nil,
                  let remembered = CaptureChoices.mediaDecision(kind, origin: site) {
            return decisionHandler(remembered ? .grant : .deny)
        }
        // Asked over its own page only, as a page's other questions are (see
        // ask): a tab behind, or the other page of a pair, waits until you go
        // to it, and is asked then — never over the page you are on.
        var wants = Browser.name(for: type)
        if !shy, type == .cameraAndMicrophone {
            if CaptureChoices.mediaDecision(.camera, origin: site) == true { wants = "microphone" }
            else if CaptureChoices.mediaDecision(.microphone, origin: site) == true { wants = "camera" }
        }
        let revision = CaptureChoices.revision(for: "capture." + key)
        // Once answered, pages of the site asking navigator.permissions hear
        // of it (a 'change' event), as in Chrome: Meet's camera and
        // microphone buttons go by that.
        let decisionHandler: (WKPermissionDecision) -> Void = { decision in
            decisionHandler(decision)
            if !shy, !Browser.extensionScheme(asker.protocol) { Browser.capturePermissionChanged(type, origin: origin) }
        }
        ask(from: webView, show: { [weak self] in
            guard let self else { return decisionHandler(.deny) }
            guard shy || revision == CaptureChoices.revision(for: "capture." + key) else { return decisionHandler(.deny) }
            // One question at a time. A second page asking while the first is
            // still waiting is refused rather than queued behind it.
            guard !permissionBusy else { return decisionHandler(.deny) }
            decide = decisionHandler
            // A peek's own page, which isn't in the row: its question goes
            // when it does, or when it is hidden (see followPeek).
            decideTab = ownTab(for: webView) ?? peekPage(of: webView)
            askedAbout = shy ? "" : key
            askedRevision = shy ? nil : revision
            asking = CaptureAsk(host: host, wants: wants)
        }, drop: { decisionHandler(.deny) })
    }

    /// navigator.permissions.query({name: 'camera' | 'microphone'}): what
    /// Search would do if the page asked now — granted only when the site's
    /// remembered choice would let it in without a question, denied when it
    /// would be refused, prompt otherwise. Unanswered, WebKit says "prompt"
    /// for a site Search lets straight in, and a site that reads it (Google
    /// Meet, told it is Chrome) showed its camera and microphone as
    /// waiting for permission and flashed "Click Allow". WebKit itself still
    /// says "granted" after a grant in the same page, and never tells a page
    /// "denied" it hasn't been refused in. Any other permission: prompt, as
    /// before.
    @objc(_webView:queryPermission:forOrigin:completionHandler:)
    func webView(_ webView: WKWebView, queryPermission name: String, forOrigin origin: WKSecurityOrigin,
                 completionHandler: @escaping (WKPermissionDecision) -> Void) {
        // An extension's own page in a tab: what was answered for the
        // extension (#2122).
        if Browser.extensionScheme(origin.protocol) {
            return completionHandler(Browser.extensionPermission(name, origin: origin, in: webView))
        }
        let kind: CaptureChoices.Kind? = name == "camera" ? .camera : name == "microphone" ? .microphone : nil
        guard let kind, !origin.host.isEmpty, !Browser.extensionScheme(origin.protocol),
              tab(for: webView)?.agent != true,
              webView.configuration.websiteDataStore.isPersistent, !(popupTab(for: webView)?.shy ?? false)
        else { return completionHandler(.prompt) }
        let site = "\(origin.protocol)://\(origin.host)" + (origin.port == 0 ? "" : ":\(origin.port)")
        switch CaptureChoices.mediaDecision(kind, origin: site) {
        case true?: completionHandler(.grant)
        case false?: completionHandler(.deny)
        case nil: completionHandler(.prompt)
        }
    }

    /// navigator.permissions.query for the camera or microphone from an
    /// extension's own page (its popup, side panel, a tab of its own or a
    /// recording offscreen document): what was answered for the extension,
    /// which askedForCapture keeps under its scheme://id and lets its next
    /// getUserMedia straight in by. It heard "prompt" for ever, so an
    /// extension that waits for "granted" (Shani's popup) asked again at
    /// every open (#2122). The device-name worry of idea 1440 is a site's:
    /// told "granted", an extension's page is let straight in as soon as it
    /// asks, and the names come with that. A private window's, or any other
    /// permission: "prompt", as before.
    static func extensionPermission(_ name: String, origin: WKSecurityOrigin, in webView: WKWebView) -> WKPermissionDecision {
        extensionPermission(name, scheme: origin.protocol, host: origin.host,
                            persistent: webView.configuration.websiteDataStore.isPersistent)
    }

    static func extensionPermission(_ name: String, scheme: String, host: String, persistent: Bool,
                                    settings: UserDefaults = Store.settings) -> WKPermissionDecision {
        let kind: CaptureChoices.Kind? = name == "camera" ? .camera : name == "microphone" ? .microphone : nil
        guard let kind, persistent, extensionScheme(scheme), !host.isEmpty else { return .prompt }
        switch CaptureChoices.mediaDecision(kind, origin: "\(scheme.lowercased())://\(host.lowercased())", in: settings) {
        case true?: return .grant
        case false?: return .deny
        case nil: return .prompt
        }
    }

    /// Tells the pages of `origin` that what navigator.permissions says of
    /// the camera or microphone may have changed: WebKit asks again
    /// (queryPermission above) and fires 'change' where it did.
    static func capturePermissionChanged(_ type: WKMediaCaptureType, origin: WKSecurityOrigin) {
        let selector = NSSelectorFromString("_permissionChanged:forOrigin:")
        let web: AnyObject = WKWebView.self
        guard web.responds(to: selector) else { return }
        let names: [String] = type == .camera ? ["camera"] : type == .microphone ? ["microphone"] : ["camera", "microphone"]
        for name in names { _ = web.perform(selector, with: name as NSString, with: origin) }
    }

    /// WebKit's private delegate lets Search ask before opening the system picker.
    /// Extension pages use separate delegates.
    ///
    /// A peek asks too, over itself, as it does for the camera: a Meet link
    /// from a pinned Calendar or Gmail opens in one, and its call was
    /// refused without a word, so Meet sent you looking for a setting.
    @objc(_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:)
    func askedToShareScreen(_ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo,
                            systemAudio: Bool, decisionHandler: @escaping (Int) -> Void) {
        if tab(for: webView)?.agent == true { return decisionHandler(0) }
        let peek = peekPage(of: webView)
        let little = littleTab(for: webView)
        guard decideDisplay == nil, decide == nil,
              let tab = (tabs + parkedTabs).first(where: { $0.built === webView }) ?? peek ?? little
        else { return decisionHandler(0) }
        let request = UUID()
        displayRequest = request
        displayTab = tab
        decideDisplay = decisionHandler
        let asker = frame.securityOrigin
        let host = origin.host.isEmpty ? (tab.address?.host() ?? "This page") : origin.host
        let named = Browser.extensionScheme(asker.protocol) ? Browser.extensionName(asker.host) : host
        // Recheck ownership when a background tab's question is shown.
        displayHeld = ask(from: webView, show: { [weak self, weak webView] in
            guard let self, displayRequest == request else { return }
            let onScreen = activeID == tab.id || (peekTab === tab && peekInFront) || LittleWindow.holding(tab.id) != nil
            guard let webView, onScreen, tab.built === webView, decide == nil else { return cancelDisplay() }
            asking = CaptureAsk(host: named, wants: "screen", screen: true, sound: systemAudio)
        }, drop: { [weak self] in
            guard let self, displayRequest == request else { return }
            cancelDisplay()
        })
    }

    /// An extension's own scheme, today's or the one it had before.
    static func extensionScheme(_ scheme: String) -> Bool {
        ["chrome-extension", "webkit-extension"].contains(scheme.lowercased())
    }

    /// An extension by the name it shows, for a question it asks.
    static func extensionName(_ id: String) -> String {
        if #available(macOS 15.4, *), let found = Extensions.front.installed.first(where: { $0.id.lowercased() == id.lowercased() }) {
            return found.name
        }
        return "An extension"
    }

    /// A page asking where you are. WebKit asks this through a delegate
    /// method that isn't public on the Mac; unanswered, every page is refused.
    ///
    /// Only the page on screen, and only for itself: the tab in front, and
    /// the page's own origin or a frame of that same origin. WebKit already
    /// keeps frames from elsewhere out unless the page lets them in
    /// (allow="geolocation"); here they don't get to borrow the page's
    /// answer at all. Remembered per origin, as the camera is, and never for
    /// a private tab.
    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func askedForLocation(
        _ webView: WKWebView,
        origin: WKSecurityOrigin,
        frame: WKFrameInfo,
        decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        if tab(for: webView)?.agent == true { return decisionHandler(.deny) }
        let give: (WKPermissionDecision) -> Void = { decision in
            guard Store.testing else { return decisionHandler(decision) }
            Browser.locationAnswered = decision == .grant ? "granted" : "denied"
            decisionHandler(.deny)
        }
        // WebKit names the page's origin for a frame it let in, whoever the
        // frame is: the frame's own is what counts.
        let site = Browser.origin(origin.protocol, origin.host, origin.port)
        let asker = frame.securityOrigin
        guard let tab = ownTab(for: webView), tab.id == activeID || LittleWindow.holding(tab.id) != nil, !origin.host.isEmpty,
              let page = webView.url, let scheme = page.scheme, let host = page.host(),
              site == Browser.origin(scheme, host, page.port ?? 0),
              Browser.origin(asker.protocol, asker.host, asker.port) == site
        else { return give(.deny) }
        let key = "\(site)|location"
        if !tab.shy, let remembered = Store.settings.object(forKey: "capture." + key) as? Bool {
            return give(remembered ? .grant : .deny)
        }
        // One question at a time, as for the camera.
        guard !permissionBusy else { return give(.deny) }
        decide = give
        decideTab = tab
        askedAbout = tab.shy ? "" : key
        askedRevision = tab.shy ? nil : CaptureChoices.revision(for: "capture." + key)
        let named = Browser.extensionScheme(origin.protocol) ? Browser.extensionName(origin.host) : origin.host
        asking = CaptureAsk(host: named, wants: "location", once: true, keeps: !tab.shy)
    }

    /// A page asking to send notifications. Asked over its own page, as the
    /// camera is, and only for the page's own origin; kept per origin under
    /// the same "capture." keys, so Forget choices takes it back. A private
    /// tab, or Settings › Privacy's switch off, is refused without a card.
    @objc(_webView:requestNotificationPermissionForSecurityOrigin:decisionHandler:)
    func askedForNotifications(_ webView: WKWebView, origin: WKSecurityOrigin, decisionHandler: @escaping (Bool) -> Void) {
        if tab(for: webView)?.agent == true { return decisionHandler(false) }
        let site = Browser.origin(origin.protocol, origin.host, origin.port)
        guard prefs.siteNotifications, let tab = tab(for: webView), !tab.shy, webView.configuration.websiteDataStore.isPersistent,
              !origin.host.isEmpty,
              let page = webView.url, let scheme = page.scheme, let host = page.host(),
              Browser.origin(scheme, host, page.port ?? 0) == site
        else { return decisionHandler(false) }
        if let remembered = SiteNotifications.choices[site] { return decisionHandler(remembered) }
        let revision = CaptureChoices.revision(for: "capture.\(site)|notifications")
        ask(from: webView, show: { [weak self] in
            guard let self else { return decisionHandler(false) }
            guard revision == CaptureChoices.revision(for: "capture.\(site)|notifications") else { return decisionHandler(false) }
            guard !permissionBusy else { return decisionHandler(false) }
            decide = { decision in
                if decision == .grant { SiteNotifications.shared.authorize() }
                decisionHandler(decision == .grant)
            }
            decideTab = tab
            askedAbout = "\(site)|notifications"
            askedRevision = revision
            asking = CaptureAsk(host: origin.host, wants: "notifications")
        }, drop: { decisionHandler(false) })
    }

    /// A site framed in another asking for its own cookies and website
    /// data there (document.requestStorageAccess, after a click in the
    /// frame): Teams' Shared tab is SharePoint's page in a frame, and
    /// without its sign-in it says the browser won't let it show. Prevent
    /// cross-site tracking keeps a framed site's cookies from it; WebKit
    /// lets it have them on asking only once it has been visited as a site
    /// of its own, and then asks the app, through a delegate method that
    /// isn't public. Unanswered, the page's request never settled at all
    /// (idea 745). Asked over its own page as the camera is, as Safari asks;
    /// WebKit keeps a yes for that pair of sites itself, so nothing is kept
    /// here, and Prevent cross-site tracking stays as it is for every other
    /// site and frame. A coding agent's tab is refused.
    @objc(_webView:requestStorageAccessPanelForDomain:underCurrentDomain:completionHandler:)
    func askedForStorageAccess(_ webView: WKWebView, domain: String, under current: String,
                               completionHandler: @escaping (Bool) -> Void) {
        // A page of this window's own (a tab, in this space or another, or
        // its peek), or a small window's, asked over that window.
        func owner() -> Tab? { anyTab(for: webView) ?? peekPage(of: webView) ?? littleTab(for: webView) }
        guard let asker = owner(), !asker.agent else { return completionHandler(false) }
        guard !domain.isEmpty, !current.isEmpty, domain != current else { return completionHandler(false) }
        ask(from: webView, show: { [weak self, weak webView] in
            guard let self, !permissionBusy, let webView,
                  let tab = owner(), !tab.agent,
                  // Still the site that asked: a question held for a tab
                  // behind is asked when you go to it, and the tab may have
                  // gone elsewhere meanwhile.
                  let host = webView.url?.host()?.lowercased(),
                  host == current.lowercased() || host.hasSuffix("." + current.lowercased())
            else { return completionHandler(false) }
            decide = { completionHandler($0 == .grant) }
            decideTab = tab
            askedAbout = ""
            askedRevision = nil
            asking = CaptureAsk(host: domain, wants: "cookies", under: current)
        }, drop: { completionHandler(false) })
    }

    /// The same question for a pair on a list of sites one company runs
    /// (SameOwnerSites): WebKit asks it as a frame of one is made in a page
    /// of the other, before the frame loads. One of Lun's own groups (Teams
    /// and SharePoint) is allowed without asking, in a page kept on disk;
    /// WebKit then keeps the pair's cookies together on every page from then
    /// on. Apple's own entries (Microsoft's sign-in), and anything in a
    /// private window, are asked about on the card as above, instead of the
    /// Mac's alert WebKit put up when this wasn't answered here.
    @objc(_webView:requestStorageAccessPanelForDomain:underCurrentDomain:forQuirkDomains:completionHandler:)
    func askedForStorageAccess(_ webView: WKWebView, domain: String, under current: String,
                               quirkDomains: [String: [String]], completionHandler: @escaping (Bool) -> Void) {
        if SameOwnerSites.covers(quirkDomains), webView.configuration.websiteDataStore.isPersistent {
            return completionHandler(anyTab(for: webView)?.agent != true)
        }
        askedForStorageAccess(webView, domain: domain, under: current, completionHandler: completionHandler)
    }

    /// "scheme://host[:port]", the way an origin is kept for its answers.
    static func origin(_ scheme: String, _ host: String, _ port: Int) -> String {
        let scheme = scheme.lowercased(), host = host.lowercased()
        let standard = (scheme == "https" && port == 443) || (scheme == "http" && port == 80)
        return "\(scheme)://\(host)" + (port == 0 || standard ? "" : ":\(port)")
    }

    private static func name(for type: WKMediaCaptureType) -> String {
        switch type {
        case .camera: return "camera"
        case .microphone: return "microphone"
        case .cameraAndMicrophone: return "camera and microphone"
        @unknown default: return "camera and microphone"
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        tab(for: webView)?.extensionReturn.finished(navigation)
        popupTab(for: webView)?.brokeOff = true
        fail(webView, error)
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        if let page = webView as? PageView, page.pendingPage === navigation { page.pendingPage = nil }
        tab(for: webView)?.extensionReturn.finished(navigation)
        fail(webView, error, provisional: true)
    }

    /// A page asking to close itself.
    ///
    /// Signing in with Google — or with anything using OAuth — happens in a
    /// window the page opens, and that window calls close() when it is done.
    /// With nobody listening for it, what is left behind is a tab holding the
    /// blank page the flow ended on: nothing to look at, and nothing for
    /// reload to fetch, because there is no longer an address to fetch.
    func webViewDidClose(_ webView: WKWebView) {
        guard let tab = tab(for: webView) else {
            // A small window's page, in no row: its window goes, as a pop-up
            // window's does, and closing it closes the page, so its opener
            // sees it closed (#1145). Left alone, the window stayed on the
            // blank page a sign-in ended on.
            if let page = littleTab(for: webView), let little = LittleWindow.holding(page.id) { little.close() }
            return
        }
        // A popup window is the one page it opened: when that
        // page closes itself (a sign-in, once done), the
        // window goes too, as in Chrome, instead of staying on a blank tab.
        if isPopup, tabs.count == 1 {
            window?.close()
            return
        }
        // A tab you opened yourself is not the page's to close. WebKit lets
        // a page close any tab whose history is one page long, and a sign-in
        // that comes back by redirects leaves exactly that: a landing page
        // that calls close() whether or not a script opened it took the tab
        // away before the sign-in was kept, and any page could do the same
        // to a tab just opened. Only a tab a page opened closes itself.
        guard tab.opener != nil else { return }
        // Back to whoever opened it, so you land where you started the sign-in
        // rather than wherever the row happens to put you.
        if let opener = tab.opener, let home = tabs.first(where: { $0.id == opener }) {
            select(home)
        }
        tab.pin = nil
        close(tab, by: nil)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if let page = webView as? PageView, page.pendingPage === navigation { page.pendingPage = nil }
        (webView as? PageView)?.arrive { $0.came() }
        SessionCookies.activity(in: webView.configuration.websiteDataStore)
        pictureEnded(webView)
        // Another page now: what the one before was asked goes with it.
        // (Not at the start of a load: WebKit opens the connection before
        // that, and its certificate question would be taken down under you.)
        if let tab = certificateTab(for: webView) {
            dropCertificateAsks(for: tab.id)
            tab.signInSent = nil
        }
        // One came: the next empty answer is worth asking again for too.
        emptyAnswerRetried[ObjectIdentifier(webView)] = nil
        // A page arrived: the typed guess is spent (HTTPSGuess).
        anyTab(for: webView)?.httpsGuess = nil
        anyTab(for: webView)?.typedVisit?.came(navigation)
        if websitePopup { cancelCapture() }
        popupTab(for: webView)?.popupGesture.clear()
        guard let tab = tab(for: webView) else {
            // A page that came in while its tab was in another space, a
            // link's still loading as you went there: it is that tab's page
            // all the same. Left without its address, the tab's first
            // download later took it for one opened only for the file, and
            // closed it with the page in it.
            parkedTabs.first { $0.built === webView }?.didCommit()
            // A small window's page came: what failed before it is over.
            littleTab(for: webView)?.failure = nil
            LittleWindow.pageCame(webView)
            // A peek or a small window opens at the size the site has, or
            // the one in Settings, as a tab does: neither is in the row,
            // and both opened at 100% (#691).
            if let page = peekPage(of: webView) ?? littleTab(for: webView) {
                // Passkeys check the committed page, including here where
                // the tab has no row yet (#1263).
                page.didCommit()
                page.applyRememberedZoom()
                // A link followed in a peek, under an open find bar.
                if page.id == tabInFront?.id { invalidateFindPage(retryOnActiveTab: false) }
            }
            return
        }
        tab.didCommit()
        // A new document has a picker of its own, asleep: pointing ends with
        // the page it was in. Left on, the hint stayed up over a page that
        // took no picks, and the next ⇧⌘H put away what seemed not there.
        if picking === tab { stopHiding() }
        // A page that went somewhere else starts a new run of links.
        if linkRun?.opener == tab.id { linkRun = nil }
        tab.extensionReturn.finished(navigation)
        if tab.id == tabInFront?.id { invalidateFindPage(retryOnActiveTab: false) }
        if tab.id == activeID { linkStatus.dismiss() }
        tab.failure = nil
        tab.typing = false
        // Whatever you last set this site to, before it draws a single frame
        // at the wrong size.
        tab.applyRememberedZoom()
        // A tab waking from sleep: the new document is in, and a moment
        // after it is on screen the picture of the old one can go. Its first
        // frame takes it off sooner (see Tab.build); this is for the page
        // that has none, or whose first frame comes later than this.
        tab.uncover(after: 0.45)
    }

    /// Where the window is, for a page asking `window.outerWidth`,
    /// `outerHeight`, `screenX` and `screenY`. Unanswered, WebKit tells it a
    /// window of no size at the bottom of the screen, and Google Docs, on a
    /// Safari before 26.4, takes `outerWidth / innerWidth` for the browser's
    /// zoom: from 0 it took the smallest it knows, a quarter, and drew the
    /// document at a quarter of the screen's sharpness (#666). Safari answers
    /// with its window. This answers with the window as tall as it is, but
    /// only as wide as the page: the column beside a page is no chrome of
    /// Safari's, and with it counted `outerWidth - innerWidth` passed 160,
    /// which Discord reads as DevTools docked open and signs you out (#916).
    @objc(_webView:getWindowFrameWithCompletionHandler:)
    func webView(_ webView: WKWebView, getWindowFrameWithCompletionHandler done: @escaping (CGRect) -> Void) {
        done(windowFrame(for: webView))
    }

    /// The window a page reads as its own: the one it is in, or, a tab's page
    /// kept out of it behind the tab in front, this browser's. A page that
    /// loads there still has the width it was shown at, and Docs would take
    /// that over nothing, and keep the quarter for as long as the page lives.
    func windowFrame(for webView: WKWebView) -> CGRect {
        let shown: WKWebView? = webView.window != nil ? webView
            : (active?.web.window != nil ? active?.web : nil)
        guard let shown, let frame = shown.window?.frame else { return window?.frame ?? .zero }
        // The page's own width, at its own place across; the window's height
        // and place down, as the bars over a page are the browser's chrome.
        let page = shown.convert(shown.bounds, to: nil)
        guard page.width > 0 else { return frame }
        return CGRect(x: frame.minX + page.minX, y: frame.minY, width: page.width, height: frame.height)
    }

    /// The page has drawn something: a view kept out of sight until now, so
    /// as not to show the white it starts as, comes in. WebKit calls this only
    /// on a view asked to — see `PageView.holdForFirstFrame()`.
    @objc(_webView:renderingProgressDidChange:)
    func webView(_ webView: WKWebView, renderingProgressDidChange events: UInt) {
        (webView as? PageView)?.arrive { $0.drew(events) }
        guard events & PageView.firstFrame != 0 else { return }
        (webView as? PageView)?.showFirstFrame()
        // Dark pages: a page's first frame is what it looks like. A peek's
        // and a small window's as well, which are in no row (#1439).
        if let tab = popupTab(for: webView) { duskLook(tab) }
        // And what the row above it may take its colour from (PageColour).
        if let tab = tab(for: webView) { tab.tint.changed(tab.built) }
    }

    /// The page's document is in, DOMContentLoaded (PageArrival). WebKit
    /// tells a navigation delegate that has this method.
    @objc(_webView:navigationDidFinishDocumentLoad:)
    func webView(_ webView: WKWebView, navigationDidFinishDocumentLoad navigation: WKNavigation?) {
        (webView as? PageView)?.arrive { $0.documentCame() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A page with nothing to lay out never has a first frame. Done is
        // done, and it is shown.
        (webView as? PageView)?.showFirstFrame()
        SessionCookies.pageFinished(in: webView.configuration.websiteDataStore)
        // Dark pages again once it has all come in, for a page that drew its
        // look late, or never had a first frame to say so. A peek and a
        // small window stop here: the rest is for a tab in the row.
        if let tab = popupTab(for: webView) {
            duskLook(tab)
            // Its tab wears the peek's icon (PeekBadge), of a site never
            // been to as well.
            if peekPage(of: webView) != nil { Favicons.shared.fetch(for: tab) }
            // The find bar still open over a page that has just come in: look
            // for the same words on it.
            if tab.id == tabInFront?.id, finding, findSpec == nil,
               !needle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                look(forward: true)
            }
        }
        guard let tab = anyTab(for: webView), let url = tab.address else { return }
        DuskOffer.shared.pageFinished(tab, in: self)
        // Again, for a page whose top came in late.
        tab.tint.changed(tab.built)
        tab.notePDF()
        if ownBoxWatch == tab.id { watchOwnBox(tab) }
        let typed = tab.typedVisit?.led(to: navigation) == true ? tab.typedVisit?.url : nil
        if typed != nil { tab.typedVisit = nil }
        tab.uncover()
        tellStore(tab)
        // A page that arrived after a password went out: did the sign-in take?
        tab.settleSignIn()
        // A page in a language you always translate, or one that slept
        // translated (Translate.swift). Nothing at all while it's off.
        tab.translateIfWanted()
        // The icon is asked for whether or not the tab is showing one: it may
        // be turned on a moment later, and a tab that then has to wait for a
        // fetch looks broken.
        Favicons.shared.fetch(for: tab)
        // History kept no more (Prefs.keepsHistory): nothing below is
        // written down, the searches sites teach included.
        guard !tab.shy, !tab.bench, prefs.keepsHistory else { return }
        history(of: tab).record(url, title: tab.title)
        // An address you typed that sent you to another site — twitter.com
        // to x.com — is kept too, as Chrome keeps it, so its first letters
        // finish it next time: otherwise only the site it went to was ever
        // in History, and "tw" never became twitter.com again.
        if let typed, History.stripped(typed.host() ?? "") != History.stripped(url.host() ?? "") {
            history(of: tab).record(typed, title: tab.title)
        }
        // A site's home page that says where its search is (OpenSearch):
        // with Search a site on, it joins the list (see SiteSearch.learn).
        if prefs.searchesSites, profileID == Profile.personalID, url.scheme == "https", url.path.isEmpty || url.path == "/" {
            let route = BrowserProxy.shared.route(of: tab.store)
            webView.evaluateInSearch(SiteSearch.lookup) { value in
                guard let text = value as? String, let description = URL(string: text) else { return }
                MainActor.assumeIsolated { SiteSearch.learn(from: url, description: description, route: route) }
            }
        }
    }

    private static let loadLog = Logger(subsystem: "com.lunbrowser.lun", category: "Pages")

    private func fail(_ webView: WKWebView, _ error: Error, provisional: Bool = false) {
        let tab = tab(for: webView) ?? littleTab(for: webView)
        tab?.uncover()
        let nsError = error as NSError
        let code = nsError.code
        // Cancelled is not a failure: it's what a redirect, a stopped load, or
        // a second Return in quick succession looks like from here.
        guard code != NSURLErrorCancelled else { return }
        // Nor is a page that turned into a download: WebKit ends that
        // navigation with "frame load interrupted" (102) while the file goes
        // on arriving. Answered as a failure, it covered the page with "The
        // page didn't load" over a download that had worked — clicked again,
        // it downloaded again.
        guard !(nsError.domain == "WebKitErrorDomain" && code == 102) else { return }
        // Nor is a video or sound file opened as a page: WebKit's own player
        // takes it over and ends the load with "plug-in handled load" (204),
        // as in Safari, while the video plays. Answered as a failure, it
        // covered the playing video with "The page didn't load".
        guard !(nsError.domain == "WebKitErrorDomain" && code == 204) else { return }
        // Said in the system log, as a page's process ending is (Dialogs):
        // "it didn't load until I reloaded" can then be traced to why. The
        // kind of failure only, never the site.
        Browser.loadLog.info("A page didn't load: \(nsError.domain, privacy: .public) \(code, privacy: .public), \(provisional ? "before it arrived" : "while it arrived", privacy: .public)")
        // A page that arrived and lost its connection before the last of it
        // came: WebKit has shown and run what did come. With something on it,
        // it stays, and is as finished as it will get: its icon, its place in
        // History. Covered, a YouTube page went on playing under "No
        // connection." until a reload (several videos opened in new tabs at
        // once). Only a blank one says what happened in its place.
        if !provisional, let tab, let web = tab.built {
            let document = tab.documentGeneration
            web.evaluateInSearch(CutShort.script) { [weak self, weak tab] answer in
                // Another page may have come meanwhile, or this one failed
                // some other way.
                guard let self, let tab, tab.built === web, tab.documentGeneration == document, tab.failure == nil else { return }
                if CutShort.keepsPage(answer) {
                    self.webView(web, didFinish: nil)
                } else {
                    self.sayFailed(tab, nsError, provisional: false)
                }
            }
            return
        }
        sayFailed(tab, nsError, provisional: provisional)
    }

    /// What went wrong, said in place of the page, and what is tried about
    /// it by itself.
    private func sayFailed(_ tab: Tab?, _ nsError: NSError, provisional: Bool) {
        let code = nsError.code
        // A page that never arrived: the tab says where it was going, as
        // WebKit's error has it (idea 1080), before the failure goes up.
        if provisional { tab?.failed(at: nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) }
        tab?.failureCode = code
        // A space's own proxy that didn't answer is said to be the proxy's
        // fault, not the site's, and nothing is tried around it: not the
        // Wi-Fi's sign-in, not the name again.
        if let tab, let said = SpaceProxy.failure(code, in: tab.store) {
            tab.dnsRetry.stop()
            tab.failure = said
            return
        }
        if let tab { lookForWiFiSignIn(tab, code, nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) }
        // A dev server on this Mac not taking visits may be on its way back:
        // waited for, and the page loaded by itself once it answers
        // (DevServerWait).
        if let tab, provisional, let failing = tab.failedAt,
           tab.devWait.takes(code, failing, devMode: DevMode.shared.isOn(failing, shy: tab.shy)) {
            tab.dnsRetry.stop()
            tab.failure = tab.devWait.failed(failing)
            return
        }
        // A site that couldn't be found may be there a moment later: tried
        // again by itself, as Chrome does, and said honestly (DNSRetry).
        if let tab, DNSRetryPolicy.isLookupFailure(code),
           let failing = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? tab.failedAt {
            let history = history(of: tab)
            tab.failure = tab.dnsRetry.failed(failing) { host in
                (history.visits(to: [host])[host] ?? 0) > 0
            }
            return
        }
        tab?.dnsRetry.stop()
        // Typed with no scheme and sent to https:// by the field: a site
        // with nothing working there is tried over http:// once, as a link
        // to it would be with Try HTTPS first, rather than stopping at
        // "isn't secure" or "refused" (#1653).
        if provisional, let tab, let guess = tab.httpsGuess {
            tab.httpsGuess = nil
            if let plain = HTTPSGuess.fallback(failing: nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
                                               guess: guess, domain: nsError.domain, code: code) {
                // Kept by the address that works, if it leads elsewhere.
                if tab.typedVisit != nil { tab.typedVisit = TypedVisit(plain) }
                tab.go(to: plain)
                return
            }
        }
        tab?.failure = message(for: code)
    }

    /// A certificate the Wi-Fi put there has already been looked at
    /// (Dialogs.trust) and keeps its sign-in. A page held until it timed out,
    /// or refused, by a gateway is looked at once, and the failure turns
    /// into the sign-in if that is what it was (CaptivePortal.swift).
    private func lookForWiFiSignIn(_ tab: Tab, _ code: Int, _ failing: URL?) {
        if tab.wifiSignIn != nil, CaptivePortal.certificateCodes.contains(code) { return }
        tab.wifiSignIn = nil
        guard CaptivePortal.heldCodes.contains(code), !tab.forWiFiSignIn,
              let host = (failing ?? tab.failedAt ?? tab.address)?.host(), CaptivePortal.mayBeHeld(host)
        else { return }
        let failedAt = tab.failedAt
        Task { @MainActor in
            guard case .signIn(let page) = await CaptivePortal.look(route: BrowserProxy.shared.route(of: tab.store)),
                  tab.failure != nil, tab.failureCode == code, tab.failedAt == failedAt
            else { return }
            tab.wifiSignIn = CaptivePortal.signInPage(page)
        }
    }

    /// Opens the Wi-Fi's sign-in page in a tab of its own, beside the page
    /// it held, which Try again loads once you are in.
    func openWiFiSignIn(_ page: URL, from tab: Tab) {
        open(page, foreground: true, from: tab).forWiFiSignIn = true
    }

    /// A load the test asked to fail on its lookup (DNSRetry.testFailures):
    /// refused, then failed as WebKit would have failed it.
    private func failForTest(_ webView: WKWebView, _ url: URL) {
        DispatchQueue.main.async { [weak self, weak webView] in
            guard let self, let webView else { return }
            let error = NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotFindHost,
                                userInfo: [NSURLErrorFailingURLErrorKey: url])
            self.fail(webView, error, provisional: true)
        }
    }

    /// WebKit's code for a page a content rule stopped: EasyList has some
    /// hundred sites that are nothing but ads, and an extension may have more.
    static let blockedCode = 104

    private func message(for code: Int) -> String {
        switch code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return DNSRetryPolicy.gaveUp
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return "No connection."
        case NSURLErrorTimedOut:
            return "The site took too long to answer."
        case NSURLErrorCannotConnectToHost:
            return "The site refused the connection."
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted:
            return "The connection isn't secure."
        case Self.blockedCode:
            return "An ad blocker stopped this page."
        default:
            return "The page didn't load."
        }
    }

    func tab(for webView: WKWebView) -> Tab? {
        tabs.first { $0.built === webView } ?? agentPages.first { $0.built === webView }
    }

    /// A small window's tab (see Little.swift). This browser looks after its
    /// pages without it being one of its tabs, so tab(for:) never finds it,
    /// and a link that failed to load there left the window blank.
    private func littleTab(for webView: WKWebView) -> Tab? {
        LittleWindow.all.first { $0.tab.built === webView }?.tab
    }

    /// The tab a page is the page of, in the row or in a small window of its
    /// own, for what either must answer to: its process ending, a
    /// certificate nobody vouches for.
    func ownTab(for webView: WKWebView) -> Tab? {
        tab(for: webView) ?? littleTab(for: webView)
    }

    /// Popups belong to the view that received the gesture, including pages
    /// in a Peek or Little window that have no row in this browser yet.
    func popupTab(for webView: WKWebView) -> Tab? {
        guard webView.navigationDelegate === self else { return nil }
        return anyTab(for: webView)
            ?? peekPage(of: webView)
            ?? littleTab(for: webView)
    }

    /// Every tab whose open page a change of look reaches: the row's, the
    /// other spaces', the peek's and the small windows', which are in no
    /// row. Only the small windows this browser looks after, so that two
    /// windows don't both dress one.
    var dressed: [Tab] {
        tabs + parkedTabs + allPeekPages + LittleWindow.all.map(\.tab).filter { $0.delegate === self }
    }

    /// The tab a page belongs to, in the space on screen or another: a page
    /// still loading when you went to another space finishes there, and
    /// still goes into History with its icon.
    func anyTab(for webView: WKWebView) -> Tab? {
        tab(for: webView) ?? parkedTabs.first { $0.built === webView }
    }
}

// MARK: - keeping files

extension Browser: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        // Here already: let go before the question, not held until it is
        // answered, which a server may not wait for.
        if let ask = asksBeforeAgain(download, response, named: suggestedFilename) {
            (fetches.destinationCancelled(download)?.owner ?? self).relinquish(download)
            completionHandler(nil)
            return ask()
        }
        if let entry = fetches.entry(for: download), entry.waitsToFly {
            entry.waitsToFly = false
            launchFlight(for: download)
        }
        let asked = Browser.takeName(&namedDownloads, asked: download.originalRequest?.url, answered: response.url)
        let chosen = fetches.destination(for: download)
        let name = DownloadNames.clean(asked ?? suggestedFilename)
        let folders = asked.map(Browser.downloadFolders) ?? []
        let isPrivate = unlisted.contains(ObjectIdentifier(download))
        let entry = fetches.entry(for: download)
        entry?.asking = chosen == nil && prefs.asksWhereToSave
        var file = chosen ?? (folders.isEmpty || prefs.asksWhereToSave ? whereToSave(name, isPrivate: isPrivate) : saveInside(folders, name))
        // A downloads folder Search can't write to — gone, read-only, or one
        // macOS keeps it out of (Privacy & Security › Files and Folders) —
        // failed as "Cannot create file" at zero KB. Asked where instead, as
        // with Ask where to save on: a folder picked there is one it may use.
        var askedInstead = false
        if chosen == nil, !prefs.asksWhereToSave, let to = file, !(Browser.checksFolderForTest ?? Browser.canWrite)(to.deletingLastPathComponent()) {
            entry?.asking = true
            file = askWhere(name, in: downloadsFolder)
            askedInstead = true
            if let file { keepDownloadsFolder(file.deletingLastPathComponent(), for: to.deletingLastPathComponent()) }
        }
        let held = entry?.asking == true
        entry?.asking = false
        guard let file else {
            forgetAsked(download.originalRequest?.url)
            LittleWindow.fileEnded(download, saved: nil)
            if let ended = fetches.destinationCancelled(download) {
                ended.owner.relinquish(download)
            } else {
                relinquish(download)
                // Failed while the question was up: called off, not failed.
                if held, let entry { fetches.removeStopped(entry) }
            }
            completionHandler(nil)
            return
        }
        // Failed while the question was up: WebKit waits a minute for the
        // answer at most. Asked for again, to the place picked (#1749).
        if held, let entry, entry.state == .failed {
            completionHandler(nil)
            guard !isPrivate, entry.canRetry else { return }
            entry.destination = file
            entry.retryName = file.lastPathComponent
            DispatchQueue.main.async { self.retryDownload(entry, after: download) }
            return
        }
        LittleWindow.fileGoes(download, to: file)
        fetches.going(download, to: file, cancel: finderCancellation(for: download))
        // A retry is numbered afresh from the name asked for, or the one you
        // gave it: never from "report 2.pdf", whose own " 2" is not its name.
        if chosen == nil { fetches.entry(for: download)?.retryName = prefs.asksWhereToSave || askedInstead ? file.lastPathComponent : name }
        if chosen == nil { fetches.entry(for: download)?.inDefaultFolder = !prefs.asksWhereToSave && !askedInstead }
        if held { entry?.answered = Date() }
        completionHandler(file)
        announce("Downloading \(file.lastPathComponent)", about: Browser.fetching(file))
    }

    /// The name an extension asked for is kept under the address it asked
    /// for, and a redirect answers from another: the asked one goes first.
    static func takeName(_ named: inout [URL: String], asked: URL?, answered: URL?) -> String? {
        asked.flatMap { named.removeValue(forKey: $0) } ?? answered.flatMap { named.removeValue(forKey: $0) }
    }

    /// A download given up for good: what an extension asked of it goes too,
    /// or your own from the same address would be taken for the extension's.
    /// For a file made in the extension that address is the whole file.
    private func forgetAsked(_ address: URL?) {
        guard let address else { return }
        namedDownloads[address] = nil
        if #available(macOS 15.4, *) { Extensions.of(profileID).askedDownloads[address] = nil }
    }

    func downloadDidFinish(_ download: WKDownload) {
        let entry = fetches.entry(for: download)
        let source = download.originalRequest?.url ?? entry?.request?.url
        let file = download.progress.fileURL ?? entry?.destination
        let listed = !unlisted.contains(ObjectIdentifier(download))
        let ended = fetches.finish(download, file: file)
        (ended?.owner ?? self).relinquish(download)
        guard ended != nil else { return }
        LittleWindow.fileEnded(download, saved: file)
        guard let file else {
            announce("Download finished")
            return
        }
        // A private tab's, or one History was cleared under, says only that
        // Lun downloaded it.
        let named = listed && entry?.addressForgotten != true
        Browser.markDownloaded(file, from: named ? source : nil, on: named ? entry?.page : nil)
        guard listed else {
            announce("Saved \(file.lastPathComponent)", about: Browser.fetching(file))
            return
        }
        if #available(macOS 15.4, *), let asked = source,
           let id = Extensions.of(profileID).askedDownloads.removeValue(forKey: asked) {
            Extensions.of(profileID).ownDownloads[id, default: []].insert(file.path)
        }
        saved(file, from: source, keepsAddress: entry?.addressForgotten != true, number: entry?.number)
    }

    /// The download button in the bar WebKit draws over a PDF. WebKit has the
    /// file already and hands it over whole — to a delegate that answers
    /// this name, outside the public framework, and to nobody otherwise: the
    /// button did nothing at all.
    @objc(_webView:saveDataToFile:suggestedFilename:mimeType:originatingURL:)
    func webView(
        _ webView: WKWebView,
        saveDataToFile data: Data?,
        suggestedFilename: String?,
        mimeType: String?,
        originatingURL: URL?
    ) {
        // A private page's file is named once and listed nowhere, as in
        // `downloadDidFinish`: the list is written to disk and outlives it.
        let kept = webView.configuration.websiteDataStore.isPersistent && anyTab(for: webView)?.shy != true
        guard let data, let file = whereToSave(DownloadNames.clean(suggestedFilename), isPrivate: !kept) else { return }
        do {
            try data.write(to: file)
            Browser.markDownloaded(file, from: kept ? originatingURL : nil)
            if kept {
                saved(file, from: originatingURL)
            } else {
                announce("Saved \(file.lastPathComponent)")
            }
        } catch {
            announce("Download failed")
        }
    }

    /// A page's own print(): the Print… item in a page's own menu, or ⌘P in
    /// an editor that keeps the key for itself (the page has it first, see
    /// `pageFirst`). WebKit hands it to a delegate that answers this name,
    /// outside the public framework, and to nobody otherwise: the button did
    /// nothing at all, and neither did ⌘P.
    ///
    /// The page waits while the sheet is up, as it does in Safari: WebKit
    /// holds its script until `done`, and draws the pages meanwhile. Only the
    /// tab in front of the window you are in may ask, one sheet at a time: a
    /// tab behind, or another window's, is answered with nothing, as Safari
    /// does. And a site that asks again each time the sheet is cancelled
    /// asks no more after the second cancel within ten seconds, until the
    /// tab goes to another site (see PrintSheet).
    @objc(_webView:printFrame:pdfFirstPageSize:completionHandler:)
    func webView(
        _ webView: WKWebView,
        printFrame frame: NSObject,
        pdfFirstPageSize: CGSize,
        completionHandler done: @escaping () -> Void
    ) {
        guard let window = webView.window, window.isKeyWindow, window.attachedSheet == nil,
              let tab = anyTab(for: webView), tab.id == activeID, !tab.isBlank,
              PrintSheet.allows(tab)
        else { done(); return }
        let sheet = PrintSheet(tab) { done() }
        Browser.printing(webView, frame: frame).runModal(
            for: window, delegate: sheet,
            didRun: #selector(PrintSheet.printOperationDidRun(_:success:contextInfo:)),
            contextInfo: Unmanaged.passRetained(sheet).toOpaque()
        )
    }

    /// Where a file goes: the downloads folder, or wherever you say when
    /// Settings says to ask. Nil when the question was cancelled. The name
    /// comes from the page, so it is cleaned first (DownloadNames.clean):
    /// never a path out of the folder. The question opens where the last file
    /// was saved, and a folder picked from a private window isn't remembered.
    private func whereToSave(_ name: String, isPrivate: Bool) -> URL? {
        let downloads = downloadsFolder
        guard prefs.asksWhereToSave else { return DownloadNames.free(name, in: downloads) }
        guard let file = askWhere(name, in: prefs.panelFolder(for: downloads)) else { return nil }
        if !isPrivate { prefs.savedLast(in: file.deletingLastPathComponent(), for: downloads) }
        return file
    }

    /// Tests stand in for macOS's Files and Folders privacy, under which
    /// Search's own check passes while WebKit's write fails (idea 1324), and
    /// for the save panel's answer: no panel comes up in a test.
    static var checksFolderForTest: ((URL) -> Bool)?
    /// Downloads refused while the question after a refusal is up.
    private static var waitingAfterRefusal: [(Browser, FetchEntry)]?
    static var picksForTest: ((String, URL) -> URL?)?

    /// The save panel, opened at `folder`. Nil when cancelled.
    private func askWhere(_ name: String, in folder: URL) -> URL? {
        if let pick = Browser.picksForTest { return pick(name, folder) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = folder
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let file = panel.url else { return nil }
        return Browser.makingWay(for: file)
    }

    /// Where a download goes when the name picked in the save panel is a
    /// file's already: the panel asked, and Replace was the answer. WebKit
    /// writes over nothing, so the download failed at once, and trying it
    /// again saved "Photo 1 2.jpg" beside the file meant to be replaced. The
    /// old file goes to the Trash first, where it can still be found; if it
    /// won't go, the new one takes a free name beside it instead of failing.
    /// So it does beside a file still coming in: that one is another
    /// download's, half-written, and is never thrown away under it.
    static func makingWay(
        for file: URL,
        remove: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> URL {
        if !DownloadNames.isClaimed(file) {
            guard DownloadNames.exists(file) else { return file }
            try? remove(file)
            if !DownloadNames.exists(file) { return file }
        }
        return DownloadNames.free(file.lastPathComponent, in: file.deletingLastPathComponent())
    }

    /// The folders in a name an extension asked for ("photos/2026/a.jpg"),
    /// as Chrome's downloads.download makes them inside Downloads. Nothing
    /// that could climb out: an absolute path, "..", "." or an empty part
    /// leaves no folders, and the file lands in Downloads itself.
    nonisolated static func downloadFolders(_ name: String) -> [String] {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count > 1, !name.hasPrefix("/"), !name.hasPrefix("~") else { return [] }
        let folders = Array(parts.dropLast())
        guard folders.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains(":") }) else { return [] }
        return folders.map(DownloadNames.clean)
    }

    /// In those folders under Downloads, made if missing; Downloads itself
    /// if they can't be.
    private func saveInside(_ folders: [String], _ name: String) -> URL? {
        let folder = folders.reduce(downloadsFolder) { $0.appendingPathComponent($1, isDirectory: true) }
        guard folder.standardizedFileURL.path.hasPrefix(downloadsFolder.standardizedFileURL.path + "/"),
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil
        else { return DownloadNames.free(name, in: downloadsFolder) }
        return DownloadNames.free(name, in: folder)
    }

    /// A file a page gave — a download, the PDF bar's, Save Page As… — marked
    /// as Safari marks one: downloaded from the web, by Lun, from `source` on
    /// `page`, which Get Info shows as Where from. WebKit's own mark on a
    /// download names no app, and macOS asked about a file "created by the
    /// app (null)". What the file is marked with already is added to, never
    /// taken off. A private page's file is given no address: the mark
    /// outlives the tab.
    nonisolated static func markDownloaded(_ file: URL, from source: URL? = nil, on page: URL? = nil) {
        var file = file
        let source = Keep.address(of: source), page = Keep.address(of: page)
        var values = URLResourceValues()
        values.quarantineProperties = ((try? file.resourceValues(forKeys: [.quarantinePropertiesKey]))?.quarantineProperties ?? [:])
            .merging(downloadMark(from: source, on: page)) { _, ours in ours }
        try? file.setResourceValues(values)
        // macOS keeps the name in a list of its own and leaves the mark's
        // field for it empty. Written there too, as Safari's is, the file
        // still says who downloaded it once that list has been emptied.
        var mark = [UInt8](repeating: 0, count: 512)
        let size = getxattr(file.path, quarantine, &mark, mark.count, 0, 0)
        var fields = size > 0 ? String(decoding: mark[..<size], as: UTF8.self).components(separatedBy: ";") : []
        if fields.count > 2, fields[2].isEmpty {
            fields[2] = "Lun"
            let named = Array(fields.joined(separator: ";").utf8)
            setxattr(file.path, quarantine, named, named.count, 0, 0)
        }
        let from = [source, page].compactMap { $0 }
        guard !from.isEmpty, let list = try? PropertyListSerialization.data(fromPropertyList: from, format: .binary, options: 0)
        else { return }
        _ = list.withUnsafeBytes { setxattr(file.path, whereFrom, $0.baseAddress, list.count, 0, 0) }
    }

    /// What Lun says of a file in its mark. macOS 26 stores neither address
    /// from it, and Where from is what says them there.
    nonisolated static func downloadMark(from source: String?, on page: String?) -> [String: Any] {
        var mark: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Lun",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
        ]
        mark[kLSQuarantineAgentBundleIdentifierKey as String] = Bundle.main.bundleIdentifier
        mark[kLSQuarantineDataURLKey as String] = source.flatMap(URL.init(string:))
        mark[kLSQuarantineOriginURLKey as String] = page.flatMap(URL.init(string:))
        return mark
    }

    nonisolated static let quarantine = "com.apple.quarantine"
    /// Where Spotlight and Get Info read a file's "Where from".
    nonisolated static let whereFrom = "com.apple.metadata:kMDItemWhereFroms"

    /// What a download's lines are about: "Saved report.pdf" in the place
    /// of its own "Downloading …", another file's after it.
    private nonisolated static func fetching(_ file: URL) -> String { "download " + file.lastPathComponent }

    private func saved(_ file: URL, from source: URL?, keepsAddress: Bool = true, number: Int? = nil) {
        loot.add(Keep(name: file.lastPathComponent, from: source?.host() ?? "", path: file.path, date: Date(),
                      address: keepsAddress ? Keep.address(of: source) : nil, number: number))
        announce("Saved \(file.lastPathComponent)", file: file, about: Browser.fetching(file))
    }

    func download(
        _ download: WKDownload,
        didFailWithError error: Error,
        resumeData: Data?
    ) {
        let entry = fetches.entry(for: download)
        // A private one has no row to go on in.
        let listed = !unlisted.contains(ObjectIdentifier(download))
        guard let ended = fetches.fail(download, error: error, resumeData: resumeData) else { return }
        ended.owner.forgetName(download)
        ended.owner.relinquish(download)
        // The question where to save it is still up, and its answer decides.
        if let entry, listed, entry.asking, entry.canRetry { return }
        if let entry, listed, Browser.asksAgain(entry, error) {
            entry.answered = nil
            entry.goesOn = true
            DispatchQueue.main.async { self.retryDownload(entry, after: download) }
            return
        }
        // Only its name was taken, by a file put there since it was given
        // it: another name in the same folder, and nothing to ask (#1773).
        if let entry, !entry.tookAnotherName, entry.canRetry, let place = entry.destination,
           DownloadNames.wasTaken(place, received: entry.completedBytes, error) {
            entry.tookAnotherName = true
            DispatchQueue.main.async { self.retryDownload(entry, after: download) }
            return
        }
        LittleWindow.fileEnded(download, saved: nil)
        if let entry, Browser.movesAfterRefusal(entry, error) {
            entry.askedAfterRefusal = true
            entry.goesOn = true
            DispatchQueue.main.async { [weak self] in self?.moveAfterRefusal(entry) }
            return
        }
        if ended.announceFailure { announce("Download failed", about: entry?.destination.map(Browser.fetching)) }
    }

    /// A download whose server hung up while you were choosing where to save
    /// it (#1749). WebKit takes the first megabyte or so and leaves the rest
    /// until it has a place to write; a server that gives up on a line nobody
    /// reads closes it, and the download failed the moment the panel closed.
    /// Asked for once more, to the place picked, now that nothing holds it
    /// up. Not one that had got under way since: that is Resume's.
    static func asksAgain(_ entry: FetchEntry, _ error: Error) -> Bool {
        guard let answered = entry.answered, Date().timeIntervalSince(answered) < 30,
              entry.completedBytes < 16 << 20, entry.canRetry else { return false }
        let error = error as NSError
        return error.domain == NSURLErrorDomain
            && [NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut].contains(error.code)
    }

    /// A download the downloads folder refused before a byte was written
    /// (idea 1324): macOS can keep WebKit out of Downloads — "Don't Allow"
    /// at its prompt — though the check before it passed, and every download
    /// then failed at once with "Cannot create file". Asked where instead,
    /// once, as idea 860 meant to.
    static func movesAfterRefusal(_ entry: FetchEntry, _ error: Error) -> Bool {
        entry.inDefaultFolder && !entry.askedAfterRefusal && entry.completedBytes == 0
            && entry.canRetry && FetchEntry.refusedByFolder(error)
    }

    /// Into the folder picked after a refusal, the same file name asked for;
    /// that folder is kept as the downloads folder, so the next ones go there
    /// and the others that failed with it follow without asking again.
    private func moveAfterRefusal(_ entry: FetchEntry) {
        guard entry.state == .failed, let refused = entry.destination?.deletingLastPathComponent() else { return }
        let target: URL
        if downloadsFolder.standardizedFileURL != refused.standardizedFileURL, Browser.canWrite(in: downloadsFolder) {
            // Refused together, they all come here at once, before any file
            // is made: each is given a name of its own.
            target = DownloadNames.free(entry.retryName, in: downloadsFolder)
        } else {
            // One question at a time: those that fail while it is up wait
            // for its answer, and follow the folder picked.
            if Browser.waitingAfterRefusal != nil {
                Browser.waitingAfterRefusal?.append((self, entry))
                return
            }
            Browser.waitingAfterRefusal = []
            let picked = askWhere(entry.retryName, in: downloadsFolder)
            let waiting = Browser.waitingAfterRefusal ?? []
            Browser.waitingAfterRefusal = nil
            guard let picked else {
                for (_, failed) in waiting + [(self, entry)] { failed.goesOn = false }
                announce("Download failed")
                return
            }
            keepDownloadsFolder(picked.deletingLastPathComponent(), for: refused)
            target = picked
            defer { for (browser, other) in waiting { browser.moveAfterRefusal(other) } }
        }
        entry.retryName = target.lastPathComponent
        guard let operation = fetches.beginRetry(entry, destination: { target }),
              let request = operation.request else { return }
        operation.webView.startDownload(using: request) { download in
            self.continueDownload(download, operation)
        }
    }

    /// The folder you picked in place of one that refused, kept where the
    /// refused one was set: the space's own, or Settings' downloads folder.
    private func keepDownloadsFolder(_ folder: URL, for refused: URL) {
        guard folder.standardizedFileURL != refused.standardizedFileURL,
              downloadsFolder.standardizedFileURL == refused.standardizedFileURL else { return }
        if prefs.usesSpaces, space.downloads != nil {
            setSpaceDownloads(space.id, to: folder)
        } else {
            prefs.downloads = folder
        }
    }

    /// Whether a file can be made in `folder`, made first if missing: tried
    /// for real with an empty file taken away at once, since a folder macOS
    /// keeps the app out of can look writable to every other question.
    nonisolated static func canWrite(in folder: URL) -> Bool {
        let files = FileManager.default
        try? files.createDirectory(at: folder, withIntermediateDirectories: true)
        let probe = folder.appendingPathComponent(".search-\(UUID().uuidString)")
        guard files.createFile(atPath: probe.path, contents: nil) else { return false }
        try? files.removeItem(at: probe)
        return true
    }
}

/// What a page's print() is waiting on: told when the sheet has gone,
/// printed or cancelled, so WebKit can let the page's script go on. The
/// sheet's context keeps it alive until then.
@MainActor
final class PrintSheet: NSObject {
    private let done: () -> Void
    private let tab: Tab.ID
    private let site: String?

    init(_ tab: Tab, _ done: @escaping () -> Void) {
        self.tab = tab.id
        self.site = PrintSheet.site(of: tab)
        self.done = done
    }

    /// The sheets a page's print() had cancelled, by tab, on the site it
    /// was on: its origin, not its address, which the page itself can
    /// change with history.pushState between two print()s. Two cancels
    /// within ten seconds and the site asks no more, until the tab goes to
    /// another site or closes.
    private struct Cancels {
        var site: String?
        var when: [Date] = []
        var blocked = false
    }
    private static var cancelled: [Tab.ID: Cancels] = [:]

    private static func site(of tab: Tab) -> String? {
        guard let page = tab.committed else { return nil }
        return "\(page.scheme ?? "")://\(page.host() ?? ""):\(page.port.map(String.init) ?? "")"
    }

    /// Whether this tab's site may bring the sheet up again.
    static func allows(_ tab: Tab) -> Bool {
        guard let seen = cancelled[tab.id], seen.site == site(of: tab) else {
            cancelled[tab.id] = nil
            return true
        }
        return !seen.blocked
    }

    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if let contextInfo { Unmanaged<PrintSheet>.fromOpaque(contextInfo).release() }
        if !success {
            var seen = PrintSheet.cancelled[tab].flatMap { $0.site == site ? $0 : nil } ?? Cancels(site: site)
            let now = Date()
            seen.when = seen.when.filter { now.timeIntervalSince($0) < 10 } + [now]
            if seen.when.count >= 2 { seen.blocked = true }
            PrintSheet.cancelled[tab] = seen
        }
        done()
    }
}

// MARK: - Search's own pages, in tabs (see InternalPages.swift)

extension Browser {
    /// The tab in this window's row showing that kind of page, if any.
    func pageTab(_ kind: InternalPage.Kind) -> Tab? {
        tabs.first { $0.page?.kind == kind }
    }

    /// ⌘, ⌘Y ⇧⌘J and the menus: the page's tab, brought forward if it is
    /// open, made otherwise. An empty tab in front becomes the page rather
    /// than being left behind it; a private one doesn't — these pages are
    /// never private, as Chrome's settings never open in an incognito
    /// window — and the page opens beside it.
    @discardableResult
    func show(_ page: InternalPage) -> Tab {
        // A pop-up window holds its one page: Search's own open beside it.
        // A private window holds private tabs alone: they open behind it.
        if websitePopup || isPrivate { return tabDestination.show(page) }
        if page.kind == .settings, let detail = page.detail, let section = SettingsPanel.Page.named( detail) {
            settingsPage = section
        }
        if page.kind == .passwords { relist() }
        if page.kind == .history, pageTab(.history) == nil { recallMode = .history }
        let tab: Tab
        if let open = pageTab(page.kind) {
            tab = open
            // Asked for another section, or another browser to bring
            // things from: the open tab moves there, without a step back.
            if page.detail != nil, open.page != page {
                open.show(page, stepping: false)
                objectWillChange.send()
            }
        } else {
            if let blank = active, blank.isBlank, !blank.shy, !blank.bench, blank.pin == nil,
               blank.draft.isEmpty, typed.isEmpty {
                tab = blank
            } else {
                tab = Tab(configuration: Web.configuration(space: spaceID))
                prepare(tab)
                tabs.insert(tab, at: placeForNew())
            }
            tab.show(page)
        }
        if launching { dismiss() }
        summoning = false
        editing = false
        typed = ""
        if activeID != tab.id { select(tab) }
        writeSessionSoon()
        return tab
    }

    /// From one of these pages to another — Settings' "Passwords…", Bring
    /// Things Over's "Show bookmarks": the same tab goes there, and Back
    /// comes back, as a link would. Unless that page is already open in a
    /// tab of its own, which is then the one shown.
    func lead(to page: InternalPage) {
        guard let here = active, here.page != nil, pageTab(page.kind) == nil else {
            show(page)
            return
        }
        if page.kind == .settings, let detail = page.detail, let section = SettingsPanel.Page.named( detail) {
            settingsPage = section
        }
        // As show(_:) does: the list read before the page is drawn.
        if page.kind == .passwords { relist() }
        here.show(page)
        writeSessionSoon()
    }

    /// The page's tab closed, as ⌘W would close it. For the bench, and the
    /// last few callers that put a panel away.
    func putAway(_ kind: InternalPage.Kind) {
        guard let tab = pageTab(kind) else { return }
        close(tab)
    }

    /// Settings moved to another of its sections: the tab's address says
    /// so, and comes back there after a relaunch.
    func settingsMoved(to section: SettingsPanel.Page) {
        guard let tab = pageTab(.settings), tab.page?.detail != section.rawValue else { return }
        tab.show(InternalPage(.settings, section.rawValue), stepping: false)
        writeSessionSoon()
    }
}
