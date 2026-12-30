import Foundation

// A coding agent's plan you said yes to (AgentArrange), taken back in one
// step: every group, name and place as it was, and the tabs it put into
// the Archive open again. It moves more than a drag does, and you look the
// row over before you know whether you like it, so ⌘Z keeps it for longer
// than a close or a move (Browser.lastMove): ten minutes, whatever you click
// or type meanwhile and whatever Settings › Tabs › ⌘Z says. A close or a
// move of your own since is ⌘Z's first, while it is the last thing done, and
// so are words you are typing.
//
// What you do meanwhile stays done. A tab you opened stays open, at the end;
// one you closed stays closed; a name you gave stays given; the split you
// made wider stays wider. But put a tab somewhere else, or change a group the
// plan made, and the plan can't be taken back until that has been: two
// arrangements of the same tabs would have to be guessed together.

struct PlanUndo {
    /// Where a tab stands, but for its place in the row.
    @MainActor
    struct Place: Equatable {
        let group: UUID?
        let name: String?
        let pinned: Bool

        init(_ tab: Tab) { (group, name, pinned) = (tab.groupID, tab.name, tab.pin != nil) }
    }

    /// A row at one moment.
    @MainActor
    struct Row {
        var order: [Tab.ID]
        var places: [Tab.ID: Place]
        let groups: [TabGroup]
        var splits: [TabSplit]

        init(_ browser: Browser) {
            order = browser.tabs.map(\.id)
            places = Dictionary(browser.tabs.map { ($0.id, Place($0)) }, uniquingKeysWith: { a, _ in a })
            (groups, splits) = (browser.tabGroups, browser.splits)
        }

        fileprivate mutating func follow(_ back: [Tab.ID: Tab.ID]) {
            func now(_ id: Tab.ID) -> Tab.ID { back[id] ?? id }
            order = order.map(now)
            places = Dictionary(places.map { (now($0.key), $0.value) }, uniquingKeysWith: { a, _ in a })
            splits = splits.map { split in
                var split = split
                for (old, new) in back { split.replace(old, with: new) }
                return split
            }
        }
    }

    /// How long ⌘Z keeps it.
    static let kept: TimeInterval = 600

    let id = UUID()
    let at: Date
    let space: UUID
    private(set) var before: Row
    private(set) var after: Row
    /// What closed into the archive, and as which act. Held here as well as
    /// among the closed tabs, which are only ever the last dozen.
    let batch: UUID?
    private(set) var away: [Browser.Ghost]
    let archive: Archive.Step?

    @MainActor
    init(space: UUID, before: Row, after: Row, batch: UUID?, away: [Browser.Ghost], archive: Archive.Step?, at: Date = Date()) {
        (self.space, self.before, self.after, self.at) = (space, before, after, at)
        (self.batch, self.away, self.archive) = (batch, away, archive)
    }

    /// Tabs that closed, back as new ones (⇧⌘T): they are the ones they were.
    @MainActor
    mutating func follow(_ back: [Tab.ID: Tab.ID]) {
        guard !back.isEmpty else { return }
        before.follow(back)
        after.follow(back)
        away.removeAll { $0.was.map { back[$0] != nil } ?? false }
    }

    /// Whether the row is as the plan left it, as far as the tabs and the
    /// groups go that are still there. Pins are none of the plan's.
    @MainActor
    func stands(in now: Row) -> Bool {
        let still = Set(now.order).intersection(after.order)
        func loose(_ row: Row) -> [Tab.ID] { row.order.filter { still.contains($0) && row.places[$0]?.pinned == false } }
        guard loose(now) == loose(after), still.allSatisfy({ now.places[$0]?.group == after.places[$0]?.group }) else { return false }
        // Folded or not is no change, nor is a new name or colour for a group
        // that was yours before; one gone went with its last tab.
        let yours = Set(before.groups.map(\.id))
        func shape(_ groups: [TabGroup], _ among: [TabGroup]) -> [TabGroup] {
            let ids = Set(among.map(\.id))
            return groups.filter { ids.contains($0.id) }.map { group in
                let plain = yours.contains(group.id)
                return TabGroup(id: group.id, name: plain ? "" : group.name, collapsed: false, colour: plain ? nil : group.colour, parent: group.parent)
            }
        }
        guard shape(now.groups, after.groups) == shape(after.groups, now.groups) else { return false }
        func beside(_ splits: [TabSplit]) -> Set<[Tab.ID]> {
            Set(splits.map { $0.tabs.filter(still.contains) }.filter { $0.count > 1 })
        }
        return beside(now.splits) == beside(after.splits)
    }
}

extension Browser {
    /// Whether ⌘Z, or Undo on the line, takes the last plan back now.
    var canUndoPlan: Bool {
        guard let plan = lastPlan, plan.space == spaceID, -plan.at.timeIntervalSinceNow < PlanUndo.kept else { return false }
        return plan.stands(in: PlanUndo.Row(self))
    }

    /// Kept, the one before it let go.
    func keepPlan(_ plan: PlanUndo) {
        (Browser.lastMove, Browser.lastClose) = (nil, nil)
        lastPlan = plan
        SpaceMove.forget()
        Browser.planJustDone = true
        // What it holds of closed tabs goes when it does.
        DispatchQueue.main.asyncAfter(deadline: .now() + PlanUndo.kept) { [weak self] in
            if self?.lastPlan?.id == plan.id { self?.lastPlan = nil }
        }
    }

    /// Everything the plan changed, back as it was.
    func undoPlan() {
        guard canUndoPlan, var plan = lastPlan else { return }
        lastPlan = nil
        Browser.planJustDone = false
        objectWillChange.send()
        // The groups first, for the tabs to come back into. Folded or not as
        // they are now; the ones you made since stay, the plan's own go.
        let had = Set(plan.before.groups.map(\.id)), now = Dictionary(tabGroups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let left = Dictionary(plan.after.groups.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let made = Set(plan.after.groups.map(\.id)).subtracting(had)
        tabGroups = plan.before.groups.map { group in
            guard let now = now[group.id] else { return group }
            var group = group
            group.collapsed = now.collapsed
            // Named or coloured by you since: that is what it is called.
            if let left = left[group.id] {
                if now.name != left.name { group.name = now.name }
                if now.colour != left.colour { group.colour = now.colour }
            }
            return group
        } + tabGroups.filter { !had.contains($0.id) && !made.contains($0.id) }

        // The archive first: reopening takes the pages out of it too, and then
        // what they had pushed out would stay out.
        if let step = plan.archive { archive.undo(step) }
        if let batch = plan.batch, !plan.away.isEmpty { plan.follow(reopen(batch: batch, kept: plan.away).mapValues(\.id)) }
        for tab in tabs {
            if let was = plan.before.places[tab.id] {
                tab.groupID = was.group
                if plan.after.places[tab.id].map({ $0.name == tab.name }) ?? true { tab.name = was.name }
            } else if tab.groupID.map(made.contains) == true {
                // Opened in a group that was the plan's.
                tab.groupID = nil
            }
        }
        // The splits as you have them now, but for the ones that were away.
        let gone = Set(plan.before.splits.map(\.id)).subtracting(plan.after.splits.map(\.id))
        let whole = plan.before.splits.filter { gone.contains($0.id) }, theirs = Set(whole.flatMap(\.tabs))
        restoreSplits(splits.filter { theirs.isDisjoint(with: $0.tabs) } + whole)
        // A tab you put beside one of them since goes where that one does.
        for split in splits {
            let members = split.tabs.compactMap { id in tabs.first { $0.id == id } }
            guard let lead = members.first(where: { plan.before.places[$0.id] != nil }) else { continue }
            for tab in members where tab.pin == nil && tab.groupID != lead.groupID { tab.groupID = lead.groupID }
        }
        // A group whose tabs you have all closed since has none to show.
        let held = Set(GroupTree.holding(tabGroups, named: Set(tabs.compactMap(\.groupID))).map(\.id))
        tabGroups.removeAll { now[$0.id] == nil && !held.contains($0.id) }

        // Its place in the row, for each that had one; the others after them.
        let place = Dictionary(plan.before.order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        rearrangeTabs(tabs.filter { $0.pin != nil } + tabs.filter { $0.pin == nil }.enumerated().sorted { a, b in
            (place[a.element.id] ?? place.count + a.offset) < (place[b.element.id] ?? place.count + b.offset)
        }.map(\.element))
        arrangeGroupedTabs()
        writeSession(now: true)
        announce("Tabs put back")
    }
}
