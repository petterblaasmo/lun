import Foundation

// Bookmarks between devices (SYNC.md, "Bookmarks merge one by one" and "Big
// bookmark lists"). Two rules live here, with nothing of iCloud in them:
//
//   - A list too big for one record is cut into several, and read as one.
//   - A list from another device is met with this one's bookmark by
//     bookmark, against the list iCloud last had as far as this Mac knows.
//     What each side added, changed, moved or deleted since then is kept.
//     Taking the newer list whole let a phone that had lost its own clear
//     every other device's with the one page it bookmarked next (#1743).
//
// ICloudSync asks; nothing here is kept or sent.

extension ICloudMerge {
    // MARK: a list in several records

    /// A list is one record until its JSON is this big. CloudKit refuses a
    /// record over about 1 MB. Not cut before it has to be: a Lun that
    /// knows only the first record shows only what is in that.
    static let bookmarksLimit = 900_000
    /// How full each record is made once it is cut (SYNC.md).
    static let bookmarksBudget = 700_000

    /// `bookmarks` is the first part, as ever; then `bookmarks.2`, `bookmarks.3`…
    static func bookmarksKey(_ part: Int) -> String { part <= 1 ? "bookmarks" : "bookmarks.\(part)" }

    /// Which part a record's name says it is, or nil when it is none.
    static func bookmarksPart(_ key: String) -> Int? {
        if key == "bookmarks" { return 1 }
        guard key.hasPrefix("bookmarks."), let part = Int(key.dropFirst("bookmarks.".count)), part >= 2,
              key == bookmarksKey(part) else { return nil }
        return part
    }

    /// Only the records that hold bookmarks.
    static func bookmarksParts(_ records: [String: Data]) -> [String: Data] {
        records.filter { bookmarksPart($0.key) != nil }
    }

    /// Whether the parts follow each other from the first. A hole holds
    /// bookmarks nobody deleted.
    static func isWhole(_ parts: [String: Data]) -> Bool {
        (1...max(parts.count, 1)).allSatisfy { parts[bookmarksKey($0)] != nil }
    }

    /// The parts as the one list they were cut from, in the canonical JSON;
    /// nil with none. A folder that goes on in the next part is one folder.
    /// A bookmark in two of them is there once: cut again a little further
    /// on, one may be in both until its device has sent both.
    static func joined(_ parts: [String: Data]) -> Data? {
        let list = parts.compactMap { key, data in bookmarksPart(key).map { ($0, data) } }.sorted { $0.0 < $1.0 }.map(\.1)
        guard list.count > 1 else { return list.first }
        return dump(assembled(list.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [[String: Any]] ?? [] }))
    }

    /// Two versions of the list one after the other, for `outgoing` to look
    /// fields up in: a bookmark in both is as the second has it.
    static func together(_ one: Data?, _ two: Data?) -> Data? {
        guard let one, let two, let a = (try? JSONSerialization.jsonObject(with: one)) as? [Any],
              let b = (try? JSONSerialization.jsonObject(with: two)) as? [Any] else { return two ?? one }
        return dump(a + b)
    }

    /// The list the parts hold; empty with none, or none that reads.
    static func bookmarks(in parts: [String: Data]) -> [Bookmark] {
        joined(parts).flatMap { decode([Bookmark].self, $0) } ?? []
    }

    /// The list as the records that hold it, first part first: one, while
    /// it fits. Cut in reading order, each filled before the next starts; a
    /// folder it is cut in is in both, under the same id and name.
    static func split(bookmarks whole: Data, limit: Int = bookmarksLimit, budget: Int = bookmarksBudget) -> [Data] {
        guard whole.count > limit, let list = (try? JSONSerialization.jsonObject(with: whole)) as? [[String: Any]]
        else { return [whole] }
        func size(_ node: [String: Any]) -> Int { (dump(node)?.count ?? 0) + 16 }
        var parts: [[[String: Any]]] = [[]]
        var used = 0
        /// The folders the part being filled has already.
        var open = Set<String>()
        /// One bookmark, or an empty folder, inside its folders, each
        /// holding only the next: `assembled` makes one of the same ones.
        func place(_ leaf: [String: Any], in path: [(id: String, shell: [String: Any])]) {
            func cost() -> Int { size(leaf) + path.reduce(0) { $0 + (open.contains($1.id) ? 0 : size($1.shell)) } }
            if used > 0, used + cost() > budget {
                parts.append([])
                used = 0
                open = []
            }
            used += cost()
            open.formUnion(path.map(\.id))
            parts[parts.count - 1].append(path.reversed().reduce(leaf) { inner, folder in
                var shell = folder.shell
                shell["children"] = [inner]
                return shell
            })
        }
        func walk(_ nodes: [[String: Any]], in path: [(id: String, shell: [String: Any])]) {
            for node in nodes {
                if let kids = node["children"] as? [[String: Any]], !kids.isEmpty {
                    var shell = node
                    shell["children"] = nil
                    walk(kids, in: path + [(node["id"] as? String ?? "", shell)])
                } else {
                    place(node, in: path)
                }
            }
        }
        walk(list, in: [])
        return parts.compactMap { dump(assembled($0)) }
    }

    private static func dump(_ object: Any) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// The same nodes with each id once, where it first is, and a folder
    /// met again adding what it holds to the first.
    private static func assembled(_ nodes: [[String: Any]]) -> [[String: Any]] {
        var kept: [String: [String: Any]] = [:]
        var inside: [String?: [String]] = [:]
        func take(_ nodes: [[String: Any]], in folder: String?) {
            for node in nodes {
                guard let id = node["id"] as? String else { continue }
                let kids = node["children"] as? [[String: Any]]
                if let before = kept[id] {
                    if let kids, before["children"] != nil { take(kids, in: id) }
                    continue
                }
                var bare = node
                if kids != nil { bare["children"] = [[String: Any]]() }
                kept[id] = bare
                inside[folder, default: []].append(id)
                if let kids { take(kids, in: id) }
            }
        }
        func build(_ folder: String?) -> [[String: Any]] {
            (inside[folder] ?? []).compactMap { id in
                guard var node = kept[id] else { return nil }
                if node["children"] != nil { node["children"] = build(id) }
                return node
            }
        }
        take(nodes, in: nil)
        return build(nil)
    }

    // MARK: two lists met

    /// A list taken apart: each bookmark and folder on its own, without
    /// what is in it, and where it is.
    private struct Tree {
        struct Entry: Equatable {
            var node: Bookmark
            var parent: UUID?
        }

        var entries: [UUID: Entry] = [:]
        var children: [UUID?: [UUID]] = [:]
        /// Every id in reading order.
        var ids: [UUID] = []

        /// `apart`: two different sites under one id both stay, the second
        /// under a new one. For this Mac's own list, which is the only
        /// place they could be told from one bookmark in two records.
        init(_ roots: [Bookmark], apart: Bool = false) { take(roots, in: nil, apart) }

        private mutating func take(_ nodes: [Bookmark], in parent: UUID?, _ apart: Bool) {
            for var node in nodes {
                let kids = node.children
                if let before = entries[node.id] {
                    if before.node.isFolder, node.isFolder {
                        take(kids ?? [], in: node.id, apart)
                        continue
                    }
                    guard apart, before.node.url != node.url else { continue }
                    node.id = UUID()
                }
                node.children = nil
                entries[node.id] = Entry(node: node, parent: parent)
                children[parent, default: []].append(node.id)
                ids.append(node.id)
                if let kids { take(kids, in: node.id, apart) }
            }
        }

        var sites: [Bookmark] { ids.compactMap { entries[$0]?.node }.filter { !$0.isFolder } }
        var addresses: Set<String> { Set(entries.values.compactMap(\.node.url)) }

        /// The sites of `self` that `other` has neither under their id nor,
        /// brought in again, under another.
        func missing(from other: Tree) -> [Bookmark] {
            let addresses = other.addresses
            return sites.filter { other.entries[$0.id] == nil && !addresses.contains($0.url ?? "") }
        }

        /// Three gone, and half of them or more, is a list that was lost or
        /// an old one, not one bookmark deleted after another.
        func isLost(in other: Tree) -> Bool {
            let gone = missing(from: other).count
            return gone >= 3 && gone * 2 >= sites.count
        }
    }

    /// Whether `list` is `known` after a loss rather than after somebody
    /// deleted from it: at least three bookmarks and at least half missing.
    /// Counted in sites, so a folder counts for what it held.
    static func isLost(_ known: [Bookmark], in list: [Bookmark]) -> Bool { Tree(known).isLost(in: Tree(list)) }

    /// The bookmarks in `before` whose page isn't in `after` at all.
    static func gone(_ before: [Bookmark], from after: [Bookmark]) -> [Bookmark] {
        before == after ? [] : Tree(before).missing(from: Tree(after))
    }

    /// Another device's list met with ours. `base` is the list iCloud last
    /// had: what is missing from one side and unchanged on the other since
    /// was deleted. An edit or a move beats a deletion. A title, an address
    /// and a place in a folder are each their own change, and one changed
    /// on both sides is the newer list's.
    ///
    /// Nothing is taken for deleted there when theirs is a lost list
    /// (`isLost`), or not `complete`: a record of it is missing, or `base`
    /// isn't sure. What was deleted here stays deleted either way.
    static func merge(bookmarks theirs: [Bookmark], ours: [Bookmark], base: [Bookmark], theirsNewer: Bool,
                      complete: Bool = true) -> [Bookmark] {
        guard theirs != ours else { return ours }
        let was = Tree(base), mine = Tree(ours, apart: true), their = Tree(theirs)
        let lost = was.isLost(in: their)
        let keeps = lost || !complete

        var chosen: [UUID: Tree.Entry] = [:]
        let first = theirsNewer ? their : mine, second = theirsNewer ? mine : their
        for id in first.ids + second.ids where chosen[id] == nil {
            let before = was.entries[id]
            switch (first.entries[id], second.entries[id]) {
            case (var newer?, let older?):
                if let before {
                    if newer.parent == before.parent { newer.parent = older.parent }
                    if newer.node.title == before.node.title { newer.node.title = older.node.title }
                    if newer.node.url == before.node.url { newer.node.url = older.node.url }
                }
                chosen[id] = newer
            case (let one?, nil), (nil, let one?):
                if one != before || (keeps && their.entries[id] == nil) { chosen[id] = one }
            case (nil, nil): break
            }
        }

        // One page bookmarked on both sides since is one bookmark: iCloud's,
        // so that every device lets the same one go. From a lost list, the
        // one everybody had already.
        func made(_ tree: Tree, not other: Tree) -> [Bookmark] {
            tree.sites.filter { was.entries[$0.id] == nil && other.entries[$0.id] == nil && chosen[$0.id] != nil }
        }
        let theirNew = made(their, not: mine)
        if keeps {
            let kept = Set(mine.sites.filter {
                was.entries[$0.id] != nil && their.entries[$0.id] == nil && chosen[$0.id] != nil
            }.compactMap(\.url))
            for site in theirNew where kept.contains(site.url ?? "") { chosen[site.id] = nil }
        }
        let came = Set(theirNew.filter { chosen[$0.id] != nil }.compactMap(\.url))
        for site in made(mine, not: their) where came.contains(site.url ?? "") { chosen[site.id] = nil }

        // The order is the newer list's, unless only the other moved things
        // about; from a lost list, ours. The other side's own come after
        // the one they follow there.
        let lead = lost || !theirsNewer ? mine : their, other = lost || !theirsNewer ? their : mine
        func order(_ folder: UUID?) -> [UUID] {
            var a = lead.children[folder] ?? [], b = other.children[folder] ?? []
            guard a != b else { return a }
            let before = was.children[folder] ?? []
            let all = Set(a).intersection(b).intersection(before)
            func common(_ list: [UUID]) -> [UUID] { list.filter(all.contains) }
            if common(a) == common(before), common(b) != common(before) { swap(&a, &b) }
            let there = Set(a)
            var after: [UUID?: [UUID]] = [:]
            var last: UUID?
            for id in b {
                if there.contains(id) { last = id } else { after[last, default: []].append(id) }
            }
            let rest = a.flatMap { [$0] + (after[$0] ?? []) }
            // Two lists with nothing in common here: the lead's, then the other's.
            return last == nil || base.isEmpty ? rest + (after[nil] ?? []) : (after[nil] ?? []) + rest
        }
        var placed = Set<UUID>()
        func build(_ id: UUID) -> Bookmark? {
            guard var node = chosen[id]?.node, placed.insert(id).inserted else { return nil }
            if node.isFolder { node.children = inside(id) }
            return node
        }
        func inside(_ folder: UUID?) -> [Bookmark] {
            order(folder).compactMap { id in chosen[id].flatMap { $0.parent == folder ? build(id) : nil } }
        }
        var out = inside(nil)
        // Kept, with its folder deleted on the other side, or two folders
        // each moved into the other: at the top, never nowhere.
        for id in first.ids + second.ids where chosen[id] != nil && !placed.contains(id) {
            if let node = build(id) { out.append(node) }
        }
        return out
    }

    /// Joining: iCloud's bookmarks, and ours that aren't there by id or by
    /// address. A folder of ours that isn't there comes with only what in
    /// it isn't there either, and not at all once that is nothing. In a
    /// folder both have, what only ours holds is added to it.
    static func union(bookmarks theirs: [Bookmark], _ ours: [Bookmark]) -> [Bookmark] {
        let known = Tree(theirs), addresses = known.addresses
        func new(_ nodes: [Bookmark]) -> [Bookmark] {
            nodes.compactMap { node in
                if let url = node.url { return known.entries[node.id] == nil && addresses.contains(url) ? nil : node }
                var folder = node
                folder.children = new(node.children ?? [])
                let empty = folder.children?.isEmpty != false && node.children?.isEmpty == false
                return empty && known.entries[node.id] == nil ? nil : folder
            }
        }
        return merge(bookmarks: theirs, ours: new(ours), base: [], theirsNewer: true)
    }
}
