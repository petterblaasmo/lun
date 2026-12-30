import Foundation

// Arc's sidebar, read: its spaces, what is pinned in each and what is open
// under that, and the favourites above them. Arc keeps them in one plain
// JSON file beside its profiles, StorableSidebar.json — no key, no keychain,
// nothing signed in. This only reads it and says what is there; the welcome
// and the import sheet make the spaces, pins and tabs (Browser.takeArc).
//
// The file keeps everything in flat lists of an id followed by its object:
// spaces, and items — a tab, a folder ("list"), a split view, a tab group, or
// a container of items — joined by parentID and childrenIds. A space names
// its containers the same way, a label followed by an id: the "pinned" one is
// its pins, and the "unpinned" one is Arc's Today, its open tabs, which come
// asleep (ImportOpenTabs.swift).
//
// Read as damaged files are: a folder is taken once and no deeper than 64,
// only http and https addresses come, a password in one is dropped, and a
// file larger than any real sidebar isn't read at all.

struct ArcSidebar: Equatable {
    struct Item: Equatable {
        var title: String
        var url: URL
        var name: String? = nil
    }
    struct Folder: Equatable { var title: String; var items: [Node] }
    indirect enum Node: Equatable { case item(Item), folder(Folder) }
    struct Space: Equatable {
        var name: String
        /// Arc's own, kept for the day it is wanted as it was.
        var emoji: String?
        /// One of Spaces.icons, from Arc.symbol(emoji:arcIcon:name:).
        var symbol: String
        /// The Chromium profile folder the space signs in with: "Default",
        /// or another's ("Profile 1"), which is a space with sign-ins of
        /// its own.
        var profile: String
        /// In Arc's order, folders kept as folders.
        var pinned: [Node]
        /// One of Spaces.colours, and a gradient over it, for a browser
        /// that keeps one (Zen's space themes); Arc's spaces come without.
        var colour = 0
        var gradient: SpaceGradient? = nil
        /// A colour of its own and how strongly it washes, as a Lun spaces
        /// file keeps them (Space.ownColour, Space.washStrength).
        var ownColour: String? = nil
        var strength: SpaceStrength? = nil
        /// How much grain and which appearance, as a Lun spaces file and
        /// Zen's themes keep them (Space.washGrain, Space.appearance).
        var grain: SpaceGrain? = nil
        var appearance: SpaceAppearance? = nil
        /// Its own pins, for a browser that keeps them by space (Dia's,
        /// Ardia's and Yab's favourites, Search's own squares); nil for the
        /// favourites of its profile.
        var favorites: [Item]? = nil
        /// Its open tabs, asleep in it, each with its tab group's name:
        /// Arc's Today, Dia's windows, or what a Search spaces file keeps
        /// (see SpacesExport).
        var open: [Open] = []
        /// The ones past the first fifty, used longest ago: into Archived
        /// Tabs (see settleOpen).
        var older: [Open] = []
    }
    struct Open: Equatable {
        var item: Item
        var group: String?
        /// When it was last looked at, or made where that isn't kept.
        var used: Date? = nil
    }
    /// The icons at the top, shared by every space of their profile.
    var favorites: [Item]
    /// The same, by the profile they belong to ("Default", "Profile 1"),
    /// for giving each space only its own profile's.
    var favoritesByProfile: [String: [Item]] = [:]
    var spaces: [Space]
    /// What its profiles are called, by the key a space names its profile
    /// with; nil for Arc's, read from its Local State.
    var profileNames: [String: String]? = nil
    /// Pins every space of this window's profile shows (Search's own, from
    /// a spaces file): shared again, or each space's own with spaces off.
    var everySpace: [Item] = []
    /// Each space's name by Zen's own id for it (its workspace), for open
    /// tabs read from a file that doesn't name the spaces (#675).
    var spaceNames: [String: String] = [:]

    var pinnedCount: Int { spaces.reduce(0) { $0 + Arc.count($1.pinned) + ($1.favorites?.count ?? 0) } }
}

/// What a browser's sidebar holds, for the sheet's and the welcome's counts.
struct SidebarCount: Equatable {
    var spaces = 0
    /// Its pinned pages and its favourites.
    var pinned = 0
    /// Its open tabs, and how many of them are past the ones that stay open
    /// (ArcSidebar.Space.older).
    var open = 0
    var older = 0

    init(spaces: Int = 0, pinned: Int = 0, open: Int = 0, older: Int = 0) {
        (self.spaces, self.pinned, self.open, self.older) = (spaces, pinned, open, older)
    }

    init(_ sidebar: ArcSidebar) {
        let older = sidebar.spaces.reduce(0) { $0 + $1.older.count }
        self.init(spaces: sidebar.spaces.count, pinned: sidebar.pinnedCount + sidebar.favorites.count,
                  open: sidebar.spaces.reduce(older) { $0 + $1.open.count }, older: older)
    }

    var isEmpty: Bool { spaces + pinned + open == 0 }

    static func + (a: SidebarCount, b: SidebarCount) -> SidebarCount {
        SidebarCount(spaces: a.spaces + b.spaces, pinned: a.pinned + b.pinned, open: a.open + b.open, older: a.older + b.older)
    }

    /// "3 spaces, 24 pins, and 23 open tabs": a kind there is none of isn't
    /// worth a word, and what won't stay open is.
    var said: String {
        ImportSource.tally([(spaces, "space"), (pinned, "pin"), (open, "open tab")])
            + (older == 0 ? "" : older == 1 ? ", the oldest archived" : ", the \(older.formatted()) oldest archived")
    }
}

/// What came of a sidebar brought over (Browser.takeArc).
struct SidebarTook: Equatable {
    /// Spaces that weren't here.
    var spaces = 0
    /// Pins made, squares and rows.
    var pins = 0
    /// Its pinned pages that came as tabs, where Pinned rows are off.
    var tabs = 0
    /// Its open tabs, asleep in their spaces.
    var open = 0
    /// The older ones, put into the Archive.
    var archived = 0
    /// Arc's Boosts, where they came with its spaces: in the welcome.
    var boosts = 0

    var total: Int { spaces + pins + tabs + open + archived + boosts }
    var isEmpty: Bool { total == 0 }

    static func + (a: SidebarTook, b: SidebarTook) -> SidebarTook {
        SidebarTook(spaces: a.spaces + b.spaces, pins: a.pins + b.pins, tabs: a.tabs + b.tabs,
                    open: a.open + b.open, archived: a.archived + b.archived, boosts: a.boosts + b.boosts)
    }

    /// The same words as before it came.
    var said: String {
        let here = ImportSource.tally([(spaces, "space"), (pins + tabs, "pin"), (open, "open tab")])
        let put = archived == 0 ? nil : "\(archived.formatted()) older in the Archive for 30 days"
        let parts = [here.isEmpty ? nil : here, put].compactMap { $0 }
        return isEmpty ? "All here already" : (parts + ArcBoosts.also(boosts, after: !parts.isEmpty)).joined(separator: ". ")
    }
}

enum Arc {
    /// Beside Arc's profiles, under Chromium.base: a test run reads a
    /// made-up one from its own folder.
    static var file: URL {
        Chromium.base.appendingPathComponent("Arc/StorableSidebar.json")
    }

    /// The names Arc shows for its profiles, by folder ("Profile 1" →
    /// "Raycast"), from Chromium's Local State: only the names, nothing
    /// else read from it. Empty when it can't be read.
    static func profileNames() -> [String: String] {
        let state = Chromium.base.appendingPathComponent("Arc/User Data/Local State")
        guard let size = (try? FileManager.default.attributesOfItem(atPath: state.path))?[.size] as? NSNumber,
              size.intValue <= 16 << 20,
              let data = try? Data(contentsOf: state),
              let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (top["profile"] as? [String: Any])?["info_cache"] as? [String: Any]
        else { return [:] }
        var names: [String: String] = [:]
        for (folder, info) in cache {
            guard let name = (info as? [String: Any])?["name"] as? String else { continue }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { names[folder] = String(trimmed.prefix(60)) }
        }
        return names
    }

    /// Arc's sidebar for one profile ("Default", "Profile 1"), or for every
    /// one when nil. Nil when there is no file or it doesn't read.
    static func sidebar(profile: String?) -> ArcSidebar? {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber,
              size.intValue <= 128 << 20,
              let data = try? Data(contentsOf: file)
        else { return nil }
        return parse(data, profile: profile)
    }

    /// How many spaces, pinned things and open tabs there are, for the
    /// sheet's counts.
    static func counts(profile: String?) -> SidebarCount? {
        sidebar(profile: profile).map { SidebarCount($0) }
    }

    static func parse(_ data: Data, profile wanted: String?) -> ArcSidebar? {
        guard let top = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let containers = (top["sidebar"] as? [String: Any])?["containers"] as? [Any],
              let main = holding(containers)
        else { return nil }

        var items: [String: [String: Any]] = [:]
        // Each item's own word on where it is, in the file's order: what
        // a folder's childrenIds left out of it.
        var byParent: [String: [String]] = [:]
        for case let item as [String: Any] in (main["items"] as? [Any]) ?? [] {
            guard let id = item["id"] as? String else { continue }
            items[id] = item
            if let parent = item["parentID"] as? String { byParent[parent, default: []].append(id) }
        }
        let inProfile = { (name: String) in wanted == nil || wanted == name }

        // What a container or folder holds, in order: each item once, no
        // more than 64 folders down and 5000 things in all. An item is
        // where its parentID says (#1152): a folder's childrenIds can still
        // name a page moved out of it, which then came in there and not
        // where Arc shows it, and can miss one moved in. The order is
        // childrenIds', with any it missed after; an item with no parentID
        // goes by childrenIds alone.
        // A split view's panes stand where the split stood, each a page of
        // its own, and so do the tabs of a group nobody gave a name; a named
        // group is a folder of them.
        var taken = Set<String>()
        var total = 0
        // When each page was last looked at, or made, in seconds since 2001:
        // which of a long Today stay open.
        var used: [URL: Date] = [:]
        func nodes(under id: String, depth: Int) -> [ArcSidebar.Node] {
            guard depth < 64, items[id] != nil else { return [] }
            let listed = ((items[id]?["childrenIds"] as? [Any]) ?? []).compactMap { $0 as? String }.filter { child in
                (items[child]?["parentID"] as? String).map { $0 == id } ?? true
            }
            let inList = Set(listed)
            let missed = (byParent[id] ?? []).filter { !inList.contains($0) }
            return (listed + missed).flatMap { childID -> [ArcSidebar.Node] in
                guard total < 5000,
                      taken.insert(childID).inserted, let item = items[childID],
                      let data = item["data"] as? [String: Any]
                else { return [] }
                if let tab = data["tab"] as? [String: Any] {
                    guard let url = page(tab["savedURL"] as? String) else { return [] }
                    total += 1
                    if let seconds = (tab["timeLastActiveAt"] as? NSNumber ?? item["createdAt"] as? NSNumber)?.doubleValue {
                        used[url] = max(used[url] ?? .distantPast, Date(timeIntervalSinceReferenceDate: seconds))
                    }
                    // Arc keeps a name typed for the tab on the item,
                    // beside the page's own savedTitle inside the tab.
                    let label = named(item["title"] as? String)
                    let savedTitle = named(tab["savedTitle"] as? String)
                    let title = savedTitle ?? label ?? url.host() ?? url.absoluteString
                    return [.item(.init(title: title, url: url, name: label == savedTitle ? nil : label))]
                }
                guard data["list"] != nil || data["tabGroup"] != nil || data["splitView"] != nil else { return [] }
                let inside = nodes(under: childID, depth: depth + 1)
                let name = named(item["title"] as? String) ?? (data["list"] == nil ? nil : "Folder")
                guard !inside.isEmpty, data["splitView"] == nil, let name else { return inside }
                return [.folder(.init(title: name, items: inside))]
            }
        }

        var spaces: [ArcSidebar.Space] = []
        var todays: [String?] = []
        for case let space as [String: Any] in (main["spaces"] as? [Any]) ?? [] {
            let profile = profileName(space["profile"])
            guard inProfile(profile) else { continue }
            let name = named(space["title"] as? String) ?? "Space"
            let iconType = (space["customInfo"] as? [String: Any])?["iconType"] as? [String: Any]
            let emoji = iconType?["emoji_v2"] as? String
            let arcIcon = iconType?["icon"] as? String
            func contents(_ label: String) -> String? {
                container(label, in: space["newContainerIDs"] as? [Any]) ?? container(label, in: space["containerIDs"] as? [Any])
            }
            let pinned = contents("pinned")
            todays.append(contents("unpinned"))
            spaces.append(.init(name: name, emoji: emoji, symbol: symbol(emoji: emoji, arcIcon: arcIcon, name: name), profile: profile,
                                pinned: pinned.map { nodes(under: $0, depth: 0) } ?? []))
        }

        // The favourites: a profile followed by its container's id.
        var favorites: [ArcSidebar.Item] = []
        var byProfile: [String: [ArcSidebar.Item]] = [:]
        let tops = (main["topAppsContainerIDs"] as? [Any]) ?? []
        for (index, entry) in tops.enumerated() where !(entry is String) {
            let profile = profileName(entry)
            guard index + 1 < tops.count, let id = tops[index + 1] as? String, inProfile(profile) else { continue }
            for node in nodes(under: id, depth: 0) {
                if case .item(let item) = node {
                    favorites.append(item)
                    byProfile[profile, default: []].append(item)
                }
            }
        }
        // What is open last, on a count of its own: however long a Today is,
        // it costs no pin its place.
        total = 0
        for (at, today) in todays.enumerated() {
            guard let today else { continue }
            spaces[at].open = ArcSidebar.flat(nodes(under: today, depth: 0))
                .map { .init(item: $0.item, group: $0.folder, used: used[$0.item.url]) }
        }
        var sidebar = ArcSidebar(favorites: favorites, favoritesByProfile: byProfile, spaces: spaces)
        sidebar.settleOpen()
        return sidebar
    }

    /// The container the spaces are in. Arc can leave another ahead of it,
    /// with one space nobody named and nothing in that: taken for the real
    /// one, a single empty space was all that came, and nothing said so. The
    /// one with the most pages, then with the most spaces, then the first.
    private static func holding(_ containers: [Any]) -> [String: Any]? {
        func objects(_ list: Any?) -> [[String: Any]] { (list as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
        var best: (container: [String: Any], pages: Int, spaces: Int)?
        for case let container as [String: Any] in containers where container["spaces"] != nil {
            let pages = objects(container["items"]).filter { ($0["data"] as? [String: Any])?["tab"] != nil }.count
            let spaces = objects(container["spaces"]).count
            if let best, (pages, spaces) <= (best.pages, best.spaces) { continue }
            best = (container, pages, spaces)
        }
        return best?.container
    }

    /// The id after `label` in a space's list of containers. Arc has written
    /// the label as a string and, lately, as an object keyed by it.
    private static func container(_ label: String, in list: [Any]?) -> String? {
        guard let list else { return nil }
        for (index, entry) in list.enumerated() where index + 1 < list.count {
            let matches = (entry as? String) == label || (entry as? [String: Any])?[label] != nil
            if matches, let id = list[index + 1] as? String { return id }
        }
        return nil
    }

    /// "Default", or the folder of the profile a space or favourites belong
    /// to: {"default": {}} or {"custom": {"_0": {"directoryBasename": …}}}.
    private static func profileName(_ value: Any?) -> String {
        guard let custom = (value as? [String: Any])?["custom"] as? [String: Any] else { return "Default" }
        let inner = (custom["_0"] as? [String: Any]) ?? custom
        return (inner["directoryBasename"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Default"
    }

    /// A web address, with any password in it left behind.
    static func page(_ text: String?) -> URL? {
        guard let text, var parts = URLComponents(string: text),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https"
        else { return nil }
        parts.user = nil
        parts.password = nil
        return parts.url
    }

    static func named(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(300))
    }

    static func count(_ nodes: [ArcSidebar.Node]) -> Int {
        nodes.reduce(0) { total, node in
            switch node {
            case .item: return total + 1
            case .folder(let folder): return total + count(folder.items)
            }
        }
    }

    // MARK: - the space's picture

    /// Arc's emoji as the nearest of Search's space pictures (Spaces.icons),
    /// then the space's name, then a briefcase. The one table for both.
    static func symbol(emoji: String?, arcIcon: String? = nil, zenIcon: String? = nil, name: String) -> String {
        // One of Arc's own icons, {"icon": "bulb"}, in place of an emoji,
        // or one of Zen's, by the name of its picture ("game-controller").
        if let arcIcon, let symbol = byArcIcon[arcIcon.lowercased()] { return symbol }
        if let zenIcon, let symbol = byZenIcon[zenIcon.lowercased()] { return symbol }
        if let emoji {
            // The same emoji with or without the mark asking for its
            // coloured form (U+FE0F), which Arc writes on some.
            let bare = String(String.UnicodeScalarView(emoji.unicodeScalars.filter { $0.value != 0xFE0F }))
            for (symbol, emojis) in byEmoji where emojis.contains(bare) { return symbol }
        }
        // Whole words, or the start of one for the longer keys: "ai" is a
        // word here, not the middle of "maison".
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        for (symbol, keys) in byWord
        where keys.contains(where: { key in words.contains { $0 == key || (key.count >= 4 && $0.hasPrefix(key)) } }) {
            return symbol
        }
        return "briefcase"
    }

    /// Arc's built-in space icons, by the name its sidebar file gives them
    /// (#832). Those not here fall back to the space's name.
    private static let byArcIcon: [String: String] = [
        "construction": "chevron.left.forwardslash.chevron.right",
        "people": "heart",
        "star": "sparkles",
        "bulb": "lightbulb",
        "leaf": "leaf",
        "pizza": "cup.and.saucer",
    ]

    /// Zen's space icons, by the name of the picture it draws
    /// (chrome://browser/skin/zen-icons/selectable/<name>.svg).
    private static let byZenIcon: [String: String] = {
        var out: [String: String] = [:]
        let groups: [(String, [String])] = [
            ("airplane", ["airplane", "globe", "globe-1", "map", "location", "navigate", "planet"]),
            ("dumbbell", ["american-football", "baseball", "weight"]),
            ("cart", ["basket", "card", "wallet", "coins", "logo-usd", "shirt", "present"]),
            ("house", ["bed"]),
            ("book", ["book", "bookmark", "page", "logo-rss"]),
            ("briefcase", ["briefcase", "inbox", "mail", "stats-chart", "time", "call", "chat"]),
            ("paintpalette", ["brush", "palette", "shapes"]),
            ("camera", ["image"]),
            ("chevron.left.forwardslash.chevron.right", ["bug", "code", "logo-github", "extension-puzzle", "build", "construct"]),
            ("terminal", ["terminal"]),
            ("cup.and.saucer", ["cafe", "cutlery", "fast-food", "pizza", "egg", "ice-cream"]),
            ("gamecontroller", ["game-controller"]),
            ("heart", ["heart", "people"]),
            ("leaf", ["leaf", "water", "paw", "fish"]),
            ("lightbulb", ["lightning", "flame"]),
            ("brain.head.profile", ["flask", "nuclear"]),
            ("graduationcap", ["school"]),
            ("music.note", ["music", "volume-high"]),
            ("film", ["video", "ticket"]),
            ("sparkles", ["star", "star-1", "tada", "rocket"]),
            ("beach.umbrella", ["sun"]),
        ]
        for (symbol, names) in groups { for name in names { out[name] = symbol } }
        return out
    }()

    private static let byEmoji: [(String, [String])] = [
        ("briefcase", ["💼", "👔", "📊", "📈", "🗂"]),
        ("building.2", ["🏢", "🏛", "🏙"]),
        ("house", ["🏠", "🏡", "🛋"]),
        ("desktopcomputer", ["🖥"]),
        ("laptopcomputer", ["💻"]),
        ("terminal", ["⌨", "🧑‍💻", "👨‍💻", "👩‍💻"]),
        ("chevron.left.forwardslash.chevron.right", ["🧑‍🔧", "🛠", "🔧", "⚙"]),
        ("sparkles", ["✨", "🤖", "🪄", "⭐", "🌟"]),
        ("brain.head.profile", ["🧠"]),
        ("lightbulb", ["💡"]),
        ("gamecontroller", ["🎮", "🕹", "👾"]),
        ("beach.umbrella", ["🏖", "🌴", "⛱", "🏝"]),
        ("cup.and.saucer", ["☕", "🍵", "🫖"]),
        ("music.note", ["🎵", "🎶", "🎧", "🎸", "🎹"]),
        ("film", ["🎬", "🍿", "📺", "🎥"]),
        ("paintpalette", ["🎨", "🖌", "🖍", "✏"]),
        ("camera", ["📷", "📸"]),
        ("book", ["📚", "📖", "📕", "📘", "📰"]),
        ("graduationcap", ["🎓", "🏫", "✍"]),
        ("cart", ["🛒", "🛍", "💸", "💰", "💳"]),
        ("airplane", ["✈", "🧳", "🌍", "🌎", "🌏", "🗺"]),
        ("dumbbell", ["🏋", "💪", "🏃", "⚽", "🏀"]),
        ("leaf", ["🌿", "🌱", "🍃", "🦋", "🌸", "🌳"]),
        ("heart", ["❤", "💖", "💕", "🥰", "😍"]),
    ]

    private static let byWord: [(String, [String])] = [
        ("briefcase", ["work", "job", "office", "boulot", "travail", "client"]),
        ("house", ["home", "perso", "personal", "maison", "family", "famille"]),
        ("chevron.left.forwardslash.chevron.right", ["code", "dev", "github", "eng"]),
        ("sparkles", ["ai", "gpt", "claude", "llm"]),
        ("graduationcap", ["school", "study", "studies", "course", "cours", "uni", "école"]),
        ("book", ["read", "lecture", "news", "research"]),
        ("paintpalette", ["design", "art", "creative", "figma"]),
        ("music.note", ["music", "musique"]),
        ("gamecontroller", ["game", "gaming", "jeu"]),
        ("cart", ["shop", "achat", "money", "finance"]),
        ("airplane", ["travel", "trip", "voyage"]),
        ("dumbbell", ["sport", "gym", "fitness"]),
        ("film", ["film", "movie", "video", "watch"]),
    ]
}

extension ImportSource {
    /// The browser's spaces, pins and open tabs — Arc's sidebar, or Zen's
    /// spaces read into the same shape (see ImportZen.swift) — nil for any
    /// other.
    func arcSidebar(profile: String?) -> ArcSidebar? {
        switch self {
        case .chromium(let source) where source.name == "Arc": return Arc.sidebar(profile: profile)
        case .mozilla(let source) where source.keepsSpaces: return Zen.sidebar(in: source, profile: profile)
        default: return moreSidebar(profile: profile)
        }
    }

    /// Whether it keeps such a sidebar at all, from its files being there
    /// alone: quick enough to ask as the welcome's page is drawn. What is in
    /// it, arcCounts reads.
    var hasSidebar: Bool {
        func there(_ files: URL...) -> Bool { files.contains { FileManager.default.fileExists(atPath: $0.path) } }
        switch self {
        case .chromium(let source):
            switch source.name {
            case "Arc": return there(Arc.file)
            case "Ardia": return there(Ardia.folder.appendingPathComponent("session.json"))
            case "Yab": return there(Yab.folder.appendingPathComponent("spaces.json"), Yab.folder.appendingPathComponent("session.json"))
            case "Dia": return !DiaTabs.databases(in: source, profile: nil).isEmpty
            default: return false
            }
        case .mozilla(let source): return source.keepsSpaces
        case .webkit: return false
        }
    }

    func arcCounts(profile: String?) -> SidebarCount? {
        switch self {
        case .chromium(let source) where source.name == "Arc": return Arc.counts(profile: profile)
        case .mozilla(let source) where source.keepsSpaces: return Zen.counts(in: source, profile: profile)
        default: return moreCounts(profile: profile)
        }
    }

    /// Whether its spaces hold its open tabs, which its session file then
    /// holds again, pinned ones and all: they come with the spaces, each in
    /// its own, and not both ways.
    var sessionRepeatsSpaces: Bool {
        if case .chromium(let source) = self { return ["Arc", "Dia"].contains(source.name) }
        return false
    }
}
