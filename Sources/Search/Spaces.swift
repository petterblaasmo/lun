import SwiftUI
import WebKit

// Spaces: separate sets of tabs in the one window, each with its own
// cookies and sign-ins, and a downloads folder of its own if you like.
//
// Off unless turned on in Settings › Tabs. Until then there is one space,
// the first, and nothing about it shows: its tabs are the session there
// has always been and its sites use the store there has always been, so
// turning spaces on signs nobody out.
//
// A space's sites live in its profile's WebKit store, or one of its own
// made by identifier; history and bookmarks are its profile's (see
// Profiles.swift), and so are the extensions. Passwords and settings are
// shared by every space. Switching swaps the row of tabs:
// the ones left behind are parked, still playing, and they sleep
// after half an hour as any tab does, pins included unless their site may
// send notifications (Sleep.swift). ⌃1–⌃9 switch, as in Arc.

struct Space: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    /// Which of `Spaces.colours` its icon wears, so a glance at the dot
    /// says which space this is. 0 is none, the grey every space had: the
    /// field dates from before icons, and every list from then reads 0.
    var colour: Int
    /// Its icon, one of `Spaces.icons`.
    var icon: String?
    /// Signed in wherever the first space is — the same cookies and
    /// sign-ins, only the tabs its own — rather than a store of its own.
    /// Chosen when it is made; nil, for a space from before the choice, is
    /// a store of its own.
    var sharesSignIns: Bool?
    /// Where this space's downloads go; nil for the folder in Settings.
    var downloads: String?
    /// The profile it belongs to (see Profiles.swift); nil for Personal,
    /// which every space from before profiles is in.
    var profile: UUID?
    /// Two or three colours in place of the one (see SpaceGradient.swift);
    /// nil, as every space from before has, for the colour alone. Its
    /// colour is kept beside it, and comes back when it is removed.
    var gradient: SpaceGradient? = nil
    /// How strongly its colour or gradient washes the chrome, as the step
    /// nearest its dial (see StrengthStep): what a Search from before the
    /// dial reads. Nil, as every space from before has, for Subtle.
    var strength: StrengthStep? = nil
    /// Its place on the dial (see SpaceStrength), when that is not exactly
    /// on its step; nil, as every space from before has, for the step's.
    /// Read through washStrength, which hears a step changed without it.
    var dial: SpaceStrength? = nil
    /// A colour of its own, "#RRGGBB" in sRGB, picked in the colour well
    /// rather than among Spaces.colours. `colour` is kept beside it as the
    /// nearest of those, so a Search from before has the space look about
    /// the same; the own colour stands only while that is so (see
    /// Space.own). Nil, as every space from before has, for none.
    var ownColour: String? = nil
    /// How much grain lies over its colour or gradient (see SpaceGrain);
    /// nil, as every space from before has, for none or for its
    /// gradient's switch. Read through washGrain.
    var grain: SpaceGrain? = nil
    /// Light, dark, or as the app is (see SpaceAppearance); nil, as every
    /// space from before has, for as the app is.
    var appearance: SpaceAppearance? = nil

    var profileID: UUID { profile ?? Profile.personalID }

    /// The first space: the session and the store there were before spaces.
    static let firstID = UUID(uuidString: "00000000-0000-0000-0000-000000000001") ?? UUID()
    var isFirst: Bool { id == Space.firstID }
    static func first() -> Space { Space(id: firstID, name: "Personal", colour: 0) }

    /// The icon it shows: its own, or a house for the first and a
    /// briefcase for any other that has none yet.
    var symbol: String { icon.flatMap { Spaces.icons.contains($0) ? $0 : nil } ?? (isFirst ? "house" : "briefcase") }

    /// Its colour, or nil for none — an index out of range from a newer
    /// Search included. With a gradient, the gradient's first colour.
    var tint: Color? {
        if let gradient, gradient.usable { return gradient.lead }
        if let own { let (r, g, b) = own.srgb; return Color(.sRGB, red: r, green: g, blue: b) }
        return colour > 0 && Spaces.colours.indices.contains(colour) ? Spaces.colours[colour] : nil
    }

    /// Its colour as its icon wears it while another space is on screen
    /// (SpaceMark), or nil for none.
    var resting: Color? {
        guard let tint, let c = NSColor(tint).usingColorSpace(.sRGB) else { return nil }
        let lab = OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
        let light = NSColor(Spaces.resting(lab, dark: false)), dark = NSColor(Spaces.resting(lab, dark: true))
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
        })
    }
}

enum Spaces {
    /// A handful, picked to read on the light ground and the dark one
    /// alike. The first stands for none and is never drawn.
    static let colours: [Color] = [
        Color(red: 0.45, green: 0.47, blue: 0.52), // none
        Color(red: 0.26, green: 0.52, blue: 0.96), // blue
        Color(red: 0.20, green: 0.66, blue: 0.45), // green
        Color(red: 0.96, green: 0.62, blue: 0.20), // orange
        Color(red: 0.90, green: 0.33, blue: 0.40), // red
        Color(red: 0.62, green: 0.40, blue: 0.90), // violet
    ]
    static let colourNames = ["None", "Blue", "Green", "Orange", "Red", "Violet"]

    /// How much of a space's colour the chrome behind the tabs wears: the
    /// column, the strip, the bookmarks bar and the ground around the page's
    /// card, never the page. Faint, as Arc's space themes are: enough to
    /// tell at the edge of the eye which space this is, not so much that a
    /// tab's grey or a title's ink reads any differently. The dark ground
    /// swallows more of a colour, so it takes a little more.
    static let washLight = 0.07
    static let washDark = 0.11
    /// How much of that wash a blank tab and a page of Lun's own wear over
    /// their ground (PageGround): under half of it, a hint of the space's
    /// colour and no more, so the page stays the darkest thing in a dark
    /// window and all but white in a light one. A twentieth of the colour
    /// at Subtle in the dark, a thirtieth in the light.
    static let pageShare = 0.45
    /// As far as the page's hint follows the dial. Past it the frame goes
    /// on getting louder and the page stays where it was, a tenth of the
    /// colour in the dark and a twelfth in the light: a hint that grew with
    /// the dial to its top was a fifth of the colour, and no hint.
    static let pageMost = SpaceStrength.rich

    /// The wash for colour COLOUR, or nil for none: no colour, or an index
    /// out of range from a newer Search. Nil draws nothing at all, so a
    /// space without a colour looks exactly as every space did before.
    static func wash(_ colour: Int?, dark: Bool) -> Double? {
        guard let colour, colour > 0, colours.indices.contains(colour) else { return nil }
        return dark ? washDark : washLight
    }

    /// Colour COLOUR as STRENGTH washes with it (SpaceStrength.tone): the
    /// colour itself at Subtle, so that wash is exactly as it always was.
    static func toned(_ colour: Int, _ strength: SpaceStrength, dark: Bool) -> Color {
        guard strength != .subtle, colours.indices.contains(colour),
              let c = NSColor(colours[colour]).usingColorSpace(.sRGB) else { return colours.indices.contains(colour) ? colours[colour] : .clear }
        return toned(OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent), strength, dark: dark)
    }

    /// A colour of a space's own as STRENGTH washes with it, the same way.
    static func toned(_ lab: OKLab, _ strength: SpaceStrength, dark: Bool) -> Color {
        let (r, g, b) = (strength == .subtle ? lab : strength.tone(lab, dark: dark)).srgb
        return Color(.sRGB, red: r, green: g, blue: b)
    }

    /// A space's colour on its icon while another is on screen: its hue, at
    /// the same lightness for every space, about that of the grey icons
    /// beside it. As the colour itself, an orange or a yellow would all but
    /// vanish on the light ground, and the row would be loud in one place
    /// and faint in the next. Let through, as the grey is, so it holds on
    /// another space's Vivid column too (SpaceDotsDrawnTests).
    static func resting(_ lab: OKLab, dark: Bool) -> Color {
        let scale = min(1, restingChroma / max(lab.chroma, 1e-9))
        let (r, g, b) = OKLab(L: dark ? 0.80 : 0.44, a: lab.a * scale, b: lab.b * scale).srgb
        return Color(.sRGB, red: r, green: g, blue: b).opacity(dark ? 0.72 : 0.75)
    }
    private static let restingChroma = 0.14

    /// The one of `colours` nearest a colour of a space's own, in OKLab:
    /// never none, which washes nothing. What a Search from before own
    /// colours shows for it, and how this one knows that the colour was
    /// changed there (Space.own).
    static func nearest(_ lab: OKLab) -> Int {
        let plain = colours.indices.dropFirst().compactMap { index -> (Int, OKLab)? in
            guard let c = NSColor(colours[index]).usingColorSpace(.sRGB) else { return nil }
            return (index, OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent))
        }
        func distance(_ other: OKLab) -> Double {
            let dL = lab.L - other.L, da = lab.a - other.a, db = lab.b - other.b
            return dL * dL + da * da + db * db
        }
        return plain.min { distance($0.1) < distance($1.1) }?.0 ?? 1
    }

    /// The icons a space can wear: Apple's own symbols, drawn in one weight
    /// and one grey, grouped as work, thinking, leisure and life.
    static let icons = [
        "briefcase", "building.2", "desktopcomputer", "laptopcomputer", "chevron.left.forwardslash.chevron.right", "terminal",
        "sparkles", "brain.head.profile", "lightbulb", "gamecontroller", "beach.umbrella", "cup.and.saucer",
        "music.note", "film", "paintpalette", "camera", "house", "book",
        "graduationcap", "cart", "airplane", "dumbbell", "leaf", "heart",
    ]
    static let iconNames = [
        "Work", "Office", "Desktop", "Laptop", "Code", "Terminal",
        "AI", "Thinking", "Ideas", "Games", "Leisure", "Café",
        "Music", "Film", "Art", "Photos", "Home", "Reading",
        "Studies", "Shopping", "Travel", "Sport", "Nature", "Personal",
    ]

    private static var file: URL { Store.file("spaces.json") }

    /// The list as spaces.json has it, empty when there is none. One that
    /// doesn't read is set aside (Store.read): the other spaces' tabs, pins
    /// and sign-ins are still on this Mac, and that list is the way back to
    /// them. Held where it is, nothing is written, and the list as last
    /// changed in this run is the one there is.
    private static func saved() -> [Space] {
        if let unwritten, Store.held(file) { return unwritten }
        unwritten = nil
        return Store.read(file) { try? JSONDecoder().decode([Space].self, from: $0) } ?? []
    }
    /// What `write` was given while spaces.json is held.
    nonisolated(unsafe) private static var unwritten: [Space]?

    /// Every space of every profile, in the order the user arranged them —
    /// made on the spot if there is no list yet. The first space is the
    /// profile's home, not necessarily the leftmost one: it can be moved.
    static func read() -> [Space] {
        let saved = saved()
        guard !saved.isEmpty else { return [Space.first()] }
        var foundHome = false
        var spaces = saved.compactMap { space -> Space? in
            var space = space
            if space.isFirst {
                // Keep the old reader's repair of a damaged list, without
                // moving the first home entry away from its chosen place.
                guard !foundHome else { return nil }
                foundHome = true
                space.profile = nil
            }
            return space
        }
        // The first space is the store and session there were before
        // spaces. A file without it still has to leave that home reachable,
        // once the profile's other spaces are restored — unless it was
        // deleted, and Personal's home is another space of the list now.
        let home = home(of: Profile.personalID)
        if !spaces.contains(where: \.isFirst), home == Space.firstID || !spaces.contains(where: { $0.id == home }) {
            spaces.insert(Space.first(), at: 0)
        }
        if keepsOrder(in: saved) { return spaces }
        return spaces.filter(\.isFirst) + spaces.filter { !$0.isFirst }
    }

    /// One profile's spaces in their saved order: what a window of that
    /// profile shows, and all it shows.
    static func read(profile: UUID) -> [Space] {
        let saved = saved()
        let mine = read().filter { $0.profileID == profile }
        guard !keepsOrder(in: saved) else { return mine }
        let home = home(of: profile, or: mine.first?.id)
        return mine.filter { $0.id == home } + mine.filter { $0.id != home }
    }

    /// Whether a spaces.json carries the user's order. A move made now marks
    /// it. A move made by an older Search is also recognised: within each
    /// profile's block, its home away from the front could only have been
    /// written by that move. Older untouched files still read home first.
    private static func keepsOrder(in spaces: [Space]) -> Bool {
        if Store.settings.bool(forKey: "spaces.orderKept") { return true }
        for profile in Set(spaces.map(\.profileID)) {
            let block = spaces.filter { $0.profileID == profile }
            guard let first = block.first else { continue }
            let home = home(of: profile, or: first.id)
            if first.id != home { return true }
        }
        return false
    }

    /// A profile's home as profiles.json has it: for Personal the first
    /// space, unless that was deleted (see Browser.deleteSpace).
    static func home(of profile: UUID, or other: UUID? = nil) -> UUID {
        Profiles.read().first { $0.id == profile }?.home
            ?? (profile == Profile.personalID ? Space.firstID : other ?? Space.firstID)
    }

    /// The spaces that live in other profiles than this one, and those moved
    /// out of it that have been deleted since (SpaceTrail). A sync of this one
    /// that still knows one of them neither takes it in here nor says it was
    /// deleted (SpaceMove). Never one that is here.
    static func away(from profile: UUID) -> Set<UUID> {
        let all = read()
        return Set(all.filter { $0.profileID != profile }.map(\.id)).union(SpaceTrail.left(profile))
            .subtracting(all.filter { $0.profileID == profile }.map(\.id))
    }

    /// The whole list, every profile's spaces.
    static func write(_ spaces: [Space]) {
        guard let data = try? JSONEncoder().encode(spaces) else { return }
        // Read before it is written over, by a caller that hasn't: one that
        // doesn't read is then set aside, or held.
        _ = saved()
        Disk.write(file, now: true) { data }
        unwritten = Store.held(file) ? spaces : nil
        MainActor.assumeIsolated {
            known = Dictionary(spaces.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            lastRead = [:]
        }
        // Every window's list follows (see Browser.init).
        NotificationCenter.default.post(name: changed, object: spaces)
    }

    /// One profile's spaces as a window now has them, in their order: the
    /// other profiles' are kept as the file has them.
    static func write(_ spaces: [Space], profile: UUID) {
        let mine = spaces.map { space -> Space in
            var space = space
            space.profile = profile == Profile.personalID ? nil : profile
            return space
        }
        write(read().filter { $0.profileID != profile } + mine)
    }

    /// The list of spaces changed, in one window or another.
    static let changed = Notification.Name("SearchSpacesChanged")

    /// The space new tabs are made in: the one on screen.
    @MainActor static var current = Space.firstID

    /// Each space's store, made once: WebKit shares processes between views
    /// that ask for the same store object.
    @MainActor private static var stores: [UUID: WKWebsiteDataStore] = [:]
    /// Every space of every profile by its id, as the file last had them:
    /// which profile each is in, and whether it shares that profile's store.
    @MainActor static var known: [UUID: Space] = Dictionary(read().map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

    /// Each profile's spaces as read(profile:) last had them. With profiles
    /// in one window the space buttons list every profile's on each redraw,
    /// and read from the files that was a dozen reads a frame. Dropped
    /// whenever the list is written, the one way it changes.
    @MainActor private static var lastRead: [UUID: [Space]] = [:]

    @MainActor static func listed(profile: UUID) -> [Space] {
        if let kept = lastRead[profile] { return kept }
        let spaces = read(profile: profile)
        lastRead[profile] = spaces
        return spaces
    }

    /// The profile a space is in: Personal for one that isn't known.
    @MainActor static func profile(of id: UUID) -> UUID { known[id]?.profileID ?? Profile.personalID }

    /// The store a space's tabs use: its profile's — Personal's being the
    /// store there always was — for the first space of each profile and any
    /// space made signed in with the others; a store of its own otherwise.
    @MainActor static func store(for id: UUID) -> WKWebsiteDataStore {
        guard ownsStore(id) else { return Profiles.store(profile(of: id)) }
        if let made = stores[id] { return made }
        let made = WKWebsiteDataStore(forIdentifier: Store.webKitID(id))
        if Store.keepsSignIns { Store.followSignIns(made) } else { Store.followCookies(made) }
        BrowserProxy.shared.attach(made, route: SpaceProxy.key(space: id))
        stores[id] = made
        return made
    }

    /// Whether a space is signed out of the others, with a store of its own:
    /// any but the first space of a profile and the ones made signed in with
    /// it. A space that became the home when the first was deleted keeps the
    /// store it had: one of its own is marked so (sharesSignIns false).
    @MainActor static func ownsStore(_ id: UUID) -> Bool {
        let space = known[id]
        let profile = space?.profileID ?? Profile.personalID
        return !(id == Space.firstID || space?.sharesSignIns == true
            || (profile != Profile.personalID && Profiles.shared.profile(profile).home == id && space?.sharesSignIns == nil))
    }

    /// The space whose own store this is, if it is one.
    @MainActor static func owner(of store: WKWebsiteDataStore) -> UUID? {
        stores.first { $0.value === store }?.key
    }

    @MainActor private static var histories: [UUID: History] = [:]

    /// Where a space's pages are remembered: its profile's history, or for
    /// a space signed out of the others, a history of its own, so what is
    /// visited there never comes up in another space's suggestions (#758).
    @MainActor static func history(for id: UUID) -> History {
        guard ownsStore(id) else { return Profiles.history(profile(of: id)) }
        if let made = histories[id] { return made }
        let made = History(file: historyFile(id))
        histories[id] = made
        return made
    }

    /// Once, the first launch since 1.0.16 gave each signed-out space a
    /// history of its own (#1166): what its profile's history held, copied
    /// into each signed-out space there is now. Before, every space saw it
    /// all, and since, those spaces started empty (#1325). Only the shared
    /// history is copied, into them: what a signed-out space visited alone
    /// never goes anywhere else. Spaces made after this start empty.
    @MainActor static func seedHistories() {
        guard !Store.settings.bool(forKey: "history.spacesSeeded") else { return }
        Store.settings.set(true, forKey: "history.spacesSeeded")
        for space in read() where ownsStore(space.id) {
            history(for: space.id).takeAll(from: Profiles.history(space.profileID))
        }
    }

    /// Every history a profile's spaces write to: its own, then each
    /// signed-out space's.
    @MainActor static func histories(of profile: UUID) -> [History] {
        [Profiles.history(profile)] + read(profile: profile).filter { ownsStore($0.id) }.map { history(for: $0.id) }
    }

    /// Quitting: every space's own history made so far, written now.
    @MainActor static func flushHistories() {
        for history in histories.values { history.flush() }
    }

    private static func historyFile(_ id: UUID) -> String { "history-space-\(id.uuidString).json" }

    /// The shared store and every space's own made so far. Not a private
    /// tab's: each has a store of its own, out of this list on purpose, so
    /// tracking prevention stays on there whatever the switch says.
    @MainActor static var everyStore: [WKWebsiteDataStore] {
        [Store.websites] + Profiles.madeStores + stores.values
    }

    /// The stores one profile's tabs use: its own and its spaces' own.
    @MainActor static func stores(of profile: UUID) -> [WKWebsiteDataStore] {
        var found: [WKWebsiteDataStore] = [Profiles.store(profile)]
        for space in read(profile: profile) {
            let store = store(for: space.id)
            if !found.contains(where: { $0 === store }) { found.append(store) }
        }
        return found
    }

    /// A space's store and everything in it, gone. What it holds — cookies,
    /// sign-ins, storage, caches — is emptied at once. The store itself
    /// WebKit won't remove while this run still holds on to it, however
    /// closed its tabs, so it is written down and removed at the next
    /// launch if the tries in between don't manage.
    @MainActor static func erase(_ id: UUID) {
        guard id != Space.firstID else { return }
        // And once more a moment later, for what its closing tabs were
        // still writing — the cache of the page on screen, for one.
        let store = store(for: id)
        // The space's downloads would have kept its store, and asked with
        // its cookies again: they go with it.
        stores[id] = nil
        eraseStore(store, id: id)
        // Its history goes with its cookies, opened this run or not.
        if let history = histories.removeValue(forKey: id) { history.retire() } else { History.remove(historyFile(id)) }
        Archive.forget(space: id)
        // And its proxy, with the password in the keychain.
        BrowserProxy.shared.forget(route: SpaceProxy.key(space: id))
    }

    /// A store made by identifier, emptied now and removed once WebKit lets
    /// it go: a space's own, or a profile's (see Profiles.delete).
    /// `store`: nil for one never opened this run, removed by its id alone.
    @MainActor static func eraseStore(_ store: WKWebsiteDataStore?, id: UUID) {
        // A website kept since the side panel closed may be signed in there:
        // it would hold the store, and could write to it again. Here for a
        // space deleted on another Mac too, with no window showing it.
        SidePanelPages.shared.forgetKept()
        // Its saved session cookies, by id: the store may never have been opened.
        SessionCookies.forget(identifier: Store.webKitID(id))
        if let store {
            guard store !== Store.websites else { return }
            Browsers.all.first?.forgetDownloads(of: store)
            let everything = WKWebsiteDataStore.allWebsiteDataTypes()
            store.removeData(ofTypes: everything, modifiedSince: .distantPast) {}
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                store.removeData(ofTypes: everything, modifiedSince: .distantPast) {}
            }
        }
        let pending = Set(Store.settings.stringArray(forKey: "spaces.erasing") ?? []).union([id.uuidString])
        Store.settings.set(pending.sorted(), forKey: "spaces.erasing")
        sweep()
        for delay in [3.0, 15.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { sweep() }
        }
    }

    /// Every store of a deleted space that is still there, tried again.
    @MainActor static func sweep() {
        let pending = Store.settings.stringArray(forKey: "spaces.erasing") ?? []
        guard !pending.isEmpty else { return }
        // WebKit's removal answers on its main run loop, which only its own
        // objects set up: asked first thing in a run — a deleted profile's
        // store never opened, or what the last run left at launch — it
        // crashed the app (EXC_BAD_ACCESS in RunLoop::dispatch). A store
        // kept in memory only sets it up, and writes nothing.
        _ = WKWebsiteDataStore.nonPersistent()
        for text in pending {
            // Kept by the space's or profile's own id; WebKit knows it by the
            // one it was made under.
            guard let id = UUID(uuidString: text).map({ Store.webKitID($0) }) else { continue }
            Task { @MainActor in
                do { try await WKWebsiteDataStore.remove(forIdentifier: id) } catch {
                    // Gone already is as good as removed; anything else is
                    // tried again later.
                    let left = await WKWebsiteDataStore.allDataStoreIdentifiers
                    guard !left.contains(id) else { return }
                }
                Favicons.shared.forget(store: id)
                let now = (Store.settings.stringArray(forKey: "spaces.erasing") ?? []).filter { $0 != text }
                Store.settings.set(now, forKey: "spaces.erasing")
            }
        }
    }
}

/// A space's row of tabs while another space is on screen.
struct Parked {
    var tabs: [Tab]
    var active: Tab.ID?
    var splits: [TabSplit] = []
    /// Its groups, as its file has them: kept here so that writing the row,
    /// or coming back to the space, doesn't read and decode the file again
    /// on the main thread. Nil when unknown, for the file to say.
    var groups: [TabGroup]? = nil
    /// Read from a file written with a pin in front that had come along from
    /// another space: the space's own tab (see Browser.carried).
    var own: Tab.ID? = nil

    /// The empty tab waiting in front, with nothing typed in it (see
    /// Browser.blankAhead): it makes way for a tab that comes.
    @MainActor var emptyInFront: Tab? {
        tabs.first { $0.id == active }.flatMap { tab in
            tab.isBlank && tab.draft.isEmpty && tab.pin == nil && !tab.bench && !tab.agent
                && !splits.contains { $0.contains(tab.id) } ? tab : nil
        }
    }

    /// One tab of the row given another's place: in front if that one was,
    /// and in its pair (see Browser.bringPinPages).
    mutating func replaceTab(at index: Int, with tab: Tab) {
        let old = tabs[index].id
        tabs[index] = tab
        if active == old { active = tab.id }
        for at in splits.indices where splits[at].contains(old) { splits[at].replace(old, with: tab.id) }
    }

    /// The row as it is drawn while it passes during a swipe between spaces,
    /// the same way it is drawn on screen: each group under its heading,
    /// folded or not as it was left — a folded one shows only the tab in
    /// front, if that is in it — then the loose tabs. Drawn flat, every tab
    /// in a folded group came out for the length of the swipe and went back
    /// in as the space landed. A pair's other half isn't a row of its own.
    @MainActor func drawn(groupsOn: Bool, splitView: Bool) -> (groups: [DrawnGroup], loose: [Tab]) {
        let stands: (Tab) -> Bool = { tab in
            !splitView || !splits.contains { $0.tabs.contains(tab.id) && $0.left != tab.id }
        }
        let front = splits.first { pair in active.map(pair.tabs.contains) ?? false }?.left ?? active
        let kept = groupsOn ? GroupTree.ordered(groups ?? []) : []
        // One walk of the row, each tab into its group or among the loose:
        // walked once for each group, a long row in many groups was walked
        // a dozen times every time the map was drawn.
        let keptIDs = Set(kept.map(\.id))
        var members: [UUID: [Tab]] = [:]
        var loose: [Tab] = []
        for tab in tabs where tab.pin == nil && stands(tab) {
            if let id = tab.groupID, keptIDs.contains(id) {
                members[id, default: []].append(tab)
            } else {
                loose.append(tab)
            }
        }
        // A group lasts as long as its tabs, or a group inside it has some
        // (see removeEmptyGroup); one inside a folded group isn't drawn, and
        // a folded group shows the tab in front if it is anywhere inside it.
        let holding = Set(GroupTree.holding(kept, named: Set(members.keys)).map(\.id))
        var shown: [DrawnGroup] = []
        for group in kept where holding.contains(group.id) && !GroupTree.hidden(group.id, in: kept) {
            let inside = members[group.id] ?? []
            var tabs = inside
            if group.collapsed {
                let all = Set(GroupTree.subtree(of: group.id, in: kept))
                tabs = all.flatMap { members[$0] ?? [] }.filter { $0.id == front }
            }
            shown.append(DrawnGroup(group: group, tabs: tabs, depth: GroupTree.depth(of: group.id, in: kept)))
        }
        return (shown, loose)
    }

    /// One group of a row drawn off screen, the tabs it shows, and how far
    /// in it is set (0 at the top).
    struct DrawnGroup: Identifiable {
        let group: TabGroup
        let tabs: [Tab]
        var depth = 0
        var id: UUID { group.id }
    }
}

extension Browser {
    var space: Space { lookDraft.over(spaces.first { $0.id == spaceID } ?? spaces[0]) }

    /// The space with that id as it looks now, a drag's moves on its
    /// colour picker included (LookDraft); the one on screen if it is gone.
    func lookSpace(_ id: UUID) -> Space {
        spaces.first { $0.id == id }.map(lookDraft.over) ?? space
    }

    /// What the chrome is washed with (see Spaces.wash): the space on
    /// screen's colour or gradient, so it follows a swipe, ⌃1–⌃9 and the
    /// profile shown. With spaces off, the window's one space's (its
    /// profile's home), set in Settings › Appearance. None while a new one
    /// is being made, as the dot has.
    /// A private window's is its own, spaces or none (Palette.privateWash).
    var wash: SpaceLook? {
        if isPrivate { return .gradient(Palette.privateWash) }
        return makingSpace ? nil : washSpace.look
    }

    /// How strongly the wash is drawn: the space on screen's strength.
    var washStrength: SpaceStrength {
        if isPrivate { return Palette.privateStrength }
        return wash == nil ? .subtle : washSpace.washStrength
    }

    /// Whether this window shows the spaces — their dot, their buttons, a
    /// swipe or ⌃1–⌃9 to another: with spaces on, and never in a private
    /// window, which has none of them (#352). With them off, only while the
    /// card for a new one is up (askForSpace), so the bar draws it and two
    /// fingers put it away.
    var showsSpaces: Bool { (prefs.usesSpaces || makingSpace) && !isPrivate }

    /// Whether New Space… is offered here: with spaces off too, as the space
    /// made turns them on (addSpace). Not in a private window, which has
    /// none, nor in a website's popup or an extension's, which are one page.
    var canMakeSpace: Bool { !isPrivate && !isPopup }

    /// How much grain lies over the wash: the space on screen's.
    var washGrain: Double { wash == nil ? 0 : washSpace.washGrain }

    /// Light, dark or as the app is: the space on screen's, at once, as the
    /// wash is, the one space's with spaces off. As the app is while a new
    /// one is made.
    var spaceAppearance: SpaceAppearance {
        makingSpace ? .auto : washSpace.windowAppearance
    }

    /// The window in the space on screen's appearance (SpaceAppearance):
    /// its own while the space asks for one, the app's again when it
    /// doesn't. Only on a change, so an appearance set on the window by
    /// anything else (a probe's) stands while no space asks.
    func wearSpaceAppearance() {
        let wanted = spaceAppearance
        guard wanted != woreAppearance, let window else { return }
        woreAppearance = wanted
        window.appearance = wanted.appearance
    }

    /// The space the wash is of: the one a click is taking you to, already,
    /// or the one on screen. Waiting for the switch itself, the old colour
    /// stayed through the slide and the pause after it.
    var washSpace: Space { spaceHeading.flatMap { id in spaces.first { $0.id == id } }.map(lookDraft.over) ?? space }

    /// The space whose look the window wears, for a wash to follow a drag
    /// on its picker (LookDraft.worn): none in a private window, or while
    /// a new space is being made, which wear no space's.
    var washSpaceID: UUID? { isPrivate || makingSpace ? nil : washSpace.id }

    /// The wash's colour, when it is one of the colours rather than a gradient.
    var washColour: Int? {
        if case .colour(let colour)? = wash { return colour }
        return nil
    }

    /// Every tab of the spaces not on screen, for the sleep timer.
    var parkedTabs: [Tab] { parked.values.flatMap(\.tabs) }

    /// Where a download lands: the space's folder, or the one in Settings.
    var downloadsFolder: URL {
        guard prefs.usesSpaces, let path = space.downloads else { return prefs.downloads }
        return URL(fileURLWithPath: path)
    }

    /// ⌃1–⌃9, and the menu on the space's dot. With profiles in one window,
    /// a space of another profile brings that profile's window into this
    /// one's place (see OneWindow.swift).
    /// `keepsPin`: the pin in front stays there if it comes along (see
    /// staying). Not into a space just made or brought back, nor with a tab
    /// moved to one: that is gone to for what is in it.
    func switchSpace(to id: UUID, keepsPin: Bool = true) {
        // Here now, or somewhere else after all: the wash goes by spaceID again.
        if spaceHeading != nil { spaceHeading = nil }
        guard showsSpaces else { return }
        // An agent's page watched belongs to the space it was picked in; it
        // stayed over every space gone to (AgentLab).
        if id != spaceID { AgentLab.shared.leave(in: self) }
        if merges, !spaces.contains(where: { $0.id == id }), Spaces.known[id] != nil {
            Browsers.join(space: id, from: self)
            return
        }
        enter(id, keepsPin: keepsPin)
    }

    func enter(_ id: UUID, keepsPin: Bool = true) {
        guard let to = spaces.firstIndex(where: { $0.id == id }) else { return }
        // Which way the icon at the foot turns over: the way the spaces lie.
        // The card for a new space lies past the last one.
        let here = makingSpace ? spaces.count : (spaces.firstIndex { $0.id == spaceID } ?? 0)
        if to != here { spaceStep = to > here ? 1 : -1 }
        // Going to a space from the card puts it away, as Escape does.
        if makingSpace {
            cancelSpaceCreation()
            makingSpace = false
        }
        guard id != spaceID else { return }
        // A peek that stays with its tab belongs to a tab on this space. The
        // next space doesn't keep that page, or those waiting on other tabs
        // here, running out of sight.
        if prefs.peekStays { closeAllPeeks() }
        cancelTabEdit()
        // A pin kept in every space has one page in this window, and it
        // comes along (see pinPages). The row it comes to is read now if it
        // never was, for its own tabs for those pins to change places with.
        if sharesPinPages(in: spaceID) { sharedPinOwner = spaceID }
        let owner = sharedPinOwner
        if parked[id] == nil, let owner, owner != id, sharesPinPages(in: id),
           (owner == spaceID ? tabs : parked[owner]?.tabs ?? []).contains(where: \.everywhere) {
            parked[id] = loadRow(id, entering: true)
        }
        let coming = pinPages(from: owner, to: id)
        let stays = keepsPin && parked[id].flatMap { staying(in: $0, coming: coming) } != nil
        let returningVideo = stays || parked[id].map { row in
            guard let active = row.active else { return false }
            let visible = prefs.splitView ? row.splits.first { $0.contains(active) }?.tabs ?? [active] : [active]
            return visible.contains { member in
                // The page of a pin every space shows is in front there as
                // the one coming with you, not as that row's own tab for it:
                // in front here too, its video never leaves the screen.
                let page = row.tabs.first { $0.id == member }?.pinID.flatMap { coming[$0] }
                let arriving = page?.id ?? member
                return arriving == floating || arriving == pictured || (page != nil && arriving == activeID)
            }
        } ?? false
        if !returningVideo { leavingSpace() }
        // Off the main thread: the row is parked in memory just below, and
        // quitting writes whatever is still waiting (Disk.drain). Written at
        // once, a long row held the switch until it was on disk.
        writeSession(leaving: true)
        for tab in tabs where visibleTabIDs.contains(tab.id) { tab.touch() }

        // Its own tab, not a pin that only came along (see carried).
        let front = active?.isBlank == true ? leaveBlankForSpace() : ownID

        // The row on screen is parked as it is, sound and all: music or a
        // stream keeps playing in the space you left, as it does in a tab
        // you left. ⌘⇧M, or its speaker, stops it.
        parked[spaceID] = Parked(tabs: tabs, active: front, splits: splits, groups: tabGroups)
        if !coming.isEmpty, let owner, var row = parked[id] {
            bringPinPages(coming, from: owner, into: &row)
            parked[id] = row
        }
        // Its loose rows, for the space coming in (see rowKey).
        let leaving = looseRow

        spaceID = id
        if sharesPinPages(in: id) { sharedPinOwner = id }
        sitePanelFollowsSpace()
        // A space kept in memory has its groups with it; one that isn't is
        // read whole just below (restoreSession), groups included.
        tabGroups = parked[id]?.groups ?? []
        // The space new pages are made in, when this is the window in front;
        // and the one to come back to, when this is the oldest window.
        if Browsers.front === self || Browsers.front == nil { Spaces.current = id }
        // The oldest window's space is the one the app comes back to; each
        // profile's last space, the one a window of it opens at.
        // Not on a launch into a named profile: that was this launch's alone.
        if Browsers.primary === self, LaunchProfile.profileID == nil {
            Store.settings.set(id.uuidString, forKey: "space.current")
        }
        Store.settings.set(id.uuidString, forKey: "space.current.\(profileID.uuidString)")
        carried = nil
        if var back = parked.removeValue(forKey: id), !back.tabs.isEmpty {
            // The space's empty tab has nothing to wait for under a pin.
            if stays, let empty = back.emptyInFront {
                back.tabs.removeAll { $0 === empty }
                back.active = nil
                empty.close()
            }
            // Nothing in front there (a fresh start, see Session.startFresh):
            // an empty tab beside its pins, as at launch, not the first pin.
            // One that has gone from the row falls to its first tab that isn't a pin.
            let front = stays ? activeID : back.active.map { active in
                back.tabs.contains { $0.id == active } ? active : (back.tabs.first { $0.pin == nil } ?? back.tabs[0]).id
            }
            showRow(back.tabs, active: front, splits: back.splits, blank: true)
            if stays {
                if !(back.active.map(visibleTabIDs.contains) ?? false) {
                    carried = CarriedPins(pins: visiblePins, own: back.active)
                }
                // The tab in front is the one it was, so nothing else says
                // it was visited here too.
                if let here = activeSplit?.left ?? activeID { tabJumps[id, default: TabJumps()].visit(here) }
            }
            // A page live in another window comes over, as a tab picked
            // does (PageHandover.swift).
            for tab in tabs where visibleTabIDs.contains(tab.id) { wakeOnScreen(tab) }
            // The page now, as a tab switch does (see PaneStage.show(now:)),
            // rather than after the whole column has been built again.
            if activeSplit == nil, let active, let window { PaneStage.stages.object(forKey: window)?.show(now: active) }
        } else {
            showRow([], active: nil)
            restoreSession(entering: true)
        }
        handOverRowKeys(leaving)
        returnSpaceVideo()
        // Away first, which ends ⌘T's or ⌘K's: an empty tab in front here
        // has a field of its own, not the one raised over the space left.
        editing = false
        editing = active?.isBlank ?? true
        typed = active.map { $0.isBlank ? $0.draft : "" } ?? ""
        // A row read from its file just now may hold tabs whose time ran out
        // while it wasn't in memory (see Closing.swift).
        closeLeftAlone()
        askFocus()
        // Beside the space's icon when the tabs are on screen (SpaceDot);
        // folded away, or with the icon up beside the helm, at the bottom.
        // With a button per space there is no dot to say it: at the bottom.
        if !arrivedQuietly(at: id), prefs.showsSpaceButtons || folded && !peeking
            || SideBar.doorsUp(layout, width: layout.columnWidth, fullScreen: fullScreen, spaces: SpaceButtons.count(prefs, everySpace)) {
            announce(space.name, about: "space")
        }
    }

    /// The key a loose row of the column is drawn under: the tab's own, kept
    /// with it as it moves, so a tab opened, closed or carried among the
    /// others moves as it always has — until another space comes in, whose
    /// tabs are given the rows of the one going, place by place
    /// (handOverRowKeys). Drawn under their own ids, every row of the space
    /// going was taken down and every row of the one coming was built anew,
    /// 2 ms a row, close to half a second for a space of 200 tabs; given
    /// the same rows, each is only told its new tab.
    func rowKey(_ tab: Tab) -> Int {
        if let key = rowKeys[tab.id] { return key }
        lastRowKey += 1
        rowKeys[tab.id] = lastRowKey
        return lastRowKey
    }

    /// The tabs the column draws loose, out of any group (SideBar.looseTabs).
    /// With groups on, from the row already split up by them: asked of each
    /// tab, its group was looked up among all of them, for every tab, each
    /// time the column was measured.
    var looseRow: [Tab] {
        guard prefs.usesTabGroups else { return displayedTabs.filter { $0.pin == nil } }
        let loose = tabs(in: nil)
        guard prefs.splitView, !splits.isEmpty else { return loose }
        let off = pairedOff
        return loose.filter { !off.contains($0.id) }
    }

    /// The rows of `leaving`, the loose tabs of the space gone, for the
    /// loose tabs now on screen, in their order; past its end, each tab its
    /// own key, or a new one where that key went to one of the others. Only
    /// this row's tabs keep one.
    private func handOverRowKeys(_ leaving: [Tab]) {
        let handed = leaving.map(rowKey)
        var kept: [Tab.ID: Int] = [:]
        var taken = Set(handed)
        for (index, tab) in looseRow.enumerated() {
            if index < handed.count {
                kept[tab.id] = handed[index]
                continue
            }
            var key = rowKeys[tab.id] ?? 0
            if key == 0 || taken.contains(key) {
                lastRowKey += 1
                key = lastRowKey
            }
            taken.insert(key)
            kept[tab.id] = key
        }
        rowKeys = kept
    }

    /// Every other space's row, made ahead of time, so the column can show
    /// the next space beside this one while two fingers bring it in.
    /// Gradually, one space a turn of the run loop, the next ones first, so
    /// a launch with many spaces never holds the window still for all of them.
    func preloadSpaces(gradually: Bool = false) {
        guard gradually else {
            for space in spaces where space.id != spaceID && parked[space.id] == nil {
                parked[space.id] = loadRow(space.id)
            }
            return
        }
        guard prefs.usesSpaces, !retired else { return }
        let at = spaces.firstIndex { $0.id == spaceID } ?? 0
        let next = spaces.indices
            .filter { spaces[$0].id != spaceID && parked[spaces[$0].id] == nil }
            .min { abs($0 - at) < abs($1 - at) }
        guard let next else {
            // All in memory now: the sweep at launch saw only this row.
            closeLeftAlone()
            return
        }
        parked[spaces[next].id] = loadRow(spaces[next].id)
        DispatchQueue.main.async { [weak self] in self?.preloadSpaces(gradually: true) }
    }

    /// The Nth space: of this window's profile, or with profiles in one
    /// window of every profile's, counted through in the menu's order.
    func switchSpace(index: Int) {
        let list = everySpace
        guard list.indices.contains(index) else { return }
        goToSpace(list[index].id)
    }

    /// Next Space and Previous Space (Settings › Shortcuts): the space
    /// after or before the one on screen, in the menu's order, every
    /// profile's with profiles in one window. Stops at the ends, as the
    /// swipe does (idea 761).
    func stepSpace(_ step: Int) {
        guard prefs.usesSpaces else { return }
        let list = everySpace
        let shown = spaceComing ?? spaceID
        guard let here = list.firstIndex(where: { $0.id == shown }) else { return }
        switchSpace(index: here + step)
    }

    /// ⌃1–⌃9 and the space's menu: the space's page in front at once, its
    /// rows sliding in, and the column taking it once they stand still
    /// (SpaceSwipe.bring). Taken at once, the column's whole row was made
    /// over before the rows could move, and the slide began late, with a
    /// jolt. Anything else, with Reduce Motion, or in a hidden window (whose
    /// frames are never drawn, so the bench's), the space at once.
    func goToSpace(_ id: UUID) {
        let shown = spaceComing ?? spaceID
        let glides = !Motion.reduced && (!NSApp.isHidden || SpaceSwipe.glidesHidden)
        // Off the Library: back to the space under it, or on past it to
        // another, the Library carried out ahead of both.
        if libraryOpen {
            if id == shown || !glides { SpaceSwipe.shared.closeLibrary(self) } else { SpaceSwipe.shared.liftLibrary(self) }
        }
        guard prefs.usesSpaces, id != shown, !makingSpace, glides,
              let to = spaces.firstIndex(where: { $0.id == id }),
              let here = spaces.firstIndex(where: { $0.id == shown })
        else {
            SpaceSwipe.shared.land(self)
            let list = glides ? everySpace : []
            let from = list.firstIndex { $0.id == shown }, target = list.firstIndex { $0.id == id }
            switchSpace(to: id)
            // Another profile's space, with profiles in one window: its
            // window in this one's place at once, and its rows gliding in
            // as a swipe's do (SpaceSwipe.arrive).
            if let from, let target, let next = OneWindow.head(of: self), next !== self, next.spaceID == id {
                SpaceSwipe.arrive(next, step: target > from ? 1 : -1)
            }
            return
        }
        // Its colour from the click, while its rows are still on their way.
        withAnimation(Motion.quick) { spaceHeading = id }
        SpaceSwipe.shared.bring(self, id, step: to > here ? 1 : -1)
    }

    /// The page in front of space `id`, or its pair of Split View, put on
    /// the stage now (ahead), before the column has taken the space: woken
    /// if it sleeps, as the space would wake it. A web page alone goes on
    /// the stage at once (PaneStage.show(now:)); Search's own pages, an
    /// empty tab and a pair are SwiftUI's to draw, in the same pass, as
    /// `ahead` is told.
    func showAhead(_ id: UUID) {
        // Back to this space's own, on a swipe brought back short.
        if id == spaceID {
            pageAhead = nil
            if let window, let active { PaneStage.stages.object(forKey: window)?.show(now: active, fading: true) }
            return
        }
        guard parked[id] != nil else { return }
        let row = arrivingRow(id)
        let own = row.active.flatMap { active in row.tabs.first { $0.id == active } } ?? row.tabs.first { $0.pin == nil }
        guard let own else { return }
        // A pin every space shows: the page that will come with you, not
        // this row's own tab for it, which woken would be a second page.
        let owner = sharesPinPages(in: spaceID) ? spaceID : sharedPinOwner
        var pins: [UUID: Tab]?
        func coming(_ tab: Tab) -> Tab {
            guard let pin = tab.pinID else { return tab }
            if pins == nil { pins = pinPages(from: owner, to: id) }
            return pins?[pin] ?? tab
        }
        let front = coming(own)
        var pair = prefs.splitView ? row.splits.first { $0.contains(own.id) } : nil
        // An empty tab for an empty tab, drawn the same: the one on screen
        // stays, its field with it, as only the tab in front has one. Put on
        // the stage, the other took the field away until the space landed.
        if pair == nil, activeSplit == nil, let active, active.isBlank, front.isBlank, typed.isEmpty, front.draft.isEmpty {
            pageAhead = nil
            if let window { PaneStage.stages.object(forKey: window)?.show(now: active, fading: true) }
            return
        }
        var pages = [front]
        if let ids = pair?.tabs {
            pages = []
            for tabID in ids {
                guard let tab = row.tabs.first(where: { $0.id == tabID }) else { continue }
                let page = coming(tab)
                // As the space will have it once taken (Parked.replaceTab).
                if page !== tab { pair?.replace(tab.id, with: page.id) }
                pages.append(page)
            }
        }
        for page in pages {
            if !page.wake() { page.revive() }
        }
        ahead.show(PageAhead.Shown(front: front, tabs: pages, split: pair))
        if pair == nil, let window { PaneStage.stages.object(forKey: window)?.show(now: front, fading: true) }
    }

    /// Whether a space shows the one page this window has for a pin kept in
    /// every space: a space of the window's profile, signed in with it. One
    /// with sign-ins of its own keeps a page of its own for the pin, as every
    /// space did before: the shared page is signed in as the others are.
    func sharesPinPages(in space: UUID) -> Bool {
        Spaces.profile(of: space) == profileID && !Spaces.ownsStore(space)
    }

    /// The pages that go to space `id` from `owner`, the space whose row has
    /// them, by pin: for each pin every space shows, `owner`'s tab, to take
    /// the place of `id`'s own. Both spaces signed in with the profile, and
    /// each tab in the same store as the one it replaces, whatever the spaces
    /// say. A page `id` has open isn't given up for one asleep: something
    /// opened it there while the row was parked (an extension, a script), and
    /// the page that is running is the one to keep.
    private func pinPages(from owner: UUID?, to id: UUID) -> [UUID: Tab] {
        guard let owner, owner != id, sharesPinPages(in: id),
              // Deleted in another window, it is in no list by the time its
              // row goes (see forget): its tabs' stores still say whose it was.
              sharesPinPages(in: owner) || Spaces.known[owner] == nil,
              let theirs = id == spaceID ? tabs : parked[id]?.tabs else { return [:] }
        var pages: [UUID: Tab] = [:]
        for tab in owner == spaceID ? tabs : parked[owner]?.tabs ?? [] where tab.everywhere {
            guard let pin = tab.pinID, let own = theirs.first(where: { $0.everywhere && $0.pinID == pin }),
                  samePinStore(tab, own), tab.built != nil || own.built == nil else { continue }
            pages[pin] = tab
        }
        return pages
    }

    /// The tab to have in front in `row`, another space's, for the page on
    /// screen to stay there as you go to it: a pin every space shows whose
    /// page comes along (`coming`, see pinPages), by the row's own tab for
    /// it. Only when the space would then show just what is on screen now:
    /// the pin alone in both, or a pinned split every space shows, whole in
    /// both. Nil, and the space opens on its own tab, for everything else.
    private func staying(in row: Parked, coming: [UUID: Tab]) -> Tab.ID? {
        guard let active, let pin = active.pinID, coming[pin] === active,
              let own = row.tabs.first(where: { $0.everywhere && $0.pinID == pin }) else { return nil }
        let here = activeSplit?.tabs ?? [active.id]
        let pair = prefs.splitView ? row.splits.first { $0.contains(own.id) } : nil
        let there = (pair?.tabs ?? [own.id]).map { id in
            row.tabs.first { $0.id == id }?.pinID.flatMap { coming[$0]?.id }
        }
        return there == here ? own.id : nil
    }

    /// Space `id`'s row as it will be once gone to from here: the pin on
    /// screen in front if it stays there (staying), by the row's own tab
    /// for it. What the rows beside this one draw, and showAhead brings.
    func arrivingRow(_ id: UUID) -> Parked {
        var row = row(of: id)
        guard id != spaceID, active?.everywhere == true,
              let front = staying(in: row, coming: pinPages(from: spaceID, to: id)) else { return row }
        if let empty = row.emptyInFront { row.tabs.removeAll { $0 === empty } }
        row.active = front
        return row
    }

    /// The pins on screen, both of a split.
    var visiblePins: Set<UUID> {
        let visible = visibleTabIDs
        return Set(tabs.lazy.filter { visible.contains($0.id) }.compactMap(\.pinID))
    }

    /// The tab the space on screen comes back to: the one in front, or,
    /// under a pin that came along, its own (see carried). That one closed
    /// meanwhile, the pin is what is left.
    var ownID: Tab.ID? {
        guard let carried, carried.pins == visiblePins else { return activeID }
        guard let own = carried.own else { return nil }
        return tabs.contains { $0.id == own } ? own : activeID
    }

    /// Whether two tabs for a pin keep their cookies in the same place: the
    /// same store, or, for a pin that goes between a website and an
    /// extension's page, each the store its page is given in this profile
    /// (see Tab.useExtensionConfiguration).
    private func samePinStore(_ one: Tab, _ other: Tab) -> Bool {
        guard !one.shy, !other.shy else { return false }
        if one.store === other.store { return true }
        let profile = Profiles.store(profileID)
        func expected(_ tab: Tab) -> Bool {
            if tab.store === profile { return true }
            guard let url = tab.pending ?? tab.pageAddress,
                  let configuration = Browser.extensionConfiguration(for: url, profileID: profileID) else { return false }
            return configuration.websiteDataStore === tab.store
        }
        return expected(one) && expected(other)
    }

    /// Each of `pages` put in `row` where its own tab for the pin was, and
    /// that tab in `owner`'s parked row where the page was: one page for the
    /// pin, and every row still with a tab for it, as its file and pins.json
    /// have it. Each row keeps the pin in front, or in its pair, if it was.
    private func bringPinPages(_ pages: [UUID: Tab], from owner: UUID, into row: inout Parked) {
        guard var theirs = parked[owner] else { return }
        for index in row.tabs.indices {
            let own = row.tabs[index]
            guard own.everywhere, let pin = own.pinID, let page = pages[pin],
                  let slot = theirs.tabs.firstIndex(where: { $0 === page }) else { continue }
            theirs.replaceTab(at: slot, with: own)
            row.replaceTab(at: index, with: page)
            // Open as well, it would run on out of sight, in a row that
            // never comes on screen with it: asleep, with its history.
            if own.built != nil, !own.asleep {
                if floating == own.id { land(covering: false) }
                if pictured == own.id { unpicture() }
                own.sleep(picture: nil)
            }
        }
        parked[owner] = theirs
    }

    /// Where space `index` lies in the map (SideBar.others), in pages from
    /// the one at `at`: in the spaces' order, but for one on its way in from
    /// further along (⌃1–⌃9), drawn where comingSlot says, and the one that
    /// lies there out of the way.
    func mapSlot(_ index: Int, from at: Int) -> Int {
        // The Library has the place before the rows (placeLibrary).
        if index < at, librarySlide.place == .moving { return 1000 }
        guard let coming = spaceComing, let from = spaces.firstIndex(where: { $0.id == coming }),
              comingSlot != from - at else { return index - at }
        if index == from { return comingSlot }
        return index - at == comingSlot ? 1000 : index - at
    }

    /// What a swipe draws `slot` pages along from the column's own: a
    /// space, by its place among them, one past the last for the card for
    /// a new one, nil where nothing is. In the column's map (mapSlot), here
    /// worked out for one slot rather than asked of every space, as it is
    /// at each step; in the bar only the one above or below, the space
    /// sliding in from further along on its own side (TabBar.beside).
    func pageDrawn(at slot: Int) -> Int? {
        let at = makingSpace ? spaces.count : (spaces.firstIndex { $0.id == spaceID } ?? 0)
        guard slot != 0 else { return at }
        // The Library: no space's colour, so the one on screen keeps its own.
        if slot < 0, librarySlide.place == .moving { return nil }
        let coming = spaceComing.flatMap { id in spaces.firstIndex { $0.id == id } }
        if !layout.sidebar {
            guard abs(slot) == 1 else { return nil }
            if slot == spaceStep, let coming { return coming }
        } else if let coming, comingSlot != coming - at {
            if slot == comingSlot { return coming }
            if at + slot == coming { return nil }
        }
        let index = at + slot
        if spaces.indices.contains(index) { return index }
        // The card, beside the last space alone (SwipeCard).
        return index == spaces.count && slot == 1 && drawsPage(after: at) ? index : nil
    }

    /// The two pages a swipe has in sight, and how far it has carried the
    /// rows from the one to the other, told to the washes (SwipeBlend) and
    /// the mark (SwipeToward) as the rows move or the spaces under them
    /// change. Nothing while they stand where they are, a hair off
    /// included (SpaceSwipe.land): then the wash is the browser's own
    /// (washSpace). Nor with Reduce Motion, or a Mac short of power
    /// (Motion.light): there the colour comes once the fingers let go, as
    /// it always did, in one change and not one a frame.
    func swipeShown() {
        let page = SpaceSwipe.page(self)
        guard prefs.usesSpaces, page > 0, abs(spaceSwipe) > SpaceSwipe.hair || spaceComing != nil else {
            swipeColours = nil
            return swipeStill()
        }
        // Asked as the rows set off, not at every step of their way.
        let colours = swipeColours ?? !(Motion.reduced || Motion.light)
        swipeColours = colours
        guard colours else { return swipeStill() }
        // The Library is the last page that way, pulled a little past its
        // place by the fingers or not.
        let library = librarySlide.place == .moving
        let travelled = library ? max(-spaceSwipe / page, -1) : -spaceSwipe / page
        let slot = Int(travelled.rounded(.down))
        let toward = travelled - CGFloat(slot)
        let near = pageDrawn(at: slot), far = pageDrawn(at: slot + 1)
        guard let either = near ?? far else { return swipeStill() }
        func space(_ at: Int) -> UUID? { spaces.indices.contains(at) ? spaces[at].id : nil }
        let ends = SwipeEnds(near: space(near ?? either), far: space(far ?? either),
                             nearAt: near ?? (library ? either : either - 1), farAt: far ?? either + 1)
        // In steps, however slowly the fingers go: each one told is the
        // washes drawn again, and a wash this faint has fewer shades to go
        // through than that.
        let step = (toward * SwipeToward.steps).rounded() / SwipeToward.steps
        if swipeToward.value != step { swipeToward.value = step }
        swipeBlend.show(ends, toward: toward)
    }

    private func swipeStill() {
        swipeBlend.show(nil, toward: 0)
        if swipeToward.value != 0 { swipeToward.value = 0 }
    }

    /// The icon a new space gets unless told: the first no space wears yet.
    var freeIcon: String {
        let used = Set(spaces.map(\.symbol))
        return Spaces.icons.first { !used.contains($0) } ?? "briefcase"
    }

    /// A new space — signed in where the others are, or with its own cookies
    /// and sign-ins, starting with a copy of theirs or afresh. By default it
    /// starts empty and on screen.
    /// With spaces off it turns them on, now and not when it was asked for:
    /// until there is a second space, a look at the card changes nothing.
    /// The tabs and pins there are stay in the space they were in.
    func addSpace(named name: String, icon: String? = nil, colour: Int = 0, signIns: SignInStart = .shared) {
        if !prefs.usesSpaces {
            prefs.usesSpaces = true
            // As from Settings: with Favorites on, the squares there are
            // become every space's. Before this one is there without them.
            gatherFavourites()
        }
        makingSpace = false
        let made = Space(id: UUID(), name: name, colour: colour, icon: icon ?? freeIcon, sharesSignIns: signIns == .shared,
                         profile: profileID == Profile.personalID ? nil : profileID)
        // The profile's first space is its home, not its permanent leftmost
        // position. A newly made space belongs at the right-hand end, even
        // after the home has been moved away from the start.
        spaces.append(made)
        Spaces.write(spaces, profile: profileID)
        // Before anything is loaded there, a tab moved to it included.
        if signIns == .copied { copySignIns(to: made) }
        if let afterSpaceCreated {
            self.afterSpaceCreated = nil
            afterSpaceCreated(made)
        } else {
            switchSpace(to: made.id, keepsPin: false)
        }
    }

    /// Dragged to another place among the dots. ⌃1–⌃9 follow the order.
    func moveSpace(_ id: UUID, to index: Int) {
        guard let from = spaces.firstIndex(where: { $0.id == id }), spaces.indices.contains(index), from != index else { return }
        spaces.move(fromOffsets: IndexSet(integer: from), toOffset: index > from ? index + 1 : index)
        Store.settings.set(true, forKey: "spaces.orderKept")
        Spaces.write(spaces, profile: profileID)
    }

    /// One place up (-1) or down (1), from Settings' arrows: the same move
    /// as the drag, so the order is kept and synced the same way.
    func moveSpace(_ id: UUID, by step: Int) {
        guard let from = spaces.firstIndex(where: { $0.id == id }) else { return }
        moveSpace(id, to: from + step)
    }

    /// "New Space…": the card for a new space, in the column or the bar.
    /// With spaces off as well: they come on once it is made (addSpace), so
    /// Escape or Cancel leaves everything as it was.
    func askForSpace(then onCreated: ((Space) -> Void)? = nil) {
        afterSpaceCreated = onCreated
        // The card comes in where the Library stands.
        if libraryOpen { libraryOpen = false }
        // In place, where the next space would come in, in the column or the
        // bar alike; a question only while the tabs are folded out of sight.
        if !folded || peeking {
            let here = spaces.firstIndex { $0.id == spaceID } ?? 0
            SpaceSwipe.shared.start(for: self)
            SpaceSwipe.shared.slide(self, to: spaces.count, from: here)
        } else {
            Ask.newSpace(
                apart: SignInCopy.apart(spaces, owns: Spaces.ownsStore),
                then: { name, signIns in self.addSpace(named: name, signIns: signIns) },
                cancelled: { self.cancelSpaceCreation() }
            )
        }
    }

    func cancelSpaceCreation() {
        afterSpaceCreated = nil
    }

    func renameSpace(_ id: UUID, to name: String) {
        guard let at = spaces.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        spaces[at].name = name
        Spaces.write(spaces, profile: profileID)
    }

    func setSpaceIcon(_ id: UUID, to icon: String) {
        guard let at = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces[at].icon = icon
        Spaces.write(spaces, profile: profileID)
    }

    func setSpaceColour(_ id: UUID, to colour: Int) {
        guard let at = spaces.firstIndex(where: { $0.id == id }), Spaces.colours.indices.contains(colour) else { return }
        spaces[at].colour = colour
        // A colour picked is the colour wanted: the gradient and the
        // colour of its own go.
        spaces[at].gradient = nil
        spaces[at].ownColour = nil
        Spaces.write(spaces, profile: profileID)
    }

    /// A colour of the space's own, from the colour well: in place of its
    /// colour and gradient, with the nearest of the colours kept beside it
    /// for a Search from before (Space.ownColour). One that doesn't read
    /// changes nothing.
    /// `writes` false while a point is being dragged on the picker's field:
    /// the window follows every move, and the list is written once, when
    /// it is let go (writeSpaces).
    func setSpaceOwnColour(_ id: UUID, to hex: String, writes: Bool = true) {
        guard var space = lookToChange(id, writes: writes), let lab = OKLab(hex: hex) else { return }
        let kept = lab.hex, nearest = Spaces.nearest(lab.held)
        guard space.ownColour != kept || space.colour != nearest || space.gradient != nil else { return }
        space.ownColour = kept
        space.colour = nearest
        space.gradient = nil
        dress(space, writes: writes)
    }

    /// The space's gradient, or none to go back to its colour. One that
    /// can't be drawn (fewer than two colours) is none.
    func setSpaceGradient(_ id: UUID, to gradient: SpaceGradient?, writes: Bool = true) {
        guard var space = lookToChange(id, writes: writes) else { return }
        let gradient = gradient.flatMap { $0.usable ? $0 : nil }
        guard space.gradient != gradient else { return }
        space.gradient = gradient
        dress(space, writes: writes)
    }

    /// The colours on the picker's field, as the space wears them: none is
    /// no colour, one a colour of its own, two or three a gradient that
    /// keeps the direction the space's had. Its grain stays as it was,
    /// the gradient's switch set to match (Space.wearGrain), however many.
    func setSpacePoints(_ id: UUID, to hexes: [String], writes: Bool = true) {
        guard var space = lookToChange(id, writes: writes) else { return }
        let colours = Array(hexes.compactMap { OKLab(hex: $0)?.hex }.prefix(SpaceGradient.most))
        let was = space
        space.keepGrain()
        switch colours.count {
        case 0:
            if space != was { dress(space, writes: true) }
            setSpaceColour(id, to: 0)
            return
        case 1:
            let lab = OKLab(hex: colours[0])
            space.ownColour = lab?.hex ?? colours[0]
            space.colour = lab.map { Spaces.nearest($0.held) } ?? space.colour
            space.gradient = nil
        default:
            let angle = was.gradient.flatMap { $0.usable ? $0.angle : nil } ?? SpaceGradient.defaultAngle
            space.gradient = SpaceGradient(colours: colours, angle: angle, grain: was.washGrain > 0)
        }
        guard space != was else { return }
        dress(space, writes: writes)
    }

    /// The direction the space's gradient runs, in degrees as CSS has them.
    func setSpaceAngle(_ id: UUID, to angle: Double, writes: Bool = true) {
        guard let gradient = lookToChange(id, writes: writes)?.gradient, gradient.usable, angle.isFinite else { return }
        var turned = gradient
        let whole = angle.truncatingRemainder(dividingBy: 360)
        turned.angle = whole < 0 ? whole + 360 : whole
        setSpaceGradient(id, to: turned, writes: writes)
    }

    /// How much grain lies over the space's colour or gradient (see
    /// Space.wearGrain), `writes` as the strength's.
    func setSpaceGrain(_ id: UUID, to amount: Double, writes: Bool = true) {
        guard var space = lookToChange(id, writes: writes) else { return }
        let was = space
        space.wearGrain(amount)
        guard space != was else { return }
        dress(space, writes: writes)
    }

    /// Light, dark, or as the app is: the window follows at once if the
    /// space is on screen (wearSpaceAppearance). Auto is kept as none.
    func setSpaceAppearance(_ id: UUID, to appearance: SpaceAppearance) {
        settleLook()
        guard let at = spaces.firstIndex(where: { $0.id == id }) else { return }
        let kept: SpaceAppearance? = appearance == .auto ? nil : appearance
        guard spaces[at].appearance != kept else { return }
        spaces[at].appearance = kept
        Spaces.write(spaces, profile: profileID)
    }

    /// The grain the space shows, written down as its own amount before
    /// what it wears changes (Space.keepGrain).
    func keepGrain(_ at: Int) {
        guard spaces.indices.contains(at) else { return }
        var space = spaces[at]
        space.keepGrain()
        if space != spaces[at] { spaces[at] = space }
    }

    /// How strongly the space's colour or gradient washes the chrome (see
    /// Space.wear). `writes` false, while the dial is being pulled: the
    /// window follows every move, and the list is written once, when it is
    /// let go.
    func setSpaceStrength(_ id: UUID, to strength: SpaceStrength, writes: Bool = true) {
        guard var space = lookToChange(id, writes: writes) else { return }
        let was = space
        space.wear(strength)
        guard space != was else { return }
        dress(space, writes: writes)
    }

    /// The space a change to its look starts from: as a drag has carried
    /// it so far (LookDraft). A change that is written takes the drag's
    /// moves into the list first.
    private func lookToChange(_ id: UUID, writes: Bool) -> Space? {
        if writes { settleLook() }
        return spaces.first { $0.id == id }.map(lookDraft.over)
    }

    /// A space's look changed: into the list and written; or, while a drag
    /// is under way (`writes` false: a slider pulled, a point or the rim's
    /// knob carried), into the drag's draft alone, which the washes, the
    /// picker and the field follow (LookDraft), and nothing else in the
    /// window is drawn again for it. Each step drew the whole window, its
    /// column and every Settings row, when the list changed at every one
    /// (Tests/look_pace.py).
    private func dress(_ space: Space, writes: Bool) {
        guard let at = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        if writes {
            spaces[at] = space
            Spaces.write(spaces, profile: profileID)
        } else {
            let listed = spaces[at]
            whileDragged { lookDraft.carry(space, over: listed) }
        }
    }

    /// A drag's draft, into the list: what it was let go at is the space's.
    /// Unwritten (writeSpaces writes it).
    func settleLook() {
        guard let carried = lookDraft.space, let at = spaces.firstIndex(where: { $0.id == carried.id }) else { return }
        whileDragged { spaces[at] = carried }
        // Whatever the list had, the draft is done with (spaces' didSet).
        lookDraft.drop()
    }

    /// The spaces as the window has them, written: the dial let go.
    func writeSpaces() {
        settleLook()
        Spaces.write(spaces, profile: profileID)
    }

    func setSpaceDownloads(_ id: UUID, to folder: URL?) {
        guard let at = spaces.firstIndex(where: { $0.id == id }) else { return }
        spaces[at].downloads = folder?.path
        Spaces.write(spaces, profile: profileID)
    }

    /// The profile's first space: the one a window shows with spaces off.
    /// It is identified by its id, not the first list position, because the
    /// spaces can be reordered; one gone from the list falls to the first.
    var homeSpaceID: UUID {
        let home = Profiles.shared.profile(profileID).home
        return spaces.contains { $0.id == home } ? home : spaces.first?.id ?? home
    }

    /// Whether a space can be deleted: any, as long as the profile keeps
    /// one. Its last is deleted with the profile (see SpaceMenu).
    func canDeleteSpace(_ id: UUID) -> Bool {
        spaces.count > 1 && spaces.contains { $0.id == id }
    }

    /// A space, its tabs, and its cookies and sign-ins, gone. Any space of
    /// the profile can go, its home included, as in Arc: the next one in
    /// the order becomes the home, signed in where it was. A space signed
    /// in with the others has no store of its own, so nothing is erased.
    /// Its tabs and pins can be brought back for a while (see
    /// BringBackSpace.swift). `bySync`: it was deleted on another Mac.
    func deleteSpace(_ id: UUID, bySync: Bool = false) {
        guard canDeleteSpace(id) else { return }
        // First of all, with everything still in it. Not to be kept, it isn't
        // deleted: the question said it could be brought back. One deleted
        // on another Mac goes all the same.
        if let space = spaces.first(where: { $0.id == id }), !DeletedSpace.keep(space, asked: self, bySync: bySync), !bySync {
            return announce("“\(space.name)” wasn't deleted: a copy of it couldn't be saved")
        }
        // Asked before the list changes: whether its store is its own or
        // the profile's, which stays.
        let shared = !Spaces.ownsStore(id)
        let home = homeSpaceID
        let next = spaces.first { $0.id != id }?.id ?? home
        if spaceID == id { switchSpace(to: id == home ? next : home) }
        closeParkedSpace(id)
        if id == home, let at = spaces.firstIndex(where: { $0.id == next }) {
            // A space from before the sign-in choice has a store of its own:
            // said so now, for it to keep it as the home.
            if spaces[at].sharesSignIns == nil { spaces[at].sharesSignIns = false }
            Profiles.shared.rehome(profileID, to: next)
        }
        spaces.removeAll { $0.id == id }
        Spaces.write(spaces, profile: profileID)
        // The first space's session is the one there was before spaces:
        // emptied rather than removed.
        if id == Space.firstID {
            Session.write(now: true, space: id, Session.Shape(tabs: [], active: 0))
        } else {
            Session.erase(space: id)
        }
        // Gone from the other windows too: their rows there, and the space
        // itself if one was showing it (the list's change moves it).
        for other in Browsers.all where other !== self { other.forget(space: id) }
        // And from the windows closed: its tabs don't come back with them.
        Browsers.forgetClosed(of: profileID, in: [id], since: .distantPast)
        Pins.forget(id)
        // A space signed in with the others has nothing of its own to erase:
        // its cookies are theirs.
        if !shared { Spaces.erase(id) }
    }

    /// Spaces turned off: back to the first one. The others are kept, in
    /// case they are turned on again.
    func leaveSpaces() {
        enter(homeSpaceID)
        for (_, row) in parked { for tab in row.tabs { tab.close() } }
        parked = [:]
    }
}

/// A space's look while a drag on its colour picker changes it: a slider
/// pulled, a point or the rim's knob carried (Browser.dress). The washes,
/// the picker and its field follow it; nothing else in the window hears a
/// step, as nothing else changes with one. Let go, it goes into the list
/// (Browser.settleLook), and the window is drawn once more.
@MainActor
final class LookDraft: ObservableObject {
    /// The space as the drag has carried it.
    @Published private(set) var space: Space?
    /// The space as the list had it when the drag started. Changed there by
    /// anything else (a look chosen, Escape, a sync), the draft gives way.
    private var base: Space?

    /// For the views that follow no window (SpaceWash(look:)).
    static let none = LookDraft()

    func carry(_ space: Space, over listed: Space) {
        if self.space?.id != space.id || base == nil { base = listed }
        guard self.space != space else { return }
        self.space = space
    }

    func drop() {
        base = nil
        if space != nil { space = nil }
    }

    /// LISTED as the drag has it, if it is the one carried.
    func over(_ listed: Space) -> Space {
        if let space, space.id == listed.id { return space }
        return listed
    }

    /// What a wash of the space with id ID wears while it is carried, as
    /// Browser.wash, washStrength and washGrain have it; nil when it isn't.
    func worn(_ id: UUID?) -> (look: SpaceLook?, strength: SpaceStrength, grain: Double)? {
        guard let id, let space, space.id == id else { return nil }
        let look = space.look
        return (look, look == nil ? .subtle : space.washStrength, look == nil ? 0 : space.washGrain)
    }

    /// The list changed: a change to the carried space made anywhere else
    /// wins over the drag's.
    func listChanged(_ spaces: [Space]) {
        guard let base, spaces.first(where: { $0.id == base.id }) != base else { return }
        drop()
    }
}

// MARK: - the dot

/// The space on screen, as its icon: at the column's foot, or before the
/// tabs in the row. One icon however many spaces there are; a click opens
/// the menu. When the space changes the icon turns over the way the spaces
/// went — out on one side, the next one in from the other.
/// A space's colour, or its gradient, laid faintly over the chrome's own
/// ground. Handed the look rather than reading it off the browser, so it
/// is drawn again only when the look changes, not on everything the
/// browser announces; under a swipe, the two pages in sight, the one's
/// colour going over into the other's as the rows go (SwipeBlend). A change
/// crossfades once and is done: nothing runs while it stays.
struct SpaceWash: View {
    let look: SpaceLook?
    /// The spaces, for the looks of the two a swipe has in sight; none
    /// where no swipe is followed.
    private let spaces: [Space]
    @ObservedObject private var blend: SwipeBlend
    private let toward: SwipeToward
    /// A drag on the colour picker, and the space whose look this wears:
    /// while that space's look is pulled, the wash follows the drag rather
    /// than the window's look (Browser.dress).
    @ObservedObject private var draft: LookDraft
    private let washing: UUID?
    /// On a page rather than behind the tabs (PageGround): the same look,
    /// a share of its strength (Spaces.pageShare) as far up the dial as
    /// Spaces.pageMost, and no grain, which that faint is not seen and
    /// still costs its layer.
    private let hint: Bool
    @Environment(\.colorScheme) private var scheme
    /// Its place on the dial: set for the whole window (see washStrength).
    @Environment(\.washStrength) private var strength
    /// Its grain, the same way (washGrain).
    @Environment(\.washGrain) private var grain

    /// One look alone, whatever a swipe does: the picker's preview. With
    /// BROWSER, the window's look, following a drag on its picker.
    init(look: SpaceLook?, following browser: Browser? = nil) {
        self.look = look
        spaces = []
        blend = .still
        toward = .still
        draft = browser?.lookDraft ?? .none
        washing = browser?.washSpaceID
        hint = false
    }

    init(_ browser: Browser, hint: Bool = false) {
        self.hint = hint
        look = browser.wash
        spaces = browser.spaces
        blend = browser.swipeBlend
        toward = browser.swipeToward
        draft = browser.lookDraft
        washing = browser.washSpaceID
    }

    var body: some View {
        // Counted apart: a page's hint is no part of what the chrome draws.
        let _ = Bench.count(hint ? "wash.page" : "wash")
        let dark = scheme == .dark
        let ends = blend.ends
        let worn = onPage(draft.worn(washing) ?? (look, strength, look == nil ? 0 : grain))
        let near = ends.map { onPage(SwipeEnds.worn($0.near, in: spaces)) } ?? worn
        // The same on both sides, as with no colours at all: nothing to
        // fade, and nothing here drawn again as the rows go.
        let far = ends.map { onPage(SwipeEnds.worn($0.far, in: spaces)) }.flatMap { $0 == near ? nil : $0 }
        ZStack {
            layer(near)
                .modifier(SwipeWeight(toward: far == nil ? .still : toward, side: far == nil ? nil : .near,
                                      under: far?.look == nil ? 0 : far?.strength.opacity(dark: dark) ?? 0))
            if let far {
                layer(far).modifier(SwipeWeight(toward: toward, side: .far))
            }
        }
        .opacity(hint ? Spaces.pageShare : 1)
        .allowsHitTesting(false)
        // Inside the two below, so it has the last word: from one pair of
        // pages to the next the rows have carried the colour there already,
        // and crossfaded again, it came a beat after them.
        .transaction(value: ends) { $0.animation = nil }
        .animation(Motion.quick, value: worn.look)
        .animation(Motion.quick, value: worn.strength)
        .animation(Motion.quick, value: worn.grain)
    }

    /// What a page's hint wears of WORN: the dial no further than
    /// Spaces.pageMost, and no grain. Behind the tabs, all of it.
    private func onPage(_ worn: (look: SpaceLook?, strength: SpaceStrength, grain: Double))
        -> (look: SpaceLook?, strength: SpaceStrength, grain: Double) {
        guard hint else { return worn }
        return (worn.look, worn.strength.level > Spaces.pageMost.level ? Spaces.pageMost : worn.strength, 0)
    }

    private func layer(_ worn: (look: SpaceLook?, strength: SpaceStrength, grain: Double)) -> some View {
        ZStack {
            colour(worn)
            if worn.look != nil, worn.grain > 0 {
                GrainLayer(amount: worn.grain, strength: worn.strength)
            }
        }
    }

    /// Whether a drag on the picker is carrying this wash's look.
    private var carried: Bool { draft.worn(washing) != nil }

    @ViewBuilder private func colour(_ worn: (look: SpaceLook?, strength: SpaceStrength, grain: Double)) -> some View {
        let dark = scheme == .dark
        switch worn.look {
        case .colour(let colour)?:
            if Spaces.wash(colour, dark: dark) != nil {
                Spaces.toned(colour, worn.strength, dark: dark).opacity(worn.strength.opacity(dark: dark))
            }
        case .own(let lab)?:
            Spaces.toned(lab, worn.strength, dark: dark).opacity(worn.strength.opacity(dark: dark))
        case .gradient(let gradient)?:
            // One gradient for another crossfades, as a colour does; one
            // carried by a drag is the same view moved on, not a new one
            // built at every step.
            GradientWash(gradient: gradient, strength: worn.strength)
                .id(carried ? nil : gradient)
                .transition(.opacity)
        case nil:
            EmptyView()
        }
    }
}

/// What a blank tab and a page of Lun's own lie on: the deep ground
/// (Palette.deep, white in a light window) and a hint of the space's colour
/// or gradient over it, run across the whole window as the column's is, so
/// the two are parts of one. Without a window to ask (a page in a peek),
/// the deep ground alone.
struct PageGround: View {
    var browser: Browser?

    var body: some View {
        ZStack {
            Palette.deep
            if let browser { Hint(browser: browser) }
        }
    }

    /// Watches the window itself: nothing above a blank tab does (Page
    /// watches its tab), and a wash made once kept the look it was made
    /// with, through a change of the space's colour and a switch of space.
    private struct Hint: View {
        @ObservedObject var browser: Browser

        var body: some View { SpaceWash(browser, hint: true) }
    }
}

/// The deep ground under what stands above the page in its card (the
/// address row, the tab standing on the card), where the tab in front lies
/// on it: one surface from the row down, where the row's own grey was a
/// lighter band across the top of a deep page. Nothing over a web page: the
/// card's ground shows there, as it did.
struct DeepUnder: View {
    @ObservedObject var browser: Browser

    var body: some View {
        if let tab = browser.active { Front(tab: tab, browser: browser) }
    }

    /// Watches the tab: it goes from blank to a page of the web without
    /// the window announcing anything.
    private struct Front: View {
        @ObservedObject var tab: Tab
        let browser: Browser

        var body: some View {
            if tab.liesDeep { PageGround(browser: browser) }
        }
    }
}

struct SpaceDot: View {
    @ObservedObject var browser: Browser
    @Environment(\.greys) private var greys
    @State private var hovering = false
    /// What is drawn, a step behind the browser: the space changes in a
    /// frame with nothing animated (see SpaceSwipe.slide), and the icon
    /// turns over just after, on a change of its own.
    @State private var shown: (key: String, symbol: String)?
    /// The space's name, for a moment after a switch (see naming()).
    @State private var named: String?
    @State private var naming = 0
    /// Its name beside it after a switch; off where something else says it.
    var names = true

    static let width: CGFloat = 26

    /// The space on its way in, from the moment its rows and colour come
    /// (Browser.spaceHeading), or the one on screen. By spaceID, the icon
    /// turned over only once the space was taken, when the hand had been
    /// still a moment, under rows and a colour that were already the new
    /// space's (idea 954).
    private var space: Space { browser.washSpace }
    private var symbol: String { browser.makingSpace ? "plus" : space.symbol }
    private var key: String { browser.makingSpace ? "new" : "\(space.id.uuidString)-\(space.symbol)" }
    /// The space's colour, if it has one; none while a new one is being made.
    private var tint: Color? { browser.makingSpace ? nil : space.tint }

    var body: some View {
        Button { SpaceMenu.show(for: browser) } label: {
            ZStack {
                Image(systemName: shown?.symbol ?? symbol)
                    .font(.system(size: 12, weight: .medium))
                    // Hovered and at rest as the doors beside it are (Door, idea 1034).
                    .foregroundStyle(tint ?? (hovering ? Palette.ink : greys.muted))
                    .id(shown?.key ?? key)
                    // The way the tabs go: sideways in the column; in the bar
                    // across the top, up for the next space, down going back.
                    .transition(.push(from: browser.sidebar
                        ? (browser.spaceStep > 0 ? .trailing : .leading)
                        : (browser.spaceStep > 0 ? .bottom : .top)))
            }
            .frame(width: SpaceDot.width, height: 26)
            .clipped()
            .background(
                // A coloured space's dot sits on a wash of its colour, enough
                // to tell spaces apart at the edge of the eye.
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.map { $0.opacity(hovering ? 0.24 : 0.14) } ?? (hovering ? greys.hover : .clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(Gives(to: 0.88))
        .onHover { hovering = $0 }
        .animation(Motion.quick, value: space.look)
        .help("\(browser.space.name) — \(KeyCombo.spacesOnCommand ? "⌘1–⌘9" : "⌃1–⌃9"), or two fingers \(browser.sidebar ? "sideways" : "up or down") over the tabs, to switch")
        .onChange(of: key) { _, now in
            let symbol = symbol
            DispatchQueue.main.async {
                // With Reduce Motion on, the new icon is simply there.
                withAnimation(Motion.carry) { shown = (now, symbol) }
            }
        }
        // Not where another profile's window brought you: that is a change
        // of profile, which the badge beside it shows (idea 1114).
        .onChange(of: browser.spaceID) { _, now in if names, !browser.arrivedQuietly(at: now) { name() } }
        // The name, beside the icon that stands for it, the moment you get
        // there — right of it in the bar, over the first tabs (below, the
        // page would cover it), above it at the column's foot — and
        // gone again: the icon alone is what stays. Over whatever is there,
        // taking no click and moving nothing.
        .overlay(alignment: browser.sidebar ? .bottomLeading : .leading) {
            if let named {
                Text(named)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .elevated(.lift, in: Capsule())
                    .offset(x: browser.sidebar ? 0 : SpaceDot.width + 4, y: browser.sidebar ? -30 : 0)
                    .allowsHitTesting(false)
                    .transition(.row(from: browser.sidebar ? .bottomLeading : .leading))
            }
        }
        .hoverGround(hovering)
        .animation(Motion.quick, value: named)
    }

    /// Every name shown so, on a test run, for a probe to read.
    @MainActor static var namesShown: [String] = []

    private func name() {
        guard !browser.makingSpace else { return }
        naming += 1
        let turn = naming
        named = browser.space.name
        if Store.testing { Self.namesShown.append(browser.space.name) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            guard turn == naming else { return }
            named = nil
        }
    }
}

/// Where a window's space would show, a private window's mark instead
/// (#352): the eye shut, as its tabs wear it, on the private wash.
struct PrivateMark: View {
    @Environment(\.greys) private var greys

    var body: some View {
        Image(systemName: "eye.slash")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: SpaceDot.width, height: 26)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(greys.wash))
            .help("A private window: no history, no session, nothing kept once it closes")
            .accessibilityElement()
            .accessibilityLabel("Private window")
    }
}

/// The space on screen, by name, before the tabs across the top: a dot of
/// its colour and what it is called. A click opens the spaces' menu.
struct SpaceName: View {
    @Environment(\.greys) private var greys
    @ObservedObject var browser: Browser
    @State private var hovering = false

    private var space: Space { browser.washSpace }

    var body: some View {
        Button { SpaceMenu.show(for: browser) } label: {
            HStack(spacing: 6) {
                Circle().fill(space.tint ?? greys.muted).frame(width: 7, height: 7)
                Text(browser.makingSpace ? "New Space" : space.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: 120)
                    .fixedSize()
            }
            .padding(.leading, 8)
            .padding(.trailing, 10)
            .frame(height: 24)
            .background(hovering ? greys.pinLive : greys.tile, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.98))
        .onHover { hovering = $0 }
        .hoverGround(hovering)
        .help("\(browser.space.name) — \(KeyCombo.spacesOnCommand ? "⌘1–⌘9" : "⌃1–⌃9"), or two fingers up or down over the tabs, to switch")
        .accessibilityLabel("Space: \(space.name)")
    }
}

/// Every space as a button of its own, beside the bookmarks: one click to
/// any of them, where the dot took a click and a pick from its menu. The
/// one on screen is marked, and a click on it opens the dot's menu, so New
/// Space… and the rest stay a click away from here too. In the spaces'
/// own order, the swipe's and ⌃1–⌃9's, so a button never moves when you
/// switch. They stand in for the dot, with Settings › Spaces › One
/// button per space (Preferences.spaceButtons).
///
/// A button dragged along the row moves its space (#247): the others stand
/// aside as it passes, with a tap for each, and letting go is
/// Browser.moveSpace. Nothing is moved until then, so Escape, or letting go
/// off the row, leaves the order as it was, and no drag ever switches
/// space. A press that moves less than SpaceCarry.slop is the click it
/// always was. Move Left and Move Right stay in the menu, for the keys and
/// VoiceOver.
///
/// In the column of icons a + follows the last of them (NewSpaceButton),
/// not one of the row: never carried or marked, nor a place a carried
/// button can land. The foot's row has it at its far end instead, across
/// from the Library (SideFoot).
struct SpaceButtons: View {
    @ObservedObject var browser: Browser
    /// The pages a swipe has in sight, the mark on its way between their
    /// buttons (SpaceMark).
    @ObservedObject private var blend: SwipeBlend
    /// One above the other, in the column of icons.
    var vertical = false
    /// Narrower than 26 each, down to 20, where the row has less room than
    /// that: the column's foot, narrowed (idea 1010).
    var squeezes = false
    /// The + after the last of them.
    var plus = true

    /// Between one button and the next.
    static let gap: CGFloat = 2
    /// Where the foot's buttons are drawn in the window, for the tests.
    @MainActor static var drawnForDrop: [UUID: CGRect] = [:]
    /// Where the + is drawn in the window, for the tests; nil without one.
    @MainActor static var drawnNew: CGRect?

    init(browser: Browser, vertical: Bool = false, squeezes: Bool = false, plus: Bool = true) {
        self.browser = browser
        blend = browser.swipeBlend
        self.vertical = vertical
        self.squeezes = squeezes
        self.plus = plus
    }

    /// The button in hand, nil at rest.
    @State private var carry: SpaceCarry?
    /// The row's length as laid out, for how far one button is from the next.
    @State private var length: CGFloat = 0
    /// Put back by SwiftUI when the drag is called off as well as when it
    /// ends (see CarryGuard).
    @GestureState private var carrying = false
    @State private var ticket = UUID()
    /// Escape put it back with the button still down: the rest of that
    /// drag moves nothing.
    @State private var calledOff = false
    @State private var escape: Any?
    private static let row = "spaceButtons"

    /// How many buttons are drawn, the + among them, for the foot to make
    /// room for them. One space still has its button: it is the way to the
    /// menu now that the dot is gone.
    @MainActor static func count(_ prefs: Preferences, _ spaces: [Space], plus: Bool = true) -> Int {
        prefs.showsSpaceButtons ? spaces.count + (plus && makesSpace(prefs, spaces) ? 1 : 0) : 0
    }

    /// The + after the last space: wherever the spaces have their buttons.
    /// Not with the single dot, whose menu has New Space… a click away, nor
    /// in a private window, which has no spaces (Browser.everySpace).
    @MainActor static func makesSpace(_ prefs: Preferences, _ spaces: [Space]) -> Bool {
        prefs.showsSpaceButtons && !spaces.isEmpty
    }

    var body: some View {
        // With profiles in one window, every profile's spaces, in the order
        // ⌃1–⌃9 count through them: a click on another profile's does what
        // its ⌃N does, that profile's window taking this one's place. This
        // window's own begin at `first`; only they are carried and moved.
        let row = browser.everySpace
        // Every button drawn, the + too: in the row's own layout, so it is
        // squeezed as they are, and its length shared among all of them.
        let drawn = SpaceButtons.count(browser.prefs, row, plus: plus)
        if drawn > 0 {
            let first = row.firstIndex { $0.id == browser.spaces.first?.id } ?? 0
            let layout = vertical ? AnyLayout(VStackLayout(spacing: SpaceButtons.gap)) : AnyLayout(HStackLayout(spacing: SpaceButtons.gap))
            // The one a click is taking you to, or the one on screen, is the
            // one chosen; under the fingers the mark goes ahead of it.
            let chosen = browser.spaceHeading ?? browser.spaceID
            layout {
                ForEach(Array(row.enumerated()), id: \.element.id) { index, space in
                    let own = browser.spaces.indices.contains(index - first)
                    let aside = own ? carry?.offset(of: index - first) ?? 0 : 0
                    let held = carry?.id == space.id
                    SpaceButton(browser: browser, space: space, index: index, own: own,
                                ends: blend.ends, current: space.id == chosen,
                                landed: own ? browser.landings.beat(on: space.id) : nil, squeezes: squeezes)
                        .offset(x: vertical ? 0 : aside, y: vertical ? aside : 0)
                        // Under the hand exactly; the others slide.
                        .transaction { if held, carry?.onRow == true { $0.animation = nil } }
                        .zIndex(held ? 1 : 0)
                        .environment(\.carried, held)
                        // Before the button's own press: once the pointer
                        // has moved, letting go is not a click on it.
                        // Another profile's spaces are moved in its window.
                        .highPriorityGesture(drag(space, from: index - first, along: drawn), including: own ? .all : .subviews)
                }
                if plus, SpaceButtons.makesSpace(browser.prefs, row) {
                    NewSpaceButton(browser: browser, squeezes: squeezes)
                }
            }
            .coordinateSpace(.named(SpaceButtons.row))
            .onGeometryChange(for: CGFloat.self) { vertical ? $0.size.height : $0.size.width } action: { length = $0 }
            .onChange(of: carrying) { _, now in
                guard !now else { return }
                calledOff = false
                if CarryGuard.close(ticket) { putDown(moving: false) }
            }
        }
    }

    /// Measured along the row itself, not from the button: the button in
    /// hand moves under the pointer, and would report no travel at all.
    /// `index` among this window's own spaces, `buttons` on the whole row,
    /// the + with them: it is never a place to land.
    private func drag(_ space: Space, from index: Int, along buttons: Int) -> some Gesture {
        DragGesture(minimumDistance: SpaceCarry.slop, coordinateSpace: .named(SpaceButtons.row))
            .updating($carrying) { _, carrying, _ in carrying = true }
            .onChanged { value in
                guard !calledOff else { return }
                var next = carry ?? SpaceCarry(id: space.id, from: index, count: browser.spaces.count,
                                               step: SpaceCarry.step(length: length, count: buttons))
                if carry == nil {
                    CarryGuard.open(ticket) { putDown(moving: false) }
                    watchEscape()
                }
                next.along = vertical ? value.translation.height : value.translation.width
                next.across = vertical ? value.translation.width : value.translation.height
                let passed = next.over != (carry?.over ?? index)
                // One tap for each button it passes, as a dragged tab gives.
                if passed, next.onRow { Touch.tap(.notch) }
                withAnimation(passed || next.onRow != carry?.onRow ? Motion.settle : nil) { carry = next }
            }
            .onEnded { _ in
                calledOff = false
                if CarryGuard.close(ticket) { putDown(moving: true) }
            }
    }

    /// Let go, or called off: into the place it is over, or back in its own.
    private func putDown(moving: Bool) {
        if let escape { NSEvent.removeMonitor(escape) }
        escape = nil
        guard let carry else { return }
        withAnimation(Motion.settle) {
            self.carry = nil
            if moving, let landing = carry.landing { browser.moveSpace(carry.id, to: landing) }
        }
    }

    /// Escape, while a button is in hand, puts it back and goes no further.
    private func watchEscape() {
        guard escape == nil else { return }
        escape = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 53 else { return event }
            MainActor.assumeIsolated {
                calledOff = true
                if CarryGuard.close(ticket) { putDown(moving: false) }
            }
            return nil
        }
    }
}

/// A space's button carried along its row (SpaceButtons): where the hand
/// has taken it, the place it is over, and how far the others stand aside.
/// Nothing here moves a space; letting go on `landing` does.
struct SpaceCarry: Equatable {
    /// The space in hand, and the place it was picked up from.
    let id: UUID
    let from: Int
    /// The row: how many buttons it can go among (this window's own, with
    /// other profiles' beside them), and how far one is from the next.
    let count: Int
    let step: CGFloat
    /// How far the hand has taken it: along the row, and off its line.
    var along: CGFloat = 0
    var across: CGFloat = 0

    /// How far the pointer moves before a press is a carry: short of this
    /// it is still a click.
    static let slop: CGFloat = 4
    /// How far off the row the hand may be, beside it or past either end,
    /// and still be on it: a button's own size.
    static let reach: CGFloat = 26

    /// From one button to the next in a row this long: the buttons share
    /// it evenly, two points between them.
    static func step(length: CGFloat, count: Int) -> CGFloat {
        count > 0 ? (length + 2) / CGFloat(count) : 0
    }

    /// As far as it can go toward the row's start and its end.
    private var least: CGFloat { -CGFloat(from) * step }
    private var most: CGFloat { CGFloat(count - 1 - from) * step }

    /// The hand is on the row: letting go here moves the button.
    var onRow: Bool {
        abs(across) <= SpaceCarry.reach && along >= least - SpaceCarry.reach && along <= most + SpaceCarry.reach
    }

    /// The place it is over: its own again once the hand is off the row.
    var over: Int {
        guard onRow, step > 0 else { return from }
        return min(count - 1, max(0, from + Int((along / step).rounded())))
    }

    /// Where letting go puts it; nil leaves the order as it is.
    var landing: Int? { over == from ? nil : over }

    /// How far the button at `index` is drawn from its place: the one in
    /// hand under the pointer, kept to the row; each one it has passed, a
    /// place toward where it came from.
    func offset(of index: Int) -> CGFloat {
        if index == from { return onRow ? min(most, max(least, along)) : 0 }
        if index > from, index <= over { return -step }
        if index < from, index >= over { return step }
        return 0
    }
}

/// A space's icon on its button: in its colour and on a wash of it where the
/// space is the one on screen. The others have a quiet touch of theirs
/// (Space.resting), to be found by, and a space without a colour is grey:
/// the wash alone says which one you're in. Under a swipe the
/// wash goes from icon to icon with the rows: the
/// one of the space they leave fades as the one of the space they bring
/// comes, where a mark slid along the row would stand in the gap between two
/// icons halfway. With the Library in the column no space is on screen, and
/// every icon is at rest. On its own, as SwipeShift is: at each step only the
/// icons are drawn again, the buttons left as they are.
struct SpaceMark: View {
    @ObservedObject var toward: SwipeToward
    @ObservedObject var slide: LibrarySlide
    let space: UUID
    /// The pages a swipe has in sight, if one is under way.
    let ends: SwipeEnds?
    /// The space on screen, or a click's on its way to.
    let chosen: Bool
    let symbol: String
    /// The space's colour, if it has one.
    let tint: Color?
    /// The same while another space is on screen (Space.resting).
    let resting: Color?
    let hovering: Bool
    @Environment(\.greys) private var greys

    /// How much of the doors' grey an icon at rest has.
    static let dimmed: CGFloat = 0.75

    /// How lit the icon is, 0 to 1: the near page's less as the
    /// far one's comes, `toward` of the way from one to the other; the one
    /// on screen whole while nothing moves. Where a page is the card for a
    /// new space, or nothing, the other keeps its wash; where it is the
    /// Library, the wash goes as it comes.
    static func share(of space: UUID, ends: SwipeEnds?, toward: CGFloat, chosen: Bool, library: LibrarySlide.Place, coming: Bool) -> CGFloat {
        let toward = min(max(toward, 0), 1)
        switch library {
        case .open: return 0
        case .moving:
            // Not told with the rows (Reduce Motion, a Mac short of power):
            // over at once, by a fade.
            guard let ends else { return chosen && !coming ? 1 : 0 }
            return space == ends.far ? toward : 0
        case .away: break
        }
        guard let ends else { return chosen ? 1 : 0 }
        guard let near = ends.near, let far = ends.far, near != far else { return space == ends.near ?? ends.far ? 1 : 0 }
        return space == near ? 1 - toward : space == far ? toward : 0
    }

    var body: some View {
        let share = SpaceMark.share(of: space, ends: ends, toward: toward.value, chosen: chosen, library: slide.place, coming: slide.coming)
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint?.opacity(0.18) ?? greys.wash)
                .opacity(share)
            // From rest to the colour, one over the other.
            icon.foregroundStyle(hovering ? Palette.ink : resting ?? greys.muted)
                .opacity((hovering || resting != nil ? 1 : SpaceMark.dimmed) * (1 - share))
            icon.foregroundStyle(tint ?? Palette.ink).opacity(share)
        }
        // A switch the rows don't carry it through: over to the other
        // icon as the colour comes. Under a swipe the rows set its pace.
        .animation(ends == nil ? Motion.quick : nil, value: share)
    }

    /// As the Library's and the + beside it are drawn.
    private var icon: some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .medium))
    }
}

/// The column's foot as a place to let a carried tab go (#684): each
/// button tells the column where it is drawn, and the one a tab is held
/// over lights up. Given to the foot's buttons alone.
struct SpaceDrop {
    let frames: ColumnFrames
    let lit: UUID?
}

private struct SpaceDropKey: EnvironmentKey {
    static let defaultValue: SpaceDrop? = nil
}

extension EnvironmentValues {
    var spaceDrop: SpaceDrop? {
        get { self[SpaceDropKey.self] }
        set { self[SpaceDropKey.self] = newValue }
    }
}

/// The + at the far end of the column's foot, or after the last space's
/// button in the column of icons: a small menu of what can be made here, a
/// space, a folder or a tab (ColumnMenu.making). As large as a space's
/// button, and squeezed with them.
struct NewSpaceButton: View {
    @Environment(\.greys) private var greys
    let browser: Browser
    var squeezes = false
    @State private var hovering = false

    /// How the menu comes up; a test reads it instead, a menu on screen
    /// waiting for a hand.
    @MainActor static var present: (NSMenu, Browser) -> Void = { menu, browser in
        menu.popUp(atScreen: NSEvent.mouseLocation, over: browser.window)
    }

    private var make: () -> Void {
        { [browser] in
            let menu = ColumnMenu.making(for: browser)
            // Nothing to choose between: straight to it.
            if menu.numberOfItems == 1 { menu.performActionForItem(at: 0) } else { NewSpaceButton.present(menu, browser) }
        }
    }

    var body: some View {
        Button(action: make) {
            Image(systemName: "plus")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? Palette.ink : greys.muted)
                .frame(minWidth: squeezes ? 20 : 26, idealWidth: 26, maxWidth: 26, minHeight: 26, maxHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hovering ? greys.hover : .clear)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.88))
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) {
            if Store.testing { SpaceButtons.drawnNew = $0 }
        }
        .onDisappear { if Store.testing { SpaceButtons.drawnNew = nil } }
        .onHover { hovering = $0 }
        .hoverGround(hovering)
        .help("New\u{2026}")
        .accessibilityLabel("New")
        .accessibilityHint("A space, a folder or a tab")
    }
}

private struct SpaceButton: View {
    @Environment(\.greys) private var greys
    @Environment(\.spaceDrop) private var drop
    let browser: Browser
    let space: Space
    /// Its place on the row, the N of its ⌃N.
    let index: Int
    /// This window's profile's, not another's beside them.
    var own = true
    /// The pages a swipe has in sight, for its mark (SpaceMark).
    let ends: SwipeEnds?
    /// The one on screen, or a click's on its way to: what a click on it,
    /// its tip and VoiceOver go by, so none of them changes under the
    /// fingers before the space does.
    let current: Bool
    /// A tab just sent to it (Landings).
    var landed: Int?
    var squeezes = false
    @State private var hovering = false

    /// A tab is held over it, and letting go moves the tab here.
    private var dropping: Bool { own && drop?.lit == space.id }

    var body: some View {
        Button {
            // With the Library in front of it, back to it.
            if current, !browser.libraryOpen { SpaceMenu.show(for: browser) } else { browser.goToSpace(space.id) }
        } label: {
            // Its icon in a touch of its colour, the one on screen on a
            // wash of it (SpaceMark). Its name is in the tooltip.
            SpaceMark(toward: browser.swipeToward, slide: browser.librarySlide, space: space.id, ends: ends,
                      chosen: current, symbol: space.symbol, tint: space.tint,
                      resting: space.resting, hovering: hovering)
                .frame(minWidth: squeezes ? 20 : 26, idealWidth: 26, maxWidth: 26, minHeight: 26, maxHeight: 26)
                .background {
                    if let landed {
                        Warmth(landings: browser.landings, place: space.id, beat: landed, tint: space.tint, corner: 8).id(landed)
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hovering || dropping ? greys.hover : .clear)
                )
                .overlay { if dropping { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.drop, lineWidth: 1) } }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.88))
        // Where it is, for a tab carried down the column to be let go on
        // it. Only this window's own spaces take one.
        .onGeometryChange(for: CGRect?.self, of: { [takes = drop != nil && own] in takes ? $0.frame(in: .global) : nil }) { [drop, id = space.id] rect in
            if let drop, let rect { drop.frames.spaces[id] = rect }
            if Store.testing, let rect { SpaceButtons.drawnForDrop[id] = rect }
        }
        .onDisappear { [drop, id = space.id] in drop?.frames.spaces[id] = nil }
        // A right-click opens the space's menu, on any of them: a click
        // did only on the one you're in, and a right-click did nothing.
        // The menu is about the space on screen, so another one's dot
        // takes you there first, at once, and the menu is that space's.
        .overlay {
            RightClick {
                if !current {
                    SpaceSwipe.shared.land(browser)
                    browser.switchSpace(to: space.id)
                }
                // Another profile's: its window has taken this one's place,
                // and this one's menu would be about a window out of sight.
                guard own else { return nil }
                SpaceLookPopover.anchor = NSEvent.mouseLocation
                return SpaceMenu.menu(for: browser)
            }
        }
        .onHover { hovering = $0 }
        .hoverGround(hovering)
        .animation(Motion.quick, value: dropping)
        // Its name and its key as it stands: ⌃N, ⌘N with ⌘1–⌘9 on spaces,
        // or one of yours. The one you're in says its click opens the menu.
        .shortcutHelp { keys in
            let named = keys.tip(space.name, index < 9 ? "spaces.\(index + 1)" : nil)
            guard own else { return named + " — " + Profiles.shared.profile(space.profileID).name }
            return current ? named + " — click for the space’s menu" : named + " — right-click for its menu"
        }
        .accessibilityLabel(space.name)
        .accessibilityAddTraits(current ? .isSelected : [])
    }
}

/// The dot's menu: the spaces, then what can be done to the one on screen.
@MainActor
enum SpaceMenu {
    /// Menu items call back into Swift through this.
    private final class Action: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }

    private static var actions: [Action] = []

    static func item(_ title: String, key: String = "", checked: Bool = false, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = Action(run)
        actions.append(action)
        let item = NSMenuItem(title: title, action: #selector(Action.fire), keyEquivalent: key)
        item.target = action
        item.keyEquivalentModifierMask = key.isEmpty ? [] : .control
        item.state = checked ? .on : .off
        return item
    }

    /// A space's icon for the menu, in its colour if it has one.
    private static func image(_ symbol: String, tint: Color?) -> NSImage? {
        let plain = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        guard let tint else { return plain }
        return plain?.withSymbolConfiguration(.init(paletteColors: [NSColor(tint)]))
    }

    static func show(for browser: Browser) {
        SpaceLookPopover.anchor = NSEvent.mouseLocation
        menu(for: browser).popUp(atScreen: NSEvent.mouseLocation, over: browser.window)
    }

    /// The way this space's pages go out (SpaceProxy): Settings' proxy,
    /// none, or one of its own. A space signed in with others shares one
    /// route with them, and says which.
    static func proxy(for here: Space, in browser: Browser) -> NSMenuItem {
        let key = SpaceProxy.key(for: here.id)
        let proxy = BrowserProxy.shared
        let route = proxy.routes[key]
        let routes = NSMenu()
        let same = item("Same as Settings", checked: route == nil) { try? proxy.setRoute(nil, for: key) }
        same.toolTip = "Settings › Privacy › Proxy, or the proxy an extension sets."
        routes.addItem(same)
        let none = item("No Proxy", checked: route == .direct) { try? proxy.setRoute(.direct, for: key) }
        none.toolTip = "No proxy of Lun's for this space. The Mac's own network settings still apply."
        routes.addItem(none)
        if case .custom(let own)? = route {
            let mine = item(SpaceProxy.title(own), checked: true) {}
            mine.toolTip = "If it can't be reached, this space's pages fail rather than going around it."
            routes.addItem(mine)
        }
        routes.addItem(.separator())
        routes.addItem(item("Custom Proxy…") {
            // Once the menu has gone, as Colour… waits.
            DispatchQueue.main.async { SpaceProxy.ask(for: here, key: key) }
        })
        // Connections already open may outlive a change of route.
        routes.addItem(item("Reload This Space's Tabs") {
            for tab in browser.tabs where tab.built != nil { tab.reload() }
        })
        let others = SpaceProxy.sharing(with: here.id)
        if !others.isEmpty {
            routes.addItem(.separator())
            let shared = NSMenuItem(title: "Also used by \(SpaceProxy.names(others))", action: nil, keyEquivalent: "")
            shared.toolTip = "They share this space's sign-ins, and so its way out."
            shared.isEnabled = false
            routes.addItem(shared)
        }
        let holder = NSMenuItem(title: "Proxy", action: nil, keyEquivalent: "")
        holder.submenu = routes
        return holder
    }

    /// The menu itself, for show() to pop up, and for the bench to read.
    static func menu(for browser: Browser) -> NSMenu {
        actions = []
        let menu = NSMenu()
        // With profiles in one window, every profile's spaces under its name,
        // ⌃1–⌃9 counting through them all (see OneWindow.swift).
        let lists: [(name: String?, spaces: [Space])] = browser.merges
            ? Profiles.shared.list.map { profile in
                (profile.name, profile.id == browser.profileID ? browser.spaces : Spaces.read(profile: profile.id))
            }
            : [(nil, browser.spaces)]
        var index = 0
        for list in lists where !list.spaces.isEmpty {
            if let name = list.name { menu.addItem(.sectionHeader(title: name)) }
            for space in list.spaces {
                let entry = item(space.name, key: index < 9 ? "\(index + 1)" : "", checked: space.id == browser.spaceID) {
                    browser.goToSpace(space.id)
                }
                entry.image = image(space.symbol, tint: space.tint)
                menu.addItem(entry)
                index += 1
            }
        }
        menu.addItem(.separator())
        menu.addItem(item("New Space…") { browser.askForSpace() })
        // The profiles, once there is more than one (see Profiles.swift).
        // It switches the window's profile, the one ticked; it doesn't move
        // the space, so it isn't named like one of the space's own settings.
        if Profiles.shared.several {
            menu.addItem(.separator())
            let profiles = NSMenu()
            for entry in ProfileMenu.items(for: browser) { profiles.addItem(entry) }
            let holder = NSMenuItem(title: "Switch to Profile", action: nil, keyEquivalent: "")
            holder.submenu = profiles
            menu.addItem(holder)
        }
        menu.addItem(.separator())
        let here = browser.space
        menu.addItem(item("Rename “\(here.name)”…") {
            Ask.name("Rename Space", placeholder: here.name, initial: here.name, confirm: "Rename") { browser.renameSpace(here.id, to: $0) }
        })
        let icons = NSMenu()
        for (symbol, name) in zip(Spaces.icons, Spaces.iconNames) {
            let choice = item(name, checked: here.symbol == symbol) { browser.setSpaceIcon(here.id, to: symbol) }
            choice.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
            icons.addItem(choice)
        }
        let icon = NSMenuItem(title: "Icon", action: nil, keyEquivalent: "")
        icon.submenu = icons
        menu.addItem(icon)
        // Everything the space can wear, in one popover (see SpaceLookPicker).
        menu.addItem(item("Colour…") {
            // Once the menu has gone: a popover shown while it tracks closes with it.
            DispatchQueue.main.async { SpaceLookPopover.show(for: browser) }
        })
        // The order is the swipe's, and ⌃1–⌃9's. With profiles in one
        // window, past its profile's first or last space the move takes the
        // whole profile past the one beside it, so any profile can come first.
        if let at = browser.spaces.firstIndex(where: { $0.id == here.id }) {
            if at > 0 {
                menu.addItem(item("Move Left") { browser.moveSpace(here.id, to: at - 1) })
            } else if browser.profileBeyond(-1) != nil {
                menu.addItem(item("Move Left") { Profiles.shared.move(browser.profileID, by: -1) })
            }
            if at < browser.spaces.count - 1 {
                menu.addItem(item("Move Right") { browser.moveSpace(here.id, to: at + 1) })
            } else if browser.profileBeyond(1) != nil {
                menu.addItem(item("Move Right") { Profiles.shared.move(browser.profileID, by: 1) })
            }
        }
        // Every group of this space, folded or opened at once, as in Arc.
        if browser.prefs.usesTabGroups, !browser.tabGroups.isEmpty {
            menu.addItem(.separator())
            let fold = item("Fold All Groups") { browser.foldAllGroups(true) }
            fold.isEnabled = browser.canFoldAllGroups
            let unfold = item("Unfold All Groups") { browser.foldAllGroups(false) }
            unfold.isEnabled = browser.canUnfoldAllGroups
            menu.autoenablesItems = false
            menu.addItem(fold)
            menu.addItem(unfold)
            menu.addItem(.separator())
        }
        // Where this space's downloads go, in one place: the folder in
        // Settings, or one of its own.
        let folder = here.downloads.map { URL(fileURLWithPath: $0).lastPathComponent }
        let places = NSMenu()
        places.addItem(item("Same as Settings", checked: folder == nil) { browser.setSpaceDownloads(here.id, to: nil) })
        if let folder {
            places.addItem(item("“\(folder)”", checked: true) {})
        }
        places.addItem(.separator())
        places.addItem(item("Choose Folder…") { Ask.folder { browser.setSpaceDownloads(here.id, to: $0) } })
        let downloads = NSMenuItem(title: "Downloads", action: nil, keyEquivalent: "")
        downloads.submenu = places
        menu.addItem(downloads)
        menu.addItem(proxy(for: here, in: browser))
        if let moving = moving(here, in: browser) { menu.addItem(moving) }
        if browser.canDeleteSpace(here.id) {
            menu.addItem(.separator())
            // Signed in with the others, it has no cookies of its own to erase.
            let own = Spaces.ownsStore(here.id)
            menu.addItem(item("Delete “\(here.name)”…") {
                Ask.sure("Delete “\(here.name)”?",
                         detail: DeletedSpace.warning(own: own, kept: DeletedSpace.of(here, asked: browser) != nil),
                         confirm: "Delete") {
                    browser.deleteSpace(here.id)
                }
            })
        } else if browser.spaces.count == 1, browser.profileID != Profile.personalID {
            // A profile's last space goes with the profile.
            let profile = Profiles.shared.profile(browser.profileID)
            menu.addItem(.separator())
            menu.addItem(item("Delete Profile “\(profile.name)”…") {
                Ask.sure("Delete “\(profile.name)”?",
                         detail: "“\(here.name)” is its last space. The profile's windows close, its spaces go with their tabs and pins, and its cookies, sign-ins, history and bookmarks are erased from this Mac.",
                         confirm: "Delete", returnCancels: true) {
                    Profiles.shared.delete(profile.id)
                }
            })
        }
        return menu
    }
}

/// The few questions a space's menu asks, as Lun's own sheets on the
/// window (Question). The bookmarks list borrows `name` for Rename….
@MainActor
enum Ask {
    /// A test run's answer to `sure`, in place of a sheet that a probe
    /// started hidden can't show (`ui confirm on|off`). Never set otherwise.
    @MainActor static var testing: Bool?
    /// What a test run was asked that way, oldest first.
    @MainActor static var asked: [String] = []

    /// `empty`: an empty name is an answer too (a bookmark's, see
    /// Bookmarks.askRename); otherwise it is taken as no answer.
    static func name(_ title: String, detail: String? = nil, placeholder: String, initial: String = "", confirm: String, empty: Bool = false, then: @escaping (String) -> Void) {
        let question = Question(title, detail: detail, confirm: confirm,
                                fields: [.init(placeholder: placeholder, initial: initial)])
        question.ask(over: Links.window) { ok in
            let name = question.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if ok, empty || !name.isEmpty { then(name) }
        }
    }

    /// Bookmark All Tabs…: the folder's name, and where it goes, starting
    /// at `start` (the folder picked last), the top level for nil (#1260).
    static func bookmarkTabs(_ count: Int, _ roots: [Bookmark], _ start: Bookmark.ID?,
                             then: @escaping (String, Bookmark.ID?) -> Void) {
        let choices = Bookmarks.folderChoices(roots)
        let question = Question("Bookmark All Tabs",
                                detail: count == 1 ? "1 tab, in a new folder." : "\(count) tabs, in a new folder.",
                                confirm: "Save",
                                fields: [.init(placeholder: "Folder name", initial: "Open Tabs")],
                                choice: .init(label: "In:", options: choices.map(\.title),
                                              picked: choices.firstIndex { $0.id == start } ?? 0))
        question.ask(over: Links.window) { ok in
            let name = question.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ok, !name.isEmpty else { return }
            let picked = question.choice?.picked ?? 0
            then(name, choices.indices.contains(picked) ? choices[picked].id : nil)
        }
    }

    /// A new space's name, and what it is signed in to — for when the
    /// column isn't there to hold the card.
    static func newSpace(apart: Bool = false, then: @escaping (String, SignInStart) -> Void, cancelled: @escaping () -> Void) {
        let question = newSpace(apart: apart)
        question.ask(over: Links.window) { ok in
            let name = question.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard ok, !name.isEmpty else { cancelled(); return }
            then(name, signIns(picked: question))
        }
    }

    static func newSpace(apart: Bool = false) -> Question {
        Question("New Space",
                 detail: "Its own tabs and pins. "
                    + (apart ? SignInStart.noneShared
                        : "With a copy it starts signed in to most sites, and signing out there leaves your other spaces as they are.") + " "
                    + SignInStart.stillShared,
                 confirm: "Create", fields: [.init(placeholder: "Work")],
                 choice: .init(label: "Sign-ins:", options: SignInStart.allCases.map(\.nameInMenu)))
    }

    /// The choice in newSpace's menu.
    static func signIns(picked question: Question) -> SignInStart {
        let picked = question.choice?.picked ?? 0
        return SignInStart.allCases.indices.contains(picked) ? SignInStart.allCases[picked] : .shared
    }

    /// Something to say, with nothing to answer but OK.
    static func tell(_ title: String, detail: String) {
        Question(title, detail: detail, confirm: "OK", cancel: nil).ask(over: Links.window) { _ in }
    }

    /// `returnCancels`: Return is Cancel's, for a yes that can't be undone.
    /// `destructive` false: nothing goes that Undo doesn't bring back.
    static func sure(_ title: String, detail: String, confirm: String, destructive: Bool = true, returnCancels: Bool = false, then: @escaping () -> Void) {
        if Store.testing, let yes = testing {
            asked.append(title)
            if yes { then() }
            return
        }
        Question(title, detail: detail, confirm: confirm, destructive: destructive, returnCancels: returnCancels)
            .ask(over: Links.window) { ok in if ok { then() } }
    }

    static func folder(then: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use for This Space"
        panel.message = "Downloads in this space go here. Cancel keeps the folder it has."
        guard let window = Links.window else { return }
        panel.beginSheetModal(for: window) { answer in
            if answer == .OK, let url = panel.url { then(url) }
        }
    }
}

extension Browser {
    /// Close a parked row, bringing any video it owns back first.
    private func closeParkedSpace(_ id: UUID) {
        // The row that has the pages of the pins every space shows, while a
        // space with its own sign-ins is on screen: they go to a space that
        // stays, rather than closing with this one.
        if sharedPinOwner == id, id != spaceID {
            sharedPinOwner = nil
            if let next = spaces.first(where: { $0.id != id && $0.id != spaceID && sharesPinPages(in: $0.id) })?.id {
                var row = parked[next] ?? loadRow(next)
                parked[next] = row
                bringPinPages(pinPages(from: id, to: next), from: id, into: &row)
                parked[next] = row
                sharedPinOwner = next
            }
        }
        guard let row = parked[id] else { return }
        if let floating, row.tabs.contains(where: { $0.id == floating }) { land(covering: false) }
        if let pictured, row.tabs.contains(where: { $0.id == pictured }) { unpicture() }
        for tab in parked.removeValue(forKey: id)?.tabs ?? [] { tab.close() }
    }

    /// A space deleted in another window: this window's row there goes.
    func forget(space id: UUID) {
        closeParkedSpace(id)
        record.rows[id.uuidString] = nil
    }
}

/// The pins in front in the space on screen that only came along from the
/// last one (Browser.staying), and the tab the space had in front itself,
/// nil for none.
struct CarriedPins {
    let pins: Set<UUID>
    var own: Tab.ID?
}

/// One space-triggered lift can be in flight while WebKit answers.
struct SpaceFloatRequest {
    private(set) var pending: UUID?

    mutating func begin() -> UUID? {
        guard pending == nil else { return nil }
        let id = UUID()
        pending = id
        return id
    }

    @discardableResult mutating func finish(_ id: UUID) -> Bool {
        guard pending == id else { return false }
        pending = nil
        return true
    }
}
