import Foundation

// The open tabs of a browser that keeps its sidebar by space: Arc's Today,
// Dia's windows. They come with their space (Browser.takeArc), asleep in its
// row: no page is made for one until it is gone to. That browser has closed
// by then and nobody can go back and look, so nothing is left without a word:
// what doesn't stand in the row is in Archived Tabs, and said.

extension ArcSidebar {
    /// How many of a space's open tabs stay open. Arc's Today, with its
    /// archiving turned off, can hold hundreds, and a row of hundreds buries
    /// the pins above it.
    static let openLimit = 50

    /// A list with its folders opened out in their order, each page with the
    /// top folder it came from: a tab group's name, when groups are on.
    static func flat(_ nodes: [Node], in folder: String? = nil) -> [(item: Item, folder: String?)] {
        nodes.flatMap { node -> [(item: Item, folder: String?)] in
            switch node {
            case .item(let item): [(item, folder)]
            case .folder(let inner): flat(inner.items, in: folder ?? inner.title)
            }
        }
    }

    /// What was read of its open tabs, put in order in every space.
    mutating func settleOpen(limit: Int = openLimit) {
        for at in spaces.indices {
            spaces[at].settleOpen(under: spaces[at].favorites ?? favoritesByProfile[spaces[at].profile] ?? favorites, limit: limit)
        }
    }

    /// Its spaces and pins alone, the open tabs switched off.
    mutating func leaveOpen() {
        for at in spaces.indices { (spaces[at].open, spaces[at].older) = ([], []) }
    }
}

extension ArcSidebar.Space {
    /// A page pinned here, or a favourite above it, isn't open here as well,
    /// and none is open twice. Past `limit`, the ones used last stay, in the
    /// order they stood, and the rest are the older ones, the latest first.
    /// With no times to go by, the first in the row are the newest, as Arc
    /// puts a new tab on top.
    mutating func settleOpen(under favourites: [ArcSidebar.Item], limit: Int = ArcSidebar.openLimit) {
        var seen = Set((ArcSidebar.flat(pinned).map(\.item) + favourites).map(\.url))
        let all = open.filter { seen.insert($0.item.url).inserted }
        let ranked = all.indices.sorted { (all[$0].used ?? .distantPast, $1) > (all[$1].used ?? .distantPast, $0) }
        let stay = Set(ranked.prefix(limit))
        open = all.indices.filter(stay.contains).map { all[$0] }
        older = ranked.dropFirst(limit).map { all[$0] }
    }
}

extension Browser {
    /// Whether Archived Tabs is worth a place in the menu: while tabs close
    /// by themselves, and while it holds any, as after an import with more
    /// tabs than stay open.
    var offersArchive: Bool { prefs.tabLife != .never || Archive.holds(profileID) }
}
