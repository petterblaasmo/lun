import Foundation

// What a coding agent's plan for your tabs is (AgentArrange), before
// anything is done with it: read and cleaned from what it sends, and held
// against the tabs as they are. No windows and no pages here, so the tests
// can hold all of it.

/// A plan as an agent sends it, read and cleaned, before anything is known
/// of the tabs it names.
struct AgentPlan: Equatable {
    struct Group: Equatable {
        let name: String
        /// Its place among Spaces.colours; nil when none was asked for.
        let colour: Int?
        let tabs: [String]
    }
    struct Name: Equatable {
        let page: String
        let name: String
    }

    var groups: [Group] = []
    var rename: [Name] = []
    var archive: [String] = []

    static let mostGroups = 40
    static let mostTabs = 500
    /// A name longer than this says nothing more in the row.
    static let longest = 60

    init(_ request: [String: Any]) throws {
        var places: [String: String] = [:]
        // One tab, one place: asked for twice, no guess is made.
        func put(_ page: String, _ place: String) throws -> Bool {
            if let already = places[page] {
                guard already == place else { throw Self.bad("\(page) is both \(already) and \(place): give each tab one place") }
                return false
            }
            places[page] = place
            return true
        }
        func handles(_ value: Any?, _ what: String) throws -> [String] {
            guard let list = value as? [String], !list.isEmpty else { throw Self.bad("\(what) needs page handles, such as [\"p3\", \"p4\"]") }
            guard list.count <= Self.mostTabs else { throw Self.many }
            return list.map { String($0.prefix(20)) }
        }
        func list(_ key: String) throws -> [[String: Any]] {
            guard let value = request[key], !(value is NSNull) else { return [] }
            guard let list = value as? [[String: Any]] else { throw Self.bad("\(key) is a list of objects") }
            return list
        }
        for group in try list("groups") {
            guard groups.count < Self.mostGroups else { throw Self.many }
            let name = Self.clean(group["name"] as? String ?? "")
            guard !name.isEmpty else { throw Self.bad("Each group needs a name") }
            guard !groups.contains(where: { Self.same($0.name, name) }) else { throw Self.bad("Two groups are called “\(name)”: make them one") }
            let tabs = try handles(group["tabs"], "The group “\(name)”").filter { try put($0, "in “\(name)”") }
            groups.append(Group(name: name, colour: try Self.colour(group["colour"] ?? group["color"]), tabs: tabs))
        }
        if let value = request["archive"], !(value is NSNull), (value as? [Any])?.isEmpty != true {
            archive = try handles(value, "archive").filter { try put($0, "in archive") }
        }
        for entry in try list("rename") {
            let page = String((entry["page"] as? String ?? "").prefix(20)), name = Self.clean(entry["name"] as? String ?? "")
            guard !page.isEmpty, !name.isEmpty else { throw Self.bad("rename needs a page and its new name") }
            guard !archive.contains(page) else { throw Self.bad("\(page) is both in archive and in rename: give each tab one place") }
            if let already = rename.first(where: { $0.page == page }) {
                guard already.name == name else { throw Self.bad("\(page) has two new names") }
                continue
            }
            rename.append(Name(page: page, name: name))
        }
        guard rename.count <= Self.mostTabs, places.count <= Self.mostTabs else { throw Self.many }
        guard !pages.isEmpty else { throw Self.bad("arrange_tabs needs groups, rename or archive") }
    }

    /// Every tab it names, once, in its order.
    var pages: [String] {
        var seen = Set<String>()
        return (groups.flatMap(\.tabs) + rename.map(\.page) + archive).filter { seen.insert($0).inserted }
    }

    private static func bad(_ why: String) -> AgentRefusal { AgentRefusal(code: "bad_request", message: why) }
    private static var many: AgentRefusal {
        AgentRefusal(code: "too_many", message: "That is more than \(mostGroups) groups or \(mostTabs) tabs", hint: "Send a smaller plan.")
    }

    static let colours = Spaces.colourNames.map { $0.lowercased() }

    private static func colour(_ value: Any?) throws -> Int? {
        guard let value, !(value is NSNull) else { return nil }
        guard let text = value as? String, let at = colours.firstIndex(of: text.lowercased()) else {
            throw bad("A group's colour is one of \(colours.joined(separator: ", "))")
        }
        return at
    }

    static func same(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }

    /// A name by an agent, or a title by a page, on one line, without what
    /// would turn it round, hide in it or stand for nothing. What joins an
    /// emoji's parts stays after one.
    static func clean(_ text: String, longest: Int = AgentPlan.longest) -> String {
        var kept = String.UnicodeScalarView()
        let hidden: Set<Unicode.GeneralCategory> = [.control, .format, .privateUse, .unassigned]
        for scalar in text.unicodeScalars.prefix(longest * 8) {
            let its = scalar.properties
            if its.isWhitespace {
                kept.append(" ")
            } else if scalar == "\u{200D}" || scalar == "\u{FE0F}" {
                let last = kept.last
                if last?.properties.isEmoji == true || last == "\u{FE0F}" { kept.append(scalar) }
            } else if !its.isDefaultIgnorableCodePoint, !hidden.contains(its.generalCategory) {
                kept.append(scalar)
            }
        }
        return String(String(kept).split(separator: " ").joined(separator: " ").prefix(longest)).trimmingCharacters(in: .whitespaces)
    }
}

/// What Lun knows of a tab a plan names.
struct AgentTabFacts {
    /// Why it is left alone, whatever is asked of it; nil when it may go.
    var stays: String?
    /// Why the archive can't take it, or shouldn't: it may still be moved.
    var keeps: String?
    var group: UUID?
    var name: String?
    /// Every page of the split it is in, in its order, this one too.
    var split: [String] = []

    static let front = "in front"
    static let pinned = "pinned"
}

/// The tabs and groups of a space as they are at one moment, for a plan to
/// be held against. A tab the agent has no handle for goes by its id.
struct AgentTabScene {
    var tabs: [String: AgentTabFacts] = [:]
    var groups: [TabGroup] = []
    /// Each group's own tabs, in the row's order.
    var rows: [UUID: [String]] = [:]
}

/// A plan held against the tabs as they are: what is left to do, and what is
/// left alone with why.
struct AgentPlanSettled: Equatable {
    struct Group: Equatable {
        /// The plan's name for it, which finds its tabs in the plan again.
        let asked: String
        /// The group already there; nil makes a new one.
        var id: UUID?
        /// Your own name for one already there.
        var name: String
        /// The colour it gets; nil leaves it as it is.
        var colour: Int?
        /// The tabs that come into it: none when only its colour or its
        /// order changes.
        var tabs: [String]
        /// Every tab the plan lists for it, in order: they stand after the
        /// group's other tabs, which keep theirs.
        var order: [String]
        /// Tabs already in it change places.
        var reordered = false
    }
    struct Left: Equatable {
        let page: String
        let why: String
        /// You are using it: what the line says when nothing could be done.
        var inUse = false

        /// For the card, which knows no handles.
        var brief: String { why.hasPrefix(Left.beside) ? "in Split View" : why }
        static let beside = "in Split View with "
    }

    var groups: [Group] = []
    var rename: [AgentPlan.Name] = []
    var archive: [String] = []
    var left: [Left] = []

    var isEmpty: Bool { groups.isEmpty && rename.isEmpty && archive.isEmpty }
    /// The tabs it touches.
    var pages: [String] { groups.flatMap(\.order) + rename.map(\.page) + archive }

    static let unknown = "no tab of the person's with that handle here"

    private init() {}

    /// `known`: the groups its names were yours for when it came, so one you
    /// have renamed since is still that one.
    init(_ plan: AgentPlan, in scene: AgentTabScene, known: [String: UUID] = [:]) {
        groups = plan.groups.map {
            Group(asked: $0.name, id: known[$0.name], name: $0.name, colour: $0.colour, tabs: $0.tabs, order: $0.tabs, reordered: true)
        }
        rename = plan.rename
        archive = plan.archive
        self = held(in: scene)
    }

    /// What can still be done of it, with the tabs as they are now: never
    /// more than it held, so a yes is only ever to what was shown.
    func held(in scene: AgentTabScene) -> AgentPlanSettled {
        // Where each goes: a split goes whole, or stays.
        var going: [String: String] = [:]
        for group in groups { for page in group.order { going[page] = "group|\(group.asked)" } }
        for page in archive { going[page] = "archive" }

        func why(_ page: String) -> Left? {
            guard let fact = scene.tabs[page] else { return Left(page: page, why: Self.unknown) }
            if let stays = fact.stays { return Left(page: page, why: stays, inUse: stays != AgentTabFacts.pinned) }
            guard let place = going[page] else { return nil }
            if place == "archive", let keeps = fact.keeps { return Left(page: page, why: keeps) }
            for other in fact.split where other != page {
                // Longer than any handle: one the agent has none for.
                let called = Left.beside + (other.count > 20 ? "another tab" : other)
                if going[other] != place { return Left(page: page, why: called + ", which isn't going with it") }
                if let stays = scene.tabs[other]?.stays ?? (place == "archive" ? scene.tabs[other]?.keeps : nil) {
                    return Left(page: page, why: called + ", which stays: \(stays)", inUse: scene.tabs[other]?.stays != nil)
                }
            }
            return nil
        }
        var out = AgentPlanSettled(), stay = Set<String>(), seen = Set<String>()
        out.left = left
        for page in pages where seen.insert(page).inserted {
            guard let why = why(page) else { continue }
            out.left.append(why)
            stay.insert(page)
        }
        out.groups = groups.compactMap { Self.held($0, free: $0.order.filter { !stay.contains($0) }, in: scene) }
        out.rename = rename.filter { !stay.contains($0.page) && scene.tabs[$0.page]?.name != $0.name }
        out.archive = archive.filter { !stay.contains($0) }
        return out
    }

    /// One group of it, with those of its tabs that may go; nil when that
    /// changes nothing.
    private static func held(_ group: Group, free: [String], in scene: AgentTabScene) -> Group? {
        let old = scene.groups.first { $0.id == group.id } ?? scene.groups.first { AgentPlan.same($0.name, group.name) }
        // A split's pages side by side, in their own order.
        var seen = Set<String>()
        let free = free.flatMap { page -> [String] in
            let split = scene.tabs[page]?.split ?? []
            return split.isEmpty ? [page] : split
        }.filter { seen.insert($0).inserted }
        func there(_ page: String) -> Bool { old != nil && scene.tabs[page]?.group == old?.id }

        var out = group
        (out.id, out.name) = (old?.id, old?.name ?? group.name)
        out.colour = group.colour.flatMap { $0 == (old?.colour ?? 0) ? nil : $0 }
        out.tabs = free.filter { !there($0) && group.tabs.contains($0) }
        let already = free.filter(there), row = old.flatMap { scene.rows[$0.id] } ?? []
        let moves = row.filter { !already.contains($0) } + already != row
        out.reordered = moves && group.reordered
        // Moved by you since it was shown: those stay where you put them.
        out.order = moves && !group.reordered ? out.tabs : free.filter { out.tabs.contains($0) || there($0) }
        // One already there may be given a colour alone, by a plan that
        // names a tab it holds.
        let coloured = old != nil && out.colour != nil && !free.isEmpty
        return out.tabs.isEmpty && !out.reordered && !coloured ? nil : out
    }

    /// When there turned out to be nothing to do.
    enum Moment {
        /// As it came: you aren't asked about nothing.
        case asked
        /// While you were being asked.
        case shown
        /// Once you had said yes.
        case answered
    }

    /// Nothing left of it: why, for the agent.
    func refusal(_ moment: Moment = .asked) -> AgentRefusal {
        let start = switch moment {
        case .asked: left.isEmpty ? "" : "Nothing in the plan can be done now. "
        case .shown: "The person hadn't answered yet when nothing was left of the plan, so they aren't asked any more. "
        case .answered: "The person said yes, but by then nothing in the plan could be done. "
        }
        guard !left.isEmpty else {
            return AgentRefusal(code: "nothing_to_arrange", message: start + "The person's tabs are that way already")
        }
        let some = left.prefix(10).map { "\($0.page): \($0.why)" }.joined(separator: "; ")
        let more = left.count > 10 ? "; and \(left.count - 10) more" : ""
        return AgentRefusal(code: "nothing_to_arrange", message: start + some + more,
                            hint: "Call list_tabs: left_alone says which tabs stay, and why." + (moment == .asked ? " The person wasn't asked." : ""))
    }

    /// The same for you, in a line, after your yes.
    var nothing: String {
        if left.isEmpty { return "Nothing to arrange: your tabs are that way already" }
        if left.contains(where: \.inUse) { return "Nothing arranged: those tabs are in use" }
        return left.allSatisfy { $0.why == Self.unknown } ? "Nothing arranged: those tabs are gone" : "Nothing arranged: those tabs stay where they are"
    }
}
