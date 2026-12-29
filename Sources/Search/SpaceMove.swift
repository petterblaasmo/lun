import AppKit

// Move to Profile, in a space's menu (#1958): a space with sign-ins of its
// own, given to another profile, or to a new one made from it.
//
// Nothing of it is copied or moved on the disk. Its tabs, pins, folders,
// history, cookies and proxy are all kept under the space's own id, and only
// `Space.profile` in spaces.json says whose it is. So the move is that one
// write, and the rest here is about what stands around it.
//
// THE ORDER, so that Lun ending between any two writes leaves every space in
// a listed profile, with the sign-ins it had:
//   1. The lists are copied (Backups.beforeMove), and it is noted that the
//      space leaves its profile (SpaceTrail). Not done, nothing is done.
//   2. Its tabs, from every window, are written to its own file, and only
//      then are they let go of in windows.json.
//   3. `writes`: the space that becomes the old profile's home is told it has
//      its own store, where nothing said so; the profiles, with the old one's
//      home and a new profile; the spaces; and, moving back, the profiles.
//   4. What closed there, copied to the new profile before it goes from the
//      old one.
// A new profile is thus on the list a moment before it has a space. Left so
// by a crash it holds nothing, and the next launch leaves it out (`finished`).
//
// SYNC. A space that leaves a profile's list looks deleted to the other Macs,
// which would delete theirs, sign-ins and history with it. Only Personal goes
// to iCloud; the folder sync takes every profile. So while either is on, no
// space leaves or enters a list it syncs (`refusal`). Nor does one that has
// ever synced, though it is off now: the others have it still, and an older
// Lun on these files would send the deletion. What is left is a Mac copied to
// another before either synced: there neither sync, turned on later, says a
// space is deleted that has moved out of its profile, wherever it is by then,
// nor takes it in a second time (SpaceTrail, ICloudMerge.carrying,
// SyncItems.living).

@MainActor
enum SpaceMove {
    // MARK: - whether it can

    /// Why a space can't go where it was asked to.
    enum Refusal: Equatable {
        /// The profile's only one.
        case last
        case iCloud, folder
        /// Another device may have it, though no sync is on now.
        case synced

        var line: String {
            switch self {
            case .last: "A profile keeps at least one space"
            case .iCloud: "Not while Sync with iCloud is on"
            case .folder: "Not while syncing Macs through a folder"
            case .synced: "Not once it has synced with your other devices"
            }
        }
    }

    /// `target` nil: a new profile, which no sync has. Pure, for the tests.
    nonisolated static func refusal(from source: UUID, to target: UUID?, spaces: Int, iCloud: Bool, folder: Bool,
                                    synced: @autoclosure () -> Bool) -> Refusal? {
        if folder { return .folder }
        if iCloud, source == Profile.personalID || target == Profile.personalID { return .iCloud }
        if synced() { return .synced }
        return spaces > 1 ? nil : .last
    }

    /// `leaving` a profile that goes with it (undo): then it may be the last.
    private static func refusal(of id: UUID, from source: UUID, to target: UUID?, leaving: Bool = false) -> Refusal? {
        // On is on, though it waits, for a build that can or for a disk.
        let folder = Sync.shared.on || Store.settings.string(forKey: Sync.folderKey)?.isEmpty == false
        return refusal(from: source, to: target, spaces: leaving ? 2 : Spaces.read(profile: source).count,
                       iCloud: ICloudSync.shared.on, folder: folder,
                       synced: SpaceTrail.knows(id, in: [source, target].compactMap { $0 }))
    }

    // MARK: - the lists, write by write

    struct Lists: Equatable {
        var profiles: [Profile]
        var spaces: [Space]

        /// As they are now, each profile's spaces in the order it shows them.
        @MainActor static var now: Lists {
            let profiles = Profiles.shared.list, listed = Set(profiles.map(\.id))
            return Lists(profiles: profiles,
                         spaces: profiles.flatMap { Spaces.read(profile: $0.id) } + Spaces.read().filter { !listed.contains($0.profileID) })
        }
    }

    /// The lists after each write of a move, the first to the last: each is
    /// the one before with one file changed. `place`: among the target's
    /// spaces, or last. `homeAgain`: it was the target's home, and is again.
    /// `dropping`: the profile it leaves was made for it, and goes.
    nonisolated static func writes(moving id: UUID, to target: Profile, place: Int? = nil, homeAgain: Bool = false,
                                   dropping: Bool = false, from start: Lists) -> [Lists] {
        guard var space = start.spaces.first(where: { $0.id == id }) else { return [] }
        let source = space.profileID
        var now = start, out: [Lists] = []
        func wrote() { if now != out.last ?? start { out.append(now) } }

        // Its home gone, the next one is: as deleteSpace has it.
        if !dropping, let at = now.profiles.firstIndex(where: { $0.id == source && $0.home == id }),
           let next = now.spaces.firstIndex(where: { $0.profileID == source && $0.id != id }) {
            // Said before it is the home: a home nothing is said of shares
            // its profile's store (Spaces.ownsStore).
            if now.spaces[next].sharesSignIns == nil, !now.spaces[next].isFirst {
                now.spaces[next].sharesSignIns = false
                wrote()
            }
            now.profiles[at].home = now.spaces[next].id
        }
        if !now.profiles.contains(where: { $0.id == target.id }) { now.profiles.append(target) }
        wrote()

        space.profile = target.isPersonal ? nil : target.id
        space.sharesSignIns = false
        now.spaces.removeAll { $0.id == id }
        let there = now.spaces.indices.filter { now.spaces[$0].profileID == target.id }
        now.spaces.insert(space, at: place.flatMap { there.indices.contains($0) ? there[$0] : nil } ?? there.last.map { $0 + 1 } ?? now.spaces.count)
        wrote()

        if homeAgain, let at = now.profiles.firstIndex(where: { $0.id == target.id }) { now.profiles[at].home = id }
        if dropping { now.profiles.removeAll { $0.id == source } }
        wrote()
        return out
    }

    /// The profiles as a launch finds them, without one a move cut short left
    /// (see the order above): it has no space, holds nothing, and its home is
    /// a space of another profile. That last never happens otherwise, so a
    /// spaces.json that didn't read takes no profile off the list.
    nonisolated static func finished(_ profiles: [Profile], spaces: [Space], holds: (UUID) -> Bool) -> [Profile] {
        profiles.filter { profile in
            profile.isPersonal || spaces.contains { $0.profileID == profile.id }
                || !spaces.contains { $0.id == profile.home } || holds(profile.id)
        }
    }

    /// Whether anything of a profile's own is on the disk.
    nonisolated static func holds(_ id: UUID) -> Bool {
        ["bookmarks", "history", "archive"].contains {
            FileManager.default.fileExists(atPath: Store.file("\($0)-\(id.uuidString).json").path)
        }
    }

    // MARK: - asked for

    /// The space menu's “Move to Profile”, or nil for a space signed in with
    /// others: its sign-ins aren't its to take.
    static func choices(for space: Space, in browser: Browser) -> [Choice]? {
        guard Spaces.ownsStore(space.id), !browser.isPrivate, !browser.isPopup else { return nil }
        let source = browser.profileID
        if let refused = refusal(of: space.id, from: source, to: nil) { return [.no(refused.line)] }
        var out: [Choice] = []
        var said: Refusal?
        for profile in Profiles.shared.list where profile.id != source {
            let refused = refusal(of: space.id, from: source, to: profile.id)
            said = said ?? refused
            out.append(refused == nil ? .to(profile) : .no(profile.name))
        }
        if let said { out.append(.no(said.line)) }
        return out + [.new]
    }

    enum Choice: Equatable {
        case to(Profile), new
        /// Shown, and not to be chosen.
        case no(String)
    }

    /// Chosen in the menu: what comes along and what stays is said, and asked.
    static func ask(_ space: Space, to target: Profile?, in browser: Browser) {
        let source = Profiles.shared.profile(browser.profileID)
        let tabs = pages(of: space.id)
        var waiting = tabs.count, unsaved = false
        func question() {
            let detail = detail(from: source.name, to: target?.name, pins: browser.prefs.showsSharedPins && !Pins.shared(source.id).isEmpty,
                                unsaved: unsaved, privately: tabs.contains(where: \.shy))
            if let target {
                Ask.sure("Move “\(space.name)” to “\(target.name)”?", detail: detail, confirm: "Move", destructive: false) {
                    move(space.id, to: target, in: browser)
                }
            } else {
                Ask.name("New Profile from “\(space.name)”", detail: detail, placeholder: space.name, initial: space.name, confirm: "Move") { name in
                    move(space.id, to: Profile(id: UUID(), name: name, home: space.id), in: browser)
                }
            }
        }
        guard waiting > 0 else { return question() }
        for tab in tabs {
            tab.unsaved(onPage: true) { typed in
                unsaved = unsaved || typed
                waiting -= 1
                if waiting == 0 { question() }
            }
        }
    }

    /// `target` nil: a new profile.
    nonisolated static func detail(from source: String, to target: String?, pins: Bool, unsaved: Bool, privately: Bool) -> String {
        var out = "Its tabs, pins, sign-ins and history come along, and its pages reload. "
        let stay = pins ? "Bookmarks and the pins every space shows stay" : "Bookmarks stay"
        out += stay + " in “\(source)”, and "
        out += target.map { "it uses the extensions in “\($0)”." } ?? "the new profile starts without extensions."
        if unsaved { out += " A page in it has unsaved form entries, which may be lost." }
        if privately { out += " Private tabs in it close." }
        return out
    }

    /// Every page of a space, in whichever window.
    private static func pages(of id: UUID) -> [Tab] {
        Browsers.all.filter { !$0.isPopup && !$0.isPrivate }.flatMap { browser in
            browser.spaceID == id ? browser.tabs : browser.parked[id]?.tabs ?? []
        } + littles(of: id).map(\.tab)
    }

    private static func littles(of id: UUID) -> [LittleWindow] {
        LittleWindow.all.filter { !$0.tab.shy && Spaces.owner(of: $0.tab.store) == id }
    }

    // MARK: - done

    /// A move just made, for Undo.
    struct Done {
        let id = UUID(), at = Date()
        let space: UUID
        let source: Profile, target: Profile
        /// Its place among the old profile's spaces, and whether it was the home.
        let place: Int, wasHome: Bool
        /// The profile was made for it.
        let made: Bool
    }
    private(set) static var last: Done?

    static func forget() { last = nil }

    @discardableResult
    static func move(_ id: UUID, to target: Profile, in browser: Browser) -> Bool {
        let source = Profiles.shared.profile(browser.profileID), listed = Spaces.read(profile: source.id)
        let made = !Profiles.shared.list.contains { $0.id == target.id }
        guard target.id != source.id, Spaces.ownsStore(id), let place = listed.firstIndex(where: { $0.id == id }) else { return false }
        // Asked again: sync may have come on while the question was up.
        if let refused = refusal(of: id, from: source.id, to: made ? nil : target.id) {
            browser.announce("“\(listed[place].name)” wasn't moved. \(refused.line)")
            return false
        }
        let writes = writes(moving: id, to: target, from: .now)
        guard let shown = carry(id, from: source, to: target, writes: writes, in: browser) else { return false }
        let done = Done(space: id, source: source, target: target, place: place, wasHome: source.home == id, made: made)
        last = done
        (Browser.lastMove, Browser.lastClose) = (nil, nil)
        Browser.planJustDone = true
        shown.announce("“\(listed[place].name)” moved to “\(target.name)”", plan: done.id)
        return true
    }

    /// Whether Undo takes the last move back: for as long as a plan's
    /// (PlanUndo), in the window it went to, while the space is there still.
    static func canUndo(in browser: Browser) -> Bool {
        guard let done = last, -done.at.timeIntervalSinceNow < PlanUndo.kept, browser.profileID == done.target.id, browser.spaceID == done.space,
              Spaces.profile(of: done.space) == done.target.id, Profiles.shared.list.contains(where: { $0.id == done.source.id }) else { return false }
        // The one made for it goes, unless something else is in it by now:
        // another space keeps it, and anything besides keeps the space there.
        let alone = Spaces.listed(profile: done.target.id).count < 2
        if alone, !done.made || !isBare(done.target.id, but: done.space) { return false }
        return refusal(of: done.space, from: done.target.id, to: done.source.id, leaving: alone) == nil
    }

    static func undo(in browser: Browser) {
        guard canUndo(in: browser), let done = last else { return }
        last = nil
        Browser.planJustDone = false
        let dropping = Spaces.read(profile: done.target.id).count < 2
        let writes = writes(moving: done.space, to: done.source, place: done.place, homeAgain: done.wasHome, dropping: dropping, from: .now)
        guard let shown = carry(done.space, from: done.target, to: done.source, writes: writes, dropping: dropping, in: browser) else { return }
        shown.announce("“\(shown.space.name)” is back in “\(Profiles.shared.profile(done.source.id).name)”")
    }

    /// Nothing in a profile of its own but one space.
    private static func isBare(_ id: UUID, but space: UUID) -> Bool {
        guard Profiles.bookmarks(id).roots.isEmpty, Pins.shared(id).isEmpty, Profiles.history(id).everything().isEmpty,
              Archive.of(id).tabs.allSatisfy({ $0.space == space }),
              !DeletedSpaces.shared.all.contains(where: { $0.profile == id }) else { return false }
        if #available(macOS 15.4, *) { return Extensions.of(id).installed.isEmpty }
        return true
    }

    /// The move itself, one way or the other. The window that shows the
    /// space then, or nil when nothing was changed.
    private static func carry(_ id: UUID, from source: Profile, to target: Profile, writes: [Lists], dropping: Bool = false,
                              in browser: Browser) -> Browser? {
        let start = Lists.now
        guard let space = start.spaces.first(where: { $0.id == id }), !writes.isEmpty else { return nil }
        var closed: [(window: Browser, ghosts: [Browser.Ghost])] = []
        func failed() -> Browser? {
            SpaceTrail.back(id, in: source.id)
            for (window, ghosts) in closed { window.take(closed: ghosts) }
            browser.announce("“\(space.name)” wasn't moved: the change couldn't be saved")
            return nil
        }
        // Last time's other windows may hold tabs of it.
        Browsers.restoreOnce()
        guard landed("spaces.json"), landed("profiles.json"), Backups.own.beforeMove() else { return failed() }
        // A profile that goes with its space has no sync to mistake it.
        if !dropping { SpaceTrail.leaves(id, source.id) }
        guard landed(SpaceTrail.name) else { return failed() }

        // Its tabs, from every window, as one row, on disk under its own id.
        let windows = Browsers.saved.filter { $0.profileID == source.id }
        for popup in Browsers.all where popup.isPopup && popup.spaceID == id { popup.window?.close() }
        for window in windows where window.spaceID == id { window.writeSession(now: true) }
        var row = DeletedSpace.joined(DeletedSpace.rows(of: space, asked: browser), pins: Pins.defs(id))
        // A link's small window has a page of the space's too, in no row.
        for little in littles(of: id) where !little.lifted && !little.tab.popup {
            row.tabs += browser.session([little.tab], active: nil).tabs
        }
        // A file that didn't read and is there still is never written over
        // (Store.held), so the row would be nowhere: no window lets go of it.
        guard landed(Session.place(id).lastPathComponent) else { return failed() }
        closed = windows.map { ($0, $0.giveUp(closedIn: id)) }
        if !dropping {
            for window in windows {
                if window.spaceID == id, let next = window.spaces.first(where: { $0.id != id }) { window.enter(next.id) }
                window.forget(space: id)
            }
        }
        Session.write(now: true, space: id, row)
        guard landed(Session.place(id).lastPathComponent) else {
            // Kept in memory until there is room, and read from there.
            if !dropping { browser.enter(id) }
            return failed()
        }
        Browsers.save(now: true)
        ClosedWindows.shared.lend(space: id, of: source.id, to: target.id)

        var was = start
        for lists in writes {
            if lists.profiles != was.profiles { Profiles.shared.adopt(lists.profiles) }
            if lists.spaces != was.spaces { Spaces.write(lists.spaces) }
            was = lists
            guard landed("spaces.json"), landed("profiles.json") else {
                Spaces.write(start.spaces)
                Profiles.shared.adopt(start.profiles)
                ClosedWindows.shared.takeOut(space: id, of: target.id)
                if !dropping { browser.enter(id) }
                return failed()
            }
        }
        // Done. Only now does anything close for good, or stop writing.
        SpaceTrail.back(id, in: target.id)
        for little in littles(of: id) { little.leave() }
        if dropping { for window in windows { window.standDown() } }
        ClosedWindows.shared.takeOut(space: id, of: source.id)
        Archive.move(space: id, from: source.id, to: target.id)
        Store.settings.set(id.uuidString, forKey: "space.current.\(target.id.uuidString)")

        let shown = window(of: target.id, taking: id, row, from: browser)
        shown.enter(id)
        shown.take(closed: closed.flatMap(\.ghosts))
        if dropping {
            // The one with its files last: another would be given them, and
            // write its own row over the one just moved.
            for window in windows.sorted(by: { !$0.usesFiles && $1.usesFiles }) { Browsers.discard(window) }
            OneWindow.tidy()
            Profiles.shared.sweep(source.id)
        }
        return shown
    }

    /// On disk, and not only in this run (Store.held, a full disk).
    private static func landed(_ name: String) -> Bool {
        let file = Store.file(name)
        return !Store.held(file) && Disk.waiting(for: file) == nil
    }

    /// The target's window, brought as choosing the profile brings it, with
    /// the row where that window reads its rows.
    private static func window(of target: UUID, taking id: UUID, _ row: Session.Shape, from browser: Browser) -> Browser {
        let holder = Browsers.all.first { $0.profileID == target && $0.usesFiles && !$0.isPopup }
        guard let holder else { return Browsers.open(profile: target) }
        let shown: Browser
        if OneWindow.on, holder.isOpen || holder.tucked {
            shown = Browsers.join(profile: target, from: browser)
        } else {
            Browsers.show(holder)
            shown = holder
        }
        if shown !== holder {
            // Written there before it goes from the file: twice, for a
            // moment, rather than not at all.
            shown.writeRow(id, row, now: true, held: true)
            Session.write(now: true, space: id, Session.Shape(tabs: [], active: 0))
        }
        return shown
    }
}

extension SpaceMenu {
    /// “Move to Profile”, or nil where the space can't be anyone's but its
    /// profile's.
    static func moving(_ here: Space, in browser: Browser) -> NSMenuItem? {
        guard let choices = SpaceMove.choices(for: here, in: browser) else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for choice in choices {
            switch choice {
            case .to(let profile): menu.addItem(item(profile.name) { SpaceMove.ask(here, to: profile, in: browser) })
            case .new:
                if menu.numberOfItems > 0 { menu.addItem(.separator()) }
                menu.addItem(item("New Profile from This Space…") { SpaceMove.ask(here, to: nil, in: browser) })
            case .no(let line):
                let said = NSMenuItem(title: line, action: nil, keyEquivalent: "")
                said.isEnabled = false
                menu.addItem(said)
            }
        }
        let holder = NSMenuItem(title: "Move to Profile", action: nil, keyEquivalent: "")
        holder.submenu = menu
        return holder
    }
}
