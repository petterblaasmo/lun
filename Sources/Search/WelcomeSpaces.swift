import SwiftUI

// The welcome's row for spaces and pins, and which profile to bring from:
// what is known of each browser found, and the words made of it.

/// One browser on the welcome's second page. Whether it keeps spaces and has
/// several profiles is told by its files being there, before the page is
/// drawn; its profiles' names and its counts are read off the main thread and
/// come into lines that already stand.
struct WelcomeFind: Equatable {
    let id: String
    let name: String
    /// Its spaces and pins are ones Lun reads (ImportSource.hasSidebar).
    let keepsSpaces: Bool
    /// Dia's are behind its key: not counted, and macOS asks only once Bring
    /// Over is pressed.
    let asksKey: Bool
    let several: Bool

    private(set) var profiles: [ImportSource.Profile] = []
    private(set) var usual: String?
    /// The profile picked, "" for every one; nil for the most recent.
    var chosen: String?
    /// By profile, "" for all of them together; absent where there are none.
    private(set) var counts: [String: SidebarCount] = [:]
    /// Arc's Boosts that Lun can wear. They go with its account, not with a
    /// profile, and come with the spaces: one switch for all that is Arc's.
    private(set) var boosts = 0
    /// Whether the reading is over, whatever it found.
    private(set) var known = false

    init(id: String, name: String, keepsSpaces: Bool, asksKey: Bool = false, several: Bool = false) {
        (self.id, self.name, self.keepsSpaces, self.asksKey, self.several) = (id, name, keepsSpaces, asksKey, several)
    }

    init(_ source: ImportSource) {
        self.init(id: source.id, name: source.name, keepsSpaces: source.hasSidebar, asksKey: source.sidebarAsksKey,
                  several: source.profileIDs.count > 1)
    }

    /// What takes reading: off the main thread. No key is asked for here.
    struct Read {
        var profiles: [ImportSource.Profile] = []
        var usual: String?
        var counts: [String: SidebarCount] = [:]
        var boosts = 0

        init(profiles: [ImportSource.Profile] = [], usual: String? = nil, counts: [String: SidebarCount] = [:], boosts: Int = 0) {
            (self.profiles, self.usual, self.counts, self.boosts) = (profiles, usual, counts, boosts)
        }

        init(_ source: ImportSource) {
            profiles = source.profiles
            usual = source.usual
            guard source.hasSidebar else { return }
            counts[""] = source.arcCounts(profile: nil)
            for profile in profiles { counts[profile.id] = source.arcCounts(profile: profile.id) }
            if source.keepsBoosts { boosts = ArcBoosts.read().held?.boosts.count ?? 0 }
        }
    }

    mutating func took(_ read: Read) {
        (profiles, usual, counts, boosts, known) = (read.profiles, read.usual, read.counts, read.boosts, true)
    }

    // MARK: - what is picked

    /// The pop-up's own value: a folder, or "" for every profile.
    var picked: String { chosen ?? usual ?? "" }
    /// The profile to bring, nil for every one, as the readers take it.
    var profile: String? { picked.isEmpty ? nil : picked }
    private var here: SidebarCount { counts[picked] ?? SidebarCount() }
    /// How many spaces its other profiles hold: left behind, and said.
    private var elsewhere: Int { picked.isEmpty ? 0 : max(0, (counts[""]?.spaces ?? 0) - here.spaces) }
    /// Whether the row has anything to bring, as far as is known yet.
    var bringsSpaces: Bool { keepsSpaces && (!known || !here.isEmpty || boosts > 0) }

    /// What the pop-up shows closed.
    var shows: String {
        guard known else { return "Most recent" }
        if picked.isEmpty { return "All profiles" }
        return title(of: profiles.first { $0.id == picked } ?? .init(id: picked, name: picked))
    }

    func title(of profile: ImportSource.Profile) -> String {
        profile.id == usual ? "Most recent: \(profile.name)" : profile.name
    }

    // MARK: - in words

    /// The spaces row's lines, for the browsers it is about. How many there
    /// are is settled by what is known at once, so the numbers arriving push
    /// nothing. `alone`: one browser is picked, and it needn't be named.
    /// `took`: what came, once it has.
    static func lines(_ all: [WelcomeFind], alone: Bool, took: SidebarTook? = nil) -> [String] {
        let finds = all.filter(\.keepsSpaces)
        let read = finds.filter { !$0.asksKey }, locked = finds.filter(\.asksKey)
        var lines: [String] = []
        if let took {
            lines.append(took.said + ".")
        } else {
            if !read.isEmpty { lines.append(counted(read, alone: alone)) }
            if let one = locked.first {
                lines.append(alone ? "Its spaces, pins and open tabs, read with \(one.name)'s key."
                             : read.isEmpty ? "\(one.name)'s, read with its key." : "\(one.name)'s too, read with its key.")
            }
        }
        // One profile comes and not the others: nothing is left behind unsaid,
        // and once it has come, where the rest is to be had.
        let several = finds.filter(\.several)
        if !several.isEmpty { lines.append(others(several, alone: alone, came: took != nil)) }
        return lines
    }

    private static func counted(_ read: [WelcomeFind], alone: Bool) -> String {
        guard read.allSatisfy(\.known) else { return "Counting…" }
        let boosts = ArcBoosts.also(read.reduce(0) { $0 + $1.boosts }, after: true).map { " \($0)." }.joined()
        let some = read.filter { !$0.here.isEmpty }
        guard !some.isEmpty else {
            return (read.contains { $0.elsewhere > 0 } ? "None in this profile."
                : "No spaces found in \(ImportSource.listed(read.map(\.name))).") + boosts
        }
        return some.reduce(SidebarCount()) { $0 + $1.here }.said
            + (alone ? "." : " from \(ImportSource.listed(some.map(\.name))).") + boosts
    }

    private static func others(_ several: [WelcomeFind], alone: Bool, came: Bool) -> String {
        guard several.allSatisfy(\.known) else { return "Looking in the other profiles…" }
        let more = several.filter { $0.elsewhere > 0 }
        guard !more.isEmpty else {
            guard several.allSatisfy(\.picked.isEmpty) else { return "No more spaces in the other profiles." }
            // Each of its profiles is one here, with a window and sign-ins of
            // its own: the spaces counted aren't all in the one that opens.
            let apart = several.contains { find in find.counts.filter { !$0.key.isEmpty && $0.value.spaces > 0 }.count > 1 }
            return came && apart ? "The other profiles' spaces are in File › Profile."
                : "Profiles stay apart. Bookmarks and history are put together."
        }
        let whose = alone ? "its" : ImportSource.listed(more.map { "\($0.name)'s" })
        // Brought from once, a browser can't be picked here again.
        let end = came ? ": File › Import from Another Browser…" : "."
        guard !more.contains(where: \.asksKey) else { return "More spaces in \(whose) other profiles" + end }
        let count = more.reduce(0) { $0 + $1.elsewhere }
        return "\(count.formatted()) more \(count == 1 ? "space" : "spaces") in \(whose) other profiles" + end
    }
}

/// Which profile to bring from, for each browser picked that has several:
/// the pop-up the full page has, under the browsers. One stands with "Profile"
/// before it, more with their browsers' names, side by side where they fit.
struct WelcomeProfiles: View {
    let finds: [WelcomeFind]
    /// The browser's id, and the profile's folder or "" for all.
    let choose: (String, String) -> Void

    var body: some View {
        let several = finds.filter(\.several)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { ForEach(several, id: \.id, content: one) }
            VStack(spacing: 8) { ForEach(several, id: \.id, content: one) }
        }
    }

    private func one(_ find: WelcomeFind) -> some View {
        HStack(spacing: 8) {
            Text(finds.count == 1 ? "Profile" : find.name)
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .fixedSize()
                .accessibilityHidden(true)
            PopUp(finds.count == 1 ? "Profile" : "\(find.name)'s profile", shows: find.shows,
                  selection: Binding(get: { find.picked }, set: { choose(find.id, $0) })) {
                ForEach(find.profiles) { Text(find.title(of: $0)).tag($0.id) }
                Divider()
                Text("All profiles").tag("")
            }
            .disabled(!find.known)
        }
    }
}
