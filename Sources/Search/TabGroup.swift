import Foundation

/// A named section of ordinary tabs in one space's tab layout.
/// Its tabs remain ordinary tabs; their own group IDs describe membership.
///
/// A group can sit inside another (`parent`), as Arc's folders and Dia's
/// tab groups nest, as deep as anyone likes. A tab is in one group, the
/// innermost; the groups around it hold it through that one. A space's
/// groups are kept in the order they are drawn (GroupTree.ordered): each
/// group, its own tabs, then the groups inside it, so everything that
/// walks the list in order (the row, the column, the strip, the number
/// keys) meets a group's heading before whatever it holds.
struct TabGroup: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var collapsed: Bool
    var colour: Int? = nil
    /// The group that holds this one; nil at the top. Left out of the file
    /// at the top, so a version that doesn't know it reads every group as
    /// one at the top, its tabs and all.
    var parent: UUID? = nil
}

extension TabGroup {
    private enum Keys: String, CodingKey { case id, name, collapsed, colour, parent }

    /// A group saved without its folded state is an open one, and one
    /// whose parent doesn't read is at the top.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        collapsed = (try? c.decodeIfPresent(Bool.self, forKey: .collapsed)) ?? false
        colour = try? c.decodeIfPresent(Int.self, forKey: .colour)
        parent = try? c.decodeIfPresent(UUID.self, forKey: .parent)
    }
}

/// Where a group goes: in `parent` (nil: the top), before the group `before`
/// there, or after that level's others.
typealias GroupPlace = (parent: UUID?, before: UUID?)

/// The shape of a space's groups, worked out: which holds which, what is
/// drawn, what may go where. Pure, so the tests can hold it.
enum GroupTree {
    /// The groups as they can be trusted, in the order they are drawn: a
    /// parent that is gone, or a group that would hold itself, puts the
    /// group at the top; then each group comes straight after its parent's
    /// own place and its earlier siblings' groups, siblings keeping the
    /// order they had.
    static func ordered(_ groups: [TabGroup]) -> [TabGroup] {
        var seen = Set<UUID>()
        var out = groups.filter { seen.insert($0.id).inserted }
        let ids = Set(out.map(\.id))
        for index in out.indices {
            if let parent = out[index].parent, !ids.contains(parent) || parent == out[index].id {
                out[index].parent = nil
            }
        }
        // Cycles: walk up from each; a group met twice is cut loose there.
        let byIndex = Dictionary(out.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        for index in out.indices {
            var visited: Set<UUID> = [out[index].id]
            var current = out[index].parent
            while let id = current, let at = byIndex[id] {
                guard visited.insert(id).inserted else { out[index].parent = nil; break }
                current = out[at].parent
            }
        }
        var children: [UUID?: [TabGroup]] = [:]
        for group in out { children[group.parent, default: []].append(group) }
        var drawn: [TabGroup] = []
        drawn.reserveCapacity(out.count)
        // Without recursion: a file a hand edited may nest thousands deep.
        var stack: [TabGroup] = (children[nil] ?? []).reversed()
        while let group = stack.popLast() {
            drawn.append(group)
            stack += (children[group.id] ?? []).reversed()
        }
        return drawn
    }

    /// The groups above one, nearest first.
    static func ancestors(of id: UUID, in groups: [TabGroup]) -> [UUID] {
        var chain: [UUID] = []
        var current = groups.first { $0.id == id }?.parent
        while let parent = current, !chain.contains(parent), let found = groups.first(where: { $0.id == parent }) {
            chain.append(parent)
            current = found.parent
        }
        return chain
    }

    /// 0 for a group at the top, 1 for one inside it, and so on.
    static func depth(of id: UUID, in groups: [TabGroup]) -> Int {
        ancestors(of: id, in: groups).count
    }

    /// A group and every group inside it, at any depth, in drawn order.
    static func subtree(of id: UUID, in groups: [TabGroup]) -> [UUID] {
        var out: [UUID] = [id]
        var index = 0
        while index < out.count {
            let current = out[index]
            out += groups.filter { $0.parent == current && !out.contains($0.id) }.map(\.id)
            index += 1
        }
        return out
    }

    /// Whether a group may go into another (nil: the top): never into
    /// itself or a group inside it.
    static func canNest(_ id: UUID, into parent: UUID?, in groups: [TabGroup]) -> Bool {
        guard let parent else { return true }
        guard groups.contains(where: { $0.id == parent }) else { return false }
        return parent != id && !ancestors(of: parent, in: groups).contains(id)
    }

    /// Whether a group is out of sight: a group around it is folded.
    static func hidden(_ id: UUID, in groups: [TabGroup]) -> Bool {
        let folded = Set(groups.filter(\.collapsed).map(\.id))
        return ancestors(of: id, in: groups).contains { folded.contains($0) }
    }

    /// The groups that hold a tab, directly or through a group inside
    /// them, given the groups the tabs name: a group around a group is
    /// kept while what it holds is. In the order given.
    static func holding(_ groups: [TabGroup], named: Set<UUID>) -> [TabGroup] {
        var kept = Set<UUID>()
        for id in named where groups.contains(where: { $0.id == id }) {
            kept.insert(id)
            kept.formUnion(ancestors(of: id, in: groups))
        }
        return groups.filter { kept.contains($0.id) }
    }

    /// The groups with `id` put into `parent` (nil: the top): before the
    /// group `before` there, or after that level's other groups. The order
    /// that comes back is the drawn one.
    static func nesting(_ id: UUID, into parent: UUID?, before: UUID? = nil, in groups: [TabGroup]) -> [TabGroup] {
        guard canNest(id, into: parent, in: groups), before != id,
              let index = groups.firstIndex(where: { $0.id == id }) else { return groups }
        var groups = groups
        var group = groups.remove(at: index)
        group.parent = parent
        if let before, let at = groups.firstIndex(where: { $0.id == before && $0.parent == parent }) {
            groups.insert(group, at: at)
        } else {
            groups.append(group)
        }
        return ordered(groups)
    }

    /// Where a group's heading let go on another's down the column puts
    /// it, `y` down a heading `height` tall, as a folder's heading let go
    /// on another's: on its upper third, before it; on its lower third,
    /// after it; between, into it, as Arc nests a folder dropped on one.
    /// Nil over itself or a group inside it.
    static func dropPlace(of dropped: UUID, at y: CGFloat, height: CGFloat, on group: TabGroup,
                          in groups: [TabGroup]) -> (parent: UUID?, before: UUID?)? {
        guard dropped != group.id, !subtree(of: dropped, in: groups).contains(group.id) else { return nil }
        if y < height / 3 { return (group.parent, group.id) }
        if y > height * 2 / 3 {
            return (group.parent, following(group.id, in: groups, without: dropped))
        }
        return (group.id, nil)
    }

    /// Where a group's heading let go among the tabs, not on another's
    /// heading, puts it: before or after the group the hand is level with,
    /// whichever end is nearer, with all it holds counted; first of all
    /// over the first, last of all past the last. `spans`: what each group
    /// drawn takes along the run (its heading and its own tabs), in their
    /// order; `at`, the hand along it. Nil over itself or a group inside
    /// it: it stays.
    static func landing(of dropped: UUID, at: CGFloat, spans: [(group: UUID, run: ClosedRange<CGFloat>)],
                        in groups: [TabGroup]) -> GroupPlace? {
        guard let first = spans.first, let last = spans.last else { return nil }
        if at < first.run.lowerBound {
            let top = groups.first { $0.parent == nil }?.id
            return top == dropped ? nil : (nil, top)
        }
        if at > last.run.upperBound { return (nil, nil) }
        // The gap under a group is still its own.
        guard let over = spans.last(where: { $0.run.lowerBound <= at })?.group,
              let group = groups.first(where: { $0.id == over }),
              !subtree(of: dropped, in: groups).contains(over) else { return nil }
        let tree = Set(subtree(of: over, in: groups))
        let taken = spans.filter { tree.contains($0.group) }.map(\.run)
        let middle = ((taken.map(\.lowerBound).min() ?? at) + (taken.map(\.upperBound).max() ?? at)) / 2
        return (group.parent, at < middle ? over : following(over, in: groups, without: dropped))
    }

    /// The group after `id` at its own level, `dropped` not counted, or nil
    /// where it is the last there.
    private static func following(_ id: UUID, in groups: [TabGroup], without dropped: UUID) -> UUID? {
        let parent = groups.first { $0.id == id }?.parent
        let siblings = groups.filter { $0.parent == parent && $0.id != dropped }
        return siblings.firstIndex { $0.id == id }.flatMap { siblings.indices.contains($0 + 1) ? siblings[$0 + 1].id : nil }
    }

    /// Where the line shows down the column for a group let go before or
    /// after another (dropPlace, not into it): over the group it would go
    /// in front of, or under the last drawn group of the one it would
    /// follow, whatever that one holds. `shown`: the groups drawn, in
    /// order. Nil where it would land where it already is, unless it is
    /// `copying` (a copy lands beside it), or out of sight.
    static func landingLine(of dropped: UUID, parent: UUID?, before: UUID?, shown: [TabGroup],
                            in groups: [TabGroup], copying: Bool = false) -> (group: UUID, below: Bool)? {
        guard let own = groups.first(where: { $0.id == dropped }) else { return nil }
        let ownNext = groups.firstIndex { $0.id == dropped }.flatMap { at in
            groups[(at + 1)...].first { $0.parent == own.parent }?.id
        }
        if !copying, parent == own.parent, before == ownNext { return nil }
        let drawn = Set(shown.map(\.id))
        if let before { return drawn.contains(before) ? (before, false) : nil }
        // Moved, it gives its own place up; a copy lands after it.
        let level = groups.filter { $0.parent == parent && (copying || $0.id != dropped) }
        guard let last = level.last else { return nil }
        let tree = Set(subtree(of: last.id, in: groups))
        return shown.last { tree.contains($0.id) }.map { ($0.id, true) }
    }

    /// A group taken away (Ungroup Tabs): the groups it held go up into
    /// the group that held it, where it was.
    static func removing(_ id: UUID, from groups: [TabGroup]) -> [TabGroup] {
        guard let gone = groups.first(where: { $0.id == id }) else { return groups }
        return ordered(groups.compactMap { group -> TabGroup? in
            guard group.id != id else { return nil }
            var group = group
            if group.parent == id { group.parent = gone.parent }
            return group
        })
    }
}

extension TabGroup {
    /// The number an extension knows the group by, as Chrome numbers its
    /// groups. Taken from the identifier, so it stays the same for as long
    /// as the group lasts, across launches too, with nothing to keep.
    static func number(_ id: UUID) -> Int {
        let u = id.uuid
        let n = Int(u.0 & 0x7F) << 24 | Int(u.1) << 16 | Int(u.2) << 8 | Int(u.3)
        return n == 0 ? 1 : n
    }
}
